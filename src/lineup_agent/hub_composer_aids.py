"""What helps to write a message to a session, kept or read on the hub (docs/hub-api.md §8.26):
the `/` menu of a session's commands and skills, and the prompts the user saved per repository or
for all of them.

Neither sends anything. The menu is read on the session's own computer through the request channel
of §8.23 (runner 1.23): names, kinds and one line of description, never a file's content or a path.
A description is text somebody else wrote: it is redacted and cut here again, and an app only shows
it. Saved prompts are text kept in the hub's own database, written by a trusted device, refused
when they look like a key or a token, and judged Pro or Perso by the same rule set as the sessions
they belong to, so confidential work stays out of the Perso view and out of every push.
"""

from __future__ import annotations

import asyncio
import re
import secrets
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import redaction
from lineup_agent.coding_agents import AGENT_NAMES
from lineup_agent.hub import (
    ROUTE,
    HubError,
    hub_store,
    invalid,
    not_found,
    read_json,
    require_device,
    respond,
    visible,
)
from lineup_agent.hub_agent_mcp import requests_of
from lineup_agent.hub_computers import is_older
from lineup_agent.hub_session_rewind import _json_list
from lineup_agent.hub_sessions import session_store
from lineup_agent.hub_space import in_scope, space_scope
from lineup_agent.hub_store import Device, iso
from lineup_agent.hub_worktree_manage import ONLINE_WITHIN, _runner_row, check_trusted

router = APIRouter(prefix=ROUTE, include_in_schema=False)
AppDevice = Annotated[Device, Depends(require_device("app"))]

# The first runner that reads a session's commands and skills.
SLASH_RUNNER = "1.23"
# The character an agent takes before a command or a skill; an agent not listed has none.
TOKENS = {"claude": "/", "codex": "$"}
# Claude Code's own commands that make sense in a session run from the app: the context compacted
# and the ones that are a prompt. The interactive ones (a menu, a login, a theme) cannot work there.
BUILTINS = ("compact", "init", "review", "security-review")
FRESH_FOR = timedelta(seconds=60)
READ_WAIT = 12
# Where an item comes from, in the order the menu lists them.
SCOPE_ORDER = {"builtin": 0, "project": 1, "user": 2, "plugin": 3}

# Saved prompts: per repository and for all, how many, and how long a label and a text are.
MAX_SAVED_PER_SCOPE = 30
MAX_SAVED_SCOPES = 100
SAVED_LABEL = 40
SAVED_TEXT = 4000
_SAVED_ID = re.compile(r"sp_[0-9a-f]{8}")
_SESSION_ID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")


def _now() -> datetime:
    return datetime.now(UTC)


# --- The `/` menu ----------------------------------------------------------------------------


def _owner(request: Request, session_id: str) -> tuple[str, str]:
    """The session's computer and agent; 404 for an unknown session."""
    if not _SESSION_ID.fullmatch(session_id):
        raise not_found("No such session.")
    store = session_store(request)
    with store.lock:
        found = store.db.execute(
            "SELECT machine, agent FROM sessions WHERE id = ?", (session_id,)
        ).fetchone()
    if found is None:
        raise not_found("No such session.")
    return found["machine"], found["agent"] or "claude"


def _ready(request: Request, machine: str, agent: str) -> dict[str, Any]:
    """What the agent can do on that computer, when its runner can read the menu now; else the
    error that says why."""
    row = _runner_row(request, machine)
    runners = {
        d.machine
        for d in hub_store(request).devices()
        if d.kind == "runner" and d.revoked_at is None and d.machine
    }
    if row is None or machine not in runners:
        raise HubError(409, "runner_offline", f"{machine} has no runner paired.")
    if not row["last_poll_at"] or row["last_poll_at"] < iso(_now() - ONLINE_WITHIN):
        raise HubError(409, "runner_offline", f"{machine} is not online.")
    if row["runner_version"] and is_older(row["runner_version"], SLASH_RUNNER):
        raise HubError(409, "runner_too_old", f"The runner of {machine} is too old: update it.")
    store = session_store(request)
    with store.lock:
        machine_row = store.db.execute(
            "SELECT * FROM remote_machines WHERE machine = ?", (machine,)
        ).fetchone()
    listed = _json_list(machine_row["agents"] if machine_row is not None else None)
    found = next((a for a in listed if isinstance(a, dict) and a.get("id") == agent), None)
    supports = (found or {}).get("supports")
    if not isinstance(supports, dict) or supports.get("slash") is not True:
        name = AGENT_NAMES.get(agent, agent)
        raise HubError(409, "agent_unsupported", f"{name} has no commands to list from Lineup.")
    return supports


def _shown(
    items: list[dict[str, Any]], supports: dict[str, Any], agent: str
) -> list[dict[str, Any]]:
    builtin = (
        [
            {"name": name, "kind": "command", "scope": "builtin", "description": None}
            for name in BUILTINS
            if name != "compact" or supports.get("compact") is True
        ]
        if agent == "claude"
        else []
    )
    own = sorted(items, key=lambda i: (SCOPE_ORDER.get(i["scope"], 9), i["name"].lower()))
    return [*builtin, *own]


async def _read(request: Request, machine: str, session_id: str, agent: str) -> dict[str, Any]:
    """The session's commands and skills as its runner reads them now, waiting for its answer."""
    held = requests_of(request)
    found = held.add(machine, "commands", session_id, agent)
    loop = asyncio.get_running_loop()
    deadline = loop.time() + READ_WAIT
    while found["state"] in ("queued", "sent") and loop.time() < deadline:
        if await request.is_disconnected():
            break
        await asyncio.sleep(0.25)
        held.expire()
    if found["state"] == "done" and session_id in held.slash:
        return held.slash[session_id]
    if found["state"] in ("refused", "failed"):
        code = found["code"]
        if code == "not_allowed":
            raise HubError(
                409, "not_allowed", "The session's folder is not one this computer offers."
            )
        if code == "not_found":
            raise HubError(409, "no_folder", "This computer does not know where the session works.")
        raise HubError(502, "failed", "The computer could not read its commands.")
    raise HubError(504, "runner_timeout", f"{machine} did not answer in time.")


@router.get("/sessions/{session_id}/slash-commands")
async def get_slash(session_id: str, request: Request, _: AppDevice) -> Response:
    """The commands and skills the session's agent takes, for the `/` (Claude Code) or `$` (Codex)
    menu. An agent without a token answers an empty list and asks nothing of its computer."""
    machine, agent = await run_in_threadpool(_owner, request, session_id)
    token = TOKENS.get(agent)
    base: dict[str, Any] = {"session_id": session_id, "agent": agent, "token": token}
    if token is None:
        return respond(request, {**base, "items": [], "reported_at": None})
    supports = await run_in_threadpool(_ready, request, machine, agent)
    held = requests_of(request)
    seen = held.slash.get(session_id)
    if seen is None or seen["at"] < _now() - FRESH_FOR:
        seen = await _read(request, machine, session_id, agent)
    return respond(
        request,
        {**base, "items": _shown(seen["items"], supports, agent), "reported_at": iso(seen["at"])},
    )


# --- Saved prompts ---------------------------------------------------------------------------


def _saved_items(value: Any) -> list[dict[str, str]]:
    if not isinstance(value, list) or len(value) > MAX_SAVED_PER_SCOPE:
        raise invalid("prompts", f"prompts is a list of at most {MAX_SAVED_PER_SCOPE}.")
    items: list[dict[str, str]] = []
    for index, entry in enumerate(value):
        field = f"prompts[{index}]"
        if not isinstance(entry, dict):
            raise invalid(field, "a saved prompt is an object with a text.")
        raw = entry.get("text")
        if not isinstance(raw, str):
            raise invalid(field, "text is the prompt.")
        text = visible(raw).strip()
        if not text or len(text) > SAVED_TEXT:
            raise invalid(field, f"text is 1 to {SAVED_TEXT} characters.")
        label = entry.get("label")
        if label is not None and not isinstance(label, str):
            raise invalid(field, "label is text.")
        named = visible(label or "").strip() or text
        label = " ".join(named.splitlines()[0].split())[:SAVED_LABEL]
        if redaction.holds_secret(text) or redaction.holds_secret(label):
            raise HubError(
                422, "secret", "This looks like a key or a token: nothing was saved.", field=field
            )
        given = entry.get("id")
        if given is not None and (not isinstance(given, str) or not _SAVED_ID.fullmatch(given)):
            raise invalid(field, "id is the one the hub gave.")
        taken = {item["id"] for item in items}
        item_id = given if given and given not in taken else f"sp_{secrets.token_hex(4)}"
        items.append({"id": item_id, "label": label, "text": text})
    return items


def _scope_of(body: dict[str, Any]) -> str:
    """The repository a list belongs to, or an empty text for the one that is for all."""
    repo = body.get("repo")
    if repo is None:
        return ""
    if not isinstance(repo, str) or len(repo) > 200:
        raise invalid("repo", "repo is the session's repo, at most 200 characters, or null.")
    return visible(repo).strip()


def _space(request: Request, item: dict[str, Any]) -> str:
    """The user's rule set's verdict on a prompt and its repository; Pro when there is no rule
    or it fails, so confidential work never shows as Perso."""
    rule = getattr(request.app.state, "hub_space", None)
    if rule is None:
        return "pro"
    try:
        return "perso" if rule.space("session", item) == "perso" else "pro"
    except Exception:  # noqa: BLE001 (a rule that cannot judge keeps it Pro)
        return "pro"


def _with_space(request: Request, repo: str, items: list[dict[str, str]]) -> list[dict[str, Any]]:
    return [
        {
            **item,
            "space": _space(
                request, {"repo": repo or None, "title": item["label"], "text": item["text"]}
            ),
        }
        for item in items
    ]


def _limits() -> dict[str, int]:
    return {
        "per_scope": MAX_SAVED_PER_SCOPE,
        "repos": MAX_SAVED_SCOPES,
        "text": SAVED_TEXT,
        "label": SAVED_LABEL,
    }


def saved_prompts(request: Request) -> dict[str, list[dict[str, str]]]:
    """Every list as kept, by repository (an empty name is the list for all), in kept order."""
    store = session_store(request)
    with store.lock:
        rows = store.db.execute(
            "SELECT repo, id, label, text FROM saved_prompts ORDER BY repo, position"
        ).fetchall()
    found: dict[str, list[dict[str, str]]] = {}
    for row in rows:
        found.setdefault(row["repo"], []).append(
            {"id": row["id"], "label": row["label"], "text": row["text"]}
        )
    return found


def set_saved_prompts(request: Request, repo: str, items: list[dict[str, str]]) -> None:
    store = session_store(request)
    with store.lock, store.db:
        known = {row["repo"] for row in store.db.execute("SELECT DISTINCT repo FROM saved_prompts")}
        named = known - {""}
        if items and repo and repo not in named and len(named) >= MAX_SAVED_SCOPES:
            raise HubError(409, "too_many", f"Saved prompts are kept for {MAX_SAVED_SCOPES} repos.")
        store.db.execute("DELETE FROM saved_prompts WHERE repo = ?", (repo,))
        for position, item in enumerate(items):
            store.db.execute(
                "INSERT INTO saved_prompts (repo, position, id, label, text) "
                "VALUES (?, ?, ?, ?, ?)",
                (repo, position, item["id"], item["label"], item["text"]),
            )


@router.get("/sessions/remote/saved-prompts")
async def get_saved_prompts(request: Request, _: AppDevice) -> Response:
    """The prompts kept for all repositories and for each one, in the space asked (``?space=``).
    They only fill the message box: nothing here sends one."""
    scope = space_scope(request)
    found = await run_in_threadpool(saved_prompts, request)

    def keep(repo: str) -> list[dict[str, Any]]:
        return [
            p
            for p in _with_space(request, repo, found.get(repo, []))
            if in_scope(p["space"], scope)
        ]

    repos = [
        {"repo": repo, "prompts": kept}
        for repo in sorted(found, key=str.lower)
        if repo and (kept := keep(repo))
    ]
    return respond(request, {"all": keep(""), "repos": repos, "limits": _limits()})


@router.put("/sessions/remote/saved-prompts")
async def put_saved_prompts(request: Request, device: AppDevice) -> Response:
    """One list replaced (a repository's, or the one for all with ``repo: null``), by a trusted
    app only. An empty list forgets it. A prompt that looks like a key or a token is refused."""
    check_trusted(request, device)
    body = await read_json(request)
    repo = _scope_of(body)
    if body.get("repo") is not None and not repo:
        raise invalid("repo", "repo is the session's repo, or null for all.")
    items = _saved_items(body.get("prompts"))
    await run_in_threadpool(set_saved_prompts, request, repo, items)
    return respond(
        request,
        {"repo": repo or None, "prompts": _with_space(request, repo, items), "limits": _limits()},
    )
