"""A note the assistant saves in the knowledge base when the user asks (docs/knowledge.md,
"Notes you ask the assistant to save"): where a piece of work stands, a decision, a how-to,
to find again in another conversation, a coding session or a connected tool.

It is the assistant's word (``trust: agent``, ``source: ASSISTANT_SOURCE``), never the user's.
A new note is a new file. The only ones it goes on with are its own, a dated part added at
the end: nobody else's note is touched.
"""

from __future__ import annotations

import asyncio
import json
import logging
from collections.abc import Awaitable, Callable, Iterable
from datetime import datetime
from typing import Any, Protocol
from zoneinfo import ZoneInfo

from lineup_agent.i18n import strings
from lineup_agent.redaction import redact
from lineup_agent.tools.assistant_notes import slugify
from lineup_agent.tools.base import Tool, ToolContext, ToolError
from lineup_agent.tools.knowledge import ASSISTANT_SOURCE

log = logging.getLogger(__name__)

TITLE_CHARS = 120
TEXT_CHARS = 8_000
WHOLE_CHARS = 40_000
TOPIC_CHARS = 40
MAX_TOPICS = 5
TYPES = ("fact", "decision", "howto", "reference", "event", "person", "project")


class NotesWriter(Protocol):
    async def files(self, folder: str) -> list[str]: ...

    async def text(self, path: str) -> str: ...

    async def commit(self, changes: dict[str, str | bytes | None], why: str) -> str: ...


def note_text(
    name: str, title: str, text: str, kind: str, topics: list[str], source: str, day: str
) -> str:
    """The note as kb reads it; every value a program gives is quoted, so none adds a field."""
    front = [
        f"name: {name}",
        f"title: {json.dumps(title, ensure_ascii=False)}",
        f"type: {kind}",
        "trust: agent",
        f"source: {json.dumps(source, ensure_ascii=False)}",
        f"topics: {json.dumps(topics, ensure_ascii=False)}",
        f"created: {day}",
    ]
    return "---\n" + "\n".join(front) + f"\n---\n\n{text}\n"


def note_name(path: str) -> str:
    return path.rpartition("/")[2].removesuffix(".md")


def free_path(files: Iterable[str], folder: str, title: str, now: datetime) -> str:
    """A name no note has, in any folder of the notes: kb knows them by it."""
    name = slugify(title)
    if name in {note_name(path) for path in files}:
        name = f"{name}-{now:%Y%m%d-%H%M%S-%f}"
    return f"{folder}/{name}.md"


def _is_ours(text: str) -> bool:
    front = text.removeprefix("---\n").partition("\n---\n")[0] if text.startswith("---\n") else ""
    sources = [line.partition(":")[2].strip() for line in front.splitlines() if "source:" in line]
    return any(source.strip("\"'") == ASSISTANT_SOURCE for source in sources)


class AssistantNotes:
    def __init__(
        self,
        notes: NotesWriter,
        folder: str,
        allowed: Callable[[], Awaitable[bool]],
        timezone: str,
    ) -> None:
        self._notes = notes
        self._folder = folder.strip("/")
        self._allowed = allowed
        self._zone = ZoneInfo(timezone)
        self._one = asyncio.Lock()

    async def save(
        self, title: str, text: str, kind: str, topics: list[str], now: datetime | None = None
    ) -> dict[str, str]:
        async with self._one:
            await self._check()
            now = now or datetime.now(self._zone)
            path = free_path(await self._notes.files(self._folder), self._folder, title, now)
            name = note_name(path)
            day = now.date().isoformat()
            whole = note_text(name, title, text, kind, topics, ASSISTANT_SOURCE, day)
            await self._notes.commit({path: whole}, f"save the assistant's note {path}")
            return {"status": "saved", "name": name}

    async def add(self, name: str, text: str, now: datetime | None = None) -> dict[str, str]:
        async with self._one:
            await self._check()
            paths = [p for p in await self._notes.files(self._folder) if note_name(p) == name]
            before = await self._notes.text(paths[0]) if len(paths) == 1 else ""
            if not _is_ours(before):
                raise ToolError(
                    "Only a note you saved yourself can be added to: save a new one, without "
                    "add_to."
                )
            day = (now or datetime.now(self._zone)).date().isoformat()
            whole = f"{before.rstrip()}\n\n## {day}\n\n{text}\n"
            if len(whole) > WHOLE_CHARS:
                raise ToolError("That note is full: save a new one, without add_to.")
            await self._notes.commit({paths[0]: whole}, f"add to the assistant's note {paths[0]}")
            return {"status": "added", "name": name}

    async def _check(self) -> None:
        if not await self._allowed():
            raise ToolError("The notes are not kept private on this server: nothing was saved.")


def _line(value: Any, limit: int, name: str) -> str:
    line = redact(" ".join(str(value or "").split()))
    if not line or len(line) > limit:
        raise ToolError(f"{name} is one line of 1 to {limit} characters.")
    return line


def build_save_note_tools(notes: AssistantNotes | None, language: str = "en") -> list[Tool]:
    if notes is None:
        return []
    s = strings(language)

    async def save(args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        text = redact(str(args.get("text") or "").strip())
        if not text or len(text) > TEXT_CHARS:
            raise ToolError(f"text is 1 to {TEXT_CHARS} characters.")
        if name := str(args.get("add_to") or "").strip().lower():
            told = await notes.add(name, text)
        else:
            kind = str(args.get("type") or "fact")
            if kind not in TYPES:
                raise ToolError(f"type is one of: {', '.join(TYPES)}.")
            topics = args.get("topics") or []
            if not isinstance(topics, list) or len(topics) > MAX_TOPICS:
                raise ToolError(f"topics lists {MAX_TOPICS} topics at most.")
            topics = [_line(topic, TOPIC_CHARS, "a topic").lower() for topic in topics]
            title = _line(args.get("title"), TITLE_CHARS, "title")
            told = await notes.save(title, text, kind, topics)
        return {**told, "note": "recall finds it within a few minutes."}

    async def describe(args: dict[str, Any]) -> str:
        title = args.get("add_to") or args.get("title") or ""
        return s.save_note_summary.format(title=title, text=args.get("text") or "")

    return [
        Tool(
            name="save_to_knowledge",
            description=(
                "Save a note in the user's knowledge base, where their other conversations, "
                "coding agents and connected tools find it. Only when the user asks: to keep "
                "something for good, or to go on with a piece of work elsewhere. For work to "
                "go on with, write what it is about, where it stands, what was decided and "
                "why, and what comes next, so that someone who did not see this conversation "
                "can take over. In the user's language, one subject per note, never a password "
                "or a key. To go on with a note you saved before (recall finds it), give its "
                "name in add_to: the text is added to it with today's date."
            ),
            input_schema={
                "type": "object",
                "properties": {
                    "title": {"type": "string", "description": "The note in one line."},
                    "text": {"type": "string", "description": "Markdown."},
                    "type": {"type": "string", "enum": list(TYPES)},
                    "topics": {
                        "type": "array",
                        "items": {"type": "string"},
                        "maxItems": MAX_TOPICS,
                        "description": "One or two words each.",
                    },
                    "add_to": {
                        "type": "string",
                        "description": "The name of a note you saved before; no title then.",
                    },
                },
                "required": ["text"],
            },
            handler=save,
            needs_clean_turn=True,
            # After a read, the user sees the very text that would be kept, and says yes.
            proposable=True,
            describe=describe,
            multiline_args=frozenset({"text"}),
        )
    ]
