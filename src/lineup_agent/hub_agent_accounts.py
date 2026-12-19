"""The accounts of a computer's agents, from the apps (docs/hub-api.md §8.27, feature
``computers_accounts``): per agent the accounts its runner declared (each its own config home),
which one the next runs use, whether each is signed in, and a switch from a trusted device
(runner 1.23).

Accounts are declared on the computer itself and the runner tells the hub an id, the label the
user chose and whether the account is signed in: never a path, an email, a token or a file's
content. The hub keeps what its runner last said, refuses to name an id the runner did not
declare, and the runner checks it again. The latest report is kept in the sessions database; the
apps' requests live in memory, as the MCP ones do.
"""

from __future__ import annotations

import json
import re
import uuid
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.hub import ROUTE, HubError, invalid, not_found, read_json, require_device, respond
from lineup_agent.hub_agent_clis import QUEUE_WAIT, _line
from lineup_agent.hub_computers import is_older
from lineup_agent.hub_sessions import session_store
from lineup_agent.hub_store import Device, iso
from lineup_agent.hub_worktree_manage import (
    ONLINE_WITHIN,
    _machine,
    _runner_row,
    _runners,
    check_trusted,
)

router = APIRouter(prefix=ROUTE, include_in_schema=False)
AppDevice = Annotated[Device, Depends(require_device("app"))]
RunnerDevice = Annotated[Device, Depends(require_device("runner"))]

ACCOUNTS_RUNNER = "1.23"
AGENTS = ("claude", "codex")
KINDS = ("scan", "switch")
RESULTS = ("done", "failed", "refused")
CODES = ("not_found", "error", "invalid")
EVENT_KINDS = ("auto_switch", "no_account", "other")
ANSWER_WAIT = timedelta(minutes=2)
KEPT_REQUESTS = 12
MAX_ACCOUNTS = 8
MAX_EVENTS = 20
LABEL = 40
BODY_LIMIT = 64 * 1024
_ACCOUNT = re.compile(r"[a-z0-9][a-z0-9-]{0,31}")
_REQUEST_ID = re.compile(r"ac_[0-9a-f]{16}")


def _now() -> datetime:
    return datetime.now(UTC)


def _id(value: Any) -> str | None:
    return value if isinstance(value, str) and _ACCOUNT.fullmatch(value) else None


def _instant(value: Any) -> str | None:
    if not isinstance(value, str):
        return None
    try:
        moment = datetime.fromisoformat(value)
    except ValueError:
        return None
    return iso(moment) if moment.tzinfo is not None else None


def clean_view(value: Any) -> dict[str, Any] | None:
    """What a runner says of its accounts, kept to the fields the apps know: ids, labels, flags
    and instants. None when it is not a view at all."""
    if not isinstance(value, dict):
        return None
    agents = []
    for item in (value.get("agents") if isinstance(value.get("agents"), list) else [])[:2]:
        if not isinstance(item, dict) or item.get("agent") not in AGENTS:
            continue
        accounts = []
        for account in (item.get("accounts") if isinstance(item.get("accounts"), list) else [])[
            : MAX_ACCOUNTS + 1
        ]:
            ident = _id(account.get("id")) if isinstance(account, dict) else None
            if ident is None:
                continue
            label = _line(account.get("label"), LABEL)
            signed = account.get("signed_in")
            accounts.append(
                {
                    "id": ident,
                    "label": label or None,
                    "active": account.get("active") is True,
                    "signed_in": signed if isinstance(signed, bool) else None,
                    "limited_until": _instant(account.get("limited_until")),
                }
            )
        if accounts:
            agents.append({"agent": item["agent"], "accounts": accounts})
    events = []
    for event in (value.get("events") if isinstance(value.get("events"), list) else [])[
        -MAX_EVENTS:
    ]:
        at = _instant(event.get("at")) if isinstance(event, dict) else None
        if at is None:
            continue
        events.append(
            {
                "at": at,
                "kind": event.get("kind") if event.get("kind") in EVENT_KINDS else "other",
                "agent": event.get("agent") if event.get("agent") in AGENTS else None,
                "from": _id(event.get("from")),
                "to": _id(event.get("to")),
                "resets_at": _instant(event.get("resets_at")),
            }
        )
    return {"auto": value.get("auto") is True, "agents": agents, "events": events}


class AccountRequests:
    """The apps' requests until their runner answers (in memory)."""

    def __init__(self) -> None:
        self.requests: dict[str, dict[str, Any]] = {}

    def expire(self) -> None:
        now = _now()
        for item in self.requests.values():
            if item["state"] == "queued" and item["created"] < now - QUEUE_WAIT:
                item.update(state="expired", detail="Its runner did not take it in time.")
            elif item["state"] == "sent" and item["created"] < now - ANSWER_WAIT:
                item.update(state="expired", detail="Its runner did not answer in time.")
        for key in [k for k, i in self.requests.items() if i["created"] < now - ANSWER_WAIT * 4]:
            del self.requests[key]

    def add(self, machine: str, kind: str, target: str | None) -> dict[str, Any]:
        """A request, or the one for the same thing still waiting."""
        self.expire()
        for item in self.requests.values():
            same = (item["machine"], item["kind"], item["target"]) == (machine, kind, target)
            if same and item["state"] in ("queued", "sent"):
                return item
        request_id = "ac_" + uuid.uuid4().hex[:16]
        self.requests[request_id] = {
            "id": request_id,
            "machine": machine,
            "kind": kind,
            "target": target,
            "state": "queued",
            "code": None,
            "detail": None,
            "created": _now(),
        }
        return self.requests[request_id]

    def for_runner(self, machine: str) -> list[dict[str, Any]]:
        """The requests waiting for this computer's runner, handed over once."""
        self.expire()
        taken = []
        for item in self.requests.values():
            if item["machine"] == machine and item["state"] == "queued":
                item["state"] = "sent"
                taken.append({"id": item["id"], "kind": item["kind"], "target": item["target"]})
        return taken

    def answered(self, machine: str, request_id: str, body: dict[str, Any]) -> bool:
        item = self.requests.get(request_id)
        if item is None or item["machine"] != machine or item["state"] not in ("queued", "sent"):
            return False
        item.update(state=body["result"], code=body["code"], detail=body["detail"])
        return True

    def recent(self, machine: str) -> list[dict[str, Any]]:
        self.expire()
        mine = [i for i in self.requests.values() if i["machine"] == machine]
        mine.sort(key=lambda i: i["created"], reverse=True)
        return [request_json(i) for i in mine[:KEPT_REQUESTS]]


def request_json(item: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": item["id"],
        "kind": item["kind"],
        "target": item["target"],
        "state": item["state"],
        "code": item["code"],
        "detail": item["detail"],
        "created_at": iso(item["created"]),
    }


def requests_of(request: Request) -> AccountRequests:
    found: AccountRequests | None = getattr(request.app.state, "hub_account_requests", None)
    if found is None:
        found = AccountRequests()
        request.app.state.hub_account_requests = found
    return found


def keep_view(request: Request, machine: str, view: dict[str, Any]) -> None:
    store = session_store(request)
    with store.lock, store.db:
        store.db.execute(
            "INSERT INTO machine_accounts (machine, view, reported_at) VALUES (?, ?, ?) "
            "ON CONFLICT (machine) DO UPDATE SET view = excluded.view, "
            "reported_at = excluded.reported_at",
            (machine, json.dumps(view), iso(_now())),
        )


def stored_view(request: Request, machine: str) -> tuple[dict[str, Any] | None, str | None]:
    store = session_store(request)
    with store.lock:
        row = store.db.execute(
            "SELECT view, reported_at FROM machine_accounts WHERE machine = ?", (machine,)
        ).fetchone()
    if row is None:
        return None, None
    try:
        return json.loads(row["view"]), row["reported_at"]
    except ValueError:
        return None, None


def _runner_state(request: Request, machine: str) -> tuple[str, Any]:
    """``ready``, ``needs_update`` (older than 1.23), ``offline`` or ``none`` (no runner)."""
    row = _runner_row(request, machine)
    if row is None:
        raise not_found("No such computer.")
    if machine not in _runners(request):
        return "none", row
    if row["runner_version"] and is_older(row["runner_version"], ACCOUNTS_RUNNER):
        return "needs_update", row
    if not row["last_poll_at"] or row["last_poll_at"] < iso(_now() - ONLINE_WITHIN):
        return "offline", row
    return "ready", row


def _view(request: Request, machine: str) -> dict[str, Any]:
    _machine(request, machine)
    state, row = _runner_state(request, machine)
    seen, reported_at = stored_view(request, machine)
    return {
        "machine": machine,
        "runner": state,
        "runner_version": row["runner_version"],
        "reported_at": reported_at,
        "auto": seen["auto"] if seen else None,
        "agents": seen["agents"] if seen else [],
        "events": seen["events"] if seen else [],
        "requests": requests_of(request).recent(machine),
    }


def _ready(request: Request, machine: str) -> AccountRequests:
    _machine(request, machine)
    state, _ = _runner_state(request, machine)
    if state == "needs_update":
        raise HubError(
            409,
            "runner_too_old",
            f"The runner of {machine} is too old: update it to see its accounts.",
        )
    if state != "ready":
        raise HubError(409, "runner_offline", f"{machine} is not online.")
    return requests_of(request)


@router.get("/sessions/computers/{machine}/agent-accounts")
async def get_agent_accounts(machine: str, request: Request, _: AppDevice) -> Response:
    """The computer's accounts as its runner last told them, and the latest requests with how
    they went (the app polls this after one)."""
    return respond(request, await run_in_threadpool(_view, request, machine))


@router.post("/sessions/computers/{machine}/agent-accounts/refresh")
async def refresh_agent_accounts(machine: str, request: Request, _: AppDevice) -> Response:
    """Asks the runner to look at its accounts again, each agent's own sign-in status included."""
    held = await run_in_threadpool(_ready, request, machine)
    return respond(request, {"request": request_json(held.add(machine, "scan", None))}, 202)


@router.post("/sessions/computers/{machine}/agent-accounts/switch")
async def switch_agent_account(machine: str, request: Request, device: AppDevice) -> Response:
    """Makes an account the one the next runs of an agent use. A trusted device only; the id is
    one the runner last listed, and the runner checks it again. A running session is never
    touched."""
    body = await read_json(request)
    agent, account = body.get("agent"), body.get("account")
    if agent not in AGENTS:
        raise invalid("agent", f"agent is one of {AGENTS}.")
    if _id(account) is None:
        raise invalid("account", "account is an account's id.")
    check_trusted(request, device)
    held = await run_in_threadpool(_ready, request, machine)
    seen, _ = await run_in_threadpool(stored_view, request, machine)
    known = {
        a["id"]
        for item in (seen["agents"] if seen else [])
        if item["agent"] == agent
        for a in item["accounts"]
    }
    if account not in known:
        raise not_found("No such account: read the computer's accounts first.")
    found = held.add(machine, "switch", f"{agent}:{account}")
    return respond(request, {"request": request_json(found)}, 202)


@router.post("/sessions/remote/runner/account-requests/{request_id}")
async def runner_answer(request_id: str, request: Request, device: RunnerDevice) -> Response:
    """The runner's answer to a request: ``done``, ``refused`` or ``failed``, with its accounts."""
    body = await read_json(request, BODY_LIMIT)
    machine = body.get("machine")
    if not device.machine or machine != device.machine:
        raise invalid("machine", f"This runner works for {device.machine}.")
    if not _REQUEST_ID.fullmatch(request_id):
        raise not_found("No such request.")
    result = body.get("result")
    if result not in RESULTS:
        raise invalid("result", f"result is one of {RESULTS}.")
    code = body.get("code")
    clean = {
        "result": result,
        "code": code if code in CODES else None,
        "detail": _line(body.get("detail"), 100),
    }
    view = clean_view(body.get("accounts")) if "accounts" in body else None
    kept = requests_of(request).answered(machine, request_id, clean)
    if kept and view is not None:
        await run_in_threadpool(keep_view, request, machine, view)
    return respond(request, {"kept": True})


@router.post("/sessions/remote/runner/accounts")
async def runner_report(request: Request, device: RunnerDevice) -> Response:
    """The runner's own report of its accounts, unasked: an automatic switch."""
    body = await read_json(request, BODY_LIMIT)
    machine = body.get("machine")
    if not device.machine or machine != device.machine:
        raise invalid("machine", f"This runner works for {device.machine}.")
    view = clean_view(body.get("accounts"))
    if view is None:
        raise invalid("accounts", "accounts is the runner's view of its accounts.")
    await run_in_threadpool(keep_view, request, machine, view)
    return respond(request, {"kept": True})
