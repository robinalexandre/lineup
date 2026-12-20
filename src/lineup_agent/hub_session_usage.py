"""Each computer's Claude plan limits for the Hub (docs/hub-api.md §8.6): the 5-hour and
weekly windows its uploader reports, as Claude Code's own status line or stream-json shows
them, and what the app reads to draw its gauges.

Only numbers reach the hub: a percentage and a reset time per window, when they were seen,
and which of Claude Code's outputs they come from. The hub never asks anyone for them.
"""

from __future__ import annotations

import json
import math
import re
from datetime import datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.hub import ROUTE, invalid, read_json, require_device, respond
from lineup_agent.hub_sessions import SessionStore, _instant, session_store, uploader_machine
from lineup_agent.hub_store import Device, iso

WINDOWS = ("five_hour", "seven_day")
SOURCES = ("statusline", "stream", "codex")
# The source of a Codex plan reading: kept apart from Claude's, never mixed into its gauges.
CODEX = "codex"
# The chip on Sessions: a window at or past this share of the plan.
WARN_AT = 80
# A reset time this far from now is not one of a 5-hour or a weekly window.
RESET_RANGE = timedelta(days=8)
LIMITS_BODY = 16 * 1024
# How long each reading is kept: a session older than this shows no quota share any more.
POINTS_KEPT = timedelta(days=90)
ACCOUNT_ID = re.compile(r"[a-z0-9][a-z0-9-]{0,31}")

router = APIRouter(prefix=ROUTE, include_in_schema=False)

UploaderDevice = Annotated[Device, Depends(require_device("uploader"))]
AppDevice = Annotated[Device, Depends(require_device("app"))]


def _window(value: Any, field: str, now: datetime) -> dict[str, Any] | None:
    if value is None:
        return None
    if not isinstance(value, dict):
        raise invalid(field, f"{field} is an object or null.")
    used = value.get("used_percentage")
    if isinstance(used, bool) or not isinstance(used, (int, float)) or not math.isfinite(used):
        raise invalid(f"{field}.used_percentage", "used_percentage is a number from 0 to 100.")
    if not 0 <= used <= 1000:
        raise invalid(f"{field}.used_percentage", "used_percentage is a number from 0 to 100.")
    resets_at = value.get("resets_at")
    if resets_at is None:
        raise invalid(f"{field}.resets_at", "resets_at is required.")
    moment = _moment(resets_at, f"{field}.resets_at")
    if not now - RESET_RANGE <= moment <= now + RESET_RANGE:
        raise invalid(f"{field}.resets_at", "resets_at is within a week of now.")
    return {"used_percentage": round(float(used), 2), "resets_at": iso(moment)}


def _moment(value: Any, field: str) -> datetime:
    if not isinstance(value, str):
        raise invalid(field, f"{field} is an ISO 8601 instant.")
    try:
        moment = datetime.fromisoformat(value)
    except ValueError:
        raise invalid(field, f"{field} is an ISO 8601 instant.") from None
    if moment.tzinfo is None:
        raise invalid(field, f"{field} carries its offset.")
    return moment


def parse_report(body: dict[str, Any], device: Device, now: datetime) -> dict[str, Any]:
    """``PUT /sessions/usage``: the computer's windows as last seen; each optional."""
    machine = uploader_machine(body, device)
    observed = body.get("observed_at")
    observed_at = _instant(observed, "observed_at") if observed is not None else None
    if observed_at is None:
        raise invalid("observed_at", "observed_at is an instant up to now.")
    source = body.get("source")
    if source not in SOURCES:
        raise invalid("source", f"source is one of {', '.join(SOURCES)}.")
    windows = {}
    for name in WINDOWS:
        window = _window(body.get(name), name, now)
        if window is not None:
            windows[name] = window
    # The account the windows were read for (runner 1.23; absent: the computer's own).
    account = body.get("account")
    if account is not None and not (isinstance(account, str) and ACCOUNT_ID.fullmatch(account)):
        raise invalid("account", "account is an account's id.")
    return {
        "machine": machine,
        "observed_at": observed_at,
        "source": source,
        "windows": windows,
        "account": account,
    }


def _store_codex_report(store: SessionStore, report: dict[str, Any]) -> bool:
    """The computer's latest Codex windows; a reading older than the stored one is dropped,
    unless it is for another account (the user switched: the new account's reading stands)."""
    now = store.now()
    machine, observed_at = report["machine"], report["observed_at"]
    with store.lock, store.db:
        row = store.db.execute(
            "SELECT observed_at, account FROM machine_codex_limits WHERE machine = ?", (machine,)
        ).fetchone()
        if (
            row is not None
            and row["observed_at"] > observed_at
            and row["account"] == report["account"]
        ):
            return False
        store.db.execute(
            "INSERT INTO machine_codex_limits "
            "(machine, windows, observed_at, received_at, account) "
            "VALUES (?, ?, ?, ?, ?) ON CONFLICT (machine) DO UPDATE SET "
            "windows = excluded.windows, observed_at = excluded.observed_at, "
            "received_at = excluded.received_at, account = excluded.account",
            (machine, json.dumps(report["windows"]), observed_at, iso(now), report["account"]),
        )
    return True


def store_report(store: SessionStore, report: dict[str, Any]) -> bool:
    """Keeps every reading a while, for the sessions' quota shares (claude_quota), and the
    computer's latest as its gauges; one seen before the stored latest is only history.
    A Codex reading (source ``codex``) only replaces the computer's Codex windows."""
    if report["source"] == CODEX:
        return _store_codex_report(store, report)
    now = store.now()
    machine, observed_at = report["machine"], report["observed_at"]
    with store.lock, store.db:
        store.db.executemany(
            "INSERT OR IGNORE INTO limit_points (machine, window, observed_at, resets_at, used) "
            "VALUES (?, ?, ?, ?, ?)",
            [
                (machine, kind, observed_at, window["resets_at"], window["used_percentage"])
                for kind, window in report["windows"].items()
            ],
        )
        store.db.execute(
            "DELETE FROM limit_points WHERE observed_at < ?", (iso(now - POINTS_KEPT),)
        )
        row = store.db.execute(
            "SELECT observed_at, account FROM machine_limits WHERE machine = ?", (machine,)
        ).fetchone()
        if (
            row is not None
            and row["observed_at"] > observed_at
            and row["account"] == report["account"]
        ):
            store.db.execute(
                "UPDATE machine_limits SET since = MIN(COALESCE(since, ?), ?) WHERE machine = ?",
                (observed_at, observed_at, machine),
            )
            return False
        store.db.execute(
            "INSERT INTO machine_limits "
            "(machine, windows, source, observed_at, received_at, since, account) "
            "VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT (machine) DO UPDATE SET "
            "windows = excluded.windows, source = excluded.source, "
            "observed_at = excluded.observed_at, received_at = excluded.received_at, "
            "since = MIN(COALESCE(since, excluded.since), excluded.since), "
            "account = excluded.account",
            (
                machine,
                json.dumps(report["windows"]),
                report["source"],
                observed_at,
                iso(now),
                observed_at,
                report["account"],
            ),
        )
    return True


def _tightest_first(windows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The fullest window first; between two as full, the one that resets later."""
    return sorted(windows, key=lambda w: (-w["used_percentage"], w["kind"] != "seven_day"))


def _gauges(rows: list[Any], now: datetime) -> dict[str, Any]:
    machines = []
    overall: dict[str, dict[str, Any]] = {}
    for row in rows:
        try:
            stored = json.loads(row["windows"])
        except ValueError:
            stored = {}
        windows = []
        for kind in WINDOWS:
            window = stored.get(kind) if isinstance(stored, dict) else None
            if not isinstance(window, dict):
                continue
            try:
                resets = datetime.fromisoformat(window["resets_at"])
                used = float(window["used_percentage"])
            except (KeyError, TypeError, ValueError):
                continue
            if resets <= now:
                continue
            entry = {"kind": kind, "used_percentage": used, "resets_at": window["resets_at"]}
            windows.append(entry)
            best = overall.get(kind)
            if best is None or used > best["used_percentage"]:
                overall[kind] = {**entry, "machine": row["machine"]}
        windows = _tightest_first(windows)
        machines.append(
            {
                "machine": row["machine"],
                "observed_at": row["observed_at"],
                "source": row["source"],
                "windows": windows,
                "warning": bool(windows) and windows[0]["used_percentage"] >= WARN_AT,
                # The account these windows were read for, when it is not the computer's own.
                **({"account": row["account"]} if row["account"] else {}),
            }
        )
    machines.sort(key=lambda m: -(m["windows"][0]["used_percentage"] if m["windows"] else -1))
    total = _tightest_first(list(overall.values()))
    return {
        "warn_at": WARN_AT,
        "machines": machines,
        "overall": {"windows": total} if total else None,
        "warning": bool(total) and total[0]["used_percentage"] >= WARN_AT,
    }


def limits(store: SessionStore) -> dict[str, Any]:
    """``GET /sessions/usage``: per computer its windows still running, tightest first, and
    over all computers the fullest of each window. A window whose reset passed says
    nothing any more: it is dropped, never shown as 0. ``codex`` is the same for the Codex
    plan, present once a computer reported it."""
    now = store.now()
    with store.lock:
        rows = store.db.execute(
            "SELECT machine, windows, source, observed_at, account FROM machine_limits "
            "ORDER BY machine"
        ).fetchall()
        codex_rows = store.db.execute(
            "SELECT machine, windows, ? AS source, observed_at, account FROM machine_codex_limits "
            "ORDER BY machine",
            (CODEX,),
        ).fetchall()
    found = _gauges(rows, now)
    if codex_rows:
        found["codex"] = _gauges(codex_rows, now)
    return found


@router.put("/sessions/usage")
async def put_usage(request: Request, device: UploaderDevice) -> Response:
    store = session_store(request)
    body = await read_json(request, LIMITS_BODY)
    report = parse_report(body, device, store.now())
    stored = await run_in_threadpool(store_report, store, report)
    return respond(request, {"machine": report["machine"], "stored": stored})


@router.get("/sessions/usage")
async def get_usage(request: Request, _: AppDevice) -> Response:
    store = session_store(request)
    found = await run_in_threadpool(limits, store)
    # Sessions queued to continue when a window resets (hub_session_handover.py): left out on a
    # hub without that queue.
    handover = getattr(request.app.state, "hub_handover", None)
    if handover is not None:
        found["continuations"] = await run_in_threadpool(handover.waiting)
    return respond(request, found)
