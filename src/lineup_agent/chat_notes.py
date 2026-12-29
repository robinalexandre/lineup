"""Notes from the conversations with the assistant (docs/knowledge.md, "Notes from your
conversations with the assistant").

Each morning, once ``at`` has passed, each finished day of the journal (journal.py) not read yet
goes through the same curator as the coding sessions (session_notes.py): a decision, a lasting
fact, a rule the user stated, never the small talk.

The journal already leaves out what a turn that read others' content answered. Here, the
assistant's own tasks are left out too, a request that quotes somebody is not the user's word,
and a turn or a note about confidential work or a topic the user leaves out is dropped.

``DATA_DIR/kb-chat-notes.json`` keeps the days read. A day that failed is tried again an hour
later, then the next mornings, and given up after ``TRIES_IN_ALL``.
"""

from __future__ import annotations

import asyncio
import logging
from collections.abc import Awaitable, Callable, Mapping
from datetime import date, datetime, time, timedelta
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

from lineup_agent import curation
from lineup_agent.journal import Journal
from lineup_agent.picture_notes import NotesWriter
from lineup_agent.redaction import redact
from lineup_agent.session_notes import (
    CHECK_SECONDS,
    MAX_SESSION_CHARS,
    RELAYED,
    REPORTS,
    RETRY_AFTER,
    USER,
    Book,
    Conversation,
    _curate,
    _logged,
    _quoted,
    _shortened,
)
from lineup_agent.tools.assistant_notes import holds_secret

log = logging.getLogger(__name__)

STATE_FILE = "kb-chat-notes.json"
DAYS_BACK = 7
TRIES_A_DAY = 3
TRIES_IN_ALL = 6
# A day with less than this from the user has nothing worth a call to the model.
MIN_USER_CHARS = 80
AGENT = "assistant"


def conversation(
    day: date, entries: list[dict[str, Any]], may_keep: Callable[[str], bool]
) -> Conversation | None:
    """A day of the journal as the curator reads a session, None when it holds nothing to read."""
    lines: list[str] = []
    said = 0
    human = False
    for entry in entries:
        if entry.get("scheduled") or entry.get("display") == "review":
            continue
        request, reply = str(entry.get("request") or ""), str(entry.get("reply") or "")
        if not request.strip() or not may_keep(f"{request}\n{reply}"):
            continue
        at = str(entry.get("at") or "")[11:16]
        who = RELAYED if entry.get("quoted") else USER
        human = human or who == USER
        said += len(request) if who == USER else 0
        lines += [f"**{who} ({at}):** {_quoted(redact(request))}", ""]
        if reply and not entry.get("tainted"):
            lines += [f"**Assistant ({at}):** {_quoted(redact(reply))}", ""]
    if said < MIN_USER_CHARS:
        return None
    name = f"assistant-{day.isoformat()}"
    head = [
        "---",
        f"session: {name}",
        f"agent: {AGENT}",
        'title: "Conversations with the user\'s personal assistant, not about code"',
        "---",
        "",
    ]
    text = _shortened("\n".join([*head, *lines]), MAX_SESSION_CHARS)
    return Conversation(name, None, "server", AGENT, text, len(entries), "perso", human)


class ChatNotes:
    def __init__(
        self,
        book: Path,
        timezone: str,
        at: time,
        *,
        journal: Journal,
        notes: NotesWriter,
        runner: Callable[[], Any],
        folder: str = curation.NOTES_FOLDER,
        allowed: Callable[[], Awaitable[bool]] | None = None,
        is_pro: Callable[[Any], bool] | None = None,
        may_keep: Callable[[str], bool] | None = None,
        check_seconds: float = CHECK_SECONDS,
    ) -> None:
        self.book = Book(book)
        self._tz = ZoneInfo(timezone)
        self.at = at
        self._journal = journal
        self._notes = notes
        self._runner = runner
        self._folder = folder.strip("/")
        self._allowed = allowed
        self._is_pro = is_pro or (lambda note: False)
        self._may_keep = may_keep or (lambda text: True)
        self._check_seconds = check_seconds

    async def run(self) -> None:
        while True:
            try:
                await self.check_once()
            except Exception as exc:
                log.error("The notes from the conversations failed: %s", _logged(exc))
            await asyncio.sleep(self._check_seconds)

    async def check_once(self, now: datetime | None = None) -> int:
        """The days due now, oldest first; how many notes were made or completed."""
        now = now or datetime.now(self._tz)
        if now.time() < self.at:
            return 0
        made = 0
        for back in range(DAYS_BACK, 0, -1):
            day = now.date() - timedelta(days=back)
            if self._due(day, now):
                made += await self._day(day, now)
        return made

    def _due(self, day: date, now: datetime) -> bool:
        if day.isoformat() in self.book.part("read"):
            return False
        tried = self.book.part("tried").get(day.isoformat())
        if not tried:
            return True
        last = datetime.fromisoformat(tried["at"])
        today = tried["today"] if last.date() == now.date() else 0
        return today < TRIES_A_DAY and now >= last + RETRY_AFTER

    async def _day(self, day: date, now: datetime) -> int:
        key = day.isoformat()
        entries = await asyncio.to_thread(self._journal.day, day)
        said = conversation(day, entries, self._may_keep)
        if said is None:
            self._read(day, 0)
            return 0
        # Counted before the call: a crash in the middle never makes a loop of them.
        tried = self.book.part("tried")
        before = tried.get(key) or {"count": 0, "today": 0, "at": now.isoformat()}
        same = datetime.fromisoformat(before["at"]).date() == now.date()
        count = before["count"] + 1
        tried[key] = {
            "count": count,
            "today": (before["today"] if same else 0) + 1,
            "at": now.isoformat(),
        }
        self.book.save(tried=tried)
        try:
            made = await self._write(day, said)
        except Exception as exc:
            log.warning("The conversations of %s gave no note: %s", key, _logged(exc))
            if count >= TRIES_IN_ALL:
                self._read(day, 0)
            return 0
        self._read(day, made)
        if made:
            log.info("Notes from the conversations of %s: %d", key, made)
        return made

    def _read(self, day: date, made: int) -> None:
        oldest = (day - timedelta(days=2 * DAYS_BACK)).isoformat()
        read = {k: v for k, v in self.book.part("read").items() if k >= oldest}
        tried = {
            k: v for k, v in self.book.part("tried").items() if k >= oldest and k != day.isoformat()
        }
        self.book.save(read={**read, day.isoformat(): made}, tried=tried)

    async def _write(self, day: date, said: Conversation) -> int:
        if self._allowed is not None and not await self._allowed():
            raise RuntimeError("the notes repository could not be checked to be private")
        before = await self._all()
        report, changed = await asyncio.to_thread(
            _curate, before, [said], day, self._runner(), "perso", self._is_pro
        )
        errors = [error for error in report.errors if not error.startswith("selection:")]
        if errors:
            raise RuntimeError(errors[0])
        for relative, text in list(changed.items()):
            if holds_secret(text) or not self._may_keep(_added(before.get(relative), text)):
                log.info("A note from the conversations was not kept")
                del changed[relative]
        if not changed:
            return 0
        now = await self._all()
        if any(now.get(relative) != before.get(relative) for relative in changed):
            raise RuntimeError("a note changed while it was being completed")
        changes: dict[str, str | bytes | None] = {
            f"{self._folder}/{name}": text for name, text in changed.items()
        }
        names = "\n".join(f"- {Path(name).stem}" for name in sorted(changed))
        told = f"# Conversations with the assistant, {day.isoformat()}\n\n{names}\n"
        changes[f"{self._folder}/{REPORTS}/{day.isoformat()}-assistant.md"] = told
        await self._notes.commit(changes, f"add the notes of {day.isoformat()}'s conversations")
        return len(changed)

    async def _all(self) -> Mapping[str, str]:
        found = {}
        for path in await self._notes.files(self._folder):
            relative = path.removeprefix(f"{self._folder}/")
            if not relative.startswith(".") and relative.endswith(".md"):
                found[relative] = await self._notes.text(path)
        return found


def _added(before: str | None, after: str) -> str:
    """What this run wrote: a note the user keeps about a topic they leave out is theirs."""
    if before is None:
        return after
    known = set(before.splitlines())
    return "\n".join(line for line in after.splitlines() if line not in known)
