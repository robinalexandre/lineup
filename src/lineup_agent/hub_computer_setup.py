"""A computer set up for Lineup with one code and one command (docs/sessions.md, "Adding a
computer"; docs/hub-api.md §8.11).

The app mints a setup code (``POST /computers/setup``) and shows the line the hub writes:

    curl -fsSL https://<host>/hub/v1/computers/install.sh | sh -s -- ABCDE-FGHJK

``install.sh`` finds a Python 3.9 or later and runs ``install.py``, both served here with this
hub's address and the scripts' digests written in. The installer trades the code once
(``POST /computers/claim``) for ordinary pairing codes of the computer's uploader and, when
asked from a trusted app, its runner, then runs the scripts' own ``pair`` with them.

The scripts are the open-source clients, the same for everyone, served without a token; only
the setup code, single-use and valid ten minutes, pairs anything. Off (404) while
HUB_SESSIONS is.
"""

from __future__ import annotations

import hashlib
import json
import logging
from functools import cache
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

from fastapi import APIRouter, Request, Response

from lineup_agent.hub import (
    AGENT,
    ROUTE,
    HubError,
    _budget_key,
    _check_caller_budget,
    _client,
    _minter,
    _note_failed_attempt,
    _plain_http,
    _public_host,
    hub_store,
    invalid,
    not_found,
    read_json,
    respond,
    text_field,
)
from lineup_agent.hub_notes import _MACHINE
from lineup_agent.hub_sessions import session_store
from lineup_agent.hub_store import grouped, iso

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

INSTALLER = "install.py"
BOOTSTRAP = "install.sh"
SCRIPTS = ("session_upload.py", "session_remote.py", "statusline.py")
FOLDER_LIMIT = 300
# The image copies clients/session_upload to /app (Dockerfile); a checkout has it at its root.
_PLACES = (
    Path("clients/session_upload"),
    Path(__file__).resolve().parents[2] / "clients" / "session_upload",
)
_URL_LINE = 'HUB_URL = ""\n'
_DIGESTS_LINE = "DIGESTS: dict[str, str] = {}\n"
_SH_URL_LINE = "HUB_URL=''\n"
_HEADERS = {"Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"}
_LOCAL = ("localhost", "127.0.0.1", "::1")


def clients_dir() -> Path | None:
    for place in _PLACES:
        if (place / INSTALLER).is_file() and (place / BOOTSTRAP).is_file():
            return place
    return None


@cache
def _read(path: Path, mtime: float) -> bytes:  # noqa: ARG001 (the cache key)
    return path.read_bytes()


def script(name: str) -> bytes:
    """One of the files a computer downloads, as this hub has it."""
    folder = clients_dir()
    if name not in (*SCRIPTS, INSTALLER, BOOTSTRAP) or folder is None:
        raise not_found("No such script on this hub.")
    path = folder / name
    return _read(path, path.stat().st_mtime)


def installer(base: str) -> bytes:
    """install.py with this hub's address and each script's SHA-256 written in."""
    text = script(INSTALLER).decode("utf-8")
    digests = {name: hashlib.sha256(script(name)).hexdigest() for name in SCRIPTS}
    if text.count(_URL_LINE) != 1 or text.count(_DIGESTS_LINE) != 1:
        raise RuntimeError("install.py lost the lines the hub writes into")
    text = text.replace(_URL_LINE, f"HUB_URL = {json.dumps(base)}\n")
    text = text.replace(_DIGESTS_LINE, f"DIGESTS: dict[str, str] = {json.dumps(digests)}\n")
    return text.encode("utf-8")


def bootstrap(base: str) -> bytes:
    """install.sh with this hub's address written in (a URL holds no single quote)."""
    text = script(BOOTSTRAP).decode("utf-8")
    if text.count(_SH_URL_LINE) != 1 or "'" in base:
        raise RuntimeError("install.sh lost the line the hub writes into")
    return text.replace(_SH_URL_LINE, f"HUB_URL='{base}'\n").encode("utf-8")


def hub_base(request: Request) -> str:
    """This hub's API base as a computer reaches it: HTTPS unless PUBLIC_URL says http."""
    scheme = "http" if _plain_http(request) else "https"
    return f"{scheme}://{_public_host(request)}{ROUTE}"


def reachable_safely(base: str) -> bool:
    """The uploader talks to a hub over HTTPS only, or plain HTTP on the computer itself."""
    parts = urlsplit(base)
    return parts.scheme == "https" or (parts.scheme == "http" and parts.hostname in _LOCAL)


def commands(base: str, code: str | None) -> str:
    """The line pasted on the computer; without a code, the one that updates it."""
    line = f"curl -fsSL {base}/computers/{BOOTSTRAP} | sh"
    return f"{line} -s -- {code}" if code else line


def _machine(body: dict[str, Any]) -> str:
    value = body.get("machine")
    if not isinstance(value, str) or not _MACHINE.fullmatch(value.strip()):
        raise invalid("machine", "machine is a short name: a-z, 0-9, '.', '_' or '-', 40 at most.")
    return value.strip()


def _flag(body: dict[str, Any], name: str) -> bool:
    value = body.get(name, False)
    if not isinstance(value, bool):
        raise invalid(name, f"{name} must be true or false.")
    return value


def _link_app_to_machine(store: Any, device_id: str, machine: str) -> None:
    """The app that asked to set up the computer it runs on is that computer's app: it takes
    the computer's name as its own ``machine``, unless it already names one (the person's
    choice stays), so a device list shows the two as one."""
    device = store.device(device_id)
    if device is not None and device.revoked_at is None and device.machine is None:
        store.update(device_id, {"machine": machine})


# --- The app's side ----------------------------------------------------------------------


@router.post("/computers/setup")
async def mint_setup(request: Request) -> Response:
    """A setup code and the line that uses it. ``drive`` (a runner too) needs what a runner's
    pairing code needs: a trusted native app or the agent's token."""
    session_store(request)
    minter, trusted = _minter(request)
    body = await read_json(request)
    machine = _machine(body)
    drive = _flag(body, "drive")
    this_device = _flag(body, "this_device")
    folder = text_field(body, "folder", FOLDER_LIMIT) if drive else None
    if drive and not trusted:
        raise HubError(
            403,
            "untrusted_pairing",
            "Driving a computer's sessions is set up from the iPhone or Mac app.",
        )
    base = hub_base(request)
    if not reachable_safely(base):
        raise HubError(
            409,
            "needs_https",
            "Computers reach the hub over HTTPS only: set PUBLIC_URL to an https:// address.",
        )
    setup: dict[str, Any] = {"machine": machine, "drive": drive, "folder": folder}
    if this_device and minter != AGENT:
        setup["this_device"] = True
    minted = hub_store(request).mint_setup_code(setup, minter, trusted=trusted)
    log.info(
        "Hub setup code for computer %s%s minted by %s from %s",
        machine,
        " (with its runner)" if drive else "",
        minter,
        _client(request),
    )
    code = grouped(minted.code)
    content = {
        "code": code,
        "expires_at": iso(minted.expires_at),
        "machine": machine,
        "drive": drive,
        "folder": folder,
        "command": commands(base, code),
        "update_command": commands(base, None),
    }
    return respond(request, content, 201)


# --- The computer's side (no token) ------------------------------------------------------


@router.post("/computers/claim")
async def claim_setup(request: Request) -> Response:
    """Spends a setup code for the pairing codes it stands for, under the same budget as
    ``POST /devices/pair``: those codes then pair as any other, through the scripts."""
    session_store(request)
    client = _client(request)
    key = _budget_key(client)
    _check_caller_budget(request, client, key)
    body = await read_json(request)
    code = text_field(body, "code", 40, required=True) or ""
    _check_caller_budget(request, client, key)
    request.app.state.hub_pairing_limiter.wait(key)
    store = hub_store(request)
    claimed = store.claim_setup(code)
    if claimed is None:
        log.warning("Hub computer setup refused from %s: unknown, used or expired code", client)
        _note_failed_attempt(request, client)
        raise not_found("This setup code is unknown, already used or expired.")
    setup, minter, trusted = claimed
    machine = str(setup.get("machine") or "")
    uploader = store.mint_code("uploader", machine or None, minter, trusted=trusted)
    runner = (
        store.mint_code("runner", None, minter, trusted=True)
        if setup.get("drive") and trusted
        else None
    )
    if setup.get("this_device") and machine:
        _link_app_to_machine(store, minter, machine)
    log.info(
        "Hub computer %s claimed its setup code from %s%s",
        machine,
        client,
        " (with its runner)" if runner else "",
    )
    content = {
        "machine": machine or None,
        "uploader_code": uploader.code,
        "runner_code": runner.code if runner else None,
        "folder": setup.get("folder") if runner else None,
        "expires_at": iso(uploader.expires_at),
    }
    return respond(request, content, 200)


@router.get("/computers/install.sh")
async def get_bootstrap(request: Request) -> Response:
    session_store(request)
    if clients_dir() is None:
        raise not_found("This hub was built without the computers' scripts.")
    content = bootstrap(hub_base(request))
    return Response(content, media_type="text/x-shellscript", headers=_HEADERS)


@router.get("/computers/install")
async def get_installer(request: Request) -> Response:
    session_store(request)
    if clients_dir() is None:
        raise not_found("This hub was built without the computers' scripts.")
    return Response(installer(hub_base(request)), media_type="text/x-python", headers=_HEADERS)


@router.get("/computers/install/files/{name}")
async def get_script(request: Request, name: str) -> Response:
    session_store(request)
    if name not in SCRIPTS:
        raise not_found("No such script on this hub.")
    return Response(script(name), media_type="text/x-python", headers=_HEADERS)
