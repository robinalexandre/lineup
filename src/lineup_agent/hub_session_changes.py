"""A session's changes, for the apps' Changes view (docs/hub-api.md §8.12, feature
``sessions_changes``): what a session changed in its folder since its base, committed and
not, as its computer's runner reads it (runner 1.11) at the end of each message and when an
app asks; and the user's notes on those lines, kept here per session and sent to the session
as one message on the user's tap, as review notes on a PR are (hub_pr_notes.py).

The runner reads git state only, with fixed commands, and redacts each patch; this module
redacts again, cuts the patches into a PR's hunks with §7.1's caps, and checks every image it
keeps by its first bytes. A note keeps the lines it was written on and follows them across
reports: in the same list first, then in the other (a commit moves lines from one to the
other); lines no longer there make it ``outdated``.
"""

from __future__ import annotations

import asyncio
import base64
import binascii
import hashlib
import json
import logging
import os
import re
import uuid
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import hub_pr_files, hub_pr_notes, hub_session_drafts
from lineup_agent.hub import (
    ROUTE,
    HubError,
    hub_store,
    idempotent,
    invalid,
    no_content,
    not_found,
    read_json,
    require_device,
    respond,
)
from lineup_agent.hub_computers import is_older
from lineup_agent.hub_passkeys import positions_refusal
from lineup_agent.hub_sessions import clean_line, clean_text, session_store
from lineup_agent.hub_store import Device, iso
from lineup_agent.i18n import strings

log = logging.getLogger(__name__)

# This module never imports hub_sessions_remote.py, the only one that queues for a computer:
# it reads the sessions' and the runners' rows, and hands that module the diff's checks.
router = APIRouter(prefix=ROUTE, include_in_schema=False)
AppDevice = Annotated[Device, Depends(require_device("app"))]
RunnerDevice = Annotated[Device, Depends(require_device("runner"))]

# A run's diff as its runner reports it: files in the shape of a PR's (§7.1).
DIFF_FILES = 300
DIFF_PATCH = 200_000
DIFF_STATUSES = ("added", "removed", "modified", "renamed")
BASE = re.compile(r"[0-9a-f]{7,64}")
_SESSION = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
# A runner that asked within this long is online (hub_sessions_remote.ONLINE_WITHIN).
ONLINE_WITHIN = timedelta(seconds=90)

CHANGES_DIR = "session-changes"
NOTES_FILE = "session-change-notes.json"
# The first runner that reads a session's changes.
CHANGES_RUNNER = "1.11"
LISTS = ("committed", "uncommitted")
ERRORS = ("not_found", "not_allowed", "not_git")
# A report: two lists of patches (150 000 characters at most) and a few images.
CHANGES_LIMIT = 4 * 1024 * 1024
IMAGES = 6
IMAGE_BYTES = 300_000
# Sessions whose latest changes are kept; the oldest go first.
KEPT_SESSIONS = 200
# A request waits this long for its runner to take it, then this long for its answer.
REQUEST_QUEUE = timedelta(seconds=60)
REQUEST_ANSWER = timedelta(seconds=120)
REFRESH_WAIT = 20
_REQUEST_ID = re.compile(r"ch_[0-9a-f]{16}")


def _now() -> datetime:
    return datetime.now(UTC)


def image_type(data: bytes) -> str | None:
    """The image type its first bytes say."""
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if data.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if data.startswith((b"GIF87a", b"GIF89a")):
        return "image/gif"
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    return None


def runner_diff(value: Any) -> dict[str, Any]:
    """A diff as a runner reports it (a race run's, runner 1.6; a session's changes, 1.11),
    redacted here again and cut into the hunks of a PR's files (§7.1), so the apps show all
    alike."""
    if not isinstance(value, dict):
        raise invalid("diff", "diff is an object.")
    base = value.get("base")
    if base is not None and (not isinstance(base, str) or not BASE.fullmatch(base)):
        raise invalid("diff.base", "base is the commit the run started from.")
    raw = value.get("files")
    if not isinstance(raw, list) or len(raw) > DIFF_FILES:
        raise invalid("diff.files", f"files lists at most {DIFF_FILES} files.")
    files, budget, additions, deletions = [], hub_pr_files.LINES_TOTAL, 0, 0
    for index, item in enumerate(raw):
        where = f"diff.files[{index}]"
        if not isinstance(item, dict) or not isinstance(item.get("path"), str):
            raise invalid(where, 'Each file is {"path", "status", "additions", "deletions"}.')
        counts = [item.get("additions", 0), item.get("deletions", 0)]
        if not all(type(n) is int and 0 <= n <= 10**7 for n in counts):
            raise invalid(where, "additions and deletions are line counts.")
        patch = item.get("patch")
        if patch is not None and not isinstance(patch, str):
            raise invalid(where, "patch is the file's unified diff, or absent.")
        previous = item.get("previous_path")
        shown, used = hub_pr_files.file_of(
            {
                "filename": clean_line(item["path"], hub_pr_files.PATH_CHARS),
                "previous_filename": (
                    clean_line(previous, hub_pr_files.PATH_CHARS)
                    if isinstance(previous, str)
                    else None
                ),
                "status": item.get("status") if item.get("status") in DIFF_STATUSES else "modified",
                "additions": counts[0],
                "deletions": counts[1],
                "patch": clean_text(patch, DIFF_PATCH) if patch else None,
            },
            min(hub_pr_files.LINES_PER_FILE, budget),
        )
        if shown is None:
            continue
        budget -= used
        additions += counts[0]
        deletions += counts[1]
        files.append(shown)
    return {
        "base": base,
        "additions": additions,
        "deletions": deletions,
        "changed_files": len(files),
        "truncated": value.get("truncated") is True,
        "files": files,
    }


def _runners(request: Request) -> set[str]:
    """The computers with a live runner token."""
    return {
        device.machine
        for device in hub_store(request).devices()
        if device.kind == "runner" and device.revoked_at is None and device.machine
    }


def _runner_machine(body: dict[str, Any], device: Device) -> str:
    machine = body.get("machine")
    if not device.machine or not isinstance(machine, str) or machine != device.machine:
        raise invalid("machine", f"This runner works for {device.machine}.")
    return machine


def _image(value: Any) -> dict[str, Any] | None:
    """An image file's two sides as the runner sent them, each kept only when its first
    bytes say an image and it fits; None when neither side is one."""
    if not isinstance(value, dict):
        return None
    sides: dict[str, str | None] = {}
    kind = None
    for side in ("before", "after"):
        raw = value.get(side)
        sides[side] = None
        if not isinstance(raw, str) or len(raw) > (IMAGE_BYTES // 3 + 1) * 4:
            continue
        try:
            data = base64.b64decode(raw, validate=True)
        except (binascii.Error, ValueError):
            continue
        found = image_type(data)
        if found is None or len(data) > IMAGE_BYTES:
            continue
        kind = kind or found
        sides[side] = base64.b64encode(data).decode("ascii")
    if kind is None:
        return None
    return {"type": kind, **sides}


def changes_of(value: Any) -> dict[str, Any]:
    """A runner's report checked, redacted again and cut into a PR's hunks (§7.1)."""
    if not isinstance(value, dict):
        raise invalid("changes", "changes is an object.")
    commits = {}
    for key in ("base", "head"):
        commit = value.get(key)
        if commit is not None and (not isinstance(commit, str) or not BASE.fullmatch(commit)):
            raise invalid(f"changes.{key}", f"{key} is a commit.")
        commits[key] = commit
    found: dict[str, Any] = {
        **commits,
        "base_ref": clean_line(value["base_ref"], 60)
        if isinstance(value.get("base_ref"), str)
        else None,
        "branch": clean_line(value["branch"], 200)
        if isinstance(value.get("branch"), str)
        else None,
    }
    images = IMAGES
    for name in LISTS:
        raw = value.get(name) or {"files": []}
        if not isinstance(raw, dict):
            raise invalid(f"changes.{name}", f"{name} is {{files, truncated}}.")
        shaped = runner_diff({"base": commits["base"], **raw})
        shaped.pop("base", None)
        sent = {
            item["path"]: item
            for item in raw.get("files") or []
            if isinstance(item, dict) and isinstance(item.get("path"), str)
        }
        for file in shaped["files"]:
            item = sent.get(file["path"])
            if images > 0 and item is not None and item.get("image") is not None:
                image = _image(item["image"])
                if image is not None:
                    file["image"] = image
                    images -= 1
        found[name] = shaped
    found["id"] = hashlib.sha256(
        json.dumps(found, sort_keys=True).encode("utf-8", "replace")
    ).hexdigest()[:16]
    return found


def _place(
    note: dict[str, Any], changes: dict[str, Any]
) -> tuple[str, dict[str, Any], tuple[int, int]] | None:
    """Where a note's lines sit in ``changes``: the same list first, then the other."""
    last = note.get("anchor") or {}
    first = last.get("list") or note["list"]
    for name in (first, *(n for n in LISTS if n != first)):
        files = changes.get(name, {}).get("files") or []
        file = hub_pr_notes.file_for(files, last.get("path") or note["path"])
        file = file or hub_pr_notes.file_for(files, note["path"])
        near = last.get("start_line", note["start_line"])
        found = hub_pr_notes.anchor(note["code"], note["side"], near, file)
        if found is not None and file is not None:
            return name, file, found
    return None


def shown(note: dict[str, Any]) -> dict[str, Any]:
    """A note as the apps read it: a PR note's fields, ``head`` the report it was written
    on, and the list it sits in now."""
    place = note.get("anchor") or {}
    return {**hub_pr_notes.shown(note), "list": place.get("list") or note["list"]}


class SessionChanges:
    """Each session's latest changes (one file each) and the notes on them (one file)."""

    def __init__(self, folder: Path) -> None:
        self.folder = Path(folder) / CHANGES_DIR
        self.notes = hub_pr_notes.PrNotes(Path(folder) / NOTES_FILE)
        # The apps' requests, until their runner answers: by id.
        self.requests: dict[str, dict[str, Any]] = {}

    # --- The latest changes ----------------------------------------------------------

    def _file(self, session_id: str) -> Path:
        return self.folder / f"{session_id}.json"

    def latest(self, session_id: str) -> dict[str, Any] | None:
        try:
            data = json.loads(self._file(session_id).read_text(encoding="utf-8"))
        except FileNotFoundError:
            return None
        except (OSError, ValueError) as exc:
            log.warning("Changes of %s unreadable (%s): none shown", session_id, exc)
            return None
        return data if isinstance(data, dict) else None

    def keep(self, session_id: str, changes: dict[str, Any]) -> None:
        self.folder.mkdir(parents=True, exist_ok=True)
        os.chmod(self.folder, 0o700)
        path = self._file(session_id)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(changes, ensure_ascii=False), encoding="utf-8")
        os.chmod(tmp, 0o600)
        tmp.replace(path)
        kept = sorted(self.folder.glob("*.json"), key=lambda p: p.stat().st_mtime)
        for old in kept[: max(0, len(kept) - KEPT_SESSIONS)]:
            old.unlink(missing_ok=True)

    def place_notes(self, session_id: str, changes: dict[str, Any]) -> None:
        """The session's notes placed on its latest changes; the places that moved kept."""

        def place(notes: list[dict[str, Any]]) -> None:
            for note in notes:
                last = note.get("anchor") or {}
                if last.get("head") == changes["id"]:
                    continue
                found = _place(note, changes)
                if found is None:
                    note["anchor"] = {**last, "head": changes["id"], "outdated": True}
                    continue
                name, file, (start, end) = found
                note["anchor"] = {
                    "head": changes["id"],
                    "list": name,
                    "path": file["path"],
                    "start_line": start,
                    "end_line": end,
                    "outdated": False,
                }

        if self.notes.notes(session_id):
            self.notes._change(session_id, place)

    # --- The apps' requests ----------------------------------------------------------

    def expire(self) -> None:
        now = _now()
        for request in self.requests.values():
            if request["state"] == "queued" and request["created_at"] < now - REQUEST_QUEUE:
                request.update(state="expired", detail="Its runner did not take it in time.")
            elif request["state"] == "sent" and request["created_at"] < now - REQUEST_ANSWER:
                request.update(state="expired", detail="Its runner did not answer in time.")
        old = now - REQUEST_ANSWER * 5
        for key in [k for k, r in self.requests.items() if r["created_at"] < old]:
            del self.requests[key]

    def request(self, machine: str, session_id: str) -> dict[str, Any]:
        """A request for the session's changes, or the one already waiting."""
        self.expire()
        for found in self.requests.values():
            if found["session_id"] == session_id and found["state"] in ("queued", "sent"):
                return found
        request_id = "ch_" + uuid.uuid4().hex[:16]
        self.requests[request_id] = {
            "id": request_id,
            "machine": machine,
            "session_id": session_id,
            "state": "queued",
            "detail": None,
            "created_at": _now(),
        }
        return self.requests[request_id]

    def for_runner(self, machine: str) -> list[dict[str, str]]:
        """The requests waiting for this computer's runner, handed over once."""
        self.expire()
        taken = []
        for request in self.requests.values():
            if request["machine"] == machine and request["state"] == "queued":
                request["state"] = "sent"
                taken.append({"id": request["id"], "session_id": request["session_id"]})
        return taken

    def answered(self, request_id: str | None, error: str | None) -> None:
        request = self.requests.get(request_id or "")
        if request is not None and request["state"] in ("queued", "sent"):
            detail = {
                "not_found": "This computer has no transcript of the session.",
                "not_allowed": "The session's folder is not one this computer offers.",
                "not_git": "The session's folder is not a git repository.",
            }.get(error or "")
            request.update(state="failed" if error else "done", detail=detail)

    def latest_request(self, session_id: str) -> dict[str, Any] | None:
        self.expire()
        found = [r for r in self.requests.values() if r["session_id"] == session_id]
        return request_json(max(found, key=lambda r: r["created_at"])) if found else None


def request_json(request: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": request["id"],
        "state": request["state"],
        "detail": request["detail"],
        "created_at": iso(request["created_at"]),
    }


def store_of(request: Request) -> SessionChanges:
    store: SessionChanges | None = getattr(request.app.state, "hub_session_changes", None)
    if store is None:
        raise not_found("This server shows no session's changes.")
    return store


def _session(request: Request, session_id: str) -> tuple[str, Any]:
    """The session's computer and its runner's row; 404 for an unknown session."""
    if not _SESSION.fullmatch(session_id):
        raise not_found("No such session.")
    store = session_store(request)
    with store.lock:
        row = store.db.execute("SELECT machine FROM sessions WHERE id = ?", (session_id,))
        found = row.fetchone()
        if found is None:
            raise not_found("No such session.")
        machine = found["machine"]
        runner = store.db.execute(
            "SELECT runner_version, last_poll_at FROM remote_machines WHERE machine = ?",
            (machine,),
        ).fetchone()
    return machine, runner


def runner_state(request: Request, machine: str, row: Any) -> str:
    """``ready``, ``needs_update`` (older than 1.11), ``offline`` or ``none`` (no runner)."""
    if machine not in _runners(request) or row is None:
        return "none"
    if row["runner_version"] and is_older(row["runner_version"], CHANGES_RUNNER):
        return "needs_update"
    if not row["last_poll_at"] or row["last_poll_at"] < iso(_now() - ONLINE_WITHIN):
        return "offline"
    return "ready"


def _listing(notes: list[dict[str, Any]]) -> dict[str, Any]:
    views = [shown(n) for n in notes]
    return {"notes": views, "unresolved": sum(1 for v in views if not v["resolved"])}


async def _view(request: Request, session_id: str) -> dict[str, Any]:
    store = store_of(request)
    machine, row = await run_in_threadpool(_session, request, session_id)
    return {
        "changes": await run_in_threadpool(store.latest, session_id),
        "request": store.latest_request(session_id),
        "runner": runner_state(request, machine, row),
        **_listing(store.notes.notes(session_id)),
    }


# --- The apps' routes ----------------------------------------------------------------------


@router.get("/sessions/{session_id}/changes")
async def get_changes(session_id: str, request: Request, _: AppDevice) -> Response:
    """The session's latest changes, the last request for them and the notes (§8.12)."""
    return respond(request, await _view(request, session_id))


@router.post("/sessions/{session_id}/changes/refresh")
async def refresh_changes(session_id: str, request: Request, _: AppDevice) -> Response:
    """Asks the session's runner for its changes now; waits up to ``wait`` seconds."""
    store = store_of(request)
    body = await read_json(request)
    wait = body.get("wait", REFRESH_WAIT)
    if not isinstance(wait, int) or isinstance(wait, bool) or not 0 <= wait <= REFRESH_WAIT:
        raise invalid("wait", f"wait is 0 to {REFRESH_WAIT} seconds.")
    machine, row = await run_in_threadpool(_session, request, session_id)
    state = runner_state(request, machine, row)
    if state == "needs_update":
        raise HubError(409, "runner_too_old", "This computer's runner is too old: update it.")
    if state != "ready":
        raise HubError(409, "runner_offline", f"{machine}'s runner is not answering now.")
    asked = store.request(machine, session_id)
    loop = asyncio.get_running_loop()
    deadline = loop.time() + wait
    while asked["state"] in ("queued", "sent") and loop.time() < deadline:
        if await request.is_disconnected():
            break
        await asyncio.sleep(min(0.5, max(0.0, deadline - loop.time())))
        store.expire()
    return respond(request, await _view(request, session_id))


# --- Notes ---------------------------------------------------------------------------------


@router.post("/sessions/{session_id}/changes/notes")
async def add_note(session_id: str, request: Request, me: AppDevice) -> Response:
    """A note on lines of the changes the app showed (``changes`` is their id)."""
    store = store_of(request)
    await run_in_threadpool(_session, request, session_id)
    body = await read_json(request)
    listed = body.get("list")
    if listed not in LISTS:
        raise invalid("list", "list is committed or uncommitted.")
    path = body.get("path")
    if not isinstance(path, str) or not path or len(path) > 1000:
        raise invalid("path", "path is a file's path, as the changes give it.")
    side = body.get("side", "RIGHT")
    if side not in hub_pr_notes.SIDES:
        raise invalid("side", "side is RIGHT (the new lines) or LEFT (the removed ones).")
    start, end = hub_pr_notes._line(body, "start_line"), hub_pr_notes._line(body, "end_line")
    if end < start or end - start + 1 > hub_pr_notes.RANGE_LINES:
        raise invalid("end_line", f"A note covers 1 to {hub_pr_notes.RANGE_LINES} lines.")
    read_id = body.get("changes")
    if not isinstance(read_id, str) or not 0 < len(read_id) <= 40:
        raise invalid("changes", "changes is the id of the changes the lines were read in.")
    text = hub_pr_notes._text(body)

    async def create() -> tuple[int, Any]:
        latest = await run_in_threadpool(store.latest, session_id)
        if latest is None or latest.get("id") != read_id:
            raise HubError(409, "changes_moved", "The changes moved since they were read.")
        files = latest[listed].get("files") or []
        file = next((f for f in files if f["path"] == path), None)
        code = hub_pr_notes.lines_at(file, side, start, end) if file is not None else None
        if code is None:
            raise not_found("No such lines in these changes: a note covers lines in a row.")
        at = iso(_now())
        note = {
            "id": "sn_" + uuid.uuid4().hex[:16],
            "list": listed,
            "path": path,
            "side": side,
            "start_line": start,
            "end_line": end,
            "head": read_id,
            "code": code,
            "text": text,
            "anchor": {"head": read_id, "list": listed, "path": path},
            "resolved_at": None,
            "sent_at": None,
            "sent_count": 0,
            "created_at": at,
            "updated_at": at,
        }
        async with store.notes.lock:
            added = await run_in_threadpool(store.notes.add, session_id, note)
        log.info("Hub: note on the changes of session %s added from %s", session_id, me.id)
        return 201, {"note": shown(added)}

    return await idempotent(request, me.id, create, body)


@router.put("/sessions/{session_id}/changes/notes/{note_id}")
async def update_note(session_id: str, note_id: str, request: Request, _: AppDevice) -> Response:
    store = store_of(request)
    body = await read_json(request)
    fields: dict[str, Any] = {}
    if "text" in body:
        fields["text"] = hub_pr_notes._text(body)
    if "resolved" in body:
        if not isinstance(body["resolved"], bool):
            raise invalid("resolved", "resolved is true or false.")
        fields["resolved_at"] = iso(_now()) if body["resolved"] else None
    if not fields:
        raise invalid("text", "Send text, resolved or both.")
    async with store.notes.lock:
        current = next((n for n in store.notes.notes(session_id) if n["id"] == note_id), None)
        if current is not None and fields.get("resolved_at") and current.get("resolved_at"):
            fields["resolved_at"] = current["resolved_at"]
        updated = (
            await run_in_threadpool(store.notes.update, session_id, note_id, fields)
            if current
            else None
        )
    if updated is None:
        raise not_found("No such note on this session's changes.")
    return respond(request, {"note": shown(updated)})


@router.delete("/sessions/{session_id}/changes/notes/{note_id}")
async def delete_note(session_id: str, note_id: str, request: Request, _: AppDevice) -> Response:
    store = store_of(request)
    async with store.notes.lock:
        removed = await run_in_threadpool(store.notes.delete, session_id, note_id)
    if not removed:
        raise not_found("No such note on this session's changes.")
    return no_content()


@router.post("/sessions/{session_id}/changes/notes/sent")
async def mark_sent(session_id: str, request: Request, _: AppDevice) -> Response:
    """The notes a message the user sent held (the draft's ``notes``). Sends nothing."""
    store = store_of(request)
    body = await read_json(request)
    ids = body.get("ids")
    if (
        not isinstance(ids, list)
        or not 0 < len(ids) <= hub_pr_notes.PER_PR
        or not all(isinstance(i, str) and len(i) <= 40 for i in ids)
    ):
        raise invalid("ids", "ids lists the notes sent, as the draft gave them.")
    async with store.notes.lock:
        notes = await run_in_threadpool(store.notes.sent, session_id, ids)
    return respond(request, _listing(notes))


def notes_message(
    notes: list[dict[str, Any]], changes: dict[str, Any] | None, language: str
) -> tuple[str, list[str]]:
    """The unresolved notes as one message, as a PR's are (hub_session_drafts._notes): the
    user's words first, numbered, then each note's file and code quoted as data."""
    words = strings(language).session_words
    data_head = strings(language).draft_words["data_head"]
    waiting = sorted(
        (shown(n) for n in notes if n.get("resolved_at") is None),
        key=lambda n: (n["list"], n["path"], n["side"] != "RIGHT", n["start_line"]),
    )
    if not waiting:
        raise hub_session_drafts.nothing_to_send("This session's changes have no unresolved note.")
    taken: list[dict[str, Any]] = []
    said = 0
    for note in waiting:
        full = len(taken) >= hub_session_drafts.NOTES_PER_MESSAGE
        if taken and (full or said + len(note["text"]) > hub_session_drafts.NOTES_CHARS):
            break
        taken.append(note)
        said += len(note["text"])
    branch = (changes or {}).get("branch")
    branch = branch if isinstance(branch, str) and branch else None
    at = (changes or {}).get("reported_at") or ""
    message = hub_session_drafts.Message(
        head=words["changes_notes_head"].format(on=hub_session_drafts._on(branch, words)),
        ask=words["notes_ask"],
        facts=[words["changes_notes_fact"].format(count=len(taken), at=at[:16].replace("T", " "))],
    )
    listed = []
    for number, note in enumerate(taken, 1):
        lines = note["text"].split("\n")
        body = "\n".join([lines[0], *(f"   {line}" for line in lines[1:])])
        place = hub_session_drafts._note_place({**note, "outdated": False}, words)
        if note["outdated"]:
            place += words["changes_note_outdated"]
        listed.append(words["note_item"].format(number=number, place=place, text=body))
    left = len(waiting) - len(taken)
    more = f"\n\n{words['notes_left'].format(count=left)}" if left else ""
    message.question = f"{words['notes_heading']}\n\n" + "\n".join(listed) + more
    budget = max(
        hub_session_drafts.NOTE_CODE_MIN, hub_session_drafts.NOTES_CODE_CHARS // len(taken)
    )
    blocks = []
    for number, note in enumerate(taken, 1):
        code, cut = hub_session_drafts._note_code(note["code"], budget)
        head_line = words["note_code_head"].format(number=number)
        path = hub_session_drafts._quote(note["path"], 300)
        block = f"{head_line}\n> {words['file']}{path}\n\n```diff\n{code}\n```"
        blocks.append(block + (f"\n\n{words['hunk_cut']}" if cut else ""))
    message.log = "\n\n".join(blocks)
    return message.text(data_head), [note["id"] for note in taken]


@router.post("/sessions/{session_id}/changes/notes/draft")
async def notes_draft(session_id: str, request: Request, device: AppDevice) -> Response:
    """The message "Send notes…" offers: the unresolved notes, for the user to confirm and
    send with §8.4's send (a trusted app only); nothing is queued here."""
    store = store_of(request)
    await run_in_threadpool(_session, request, session_id)
    latest = await run_in_threadpool(store.latest, session_id)
    if latest is not None:
        async with store.notes.lock:
            await run_in_threadpool(store.place_notes, session_id, latest)
    language = getattr(getattr(request.app.state, "settings", None), "language", "en")
    text, ids = notes_message(store.notes.notes(session_id), latest, language)
    refusal = positions_refusal(request, device)
    return respond(
        request,
        {
            "session_id": session_id,
            "text": text,
            "notes": ids,
            "can_send": refusal is None,
            "refusal": refusal.code if refusal is not None else None,
        },
    )


# --- The runner's route --------------------------------------------------------------------


@router.post("/sessions/remote/runner/changes")
async def runner_changes(request: Request, device: RunnerDevice) -> Response:
    """A session's changes as its runner read them, or why it could not (``error``)."""
    store = store_of(request)
    body = await read_json(request, CHANGES_LIMIT)
    machine = _runner_machine(body, device)
    session_id = body.get("session_id")
    if not isinstance(session_id, str) or not _SESSION.fullmatch(session_id):
        raise invalid("session_id", "session_id is the session's id, a UUID.")
    owner, _ = await run_in_threadpool(_session, request, session_id)
    if owner != machine:
        raise not_found("No such session on this computer.")
    request_id = body.get("request")
    if request_id is not None and not (
        isinstance(request_id, str) and _REQUEST_ID.fullmatch(request_id)
    ):
        raise invalid("request", "request is the id of the app's request, or absent.")
    error = body.get("error")
    if error is not None:
        if error not in ERRORS:
            raise invalid("error", f"error is one of {ERRORS}.")
        store.answered(request_id, error)
        return respond(request, {"kept": False})
    changes = await run_in_threadpool(changes_of, body.get("changes"))
    changes["reported_at"] = iso(_now())
    await run_in_threadpool(store.keep, session_id, changes)
    async with store.notes.lock:
        await run_in_threadpool(store.place_notes, session_id, changes)
    store.answered(request_id, None)
    return respond(request, {"kept": True, "id": changes["id"]})
