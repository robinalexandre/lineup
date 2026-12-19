"""The agents' command-line programs on a computer, from the apps (docs/hub-api.md §8.18, feature
``computers_clis``): which of Claude Code and Codex are installed, their version and the latest
one, whether each is signed in (yes or no), what each can do from the app, an update started
from a trusted device, the computer's checks and the runner's redacted connection log (runner
1.15).

The hub never sends a command, a path or a program name: a request names an agent by its id and
the runner runs only its own fixed commands, with no shell, and only when its own switch
(``clis allow``) is on. Requests and the latest answers live in memory: after a restart the app
asks again.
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

CLIS_RUNNER = "1.15"
AGENTS = ("claude", "codex", "gemini", "opencode", "copilot", "cursor")
KINDS = ("scan", "doctor", "log", "update")
RESULTS = ("done", "failed", "refused")
CODES = (
    "unsupported",
    "update_off",
    "not_installed",
    "busy",
    "timeout",
    "failed",
    "error",
    "invalid",
)
CHECKS = ("git", "disk", "agent_signed_in", "tool", "setup_script")
STATUSES = ("ok", "warn", "fail")
QUEUE_WAIT = timedelta(seconds=90)
ANSWER_WAIT = timedelta(minutes=8)
KEPT_REQUESTS = 12
MAX_LOG_LINES = 60
_REQUEST_ID = re.compile(r"cl_[0-9a-f]{16}")


def _now() -> datetime:
    return datetime.now(UTC)


def _line(value: Any, limit: int) -> str | None:
    if not isinstance(value, str):
        return None
    text = "".join(c for c in value if c.isprintable()).strip()
    return text[:limit] or None


def _version(value: Any) -> str | None:
    text = _line(value, 30)
    return text if text and all(c.isdigit() or c == "." for c in text) else None


def _yes_no(value: Any) -> bool | None:
    return value if isinstance(value, bool) else None


def cli_of(item: Any) -> dict[str, Any] | None:
    """One agent's program as its runner described it, cleaned: only known fields, and the
    signed-in state as yes, no or unknown."""
    if not isinstance(item, dict) or item.get("id") not in AGENTS:
        return None
    supports = item.get("supports")
    return {
        "id": item["id"],
        "installed": item.get("installed") is True,
        "version": _version(item.get("version")),
        "latest": _version(item.get("latest")),
        "outdated": _yes_no(item.get("outdated")),
        "signed_in": _yes_no(item.get("signed_in")),
        "can_update": item.get("can_update") is True,
        # Runner 1.23: the oldest release Lineup drives (an agent reached through ACP has
        # one) and whether this one is at or above it; null when Lineup sets none or the
        # release could not be read.
        "minimum": _version(item.get("minimum")),
        "meets_minimum": _yes_no(item.get("meets_minimum")),
        "supports": sorted(k for k, v in supports.items() if v is True and isinstance(k, str))[:40]
        if isinstance(supports, dict)
        else [],
    }


def clis_of(value: Any) -> list[dict[str, Any]]:
    found = (cli_of(i) for i in (value if isinstance(value, list) else [])[:8])
    return [c for c in found if c]


def check_of(item: Any) -> dict[str, Any] | None:
    if not isinstance(item, dict) or item.get("id") not in CHECKS:
        return None
    if item.get("status") not in STATUSES:
        return None
    value = item.get("value")
    ok = isinstance(value, int) and not isinstance(value, bool) and value >= 0
    return {
        "id": item["id"],
        "status": item["status"],
        "subject": _line(item.get("subject"), 120),
        "value": value if ok else None,
    }


def checks_of(value: Any) -> list[dict[str, Any]]:
    found = (check_of(i) for i in (value if isinstance(value, list) else [])[:200])
    return [c for c in found if c]


class CliRequests:
    """The apps' requests until their runner answers, each computer's latest answers, and the
    computer's own switches as its last poll said them."""

    def __init__(self) -> None:
        self.requests: dict[str, dict[str, Any]] = {}
        self.state: dict[str, dict[str, Any]] = {}
        self.switches: dict[str, dict[str, str]] = {}

    def noted(self, machine: str, update: Any, auto: Any) -> None:
        if update in ("on", "off"):
            self.switches[machine] = {
                "update": update,
                "auto": auto if auto in ("on", "off") else "off",
            }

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
        request_id = "cl_" + uuid.uuid4().hex[:16]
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

    def answered(self, machine: str, request_id: str, body: dict[str, Any]) -> None:
        item = self.requests.get(request_id)
        if item is None or item["machine"] != machine or item["state"] not in ("queued", "sent"):
            return
        item.update(state=body["result"], code=body["code"], detail=body["detail"])
        held = self.state.setdefault(machine, {})
        stamp = iso(_now())
        if body["clis"] is not None:
            held["clis"], held["reported_at"] = body["clis"], stamp
        if body["checks"] is not None:
            held["checks"], held["checked_at"] = body["checks"], stamp
        if body["log"] is not None:
            held["log"], held["logged_at"] = body["log"], stamp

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


def requests_of(request: Request) -> CliRequests:
    found: CliRequests | None = getattr(request.app.state, "hub_cli_requests", None)
    if found is None:
        found = CliRequests()
        request.app.state.hub_cli_requests = found
    return found


def _runner_state(request: Request, machine: str) -> tuple[str, Any]:
    """``ready``, ``needs_update`` (older than 1.15), ``offline`` or ``none`` (no runner)."""
    row = _runner_row(request, machine)
    if row is None:
        raise not_found("No such computer.")
    if machine not in _runners(request):
        return "none", row
    if row["runner_version"] and is_older(row["runner_version"], CLIS_RUNNER):
        return "needs_update", row
    if not row["last_poll_at"] or row["last_poll_at"] < iso(_now() - ONLINE_WITHIN):
        return "offline", row
    return "ready", row


def _view(request: Request, machine: str) -> dict[str, Any]:
    _machine(request, machine)
    state, row = _runner_state(request, machine)
    held = requests_of(request)
    seen = held.state.get(machine, {})
    switches = held.switches.get(machine, {})
    return {
        "machine": machine,
        "runner": state,
        "runner_version": row["runner_version"],
        "update": switches.get("update"),
        "auto": switches.get("auto"),
        "reported_at": seen.get("reported_at"),
        "clis": seen.get("clis", []),
        "checked_at": seen.get("checked_at"),
        "checks": seen.get("checks", []),
        "logged_at": seen.get("logged_at"),
        "log": seen.get("log", []),
        "requests": held.recent(machine),
    }


def _ready(request: Request, machine: str) -> CliRequests:
    _machine(request, machine)
    state, _ = _runner_state(request, machine)
    if state == "needs_update":
        raise HubError(
            409,
            "runner_too_old",
            f"The runner of {machine} is too old: update it to see its agents.",
        )
    if state != "ready":
        raise HubError(409, "runner_offline", f"{machine} is not online.")
    return requests_of(request)


@router.get("/sessions/computers/{machine}/agent-clis")
async def get_agent_clis(machine: str, request: Request, _: AppDevice) -> Response:
    """The computer's agents as its runner last described them, its checks and log, and the
    latest requests with how they went (the app polls this after one)."""
    return respond(request, await run_in_threadpool(_view, request, machine))


@router.post("/sessions/computers/{machine}/agent-clis/{what}")
async def ask_agent_clis(machine: str, what: str, request: Request, _: AppDevice) -> Response:
    """Asks the runner to look again (``refresh``), run the computer's checks (``doctor``) or
    read its connection log (``log``)."""
    kinds = {"refresh": "scan", "doctor": "doctor", "log": "log"}
    if what not in kinds:
        raise not_found("No such request.")
    held = await run_in_threadpool(_ready, request, machine)
    found = held.add(machine, kinds[what], None)
    return respond(request, {"request": request_json(found)}, 202)


@router.post("/sessions/computers/{machine}/agent-clis/{agent}/update")
async def update_agent_cli(
    machine: str, agent: str, request: Request, device: AppDevice
) -> Response:
    """Runs the agent's own update command. A trusted device only, and only on a computer
    whose switch (``clis allow``) is on."""
    if agent not in AGENTS:
        raise not_found("No such agent.")
    body = await read_json(request)
    if body.get("confirmed") is not True:
        raise invalid("confirmed", "confirmed is true once the user confirmed the update.")
    check_trusted(request, device)
    held = await run_in_threadpool(_ready, request, machine)
    if held.switches.get(machine, {}).get("update") == "off":
        raise HubError(409, "cli_update_off", f"Updates from the app are off on {machine}.")
    found = held.add(machine, "update", agent)
    return respond(request, {"request": request_json(found)}, 202)


@router.post("/sessions/remote/runner/cli-requests/{request_id}")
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
    log = body.get("log")
    clean: dict[str, Any] = {
        "result": result,
        "code": code if code in CODES else None,
        "detail": _line(body.get("detail"), 100),
        "clis": clis_of(body["clis"]) if "clis" in body else None,
        "checks": checks_of(body["checks"]) if "checks" in body else None,
        "log": [t for t in (_line(x, 240) for x in log[:MAX_LOG_LINES]) if t]
        if isinstance(log, list)
        else None,
    }
    requests_of(request).answered(machine, request_id, clean)
    return respond(request, {"kept": True})
