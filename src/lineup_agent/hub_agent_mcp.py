"""The MCP servers and skills a computer's agents would load, from the apps (docs/hub-api.md
§8.23, feature ``computers_mcp``): per computer and per allowed folder, user, project and plugin
ones, with their origin and a static health, and an off switch for the runs the app starts (runner
1.22).

The runner only reads the agents' own files. What it says here is a name, a kind of place, a file
name relative to it, a transport and a health: the hub keeps no command, argument, address,
variable or absolute path, and refuses to hand a request anything but an agent and a name from the
last scan. Requests and the latest scan live in memory: after a restart the app asks again.
"""

from __future__ import annotations

import re
import uuid
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import redaction
from lineup_agent.hub import ROUTE, HubError, invalid, not_found, read_json, require_device, respond
from lineup_agent.hub_agent_clis import QUEUE_WAIT, _line
from lineup_agent.hub_computers import is_older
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

MCP_RUNNER = "1.22"
HEALTH_RUNNER = "1.23"
AGENTS = ("claude", "codex")
KINDS = ("scan", "set", "commands", "health")
# What the computers screen lists: a "commands" request belongs to a session's menu
# (hub_composer_aids.py).
SHOWN_KINDS = ("scan", "set", "health")
RESULTS = ("done", "failed", "refused")
CODES = (
    "set_off",
    "not_found",
    "unsupported_name",
    "error",
    "invalid",
    "not_allowed",
    "probe_off",
    "untrusted",
    "not_approved",
)
CHECKS = ("ok", "sign_in", "failed", "unknown")
SCOPES = ("user", "project", "plugin")
TRANSPORTS = ("stdio", "http", "sse")
HEALTHS = ("ok", "missing_program", "unknown")
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:@ -]{0,79}")
ANSWER_WAIT = timedelta(minutes=2)
KEPT_REQUESTS = 12
KEPT_SLASH = 100
# A session's menu of commands and skills: how many, what a name is (no space: it is typed after
# a "/" or a "$"), the kinds, and the words of a description.
MAX_SLASH = 300
SLASH_KINDS = ("command", "skill")
SLASH_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.:@-]{0,79}")
SLASH_DESCRIPTION = 160
MAX_SERVERS = 200
MAX_SKILLS = 300
_REQUEST_ID = re.compile(r"mc_[0-9a-f]{16}")


def _now() -> datetime:
    return datetime.now(UTC)


def _folder(value: Any) -> str | None:
    text = _line(value, 80)
    return text if text and NAME.fullmatch(text) else None


def _entry(item: Any, server: bool) -> dict[str, Any] | None:
    """One server or skill as its runner described it, cleaned: only known fields and values."""
    if not isinstance(item, dict) or item.get("agent") not in AGENTS:
        return None
    name = _line(item.get("name"), 80)
    if not name or not NAME.fullmatch(name) or item.get("scope") not in SCOPES:
        return None
    found: dict[str, Any] = {
        "agent": item["agent"],
        "name": name,
        "scope": item["scope"],
        "folder": _folder(item.get("folder")),
        "origin": _line(item.get("origin"), 80),
    }
    if server:
        found["transport"] = item["transport"] if item.get("transport") in TRANSPORTS else None
        found["health"] = item["health"] if item.get("health") in HEALTHS else "unknown"
        found["off"] = item.get("off") is True
    return found


def entries_of(value: Any, server: bool, limit: int) -> list[dict[str, Any]]:
    found = (_entry(i, server) for i in (value if isinstance(value, list) else [])[:limit])
    return [e for e in found if e]


def rights_of(value: Any) -> dict[str, Any] | None:
    """What a runner (1.22) says a run loads, for the session's rights page: the same entries,
    without their agent, transport or health. None from an older runner."""
    if not isinstance(value, dict):
        return None

    def keep(items: Any, server: bool, limit: int) -> list[dict[str, Any]]:
        found = []
        for item in items if isinstance(items, list) else []:
            entry = _entry({**item, "agent": "claude"} if isinstance(item, dict) else None, server)
            if entry:
                entry.pop("agent")
                entry.pop("transport", None)
                entry.pop("health", None)
                entry.pop("folder", None)
                found.append(entry)
        return found[:limit]

    return {
        "servers": keep(value.get("servers"), True, MAX_SERVERS),
        "skills": keep(value.get("skills"), False, MAX_SKILLS),
        "truncated": value.get("truncated") is True,
    }


def slash_entries(value: Any) -> list[dict[str, Any]]:
    """What a runner (1.23) says of a session's commands and skills: a name, a kind, the kind
    of place it comes from and one line of description, written by whoever made it, so it is
    redacted and cut here again and is only ever shown, never sent to an agent by itself."""
    found: list[dict[str, Any]] = []
    seen: set[tuple[str, str]] = set()
    for item in (value if isinstance(value, list) else [])[:MAX_SLASH]:
        if not isinstance(item, dict) or item.get("kind") not in SLASH_KINDS:
            continue
        name = _line(item.get("name"), 80)
        if not name or not SLASH_NAME.fullmatch(name) or item.get("scope") not in SCOPES:
            continue
        if (item["kind"], name) in seen:
            continue
        seen.add((item["kind"], name))
        text = _line(item.get("description"), SLASH_DESCRIPTION)
        found.append(
            {
                "name": name,
                "kind": item["kind"],
                "scope": item["scope"],
                "description": redaction.redact(text) if text else None,
            }
        )
    return found


class McpRequests:
    """The apps' requests until their runner answers, each computer's latest scan, and the
    computer's own switch as its last poll said it."""

    def __init__(self) -> None:
        self.requests: dict[str, dict[str, Any]] = {}
        self.state: dict[str, dict[str, Any]] = {}
        self.switches: dict[str, str] = {}
        # A session's commands and skills as its runner last read them (hub_composer_aids.py).
        self.slash: dict[str, dict[str, Any]] = {}
        self.checks: dict[str, dict[tuple[str, str, str | None], dict[str, str]]] = {}

    def noted(self, machine: str, allowed: Any, probe: Any = None) -> None:
        if allowed in ("on", "off"):
            self.switches[machine] = allowed
        if probe in ("on", "off") and machine in self.state:
            self.state[machine]["probe"] = probe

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
        self, machine: str, kind: str, target: str | None, agent: str | None = None, **extra: Any
    ) -> dict[str, Any]:
        """A request, or the one for the same thing still waiting."""
        self.expire()
        for item in self.requests.values():
            same = (item["machine"], item["kind"], item["target"]) == (machine, kind, target)
            if same and item["state"] in ("queued", "sent"):
                return item
        request_id = "mc_" + uuid.uuid4().hex[:16]
        self.requests[request_id] = {
            "id": request_id,
            "machine": machine,
            "kind": kind,
            "target": target,
            "agent": agent,
            "state": "queued",
            "code": None,
            "detail": None,
            "created": _now(),
            **extra,
        }
        return self.requests[request_id]

    def for_runner(self, machine: str) -> list[dict[str, Any]]:
        """The requests waiting for this computer's runner, handed over once."""
        self.expire()
        taken = []
        for item in self.requests.values():
            if item["machine"] == machine and item["state"] == "queued":
                item["state"] = "sent"
                sent = {"id": item["id"], "kind": item["kind"], "target": item["target"]}
                for key in ("agent", "name", "folder"):
                    if item.get(key) or (item["kind"] == "health" and key in item):
                        sent[key] = item.get(key)
                taken.append(sent)
        return taken

    def answered(self, machine: str, request_id: str, body: dict[str, Any]) -> None:
        item = self.requests.get(request_id)
        if item is None or item["machine"] != machine or item["state"] not in ("queued", "sent"):
            return
        item.update(state=body["result"], code=body["code"], detail=body["detail"])
        if item["kind"] == "commands":
            if body["result"] == "done" and body["items"] is not None:
                self.slash.pop(item["target"], None)
                self.slash[item["target"]] = {"at": _now(), "items": body["items"]}
                while len(self.slash) > KEPT_SLASH:
                    self.slash.pop(next(iter(self.slash)))
            return
        if item["kind"] == "health" and body["result"] == "done" and body["health"] in CHECKS:
            item["health"] = body["health"]
            self.checks.setdefault(machine, {})[(item["agent"], item["name"], item["folder"])] = {
                "state": body["health"],
                "at": iso(_now()),
            }
        if body["servers"] is not None:
            self.state[machine] = {
                "reported_at": iso(_now()),
                "servers": body["servers"],
                "skills": body["skills"],
                "truncated": body["truncated"],
                "probe": body["probe"],
            }

    def recent(self, machine: str) -> list[dict[str, Any]]:
        self.expire()
        mine = [
            i
            for i in self.requests.values()
            if i["machine"] == machine and i["kind"] in SHOWN_KINDS
        ]
        mine.sort(key=lambda i: i["created"], reverse=True)
        return [request_json(i) for i in mine[:KEPT_REQUESTS]]


def request_json(item: dict[str, Any]) -> dict[str, Any]:
    found = {
        "id": item["id"],
        "kind": item["kind"],
        "target": item["target"],
        "state": item["state"],
        "code": item["code"],
        "detail": item["detail"],
        "created_at": iso(item["created"]),
    }
    if item["kind"] == "health":
        found["health"] = item.get("health")
    return found


def requests_of(request: Request) -> McpRequests:
    found: McpRequests | None = getattr(request.app.state, "hub_mcp_requests", None)
    if found is None:
        found = McpRequests()
        request.app.state.hub_mcp_requests = found
    return found


def _runner_state(request: Request, machine: str) -> tuple[str, Any]:
    """``ready``, ``needs_update`` (older than 1.22), ``offline`` or ``none`` (no runner)."""
    row = _runner_row(request, machine)
    if row is None:
        raise not_found("No such computer.")
    if machine not in _runners(request):
        return "none", row
    if row["runner_version"] and is_older(row["runner_version"], MCP_RUNNER):
        return "needs_update", row
    if not row["last_poll_at"] or row["last_poll_at"] < iso(_now() - ONLINE_WITHIN):
        return "offline", row
    return "ready", row


def _view(request: Request, machine: str) -> dict[str, Any]:
    _machine(request, machine)
    state, row = _runner_state(request, machine)
    held = requests_of(request)
    seen = held.state.get(machine, {})
    checks = held.checks.get(machine, {})
    return {
        "machine": machine,
        "runner": state,
        "runner_version": row["runner_version"],
        "allow": held.switches.get(machine),
        "probe": seen.get("probe"),
        "reported_at": seen.get("reported_at"),
        "servers": [
            {**s, "checked": checks.get((s["agent"], s["name"], s["folder"]))}
            for s in seen.get("servers", [])
        ],
        "skills": seen.get("skills", []),
        "truncated": seen.get("truncated", False),
        "requests": held.recent(machine),
    }


def _ready(request: Request, machine: str) -> McpRequests:
    _machine(request, machine)
    state, _ = _runner_state(request, machine)
    if state == "needs_update":
        raise HubError(
            409,
            "runner_too_old",
            f"The runner of {machine} is too old: update it to see its MCP servers and skills.",
        )
    if state != "ready":
        raise HubError(409, "runner_offline", f"{machine} is not online.")
    return requests_of(request)


@router.get("/sessions/computers/{machine}/agent-mcp")
async def get_agent_mcp(machine: str, request: Request, _: AppDevice) -> Response:
    """The computer's MCP servers and skills as its runner last described them, and the latest
    requests with how they went (the app polls this after one)."""
    return respond(request, await run_in_threadpool(_view, request, machine))


@router.post("/sessions/computers/{machine}/agent-mcp/refresh")
async def refresh_agent_mcp(machine: str, request: Request, _: AppDevice) -> Response:
    """Asks the runner to read the agents' files again."""
    held = await run_in_threadpool(_ready, request, machine)
    return respond(request, {"request": request_json(held.add(machine, "scan", None))}, 202)


@router.post("/sessions/computers/{machine}/agent-mcp/servers")
async def set_agent_mcp(machine: str, request: Request, device: AppDevice) -> Response:
    """Turns a server off (or on again) for the runs the app starts on that computer. A trusted
    device only; the name is one the last scan listed, and the runner checks it again."""
    body = await read_json(request)
    agent, name, off = body.get("agent"), body.get("name"), body.get("off")
    if agent not in AGENTS:
        raise invalid("agent", f"agent is one of {AGENTS}.")
    if not isinstance(name, str) or not NAME.fullmatch(name):
        raise invalid("name", "name is a server's name.")
    if not isinstance(off, bool):
        raise invalid("off", "off is true or false.")
    check_trusted(request, device)
    held = await run_in_threadpool(_ready, request, machine)
    if held.switches.get(machine) == "off":
        raise HubError(409, "mcp_set_off", f"Turning servers off from the app is off on {machine}.")
    seen = held.state.get(machine, {}).get("servers", [])
    if off and not any(s["agent"] == agent and s["name"] == name for s in seen):
        raise not_found("No such server: read the computer's servers first.")
    found = held.add(machine, "set", f"{agent}:{name}:{'off' if off else 'on'}")
    return respond(request, {"request": request_json(found)}, 202)


@router.post("/sessions/computers/{machine}/agent-mcp/health")
async def check_agent_mcp(machine: str, request: Request, device: AppDevice) -> Response:
    """Starts one listed server on its computer for a few seconds to check it (``ok``, ``sign_in``
    or ``failed``), on a trusted device's tap and only when that computer's own switch allows it.
    The name and folder are the last scan's: the runner looks the entry up itself and the hub
    never learns the command or address."""
    body = await read_json(request)
    agent, name, folder = body.get("agent"), body.get("name"), body.get("folder")
    if agent not in AGENTS:
        raise invalid("agent", f"agent is one of {AGENTS}.")
    if not isinstance(name, str) or not NAME.fullmatch(name):
        raise invalid("name", "name is a server's name.")
    if folder is not None and (not isinstance(folder, str) or not NAME.fullmatch(folder)):
        raise invalid("folder", "folder is the allowed folder's id, or left out.")
    check_trusted(request, device)
    held = await run_in_threadpool(_ready, request, machine)
    _, row = _runner_state(request, machine)
    if row["runner_version"] and is_older(row["runner_version"], HEALTH_RUNNER):
        raise HubError(409, "runner_too_old", f"The runner of {machine} is too old to check.")
    seen = held.state.get(machine, {})
    if seen.get("probe") == "off":
        raise HubError(
            409,
            "health_off",
            f"{machine} does not start servers to check them: run `session_remote.py mcp "
            "--health allow` on it.",
        )
    listed = any(
        s["agent"] == agent and s["name"] == name and s["folder"] == folder
        for s in seen.get("servers", [])
    )
    if not listed:
        raise not_found("No such server: read the computer's servers first.")
    target = f"{agent}:{folder or '-'}:{name}"
    found = held.add(machine, "health", target, agent=agent, name=name, folder=folder)
    return respond(request, {"request": request_json(found)}, 202)


@router.post("/sessions/remote/runner/mcp-requests/{request_id}")
async def runner_answer(request_id: str, request: Request, device: RunnerDevice) -> Response:
    """The runner's answer to a request: ``done``, ``refused`` or ``failed``, with what it read."""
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
    clean: dict[str, Any] = {
        "result": result,
        "code": code if code in CODES else None,
        "detail": _line(body.get("detail"), 100),
        "servers": entries_of(body["servers"], True, MAX_SERVERS) if "servers" in body else None,
        "skills": entries_of(body.get("skills"), False, MAX_SKILLS),
        "truncated": body.get("truncated") is True,
        "items": slash_entries(body["items"]) if "items" in body else None,
        "probe": body.get("probe") if body.get("probe") in ("on", "off") else None,
        "health": body.get("health"),
    }
    requests_of(request).answered(machine, request_id, clean)
    return respond(request, {"kept": True})
