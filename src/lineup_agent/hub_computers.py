"""Each computer's status for the Hub (docs/hub-api.md §8.9): battery, CPU, memory, free
disk and uptime as its uploader or runner measured them (clients/session_upload), kept per
computer with when they were seen, read by the app, and a push when the disk is almost full
or the battery low while a session runs.

Only numbers reach the hub: no process, path, volume or network name. The hub never asks
a computer for them; a computer that stops reporting just shows "last seen" aging.
"""

from __future__ import annotations

import json
import logging
import math
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import session_notes
from lineup_agent.config import get_settings
from lineup_agent.device_wake import DEFAULT_MINUTES, MAX_MINUTES, WakeError, WakeRefused, Wakers
from lineup_agent.hub import (
    _MACHINE,
    ROUTE,
    HubError,
    invalid,
    not_found,
    read_json,
    require_device,
    respond,
)
from lineup_agent.hub_push import Event
from lineup_agent.hub_sessions import (
    EARLIEST_INSTANT,
    LATEST_AHEAD,
    OPEN_LIFETIME,
    SessionStore,
    session_store,
    uploader_machine,
)
from lineup_agent.hub_store import Device, iso
from lineup_agent.i18n import strings

log = logging.getLogger(__name__)
router = APIRouter(prefix=ROUTE, include_in_schema=False)

UploaderDevice = Annotated[Device, Depends(require_device("uploader"))]
AppDevice = Annotated[Device, Depends(require_device("app"))]

OSES = ("macos", "linux", "windows", "other")
STATUS_BODY = 16 * 1024
MAX_BYTES = 2**50
MAX_UPTIME = 10 * 366 * 86400

# Warnings (API §8.9). A warning starts at these, and ends once the figure is back past the
# second pair (a disk or a battery hovering at the line does not push again and again).
DISK_LOW_RATIO = 0.05
DISK_LOW_BYTES = 2 * 2**30
DISK_OK_RATIO = 0.08
DISK_OK_BYTES = 3 * 2**30
BATTERY_LOW = 15
BATTERY_OK = 25
WARNINGS = ("disk_low", "battery_low")

# The versions of clients/session_upload this hub expects (API §8.9): a computer whose uploader
# or runner reports an older one shows "needs update". Raised with the client's own VERSION.
EXPECTED_UPLOADER = "1.8"
EXPECTED_RUNNER = "1.23"
MAX_VERSION = 20

# A computer's state (API §8.9): online while its runner asks (it polls at least every 25 s;
# hub_sessions_remote.ONLINE_WITHIN) or its uploader reported lately (every 15 minutes at
# most, while Claude Code runs). After it said it goes to sleep, a report within the grace is
# its runner's last poll before sleeping, not a sign it woke.
RUNNER_WITHIN = timedelta(seconds=90)
SEEN_WITHIN = timedelta(minutes=20)
ASLEEP_GRACE = timedelta(seconds=60)
SLEEP_SWITCH = ("on", "off")


def version_key(version: Any) -> tuple[int, ...] | None:
    """``"1.10"`` as ``(1, 10)``; None for anything that is not dotted numbers."""
    if not isinstance(version, str) or not version or len(version) > MAX_VERSION:
        return None
    parts = version.split(".")
    if not all(part.isascii() and part.isdigit() and len(part) <= 6 for part in parts):
        return None
    return tuple(int(part) for part in parts)


def is_older(version: Any, expected: str) -> bool:
    """A reported version older than the expected one; one not reported or unreadable is
    unknown, never "older"."""
    found, wanted = version_key(version), version_key(expected)
    if found is None or wanted is None:
        return False
    width = max(len(found), len(wanted))
    pad = (0,) * width
    return found + pad[len(found) :] < wanted + pad[len(wanted) :]


def needs_update(runner: Any, uploader: Any) -> list[str]:
    """Which of the two clients of a computer is older than this hub expects."""
    found = []
    if is_older(uploader, EXPECTED_UPLOADER):
        found.append("uploader")
    if is_older(runner, EXPECTED_RUNNER):
        found.append("runner")
    return found


def _integer(value: Any, field: str, high: int, low: int = 0) -> int:
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise invalid(field, f"{field} is a whole number.")
    if not low <= value <= high:
        raise invalid(field, f"{field} is between {low} and {high}.")
    return int(value)


def _flag(value: Any, field: str) -> bool:
    if not isinstance(value, bool):
        raise invalid(field, f"{field} is true or false.")
    return value


def _object(value: Any, field: str) -> dict[str, Any] | None:
    if value is None:
        return None
    if not isinstance(value, dict):
        raise invalid(field, f"{field} is an object or null.")
    return value


def _instant(value: Any, now: datetime) -> datetime:
    """When the computer measured; one missing, unreadable or out of range is now."""
    if isinstance(value, str):
        try:
            moment = datetime.fromisoformat(value)
        except ValueError:
            return now
        moment = (moment if moment.tzinfo else moment.replace(tzinfo=UTC)).astimezone(UTC)
        if EARLIEST_INSTANT <= moment <= now + LATEST_AHEAD:
            return moment.replace(microsecond=0)
    return now.replace(microsecond=0)


def parse_status(body: dict[str, Any], now: datetime) -> dict[str, Any]:
    """``PUT /sessions/status``: each figure optional, None when the computer cannot read it."""
    system = body.get("os")
    battery = _object(body.get("battery"), "battery")
    cpu = _object(body.get("cpu"), "cpu")
    memory = _object(body.get("memory"), "memory")
    disk = _object(body.get("disk"), "disk")
    uptime = body.get("uptime_seconds")
    version = body.get("uploader_version")
    parsed: dict[str, Any] = {
        "os": system if system in OSES else "other",
        "uploader_version": version if version_key(version) is not None else None,
        "observed_at": _instant(body.get("observed_at"), now),
        "battery": None,
        "cpu": None,
        "memory": None,
        "disk": None,
        "uptime_seconds": None,
    }
    if battery is not None:
        parsed["battery"] = {
            "percent": _integer(battery.get("percent"), "battery.percent", 100),
            "charging": _flag(battery.get("charging", False), "battery.charging"),
            "plugged": _flag(battery.get("plugged", False), "battery.plugged"),
        }
    if cpu is not None:
        percent = cpu.get("percent")
        if isinstance(percent, bool) or not isinstance(percent, (int, float)):
            raise invalid("cpu.percent", "percent is a number from 0 to 100.")
        if not 0 <= percent <= 100:
            raise invalid("cpu.percent", "percent is a number from 0 to 100.")
        parsed["cpu"] = {
            "percent": round(float(percent), 1),
            "cores": _integer(cpu.get("cores", 1), "cpu.cores", 4096, 1),
        }
    if memory is not None:
        total = _integer(memory.get("total"), "memory.total", MAX_BYTES, 1)
        available = _integer(memory.get("available"), "memory.available", MAX_BYTES)
        parsed["memory"] = {"total": total, "available": min(available, total)}
    if disk is not None:
        total = _integer(disk.get("total"), "disk.total", MAX_BYTES, 1)
        free = _integer(disk.get("free"), "disk.free", MAX_BYTES)
        parsed["disk"] = {"total": total, "free": min(free, total)}
    if uptime is not None:
        parsed["uptime_seconds"] = _integer(uptime, "uptime_seconds", MAX_UPTIME)
    return parsed


def warnings_of(status: dict[str, Any], held: set[str] | frozenset[str] = frozenset()) -> list[str]:
    """The warnings this status carries; a warning already ``held`` ends only past its
    second threshold."""
    found = []
    disk = status.get("disk")
    if disk:
        ratio = disk["free"] / disk["total"]
        if "disk_low" in held:
            low = ratio < DISK_OK_RATIO or disk["free"] < DISK_OK_BYTES
        else:
            low = ratio < DISK_LOW_RATIO or disk["free"] < DISK_LOW_BYTES
        if low:
            found.append("disk_low")
    battery = status.get("battery")
    if battery:
        if "battery_low" in held:
            low = battery["percent"] < BATTERY_OK and not battery["plugged"]
        else:
            low = battery["percent"] <= BATTERY_LOW and not battery["plugged"]
        if low:
            found.append("battery_low")
    return found


def _stored(row: Any) -> dict[str, Any]:
    def loaded(text: str | None) -> Any:
        try:
            return json.loads(text) if text else None
        except ValueError:
            return None

    return {
        "machine": row["machine"],
        "os": row["os"],
        "observed_at": row["observed_at"],
        "battery": loaded(row["battery"]),
        "cpu": loaded(row["cpu"]),
        "memory": loaded(row["memory"]),
        "disk": loaded(row["disk"]),
        "uptime_seconds": row["uptime_seconds"],
        "uploader_version": row["uploader_version"],
    }


def store_status(store: SessionStore, machine: str, status: dict[str, Any]) -> dict[str, Any]:
    """Keeps the computer's latest. Answers ``stored`` (a report seen before the one kept
    is left out) and the warnings that begin now while a session runs, for the push."""
    now = store.now()
    observed = iso(status["observed_at"])
    with store.lock, store.db:
        row = store.db.execute(
            "SELECT observed_at, warned FROM machine_status WHERE machine = ?", (machine,)
        ).fetchone()
        if row is not None and row["observed_at"] > observed:
            return {"stored": False, "begin": []}
        try:
            warned = json.loads(row["warned"]) if row is not None else {}
        except ValueError:
            warned = {}
        if not isinstance(warned, dict):
            warned = {}
        warned = {kind: when for kind, when in warned.items() if kind in WARNINGS}
        active = warnings_of(status, frozenset(warned))
        running = session_running(store, machine, now)
        begin = [kind for kind in active if kind not in warned] if running else []
        warned = {kind: when for kind, when in warned.items() if kind in active}
        for kind in begin:
            warned[kind] = iso(now)
        store.db.execute(
            "INSERT INTO machine_status (machine, os, battery, cpu, memory, disk, "
            "uptime_seconds, observed_at, received_at, warned, uploader_version) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT (machine) DO UPDATE SET os = excluded.os, battery = excluded.battery, "
            "cpu = excluded.cpu, memory = excluded.memory, disk = excluded.disk, "
            "uptime_seconds = excluded.uptime_seconds, observed_at = excluded.observed_at, "
            "received_at = excluded.received_at, warned = excluded.warned, "
            "uploader_version = COALESCE(excluded.uploader_version, uploader_version)",
            (
                machine,
                status["os"],
                json.dumps(status["battery"]) if status["battery"] else None,
                json.dumps(status["cpu"]) if status["cpu"] else None,
                json.dumps(status["memory"]) if status["memory"] else None,
                json.dumps(status["disk"]) if status["disk"] else None,
                status["uptime_seconds"],
                observed,
                iso(now),
                json.dumps(warned),
                status["uploader_version"],
            ),
        )
    return {"stored": True, "begin": begin, "warned": warned}


def session_running(store: SessionStore, machine: str, now: datetime) -> bool:
    """A session is open on this computer, or the app is driving one there. Called under
    the store's lock."""
    cutoff = iso(now - OPEN_LIFETIME)
    opened = store.db.execute(
        "SELECT 1 FROM open_sessions o JOIN sessions s ON s.id = o.session_id "
        "AND s.machine = o.machine WHERE o.machine = ? AND o.opened_at >= ? LIMIT 1",
        (machine, cutoff),
    ).fetchone()
    if opened is not None:
        return True
    driven = store.db.execute(
        "SELECT 1 FROM remote_commands WHERE machine = ? AND state IN ('queued', 'running') "
        "LIMIT 1",
        (machine,),
    ).fetchone()
    return driven is not None


def _parsed(stamp: str) -> datetime:
    return datetime.fromisoformat(stamp).astimezone(UTC)


def _state(
    store: SessionStore, machine: str, running: bool, seen: str, runner_online: bool, now: datetime
) -> str:
    """``running``, ``asleep`` (it said it went to sleep and nothing came since), ``online``
    (its runner asks, or it reported lately) or ``offline``."""
    if running:
        return "running"
    slept = store.db.execute(
        "SELECT state, ended_at FROM remote_sleeps WHERE machine = ? "
        "ORDER BY created_at DESC, id DESC LIMIT 1",
        (machine,),
    ).fetchone()
    if slept is not None and slept["state"] == "sleeping" and slept["ended_at"]:
        # The runner's last poll may come in the seconds before the computer sleeps.
        if _parsed(seen) < _parsed(slept["ended_at"]) + ASLEEP_GRACE:
            return "asleep"
    if runner_online or _parsed(seen) >= now - SEEN_WITHIN:
        return "online"
    return "offline"


def _computer(
    store: SessionStore, row: Any, now: datetime, wakeable: frozenset[str]
) -> dict[str, Any]:
    machine = row["machine"]
    status = _stored(row)
    status["warnings"] = warnings_of(status)
    status["running"] = session_running(store, machine, now)
    status["runner_version"] = row["runner_version"]
    status["needs_update"] = needs_update(row["runner_version"], row["uploader_version"])
    polled = row["last_poll_at"]
    runner_online = bool(polled) and _parsed(polled) >= now - RUNNER_WITHIN
    seen = max(stamp for stamp in (row["observed_at"], polled) if stamp)
    status["last_seen_at"] = seen
    status["runner_online"] = runner_online
    status["state"] = _state(store, machine, status["running"], seen, runner_online, now)
    # Wake and sleep (API §8.9): set up in WAKE_DEVICES for this machine, and the computer's
    # own switch for sleep as its runner last said it (null: no runner, or one too old).
    status["wake"] = machine in wakeable
    status["sleep"] = row["sleep"] if row["sleep"] in SLEEP_SWITCH else None
    # Whether it keeps itself awake while a session runs, as its runner last said it (null: no
    # runner, or one older than 1.10).
    status["awake"] = row["awake"] if row["awake"] in SLEEP_SWITCH else None
    return status


def _rows(store: SessionStore, machine: str | None = None) -> list[Any]:
    where, args = ("WHERE s.machine = ? ", (machine,)) if machine else ("", ())
    return store.db.execute(
        "SELECT s.*, r.runner_version, r.last_poll_at, r.sleep, r.awake FROM machine_status s "  # noqa: S608
        f"LEFT JOIN remote_machines r ON r.machine = s.machine {where}ORDER BY s.machine",
        args,
    ).fetchall()


def computers(store: SessionStore, wakeable: frozenset[str] = frozenset()) -> dict[str, Any]:
    """``GET /sessions/computers``: every computer that ever reported, by name."""
    now = store.now()
    with store.lock:
        found = [_computer(store, row, now, wakeable) for row in _rows(store)]
    return {
        "computers": found,
        "expected_versions": {"uploader": EXPECTED_UPLOADER, "runner": EXPECTED_RUNNER},
    }


def computer(
    store: SessionStore, machine: str, wakeable: frozenset[str] = frozenset()
) -> dict[str, Any] | None:
    """``GET /sessions/computers/{machine}``: one computer, None when it never reported."""
    now = store.now()
    with store.lock:
        rows = _rows(store, machine)
        return _computer(store, rows[0], now, wakeable) if rows else None


def wakers_of(app: Any) -> Wakers | None:
    """The computers the server may wake (WAKE_DEVICES, device_wake.py), as the agent's
    tools hold them."""
    wakers = getattr(app.state, "wakers", None)
    return wakers if wakers else None


def wakeable(app: Any) -> frozenset[str]:
    """The machine names a WAKE_DEVICES entry wakes: its ``machine``, else its ``name``,
    compared with the name the computer's uploader and runner are paired under."""
    wakers = wakers_of(app)
    return frozenset(wakers.machines) if wakers else frozenset()


# --- The warnings' push --------------------------------------------------------------------


def alert_event(machine: str, kind: str, status: dict[str, Any], since: str) -> Event:
    """The push of a warning, in the session category (so a mute of the computer or of
    session pushes holds), opened on the Sessions list where the computers are."""
    s = strings(get_settings().language or "en")
    if kind == "disk_low":
        disk = status["disk"]
        title = s.hub_push_computer_disk.format(machine=machine)
        body = s.hub_push_computer_disk_body.format(
            free=_size(disk["free"]), total=_size(disk["total"])
        )
    else:
        title = s.hub_push_computer_battery.format(machine=machine)
        body = s.hub_push_computer_battery_body.format(percent=status["battery"]["percent"])
    return Event(
        kind="session.prompt",
        item_id=f"computer:{machine}",
        space="pro",
        title=title,
        body=body,
        thread="sessions",
        url="hub://sessions",
        occurrence=f"{kind}:{since}",
        machine=machine,
    )


def _size(value: int) -> str:
    gigabytes = value / 2**30
    if gigabytes >= 1000:
        return f"{gigabytes / 1024:.1f} TB"
    return f"{gigabytes:.1f} GB" if gigabytes < 100 else f"{gigabytes:.0f} GB"


def push_alerts(app: Any, machine: str, status: dict[str, Any], stored: dict[str, Any]) -> None:
    center = getattr(app.state, "hub_push", None)
    if center is None or not getattr(center, "enabled", False):
        return
    for kind in stored.get("begin", []):
        center.notify(alert_event(machine, kind, status, stored["warned"][kind]))


async def note_status(app: Any, store: SessionStore, machine: str, body: dict[str, Any]) -> bool:
    """Stores a status and pushes the warnings it begins."""
    status = parse_status(body, store.now())
    stored = await run_in_threadpool(store_status, store, machine, status)
    if stored["begin"]:
        push_alerts(app, machine, status, stored)
    center = getattr(app.state, "hub_push", None)
    if stored["stored"] and center is not None and getattr(center, "enabled", False):
        center.note_presence(machine, body.get("presence"))
    return stored["stored"]


async def note_runner_status(request: Request, machine: str, status: Any) -> None:
    """A runner's poll carries its computer's status; a bad one never fails the poll."""
    store = getattr(request.app.state, "hub_sessions", None)
    if store is None or not isinstance(status, dict):
        return
    try:
        await note_status(request.app, store, machine, status)
    except Exception as error:  # noqa: BLE001 (the poll matters more than a status)
        log.info("A runner's status was left out: %s", error)


@router.put("/sessions/status")
async def put_status(request: Request, device: UploaderDevice) -> Response:
    store = session_store(request)
    body = await read_json(request, STATUS_BODY)
    machine = uploader_machine(body, device)
    await run_in_threadpool(session_notes.note_report, request.app, machine, body)
    stored = await note_status(request.app, store, machine, body)
    return respond(request, {"machine": machine, "stored": stored})


@router.get("/sessions/computers")
async def get_computers(request: Request, _: AppDevice) -> Response:
    store = session_store(request)
    found = await run_in_threadpool(computers, store, wakeable(request.app))
    return respond(request, found)


@router.get("/sessions/computers/{machine}")
async def get_computer(machine: str, request: Request, _: AppDevice) -> Response:
    store = session_store(request)
    if not _MACHINE.fullmatch(machine):
        raise not_found("No such computer.")
    found = await run_in_threadpool(computer, store, machine, wakeable(request.app))
    if found is None:
        raise not_found("No such computer.")
    return respond(request, {"computer": found})


@router.post("/sessions/computers/{machine}/wake")
async def wake_computer(machine: str, request: Request, _: AppDevice) -> Response:
    """Wakes the computer the way ``wake_device`` does (device_wake.py) and says whether it
    answered: ``awake``, ``sent`` (no address to tell) or ``silent``."""
    session_store(request)
    body = await read_json(request)
    minutes = body.get("minutes", DEFAULT_MINUTES)
    if isinstance(minutes, bool) or not isinstance(minutes, int):
        raise invalid("minutes", f"minutes is a whole number from 1 to {MAX_MINUTES}.")
    if not 1 <= minutes <= MAX_MINUTES:
        raise invalid("minutes", f"minutes is a whole number from 1 to {MAX_MINUTES}.")
    wakers = wakers_of(request.app)
    waker = wakers.machines.get(machine) if wakers else None
    if waker is None:
        raise HubError(
            409, "no_wake", f"{machine} is not set up for waking (WAKE_DEVICES, docs/wake.md)."
        )
    try:
        outcome = await waker.wake(minutes)
    except WakeRefused as error:
        raise HubError(
            502, "wake_refused", f"The computer's wake service refused: {error}"
        ) from None
    except WakeError as error:
        raise HubError(502, "wake_failed", str(error)) from None
    return respond(request, {"machine": machine, "outcome": outcome, "minutes": minutes})
