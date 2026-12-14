"""WhatsApp's session, restarted when it gets stuck (docs/chat.md "When WhatsApp stops
answering").

WAHA's session can drop after an error of WhatsApp's and stay in ``STARTING``, its engine
disconnected, until someone restarts it; the login survives a restart. The chat tells the
watchdog each read that worked or failed. Once the reads failed for ``after_seconds`` in a
row, it reads the session's status:

- ``STARTING`` or ``STOPPED``, or the engine not connected: the session is restarted, one
  restart at a time, the next one only after a growing wait (``backoff_minutes``) and at
  most ``daily_restarts`` in 24 hours. The wait starts over once the session worked for
  ``STEADY`` in a row; the 24 hours do not, so a session that keeps falling never loops.
- ``SCAN_QR_CODE`` or ``FAILED``: never restarted, as only the user can link the phone again.

When the restarts are used up or the user must link the phone, the watchdog keeps a
*problem*: Lineup's Today shows it in "Needs you" and Settings on the WhatsApp chat, and its
listeners push it once per incident. It clears at the first read that works. The restarts
and the problem are kept in ``DATA_DIR/whatsapp-watchdog.json``, so a server restart neither
resets the cap nor pushes again.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import tempfile
from collections.abc import Callable, Sequence
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, Protocol

import httpx

log = logging.getLogger(__name__)

STATE_FILE = "whatsapp-watchdog.json"
DAY = timedelta(hours=24)
# The session worked this long in a row: the next incident starts with the shortest wait.
STEADY = timedelta(minutes=30)
# While the reads fail, the session's status is read at most this often.
CHECK_EVERY = timedelta(seconds=60)

RESTARTABLE = frozenset({"STARTING", "STOPPED"})
# What the app shows (hub-api.md §5.1, ``reason`` ``channel_<state>``).
STUCK = "stuck"
RELINK = "relink"
FAILED = "failed"
NEEDS_USER = {"SCAN_QR_CODE": RELINK, "FAILED": FAILED}

Listener = Callable[[dict[str, Any] | None], None]


class Session(Protocol):
    async def session_info(self) -> dict[str, Any]: ...

    async def restart_session(self) -> None: ...


def engine_connected(info: dict[str, Any]) -> bool | None:
    """What the engine says of its connection (``engine.gows.connected`` with GOWS), None
    when it says nothing."""
    engine = info.get("engine")
    if not isinstance(engine, dict):
        return None
    if isinstance(engine.get("connected"), bool):
        return engine["connected"]
    for value in engine.values():
        if isinstance(value, dict) and isinstance(value.get("connected"), bool):
            return value["connected"]
    return None


def _iso(moment: datetime) -> str:
    return moment.astimezone(UTC).isoformat(timespec="seconds").replace("+00:00", "Z")


def _moment(value: Any) -> datetime | None:
    if not isinstance(value, str):
        return None
    try:
        moment = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return moment if moment.tzinfo else None


class SessionWatchdog:
    def __init__(
        self,
        session: Session,
        path: Path | None,
        *,
        name: str = "default",
        after_seconds: float = 180,
        backoff_minutes: Sequence[int] = (5, 15, 60),
        daily_restarts: int = 4,
        clock: Callable[[], datetime] | None = None,
    ) -> None:
        self._session = session
        self._path = path
        self._name = name
        self._after = timedelta(seconds=max(0.0, after_seconds))
        self._backoff = [timedelta(minutes=max(0, m)) for m in backoff_minutes] or [timedelta()]
        self._daily = max(0, daily_restarts)
        self._clock = clock or (lambda: datetime.now(UTC))
        self._lock = asyncio.Lock()
        self._down_since: datetime | None = None
        self._up_since: datetime | None = None
        self._next_check: datetime | None = None
        self.listeners: list[Listener] = []
        self._restarts: list[datetime] = []
        self._streak = 0
        self._problem: dict[str, Any] | None = None
        self._load()

    # --- State ------------------------------------------------------------------------

    def _load(self) -> None:
        if self._path is None:
            return
        try:
            data = json.loads(self._path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            return
        except (OSError, ValueError) as exc:
            log.warning("%s unreadable (%s): the watchdog starts afresh", self._path, exc)
            return
        if not isinstance(data, dict):
            return
        restarts = data.get("restarts")
        self._restarts = [
            m for m in (_moment(r) for r in (restarts if isinstance(restarts, list) else [])) if m
        ]
        streak = data.get("streak")
        self._streak = streak if isinstance(streak, int) and streak >= 0 else 0
        problem = data.get("problem")
        if (
            isinstance(problem, dict)
            and problem.get("state") in (STUCK, RELINK, FAILED)
            and _moment(problem.get("since"))
        ):
            restarts = problem.get("restarts")
            self._problem = {
                "state": problem["state"],
                "since": problem["since"],
                "status": str(problem.get("status") or ""),
                "restarts": restarts if isinstance(restarts, int) else 0,
            }

    def _save(self) -> None:
        if self._path is None:
            return
        content = {
            "restarts": [_iso(r) for r in self._restarts],
            "streak": self._streak,
            "problem": self._problem,
        }
        try:
            self._path.parent.mkdir(parents=True, exist_ok=True)
            handle, temporary = tempfile.mkstemp(dir=self._path.parent, prefix=".whatsapp-")
            try:
                with os.fdopen(handle, "w", encoding="utf-8") as file:
                    json.dump(content, file, indent=2)
                    file.write("\n")
                os.replace(temporary, self._path)
            except BaseException:
                Path(temporary).unlink(missing_ok=True)
                raise
        except OSError as exc:
            log.warning("%s not written: %s", self._path, exc)

    @property
    def problem(self) -> dict[str, Any] | None:
        """``{"state": "stuck" | "relink" | "failed", "since", "status", "restarts"}`` while
        WhatsApp needs the user, None otherwise."""
        return dict(self._problem) if self._problem else None

    def _today(self, now: datetime) -> list[datetime]:
        return [r for r in self._restarts if now - r < DAY]

    def _tell(self, problem: dict[str, Any] | None) -> None:
        for listener in self.listeners:
            try:
                listener(problem)
            except Exception:
                log.exception("A listener of the WhatsApp watchdog failed")

    def _raise(self, state: str, status: str, now: datetime) -> None:
        """Keeps the problem; a new incident is told to the listeners, a change of state
        within it only updates it (one push per incident)."""
        restarts = len(self._today(now))
        if self._problem is not None:
            if self._problem["state"] == state:
                return
            self._problem = {**self._problem, "state": state, "status": status}
            self._save()
            log.warning("WhatsApp still unavailable, now %s (status %s)", state, status)
            self._tell(self.problem)
            return
        self._problem = {"state": state, "since": _iso(now), "status": status, "restarts": restarts}
        self._save()
        log.warning(
            "WhatsApp needs the user: %s (status %s, %d restarts in 24 h)", state, status, restarts
        )
        self._tell(self.problem)

    # --- What the chat tells ----------------------------------------------------------

    async def worked(self) -> None:
        """A read of the chat worked."""
        now = self._clock()
        self._down_since = None
        self._next_check = None
        if self._up_since is None:
            self._up_since = now
        cleared = self._problem is not None
        if cleared:
            log.info("WhatsApp works again: %s cleared", self._problem["state"])
            self._problem = None
        steady = bool(self._streak) and now - self._up_since >= STEADY
        if steady:
            self._streak = 0
        if cleared or steady:
            self._save()
        if cleared:
            self._tell(None)

    async def failed(self) -> None:
        """A read of the chat failed: past ``after_seconds`` in a row, the session is looked
        at (``check``), one look at a time."""
        now = self._clock()
        self._up_since = None
        if self._down_since is None:
            self._down_since = now
        if now - self._down_since < self._after:
            return
        if self._next_check is not None and now < self._next_check:
            return
        if self._lock.locked():
            return
        async with self._lock:
            self._next_check = now + CHECK_EVERY
            try:
                await self.check(now)
            except Exception:
                log.exception("The WhatsApp watchdog failed")

    def _wait(self) -> timedelta:
        if self._streak <= 0:
            return timedelta()
        return self._backoff[min(self._streak, len(self._backoff)) - 1]

    async def check(self, now: datetime) -> None:
        try:
            info = await self._session.session_info()
        except (httpx.HTTPError, ValueError) as exc:
            log.warning("WhatsApp watchdog: the session's status not read: %s", exc)
            return
        status = str(info.get("status") or "")
        connected = engine_connected(info)
        if status in NEEDS_USER:
            self._raise(NEEDS_USER[status], status, now)
            return
        if status not in RESTARTABLE and connected is not False:
            return
        if len(self._today(now)) >= self._daily:
            self._raise(STUCK, status, now)
            return
        last = self._restarts[-1] if self._restarts else None
        if last is not None and now - last < self._wait():
            return
        self._restarts = [*self._today(now), now]
        self._streak += 1
        self._save()
        down = int((now - self._down_since).total_seconds()) if self._down_since else 0
        log.warning(
            "WhatsApp session %s restarted: status %s, engine connected %s, unavailable for "
            "%d s (restart %d in 24 h, %d in a row)",
            self._name,
            status or "unknown",
            "unknown" if connected is None else str(connected).lower(),
            down,
            len(self._restarts),
            self._streak,
        )
        # The next look waits for after_seconds again: the restart takes a moment.
        self._down_since = now
        try:
            await self._session.restart_session()
        except httpx.HTTPError as exc:
            log.warning("WhatsApp watchdog: the restart failed: %s", exc)
