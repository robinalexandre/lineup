"""Local usage analytics (docs/usage-analytics.md, docs/hub-api.md §35): which screens and
actions of the Lineup apps are used, which loads are slow and whether a notification led to
the screen it pointed at, kept in ``HUB_DIR/usage.sqlite`` on the user's own server.

Only names, counts and durations are kept. Every event goes through ``validate_event``, an
allow-list: the kinds, the fields of each kind and the shape of every value are fixed, so
no message, mail, pull request or transcript text can get in, and a field the list does not
know is refused, never ignored. Nothing here leaves the server.
"""

from __future__ import annotations

import contextlib
import os
import re
import sqlite3
import threading
from collections import defaultdict
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

DB_FILE = "usage.sqlite"

MAX_BATCH = 100
# A screen, an action, a notification kind: a short slug, never a phrase.
NAME = re.compile(r"[a-z][a-z0-9_.]{0,39}")
EVENT_ID = re.compile(r"[A-Za-z0-9-]{8,40}")
MAX_MS = 600_000
# A load slower than this is worth an event; the apps send nothing for a quicker one.
SLOW_MS = 1_500
# Seconds within which the screen a notification pointed at must open for the notification
# to count as followed.
FOLLOW_WINDOW = 30
RETENTION_OPTIONS = (7, 30, 90, 180, 365)
SUMMARY_DAYS = (7, 30, 90)
TOP = 8

KINDS = ("screen_opened", "action_used", "slow_load", "notification_opened")
# kind -> the fields it may carry, besides ``kind``, ``name``, ``at`` and ``id``.
EXTRA_FIELDS: dict[str, tuple[str, ...]] = {
    "screen_opened": (),
    "action_used": (),
    "slow_load": ("ms",),
    "notification_opened": ("target",),
}
COMMON_FIELDS = ("kind", "name", "at", "id")

_SCHEMA = """
CREATE TABLE IF NOT EXISTS events (
    device TEXT NOT NULL,
    event_id TEXT,
    kind TEXT NOT NULL,
    name TEXT NOT NULL,
    at INTEGER NOT NULL,
    ms INTEGER,
    target TEXT
);
CREATE UNIQUE INDEX IF NOT EXISTS events_once ON events (device, event_id)
    WHERE event_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS events_at ON events (at);
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
"""


class UsageError(ValueError):
    """An event the allow-list refuses; ``field`` names what was wrong."""

    def __init__(self, field: str, message: str) -> None:
        super().__init__(message)
        self.field = field


def _slug(value: Any, field: str) -> str:
    if not isinstance(value, str) or NAME.fullmatch(value) is None:
        raise UsageError(
            field, f"{field} must be a short name: lowercase letters, digits, _ and . only."
        )
    return value


def _instant(value: Any, now: datetime) -> int:
    if not isinstance(value, str):
        raise UsageError("at", "at must be an ISO 8601 UTC time.")
    try:
        moment = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as exc:
        raise UsageError("at", "at must be an ISO 8601 UTC time.") from exc
    if moment.tzinfo is None:
        raise UsageError("at", "at must carry a time zone.")
    if moment > now + timedelta(days=1):
        raise UsageError("at", "at is in the future.")
    return int(moment.timestamp())


def validate_event(raw: Any, now: datetime | None = None) -> dict[str, Any]:
    """The event as it is kept, or ``UsageError``. Anything outside the allow-list is
    refused: an unknown kind, an unknown field, a name that is not a slug, a duration that
    is not a number."""
    now = now or datetime.now(UTC)
    if not isinstance(raw, dict):
        raise UsageError("events", "An event is an object.")
    kind = raw.get("kind")
    if kind not in KINDS:
        raise UsageError("kind", f"kind must be one of {', '.join(KINDS)}.")
    allowed = (*COMMON_FIELDS, *EXTRA_FIELDS[kind])
    for key in raw:
        if key not in allowed:
            raise UsageError(
                key, f"{key} is not a field of {kind}: names, counts and durations only."
            )
    event: dict[str, Any] = {
        "kind": kind,
        "name": _slug(raw.get("name"), "name"),
        "at": _instant(raw.get("at"), now),
        "id": None,
        "ms": None,
        "target": None,
    }
    if (event_id := raw.get("id")) is not None:
        if not isinstance(event_id, str) or EVENT_ID.fullmatch(event_id) is None:
            raise UsageError("id", "id must be 8 to 40 letters, digits or dashes.")
        event["id"] = event_id
    if kind == "slow_load":
        ms = raw.get("ms")
        if isinstance(ms, bool) or not isinstance(ms, int) or not 0 <= ms <= MAX_MS:
            raise UsageError("ms", f"ms must be a whole number from 0 to {MAX_MS}.")
        event["ms"] = ms
    if kind == "notification_opened":
        event["target"] = _slug(raw.get("target"), "target")
    return event


def validate_batch(body: Any, now: datetime | None = None) -> list[dict[str, Any]]:
    if not isinstance(body, dict) or set(body) - {"events"}:
        raise UsageError("events", 'The body is {"events": [...]}.')
    events = body.get("events")
    if not isinstance(events, list) or not events:
        raise UsageError("events", "events must be a list of events.")
    if len(events) > MAX_BATCH:
        raise UsageError("events", f"At most {MAX_BATCH} events in one post.")
    return [validate_event(item, now) for item in events]


def _percentile(values: list[int], share: float) -> int:
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(share * len(ordered)))]


@dataclass
class UsageStore:
    """The events on this server. ``retention_days`` is the user's choice when they made
    one, else ``default_retention``."""

    path: Path
    default_retention: int = 90

    def __post_init__(self) -> None:
        self.path = Path(self.path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()
        self._db = sqlite3.connect(self.path, check_same_thread=False, isolation_level=None)
        with contextlib.suppress(OSError):
            os.chmod(self.path, 0o600)
        self._db.execute("PRAGMA journal_mode=WAL")
        self._db.executescript(_SCHEMA)
        self._purged = 0.0

    def close(self) -> None:
        with self._lock:
            self._db.close()

    @property
    def retention_days(self) -> int:
        with self._lock:
            row = self._db.execute("SELECT value FROM meta WHERE key = 'retention_days'").fetchone()
        try:
            return int(row[0]) if row else self.default_retention
        except ValueError:
            return self.default_retention

    def set_retention(self, days: int) -> None:
        with self._lock:
            self._db.execute(
                "INSERT OR REPLACE INTO meta (key, value) VALUES ('retention_days', ?)",
                (str(days),),
            )
        self.purge()

    def add(self, device: str, events: list[dict[str, Any]], now: datetime | None = None) -> int:
        """Keeps the events; one sent again (same ``id`` from the same device) is kept once."""
        oldest = int(((now or datetime.now(UTC)) - timedelta(days=self.retention_days)).timestamp())
        kept = [e for e in events if e["at"] >= oldest]
        with self._lock:
            self._db.execute("BEGIN")
            try:
                cursor = self._db.executemany(
                    "INSERT OR IGNORE INTO events (device, event_id, kind, name, at, ms, target) "
                    "VALUES (?, ?, ?, ?, ?, ?, ?)",
                    [
                        (device, e["id"], e["kind"], e["name"], e["at"], e["ms"], e["target"])
                        for e in kept
                    ],
                )
                self._db.execute("COMMIT")
            except Exception:
                self._db.execute("ROLLBACK")
                raise
            stored = cursor.rowcount
        self._purge_now_and_then()
        return stored

    def purge(self, now: datetime | None = None) -> int:
        """Drops what is older than the retention; returns how many events went."""
        cutoff = int(((now or datetime.now(UTC)) - timedelta(days=self.retention_days)).timestamp())
        with self._lock:
            return self._db.execute("DELETE FROM events WHERE at < ?", (cutoff,)).rowcount

    def _purge_now_and_then(self) -> None:
        stamp = datetime.now(UTC).timestamp()
        if stamp - self._purged > 3600:
            self._purged = stamp
            self.purge()

    def clear(self) -> int:
        """Forgets every event: the switch was turned off, or the user asked."""
        with self._lock:
            return self._db.execute("DELETE FROM events").rowcount

    def status(self) -> dict[str, Any]:
        with self._lock:
            count, first = self._db.execute("SELECT COUNT(*), MIN(at) FROM events").fetchone()
        return {"events": count, "since": first}

    def summary(self, days: int, now: datetime | None = None) -> dict[str, Any]:
        now = now or datetime.now(UTC)
        since = int((now - timedelta(days=days)).timestamp())
        with self._lock:
            rows = self._db.execute(
                "SELECT device, kind, name, at, ms, target FROM events WHERE at >= ? ORDER BY at",
                (since,),
            ).fetchall()
        opened: dict[str, int] = defaultdict(int)
        actions: dict[str, int] = defaultdict(int)
        loads: dict[str, list[int]] = defaultdict(list)
        notified: dict[str, list[tuple[str, str, int]]] = defaultdict(list)
        screens_at: dict[tuple[str, str], list[int]] = defaultdict(list)
        for device, kind, name, at, ms, target in rows:
            if kind == "screen_opened":
                opened[name] += 1
                screens_at[(device, name)].append(at)
            elif kind == "action_used":
                actions[name] += 1
            elif kind == "slow_load":
                loads[name].append(ms or 0)
            elif kind == "notification_opened":
                notified[name].append((device, target or "", at))
        notifications = []
        for name, taps in notified.items():
            followed = sum(
                any(at <= shown <= at + FOLLOW_WINDOW for shown in screens_at[(device, target)])
                for device, target, at in taps
            )
            notifications.append({"name": name, "opened": len(taps), "followed": followed})
        notifications.sort(key=lambda row: (-row["opened"], row["name"]))
        slow = [
            {
                "name": name,
                "count": len(values),
                "median_ms": _percentile(values, 0.5),
                "p90_ms": _percentile(values, 0.9),
                "max_ms": max(values),
            }
            for name, values in loads.items()
        ]
        slow.sort(key=lambda row: (-row["p90_ms"], row["name"]))
        return {
            "days": days,
            "events": len(rows),
            "first_event_at": rows[0][3] if rows else None,
            "screens": _ranked(opened),
            "actions": _ranked(actions),
            "slow": slow[:TOP],
            "notifications": notifications[:TOP],
        }


def _ranked(counts: dict[str, int]) -> dict[str, list[dict[str, Any]]]:
    """The most and the least used of what was seen at least once."""
    rows = [{"name": name, "count": count} for name, count in counts.items()]
    most = sorted(rows, key=lambda row: (-row["count"], row["name"]))
    least = sorted(rows, key=lambda row: (row["count"], row["name"]))
    return {"most": most[:TOP], "least": least[:TOP]}
