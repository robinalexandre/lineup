"""A session's dev servers, from the apps (docs/hub-api.md §8.15, feature ``sessions_dev_servers``):
the local ports that programs started from the session's folder listen on, with the program's name,
the address the app opens, and a stop from a trusted device (runner 1.16).

Nothing here is proxied: the hub never relays a preview. The runner reports only the ports of
processes whose folder is a session's, only while its own switch (``ports allow``) is on, and
the apps open ``http://<address the user set on that computer>:<port>``, which is the computer
itself or its local network or tailnet. The hub never sends a command, a path or a process id: a
stop names a session and a port, and the runner looks the process up again itself.
"""

from __future__ import annotations

import re
import uuid
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.hub import ROUTE, HubError, invalid, not_found, read_json, require_device, respond
from lineup_agent.hub_computers import is_older
from lineup_agent.hub_sessions import session_store
from lineup_agent.hub_store import Device, iso
from lineup_agent.hub_worktree_manage import ONLINE_WITHIN, _runner_row, check_trusted

router = APIRouter(prefix=ROUTE, include_in_schema=False)
AppDevice = Annotated[Device, Depends(require_device("app"))]
RunnerDevice = Annotated[Device, Depends(require_device("runner"))]

DEV_SERVERS_RUNNER = "1.16"
FRESH = timedelta(minutes=2)
QUEUE_WAIT = timedelta(seconds=90)
ANSWER_WAIT = timedelta(seconds=60)
MAX_SERVERS = 60
MAX_PER_SESSION = 12
RESULTS = ("done", "refused", "failed")
CODES = ("off", "not_found", "failed", "invalid")
LOOPBACK = ("localhost", "127.0.0.1", "[::1]")
_SESSION_ID = re.compile(r"[A-Za-z0-9_-]{1,64}")
_REQUEST_ID = re.compile(r"ds_[0-9a-f]{16}")
_HOST = re.compile(r"(?:[A-Za-z0-9](?:[A-Za-z0-9.-]{0,251}[A-Za-z0-9])?|\[[0-9A-Fa-f:]{2,45}\])")
_PATH = re.compile(r"/[A-Za-z0-9._~/%+-]{0,199}")


def _now() -> datetime:
    return datetime.now(UTC)


def _line(value: Any, limit: int) -> str | None:
    if not isinstance(value, str):
        return None
    text = "".join(c for c in value if c.isprintable()).strip()
    return text[:limit] or None


def host_of(value: Any) -> str | None:
    """The address the user set on the computer, only if it is a plain host name or IP address."""
    return value if isinstance(value, str) and _HOST.fullmatch(value) else None


def server_of(item: Any) -> dict[str, Any] | None:
    """One reported server, cleaned: only known fields, a real port, a plain path."""
    if not isinstance(item, dict):
        return None
    session_id, port = item.get("session_id"), item.get("port")
    if not isinstance(session_id, str) or not _SESSION_ID.fullmatch(session_id):
        return None
    if not isinstance(port, int) or isinstance(port, bool) or not 1 <= port <= 65535:
        return None
    path = item.get("path")
    return {
        "session_id": session_id,
        "port": port,
        "process": _line(item.get("process"), 40),
        "bind": "all" if item.get("bind") == "all" else "local",
        "path": path if isinstance(path, str) and _PATH.fullmatch(path) else None,
    }


def servers_of(value: Any) -> list[dict[str, Any]]:
    found = (server_of(i) for i in (value if isinstance(value, list) else [])[:200])
    kept: list[dict[str, Any]] = []
    per: dict[str, int] = {}
    for item in found:
        if item is None or per.get(item["session_id"], 0) >= MAX_PER_SESSION:
            continue
        per[item["session_id"]] = per.get(item["session_id"], 0) + 1
        kept.append(item)
    return kept[:MAX_SERVERS]


class DevServers:
    """Each computer's latest report, its own switch and address as its last poll said them, and
    the apps' stop requests until the runner answers."""

    def __init__(self) -> None:
        self.reports: dict[str, dict[str, Any]] = {}
        self.switches: dict[str, str] = {}
        self.hosts: dict[str, str | None] = {}
        self.requests: dict[str, dict[str, Any]] = {}

    def noted(self, machine: str, switch: Any, host: Any) -> None:
        if switch not in ("on", "off"):
            return
        self.switches[machine] = switch
        self.hosts[machine] = host_of(host)
        if switch == "off":
            self.reports.pop(machine, None)

    def reported(self, machine: str, servers: list[dict[str, Any]]) -> bool:
        """Kept only while the computer's own switch is on: a report from one that turned it off
        (or never said) is dropped."""
        if self.switches.get(machine) != "on":
            self.reports.pop(machine, None)
            return False
        self.reports[machine] = {"at": _now(), "servers": servers}
        return True

    def expire(self) -> None:
        now = _now()
        for item in self.requests.values():
            if item["state"] == "queued" and item["created"] < now - QUEUE_WAIT:
                item.update(state="expired")
            elif item["state"] == "sent" and item["created"] < now - ANSWER_WAIT:
                item.update(state="expired")
        for key in [k for k, i in self.requests.items() if i["created"] < now - ANSWER_WAIT * 6]:
            del self.requests[key]

    def of_session(
        self, machine: str | None, session_id: str
    ) -> tuple[str | None, dict[str, Any] | None]:
        """The session's own computer and its report, while fresh and with its switch on."""
        report = self.reports.get(machine) if machine else None
        if report is None or report["at"] < _now() - FRESH or self.switches.get(machine) != "on":
            return None, None
        if not any(s["session_id"] == session_id for s in report["servers"]):
            return None, None
        return machine, report

    def add_stop(self, machine: str, session_id: str, port: int) -> dict[str, Any]:
        self.expire()
        for item in self.requests.values():
            same = (item["machine"], item["session_id"], item["port"]) == (
                machine,
                session_id,
                port,
            )
            if same and item["state"] in ("queued", "sent"):
                return item
        request_id = "ds_" + uuid.uuid4().hex[:16]
        self.requests[request_id] = {
            "id": request_id,
            "machine": machine,
            "session_id": session_id,
            "port": port,
            "state": "queued",
            "code": None,
            "created": _now(),
        }
        return self.requests[request_id]

    def for_runner(self, machine: str) -> list[dict[str, Any]]:
        self.expire()
        taken = []
        for item in self.requests.values():
            if item["machine"] == machine and item["state"] == "queued":
                item["state"] = "sent"
                taken.append(
                    {"id": item["id"], "session_id": item["session_id"], "port": item["port"]}
                )
        return taken

    def answered(self, machine: str, request_id: str, result: str, code: str | None) -> None:
        item = self.requests.get(request_id)
        if item is None or item["machine"] != machine or item["state"] not in ("queued", "sent"):
            return
        item.update(state=result, code=code)

    def request_for(self, session_id: str, port: int) -> dict[str, Any] | None:
        self.expire()
        mine = [
            i for i in self.requests.values() if i["session_id"] == session_id and i["port"] == port
        ]
        mine.sort(key=lambda i: i["created"], reverse=True)
        if not mine:
            return None
        return {"id": mine[0]["id"], "state": mine[0]["state"], "code": mine[0]["code"]}


def state_of(request: Request) -> DevServers:
    found: DevServers | None = getattr(request.app.state, "hub_dev_servers", None)
    if found is None:
        found = DevServers()
        request.app.state.hub_dev_servers = found
    return found


def opening(host: str | None, server: dict[str, Any]) -> tuple[str | None, str | None]:
    """The address the app opens and, when there is none, why: ``no_address`` (the user set none
    on the computer) or ``local_only`` (the server listens on this computer alone and the address
    is another one)."""
    if host is None:
        return None, "no_address"
    if server["bind"] == "local" and host not in LOOPBACK:
        return None, "local_only"
    return f"http://{host}:{server['port']}{server['path'] or ''}", None


def _owner(request: Request, session_id: str) -> str | None:
    """The computer the sessions store says the session belongs to."""
    store = session_store(request)
    with store.lock:
        found = store.db.execute("SELECT machine FROM sessions WHERE id = ?", (session_id,))
        row = found.fetchone()
    return row["machine"] if row else None


def _owned(request: Request, machine: str, servers: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Only the servers of sessions that belong to the reporting computer."""
    ids = sorted({s["session_id"] for s in servers})
    if not ids:
        return []
    store = session_store(request)
    marks = ",".join("?" * len(ids))
    with store.lock:
        rows = store.db.execute(
            f"SELECT id FROM sessions WHERE machine = ? AND id IN ({marks})",  # noqa: S608
            (machine, *ids),
        ).fetchall()
    mine = {row["id"] for row in rows}
    return [s for s in servers if s["session_id"] in mine]


def _view(request: Request, session_id: str) -> dict[str, Any]:
    held = state_of(request)
    machine, report = held.of_session(_owner(request, session_id), session_id)
    servers: list[dict[str, Any]] = []
    host = held.hosts.get(machine) if machine else None
    if report is not None:
        for server in report["servers"]:
            if server["session_id"] != session_id:
                continue
            url, why = opening(host, server)
            servers.append(
                {
                    "port": server["port"],
                    "process": server["process"],
                    "bind": server["bind"],
                    "url": url,
                    "open_blocked": why,
                    "stop": held.request_for(session_id, server["port"]),
                }
            )
    return {
        "session_id": session_id,
        "machine": machine,
        "host": host,
        "reported_at": iso(report["at"]) if report else None,
        "servers": servers,
    }


@router.get("/sessions/{session_id}/dev-servers")
async def get_dev_servers(session_id: str, request: Request, _: AppDevice) -> Response:
    """The servers the computer reports for this session (none while its switch is off), each
    with the address to open."""
    if not _SESSION_ID.fullmatch(session_id):
        raise not_found("No such session.")
    return respond(request, await run_in_threadpool(_view, request, session_id))


@router.post("/sessions/{session_id}/dev-servers/{port}/stop")
async def stop_dev_server(
    session_id: str, port: int, request: Request, device: AppDevice
) -> Response:
    """Ends the process listening on a port of the session. A trusted device only, after the
    user confirmed, and only for a server the computer reported for this session."""
    if not _SESSION_ID.fullmatch(session_id) or not 1 <= port <= 65535:
        raise not_found("No such server.")
    body = await read_json(request)
    if body.get("confirmed") is not True:
        raise invalid("confirmed", "confirmed is true once the user confirmed the stop.")
    check_trusted(request, device)
    held = state_of(request)
    owner = await run_in_threadpool(_owner, request, session_id)
    machine, report = held.of_session(owner, session_id)
    if machine is None or report is None:
        raise not_found("No such server.")
    if not any(s["session_id"] == session_id and s["port"] == port for s in report["servers"]):
        raise not_found("No such server.")
    row = await run_in_threadpool(_runner_row, request, machine)
    if row is None or not row["last_poll_at"] or row["last_poll_at"] < iso(_now() - ONLINE_WITHIN):
        raise HubError(409, "runner_offline", f"{machine} is not online.")
    if row["runner_version"] and is_older(row["runner_version"], DEV_SERVERS_RUNNER):
        raise HubError(
            409, "runner_too_old", f"The runner of {machine} is too old: update it to stop servers."
        )
    found = held.add_stop(machine, session_id, port)
    return respond(
        request, {"stop": {"id": found["id"], "state": found["state"], "code": found["code"]}}, 202
    )


@router.post("/sessions/remote/runner/dev-servers")
async def runner_report(request: Request, device: RunnerDevice) -> Response:
    """The runner's latest servers, each with the session whose folder its process runs in."""
    body = await read_json(request, 256 * 1024)
    machine = body.get("machine")
    if not device.machine or machine != device.machine:
        raise invalid("machine", f"This runner works for {device.machine}.")
    mine = await run_in_threadpool(_owned, request, machine, servers_of(body.get("servers")))
    kept = state_of(request).reported(machine, mine)
    return respond(request, {"kept": kept})


@router.post("/sessions/remote/runner/dev-server-requests/{request_id}")
async def runner_answer(request_id: str, request: Request, device: RunnerDevice) -> Response:
    """The runner's answer to a stop: ``done``, ``refused`` or ``failed``."""
    body = await read_json(request)
    machine = body.get("machine")
    if not device.machine or machine != device.machine:
        raise invalid("machine", f"This runner works for {device.machine}.")
    if not _REQUEST_ID.fullmatch(request_id):
        raise not_found("No such request.")
    result = body.get("result")
    if result not in RESULTS:
        raise invalid("result", f"result is one of {RESULTS}.")
    code = body.get("code")
    state_of(request).answered(machine, request_id, result, code if code in CODES else None)
    return respond(request, {"kept": True})
