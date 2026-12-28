"""The notes a connected tool saves in the knowledge base (docs/hub-api.md §39.4, docs/mcp.md):
written at once, with the right ``notes_save`` only.

A conversation may have read a page that wants something kept, so what is saved never passes for
the user's word: the note's ``trust`` is ``agent``, its ``source`` names the tool, and a request
that reads it counts as having read others' content (tools/knowledge.py). A note is always a new
file, never a change to one, and the app lists them all and deletes any.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import re
from collections.abc import Awaitable, Callable, Mapping
from datetime import datetime, timedelta
from typing import Any
from zoneinfo import ZoneInfo

from lineup_agent.mcp_server import (
    LISTED,
    NOTE_LIMIT,
    NOTE_TITLE,
    NOTE_TYPES,
    NOTES_PER_DAY,
    McpStore,
    Token,
    ToolRefused,
    plain_text,
)
from lineup_agent.redaction import redact
from lineup_agent.tools.assistant_notes import slugify
from lineup_agent.tools.base import ToolError
from lineup_agent.tools.knowledge import TOOL_SOURCE

log = logging.getLogger(__name__)

NOTE_ID = re.compile(r"mn_[0-9a-f]{16}")


class NotesUnreachable(Exception):
    """The notes could not be changed now."""


TOPIC_LIMIT = 40
MAX_TOPICS = 5


def _line(value: Any, limit: int) -> str:
    text = " ".join(plain_text(value).split()) if isinstance(value, str) else ""
    return redact(text) if len(text) <= limit else ""


def note_text(
    name: str, title: str, text: str, kind: str, topics: list[str], tool: str, day: str
) -> str:
    """The note as kb reads it; every value a tool gives is quoted, so none adds a field."""
    front = [
        f"name: {name}",
        f"title: {json.dumps(title, ensure_ascii=False)}",
        f"type: {kind}",
        "trust: agent",
        f"source: {json.dumps(TOOL_SOURCE + tool, ensure_ascii=False)}",
        f"topics: {json.dumps(topics, ensure_ascii=False)}",
        f"created: {day}",
    ]
    return "---\n" + "\n".join(front) + f"\n---\n\n{text}\n"


class ToolNotes:
    """Where they go: ``notes`` and ``folder`` are the curator's, ``allowed`` its check that
    nobody else can read them there."""

    def __init__(
        self,
        store: McpStore,
        notes: Any,
        folder: str,
        allowed: Callable[[], Awaitable[bool]],
        timezone: str,
    ) -> None:
        self.store = store
        self.notes = notes
        self.folder = folder.strip("/")
        self.allowed = allowed
        self.zone = ZoneInfo(timezone)
        self._one = asyncio.Lock()

    async def save(self, token: Token, args: Mapping[str, Any]) -> dict[str, Any]:
        # One at a time: two notes of one title never take the same file.
        async with self._one:
            return await self._save(token, args)

    async def _save(self, token: Token, args: Mapping[str, Any]) -> dict[str, Any]:
        title = _line(args.get("title"), NOTE_TITLE)
        if not title:
            raise ToolRefused(f"title is one line of 1 to {NOTE_TITLE} characters.")
        text = args.get("text")
        text = plain_text(text) if isinstance(text, str) else ""
        if not text or len(text) > NOTE_LIMIT:
            raise ToolRefused(f"text is 1 to {NOTE_LIMIT} characters that can be read.")
        text = redact(text)
        kind = args.get("type", "fact")
        if kind not in NOTE_TYPES:
            raise ToolRefused(f"type is one of: {', '.join(NOTE_TYPES)}.")
        topics = args.get("topics", [])
        if not isinstance(topics, list) or len(topics) > MAX_TOPICS:
            raise ToolRefused(f"topics lists {MAX_TOPICS} topics at most.")
        topics = [topic for topic in (_line(t, TOPIC_LIMIT).lower() for t in topics) if topic]

        hashed = hashlib.sha256(json.dumps([title, text]).encode()).hexdigest()
        if (known := self.store.same_note(token.id, hashed)) is not None:
            return {"status": "already_saved", "name": _name(known["path"])}
        now = self.store.now()
        if self.store.notes_since(token.id, now - timedelta(days=1)) >= NOTES_PER_DAY:
            raise ToolRefused(f"At most {NOTES_PER_DAY} notes a day: keep the ones that matter.")
        if not await self.allowed():
            log.warning("MCP: a note was not saved, others could read the notes' repository")
            raise ToolRefused("The notes are not kept private on this server: nothing was saved.")

        path = await self._free(slugify(title), now)
        day = now.astimezone(self.zone).date().isoformat()
        whole = note_text(_name(path), title, text, kind, topics, token.name, day)
        try:
            await self.notes.commit({path: whole}, f"save a connected tool's note as {path}")
        except ToolError as exc:
            log.warning("MCP: a note was not saved (%s)", type(exc).__name__)
            raise ToolRefused(
                "The note was not saved. It may hold a key or a password: leave it out."
            ) from None
        self.store.note_saved(token, path, title, hashed)
        return {"status": "saved", "name": _name(path)}

    async def _free(self, stem: str, now: datetime) -> str:
        """A name no note has, in any folder of the notes: kb knows them by it."""
        taken = {_name(path) for path in await self.notes.files(self.folder)}
        name = stem
        if name in taken:
            name = f"{stem}-{now:%Y%m%d-%H%M%S-%f}"
        return f"{self.folder}/{name}.md"

    def listed(self) -> list[dict[str, Any]]:
        return [
            {
                "id": note["id"],
                "token_id": note["token_id"],
                "tool": note["name"],
                "name": _name(note["path"]),
                "title": note["title"],
                "at": note["at"],
            }
            for note in self.store.notes(LISTED)
        ]

    async def delete(self, note_id: str) -> bool:
        """The note leaves the knowledge base; one already deleted there only leaves the list."""
        note = self.store.note(note_id) if NOTE_ID.fullmatch(note_id) else None
        if note is None:
            return False
        path = note["path"]
        try:
            if path in await self.notes.files(self.folder):
                await self.notes.commit({path: None}, f"delete the tool's note {path}")
        except ToolError as exc:
            log.warning("MCP note %s not deleted: %s", note_id, type(exc).__name__)
            raise NotesUnreachable from exc
        self.store.forget_note(note_id)
        return True


def _name(path: str) -> str:
    return path.rpartition("/")[2].removesuffix(".md")
