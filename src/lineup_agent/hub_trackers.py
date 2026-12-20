"""Linear and Jira in the Lineup app (docs/hub-api.md §37): the tracker accounts added with a
token, the teams or projects followed, their issues with status, assignee and priority, and a
status changed from the app.

A token reaches the server once, in a request body, and is kept in ``tracker-tokens.json``
(``trackers``); no answer ever holds one. The routes live under ``/dev/trackers``: with the dev
activity turned off they answer ``404`` like the rest of it, and nothing is asked of a tracker.
Changing a status needs the account's ``write`` on, which the user turns on from the app.
"""

from __future__ import annotations

import asyncio
import logging
import re
from typing import Any

import httpx
from fastapi import APIRouter, FastAPI, Request, Response

from lineup_agent import trackers
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    idempotent,
    invalid,
    no_content,
    not_found,
    read_json,
    respond,
)
from lineup_agent.trackers import Scope, TrackerDown, TrackerRefused, TrackerStore

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)
TOKEN_LIMIT = 400
EMAIL_LIMIT = 200


def open_trackers(app: FastAPI, settings: Any, hub_dir: str) -> TrackerStore | None:
    """The tracker accounts for the app's lifetime; none with the dev activity off."""
    app.state.trackers = None
    if not getattr(settings, "hub_dev", False):
        return None
    store = TrackerStore(hub_dir)
    store.load()
    app.state.trackers = store
    return store


def _store(request: Request) -> TrackerStore:
    store = getattr(request.app.state, "trackers", None)
    if store is None:
        raise not_found("The issue trackers are not on this server.")
    return store


def _account(store: TrackerStore, ident: str) -> dict[str, Any]:
    found = store.account(ident)
    if found is None:
        raise not_found("No such account.")
    return found


def _http(request: Request) -> httpx.AsyncClient:
    client = getattr(request.app.state, "http", None)
    return client if client is not None else httpx.AsyncClient()


def _tracker(request: Request, store: TrackerStore, account: dict[str, Any]) -> trackers.Tracker:
    return trackers.tracker(
        account["provider"],
        _http(request),
        account["host"],
        store.token(account["id"]),
        account.get("email") or "",
    )


def _bool(body: dict[str, Any], key: str) -> bool | None:
    value = body.get(key)
    if value is None:
        return None
    if not isinstance(value, bool):
        raise invalid(key, f"{key} must be true or false.")
    return value


def _token(body: dict[str, Any]) -> str:
    value = body.get("token")
    if not isinstance(value, str) or not value.strip():
        raise invalid("token", "token is required.")
    token = value.strip()
    if len(token) > TOKEN_LIMIT or any(c.isspace() for c in token):
        raise invalid("token", "That does not look like a token.")
    return token


def _email(body: dict[str, Any]) -> str:
    value = body.get("email")
    if not isinstance(value, str) or not value.strip():
        raise invalid("email", "email is required: the one of your Atlassian account.")
    email = value.strip()
    if len(email) > EMAIL_LIMIT or "@" not in email or any(c.isspace() for c in email):
        raise invalid("email", "That does not look like an email address.")
    return email


def _upstream(exc: Exception, what: str) -> HubError:
    if isinstance(exc, TrackerRefused):
        if exc.status in (401, 403):
            return HubError(409, "token_refused", f"{what}: {exc}")
        if exc.status == 404:
            return not_found(f"{what}: not found.")
        return HubError(409, "host_refused", f"{what}: {exc}")
    return HubError(502, "upstream", f"{what}: {exc}")


async def _asked(request: Request, store: TrackerStore, account: dict[str, Any], call: Any) -> Any:
    """``call(tracker)``, an account whose token the tracker refuses marked as such."""
    if not store.has_token(account["id"]):
        raise HubError(409, "signed_out", "Add a token to this account first.")
    try:
        found = await call(_tracker(request, store, account))
    except (TrackerDown, TrackerRefused) as exc:
        if isinstance(exc, TrackerRefused) and exc.status in (401, 403):
            store.update_account(account["id"], error="token_refused")
        raise _upstream(exc, "The tracker could not be asked") from exc
    if account.get("error"):
        store.update_account(account["id"], error="")
    return found


# --- Accounts --------------------------------------------------------------------------------


@router.get("/dev/trackers")
async def list_trackers(request: Request, _me: AppDevice) -> Response:
    store = _store(request)
    return respond(
        request,
        {
            "providers": [cls.describe() for cls in trackers.TRACKERS.values()],
            "accounts": [store.account_json(a) for a in store.accounts],
        },
    )


@router.post("/dev/trackers")
async def add_tracker(request: Request, _me: AppDevice) -> Response:
    store = _store(request)
    body = await read_json(request)
    kind = body.get("provider")
    if kind not in trackers.TRACKERS:
        raise invalid("provider", f"provider is one of {', '.join(trackers.TRACKERS)}.")
    cls = trackers.TRACKERS[kind]
    host = cls.default_host
    if cls.needs_site:
        try:
            host = trackers.clean_site(body.get("site"))
        except ValueError as exc:
            raise invalid("site", str(exc)) from None
    email = _email(body) if cls.needs_email else ""
    token = _token(body)
    write = bool(_bool(body, "write"))

    async def create() -> tuple[int, Any]:
        probe = trackers.tracker(kind, _http(request), host, token, email)
        try:
            login = await probe.whoami()
        except TrackerRefused as exc:
            if exc.status in (401, 403):
                raise invalid("token", f"{cls.label} did not accept this token.") from exc
            raise _upstream(exc, f"{cls.label} could not be asked") from exc
        except TrackerDown as exc:
            raise _upstream(exc, f"{cls.label} could not be asked") from exc
        try:
            account = store.add_account(
                kind, host=host, email=email, login=login, token=token, write=write
            )
        except KeyError:
            raise HubError(409, "exists", "This account is already added.") from None
        except OverflowError as exc:
            raise HubError(409, "too_many", str(exc)) from None
        return 201, {"account": store.account_json(account)}

    return await idempotent(request, "dev-trackers", create, body)


@router.put("/dev/trackers/{ident}")
async def update_tracker(ident: str, request: Request, _me: AppDevice) -> Response:
    store = _store(request)
    account = _account(store, ident)
    body = await read_json(request)
    changes: dict[str, Any] = {key: _bool(body, key) for key in ("paused", "write")}
    if "token" in body:
        token = _token(body)
        probe = trackers.tracker(
            account["provider"],
            _http(request),
            account["host"],
            token,
            account.get("email") or "",
        )
        try:
            changes["login"] = await probe.whoami()
        except TrackerRefused as exc:
            raise invalid("token", "The tracker did not accept this token.") from exc
        except TrackerDown as exc:
            raise _upstream(exc, "The tracker could not be asked") from exc
        store.set_token(ident, token)
        changes["error"] = ""
    store.update_account(ident, **changes)
    return respond(request, {"account": store.account_json(account)})


@router.delete("/dev/trackers/{ident}")
async def remove_tracker(ident: str, request: Request, _me: AppDevice) -> Response:
    store = _store(request)
    _account(store, ident)
    store.remove_account(ident)
    return no_content()


# --- What is followed ------------------------------------------------------------------------


@router.get("/dev/trackers/{ident}/scopes")
async def tracker_scopes(ident: str, request: Request, _me: AppDevice) -> Response:
    """The teams or projects the account reaches, each with whether it is followed."""
    store = _store(request)
    account = _account(store, ident)
    found: list[Scope] = await _asked(request, store, account, lambda t: t.scopes())
    followed = {s["id"] for s in account["scopes"]}
    rows = [{**s.as_json(), "followed": s.id in followed} for s in found]
    return respond(request, {"scopes": rows, "account": store.account_json(account)})


@router.put("/dev/trackers/{ident}/follow")
async def follow_scopes(ident: str, request: Request, _me: AppDevice) -> Response:
    """Replaces what the account follows with ``{"scopes": [id, ...]}``, each id one of
    what the tracker lists: a name is never taken from the app."""
    store = _store(request)
    account = _account(store, ident)
    body = await read_json(request)
    wanted = body.get("scopes")
    if not isinstance(wanted, list) or not all(isinstance(w, str) for w in wanted):
        raise invalid("scopes", "scopes is a list of ids.")
    if len(set(wanted)) > trackers.SCOPES_KEPT:
        raise invalid("scopes", f"At most {trackers.SCOPES_KEPT} at once.")
    found: list[Scope] = await _asked(request, store, account, lambda t: t.scopes())
    by_id = {s.id: s for s in found}
    unknown = [w for w in wanted if w not in by_id]
    if unknown:
        raise invalid("scopes", f"Not reached by this account: {', '.join(unknown[:5])}.")
    chosen = [by_id[w] for w in dict.fromkeys(wanted)]
    store.set_followed(ident, chosen)
    return respond(request, {"account": store.account_json(account)})


# --- Issues ----------------------------------------------------------------------------------


@router.get("/dev/trackers/issues")
async def list_issues(request: Request, _me: AppDevice) -> Response:
    """The open issues of every followed team and project, newest change first; one account
    that fails is told in ``errors`` and the others still answer."""
    store = _store(request)
    live = [a for a in store.accounts if not a.get("paused") and a["scopes"]]

    async def read(account: dict[str, Any]) -> tuple[dict[str, Any], list[trackers.Issue] | str]:
        ids = [s["id"] for s in account["scopes"]]
        try:
            return account, await _asked(request, store, account, lambda t: t.issues(ids))
        except HubError as exc:
            return account, exc.code

    rows: list[dict[str, Any]] = []
    errors: list[dict[str, str]] = []
    for account, found in await asyncio.gather(*(read(a) for a in live)):
        if isinstance(found, str):
            errors.append({"account": account["id"], "code": found})
            continue
        rows.extend(i.as_json(account["id"]) | {"write": bool(account.get("write"))} for i in found)
    rows.sort(key=lambda r: r["updated"] or "", reverse=True)
    return respond(
        request,
        {
            "issues": rows,
            "errors": errors,
            "accounts": [store.account_json(a) for a in store.accounts],
        },
    )


def _ref(ref: str) -> str:
    try:
        return trackers.valid_ref(ref)
    except ValueError:
        raise not_found("No such issue.") from None


@router.get("/dev/trackers/{ident}/issues/{ref}/states")
async def issue_states(ident: str, ref: str, request: Request, _me: AppDevice) -> Response:
    """The statuses the issue may move to."""
    store = _store(request)
    account = _account(store, ident)
    ref = _ref(ref)
    found = await _asked(request, store, account, lambda t: t.states(ref))
    return respond(request, {"states": [s.as_json() for s in found]})


@router.put("/dev/trackers/{ident}/issues/{ref}/status")
async def set_status(ident: str, ref: str, request: Request, _me: AppDevice) -> Response:
    store = _store(request)
    account = _account(store, ident)
    ref = _ref(ref)
    body = await read_json(request)
    state = body.get("state")
    if not isinstance(state, str) or not state or len(state) > 80:
        raise invalid("state", "state is the id of a status the issue may move to.")
    if not account.get("write"):
        raise HubError(
            409, "write_off", "This account may not change issues: allow actions for it first."
        )
    allowed = await _asked(request, store, account, lambda t: t.states(ref))
    if state not in {s.id for s in allowed}:
        raise invalid("state", "The issue cannot move to that status.")
    issue = await _asked(request, store, account, lambda t: t.set_status(ref, state))
    if (watch := getattr(request.app.state, "tracker_watch", None)) is not None:
        watch.own(ident, issue)
    return respond(
        request,
        {"issue": issue.as_json(ident) | {"write": True} if issue is not None else None},
    )


@router.get("/dev/trackers/{ident}/issues/{ref}/start")
async def issue_start(ident: str, ref: str, request: Request, _me: AppDevice) -> Response:
    """What "Start a session" from this issue begins with: the issue as it is now and a
    ``source`` for ``POST /sessions/remote/start`` (§8.4). Its ``body`` is the issue's text,
    third-party words the session only ever gets quoted as data, shown to the user to edit
    before it goes."""
    store = _store(request)
    account = _account(store, ident)
    ref = _ref(ref)
    issue, description = await _asked(request, store, account, lambda t: t.read(ref))
    number = re.search(r"(\d{1,9})$", issue.key)
    if number is None or int(number[1]) == 0:
        raise HubError(409, "no_number", "This issue has no number a session can name.")
    source = {
        "kind": "issue",
        "number": int(number[1]),
        "url": issue.url,
        "title": issue.title,
        "tracker": account["provider"],
        "key": issue.key,
        "body": description,
    }
    return respond(
        request,
        {"issue": issue.as_json(ident) | {"write": bool(account.get("write"))}, "source": source},
    )
