"""The worktrees a computer's runner made, managed from the apps (docs/hub-api.md §8.13,
feature ``sessions_worktrees``): the list with each one's size, last activity and git state,
"Remove now", and "Delete branch" for a branch the runner kept (runner 1.14).

The hub never sends a path, a branch name or a command: a request names a worktree or a branch
by the id its runner gave it, and the runner re-checks everything on its side (its own record,
the folder it made them in, its own switch ``manage``). Requests and the latest inventory live
in memory: after a restart the app asks for a fresh list.
"""

from __future__ import annotations

import json
import re
import uuid
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.hub import (
    _MACHINE,
    ROUTE,
    HubError,
    hub_store,
    invalid,
    not_found,
    read_json,
    require_device,
    respond,
)
from lineup_agent.hub_computers import is_older
from lineup_agent.hub_passkeys import positions_refusal
from lineup_agent.hub_sessions import session_store
from lineup_agent.hub_store import Device, iso

router = APIRouter(prefix=ROUTE, include_in_schema=False)
AppDevice = Annotated[Device, Depends(require_device("app"))]
RunnerDevice = Annotated[Device, Depends(require_device("runner"))]

# The first runner that lists and removes worktrees on request.
WORKTREES_RUNNER = "1.14"
ONLINE_WITHIN = timedelta(seconds=90)
KINDS = ("list", "remove", "delete_branch")
RESULTS = ("done", "failed", "refused")
STATES = ("queued", "sent", *RESULTS, "expired")
CODES = (
    "manage_off",
    "not_found",
    "busy",
    "open_session",
    "locked",
    "other_branch",
    "unknown",
    "needs_force",
    "archive_failed",
    "git_refused",
    "checked_out",
    "invalid",
    "error",
)
# A request waits this long for its runner to take it, then this long for its answer (a size
# walk and an archive script can take minutes).
QUEUE_WAIT = timedelta(seconds=90)
ANSWER_WAIT = timedelta(minutes=12)
KEPT_REQUESTS = 12
MAX_ITEMS = 300
_WORKTREE_ID = re.compile(r"wt_[0-9a-f]{16}")
_BRANCH_ID = re.compile(r"br_[0-9a-f]{16}")
_REQUEST_ID = re.compile(r"wm_[0-9a-f]{16}")
_LOCAL = (
    "clean",
    "uncommitted",
    "ignored_files",
    "unpushed",
    "open_session",
    "other_branch",
    "locked",
    "unknown",
)
_UNTRUSTED = {
    "untrusted_pairing": "This device was paired with a code from a browser: it never removes "
    "work. Use the iPhone or Mac app.",
    "no_passkey": "This browser has no passkey: removing work stays in the Apple app.",
    "passkey_required": "Removing work needs a passkey check on this browser.",
}


def _now() -> datetime:
    return datetime.now(UTC)


def _count(value: Any) -> int | None:
    ok = isinstance(value, int) and not isinstance(value, bool) and value >= 0
    return value if ok else None


def _line(value: Any, limit: int) -> str | None:
    if not isinstance(value, str):
        return None
    text = "".join(c for c in value if c.isprintable()).strip()
    return text[:limit] or None


def _worktree(item: Any) -> dict[str, Any] | None:
    if not isinstance(item, dict) or not _WORKTREE_ID.fullmatch(str(item.get("id"))):
        return None
    sessions = item.get("sessions")
    local = item.get("local")
    archive = item.get("archive")
    return {
        "id": item["id"],
        "repo": _line(item.get("repo"), 100) or "",
        "branch": _line(item.get("branch"), 200) or "",
        "name": _line(item.get("name"), 200) or "",
        "sessions": [s for s in sessions if isinstance(s, str)][:50]
        if isinstance(sessions, list)
        else [],
        "size_bytes": _count(item.get("size_bytes")),
        "size_complete": item.get("size_complete") is True,
        "last_activity": _line(item.get("last_activity"), 40),
        "local": local if local in _LOCAL else "unknown",
        "uncommitted": _count(item.get("uncommitted")),
        "unpushed": _count(item.get("unpushed")),
        "ignored_files": _count(item.get("ignored_files")),
        "made_branch": item.get("made_branch") is True,
        "archive": archive if archive in ("pending", "failed", "timeout") else None,
    }


def _branch(item: Any) -> dict[str, Any] | None:
    if not isinstance(item, dict) or not _BRANCH_ID.fullmatch(str(item.get("id"))):
        return None
    return {
        "id": item["id"],
        "repo": _line(item.get("repo"), 100) or "",
        "branch": _line(item.get("branch"), 200) or "",
        "commits": _count(item.get("commits")) or 0,
    }


def inventory_of(value: Any) -> dict[str, Any]:
    """What a runner listed, cleaned: bad items are left out, never the whole list."""
    found = value if isinstance(value, dict) else {}
    worktrees = [_worktree(i) for i in (found.get("worktrees") or [])[:MAX_ITEMS]]
    branches = [_branch(i) for i in (found.get("branches") or [])[:MAX_ITEMS]]
    return {
        "worktrees": [w for w in worktrees if w],
        "branches": [b for b in branches if b],
    }


class WorktreeRequests:
    """The apps' requests until their runner answers, each computer's latest inventory, and
    the computer's own switch for manual removal as its last poll said it."""

    def __init__(self) -> None:
        self.requests: dict[str, dict[str, Any]] = {}
        self.inventories: dict[str, dict[str, Any]] = {}
        self.manage: dict[str, str] = {}

    def noted(self, machine: str, manage: Any) -> None:
        if manage in ("on", "off"):
            self.manage[machine] = manage

    def expire(self) -> None:
        now = _now()
        for item in self.requests.values():
            if item["state"] == "queued" and item["created"] < now - QUEUE_WAIT:
                item.update(state="expired", detail="Its runner did not take it in time.")
            elif item["state"] == "sent" and item["created"] < now - ANSWER_WAIT:
                item.update(state="expired", detail="Its runner did not answer in time.")
        for key in [k for k, i in self.requests.items() if i["created"] < now - ANSWER_WAIT * 4]:
            del self.requests[key]

    def add(
        self, machine: str, kind: str, target: str | None, force: bool = False
    ) -> dict[str, Any]:
        """A request, or the one for the same thing still waiting."""
        self.expire()
        for item in self.requests.values():
            same = (item["machine"], item["kind"], item["target"]) == (machine, kind, target)
            if same and item["state"] in ("queued", "sent"):
                return item
        request_id = "wm_" + uuid.uuid4().hex[:16]
        self.requests[request_id] = {
            "id": request_id,
            "machine": machine,
            "kind": kind,
            "target": target,
            "force": force,
            "state": "queued",
            "code": None,
            "detail": None,
            "freed_bytes": None,
            "lost": None,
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
                        "kind": item["kind"],
                        "target": item["target"],
                        "force": item["force"],
                    }
                )
        return taken

    def answered(self, machine: str, request_id: str, body: dict[str, Any]) -> None:
        item = self.requests.get(request_id)
        if item is None or item["machine"] != machine or item["state"] not in ("queued", "sent"):
            return
        result = body["result"]
        item.update(
            state=result,
            code=body.get("code"),
            detail=body.get("detail"),
            freed_bytes=body.get("freed_bytes"),
            lost=body.get("lost"),
        )
        if item["kind"] == "list" and result == "done":
            self.inventories[machine] = {**body["inventory"], "reported_at": iso(_now())}
        elif result == "done":
            self._forget(machine, item, body)

    def _forget(self, machine: str, item: dict[str, Any], body: dict[str, Any]) -> None:
        """A removal that worked leaves the list at once; a kept branch asks for a fresh one."""
        found = self.inventories.get(machine)
        if found is not None:
            key = "worktrees" if item["kind"] == "remove" else "branches"
            found[key] = [i for i in found[key] if i["id"] != item["target"]]
        if body.get("branch_kept") is True:
            self.add(machine, "list", None)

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
        "freed_bytes": item["freed_bytes"],
        "lost": item["lost"],
        "created_at": iso(item["created"]),
    }


def requests_of(request: Request) -> WorktreeRequests:
    found: WorktreeRequests | None = getattr(request.app.state, "hub_worktree_requests", None)
    if found is None:
        found = WorktreeRequests()
        request.app.state.hub_worktree_requests = found
    return found


def _runners(request: Request) -> set[str]:
    return {
        device.machine
        for device in hub_store(request).devices()
        if device.kind == "runner" and device.revoked_at is None and device.machine
    }


def _runner_row(request: Request, machine: str) -> Any:
    store = session_store(request)
    with store.lock:
        return store.db.execute(
            "SELECT runner_version, last_poll_at FROM remote_machines WHERE machine = ?",
            (machine,),
        ).fetchone()


def _runner_state(request: Request, machine: str, row: Any) -> str:
    """``ready``, ``needs_update`` (older than 1.14), ``offline`` or ``none`` (no runner)."""
    if row is None or machine not in _runners(request):
        return "none"
    if row["runner_version"] and is_older(row["runner_version"], WORKTREES_RUNNER):
        return "needs_update"
    if not row["last_poll_at"] or row["last_poll_at"] < iso(_now() - ONLINE_WITHIN):
        return "offline"
    return "ready"


def _machine(request: Request, machine: str) -> tuple[str, Any]:
    if not _MACHINE.fullmatch(machine):
        raise not_found("No such computer.")
    row = _runner_row(request, machine)
    if row is None:
        raise not_found("No such computer.")
    return _runner_state(request, machine, row), row


def _previews(request: Request, machine: str) -> dict[str, dict[str, Any]]:
    """What the clean-up preview knows of each worktree: its pull requests and why it is kept."""
    store = session_store(request)
    with store.lock:
        rows = store.db.execute(
            "SELECT id, prs, kept FROM remote_cleanup WHERE machine = ?", (machine,)
        ).fetchall()
    found = {}
    for row in rows:
        try:
            prs = json.loads(row["prs"] or "[]")
        except ValueError:
            prs = []
        found[row["id"]] = {"prs": prs if isinstance(prs, list) else [], "kept": row["kept"]}
    return found


def _view(request: Request, machine: str) -> dict[str, Any]:
    state, row = _machine(request, machine)
    held = requests_of(request)
    inventory = held.inventories.get(machine)
    previews = _previews(request, machine)
    worktrees = (
        [{**w, **previews.get(w["id"], {"prs": [], "kept": None})} for w in inventory["worktrees"]]
        if inventory
        else []
    )
    return {
        "machine": machine,
        "runner": state,
        "runner_version": row["runner_version"],
        "manage": held.manage.get(machine),
        "reported_at": inventory["reported_at"] if inventory else None,
        "worktrees": worktrees,
        "branches": inventory["branches"] if inventory else [],
        "requests": held.recent(machine),
    }


def _ready(request: Request, machine: str) -> WorktreeRequests:
    state, _ = _machine(request, machine)
    if state == "needs_update":
        raise HubError(
            409,
            "runner_too_old",
            f"The runner of {machine} is too old: update it to manage worktrees.",
        )
    if state != "ready":
        raise HubError(409, "runner_offline", f"{machine} is not online.")
    return requests_of(request)


def check_trusted(request: Request, device: Device) -> None:
    refusal = positions_refusal(request, device)
    if refusal is not None:
        raise HubError(403, refusal.code, _UNTRUSTED.get(refusal.code, refusal.detail))


@router.get("/sessions/computers/{machine}/worktrees")
async def get_worktrees(machine: str, request: Request, _: AppDevice) -> Response:
    """The computer's worktrees as its runner last listed them, its kept branches, and the
    latest requests with how they went (the app polls this after one)."""
    return respond(request, await run_in_threadpool(_view, request, machine))


@router.post("/sessions/computers/{machine}/worktrees/refresh")
async def refresh_worktrees(machine: str, request: Request, _: AppDevice) -> Response:
    """Asks the computer's runner to list its worktrees again (size and git state included)."""
    held = await run_in_threadpool(_ready, request, machine)
    found = held.add(machine, "list", None)
    return respond(request, {"request": request_json(found)}, 202)


@router.post("/sessions/computers/{machine}/worktrees/{worktree_id}/remove")
async def remove_worktree(
    machine: str, worktree_id: str, request: Request, device: AppDevice
) -> Response:
    """Remove now: the folder's archive script, then the worktree. ``force`` removes one with
    work that would be lost (the runner says what with ``needs_force``). A trusted device only,
    forced or not: the folder's archive script runs on the computer."""
    if not _WORKTREE_ID.fullmatch(worktree_id):
        raise not_found("No such worktree.")
    body = await read_json(request)
    if body.get("confirmed") is not True:
        raise invalid("confirmed", "confirmed is true once the user confirmed the removal.")
    force = body.get("force", False)
    if not isinstance(force, bool):
        raise invalid("force", "force is true or false.")
    check_trusted(request, device)
    held = await run_in_threadpool(_ready, request, machine)
    found = held.add(machine, "remove", worktree_id, force)
    return respond(request, {"request": request_json(found)}, 202)


@router.post("/sessions/computers/{machine}/branches/{branch_id}/delete")
async def delete_branch(
    machine: str, branch_id: str, request: Request, device: AppDevice
) -> Response:
    """Delete branch: a branch the runner made and kept for its unmerged commits. A trusted
    device only: those commits are gone with it."""
    if not _BRANCH_ID.fullmatch(branch_id):
        raise not_found("No such branch.")
    body = await read_json(request)
    if body.get("confirmed") is not True:
        raise invalid("confirmed", "confirmed is true once the user confirmed the deletion.")
    check_trusted(request, device)
    held = await run_in_threadpool(_ready, request, machine)
    found = held.add(machine, "delete_branch", branch_id)
    return respond(request, {"request": request_json(found)}, 202)


@router.post("/sessions/remote/runner/worktree-requests/{request_id}")
async def runner_answer(request_id: str, request: Request, device: RunnerDevice) -> Response:
    """The runner's answer to a request: ``done``, ``refused`` or ``failed``."""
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
    freed = _count(body.get("freed_bytes"))
    lost = body.get("lost")
    clean: dict[str, Any] = {
        "result": result,
        "code": code if code in CODES else None,
        "detail": _line(body.get("detail"), 300),
        "freed_bytes": freed,
        "lost": {k: _count(lost.get(k)) for k in ("uncommitted", "unpushed", "ignored_files")}
        if isinstance(lost, dict)
        else None,
        "branch_kept": body.get("branch_kept") is True,
        "inventory": inventory_of(body.get("inventory")),
    }
    requests_of(request).answered(machine, request_id, clean)
    return respond(request, {"kept": True})
