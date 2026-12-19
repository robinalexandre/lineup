"""A session's files, for the apps' Files view (docs/hub-api.md §8.16, feature
``sessions_files``): the tree of the session's folder (what git tracks or does not ignore), a
file opened read-only (text redacted, an image or a PDF as bytes) and a file added from a trusted
device, all through the session's own computer (runner 1.22).

Nothing is kept: a request waits in memory for its runner, its answer is handed to the app that
waits for it and then dropped, and an upload's bytes leave the hub's memory as soon as the runner
takes them. The runner is the first guard (its own switches, ``files allow`` and ``--upload allow``,
offered folders only, no ``.env``-like or key file, no link, no ignored file, caps); the hub is the
second: it checks every path both ways, redacts the text again and keeps an image or a PDF only
when its first bytes say so and it fits.
"""

from __future__ import annotations

import asyncio
import base64
import binascii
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
from lineup_agent.hub_session_changes import image_type
from lineup_agent.hub_sessions import clean_line, clean_text, session_store
from lineup_agent.hub_store import Device, iso
from lineup_agent.hub_worktree_manage import ONLINE_WITHIN, _runner_row, check_trusted

router = APIRouter(prefix=ROUTE, include_in_schema=False)
AppDevice = Annotated[Device, Depends(require_device("app"))]
RunnerDevice = Annotated[Device, Depends(require_device("runner"))]

# The first runner that lists, opens and adds a session's files.
FILES_RUNNER = "1.22"
OPS = ("tree", "read", "upload")
RESULTS = ("done", "refused", "failed")
CODES = (
    "off",
    "upload_off",
    "not_found",
    "not_allowed",
    "not_git",
    "secret",
    "exists",
    "too_large",
    "invalid",
    "failed",
)
# What each refusal of the runner is, as the apps read it: status, code and sentence.
REFUSALS: dict[str, tuple[int, str, str]] = {
    "off": (409, "files_off", "Files are off on this computer: run session_remote.py files allow."),
    "upload_off": (
        409,
        "upload_off",
        "Adding a file is off on this computer: run session_remote.py files --upload allow.",
    ),
    "not_found": (404, "not_found", "No such file in this session's folder."),
    "not_allowed": (409, "not_allowed", "The session's folder is not one this computer offers."),
    "not_git": (409, "not_git", "The session's folder is not a git repository."),
    "secret": (403, "secret_file", "A .env-like or key file is never shown nor written."),
    "exists": (409, "exists", "A file of this name is already there: nothing was replaced."),
    "too_large": (413, "too_large", "This file is too large."),
    "invalid": (422, "invalid", "The runner refused this path or name."),
    "failed": (502, "failed", "The computer could not do it."),
}
LIST_MAX = 5000
PATH_CHARS = 300
NAME_CHARS = 200
TEXT_CHARS = 200_000
IMAGE_BYTES = 1_500_000
PDF_BYTES = 3_000_000
UPLOAD_BYTES = 4_000_000
# The app's body for an upload: the bytes in base64 and a little more.
UPLOAD_BODY = (UPLOAD_BYTES // 3 + 1) * 4 + 4096
# A runner's answer: at most a full tree or a PDF in base64.
ANSWER_BODY = 8 * 1024 * 1024
QUEUE_WAIT = timedelta(seconds=45)
ANSWER_WAIT = timedelta(seconds=45)
APP_WAIT = 30
_SESSION_ID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
_REQUEST_ID = re.compile(r"fl_[0-9a-f]{16}")
# The same files the runner never lists, reads or writes: a second guard.
_SECRET_NAME = re.compile(
    r"^(\.env(\..*)?|\.envrc|\.netrc|\.npmrc|\.pypirc|\.git-credentials|\.htpasswd"
    r"|credentials(\.json)?|id_(rsa|dsa|ed25519|ecdsa)(\.pub)?"
    r"|.*\.(pem|key|p12|pfx|jks|keystore|ppk|kdbx))$",
    re.IGNORECASE,
)
_SECRET_DIRS = (".git", ".ssh", ".aws", ".gnupg")


def _now() -> datetime:
    return datetime.now(UTC)


def secret_path(rel: str) -> bool:
    """Whether a relative path is a ``.env``-like, key or git file, in any of its parts."""
    parts = rel.replace("\\", "/").split("/")
    if any(part.lower() in _SECRET_DIRS for part in parts):
        return True
    return any(_SECRET_NAME.fullmatch(part) for part in parts)


def clean_rel(value: Any, limit: int = PATH_CHARS) -> str | None:
    """A path as the apps and the runner say it: relative, with ``/``, no ``..``, no control
    character; ``""`` is the folder itself. None for anything else."""
    if not isinstance(value, str) or len(value) > limit or value != value.strip():
        return None
    if "\\" in value or any(ord(c) < 32 or ord(c) == 127 for c in value):
        return None
    if value.startswith("/") or (len(value) > 1 and value[1] == ":"):
        return None
    parts = value.split("/") if value else []
    if any(part in ("", ".", "..") for part in parts):
        return None
    return value


def valid_name(value: Any) -> str | None:
    """A file's own name: one plain component."""
    if (
        not isinstance(value, str)
        or not value
        or len(value) > NAME_CHARS
        or value in (".", "..")
        or "/" in value
        or "\\" in value
        or value != value.strip()
        or any(ord(c) < 32 or ord(c) == 127 for c in value)
    ):
        return None
    return value


def tree_of(value: Any) -> dict[str, Any]:
    """The runner's tree, checked again: plain paths only, no secret file, sizes as numbers."""
    raw = value if isinstance(value, dict) else {}
    files: list[dict[str, Any]] = []
    for item in raw.get("files") if isinstance(raw.get("files"), list) else []:
        path = clean_rel(item.get("path") if isinstance(item, dict) else None)
        if not path or secret_path(path) or clean_line(path, PATH_CHARS) != path:
            continue
        size = item.get("size")
        ok = isinstance(size, int) and not isinstance(size, bool) and 0 <= size < 10**12
        files.append({"path": path, "size": size if ok else 0})
        if len(files) >= LIST_MAX:
            break
    branch, name = raw.get("branch"), raw.get("name")
    return {
        "files": files,
        "truncated": raw.get("truncated") is True or len(files) >= LIST_MAX,
        "branch": clean_line(branch, 200) or None if isinstance(branch, str) else None,
        "name": clean_line(name, 100) or None if isinstance(name, str) else None,
    }


def _bytes(value: Any, limit: int) -> bytes | None:
    if not isinstance(value, str) or len(value) > (limit // 3 + 1) * 4:
        return None
    try:
        data = base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        return None
    return data if len(data) <= limit else None


def content_of(path: str, value: Any) -> dict[str, Any]:
    """A file as its runner opened it, checked again: text redacted again, an image or a PDF
    kept only when its own first bytes say so and it fits, anything else only named."""
    raw = value if isinstance(value, dict) else {}
    size = raw.get("size")
    shown: dict[str, Any] = {
        "path": path,
        "size": size if isinstance(size, int) and not isinstance(size, bool) and size >= 0 else 0,
        "kind": "binary",
        "type": None,
        "text": None,
        "data": None,
        "truncated": False,
        "redacted": False,
    }
    kind = raw.get("kind")
    if kind == "text" and isinstance(raw.get("text"), str):
        text = clean_text(raw["text"], TEXT_CHARS)
        shown.update(
            kind="text",
            text=text,
            truncated=raw.get("truncated") is True or len(raw["text"]) > TEXT_CHARS,
            redacted=raw.get("redacted") is True or text != raw["text"],
        )
    elif kind == "image":
        data = _bytes(raw.get("data"), IMAGE_BYTES)
        found = image_type(data) if data else None
        if data and found:
            shown.update(kind="image", type=found, data=base64.b64encode(data).decode("ascii"))
    elif kind == "pdf":
        data = _bytes(raw.get("data"), PDF_BYTES)
        if data and data.startswith(b"%PDF-"):
            shown.update(kind="pdf", type="application/pdf", data=base64.b64encode(data).decode())
    elif kind == "too_large":
        shown["kind"] = "too_large"
    return shown


class FileRequests:
    """Each computer's switches as its last poll said them, and the apps' requests until their
    runner answers. Nothing here is written to disk."""

    def __init__(self) -> None:
        self.switches: dict[str, tuple[bool, bool]] = {}
        self.requests: dict[str, dict[str, Any]] = {}

    def noted(self, machine: str, files: Any, upload: Any) -> None:
        if files in ("on", "off"):
            self.switches[machine] = (files == "on", files == "on" and upload == "on")

    def on(self, machine: str) -> tuple[bool, bool]:
        return self.switches.get(machine, (False, False))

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
        request_id = "fl_" + uuid.uuid4().hex[:16]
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
        """The requests waiting for this computer's runner, handed over once; an upload's bytes
        go with it and are dropped from here."""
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
                item["args"] = {}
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


def state_of(request: Request) -> FileRequests:
    found: FileRequests | None = getattr(request.app.state, "hub_file_requests", None)
    if found is None:
        found = FileRequests()
        request.app.state.hub_file_requests = found
    return found


def _owner(request: Request, session_id: str) -> str:
    """The session's computer; 404 for an unknown session."""
    if not _SESSION_ID.fullmatch(session_id):
        raise not_found("No such session.")
    store = session_store(request)
    with store.lock:
        row = store.db.execute("SELECT machine FROM sessions WHERE id = ?", (session_id,))
        found = row.fetchone()
    if found is None:
        raise not_found("No such session.")
    return found["machine"]


def _runners(request: Request) -> set[str]:
    return {
        d.machine
        for d in hub_store(request).devices()
        if d.kind == "runner" and d.revoked_at is None and d.machine
    }


def _ready(request: Request, session_id: str, *, upload: bool = False) -> str:
    """The session's computer when its runner can take a request now and its own switches allow
    it, else the error that says which."""
    machine = _owner(request, session_id)
    row = _runner_row(request, machine)
    if row is None or machine not in _runners(request):
        raise HubError(409, "runner_offline", f"{machine} has no runner paired.")
    if not row["last_poll_at"] or row["last_poll_at"] < iso(_now() - ONLINE_WITHIN):
        raise HubError(409, "runner_offline", f"{machine} is not online.")
    if row["runner_version"] and is_older(row["runner_version"], FILES_RUNNER):
        raise HubError(409, "runner_too_old", f"The runner of {machine} is too old: update it.")
    files, adding = state_of(request).on(machine)
    if not files:
        raise HubError(*REFUSALS["off"])
    if upload and not adding:
        raise HubError(*REFUSALS["upload_off"])
    return machine


async def _ask(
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


# --- The apps' routes ----------------------------------------------------------------------


@router.get("/sessions/{session_id}/files")
async def get_tree(session_id: str, request: Request, _: AppDevice) -> Response:
    """The files of the session's folder, read now on its computer; ``q`` keeps the paths that
    hold it (a name search, not case sensitive)."""
    query = request.query_params.get("q")
    if query is not None and (len(query) > 100 or any(ord(c) < 32 for c in query)):
        raise invalid("q", "q is a part of a file's name, at most 100 characters.")
    machine = await run_in_threadpool(_ready, request, session_id)
    data = await _ask(request, machine, session_id, "tree", {"q": query or None})
    return respond(request, {"session_id": session_id, **tree_of(data)})


@router.get("/sessions/{session_id}/files/content")
async def get_content(session_id: str, request: Request, _: AppDevice) -> Response:
    """One file, read-only. ``path`` is its path as the tree gave it."""
    path = clean_rel(request.query_params.get("path"))
    if not path:
        raise invalid("path", "path is a file's path inside the folder, as the tree gives it.")
    if secret_path(path):
        raise HubError(*REFUSALS["secret"])
    machine = await run_in_threadpool(_ready, request, session_id)
    data = await _ask(request, machine, session_id, "read", {"path": path})
    return respond(request, content_of(path, data))


@router.post("/sessions/{session_id}/files/upload")
async def upload(session_id: str, request: Request, device: AppDevice) -> Response:
    """Adds one file to a folder of the session's worktree. A trusted device only, after the
    user confirmed, never over an existing file, never a secret file."""
    body = await read_json(request, UPLOAD_BODY)
    if body.get("confirmed") is not True:
        raise invalid("confirmed", "confirmed is true once the user confirmed the upload.")
    check_trusted(request, device)
    folder = clean_rel(body.get("dir", ""))
    name = valid_name(body.get("name"))
    if folder is None:
        raise invalid("dir", 'dir is a folder of the worktree, "" for its top.')
    if name is None:
        raise invalid("name", "name is the file's own name, with no folder.")
    rel = f"{folder}/{name}" if folder else name
    if secret_path(rel):
        raise HubError(*REFUSALS["secret"])
    data = _bytes(body.get("data"), UPLOAD_BYTES)
    if not data:
        raise invalid("data", f"data is the file in base64, 1 byte to {UPLOAD_BYTES}.")
    machine = await run_in_threadpool(_ready, request, session_id, upload=True)

    async def create() -> tuple[int, Any]:
        found = await _ask(
            request,
            machine,
            session_id,
            "upload",
            {"dir": folder, "name": name, "data": base64.b64encode(data).decode("ascii")},
        )
        shown = found if isinstance(found, dict) else {}
        return 201, {
            "path": rel,
            "size": shown.get("size") if isinstance(shown.get("size"), int) else len(data),
        }

    return await idempotent(request, device.id, create, {**body, "data": len(data)})


# --- The runner's routes -------------------------------------------------------------------


@router.post("/sessions/remote/runner/file-requests/{request_id}")
async def runner_answer(request_id: str, request: Request, device: RunnerDevice) -> Response:
    """The runner's answer to a request: ``done`` with its data, ``refused`` or ``failed``."""
    body = await read_json(request, ANSWER_BODY)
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
