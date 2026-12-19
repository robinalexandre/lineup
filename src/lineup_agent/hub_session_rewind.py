"""Rewinding a session to a message and forking it, for the apps (docs/hub-api.md §8.25, feature
``sessions_rewind``), all through the session's own computer (runner 1.23).

"Rewind to here": the conversation continues from before one of the user's messages (Claude
Code's own resume-at-a-message; the later messages stay in its transcript, on a branch nothing
follows, and this hub stops listing them), and the files of the folder may go back to what they
were before that message, from the snapshot the runner kept then. Putting files back is destructive,
so it takes a trusted device, a confirmation, the list of what changes (shown first and checked
again by the runner when it is confirmed), and it keeps the files as they are now so it can be
undone. "Fork from here" starts a new session from that point (the start route, in
hub_sessions_remote.py, asks the runner here whether the point exists).

Nothing is kept for a request: it waits in memory for its runner, its answer is handed to the app
that waits for it and then dropped. The runner is the first guard (its own switches, ``rewind`` and
``rewind --files``, a folder offered to the app, never while the session works); the hub is the
second: the session has to be idle here too, the runner's lists are checked again, and the only
thing kept is which lines of a transcript the rewound conversation no longer shows.
"""

from __future__ import annotations

import asyncio
import json
import re
import uuid
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.hub import (
    ROUTE,
    HubError,
    hub_store,
    idempotent,
    invalid,
    not_found,
    read_json,
    require_device,
    respond,
)
from lineup_agent.hub_computers import is_older
from lineup_agent.hub_sessions import session_store
from lineup_agent.hub_store import Device, iso
from lineup_agent.hub_worktree_manage import ONLINE_WITHIN, _runner_row, check_trusted

router = APIRouter(prefix=ROUTE, include_in_schema=False)
AppDevice = Annotated[Device, Depends(require_device("app"))]
RunnerDevice = Annotated[Device, Depends(require_device("runner"))]

# The first runner that rewinds and forks.
REWIND_RUNNER = "1.23"
OPS = ("preview", "rewind", "restore", "fork")
RESULTS = ("done", "refused", "failed")
# What each refusal of the runner is, as the apps read it: status, code and sentence.
REFUSALS: dict[str, tuple[int, str, str]] = {
    "off": (
        409,
        "rewind_off",
        "Rewinding is off on this computer: run session_remote.py rewind allow.",
    ),
    "files_off": (
        409,
        "files_off",
        "Putting files back is off on this computer: run session_remote.py rewind --files allow.",
    ),
    "not_found": (404, "message_not_found", "This message is not in the session's transcript."),
    "not_prompt": (422, "not_a_prompt", "Only a message you sent can be rewound to."),
    "first_message": (
        409,
        "first_message",
        "Nothing came before this message to continue from: start a new session instead.",
    ),
    "too_large": (413, "too_large", "This session's transcript is too large to rewind."),
    "running": (409, "session_busy", "The session is working: stop it first."),
    "open_elsewhere": (
        409,
        "open_elsewhere",
        "The session is open in a terminal: close it there first.",
    ),
    "no_checkpoint": (409, "no_checkpoint", "No copy of the files was kept before this message."),
    "changed": (
        409,
        "changed",
        "The files changed since the list was shown: look at it again.",
    ),
    "not_allowed": (409, "not_allowed", "The session's folder is not one this computer offers."),
    "not_git": (409, "not_git", "The session's folder is not a git repository."),
    "fork_untrusted": (
        409,
        "fork_untrusted",
        "This session works on code that may come from a fork: it can be forked in its own "
        "folder only, never in a new worktree.",
    ),
    "undo_failed": (
        409,
        "undo_failed",
        "The files as they are now could not be kept first, so nothing was changed.",
    ),
    "invalid": (422, "invalid", "The runner refused this request."),
    "failed": (502, "failed", "The computer could not do it."),
}
CODES = tuple(REFUSALS)
LIST_MAX = 300
PATH_CHARS = 300
QUEUE_WAIT = timedelta(seconds=45)
ANSWER_WAIT = timedelta(seconds=60)
APP_WAIT = 55
_SESSION_ID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
_MESSAGE_UUID = _SESSION_ID
_REQUEST_ID = re.compile(r"rw_[0-9a-f]{16}")
_DIGEST = re.compile(r"[0-9a-f]{64}")


def _now() -> datetime:
    return datetime.now(UTC)


def clean_path(value: Any) -> str | None:
    """A path as the runner lists it: relative, with ``/``, no ``..``, no control character."""
    if not isinstance(value, str) or not value or len(value) > PATH_CHARS or value != value.strip():
        return None
    if "\\" in value or any(ord(c) < 32 or ord(c) == 127 for c in value):
        return None
    if value.startswith("/") or (len(value) > 1 and value[1] == ":"):
        return None
    if any(part in ("", ".", "..") for part in value.split("/")):
        return None
    return value


def _count(value: Any) -> int:
    return value if isinstance(value, int) and not isinstance(value, bool) and value >= 0 else 0


def _changes(value: Any) -> list[dict[str, str]]:
    found: list[dict[str, str]] = []
    for item in value if isinstance(value, list) else []:
        path = clean_path(item.get("path") if isinstance(item, dict) else None)
        action = item.get("action") if isinstance(item, dict) else None
        if path and action in ("restore", "delete"):
            found.append({"path": path, "action": action})
        if len(found) >= LIST_MAX:
            break
    return found


def listing_of(value: Any) -> dict[str, Any]:
    """A list of changes as the runner gave it, checked again: plain paths, a known action,
    a count and the digest that confirms it."""
    raw = value if isinstance(value, dict) else {}
    digest = raw.get("digest")
    return {
        "changes": _changes(raw.get("changes")),
        "total": _count(raw.get("total")),
        "digest": digest if isinstance(digest, str) and _DIGEST.fullmatch(digest) else None,
    }


def preview_of(value: Any) -> dict[str, Any]:
    raw = value if isinstance(value, dict) else {}
    checkpoint = raw.get("checkpoint")
    kept = (
        {"n": _count(checkpoint.get("n")), "at": _count(checkpoint.get("at"))}
        if isinstance(checkpoint, dict) and _count(checkpoint.get("n")) > 0
        else None
    )
    files = raw.get("files") if raw.get("files") in ("ok", "none", "off") else "none"
    shown = listing_of(raw)
    if files != "ok" or shown["digest"] is None:
        files = "none" if files == "ok" else files
        shown = {"changes": [], "total": 0, "digest": None}
    busy = raw.get("busy") if raw.get("busy") in ("running", "open_elsewhere") else None
    return {"busy": busy, "files": files, "checkpoint": kept, **shown}


def result_of(value: Any) -> dict[str, Any]:
    raw = value if isinstance(value, dict) else {}
    undo = raw.get("undo")
    kept = None
    if isinstance(undo, dict) and _count(undo.get("n")) > 0:
        kept = {"n": _count(undo.get("n")), **listing_of(undo)}
    return {"restored": _count(raw.get("restored")), "undo": kept}


class RewindRequests:
    """Each computer's switches as its last poll said them, and the apps' requests until their
    runner answers. Nothing here is written to disk."""

    def __init__(self) -> None:
        self.switches: dict[str, tuple[bool, bool]] = {}
        self.requests: dict[str, dict[str, Any]] = {}

    def noted(self, machine: str, rewind: Any, files: Any) -> None:
        if rewind in ("on", "off"):
            self.switches[machine] = (rewind == "on", rewind == "on" and files == "on")

    def on(self, machine: str) -> tuple[bool, bool]:
        return self.switches.get(machine, (True, False))

    def expire(self) -> None:
        now = _now()
        for item in self.requests.values():
            late = item["created"] < now - (
                QUEUE_WAIT if item["state"] == "queued" else ANSWER_WAIT
            )
            if item["state"] in ("queued", "sent") and late:
                item.update(state="expired", args={})
        for key in [k for k, i in self.requests.items() if i["created"] < now - ANSWER_WAIT * 4]:
            del self.requests[key]

    def add(self, machine: str, session_id: str, op: str, args: dict[str, Any]) -> dict[str, Any]:
        self.expire()
        request_id = "rw_" + uuid.uuid4().hex[:16]
        self.requests[request_id] = {
            "id": request_id,
            "machine": machine,
            "session_id": session_id,
            "op": op,
            "args": args,
            "state": "queued",
            "code": None,
            "data": None,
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
                taken.append(
                    {
                        "id": item["id"],
                        "session_id": item["session_id"],
                        "op": item["op"],
                        **item["args"],
                    }
                )
        return taken

    def answered(
        self, machine: str, request_id: str, result: str, code: str | None, data: Any
    ) -> None:
        item = self.requests.get(request_id)
        if item is None or item["machine"] != machine or item["state"] not in ("queued", "sent"):
            return
        item.update(state=result, code=code, data=data, args={})

    def drop(self, request_id: str) -> None:
        self.requests.pop(request_id, None)


def state_of(request: Request) -> RewindRequests:
    found: RewindRequests | None = getattr(request.app.state, "hub_rewind_requests", None)
    if found is None:
        found = RewindRequests()
        request.app.state.hub_rewind_requests = found
    return found


AGENT_NAMES = {
    "claude": "Claude Code",
    "codex": "Codex",
    "gemini": "Gemini CLI",
    "opencode": "OpenCode",
    "copilot": "GitHub Copilot CLI",
    "cursor": "Cursor CLI",
}


def _json_list(raw: Any) -> list[Any]:
    try:
        found = json.loads(raw) if isinstance(raw, str) else None
    except ValueError:
        return []
    return found if isinstance(found, list) else []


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


def _runners(request: Request) -> set[str]:
    return {
        d.machine
        for d in hub_store(request).devices()
        if d.kind == "runner" and d.revoked_at is None and d.machine
    }


def ready(request: Request, session_id: str) -> str:
    """The session's computer when its runner can rewind it now, else the error that says
    why: an agent that cannot, a runner too old, offline or switched off."""
    machine, agent = _owner(request, session_id)
    row = _runner_row(request, machine)
    if row is None or machine not in _runners(request):
        raise HubError(409, "runner_offline", f"{machine} has no runner paired.")
    if not row["last_poll_at"] or row["last_poll_at"] < iso(_now() - ONLINE_WITHIN):
        raise HubError(409, "runner_offline", f"{machine} is not online.")
    if row["runner_version"] and is_older(row["runner_version"], REWIND_RUNNER):
        raise HubError(409, "runner_too_old", f"The runner of {machine} is too old: update it.")
    store = session_store(request)
    with store.lock:
        machine_row = store.db.execute(
            "SELECT * FROM remote_machines WHERE machine = ?", (machine,)
        ).fetchone()
    # A runner that reports no agent (older than 1.5) runs Claude Code and cannot rewind.
    listed = _json_list(machine_row["agents"] if machine_row is not None else None)
    found = next((a for a in listed if isinstance(a, dict) and a.get("id") == agent), None)
    supports = (found or {}).get("supports")
    if not (isinstance(supports, dict) and supports.get("rewind") is True):
        name = AGENT_NAMES.get(agent, agent)
        raise HubError(
            409,
            "agent_unsupported",
            f"{name} cannot continue from an earlier message or fork a session from Lineup: "
            "only Claude Code sessions can.",
        )
    if not state_of(request).on(machine)[0]:
        raise HubError(*REFUSALS["off"])
    return machine


def idle(request: Request, session_id: str) -> None:
    """The session has no message waiting or running here."""
    store = session_store(request)
    with store.lock:
        busy = store.db.execute(
            "SELECT 1 FROM remote_commands WHERE session_id = ? AND state IN ('queued', "
            "'running') LIMIT 1",
            (session_id,),
        ).fetchone()
    if busy is not None:
        raise HubError(*REFUSALS["running"])


async def ask(
    request: Request, machine: str, session_id: str, op: str, args: dict[str, Any]
) -> Any:
    """Queues a request for the runner and waits for its answer: the data it gave, or the
    refusal as an error. The request is dropped once read."""
    held = state_of(request)
    found = held.add(machine, session_id, op, args)
    loop = asyncio.get_running_loop()
    deadline = loop.time() + APP_WAIT
    try:
        while found["state"] in ("queued", "sent") and loop.time() < deadline:
            if await request.is_disconnected():
                break
            await asyncio.sleep(0.25)
            held.expire()
        state, code, data = found["state"], found["code"], found["data"]
    finally:
        held.drop(found["id"])
    if state == "done":
        return data
    if state in ("refused", "failed"):
        status, name, detail = REFUSALS.get(code or "failed", REFUSALS["failed"])
        raise HubError(status, name, detail)
    raise HubError(504, "runner_timeout", f"{machine} did not answer in time.")


def message_uuid_of(body: dict[str, Any]) -> str:
    value = body.get("message_uuid")
    if not isinstance(value, str) or not _MESSAGE_UUID.fullmatch(value):
        raise invalid("message_uuid", "message_uuid is the id of a message you sent, a UUID.")
    return value


def fork_of(request: Request, session_id: str, message_uuid: str) -> dict[str, Any] | None:
    """What a fork's start needs of its source: where it ran, its agent, whether it holds a pull
    request head that may come from a fork, and the message's own text. None for a message this
    hub does not hold."""
    store = session_store(request)
    with store.lock:
        row = store.db.execute(
            "SELECT s.machine, s.repo, s.branch, s.agent, s.source, m.text FROM sessions s "
            "JOIN messages m ON m.session_id = s.id AND m.stream = 'main' AND m.uuid = ? "
            "AND m.role = 'user' AND m.kind = 'prompt' WHERE s.id = ?",
            (message_uuid, session_id),
        ).fetchone()
    if row is None:
        return None
    try:
        origin = json.loads(row["source"]) if row["source"] else None
    except ValueError:
        origin = None
    return {
        "machine": row["machine"],
        "repo": row["repo"],
        "branch": row["branch"],
        "agent": row["agent"] or "claude",
        # A pull request head that may come from a fork, or any ``pr/`` branch: the code and
        # the transcript hold text from elsewhere.
        "untrusted": (isinstance(origin, dict) and origin.get("fork") is True)
        or str(row["branch"] or "").startswith("pr/"),
        "text": row["text"] or "",
    }


def keep_untrusted(request: Request, new_id: str, old_id: str) -> None:
    """The fork of a session on code that may come from a fork is marked as one: it keeps the
    source's own record when it has one, so a fork of that fork is untrusted too."""
    store = session_store(request)
    with store.lock, store.db:
        row = store.db.execute("SELECT source FROM sessions WHERE id = ?", (old_id,)).fetchone()
        try:
            known = json.loads(row["source"]) if row is not None and row["source"] else {}
        except ValueError:
            known = {}
        kept = {**(known if isinstance(known, dict) else {}), "fork": True}
        store.db.execute("UPDATE sessions SET source = ? WHERE id = ?", (json.dumps(kept), new_id))


def hide_rewound(request: Request, session_id: str, message_uuid: str) -> None:
    """The lines of the main transcript from the rewound message to the last one this hub holds
    are no longer listed: Claude Code keeps them in its file, but the conversation goes on from
    before them."""
    store = session_store(request)
    with store.lock, store.db:
        first = store.db.execute(
            "SELECT MIN(line) AS line FROM messages WHERE session_id = ? AND stream = 'main' "
            "AND uuid = ?",
            (session_id, message_uuid),
        ).fetchone()
        last = store.db.execute(
            "SELECT next_line FROM streams WHERE session_id = ? AND stream = 'main'",
            (session_id,),
        ).fetchone()
        if first is None or first["line"] is None or last is None:
            return
        if last["next_line"] >= first["line"]:
            store.db.execute(
                "INSERT INTO session_rewinds (session_id, from_line, to_line, created_at) "
                "VALUES (?, ?, ?, ?)",
                (session_id, first["line"], last["next_line"], iso(_now())),
            )


# --- The apps' routes ----------------------------------------------------------------------


@router.post("/sessions/{session_id}/rewind/preview")
async def preview(session_id: str, request: Request, _: AppDevice) -> Response:
    """Whether the session can be rewound to this message now and what putting its files back
    would change, read on its computer; nothing is changed."""
    body = await read_json(request)
    message_uuid = message_uuid_of(body)
    machine = await run_in_threadpool(ready, request, session_id)
    data = await ask(request, machine, session_id, "preview", {"message_uuid": message_uuid})
    shown = preview_of(data)
    if shown["busy"] is None:
        try:
            await run_in_threadpool(idle, request, session_id)
        except HubError:
            shown["busy"] = "running"
    return respond(request, {"session_id": session_id, "message_uuid": message_uuid, **shown})


@router.post("/sessions/{session_id}/rewind")
async def rewind(session_id: str, request: Request, device: AppDevice) -> Response:
    """Continues the session from before this message. With ``restore_files`` the folder's files
    go back to what they were before it: only after a confirmation, with the digest of the list
    the user saw, on a trusted device, and never while the session works."""
    body = await read_json(request)
    message_uuid = message_uuid_of(body)
    restore = body.get("restore_files", False)
    if not isinstance(restore, bool):
        raise invalid("restore_files", "restore_files is true or false.")
    args: dict[str, Any] = {"message_uuid": message_uuid, "restore_files": restore}
    if restore:
        if body.get("confirmed") is not True:
            raise invalid("confirmed", "confirmed is true once the user confirmed the list.")
        digest = body.get("digest")
        if not isinstance(digest, str) or not _DIGEST.fullmatch(digest):
            raise invalid("digest", "digest is the one the preview gave with its list.")
        args["digest"] = digest
    check_trusted(request, device)
    machine = await run_in_threadpool(ready, request, session_id)
    await run_in_threadpool(idle, request, session_id)

    async def create() -> tuple[int, Any]:
        data = await ask(request, machine, session_id, "rewind", args)
        await run_in_threadpool(hide_rewound, request, session_id, message_uuid)
        return 200, {"session_id": session_id, "message_uuid": message_uuid, **result_of(data)}

    return await idempotent(request, device.id, create, body)


@router.post("/sessions/{session_id}/rewind/undo")
async def undo(session_id: str, request: Request, device: AppDevice) -> Response:
    """Puts the files back to what they were before a restore: the checkpoint it kept (``n``),
    with the digest of its list, after a confirmation, on a trusted device."""
    body = await read_json(request)
    number = body.get("checkpoint")
    if not isinstance(number, int) or isinstance(number, bool) or number < 1:
        raise invalid("checkpoint", "checkpoint is the number the restore gave as its undo.")
    digest = body.get("digest")
    if not isinstance(digest, str) or not _DIGEST.fullmatch(digest):
        raise invalid("digest", "digest is the one the restore gave with its list.")
    if body.get("confirmed") is not True:
        raise invalid("confirmed", "confirmed is true once the user confirmed the list.")
    check_trusted(request, device)
    machine = await run_in_threadpool(ready, request, session_id)
    await run_in_threadpool(idle, request, session_id)

    async def create() -> tuple[int, Any]:
        data = await ask(
            request, machine, session_id, "restore", {"checkpoint": number, "digest": digest}
        )
        return 200, {"session_id": session_id, **result_of(data)}

    return await idempotent(request, device.id, create, body)


# --- The runner's route --------------------------------------------------------------------


@router.post("/sessions/remote/runner/rewind-requests/{request_id}")
async def runner_answer(request_id: str, request: Request, device: RunnerDevice) -> Response:
    """The runner's answer to a request: ``done`` with its data, ``refused`` or ``failed``."""
    body = await read_json(request, 1024 * 1024)
    machine = body.get("machine")
    if not device.machine or machine != device.machine:
        raise invalid("machine", f"This runner works for {device.machine}.")
    if not _REQUEST_ID.fullmatch(request_id):
        raise not_found("No such request.")
    result = body.get("result")
    if result not in RESULTS:
        raise invalid("result", f"result is one of {RESULTS}.")
    code = body.get("code")
    state_of(request).answered(
        machine, request_id, result, code if code in CODES else None, body.get("data")
    )
    return respond(request, {"kept": True})
