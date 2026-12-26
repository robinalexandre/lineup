"""Claude Code sessions for the Hub (docs/hub-api.md §8): the uploaders' ingest by line
offsets, the server's own redaction pass, and the list, transcript and full-text search the
app reads, over ``<HUB_DIR>/sessions.sqlite`` (SQLite, WAL, FTS5).

Session text is free text written by people and models. It is data: the search is not an
agent tool, and nothing read here is ever treated as an instruction.
"""

from __future__ import annotations

import base64
import binascii
import hashlib
import json
import logging
import re
import sqlite3
import threading
from collections.abc import Callable, Iterable
from dataclasses import dataclass, replace
from datetime import UTC, date, datetime, time, timedelta
from pathlib import Path
from typing import Annotated, Any
from urllib.parse import urlsplit
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from fastapi import APIRouter, Depends, FastAPI, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import claude_prices, claude_quota, coding_agents, hub_session_prs
from lineup_agent.hub import (
    ROUTE,
    HubError,
    _machine,
    bad_request,
    invalid,
    not_found,
    read_json,
    require_device,
    respond,
)
from lineup_agent.hub import visible as _visible
from lineup_agent.hub_passkeys import positions_refusal
from lineup_agent.hub_store import Device, iso
from lineup_agent.redaction import bounded, holds_secret, redact
from lineup_agent.session_plan import plan_counts, read_plan
from lineup_agent.session_titles import pick_title, readable_title, title_text

log = logging.getLogger(__name__)

MAX_TEXT = 20_000
LABEL_LIMIT = 120
TITLE_LIMIT = 120
LAST_PROMPT_LIMIT = 140
LAST_REPLY_LIMIT = 140
OUTLINE_LIMIT = 140
AGENT_LIMIT = 300
INGEST_RAW_LIMIT = 8 * 1024 * 1024
INGEST_LIMIT = 32 * 1024 * 1024
MAX_MESSAGES = 2000
MAX_PRS = 50
# The branches a session was on, latest last (the uploader's ``branches``).
MAX_BRANCHES = 20
MAX_OPEN = 200
MAX_LINE = 10**9
MAX_PR_NUMBER = 10**9
EARLIEST_INSTANT = datetime(2000, 1, 1, tzinfo=UTC)
LATEST_AHEAD = timedelta(days=1)
# An open session the computer stopped reporting, with no upload since, is closed.
OPEN_LIFETIME = timedelta(hours=12)
# Where each session of a computer stands, as the coder reports it every minute
# (``states`` on PUT /sessions/open); a report this old says nothing any more.
SESSION_STATES = ("running", "waiting", "silent", "cut")
STATE_LIFETIME = timedelta(minutes=10)
MAX_STATES = 500
LIST_LIMIT = (50, 200)
MESSAGES_LIMIT = (100, 500)
SEARCH_LIMIT = (20, 200)
QUERY_LIMIT = 200
HITS_PER_SESSION = 3
SNIPPET_TOKENS = 16
# A title hit outranks a message hit of the same bm25 score.
TITLE_WEIGHT = 2.0
# ``codex-vscode`` is Codex in its editor extension and its desktop app; ``codex exec`` is not.
INTERACTIVE_ENTRYPOINTS = ("cli", "claude-desktop", "codex-vscode")
SESSION_KINDS = ("interactive", "automation", "all")
SEARCH_SCOPES = ("all", "titles", "messages")
SPACES = ("all", "pro", "perso")
ORIGINS = ("human", "system", "sdk")
MAIN = "main"
# What the uploader may send (API §8.1); a pair outside it is skipped, never refused, so an
# uploader newer than the server keeps its offsets moving.
MESSAGE_KINDS = {
    "user": ("prompt", "command", "shell", "shell_output"),
    "tool": ("result",),
    "assistant": ("text", "tool", "question", "plan"),
    "marker": ("compact", "turn", "away"),
}
TOOL_KINDS = ("tool", "question", "plan")
# A session's tokens and edits (API §8.2 ``usage`` and ``edits``, §8.3 ``usage``).
TOKEN_FIELDS = ("input", "output", "cache_read", "cache_write", "cache_write_1h")
MAX_TOKENS = 10**9
MAX_EDIT_LINES = 10**7
_MODEL = re.compile(r"[A-Za-z0-9<>][A-Za-z0-9._:@/<>-]{0,99}")
# Private-use characters mark the hits inside SQLite; the answer uses « and ».
_HIT_OPEN, _HIT_CLOSE = "", ""

_SESSION_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,127}")
# Claude Code names each transcript by a lower-case UUID; nothing else is ingested.
_INGEST_SESSION_ID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
_STREAM = re.compile(r"main|agent-[A-Za-z0-9_-]{1,80}")
_OPAQUE_ID = re.compile(r"[\x21-\x7e]{1,200}")
_DAY = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
_QUERY_INT = re.compile(r"[0-9]{1,10}")
_URL_TEXT = re.compile(r"[\x21-\x7e]+")

router = APIRouter(prefix=ROUTE, include_in_schema=False)


# --- Redaction: the last guard (API §8.1), the rules the uploader runs first -----------


def _cut(text: str, limit: int) -> str:
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


# The search marks its hits with these inside SQLite, so stored text never holds them.
_NO_MARKERS = str.maketrans("", "", _HIT_OPEN + _HIT_CLOSE)


# The ASCII characters `_visible` drops: controls that are not whitespace.
_ASCII_HIDDEN = re.compile(r"[\x00-\x08\x0e-\x1b\x7f]")
# A colour or cursor sequence, dropped whole: dropping its ESC alone would leave `[0m`
# between a name and its sign.
_ANSI_SEQUENCE = re.compile(r"\x1b\[[0-9;?]{0,32}[ -/]{0,4}[@-~]")


def _stored(value: str, limit: int) -> str:
    """Colour sequences, invisible characters and hit markers dropped, then redacted. A huge
    paste is bounded well past the cut before the patterns run, the run the bound fell in
    dropped too."""
    value = bounded(value, limit + 16_384)
    if not value.isascii() or _ASCII_HIDDEN.search(value):
        value = _visible(_ANSI_SEQUENCE.sub("", value)).translate(_NO_MARKERS)
    return redact(value)


def clean_text(value: str, limit: int = MAX_TEXT) -> str:
    """Cleaned, redacted, then cut: redacting first never leaves half a secret at the cut."""
    return _cut(_stored(value, limit), limit)


def clean_line(value: str, limit: int) -> str:
    """``clean_text`` on one line, its whitespace folded."""
    return _cut(" ".join(_stored(value, limit).split()), limit)


# --- The ingest batch, validated -----------------------------------------------------------


@dataclass(frozen=True, slots=True)
class SessionMeta:
    id: str
    stream: str
    parent_id: str | None
    agent_type: str | None
    agent_description: str | None
    agent_tool_use_id: str | None
    cwd: str | None
    repo: str | None
    worktree: str | None
    branch: str | None
    entrypoint: str | None
    version: str | None
    title: str | None
    title_source: str | None
    last_prompt: str | None
    prs: tuple[tuple[str | None, int, str | None], ...]
    scripted: bool
    branches: tuple[str, ...] = ()
    # Every name the transcript gave (API §8.2 ``titles``, uploader 1.3): custom, ai, agent.
    titles: tuple[str | None, str | None, str | None] | None = None
    # Claude's plan so far (API §8.2 ``plan``, uploader 1.4), checked by session_plan.
    plan: dict[str, Any] | None = None
    # The coding agent that wrote it (uploader 1.7; None from an older one: Claude Code), and
    # its own id for the session when that is not the hub's.
    coding_agent: str | None = None
    native_id: str | None = None


def prompt_digest(text: str) -> str:
    """What finds a queued message again in the transcript, whatever its spaces became."""
    return hashlib.sha256(" ".join(redact(text).split()).encode()).hexdigest()


def session_kind(entrypoint: str | None, scripted: bool) -> str:
    interactive = entrypoint in INTERACTIVE_ENTRYPOINTS and not scripted
    return "interactive" if interactive else "automation"


@dataclass(frozen=True, slots=True)
class Incoming:
    line: int
    uuid: str | None
    ts: str | None
    role: str
    kind: str
    text: str | None
    origin: str | None
    images: int
    message_id: str | None
    block: int | None
    tool_id: str | None
    tool_name: str | None
    tool_label: str | None
    ok: bool | None
    tool_use_id: str | None
    duration_ms: int | None


@dataclass(frozen=True, slots=True)
class UsageLine:
    """One model response's tokens (API §8.2, ``usage``); ``key`` is its message id, ``at``
    when its transcript line was written (what places it between two plan readings)."""

    line: int
    key: str
    model: str | None
    tokens: claude_prices.Tokens
    at: str | None = None


@dataclass(frozen=True, slots=True)
class EditLine:
    """The lines one file edit added and removed (API §8.2, ``edits``)."""

    line: int
    added: int
    removed: int


@dataclass(frozen=True, slots=True)
class Batch:
    machine: str
    session: SessionMeta
    from_line: int
    to_line: int
    reset: bool
    messages: tuple[Incoming, ...]
    # Sent by an uploader that counts tokens and edits: its ``usage`` and ``edits`` cover
    # every line of the range, so a stream counted from line 0 has a complete count.
    counted: bool = False
    usage: tuple[UsageLine, ...] = ()
    edits: tuple[EditLine, ...] = ()


def _object(value: Any, field: str, *, required: bool = True) -> dict[str, Any] | None:
    if value is None and not required:
        return None
    if not isinstance(value, dict):
        raise invalid(field, f"{field} must be an object.")
    return value


def _string(obj: dict[str, Any], key: str, field: str) -> str | None:
    value = obj.get(key)
    if value is not None and not isinstance(value, str):
        raise invalid(field, f"{field} must be a string.")
    return value


def _line_field(obj: dict[str, Any], key: str, field: str, limit: int) -> str | None:
    """A one-line metadata string: folded, redacted and cut, never refused for its length,
    so an uploader's stream never stalls on a long branch name."""
    value = _string(obj, key, field)
    text = clean_line(value, limit) if value else ""
    return text or None


def _id_field(obj: dict[str, Any], key: str, field: str) -> str | None:
    """An identifier as sent; one the redaction would touch is dropped, never stored."""
    value = _string(obj, key, field)
    if not value:
        return None
    if not _OPAQUE_ID.fullmatch(value):
        raise invalid(field, f"{field} is an identifier: 1 to 200 visible ASCII characters.")
    return None if holds_secret(value) else value


def _integer(obj: dict[str, Any], key: str, field: str, low: int, high: int) -> int | None:
    value = obj.get(key)
    if value is None:
        return None
    if isinstance(value, bool) or not isinstance(value, int) or not low <= value <= high:
        raise invalid(field, f"{field} must be an integer from {low} to {high}.")
    return value


def _flag(obj: dict[str, Any], key: str, field: str) -> bool | None:
    value = obj.get(key)
    if value is not None and not isinstance(value, bool):
        raise invalid(field, f"{field} must be true or false.")
    return value


def _instant(value: Any, field: str) -> str | None:
    """An ISO 8601 instant as stored (UTC, seconds); an unreadable one, or one outside
    2000 to tomorrow, is dropped rather than refused, so one odd line never blocks a
    transcript, and the stored text always sorts and parses as a four-digit year."""
    if value is None:
        return None
    if not isinstance(value, str):
        raise invalid(field, f"{field} must be an ISO 8601 instant.")
    try:
        moment = datetime.fromisoformat(value)
        moment = moment if moment.tzinfo else moment.replace(tzinfo=UTC)
        if not EARLIEST_INSTANT <= moment <= datetime.now(UTC) + LATEST_AHEAD:
            return None
        return iso(moment)
    except (ValueError, OverflowError):
        return None


def _pr_url(value: Any) -> str | None:
    """A PR link as sent, or None when it is not a plain https URL: credentials, spaces,
    control or invisible characters, or anything the redaction would touch drop it."""
    if not isinstance(value, str) or len(value) > 500 or not _URL_TEXT.fullmatch(value):
        return None
    try:
        parts = urlsplit(value)
    except ValueError:
        return None
    if parts.scheme != "https" or not parts.hostname or "@" in parts.netloc:
        return None
    return None if holds_secret(value) else value


def _prs(value: Any) -> tuple[tuple[str | None, int, str | None], ...]:
    """The session's PR links; an entry without a sane number is skipped."""
    if value is None:
        return ()
    if not isinstance(value, list):
        raise invalid("session.prs", "session.prs must be a list.")
    found: dict[tuple[str | None, int], str | None] = {}
    for entry in value[:MAX_PRS]:
        if not isinstance(entry, dict):
            continue
        number = entry.get("number")
        if isinstance(number, bool) or not isinstance(number, int):
            continue
        if not 1 <= number <= MAX_PR_NUMBER:
            continue
        repo = entry.get("repo") if isinstance(entry.get("repo"), str) else None
        repo = clean_line(repo, 200) or None if repo else None
        url = _pr_url(entry.get("url"))
        found[(repo, number)] = url or found.get((repo, number))
    return tuple((repo, number, url) for (repo, number), url in found.items())


def _branches(value: Any) -> tuple[str, ...]:
    """Every branch the session was on, latest last; an entry that is not a name is skipped."""
    if value is None:
        return ()
    if not isinstance(value, list):
        raise invalid("session.branches", "session.branches must be a list.")
    found: list[str] = []
    for entry in value[-MAX_BRANCHES:]:
        name = clean_line(entry, 250) if isinstance(entry, str) and entry else ""
        if name and name != "HEAD":
            if name in found:
                found.remove(name)
            found.append(name)
    return tuple(found)


def _titles(value: Any) -> tuple[str | None, str | None, str | None] | None:
    """The session's names (``titles``: custom, ai, agent), each a one-line string or null;
    None when the uploader sent none (before 1.3)."""
    titles = _object(value, "session.titles", required=False)
    if titles is None:
        return None
    custom, ai, agent = (
        _line_field(titles, key, f"session.titles.{key}", TITLE_LIMIT)
        for key in ("custom", "ai", "agent")
    )
    return custom, ai, agent


def is_session_id(value: str) -> bool:
    """A transcript's session id, as the ingest takes it."""
    return bool(_SESSION_ID.fullmatch(value))


def _session_meta(value: Any) -> SessionMeta:
    session = _object(value, "session")
    assert session is not None
    session_id = _string(session, "id", "session.id")
    if not session_id or not _INGEST_SESSION_ID.fullmatch(session_id):
        raise invalid("session.id", "session.id is the transcript's session id, a UUID.")
    stream = _string(session, "stream", "session.stream") or MAIN
    if not _STREAM.fullmatch(stream):
        raise invalid("session.stream", "session.stream is main or agent-<agentId>.")
    agent = _object(session.get("agent"), "session.agent", required=False) or {}
    title_source = _string(session, "title_source", "session.title_source")
    if title_source not in (None, "custom", "ai"):
        raise invalid("session.title_source", "session.title_source is custom, ai or null.")
    coding_agent = _string(session, "coding_agent", "session.coding_agent")
    if coding_agent not in (None, *CODING_AGENTS):
        raise invalid("session.coding_agent", f"session.coding_agent is one of {CODING_AGENTS}.")
    native_id = _string(session, "native_id", "session.native_id")
    if native_id is not None and not _INGEST_SESSION_ID.fullmatch(native_id):
        raise invalid("session.native_id", "session.native_id is the agent's own id, a UUID.")
    return SessionMeta(
        id=session_id,
        stream=stream,
        parent_id=_id_field(session, "parent_id", "session.parent_id"),
        agent_type=_line_field(agent, "type", "session.agent.type", 60),
        agent_description=_line_field(agent, "description", "session.agent.description", 300),
        agent_tool_use_id=_id_field(agent, "tool_use_id", "session.agent.tool_use_id"),
        cwd=_line_field(session, "cwd", "session.cwd", 1000),
        repo=_line_field(session, "repo", "session.repo", 200),
        worktree=_line_field(session, "worktree", "session.worktree", 200),
        branch=_line_field(session, "branch", "session.branch", 250),
        entrypoint=_line_field(session, "entrypoint", "session.entrypoint", 40),
        version=_line_field(session, "version", "session.version", 40),
        title=_line_field(session, "title", "session.title", TITLE_LIMIT),
        title_source=title_source,
        last_prompt=_line_field(session, "last_prompt", "session.last_prompt", LAST_PROMPT_LIMIT),
        prs=_prs(session.get("prs")),
        scripted=bool(_flag(session, "scripted_hint", "session.scripted_hint")),
        branches=_branches(session.get("branches")),
        titles=_titles(session.get("titles")),
        plan=read_plan(session.get("plan"), clean_line, MAX_LINE),
        coding_agent=coding_agent,
        native_id=native_id,
    )


def _message(value: Any, index: int, from_line: int, to_line: int) -> Incoming | None:
    where = f"messages[{index}]"
    message = _object(value, where)
    assert message is not None
    line = _integer(message, "line", f"{where}.line", 1, MAX_LINE)
    if line is None or not from_line < line <= to_line:
        raise invalid(f"{where}.line", f"{where}.line must be within from_line and to_line.")
    role = _string(message, "role", f"{where}.role")
    kind = _string(message, "kind", f"{where}.kind")
    if kind not in MESSAGE_KINDS.get(role or "", ()):
        return None
    tool = _object(message.get("tool"), f"{where}.tool", required=False) or {}
    text = _string(message, "text", f"{where}.text")
    origin = _string(message, "origin", f"{where}.origin")
    ok = _flag(message, "ok", f"{where}.ok")
    return Incoming(
        line=line,
        uuid=_id_field(message, "uuid", f"{where}.uuid"),
        ts=_instant(message.get("ts"), f"{where}.ts"),
        role=role or "",
        kind=kind or "",
        # A tool result carries no content (API §8): only whether it succeeded.
        text=clean_text(text) if text is not None and role != "tool" else None,
        origin=origin if origin in ORIGINS else None,
        images=_integer(message, "images", f"{where}.images", 0, 10_000) or 0,
        message_id=_id_field(message, "message_id", f"{where}.message_id"),
        block=_integer(message, "block", f"{where}.block", 0, 100_000),
        tool_id=_id_field(tool, "id", f"{where}.tool.id"),
        tool_name=_line_field(tool, "name", f"{where}.tool.name", 100),
        tool_label=_line_field(tool, "label", f"{where}.tool.label", LABEL_LIMIT),
        ok=ok,
        tool_use_id=_id_field(message, "tool_use_id", f"{where}.tool_use_id"),
        duration_ms=_integer(message, "duration_ms", f"{where}.duration_ms", 0, 10**10),
    )


def uploader_machine(body: dict[str, Any], device: Device) -> str:
    """The batch's computer, which must be the one the uploader was paired with."""
    machine = _machine(body)
    if machine is None:
        raise invalid("machine", "machine is required.")
    if not device.machine:
        raise invalid("machine", "Pair this uploader with its computer's machine name.")
    if machine != device.machine:
        raise invalid("machine", f"This uploader sends for {device.machine}.")
    return machine


def parse_batch(body: dict[str, Any], device: Device) -> Batch:
    machine = uploader_machine(body, device)
    session = _session_meta(body.get("session"))
    from_line = _integer(body, "from_line", "from_line", 0, MAX_LINE)
    to_line = _integer(body, "to_line", "to_line", 0, MAX_LINE)
    if from_line is None:
        raise invalid("from_line", "from_line is required.")
    if to_line is None or to_line < from_line:
        raise invalid("to_line", "to_line is required and at least from_line.")
    reset = bool(_flag(body, "reset", "reset"))
    if reset and from_line != 0:
        raise invalid("from_line", "A reset starts from line 0.")
    raw = body.get("messages", [])
    if not isinstance(raw, list):
        raise invalid("messages", "messages must be a list.")
    if len(raw) > MAX_MESSAGES:
        raise HubError(413, "too_large", f"At most {MAX_MESSAGES} messages per request.")
    by_line: dict[int, Incoming] = {}
    for index, value in enumerate(raw):
        message = _message(value, index, from_line, to_line)
        if message is not None:
            by_line[message.line] = message
    messages = tuple(by_line[line] for line in sorted(by_line))
    counted = bool(_flag(body, "counts", "counts"))
    usage = _usage_lines(body.get("usage"), from_line, to_line) if counted else ()
    usage = _dated(usage, messages)
    edits = _edit_lines(body.get("edits"), from_line, to_line) if counted else ()
    return Batch(machine, session, from_line, to_line, reset, messages, counted, usage, edits)


def _count_list(value: Any, field: str) -> list[Any]:
    if value is None:
        return []
    if not isinstance(value, list):
        raise invalid(field, f"{field} must be a list.")
    if len(value) > MAX_MESSAGES:
        raise HubError(413, "too_large", f"At most {MAX_MESSAGES} {field} per request.")
    return value


def _count_line(entry: Any, where: str, from_line: int, to_line: int) -> tuple[dict, int]:
    item = _object(entry, where)
    assert item is not None
    line = _integer(item, "line", f"{where}.line", 1, MAX_LINE)
    if line is None or not from_line < line <= to_line:
        raise invalid(f"{where}.line", f"{where}.line must be within from_line and to_line.")
    return item, line


def _usage_lines(value: Any, from_line: int, to_line: int) -> tuple[UsageLine, ...]:
    """``usage``: per model response, its id, model and token counts; numbers only."""
    found: dict[str, UsageLine] = {}
    for index, entry in enumerate(_count_list(value, "usage")):
        where = f"usage[{index}]"
        item, line = _count_line(entry, where, from_line, to_line)
        key = _id_field(item, "id", f"{where}.id")
        model = _string(item, "model", f"{where}.model")
        if model is not None and not _MODEL.fullmatch(model):
            raise invalid(f"{where}.model", f"{where}.model is a model id.")
        counts = [
            _integer(item, name, f"{where}.{name}", 0, MAX_TOKENS) or 0 for name in TOKEN_FIELDS
        ]
        at = _instant(item.get("at"), f"{where}.at")
        if not key:
            continue
        tokens = claude_prices.Tokens(*counts)
        known = found.get(key)
        if known is not None:
            # One response spans several lines (a block each); its usage only grows.
            tokens = claude_prices.Tokens(
                *(max(a, b) for a, b in zip(counts, _token_values(known.tokens), strict=True))
            )
            line = min(line, known.line)
            at = max(filter(None, (at, known.at)), default=None)
        found[key] = UsageLine(line, key, model or (known.model if known else None), tokens, at)
    return tuple(found.values())


def _dated(usage: tuple[UsageLine, ...], messages: tuple[Incoming, ...]) -> tuple[UsageLine, ...]:
    """An uploader that sends no ``at`` (1.1 before it did): the time of the response's own
    message lines in the batch, else of the message on its line."""
    if all(u.at for u in usage):
        return usage
    by_id: dict[str, str] = {}
    by_line: dict[int, str] = {}
    for message in messages:
        if not message.ts:
            continue
        by_line[message.line] = message.ts
        if message.message_id:
            by_id[message.message_id] = max(message.ts, by_id.get(message.message_id, ""))
    return tuple(
        u if u.at else replace(u, at=by_id.get(u.key) or by_line.get(u.line)) for u in usage
    )


def _token_values(tokens: claude_prices.Tokens) -> tuple[int, int, int, int, int]:
    return (
        tokens.input,
        tokens.output,
        tokens.cache_read,
        tokens.cache_write,
        tokens.cache_write_1h,
    )


def _edit_lines(value: Any, from_line: int, to_line: int) -> tuple[EditLine, ...]:
    """``edits``: per file edit that worked, the lines it added and removed."""
    found: dict[int, EditLine] = {}
    for index, entry in enumerate(_count_list(value, "edits")):
        where = f"edits[{index}]"
        item, line = _count_line(entry, where, from_line, to_line)
        added = _integer(item, "added", f"{where}.added", 0, MAX_EDIT_LINES) or 0
        removed = _integer(item, "removed", f"{where}.removed", 0, MAX_EDIT_LINES) or 0
        found[line] = EditLine(line, added, removed)
    return tuple(found[line] for line in sorted(found))


# --- Query values ------------------------------------------------------------------------


@dataclass(frozen=True, slots=True)
class Filters:
    kind: str = "interactive"
    repo: str | None = None
    machine: str | None = None
    branch: str | None = None
    start: str | None = None
    end: str | None = None
    space: str = "all"
    # The space every session is in under the user's rule set (API §3: the kind
    # ``session``, Pro when HUB_PRO_KINDS names it, else Perso).
    sessions_space: str = "pro"
    # Feature ``sessions_manage``: the list leaves archived sessions out, a search keeps them.
    archived: str = "exclude"

    def sql(self, alias: str = "s") -> tuple[str, list[Any]]:
        clauses: list[str] = []
        params: list[Any] = []
        if self.space not in ("all", self.sessions_space):
            clauses.append("0")
        if self.kind != "all":
            clauses.append(f"{alias}.kind = ?")
            params.append(self.kind)
        for column, value in (("repo", self.repo), ("machine", self.machine)):
            if value is not None:
                clauses.append(f"{alias}.{column} = ?")
                params.append(value)
        if self.branch is not None:
            clauses.append(f"{alias}.branch = ?")
            params.append(self.branch)
        if self.archived == "exclude":
            clauses.append(f"{alias}.archived_at IS NULL")
        elif self.archived == "only":
            clauses.append(f"{alias}.archived_at IS NOT NULL")
        if self.start is not None:
            clauses.append(f"{alias}.last_at >= ?")
            params.append(self.start)
        if self.end is not None:
            clauses.append(f"{alias}.started_at < ?")
            params.append(self.end)
        return (" AND ".join(clauses) or "1"), params


def _query_choice(request: Request, key: str, allowed: tuple[str, ...], default: str) -> str:
    value = request.query_params.get(key, default)
    if value not in allowed:
        raise bad_request(f"{key} must be one of: {', '.join(allowed)}.")
    return value


def _query_int(request: Request, key: str, default: int | None, low: int, high: int) -> int | None:
    value = request.query_params.get(key)
    if value is None:
        return default
    if not _QUERY_INT.fullmatch(value) or not low <= int(value) <= high:
        raise bad_request(f"{key} must be an integer from {low} to {high}.")
    return int(value)


def _query_text(request: Request, key: str, limit: int) -> str | None:
    value = request.query_params.get(key)
    if value is None or not value.strip():
        return None
    if len(value) > limit:
        raise bad_request(f"{key} is too long.")
    return value.strip()


def _zone(request: Request) -> ZoneInfo:
    try:
        return ZoneInfo(request.app.state.settings.timezone)
    except (ZoneInfoNotFoundError, ValueError):
        return ZoneInfo("UTC")


def _query_day(request: Request, key: str) -> date | None:
    value = request.query_params.get(key)
    if value is None or value == "":
        return None
    try:
        if not _DAY.fullmatch(value):
            raise ValueError(value)
        return date.fromisoformat(value)
    except ValueError:
        raise bad_request(f"{key} is a day, YYYY-MM-DD.") from None


def _filters(request: Request, archived: str = "exclude") -> Filters:
    zone = _zone(request)
    start_day, end_day = _query_day(request, "from"), _query_day(request, "to")
    if start_day and end_day and end_day < start_day:
        raise bad_request("to is before from.")
    try:
        start = iso(datetime.combine(start_day, time(), zone)) if start_day else None
        end = iso(datetime.combine(end_day + timedelta(days=1), time(), zone)) if end_day else None
    except (OverflowError, ValueError):
        raise bad_request("from and to must be days within the calendar.") from None
    return Filters(
        kind=_query_choice(request, "kind", SESSION_KINDS, "interactive"),
        repo=_query_text(request, "repo", 200),
        machine=_query_text(request, "machine", 40),
        branch=_query_text(request, "branch", 250),
        start=start,
        end=end,
        space=_query_choice(request, "space", SPACES, "all"),
        sessions_space=session_store(request).space(),
        archived=_query_choice(request, "archived", ARCHIVED_CHOICES, archived),
    )


def _encode_cursor(value: Any) -> str:
    raw = json.dumps(value, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


def _decode_cursor(request: Request) -> Any:
    value = request.query_params.get("cursor")
    if not value:
        return None
    try:
        raw = base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
        return json.loads(raw)
    except (binascii.Error, ValueError, RecursionError):
        raise bad_request("This cursor is not one the server gave.") from None


def match_query(q: str) -> str:
    """The FTS5 query for what the user typed: each word a quoted prefix term, so no FTS
    operator, column filter or wildcard can come from the user, and no control character
    (a NUL ends an FTS5 string). Every word must match."""
    terms = []
    for word in _visible(q).split():
        if any(ch.isalnum() for ch in word):
            terms.append('"' + word.replace('"', '""') + '"*')
    return " ".join(terms)


def _snippet(raw: str) -> str:
    """One line, the source's own « and » swapped for quotes so the only guillemets left
    are the hit markers the app turns into a highlight."""
    text = " ".join(raw.split()).replace("«", "“").replace("»", "”")
    return text.replace(_HIT_OPEN, "«").replace(_HIT_CLOSE, "»")


# --- The store ---------------------------------------------------------------------------

_SCHEMA = (
    """
    CREATE TABLE sessions (
        id TEXT PRIMARY KEY,
        machine TEXT NOT NULL,
        parent_id TEXT,
        cwd TEXT,
        repo TEXT,
        worktree TEXT,
        branch TEXT,
        entrypoint TEXT,
        version TEXT,
        custom_title TEXT,
        ai_title TEXT,
        sent_last_prompt TEXT,
        prs TEXT NOT NULL DEFAULT '[]',
        scripted INTEGER NOT NULL DEFAULT 0,
        kind TEXT NOT NULL,
        first_prompt TEXT,
        last_prompt TEXT,
        started_at TEXT NOT NULL,
        last_at TEXT NOT NULL,
        messages INTEGER NOT NULL DEFAULT 0,
        prompts INTEGER NOT NULL DEFAULT 0,
        agents INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        ingested_at TEXT NOT NULL
    );
    CREATE INDEX sessions_recent ON sessions (last_at DESC, id DESC);
    CREATE TABLE streams (
        session_id TEXT NOT NULL,
        stream TEXT NOT NULL,
        next_line INTEGER NOT NULL DEFAULT 0,
        agent_type TEXT,
        agent_description TEXT,
        tool_use_id TEXT,
        PRIMARY KEY (session_id, stream)
    );
    CREATE INDEX streams_launch ON streams (session_id, tool_use_id);
    CREATE TABLE messages (
        id INTEGER PRIMARY KEY,
        session_id TEXT NOT NULL,
        stream TEXT NOT NULL,
        line INTEGER NOT NULL,
        idx INTEGER,
        uuid TEXT,
        ts TEXT,
        role TEXT NOT NULL,
        kind TEXT NOT NULL,
        text TEXT,
        origin TEXT,
        images INTEGER NOT NULL DEFAULT 0,
        message_id TEXT,
        block INTEGER,
        tool_id TEXT,
        tool_name TEXT,
        tool_label TEXT,
        ok INTEGER,
        tool_use_id TEXT,
        duration_ms INTEGER,
        UNIQUE (session_id, stream, line)
    );
    CREATE INDEX messages_folded ON messages (session_id, stream, idx);
    CREATE INDEX messages_tool ON messages (session_id, stream, tool_id);
    CREATE INDEX messages_result ON messages (session_id, stream, tool_use_id);
    CREATE VIRTUAL TABLE messages_fts USING fts5(
        text, content='messages', content_rowid='id',
        tokenize='unicode61 remove_diacritics 2'
    );
    CREATE TRIGGER messages_fts_insert AFTER INSERT ON messages BEGIN
        INSERT INTO messages_fts (rowid, text) VALUES (new.id, new.text);
    END;
    CREATE TRIGGER messages_fts_delete AFTER DELETE ON messages BEGIN
        INSERT INTO messages_fts (messages_fts, rowid, text) VALUES ('delete', old.id, old.text);
    END;
    CREATE TRIGGER messages_fts_update AFTER UPDATE OF text ON messages BEGIN
        INSERT INTO messages_fts (messages_fts, rowid, text) VALUES ('delete', old.id, old.text);
        INSERT INTO messages_fts (rowid, text) VALUES (new.id, new.text);
    END;
    CREATE VIRTUAL TABLE titles_fts USING fts5(
        session_id UNINDEXED, title, tokenize='unicode61 remove_diacritics 2'
    );
    CREATE TABLE open_sessions (
        machine TEXT NOT NULL,
        session_id TEXT NOT NULL,
        opened_at TEXT NOT NULL,
        PRIMARY KEY (machine, session_id)
    );
    CREATE TABLE uploads (
        machine TEXT PRIMARY KEY,
        last_upload_at TEXT NOT NULL
    );
    """,
    """
    CREATE TABLE session_states (
        machine TEXT NOT NULL,
        session_id TEXT NOT NULL,
        state TEXT NOT NULL,
        reported_at TEXT NOT NULL,
        PRIMARY KEY (machine, session_id)
    );
    """,
    # Driving a session from the app (hub_sessions_remote.py, docs/hub-api.md §8.4).
    """
    CREATE TABLE remote_machines (
        machine TEXT PRIMARY KEY,
        enabled INTEGER NOT NULL DEFAULT 0,
        changed_at TEXT,
        changed_by TEXT,
        computer TEXT,
        repos TEXT NOT NULL DEFAULT '[]',
        runner_version TEXT,
        coder INTEGER NOT NULL DEFAULT 0,
        last_poll_at TEXT
    );
    CREATE TABLE remote_commands (
        id TEXT PRIMARY KEY,
        machine TEXT NOT NULL,
        kind TEXT NOT NULL,
        session_id TEXT NOT NULL,
        repo TEXT,
        branch TEXT,
        text TEXT,
        permission_mode TEXT NOT NULL,
        state TEXT NOT NULL,
        held TEXT,
        stop_requested INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        created_by TEXT NOT NULL,
        expires_at TEXT NOT NULL,
        run_id TEXT,
        started_at TEXT,
        seen_at TEXT,
        finished_at TEXT,
        detail TEXT
    );
    CREATE INDEX remote_commands_queue ON remote_commands (machine, state, created_at);
    CREATE INDEX remote_commands_session ON remote_commands (session_id, created_at);
    CREATE TABLE remote_prompts (
        id TEXT PRIMARY KEY,
        command_id TEXT NOT NULL,
        session_id TEXT NOT NULL,
        machine TEXT NOT NULL,
        kind TEXT NOT NULL,
        tool TEXT,
        summary TEXT,
        detail TEXT,
        questions TEXT,
        state TEXT NOT NULL,
        decision TEXT,
        message TEXT,
        answers TEXT,
        created_at TEXT NOT NULL,
        expires_at TEXT NOT NULL,
        answered_at TEXT,
        answered_by TEXT
    );
    CREATE INDEX remote_prompts_command ON remote_prompts (command_id, state);
    CREATE TABLE session_rights (
        session_id TEXT PRIMARY KEY,
        machine TEXT NOT NULL,
        command_id TEXT NOT NULL,
        reported_at TEXT NOT NULL,
        rights TEXT NOT NULL
    );
    """,
    # Each message delivered once (stream-json input): its uuid, its claims, its images.
    """
    ALTER TABLE remote_commands ADD COLUMN message_uuid TEXT;
    ALTER TABLE remote_commands ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE remote_commands ADD COLUMN send_now INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE remote_commands ADD COLUMN attachments TEXT NOT NULL DEFAULT '[]';
    CREATE TABLE remote_attachments (
        command_id TEXT NOT NULL,
        idx INTEGER NOT NULL,
        media_type TEXT NOT NULL,
        data BLOB NOT NULL,
        PRIMARY KEY (command_id, idx)
    );
    """,
    # What a run from the app is doing, live (API §8.4, "Live activity").
    """
    CREATE TABLE remote_activity (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        command_id TEXT NOT NULL,
        session_id TEXT NOT NULL,
        machine TEXT NOT NULL,
        kind TEXT NOT NULL,
        tool TEXT,
        key TEXT,
        text TEXT,
        created_at TEXT NOT NULL
    );
    CREATE INDEX remote_activity_session ON remote_activity (session_id, seq);
    CREATE INDEX remote_activity_command ON remote_activity (command_id, seq);
    """,
    # Richer prompts: their risk, "always for this session", and the push once unseen.
    """
    ALTER TABLE remote_prompts ADD COLUMN risk TEXT;
    ALTER TABLE remote_prompts ADD COLUMN session_rules TEXT;
    ALTER TABLE remote_prompts ADD COLUMN scope TEXT;
    ALTER TABLE remote_prompts ADD COLUMN session_digest TEXT;
    ALTER TABLE remote_prompts ADD COLUMN pushed_at TEXT;
    """,
    # Every branch a session was on, latest highest: how it links to the PRs of those
    # branches (hub_session_prs.py, API §8.3).
    """
    CREATE TABLE session_branches (
        session_id TEXT NOT NULL,
        branch TEXT NOT NULL,
        ord INTEGER NOT NULL,
        PRIMARY KEY (session_id, branch)
    );
    CREATE INDEX session_branches_branch ON session_branches (branch);
    INSERT INTO session_branches (session_id, branch, ord)
        SELECT id, branch, 0 FROM sessions WHERE branch IS NOT NULL;
    """,
    # The worktrees a runner made and keeps, as it last reported them (API §8.4).
    """
    CREATE TABLE remote_worktrees (
        machine TEXT NOT NULL,
        id TEXT NOT NULL,
        repo TEXT NOT NULL,
        branch TEXT NOT NULL,
        sessions TEXT NOT NULL DEFAULT '[]',
        kept TEXT NOT NULL,
        prs TEXT NOT NULL DEFAULT '[]',
        reported_at TEXT NOT NULL,
        PRIMARY KEY (machine, id)
    );
    """,
    # A session's tokens per model response and lines per file edit, counted by the
    # uploader (API §8.2), and each computer's plan limits (hub_session_usage.py, §8.6):
    # its latest windows, and every reading kept a while for the sessions' quota shares.
    # ``counted_from``: the first line of the stream sent with counts (0: all of it).
    """
    CREATE TABLE session_usage (
        session_id TEXT NOT NULL,
        stream TEXT NOT NULL,
        key TEXT NOT NULL,
        line INTEGER NOT NULL,
        model TEXT,
        input INTEGER NOT NULL DEFAULT 0,
        output INTEGER NOT NULL DEFAULT 0,
        cache_read INTEGER NOT NULL DEFAULT 0,
        cache_write INTEGER NOT NULL DEFAULT 0,
        cache_write_1h INTEGER NOT NULL DEFAULT 0,
        at TEXT,
        PRIMARY KEY (session_id, stream, key)
    );
    CREATE INDEX session_usage_at ON session_usage (at);
    CREATE TABLE session_edits (
        session_id TEXT NOT NULL,
        stream TEXT NOT NULL,
        line INTEGER NOT NULL,
        added INTEGER NOT NULL DEFAULT 0,
        removed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (session_id, stream, line)
    );
    ALTER TABLE streams ADD COLUMN counted_from INTEGER;
    CREATE TABLE machine_limits (
        machine TEXT PRIMARY KEY,
        windows TEXT NOT NULL DEFAULT '{}',
        source TEXT,
        observed_at TEXT NOT NULL,
        received_at TEXT NOT NULL,
        since TEXT
    );
    CREATE TABLE limit_points (
        machine TEXT NOT NULL,
        window TEXT NOT NULL,
        observed_at TEXT NOT NULL,
        resets_at TEXT NOT NULL,
        used REAL NOT NULL,
        PRIMARY KEY (machine, window, observed_at)
    );
    CREATE INDEX limit_points_observed ON limit_points (observed_at);
    """,
    # The live state a terminal session's hooks report (hub_session_live.py, API §8.7):
    # the latest per session, when its computer saw it and since when it holds.
    """
    CREATE TABLE session_live (
        session_id TEXT PRIMARY KEY,
        machine TEXT NOT NULL,
        state TEXT NOT NULL,
        reason TEXT,
        tool TEXT,
        repo TEXT,
        at TEXT NOT NULL,
        since TEXT NOT NULL,
        received_at TEXT NOT NULL,
        pushed_at TEXT
    );
    """,
    # The name Claude Code gave the session as an agent (``agent-name``): a third
    # candidate for its title (session_titles.py, API §8.3).
    """
    ALTER TABLE sessions ADD COLUMN agent_title TEXT;
    """,
    # Claude's plan (session_plan.py, API §8.3 ``plan``): the latest the uploader or a run's
    # live activity sent, as JSON, with the transcript line of its last change.
    """
    ALTER TABLE sessions ADD COLUMN plan TEXT;
    """,
    # The links and unlinks made by hand (hub_session_prs.py, API §8.8): they win over the
    # automatic links and live apart from the session's own rows, so an upload never
    # touches them. ``repo`` is folded (``name`` keeps its case); ``linked`` 0 is an unlink.
    """
    CREATE TABLE session_pr_links (
        session_id TEXT NOT NULL,
        repo TEXT NOT NULL,
        name TEXT NOT NULL,
        number INTEGER NOT NULL,
        linked INTEGER NOT NULL,
        at TEXT NOT NULL,
        PRIMARY KEY (session_id, repo, number)
    );
    CREATE INDEX session_pr_links_number ON session_pr_links (number);
    """,
    # Each computer's latest status (hub_computers.py, API §8.9): battery, CPU, memory, disk
    # and uptime as its uploader or runner measured them, and the warnings already pushed.
    """
    CREATE TABLE machine_status (
        machine TEXT PRIMARY KEY,
        os TEXT NOT NULL,
        battery TEXT,
        cpu TEXT,
        memory TEXT,
        disk TEXT,
        uptime_seconds INTEGER,
        observed_at TEXT NOT NULL,
        received_at TEXT NOT NULL,
        warned TEXT NOT NULL DEFAULT '{}'
    );
    """,
    # Shell commands from the app (hub_sessions_remote.py, API §8.4): each computer's own
    # switch as its runner says it, and a shell command's time limit.
    """
    ALTER TABLE remote_machines ADD COLUMN shell TEXT;
    ALTER TABLE remote_commands ADD COLUMN timeout_seconds INTEGER;
    """,
    # Saved quick commands per repo (hub_sessions_remote.py, API §8.4) and the version each
    # uploader reports (hub_computers.py, API §8.9).
    """
    CREATE TABLE quick_commands (
        repo TEXT NOT NULL,
        position INTEGER NOT NULL,
        id TEXT NOT NULL,
        label TEXT NOT NULL,
        command TEXT NOT NULL,
        PRIMARY KEY (repo, position)
    );
    ALTER TABLE machine_status ADD COLUMN uploader_version TEXT;
    """,
    # The preview of the worktree clean-up (hub_sessions_remote.py, API §8.4, "Worktrees"):
    # every worktree a runner reported with the hub's verdict on it (kept: why, else it goes at
    # the next pass), replaced at each report, and each computer's own removal switch.
    """
    ALTER TABLE remote_machines ADD COLUMN cleanup TEXT;
    CREATE TABLE remote_cleanup (
        machine TEXT NOT NULL,
        id TEXT NOT NULL,
        repo TEXT NOT NULL,
        branch TEXT NOT NULL,
        sessions TEXT NOT NULL,
        prs TEXT NOT NULL,
        kept TEXT,
        archive TEXT,
        reported_at TEXT NOT NULL,
        PRIMARY KEY (machine, id)
    );
    """,
    # The coding agent of each session (API §8.2 ``coding_agent``; NULL is Claude Code) and
    # the agent's own id for it when the hub named it first (``native_id``); the agents each
    # runner reports, and the agent each command of the queue is for.
    """
    ALTER TABLE sessions ADD COLUMN agent TEXT;
    ALTER TABLE sessions ADD COLUMN native_id TEXT;
    ALTER TABLE remote_machines ADD COLUMN agents TEXT;
    ALTER TABLE remote_commands ADD COLUMN agent TEXT;
    """,
    # Racing agents (hub_sessions_remote.py, API §8.10): one prompt to several runs, each a
    # session of its own in a worktree of its own; the model a command asks for (NULL: the
    # agent's default); each run's latest diff as its runner reported it, and which was kept.
    """
    ALTER TABLE remote_commands ADD COLUMN model TEXT;
    CREATE TABLE remote_races (
        id TEXT PRIMARY KEY,
        machine TEXT NOT NULL,
        repo TEXT,
        title TEXT,
        permission_mode TEXT NOT NULL,
        created_at TEXT NOT NULL,
        created_by TEXT NOT NULL,
        kept TEXT,
        kept_at TEXT
    );
    CREATE TABLE remote_race_runs (
        race_id TEXT NOT NULL,
        idx INTEGER NOT NULL,
        session_id TEXT NOT NULL,
        agent TEXT NOT NULL,
        model TEXT,
        branch TEXT NOT NULL,
        outcome TEXT,
        diff TEXT,
        diff_at TEXT,
        PRIMARY KEY (race_id, idx)
    );
    CREATE INDEX remote_race_runs_session ON remote_race_runs (session_id);
    """,
    # Putting a computer to sleep from the app (hub_sessions_remote.py, API §8.9): the
    # computer's own switch as its runner says it, and each request with how it ended.
    """
    ALTER TABLE remote_machines ADD COLUMN sleep TEXT;
    CREATE TABLE remote_sleeps (
        id TEXT PRIMARY KEY,
        machine TEXT NOT NULL,
        confirmed INTEGER NOT NULL,
        state TEXT NOT NULL,
        detail TEXT,
        created_at TEXT NOT NULL,
        created_by TEXT NOT NULL,
        ended_at TEXT
    );
    CREATE INDEX remote_sleeps_machine ON remote_sleeps (machine, created_at);
    """,
    # Whether the computer keeps itself awake while a session runs, as its runner says it
    # (runner 1.10, API §8.9): null for a runner that does not say.
    """
    ALTER TABLE remote_machines ADD COLUMN awake TEXT;
    """,
    # The session's link in the agent's own app, for a session its runner opened under
    # Remote Control (hub_sessions_remote.py, API §8.4 "Live activity").
    """
    ALTER TABLE sessions ADD COLUMN remote_control_url TEXT;
    """,
    # What the user keeps on the hub about a session (API §8.3, feature ``sessions_manage``):
    # a rename that wins over the generated title and the one last sent to the agent, a pin,
    # an archive, a Markdown note and the "done means" line; and the sessions deleted from
    # the hub, which an uploader's later batches never bring back.
    """
    ALTER TABLE sessions ADD COLUMN hub_title TEXT;
    ALTER TABLE sessions ADD COLUMN agent_synced_title TEXT;
    ALTER TABLE sessions ADD COLUMN pinned_at TEXT;
    ALTER TABLE sessions ADD COLUMN archived_at TEXT;
    ALTER TABLE sessions ADD COLUMN note TEXT;
    ALTER TABLE sessions ADD COLUMN done_means TEXT;
    CREATE TABLE deleted_sessions (
        id TEXT PRIMARY KEY,
        machine TEXT NOT NULL,
        deleted_at TEXT NOT NULL
    );
    """,
    # A session started from an issue or a pull request, on a chosen base (hub_sessions_remote.py,
    # API §8.4 "Starting from an issue"): what it was started from, the base and the pull
    # request a command carries, and each repo's prompt template for issue starts.
    """
    ALTER TABLE sessions ADD COLUMN source TEXT;
    ALTER TABLE remote_commands ADD COLUMN base TEXT;
    ALTER TABLE remote_commands ADD COLUMN pr TEXT;
    CREATE TABLE issue_templates (
        repo TEXT PRIMARY KEY,
        template TEXT NOT NULL
    );
    """,
    # The precheck an automation's start asks its computer to run first (automations.py).
    """
    ALTER TABLE remote_commands ADD COLUMN precheck TEXT;
    """,
    # The reasoning effort a command asks for (hub_sessions_remote.py, NULL: the agent's own).
    """
    ALTER TABLE remote_commands ADD COLUMN effort TEXT;
    """,
    # Queue control (hub_queue_control.py, API §8.17): the place a reordered message holds in
    # its session's queue, a message from an app that understands a paused queue, the failed
    # one that pauses it (its text kept for Retry), and how a reply was cut off.
    """
    ALTER TABLE remote_commands ADD COLUMN rank INTEGER;
    ALTER TABLE remote_commands ADD COLUMN pausable INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE remote_commands ADD COLUMN paused INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE remote_commands ADD COLUMN cut_off TEXT;
    """,
    # A message that may close its session in a terminal (API §8.17): "turn_end", "now" or NULL.
    """
    ALTER TABLE remote_commands ADD COLUMN take_over TEXT;
    """,
    # The Codex plan's windows per computer, as its rollouts show them (hub_session_usage.py,
    # API §8.6): only the latest, no readings kept (the sessions' quota shares are Claude's).
    """
    CREATE TABLE machine_codex_limits (
        machine TEXT PRIMARY KEY,
        windows TEXT NOT NULL DEFAULT '{}',
        observed_at TEXT NOT NULL,
        received_at TEXT NOT NULL
    );
    """,
    # What a session says of itself (API §8.20, ``sessions_status``): one line and a phase,
    # published by its own computer's uploader; kept apart from the user's own fields.
    """
    ALTER TABLE sessions ADD COLUMN status_line TEXT;
    ALTER TABLE sessions ADD COLUMN phase TEXT;
    ALTER TABLE sessions ADD COLUMN status_at TEXT;
    """,
    # A session rewound to one of its messages (hub_session_rewind.py, API §8.25): the lines of
    # its transcript the rewound conversation no longer shows, and the point a fork starts
    # from, carried by its start command.
    """
    CREATE TABLE session_rewinds (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id TEXT NOT NULL,
        from_line INTEGER NOT NULL,
        to_line INTEGER NOT NULL,
        created_at TEXT NOT NULL
    );
    CREATE INDEX session_rewinds_session ON session_rewinds (session_id);
    ALTER TABLE remote_commands ADD COLUMN fork TEXT;
    """,
    # Several accounts per agent on a computer (hub_agent_accounts.py, API §8.27): what each
    # runner last said of them (ids, labels, flags: no path, email or token), and the account
    # each computer's plan windows were read for (NULL: the computer's own).
    """
    CREATE TABLE machine_accounts (
        machine TEXT PRIMARY KEY,
        view TEXT NOT NULL,
        reported_at TEXT NOT NULL
    );
    ALTER TABLE machine_limits ADD COLUMN account TEXT;
    ALTER TABLE machine_codex_limits ADD COLUMN account TEXT;
    """,
    # Saved prompts per repository, and for all with an empty ``repo`` (hub_composer_aids.py,
    # API §8.26): text only, inserted into the message box and never sent by itself.
    """
    CREATE TABLE saved_prompts (
        repo TEXT NOT NULL,
        position INTEGER NOT NULL,
        id TEXT NOT NULL,
        label TEXT NOT NULL,
        text TEXT NOT NULL,
        PRIMARY KEY (repo, position)
    );
    """,
    # The mode an ACP agent is asked to work in (hub_sessions_remote.py, API §8.4 "ACP agents"):
    # one of the modes its runner reported, NULL for the agent's own.
    """
    ALTER TABLE remote_commands ADD COLUMN agent_mode TEXT;
    ALTER TABLE remote_commands ADD COLUMN skip_confirmed INTEGER NOT NULL DEFAULT 0;
    """,
    # The short title a session started from the app was given with its start (API §8.3):
    # a review-notes message's "Notes on #3 …"; one from an issue or a pull request reads it
    # from ``source``.
    """
    ALTER TABLE sessions ADD COLUMN start_title TEXT;
    """,
    # Whose words a message sent through the queue is, for the notes made from the sessions
    # (session_notes.py): ``typed`` by the user in the app, else the hub's own (a CI watch, a
    # worker's report, an automation) or a draft that quotes others. The text goes when the
    # message ran; its digest finds it again in the transcript.
    """
    ALTER TABLE remote_commands ADD COLUMN typed INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE remote_commands ADD COLUMN text_digest TEXT;
    """,
)

# The coding agents a session may come from; the first is the one a session without a word
# of it is (every session before this field).
CODING_AGENTS = coding_agents.CODING_AGENTS

# How long a live state says something (API §8.7): working needs a fresh hook within
# minutes, a wait or an ended turn holds for half a day at most.
LIVE_LIFETIMES = {
    "working": timedelta(minutes=10),
    "needs_you": timedelta(hours=12),
    "done": timedelta(hours=12),
    "failed": timedelta(hours=12),
}

_SUMMARY_COLUMNS = (
    "s.id, s.kind, s.machine, s.repo, s.worktree, s.branch, s.custom_title, s.ai_title, "
    "s.agent_title, s.first_prompt, s.last_prompt, s.sent_last_prompt, s.entrypoint, s.version, "
    "s.started_at, s.last_at, s.messages, s.prompts, s.prs, s.agents, s.cwd, s.agent, "
    "s.native_id, s.remote_control_url, s.source, s.hub_title, s.pinned_at, s.archived_at, "
    "s.done_means, s.status_line, s.phase, s.status_at, s.start_title, "
    "(s.note IS NOT NULL AND s.note != '') AS has_note"
)

MAX_NOTE = 20000
MAX_DONE_MEANS = 300
MAX_STATUS_LINE = 140
PHASES = ("todo", "in_progress", "in_review", "done")
ARCHIVED_CHOICES = ("exclude", "include", "only")
# The tables that hold a session's own rows by ``session_id``, emptied when it is deleted.
_SESSION_TABLES = (
    "streams",
    "messages",
    "titles_fts",
    "open_sessions",
    "session_states",
    "remote_commands",
    "remote_prompts",
    "remote_activity",
    "session_rights",
    "session_branches",
    "session_usage",
    "session_edits",
    "session_live",
    "session_pr_links",
    "remote_race_runs",
)


class Gap(Exception):
    """The batch starts past what the server holds for its stream."""

    def __init__(self, expected: int) -> None:
        super().__init__(f"expected from line {expected}")
        self.expected = expected


class OtherMachine(Exception):
    """The session was uploaded by another computer: only that one may change it."""

    def __init__(self, machine: str) -> None:
        super().__init__(f"session of {machine}")
        self.machine = machine


@dataclass(frozen=True, slots=True)
class Ingested:
    session_id: str
    stream: str
    next_line: int
    stored: int

    def as_json(self) -> dict[str, Any]:
        return {
            "session_id": self.session_id,
            "stream": self.stream,
            "next_line": self.next_line,
            "stored": self.stored,
        }


def source_title(source: object) -> str:
    """The short title of a session started from an issue or a pull request: its number (a
    tracker's key) and its title, as in "#12 Fix the importer"; "" for anything else."""
    if not isinstance(source, dict):
        return ""
    key, number, title = source.get("key"), source.get("number"), source.get("title")
    ref = key if isinstance(key, str) and key else f"#{number}" if type(number) is int else ""
    return title_text(" ".join(p for p in (ref, title if isinstance(title, str) else "") if p))


def _start_title(row: sqlite3.Row | dict[str, Any]) -> str:
    """The title a session was started with: the one its start gave, else its source's."""
    given = title_text(row["start_title"])
    if given or not row["source"]:
        return given
    try:
        return source_title(json.loads(row["source"]))
    except ValueError:
        return ""


def _title(row: sqlite3.Row | dict[str, Any]) -> tuple[str | None, str | None]:
    """The session's title and its source, by the rule every uploader runs too; a rename made
    in an app wins over all of them and counts as the user's own (``custom``). A session
    started from the app with a title of its own (an issue's, a pull request's, a review
    notes message's) shows it after the user's renames, in place of its long first message."""
    renamed = title_text(row["hub_title"])
    if renamed:
        return renamed, "custom"
    started = _start_title(row)
    if started:
        custom = title_text(row["custom_title"])
        if readable_title(custom):
            return custom, "custom"
        return started, "start"
    return pick_title(row["custom_title"], row["ai_title"], row["agent_title"], row["first_prompt"])


def _summary(
    row: sqlite3.Row,
    open_ids: set[str],
    states: dict[str, str] | None = None,
    space: str = "pro",
    usage: dict[str, dict[str, Any]] | None = None,
    live: dict[str, dict[str, Any]] | None = None,
    replies: dict[str, str] | None = None,
) -> dict[str, Any]:
    title, title_source = _title(row)
    return {
        "id": row["id"],
        "space": space,
        "kind": row["kind"],
        "machine": row["machine"],
        "repo": row["repo"],
        "worktree": row["worktree"],
        "branch": row["branch"],
        "cwd": row["cwd"],
        "title": title,
        "title_source": title_source,
        "last_prompt": row["last_prompt"] or row["sent_last_prompt"],
        "last_reply": (replies or {}).get(row["id"]),
        "entrypoint": row["entrypoint"],
        "version": row["version"],
        "started_at": row["started_at"],
        "last_at": row["last_at"],
        "messages": row["messages"],
        "prompts": row["prompts"],
        "prs": json.loads(row["prs"]),
        "open": row["id"] in open_ids,
        "state": (states or {}).get(row["id"]),
        "agents": row["agents"],
        "usage": (usage or {}).get(row["id"]),
        "live": _shown_live((live or {}).get(row["id"])),
        # The coding agent (feature ``sessions_agents``; ``agents`` counts sub-agents), and
        # what resumes it in a terminal when the agent's own id is not the session's
        # (``codex resume <native_id>``).
        "agent": row["agent"] or CODING_AGENTS[0],
        "native_id": row["native_id"],
        # Where the session opens in the agent's own app, once its runner opened it under
        # Remote Control and said so; None otherwise.
        "remote_control_url": row["remote_control_url"],
        # Feature ``sessions_manage``: kept on the hub, never in the agent's transcript.
        "pinned": row["pinned_at"] is not None,
        "archived": row["archived_at"] is not None,
        "done_means": row["done_means"],
        # What the session says of itself (feature ``sessions_status``); null until it does.
        # Text written by the agent: shown as text, never acted on.
        "status_line": row["status_line"],
        "phase": row["phase"],
        "status_at": row["status_at"],
        "has_note": bool(row["has_note"]),
        # The issue or pull request it was started from (feature ``sessions_from_issue``);
        # its pull request, once one is opened on its branch, is in ``prs``.
        "source": json.loads(row["source"]) if row["source"] else None,
    }


def _is_live(summary: dict[str, Any]) -> bool:
    """Whether the session may still be working: what its hooks said last wins, else it is
    open on its computer or reported as running."""
    live = (summary.get("live") or {}).get("state")
    if live in ("working", "needs_you"):
        return True
    if live in ("done", "failed"):
        return False
    return bool(summary.get("open")) or summary.get("state") in ("running", "waiting")


def _agent_state(launch: sqlite3.Row | None, live: bool) -> str | None:
    if launch is None:
        return None
    if launch["ok"] is None:
        return "working" if live else "stopped"
    return "done" if launch["ok"] else "failed"


ACTIVITY_LIMIT = 120


def _activity(tool: sqlite3.Row | None) -> str | None:
    """A sub-agent's latest tool call in words: ``Bash: Run the tests``."""
    if tool is None:
        return None
    parts = [part for part in (tool["tool_name"], tool["tool_label"]) if part]
    return clean_line(": ".join(parts), ACTIVITY_LIMIT) or None


def stored_plan(raw: str | None) -> dict[str, Any] | None:
    """A plan as kept in ``sessions.plan``; None for none, or for one that does not read."""
    if not raw:
        return None
    try:
        plan = json.loads(raw)
    except ValueError:
        return None
    return plan if isinstance(plan, dict) and isinstance(plan.get("steps"), list) else None


def shown_plan(plan: dict[str, Any] | None) -> dict[str, Any] | None:
    """Claude's plan as the app reads it (API §8.3 ``plan``): its source, its steps, how
    many are done and in progress, and whether a run's live activity sent it last."""
    if plan is None:
        return None
    steps = [
        {
            "id": step.get("id"),
            "text": step.get("text"),
            "active": step.get("active"),
            "status": step.get("status"),
        }
        for step in plan["steps"]
        if isinstance(step, dict) and step.get("text")
    ]
    return {
        "source": plan.get("source"),
        "steps": steps,
        **(plan_counts({"steps": steps}) or {}),
        "live": bool(plan.get("live")),
    }


def _shown_live(live: dict[str, Any] | None) -> dict[str, Any] | None:
    """A session's live state as the app reads it (API §8.7)."""
    if live is None:
        return None
    return {
        "state": live["state"],
        "reason": live["reason"],
        "tool": live["tool"],
        "at": iso(datetime.fromisoformat(live["at"])),
        "since": iso(datetime.fromisoformat(live["since"])),
    }


def _local_day(instant: str | None, zone: ZoneInfo) -> str | None:
    """The local day of a stored instant; None for one written before ingest checked the
    year range, so a single odd row never breaks the facets."""
    if not instant:
        return None
    try:
        return datetime.fromisoformat(instant).astimezone(zone).date().isoformat()
    except (ValueError, OverflowError):
        return None


def _placeholders(values: Iterable[Any]) -> str:
    return ", ".join("?" for _ in values)


def _response(row: sqlite3.Row) -> claude_quota.Response | None:
    """A stored response as the quota split weighs it; one with no tokens weighs nothing."""
    tokens = claude_prices.Tokens(*(row[name] or 0 for name in TOKEN_FIELDS))
    weight = claude_prices.weight(row["model"], tokens)
    if weight <= 0:
        return None
    try:
        at = datetime.fromisoformat(row["at"]) if row["at"] else None
    except ValueError:
        at = None
    key = f"{row['stream']}/{row['key']}"
    return claude_quota.Response(row["session_id"], key, row["machine"], at, weight)


CONTEXT_WINDOWS = (200_000, 1_000_000)


def _context_window(used: int) -> int:
    """The window a prompt of ``used`` tokens counts against: the usual one, or the long one
    once the session went past it (a transcript does not say which a session runs with)."""
    return next((w for w in CONTEXT_WINDOWS if used <= w), CONTEXT_WINDOWS[-1])


class SessionStore:
    def __init__(
        self,
        db_file: Path,
        now: Callable[[], datetime] | None = None,
        space: Callable[[], str] | None = None,
    ) -> None:
        self.now = now or (lambda: datetime.now(UTC))
        # The space of every session under the rule set of the moment (``open_sessions``).
        self.space = space or (lambda: "pro")
        # Run under the lock before each read of the list (hub_sessions_remote.py sets it).
        self.upkeep: Callable[[], None] | None = None
        self._lock = threading.Lock()
        db_file.parent.mkdir(parents=True, exist_ok=True)
        self._db = sqlite3.connect(db_file, check_same_thread=False)
        self._db.row_factory = sqlite3.Row
        self._db.execute("PRAGMA journal_mode=WAL")
        self._db.execute("PRAGMA synchronous=NORMAL")
        self._migrate()

    def _migrate(self) -> None:
        version = self._db.execute("PRAGMA user_version").fetchone()[0]
        for number, script in enumerate(_SCHEMA[version:], start=version + 1):
            try:
                self._db.executescript(
                    f"BEGIN;\n{script}\nPRAGMA user_version = {number};\nCOMMIT;"
                )
            except sqlite3.Error:
                if self._db.in_transaction:
                    self._db.rollback()
                raise

    def close(self) -> None:
        with self._lock:
            self._db.close()

    # --- Ingest (API §8.2) -----------------------------------------------------------

    def ingest(self, batch: Batch) -> Ingested:
        """Stores a batch by line offsets: idempotent (lines are upserted), refused with
        ``Gap`` when it starts past the stream's offset, and a reset drops the stream.
        A session belongs to the computer that first sent it (``OtherMachine``)."""
        meta = batch.session
        stamp = iso(self.now())
        with self._lock, self._db:
            db = self._db
            owner = db.execute("SELECT machine FROM sessions WHERE id = ?", (meta.id,)).fetchone()
            if owner is not None and owner["machine"] != batch.machine:
                raise OtherMachine(owner["machine"])
            if db.execute("SELECT 1 FROM deleted_sessions WHERE id = ?", (meta.id,)).fetchone():
                # Deleted from the hub: answered as stored so the uploader moves on, kept out.
                return Ingested(meta.id, meta.stream, batch.to_line, 0)
            row = db.execute(
                "SELECT next_line FROM streams WHERE session_id = ? AND stream = ?",
                (meta.id, meta.stream),
            ).fetchone()
            offset = row["next_line"] if row else 0
            if batch.reset:
                for table in ("messages", "session_usage", "session_edits"):
                    db.execute(
                        f"DELETE FROM {table} WHERE session_id = ? AND stream = ?",  # noqa: S608
                        (meta.id, meta.stream),
                    )
                db.execute(
                    "UPDATE streams SET counted_from = NULL WHERE session_id = ? AND stream = ?",
                    (meta.id, meta.stream),
                )
                if meta.stream == MAIN:
                    db.execute("UPDATE sessions SET plan = NULL WHERE id = ?", (meta.id,))
                offset = 0
            elif batch.from_line > offset:
                raise Gap(offset)
            self._upsert_session(meta, batch.machine, stamp, reset=batch.reset)
            next_line = max(offset, batch.to_line)
            db.execute(
                "INSERT INTO streams (session_id, stream, next_line, agent_type, "
                "agent_description, tool_use_id) VALUES (?, ?, ?, ?, ?, ?) "
                "ON CONFLICT (session_id, stream) DO UPDATE SET next_line = excluded.next_line, "
                "agent_type = COALESCE(excluded.agent_type, agent_type), "
                "agent_description = COALESCE(excluded.agent_description, agent_description), "
                "tool_use_id = COALESCE(excluded.tool_use_id, tool_use_id)",
                (
                    meta.id,
                    meta.stream,
                    next_line,
                    meta.agent_type,
                    meta.agent_description,
                    meta.agent_tool_use_id,
                ),
            )
            for message in batch.messages:
                self._upsert_message(meta.id, meta.stream, message)
            if batch.counted:
                self._store_counts(batch)
            if batch.messages or batch.reset:
                start = 0 if batch.reset else batch.messages[0].line
                self._fold(meta.id, meta.stream, start)
            self._refresh(meta.id, stamp)
            self._restore_if_active(meta.id, batch)
            db.execute(
                "INSERT INTO uploads (machine, last_upload_at) VALUES (?, ?) "
                "ON CONFLICT (machine) DO UPDATE SET last_upload_at = excluded.last_upload_at",
                (batch.machine, stamp),
            )
        return Ingested(meta.id, meta.stream, next_line, len(batch.messages))

    def _restore_if_active(self, session_id: str, batch: Batch) -> None:
        """An archived session comes back to the list with a message newer than its archive."""
        row = self._db.execute(
            "SELECT archived_at FROM sessions WHERE id = ?", (session_id,)
        ).fetchone()
        if row is None or row["archived_at"] is None:
            return
        if any(
            message.ts is not None and message.ts > row["archived_at"] for message in batch.messages
        ):
            self._db.execute("UPDATE sessions SET archived_at = NULL WHERE id = ?", (session_id,))

    def _upsert_session(
        self, meta: SessionMeta, machine: str, stamp: str, *, reset: bool = False
    ) -> None:
        """A main stream sets the session's facts; a sub-agent's stream only creates the
        row when its parent has not been seen yet (its own hints describe the sub-agent).
        The kind follows the entrypoint that ends up stored, and a scripted session stays
        scripted until a reset."""
        db = self._db
        known = db.execute(
            "SELECT prs, entrypoint, scripted FROM sessions WHERE id = ?", (meta.id,)
        ).fetchone()
        main = meta.stream == MAIN
        if known is not None and not main:
            return
        prs: dict[tuple[str | None, int], str | None] = {}
        for pr in json.loads(known["prs"]) if known else []:
            prs[(pr["repo"], pr["number"])] = pr["url"]
        for repo, number, url in meta.prs:
            prs[(repo, number)] = url or prs.get((repo, number))
        prs_json = json.dumps(
            [{"repo": repo, "number": number, "url": url} for (repo, number), url in prs.items()]
        )
        if meta.titles is not None:
            custom, ai, agent = meta.titles
        else:
            custom = meta.title if meta.title_source == "custom" else None
            ai = meta.title if meta.title_source != "custom" else None
            agent = None
        # A sub-agent's prompts come from its parent, so its scripted hint says nothing
        # about the session.
        scripted = meta.scripted and main
        entrypoint = meta.entrypoint
        if known is not None:
            entrypoint = entrypoint or known["entrypoint"]
            scripted = scripted or (bool(known["scripted"]) and not reset)
        kind = session_kind(entrypoint, scripted)
        # A headless run the user drives from the app is a conversation of theirs.
        if main and self.driven_from_app(meta.id):
            kind = "interactive"
        db.execute(
            "INSERT INTO sessions (id, machine, parent_id, cwd, repo, worktree, branch, "
            "entrypoint, version, custom_title, ai_title, agent_title, sent_last_prompt, prs, "
            "scripted, kind, started_at, last_at, created_at, ingested_at, agent, native_id) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT (id) DO UPDATE SET "
            "agent = COALESCE(excluded.agent, agent), "
            "native_id = COALESCE(excluded.native_id, native_id), "
            "parent_id = COALESCE(excluded.parent_id, parent_id), "
            "cwd = COALESCE(excluded.cwd, cwd), repo = COALESCE(excluded.repo, repo), "
            "worktree = excluded.worktree, branch = COALESCE(excluded.branch, branch), "
            "entrypoint = COALESCE(excluded.entrypoint, entrypoint), "
            "version = COALESCE(excluded.version, version), "
            "custom_title = COALESCE(excluded.custom_title, custom_title), "
            "ai_title = COALESCE(excluded.ai_title, ai_title), "
            "agent_title = COALESCE(excluded.agent_title, agent_title), "
            "sent_last_prompt = COALESCE(excluded.sent_last_prompt, sent_last_prompt), "
            "prs = excluded.prs, scripted = excluded.scripted, kind = excluded.kind",
            (
                meta.id,
                machine,
                meta.parent_id if main else None,
                meta.cwd,
                meta.repo,
                meta.worktree,
                meta.branch,
                meta.entrypoint,
                meta.version,
                custom,
                ai,
                agent,
                meta.last_prompt if main else None,
                prs_json,
                int(scripted),
                kind,
                stamp,
                stamp,
                stamp,
                stamp,
                meta.coding_agent if main else None,
                meta.native_id if main else None,
            ),
        )
        if main or known is None:
            self._record_branches(meta.id, meta.branches, meta.branch)
        if main and meta.plan is not None:
            self._store_plan(meta.id, meta.plan, reset=reset)

    def _store_plan(self, session_id: str, plan: dict[str, Any], *, reset: bool = False) -> None:
        """The session's plan, unless the one kept came from a later line of its transcript
        (a batch sent again after a gap carries an older one); a reset replaces it."""
        row = self._db.execute("SELECT plan FROM sessions WHERE id = ?", (session_id,)).fetchone()
        kept = stored_plan(row["plan"] if row else None)
        kept_line = kept.get("line") if kept else None
        line = plan.get("line")
        older = isinstance(kept_line, int) and (not isinstance(line, int) or line < kept_line)
        if older and not reset:
            return
        self._db.execute(
            "UPDATE sessions SET plan = ? WHERE id = ?", (json.dumps(plan), session_id)
        )

    def _record_branches(self, session_id: str, sent: tuple[str, ...], branch: str | None) -> None:
        """The branches the session was on, latest last: those sent (the uploader's whole
        list), then its current branch, each moved after the ones it was on before."""
        names = [name for name in sent if name != branch] + ([branch] if branch else [])
        if not names:
            return
        db = self._db
        stored = [
            row["branch"]
            for row in db.execute(
                "SELECT branch FROM session_branches WHERE session_id = ? ORDER BY ord",
                (session_id,),
            )
        ]
        wanted = [name for name in stored if name not in names] + names
        wanted = wanted[-MAX_BRANCHES * 2 :]
        if wanted == stored:
            return
        db.execute("DELETE FROM session_branches WHERE session_id = ?", (session_id,))
        db.executemany(
            "INSERT INTO session_branches (session_id, branch, ord) VALUES (?, ?, ?)",
            [(session_id, name, ord_) for ord_, name in enumerate(wanted)],
        )

    def _upsert_message(self, session_id: str, stream: str, message: Incoming) -> None:
        db = self._db
        ok = message.ok
        if message.kind in TOOL_KINDS and message.tool_id:
            result = db.execute(
                "SELECT ok FROM messages WHERE session_id = ? AND stream = ? "
                "AND role = 'tool' AND tool_use_id = ?",
                (session_id, stream, message.tool_id),
            ).fetchone()
            ok = None if result is None else bool(result["ok"])
        db.execute(
            "INSERT INTO messages (session_id, stream, line, uuid, ts, role, kind, text, "
            "origin, images, message_id, block, tool_id, tool_name, tool_label, ok, "
            "tool_use_id, duration_ms) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, "
            "?, ?, ?) ON CONFLICT (session_id, stream, line) DO UPDATE SET "
            "uuid = excluded.uuid, ts = excluded.ts, role = excluded.role, "
            "kind = excluded.kind, text = excluded.text, origin = excluded.origin, "
            "images = excluded.images, message_id = excluded.message_id, "
            "block = excluded.block, tool_id = excluded.tool_id, "
            "tool_name = excluded.tool_name, tool_label = excluded.tool_label, "
            "ok = COALESCE(excluded.ok, ok), tool_use_id = excluded.tool_use_id, "
            "duration_ms = excluded.duration_ms",
            (
                session_id,
                stream,
                message.line,
                message.uuid,
                message.ts,
                message.role,
                message.kind,
                message.text,
                message.origin,
                message.images,
                message.message_id,
                message.block,
                message.tool_id,
                message.tool_name,
                message.tool_label,
                None if ok is None else int(ok),
                message.tool_use_id,
                message.duration_ms,
            ),
        )
        if message.role == "tool" and message.tool_use_id and message.ok is not None:
            db.execute(
                "UPDATE messages SET ok = ? WHERE session_id = ? AND stream = ? "
                "AND role = 'assistant' AND tool_id = ?",
                (int(message.ok), session_id, stream, message.tool_use_id),
            )

    def _store_counts(self, batch: Batch) -> None:
        """A counted batch's tokens and edits: a response seen again keeps the larger
        counts (its usage grows while it streams), an edit's line is upserted."""
        meta, db = batch.session, self._db
        db.execute(
            "UPDATE streams SET counted_from = MIN(COALESCE(counted_from, ?), ?) "
            "WHERE session_id = ? AND stream = ?",
            (batch.from_line, batch.from_line, meta.id, meta.stream),
        )
        db.executemany(
            "INSERT INTO session_usage (session_id, stream, key, line, model, input, output, "
            "cache_read, cache_write, cache_write_1h, at) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT (session_id, stream, key) DO UPDATE SET "
            "line = MIN(line, excluded.line), model = COALESCE(excluded.model, model), "
            "input = MAX(input, excluded.input), output = MAX(output, excluded.output), "
            "cache_read = MAX(cache_read, excluded.cache_read), "
            "cache_write = MAX(cache_write, excluded.cache_write), "
            "cache_write_1h = MAX(cache_write_1h, excluded.cache_write_1h), "
            "at = COALESCE(MAX(at, excluded.at), at, excluded.at)",
            [
                (meta.id, meta.stream, u.key, u.line, u.model, *_token_values(u.tokens), u.at)
                for u in batch.usage
            ],
        )
        db.executemany(
            "INSERT INTO session_edits (session_id, stream, line, added, removed) "
            "VALUES (?, ?, ?, ?, ?) ON CONFLICT (session_id, stream, line) DO UPDATE SET "
            "added = excluded.added, removed = excluded.removed",
            [(meta.id, meta.stream, e.line, e.added, e.removed) for e in batch.edits],
        )

    def _usage_of(self, session_ids: list[str]) -> dict[str, dict[str, Any]]:
        """Each counted session's tokens, estimated cost and edited lines (API §8.3
        ``usage``); a session no stream of which was sent with counts is left out."""
        if not session_ids:
            return {}
        marks = _placeholders(session_ids)
        streams = self._db.execute(
            "SELECT session_id, MAX(counted_from IS NOT NULL) AS counted, "  # noqa: S608
            "MAX(counted_from IS NULL OR counted_from > 0) AS partial FROM streams "
            f"WHERE session_id IN ({marks}) GROUP BY session_id",
            session_ids,
        ).fetchall()
        counted = {row["session_id"]: bool(row["partial"]) for row in streams if row["counted"]}
        if not counted:
            return {}
        ids = list(counted)
        marks = _placeholders(ids)
        prompt = "(input + cache_read + cache_write)"
        overs = ", ".join(
            f"{prompt} > {threshold} AS over_{threshold}"
            for threshold in claude_prices.LONG_CONTEXT_THRESHOLDS
        )
        over_names = [f"over_{t}" for t in claude_prices.LONG_CONTEXT_THRESHOLDS]
        group = ", ".join(["session_id", "model", *over_names])
        rows = self._db.execute(
            f"SELECT session_id, model, {overs}{', ' if overs else ''}"  # noqa: S608
            "SUM(input) AS input, SUM(output) AS output, SUM(cache_read) AS cache_read, "
            "SUM(cache_write) AS cache_write, SUM(cache_write_1h) AS cache_write_1h "
            f"FROM session_usage WHERE session_id IN ({marks}) GROUP BY {group}",
            ids,
        ).fetchall()
        edits = {
            row["session_id"]: (row["added"] or 0, row["removed"] or 0)
            for row in self._db.execute(
                "SELECT session_id, SUM(added) AS added, SUM(removed) AS removed "  # noqa: S608
                f"FROM session_edits WHERE session_id IN ({marks}) GROUP BY session_id",
                ids,
            )
        }
        # Per session, per model: all its tokens, and those over each threshold.
        by_model: dict[str, dict[str | None, tuple[claude_prices.Tokens, dict]]] = {}
        for row in rows:
            tokens = claude_prices.Tokens(*(row[name] or 0 for name in TOKEN_FIELDS))
            total, over = by_model.setdefault(row["session_id"], {}).setdefault(
                row["model"], (claude_prices.Tokens(), {})
            )
            total.add(tokens)
            for threshold, name in zip(
                claude_prices.LONG_CONTEXT_THRESHOLDS, over_names, strict=True
            ):
                if row[name]:
                    over.setdefault(threshold, claude_prices.Tokens()).add(tokens)
        quota = self._quota_of(counted)
        context = self._context_of(ids)
        found = {}
        for session_id, partial in counted.items():
            total = claude_prices.Tokens()
            cost, unpriced, models = 0.0, False, []
            for model, (tokens, over) in by_model.get(session_id, {}).items():
                total.add(tokens)
                if model and model not in models:
                    models.append(model)
                price = claude_prices.estimate(model, tokens, over)
                if price is None:
                    unpriced = unpriced or any(_token_values(tokens))
                else:
                    cost += price
            added, removed = edits.get(session_id, (0, 0))
            found[session_id] = {
                "input_tokens": total.input,
                "output_tokens": total.output,
                "cache_read_tokens": total.cache_read,
                "cache_write_tokens": total.cache_write,
                "cost_usd": round(cost, 4) if cost or not unpriced else None,
                "estimated": True,
                "unpriced": unpriced,
                "partial": partial,
                "models": sorted(models),
                "lines_added": added,
                "lines_removed": removed,
                "quota": quota.get(session_id),
                "context": context.get(session_id),
            }
        return found

    def _context_of(self, ids: list[str]) -> dict[str, dict[str, Any]]:
        """Each session's context window as its last response left it (API §8.3
        ``usage.context``): the prompt that response read, and the window it counts against.
        Claude Code's sessions only: the other agents' windows depend on the model, and no
        uploader says them."""
        rows = self._db.execute(
            "SELECT session_id, model, input + cache_read + cache_write AS used FROM ("  # noqa: S608
            "SELECT *, ROW_NUMBER() OVER (PARTITION BY session_id "
            "ORDER BY COALESCE(at, '') DESC, line DESC) AS n FROM session_usage "
            f"WHERE session_id IN (SELECT id FROM sessions WHERE id IN ({_placeholders(ids)}) "
            "AND COALESCE(agent, 'claude') = 'claude')) WHERE n = 1",
            ids,
        ).fetchall()
        return {
            row["session_id"]: {
                "tokens": row["used"],
                "window": _context_window(row["used"]),
            }
            for row in rows
            if row["used"]
        }

    def _quota_of(self, counted: dict[str, bool]) -> dict[str, dict[str, Any]]:
        """Each session's estimated share of the plan's windows (API §8.3 ``usage.quota``):
        claude_quota splits each rise of a window between two readings across the responses
        written in between, by price-weighted tokens. ``counted``: session id to whether its
        counts are partial."""
        db = self._db
        ids = list(counted)
        # Claude Code's sessions only: another agent may answer with a Claude model (Copilot,
        # OpenCode), which its own plan or key pays.
        columns = (
            "u.session_id, u.stream, u.key, s.machine, u.at, u.model, u.input, u.output, "
            "u.cache_read, "
            "u.cache_write, u.cache_write_1h FROM session_usage u "
            # The windows are the Claude plan's: another agent's responses never moved them.
            "JOIN sessions s ON s.id = u.session_id AND COALESCE(s.agent, 'claude') = 'claude'"
        )
        own = [
            response
            for row in db.execute(
                f"SELECT {columns} WHERE u.session_id IN ({_placeholders(ids)})",  # noqa: S608
                ids,
            )
            if (response := _response(row)) is not None
        ]
        dated = [r for r in own if r.at is not None]
        if not dated:
            return {}
        reach = claude_quota.LONGEST_WINDOW + claude_quota.SAME_PERIOD
        start = iso(min(r.at for r in dated) - reach)
        end = iso(max(r.at for r in dated) + reach)
        points = [
            claude_quota.Point(
                row["machine"],
                row["window"],
                datetime.fromisoformat(row["resets_at"]),
                float(row["used"]),
                datetime.fromisoformat(row["observed_at"]),
            )
            for row in db.execute(
                "SELECT machine, window, resets_at, used, observed_at FROM limit_points "
                "WHERE observed_at BETWEEN ? AND ?",
                (start, end),
            )
        ]
        since = {
            row["machine"]: datetime.fromisoformat(row["since"])
            for row in db.execute("SELECT machine, since FROM machine_limits")
            if row["since"]
        }
        timeline = claude_quota.intervals(points, since)
        spans = claude_quota.covering(timeline, dated)
        others: list[claude_quota.Response] = []
        for chunk in (spans[i : i + 100] for i in range(0, len(spans), 100)):
            where = " OR ".join("(u.at > ? AND u.at <= ?)" for _ in chunk)
            bounds = [iso(moment) for span in chunk for moment in span]
            others.extend(
                response
                for row in db.execute(f"SELECT {columns} WHERE {where}", bounds)  # noqa: S608
                if (response := _response(row)) is not None
            )
        return claude_quota.shares(timeline, others, own, partial=counted)

    def _fold(self, session_id: str, stream: str, start_line: int) -> None:
        """Numbers the stream's folded view from ``start_line`` on: consecutive tool calls
        share one index, a tool result has none. Lines only append, so earlier indexes
        never move."""
        db = self._db
        before = db.execute(
            "SELECT idx, kind FROM messages WHERE session_id = ? AND stream = ? "
            "AND line < ? AND role != 'tool' ORDER BY line DESC LIMIT 1",
            (session_id, stream, start_line),
        ).fetchone()
        index = before["idx"] if before else -1
        in_tools = bool(before) and before["kind"] == "tool"
        rows = db.execute(
            "SELECT id, idx, kind FROM messages WHERE session_id = ? AND stream = ? "
            "AND line >= ? AND role != 'tool' ORDER BY line",
            (session_id, stream, start_line),
        ).fetchall()
        changes = []
        for row in rows:
            tool = row["kind"] == "tool"
            if not (tool and in_tools):
                index += 1
            in_tools = tool
            if row["idx"] != index:
                changes.append((index, row["id"]))
        db.executemany("UPDATE messages SET idx = ? WHERE id = ?", changes)

    def _refresh(self, session_id: str, stamp: str) -> None:
        """The session's counts, times and prompts, recomputed from its stored lines."""
        db = self._db
        times = db.execute(
            "SELECT MIN(ts) AS first, MAX(ts) AS last FROM messages WHERE session_id = ?",
            (session_id,),
        ).fetchone()
        main = db.execute(
            "SELECT COALESCE(MAX(idx) + 1, 0) AS folded, "
            "SUM(kind = 'prompt') AS prompts FROM messages "
            "WHERE session_id = ? AND stream = 'main'",
            (session_id,),
        ).fetchone()
        agents = db.execute(
            "SELECT COUNT(*) AS n FROM streams WHERE session_id = ? AND stream != 'main'",
            (session_id,),
        ).fetchone()["n"]
        prompt_rows = "SELECT text FROM messages WHERE session_id = ? AND stream = 'main' "
        first = db.execute(
            prompt_rows + "AND kind IN ('prompt', 'command', 'shell') AND text != '' "
            "ORDER BY kind != 'prompt', line LIMIT 1",
            (session_id,),
        ).fetchone()
        last = db.execute(
            prompt_rows + "AND kind = 'prompt' AND text != '' ORDER BY line DESC LIMIT 1",
            (session_id,),
        ).fetchone()
        current = db.execute(
            "SELECT started_at, last_at, custom_title, ai_title, agent_title, hub_title, "
            "start_title, source FROM sessions WHERE id = ?",
            (session_id,),
        ).fetchone()
        first_prompt = clean_line(first["text"], TITLE_LIMIT) if first else None
        db.execute(
            "UPDATE sessions SET started_at = ?, last_at = ?, messages = ?, prompts = ?, "
            "agents = ?, first_prompt = ?, last_prompt = ?, ingested_at = ? WHERE id = ?",
            (
                times["first"] or current["started_at"],
                times["last"] or current["last_at"],
                main["folded"],
                main["prompts"] or 0,
                agents,
                first_prompt,
                clean_line(last["text"], LAST_PROMPT_LIMIT) if last else None,
                stamp,
                session_id,
            ),
        )
        db.execute("DELETE FROM titles_fts WHERE session_id = ?", (session_id,))
        title = _title({**dict(current), "first_prompt": first_prompt})[0]
        if title:
            db.execute(
                "INSERT INTO titles_fts (session_id, title) VALUES (?, ?)", (session_id, title)
            )

    # --- Open sessions (PUT /sessions/open) ------------------------------------------

    def set_open(
        self, machine: str, session_ids: list[str], states: dict[str, str] | None = None
    ) -> list[str]:
        """Replaces the computer's open sessions and, when ``states`` is given, where its
        sessions stand; without it, the states reported before are kept."""
        stamp = iso(self.now())
        with self._lock, self._db:
            self._db.execute("DELETE FROM open_sessions WHERE machine = ?", (machine,))
            self._db.executemany(
                "INSERT INTO open_sessions (machine, session_id, opened_at) VALUES (?, ?, ?)",
                [(machine, session_id, stamp) for session_id in session_ids],
            )
            if states is not None:
                self._db.execute("DELETE FROM session_states WHERE machine = ?", (machine,))
                self._db.executemany(
                    "INSERT INTO session_states (machine, session_id, state, reported_at) "
                    "VALUES (?, ?, ?, ?)",
                    [(machine, sid, state, stamp) for sid, state in states.items()],
                )
        return session_ids

    def _states(self) -> dict[str, str]:
        """The state each session's own computer reported lately."""
        rows = self._db.execute(
            "SELECT t.session_id, t.state FROM session_states t JOIN sessions s "
            "ON s.id = t.session_id AND s.machine = t.machine WHERE t.reported_at >= ?",
            (iso(self.now() - STATE_LIFETIME),),
        ).fetchall()
        return {row["session_id"]: row["state"] for row in rows}

    def _live(self, session_ids: list[str] | None = None) -> dict[str, dict[str, Any]]:
        """The live state each session's own computer reported, while it still says
        something (``LIVE_LIFETIMES``); all of them, or those of ``session_ids``."""
        now = self.now()
        where, params = "", []
        if session_ids is not None:
            if not session_ids:
                return {}
            where = f" AND l.session_id IN ({_placeholders(session_ids)})"
            params = list(session_ids)
        rows = self._db.execute(
            "SELECT l.session_id, l.machine, l.state, l.reason, l.tool, l.repo, l.at, l.since "  # noqa: S608
            "FROM session_live l LEFT JOIN sessions s ON s.id = l.session_id "
            f"WHERE (s.id IS NULL OR s.machine = l.machine){where}",
            params,
        ).fetchall()
        found = {}
        for row in rows:
            lifetime = LIVE_LIFETIMES.get(row["state"])
            try:
                at = datetime.fromisoformat(row["at"])
            except ValueError:
                continue
            if lifetime is None or at < now - lifetime:
                continue
            found[row["session_id"]] = {
                "state": row["state"],
                "reason": row["reason"],
                "tool": row["tool"],
                "at": row["at"],
                "since": row["since"],
                "machine": row["machine"],
                "repo": row["repo"],
            }
        return found

    def live_of(self, session_ids: list[str] | None = None) -> dict[str, dict[str, Any]]:
        """``_live`` under the lock (hub_session_live.py: the "Needs you" rows, the push)."""
        with self._lock:
            return self._live(session_ids)

    def _open_ids(self) -> set[str]:
        cutoff = iso(self.now() - OPEN_LIFETIME)
        with self._db:
            if self.upkeep is not None:
                self.upkeep()
            self._db.execute(
                "DELETE FROM open_sessions WHERE opened_at < ? AND NOT EXISTS ("
                "SELECT 1 FROM sessions WHERE sessions.id = open_sessions.session_id "
                "AND sessions.ingested_at >= ?)",
                (cutoff, cutoff),
            )
        rows = self._db.execute(
            "SELECT DISTINCT o.session_id FROM open_sessions o JOIN sessions s "
            "ON s.id = o.session_id AND s.machine = o.machine"
        ).fetchall()
        # Driven from the app: a message waiting or running, or a run ended lately.
        driven = self._db.execute(
            "SELECT DISTINCT c.session_id FROM remote_commands c JOIN sessions s "
            "ON s.id = c.session_id AND s.machine = c.machine "
            "WHERE c.state IN ('queued', 'running') "
            "OR (c.state IN ('done', 'failed') AND c.finished_at >= ?)",
            (cutoff,),
        ).fetchall()
        return {row["session_id"] for row in rows} | {row["session_id"] for row in driven}

    def driven_from_app(self, session_id: str) -> bool:
        """Whether a message from the app ever went to this session (hub_sessions_remote)."""
        row = self._db.execute(
            "SELECT 1 FROM remote_commands WHERE session_id = ? AND state != 'canceled' LIMIT 1",
            (session_id,),
        ).fetchone()
        return row is not None

    # --- What the remote queue shares (hub_sessions_remote.py) -------------------------

    @property
    def db(self) -> sqlite3.Connection:
        return self._db

    @property
    def lock(self) -> threading.Lock:
        return self._lock

    # --- Reads (API §8.3) --------------------------------------------------------------

    def uploads(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._db.execute(
                "SELECT machine, last_upload_at FROM uploads ORDER BY last_upload_at DESC"
            ).fetchall()
        return [dict(row) for row in rows]

    def summaries(
        self,
        filters: Filters,
        limit: int,
        after: tuple[str, str] | None = None,
        pinned_first: bool = False,
    ) -> tuple[list[dict[str, Any]], tuple[str, str] | None]:
        """Newest ``last_at`` first; the second value is where the next page starts. With
        ``pinned_first`` (the app's list), the first page opens with the pinned sessions
        (newest pin first) and no page repeats them."""
        where, params = filters.sql()
        if after is not None:
            where += " AND (s.last_at < ? OR (s.last_at = ? AND s.id < ?))"
            params += [after[0], after[0], after[1]]
        with self._lock:
            open_ids = self._open_ids()
            states = self._states()
            pinned = (
                self._db.execute(
                    f"SELECT {_SUMMARY_COLUMNS} FROM sessions s "  # noqa: S608
                    f"WHERE {filters.sql()[0]} AND s.pinned_at IS NOT NULL "
                    "ORDER BY s.pinned_at DESC, s.id DESC",
                    filters.sql()[1],
                ).fetchall()
                if pinned_first and after is None
                else []
            )
            rows = self._db.execute(
                f"SELECT {_SUMMARY_COLUMNS} FROM sessions s "  # noqa: S608
                f"WHERE {where}{' AND s.pinned_at IS NULL' if pinned_first else ''} "
                "ORDER BY s.last_at DESC, s.id DESC LIMIT ?",
                (*params, limit + 1),
            ).fetchall()
            shown = [*pinned, *rows[:limit]]
            usage = self._usage_of([row["id"] for row in shown])
            live = self._live([row["id"] for row in shown])
            replies = self._last_replies([row["id"] for row in shown])
            space = self.space()
            page = [_summary(row, open_ids, states, space, usage, live, replies) for row in shown]
            self._agents_working({summary["id"]: summary for summary in page})
        more = len(rows) > limit and page
        return page, ((page[-1]["last_at"], page[-1]["id"]) if more else None)

    def _summaries_of(self, session_ids: list[str]) -> dict[str, dict[str, Any]]:
        if not session_ids:
            return {}
        open_ids = self._open_ids()
        states = self._states()
        rows = self._db.execute(
            f"SELECT {_SUMMARY_COLUMNS} FROM sessions s "  # noqa: S608
            f"WHERE s.id IN ({_placeholders(session_ids)})",
            session_ids,
        ).fetchall()
        usage = self._usage_of([row["id"] for row in rows])
        live = self._live([row["id"] for row in rows])
        replies = self._last_replies([row["id"] for row in rows])
        space = self.space()
        summaries = {
            row["id"]: _summary(row, open_ids, states, space, usage, live, replies) for row in rows
        }
        self._agents_working(summaries)
        return summaries

    def _last_replies(self, session_ids: list[str]) -> dict[str, str]:
        """The start of each session's latest reply of Claude (API §8.3 ``last_reply``): the
        stored text is already redacted; folded to one line and cut."""
        replies = {}
        for session_id in session_ids:
            row = self._db.execute(
                "SELECT text FROM messages WHERE session_id = ? AND stream = 'main' "
                "AND role = 'assistant' AND kind = 'text' AND text != '' "
                "ORDER BY idx DESC, line DESC LIMIT 1",
                (session_id,),
            ).fetchone()
            line = clean_line(row["text"], LAST_REPLY_LIMIT) if row else ""
            if line:
                replies[session_id] = line
        return replies

    # --- What the user keeps about a session (API §8.3, feature ``sessions_manage``) ----

    def manage(self, session_id: str, changes: dict[str, Any]) -> bool:
        """Applies the checked changes of ``PATCH /sessions/{id}``: ``title`` (a rename, None
        takes it back), ``pinned``, ``archived``, ``note`` and ``done_means``. False for a
        session the hub does not hold."""
        stamp = iso(self.now())
        with self._lock, self._db:
            row = self._db.execute("SELECT 1 FROM sessions WHERE id = ?", (session_id,)).fetchone()
            if row is None:
                return False
            sets: list[str] = []
            values: list[Any] = []
            if "title" in changes:
                sets.append("hub_title = ?")
                values.append(changes["title"])
            if "pinned" in changes:
                sets.append("pinned_at = ?")
                values.append(stamp if changes["pinned"] else None)
            if "archived" in changes:
                sets.append("archived_at = ?")
                values.append(stamp if changes["archived"] else None)
            for key in ("note", "done_means"):
                if key in changes:
                    sets.append(f"{key} = ?")
                    values.append(changes[key])
            if sets:
                self._db.execute(
                    f"UPDATE sessions SET {', '.join(sets)} WHERE id = ?",  # noqa: S608
                    (*values, session_id),
                )
            if "title" in changes:
                self._reindex_title(session_id)
        return True

    def set_status(
        self, machine: str, session_id: str, line: str | None, phase: str | None, clear: bool
    ) -> bool:
        """A session's own line and phase, as its computer's uploader reports them; a field
        left out stays. False for a session of another computer or that the hub does not
        hold (the two read alike, so an id is never confirmed)."""
        stamp = iso(self.now())
        with self._lock, self._db:
            row = self._db.execute(
                "SELECT machine FROM sessions WHERE id = ?", (session_id,)
            ).fetchone()
            if row is None or row["machine"] != machine:
                return False
            if clear:
                self._db.execute(
                    "UPDATE sessions SET status_line = NULL, phase = NULL, status_at = NULL "
                    "WHERE id = ?",
                    (session_id,),
                )
                return True
            if line is not None:
                self._db.execute(
                    "UPDATE sessions SET status_line = ?, status_at = ? WHERE id = ?",
                    (line or None, stamp, session_id),
                )
            if phase is not None:
                self._db.execute(
                    "UPDATE sessions SET phase = ?, status_at = ? WHERE id = ?",
                    (phase, stamp, session_id),
                )
        return True

    def _reindex_title(self, session_id: str) -> None:
        current = self._db.execute(
            "SELECT custom_title, ai_title, agent_title, first_prompt, hub_title, start_title, "
            "source FROM sessions WHERE id = ?",
            (session_id,),
        ).fetchone()
        self._db.execute("DELETE FROM titles_fts WHERE session_id = ?", (session_id,))
        title = _title(current)[0]
        if title:
            self._db.execute(
                "INSERT INTO titles_fts (session_id, title) VALUES (?, ?)", (session_id, title)
            )

    def delete(self, session_id: str) -> bool:
        """Forgets the session on the hub only: its transcript stays on its computer, and the
        id is remembered so the uploader's next batches do not bring it back."""
        stamp = iso(self.now())
        with self._lock, self._db:
            row = self._db.execute(
                "SELECT machine FROM sessions WHERE id = ?", (session_id,)
            ).fetchone()
            if row is None:
                # One deleted already answers as done.
                return (
                    self._db.execute(
                        "SELECT 1 FROM deleted_sessions WHERE id = ?", (session_id,)
                    ).fetchone()
                    is not None
                )
            db = self._db
            db.execute(
                "INSERT OR REPLACE INTO deleted_sessions (id, machine, deleted_at) "
                "VALUES (?, ?, ?)",
                (session_id, row["machine"], stamp),
            )
            db.execute(
                "DELETE FROM remote_attachments WHERE command_id IN "
                "(SELECT id FROM remote_commands WHERE session_id = ?)",
                (session_id,),
            )
            for table in _SESSION_TABLES:
                db.execute(f"DELETE FROM {table} WHERE session_id = ?", (session_id,))  # noqa: S608
            db.execute("DELETE FROM sessions WHERE id = ?", (session_id,))
        return True

    def renames_for(self, machine: str, limit: int = 20) -> list[dict[str, str]]:
        """The renames a computer's runner has yet to write into its agent's own title: a
        title kept on the hub that differs from the one last sent (Claude Code only). Called
        under the store's lock, from the runner's poll."""
        rows = self._db.execute(
            "SELECT id, hub_title FROM sessions WHERE machine = ? AND hub_title IS NOT NULL "
            "AND COALESCE(agent, 'claude') = 'claude' "
            "AND hub_title != COALESCE(agent_synced_title, '') ORDER BY id LIMIT ?",
            (machine, limit),
        ).fetchall()
        return [{"session_id": row["id"], "title": row["hub_title"]} for row in rows]

    def renamed(self, machine: str, titles: dict[str, str]) -> None:
        """A runner says it wrote these titles; each counts only while it is still the
        hub's title, so a rename made meanwhile is sent again. Called under the lock."""
        for session_id, title in titles.items():
            self._db.execute(
                "UPDATE sessions SET agent_synced_title = ? "
                "WHERE id = ? AND machine = ? AND hub_title = ?",
                (title, session_id, machine, title),
            )

    # --- What links sessions and pull requests (hub_session_prs.py) --------------------

    def summaries_of(self, session_ids: list[str]) -> dict[str, dict[str, Any]]:
        """The summaries of these sessions, by id; an unknown one is left out."""
        with self._lock:
            return self._summaries_of(session_ids)

    def branches_of(self, session_ids: list[str]) -> dict[str, list[str]]:
        """The branches each session was on, latest last."""
        if not session_ids:
            return {}
        with self._lock:
            rows = self._db.execute(
                "SELECT session_id, branch FROM session_branches "  # noqa: S608
                f"WHERE session_id IN ({_placeholders(session_ids)}) ORDER BY session_id, ord",
                session_ids,
            ).fetchall()
        found: dict[str, list[str]] = {}
        for row in rows:
            found.setdefault(row["session_id"], []).append(row["branch"])
        return found

    def pr_folders(self) -> dict[str, set[str]]:
        """For each ``owner/name`` a session linked a pull request of, the folders (case
        folded) those sessions worked in: a clone under another name is still that repo."""
        with self._lock:
            rows = self._db.execute(
                "SELECT repo, prs FROM sessions WHERE repo IS NOT NULL AND prs != '[]'"
            ).fetchall()
        folders: dict[str, set[str]] = {}
        for row in rows:
            for pr in json.loads(row["prs"]):
                name = pr.get("repo") if isinstance(pr, dict) else None
                if isinstance(name, str) and name:
                    folders.setdefault(name.casefold(), set()).add(row["repo"].casefold())
        return folders

    def set_pr_link(self, session_id: str, repo: str, number: int, linked: bool) -> bool:
        """Links the pull request to the session by hand, or unlinks it (``linked`` false);
        what was said last stands. False for a session the hub does not hold."""
        with self._lock, self._db:
            if self._db.execute("SELECT 1 FROM sessions WHERE id = ?", (session_id,)).fetchone():
                self._db.execute(
                    "INSERT INTO session_pr_links (session_id, repo, name, number, linked, at) "
                    "VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT (session_id, repo, number) "
                    "DO UPDATE SET linked = excluded.linked, at = excluded.at, "
                    "name = excluded.name",
                    (session_id, repo.casefold(), repo, number, int(linked), iso(self.now())),
                )
                return True
        return False

    def pr_links_of(self, session_ids: list[str]) -> dict[str, list[tuple[str, int, bool]]]:
        """What was linked or unlinked by hand for each session: ``(repo, number, linked)``,
        the earliest first."""
        if not session_ids:
            return {}
        with self._lock:
            rows = self._db.execute(
                "SELECT session_id, name, number, linked FROM session_pr_links "  # noqa: S608
                f"WHERE session_id IN ({_placeholders(session_ids)}) ORDER BY at, rowid",
                session_ids,
            ).fetchall()
        found: dict[str, list[tuple[str, int, bool]]] = {}
        for row in rows:
            found.setdefault(row["session_id"], []).append(
                (row["name"], row["number"], bool(row["linked"]))
            )
        return found

    def linking(
        self, numbers: Iterable[int], branches: Iterable[str]
    ) -> list[tuple[dict[str, Any], list[str]]]:
        """The sessions that may work on one of these pull requests: those that linked a PR
        of one of these numbers (or were given one by hand), and those that were on one of
        these branches; each with its summary and its branches."""
        numbers, branches = sorted(set(numbers)), sorted(set(branches))
        clauses, params = [], []
        if numbers:
            clauses.append(
                "EXISTS (SELECT 1 FROM json_each(s.prs) j "  # noqa: S608
                f"WHERE json_extract(j.value, '$.number') IN ({_placeholders(numbers)}))"
            )
            params += numbers
            clauses.append(
                "s.id IN (SELECT session_id FROM session_pr_links "  # noqa: S608
                f"WHERE linked = 1 AND number IN ({_placeholders(numbers)}))"
            )
            params += numbers
        if branches:
            clauses.append(
                "s.id IN (SELECT session_id FROM session_branches "  # noqa: S608
                f"WHERE branch IN ({_placeholders(branches)}))"
            )
            params += branches
        if not clauses:
            return []
        with self._lock:
            open_ids = self._open_ids()
            states = self._states()
            rows = self._db.execute(
                f"SELECT {_SUMMARY_COLUMNS} FROM sessions s WHERE {' OR '.join(clauses)} "  # noqa: S608
                "ORDER BY s.last_at DESC, s.id DESC",
                params,
            ).fetchall()
            live = self._live([row["id"] for row in rows])
        space = self.space()
        summaries = [_summary(row, open_ids, states, space, live=live) for row in rows]
        on = self.branches_of([summary["id"] for summary in summaries])
        return [(summary, on.get(summary["id"], [])) for summary in summaries]

    def worked_in(self, limit: int = 200) -> list[tuple[str, list[str]]]:
        """The working folders of the latest sessions, each with the ``owner/name`` repos of
        the pull requests it opened: how a folder maps to its repos."""
        with self._lock:
            rows = self._db.execute(
                "SELECT cwd, prs FROM sessions WHERE cwd IS NOT NULL ORDER BY last_at DESC LIMIT ?",
                (limit,),
            ).fetchall()
        found = []
        for row in rows:
            prs = json.loads(row["prs"])
            repos = [
                p["repo"] for p in prs if isinstance(p, dict) and isinstance(p.get("repo"), str)
            ]
            found.append((row["cwd"], repos))
        return found

    def facets(self, zone: ZoneInfo) -> dict[str, Any]:
        with self._lock:
            repos = self._db.execute(
                "SELECT repo, COUNT(*) AS n FROM sessions WHERE repo IS NOT NULL "
                "GROUP BY repo ORDER BY n DESC, repo"
            ).fetchall()
            machines = self._db.execute(
                "SELECT DISTINCT machine FROM sessions ORDER BY machine"
            ).fetchall()
            totals = self._db.execute(
                "SELECT COUNT(*) AS n, MIN(started_at) AS since FROM sessions"
            ).fetchone()
        return {
            "repos": [{"repo": row["repo"], "sessions": row["n"]} for row in repos],
            "machines": [row["machine"] for row in machines],
            "indexed_since": _local_day(totals["since"], zone),
            "sessions": totals["n"],
        }

    def detail(self, session_id: str) -> dict[str, Any] | None:
        with self._lock:
            summary = self._summaries_of([session_id]).get(session_id)
            if summary is None:
                return None
            prompts = self._db.execute(
                "SELECT idx, ts, text FROM messages WHERE session_id = ? AND stream = 'main' "
                "AND kind = 'prompt' ORDER BY line",
                (session_id,),
            ).fetchall()
            agents = self._agents_of(session_id, _is_live(summary))
            plan = self._db.execute(
                "SELECT plan, note FROM sessions WHERE id = ?", (session_id,)
            ).fetchone()
        return {
            "session": summary,
            "note": (plan["note"] or "") if plan else "",
            "plan": shown_plan(stored_plan(plan["plan"] if plan else None)),
            "outline": [
                {
                    "index": row["idx"],
                    "ts": row["ts"],
                    "text": clean_line(row["text"] or "", OUTLINE_LIMIT),
                }
                for row in prompts
            ],
            "agents": agents,
        }

    def _agents_of(self, session_id: str, live: bool) -> list[dict[str, Any]]:
        """The session's sub-agents, in the order they were launched (API §8.3 ``agents``).

        A sub-agent's state is read from the tool call that launched it: no result yet is
        ``working`` while the session itself is live and ``stopped`` once it is not, a result
        is ``done`` or ``failed``. ``parent`` is the sub-agent whose stream holds that call,
        None when the session's own stream does."""
        streams = self._db.execute(
            "SELECT st.stream, st.agent_type, st.agent_description, st.tool_use_id, "
            "(SELECT COALESCE(MAX(m.idx) + 1, 0) FROM messages m "
            " WHERE m.session_id = st.session_id AND m.stream = st.stream) AS folded, "
            "(SELECT MIN(m.ts) FROM messages m "
            " WHERE m.session_id = st.session_id AND m.stream = st.stream) AS started, "
            "(SELECT MAX(m.ts) FROM messages m "
            " WHERE m.session_id = st.session_id AND m.stream = st.stream) AS last "
            "FROM streams st WHERE st.session_id = ? AND st.stream != 'main' ORDER BY st.stream",
            (session_id,),
        ).fetchall()
        names = ["main", *(row["stream"] for row in streams)]
        agents = []
        for row in streams:
            launch = self._launch_of(session_id, row["tool_use_id"], names)
            latest = self._db.execute(
                "SELECT tool_name, tool_label FROM messages WHERE session_id = ? AND stream = ? "
                "AND kind = 'tool' ORDER BY line DESC LIMIT 1",
                (session_id, row["stream"]),
            ).fetchone()
            in_main = launch is not None and launch["stream"] == "main"
            agents.append(
                {
                    "stream": row["stream"],
                    "type": row["agent_type"],
                    "description": row["agent_description"],
                    "launched_at_index": launch["idx"] if in_main else None,
                    "messages": row["folded"],
                    "state": _agent_state(launch, live),
                    "parent": None if launch is None or in_main else launch["stream"],
                    "started_at": row["started"],
                    "last_at": row["last"],
                    "activity": _activity(latest),
                }
            )
        agents.sort(
            key=lambda agent: (
                agent["launched_at_index"] is None,
                agent["launched_at_index"] or 0,
                agent["started_at"] or "",
                agent["stream"],
            )
        )
        return agents

    def _launch_of(
        self, session_id: str, tool_use_id: str | None, streams: list[str]
    ) -> sqlite3.Row | None:
        """The tool call that launched a sub-agent: in the session's stream, else in another
        sub-agent's. One indexed read per stream, the session's first."""
        if not tool_use_id:
            return None
        for stream in streams:
            row = self._db.execute(
                "SELECT stream, idx, ok FROM messages WHERE session_id = ? AND stream = ? "
                "AND tool_id = ? LIMIT 1",
                (session_id, stream, tool_use_id),
            ).fetchone()
            if row is not None:
                return row
        return None

    def _agents_working(self, summaries: dict[str, dict[str, Any]]) -> None:
        """Sets ``agents_working`` on each summary: the sub-agents whose launching call has no
        result yet, counted only while the session is live (API §8.3)."""
        for session_id, summary in summaries.items():
            working = 0
            if summary["agents"] and _is_live(summary):
                working = self._db.execute(
                    "SELECT COUNT(*) AS n FROM streams st WHERE st.session_id = ? "
                    "AND st.stream != 'main' AND st.tool_use_id IS NOT NULL AND EXISTS ("
                    "SELECT 1 FROM messages m WHERE m.session_id = st.session_id "
                    "AND m.stream = 'main' AND m.tool_id = st.tool_use_id AND m.ok IS NULL)",
                    (session_id,),
                ).fetchone()["n"]
            summary["agents_working"] = working

    def messages(
        self,
        session_id: str,
        stream: str,
        anchor: tuple[str, int] | None,
        limit: int,
    ) -> dict[str, Any] | None:
        """A page of the stream's folded view: after, before or around an index."""
        with self._lock:
            known = self._db.execute(
                "SELECT 1 FROM sessions WHERE id = ? AND (? = 'main' OR EXISTS ("
                "SELECT 1 FROM streams WHERE session_id = ? AND stream = ?))",
                (session_id, stream, session_id, stream),
            ).fetchone()
            if known is None:
                return None
            total = self._db.execute(
                "SELECT COALESCE(MAX(idx) + 1, 0) AS n FROM messages "
                "WHERE session_id = ? AND stream = ?",
                (session_id, stream),
            ).fetchone()["n"]
            low, high = _window(anchor, limit)
            rows = self._db.execute(
                "SELECT idx, ts, role, kind, text, origin, images, tool_id, tool_name, "
                "tool_label, ok, duration_ms, uuid FROM messages WHERE session_id = ? "
                "AND stream = ? AND idx BETWEEN ? AND ? AND NOT (? = 'main' AND EXISTS ("
                "SELECT 1 FROM session_rewinds r WHERE r.session_id = messages.session_id "
                "AND messages.line BETWEEN r.from_line AND r.to_line)) ORDER BY line",
                (session_id, stream, low, high, stream),
            ).fetchall()
            tool_ids = [row["tool_id"] for row in rows if row["kind"] == "tool" and row["tool_id"]]
            launched = self._launched(session_id, tool_ids)
        folded = _folded(rows, launched)
        return {
            "messages": folded,
            "first_index": folded[0]["index"] if folded else None,
            "last_index": folded[-1]["index"] if folded else None,
            "total": total,
        }

    def _launched(self, session_id: str, tool_ids: list[str]) -> dict[str, dict[str, Any]]:
        if not tool_ids:
            return {}
        sql = (
            "SELECT stream, agent_type, agent_description, tool_use_id FROM streams "  # noqa: S608
            f"WHERE session_id = ? AND tool_use_id IN ({_placeholders(tool_ids)})"
        )
        rows = self._db.execute(sql, (session_id, *tool_ids)).fetchall()
        return {
            row["tool_use_id"]: {
                "stream": row["stream"],
                "type": row["agent_type"],
                "description": row["agent_description"],
            }
            for row in rows
        }

    def search(
        self, q: str, scope: str, filters: Filters, limit: int, offset: int
    ) -> dict[str, Any]:
        """Sessions ordered by their best hit (bm25), then recency; each with at most
        three hits, best first, shown in transcript order."""
        query = match_query(q)
        where, params = filters.sql()
        message_where, message_params = where, list(params)
        if filters.start is not None:
            message_where += " AND m.ts >= ?"
            message_params.append(filters.start)
        if filters.end is not None:
            message_where += " AND m.ts < ?"
            message_params.append(filters.end)
        by_messages = (
            "SELECT m.session_id AS id, s.last_at, MIN(messages_fts.rank) AS best, "  # noqa: S608
            "COUNT(*) AS hits FROM messages_fts JOIN messages m ON m.id = messages_fts.rowid "
            "JOIN sessions s ON s.id = m.session_id "
            f"WHERE messages_fts MATCH ? AND m.idx IS NOT NULL AND {message_where} "
            "GROUP BY m.session_id"
        )
        by_titles = (
            "SELECT s.id, s.last_at, MIN(titles_fts.rank) AS best FROM titles_fts "  # noqa: S608
            "JOIN sessions s ON s.id = titles_fts.session_id "
            f"WHERE titles_fts MATCH ? AND {where} GROUP BY s.id"
        )
        ranked: dict[str, list[Any]] = {}
        with self._lock:
            if scope in ("all", "messages"):
                for row in self._db.execute(by_messages, (query, *message_params)):
                    ranked[row["id"]] = [row["best"], row["hits"], row["last_at"]]
            if scope in ("all", "titles"):
                for row in self._db.execute(by_titles, (query, *params)):
                    score = row["best"] * TITLE_WEIGHT
                    entry = ranked.setdefault(row["id"], [score, 0, row["last_at"]])
                    entry[0] = min(entry[0], score)
            ordered = sorted(ranked, key=lambda sid: ranked[sid][2], reverse=True)
            ordered.sort(key=lambda sid: ranked[sid][0])
            page_ids = ordered[offset : offset + limit]
            summaries = self._summaries_of(page_ids)
            results = []
            for session_id in page_ids:
                hits = []
                if scope in ("all", "messages") and ranked[session_id][1]:
                    hits = self._hits(session_id, query, filters)
                results.append({"session": summaries[session_id], "hits": hits})
        more = offset + limit < len(ordered)
        return {
            "q": q,
            "total_messages": sum(entry[1] for entry in ranked.values()),
            "total_sessions": len(ranked),
            "results": results,
            "next_cursor": _encode_cursor({"offset": offset + limit}) if more else None,
        }

    def _hits(self, session_id: str, query: str, filters: Filters) -> list[dict[str, Any]]:
        extra, params = "", []
        if filters.start is not None:
            extra += " AND m.ts >= ?"
            params.append(filters.start)
        if filters.end is not None:
            extra += " AND m.ts < ?"
            params.append(filters.end)
        sql = (
            "SELECT m.idx, m.stream, m.role, m.ts, m.line, "  # noqa: S608
            "snippet(messages_fts, 0, ?, ?, '…', ?) AS snippet FROM messages_fts "
            "JOIN messages m ON m.id = messages_fts.rowid "
            "WHERE messages_fts MATCH ? AND m.session_id = ? AND m.idx IS NOT NULL"
            f"{extra} ORDER BY messages_fts.rank LIMIT ?"
        )
        values = (_HIT_OPEN, _HIT_CLOSE, SNIPPET_TOKENS, query, session_id, *params)
        rows = self._db.execute(sql, (*values, HITS_PER_SESSION)).fetchall()
        rows = sorted(rows, key=lambda row: (row["stream"] != MAIN, row["stream"], row["line"]))
        return [
            {
                "index": row["idx"],
                "stream": row["stream"],
                "role": row["role"],
                "ts": row["ts"],
                "snippet": _snippet(row["snippet"] or ""),
            }
            for row in rows
        ]


def _window(anchor: tuple[str, int] | None, limit: int) -> tuple[int, int]:
    if anchor is None:
        return 0, limit - 1
    where, index = anchor
    if where == "after":
        return index + 1, index + limit
    if where == "before":
        return max(0, index - limit), index - 1
    low = max(0, index - limit // 2)
    return low, low + limit - 1


def _folded(rows: list[sqlite3.Row], launched: dict[str, dict[str, Any]]) -> list[dict[str, Any]]:
    messages: list[dict[str, Any]] = []
    for row in rows:
        if messages and messages[-1]["index"] == row["idx"] and messages[-1]["kind"] == "tools":
            messages[-1]["tools"].append(_tool(row, launched))
            if messages[-1]["agent"] is None:
                messages[-1]["agent"] = messages[-1]["tools"][-1]["agent"]
            continue
        if row["kind"] == "tool":
            tool = _tool(row, launched)
            messages.append(
                {
                    "index": row["idx"],
                    "ts": row["ts"],
                    "role": "assistant",
                    "kind": "tools",
                    "text": None,
                    "origin": None,
                    "images": 0,
                    "tools": [tool],
                    "agent": tool["agent"],
                    "duration_ms": None,
                }
            )
            continue
        messages.append(
            {
                "index": row["idx"],
                "ts": row["ts"],
                "role": row["role"],
                "kind": row["kind"],
                "text": row["text"],
                "origin": row["origin"],
                "images": row["images"],
                "tools": None,
                "agent": None,
                "duration_ms": row["duration_ms"],
                # A message the user sent, by the id Claude Code gave it (API §8.25): what a
                # rewind or a fork names.
                "uuid": row["uuid"] if row["role"] == "user" and row["kind"] == "prompt" else None,
                # A shell command's output (API §8.4): whether it exited 0.
                "ok": bool(row["ok"])
                if row["kind"] == "shell_output" and row["ok"] is not None
                else None,
            }
        )
    return messages


def _tool(row: sqlite3.Row, launched: dict[str, dict[str, Any]]) -> dict[str, Any]:
    return {
        "name": row["tool_name"],
        "label": row["tool_label"],
        "ok": None if row["ok"] is None else bool(row["ok"]),
        "agent": launched.get(row["tool_id"]) if row["tool_id"] else None,
    }


# --- Routes ------------------------------------------------------------------------------

UploaderDevice = Annotated[Device, Depends(require_device("uploader"))]
AppDevice = Annotated[Device, Depends(require_device("app"))]


def session_store(request: Request) -> SessionStore:
    """The sessions' store; 404 while HUB_SESSIONS is off."""
    store: SessionStore | None = getattr(request.app.state, "hub_sessions", None)
    if store is None:
        raise not_found("Coding sessions are off on this hub (HUB_SESSIONS).")
    return store


def _sources(store: SessionStore) -> dict[str, Any]:
    return {"sessions": {"machines": store.uploads()}}


@router.post("/sessions/ingest")
async def ingest_sessions(request: Request, device: UploaderDevice) -> Response:
    body = await read_json(request, INGEST_LIMIT, INGEST_RAW_LIMIT)
    # Validation redacts every message, off the loop but holding the GIL in slices. A full
    # batch (2000 messages of 16 000 characters) costs about 1 s of CPU for plain prose,
    # 6 to 11 s when every message is a secret's name then blanks (3 to 5 ms each), and up
    # to about 160 s for the costliest shapes tests/test_redaction.py times (`curl -u a:b`
    # repeated, 80 ms a message; a strong name and an open bracket on every line, 75 ms):
    # linear, but a crafted batch is still slow.
    batch = await run_in_threadpool(parse_batch, body, device)
    try:
        done = await run_in_threadpool(session_store(request).ingest, batch)
    except OtherMachine:
        raise invalid("machine", "This session was uploaded by another computer.") from None
    except Gap as gap:
        raise HubError(
            409,
            "gap",
            f"The server holds this stream up to line {gap.expected}: resend from there.",
            extra={"expected_from_line": gap.expected},
        ) from None
    log.info(
        "Hub sessions: %s sent %d lines of %s (%s), up to line %d",
        batch.machine,
        done.stored,
        done.session_id,
        done.stream,
        done.next_line,
    )
    return respond(request, done.as_json())


@router.put("/sessions/open")
async def put_open_sessions(request: Request, device: UploaderDevice) -> Response:
    body = await read_json(request)
    machine = uploader_machine(body, device)
    ids = body.get("open")
    if not isinstance(ids, list) or len(ids) > MAX_OPEN:
        raise invalid("open", f"open is a list of at most {MAX_OPEN} session ids.")
    if not all(isinstance(value, str) and _INGEST_SESSION_ID.fullmatch(value) for value in ids):
        raise invalid("open", "open holds session ids.")
    unique = list(dict.fromkeys(ids))
    states = _reported_states(body.get("states"))
    stored = await run_in_threadpool(session_store(request).set_open, machine, unique, states)
    return respond(request, {"machine": machine, "open": stored})


@router.put("/sessions/{session_id}/progress")
async def put_session_progress(
    session_id: str, request: Request, device: UploaderDevice
) -> Response:
    """A session publishes its own one-line status and phase (§8.20, ``sessions_status``).

    Only its own computer's uploader may: the session must be one of that computer's. The
    words are the agent's, so they are redacted and shown as text, and nothing acts on them.
    Send ``line`` (at most 140 characters, "" takes it back), ``phase`` (todo, in_progress,
    in_review or done) or both; ``{"clear": true}`` takes both back."""
    body = await read_json(request, 16 * 1024)
    machine = uploader_machine(body, device)
    unknown = set(body) - {"machine", "line", "phase", "clear"}
    if unknown:
        raise invalid(sorted(unknown)[0], "Not a field of a session's progress.")
    clear = body.get("clear", False)
    if not isinstance(clear, bool):
        raise invalid("clear", "clear is true or false.")
    line = body.get("line")
    if line is not None and (not isinstance(line, str) or len(line) > MAX_STATUS_LINE * 4):
        raise invalid("line", f"line is one line of at most {MAX_STATUS_LINE} characters.")
    phase = body.get("phase")
    if phase is not None and phase not in PHASES:
        raise invalid("phase", f"phase is one of {', '.join(PHASES)}.")
    if not clear and line is None and phase is None:
        raise invalid("body", "Send line, phase or clear.")
    shown = clean_line(line, MAX_STATUS_LINE) if line else ("" if line == "" else None)
    if line and not shown:
        raise invalid("line", "line is text, or empty to take it back.")
    done = _INGEST_SESSION_ID.fullmatch(session_id) and await run_in_threadpool(
        session_store(request).set_status, machine, session_id, shown, phase, clear
    )
    if not done:
        raise not_found("No such session.")
    summaries = await run_in_threadpool(session_store(request).summaries_of, [session_id])
    found = summaries[session_id]
    return respond(
        request,
        {
            "status_line": found["status_line"],
            "phase": found["phase"],
            "status_at": found["status_at"],
        },
    )


def _reported_states(value: Any) -> dict[str, str] | None:
    """``states`` of PUT /sessions/open: where each session of the computer stands."""
    if value is None:
        return None
    if not isinstance(value, dict) or len(value) > MAX_STATES:
        raise invalid("states", f"states maps at most {MAX_STATES} session ids to a state.")
    for key, state in value.items():
        if not _INGEST_SESSION_ID.fullmatch(key) or state not in SESSION_STATES:
            raise invalid("states", f"states maps session ids to one of {SESSION_STATES}.")
    return dict(value)


async def with_prs(request: Request, store: SessionStore, sessions: list[dict[str, Any]]) -> None:
    """The summaries' PRs with their ids and states, the latest (``pr``) and ``pr_state``
    (hub_session_prs, API §8.3); the PRs are read here, the sessions' branches off the loop."""
    index = hub_session_prs.pr_index(request)
    await run_in_threadpool(hub_session_prs.enrich, store, sessions, index)
    workers = getattr(request.app.state, "hub_workers", None)
    if workers is not None:
        # The session that started it and the workers it started (hub_session_workers.py, §8.24).
        await run_in_threadpool(workers.enrich, store, sessions)


@router.get("/sessions")
async def list_sessions(request: Request, _: AppDevice) -> Response:
    filters = _filters(request)
    limit = _query_int(request, "limit", LIST_LIMIT[0], 1, LIST_LIMIT[1])
    assert limit is not None
    cursor = _decode_cursor(request)
    after = None
    if cursor is not None:
        if not (
            isinstance(cursor, list)
            and len(cursor) == 2
            and all(isinstance(part, str) for part in cursor)
        ):
            raise bad_request("This cursor is not one the server gave.")
        after = (cursor[0], cursor[1])
    store = session_store(request)
    page, next_after = await run_in_threadpool(store.summaries, filters, limit, after, True)
    await with_prs(request, store, page)
    return respond(
        request,
        {
            "sessions": page,
            "next_cursor": _encode_cursor(list(next_after)) if next_after else None,
            "sources": _sources(store),
        },
    )


@router.get("/sessions/facets")
def session_facets(request: Request, _: AppDevice) -> Response:
    return respond(request, session_store(request).facets(_zone(request)))


@router.get("/sessions/search")
async def search_sessions(request: Request, _: AppDevice) -> Response:
    q = request.query_params.get("q", "")
    if not q.strip():
        raise invalid("q", "q is required.")
    if len(q) > QUERY_LIMIT:
        raise invalid("q", f"q is at most {QUERY_LIMIT} characters.")
    if not match_query(q):
        raise invalid("q", "q needs at least one letter or digit.")
    scope = _query_choice(request, "in", SEARCH_SCOPES, "all")
    filters = _filters(request, "include")
    limit = _query_int(request, "limit", SEARCH_LIMIT[0], 1, SEARCH_LIMIT[1])
    assert limit is not None
    cursor = _decode_cursor(request)
    offset = 0
    if cursor is not None:
        value = cursor.get("offset") if isinstance(cursor, dict) else None
        if isinstance(value, bool) or not isinstance(value, int) or value < 0:
            raise bad_request("This cursor is not one the server gave.")
        offset = value
    store = session_store(request)
    found = await run_in_threadpool(store.search, q.strip(), scope, filters, limit, offset)
    await with_prs(request, store, [result["session"] for result in found["results"]])
    return respond(request, found)


def read_by(request: Request, device: Device, session_id: str) -> None:
    """A device reads a session: what was delivered about it leaves the other devices
    (docs/hub-api.md §11.3)."""
    center = getattr(request.app.state, "hub_push", None)
    if center is not None and getattr(center, "enabled", False):
        center.read_session(device.id, session_id)


@router.get("/sessions/{session_id}")
async def get_session(session_id: str, request: Request, device: AppDevice) -> Response:
    store = session_store(request)
    detail = (
        await run_in_threadpool(store.detail, session_id)
        if _SESSION_ID.fullmatch(session_id)
        else None
    )
    if detail is None:
        raise not_found("No such session.")
    read_by(request, device, session_id)
    await with_prs(request, store, [detail["session"]])
    return respond(request, detail)


_PR_REPO = re.compile(r"[A-Za-z0-9._-]{1,100}")


async def _set_pr_link(
    request: Request, session_id: str, repo: str, number: int, linked: bool
) -> Response:
    store = session_store(request)
    done = _SESSION_ID.fullmatch(session_id) and await run_in_threadpool(
        store.set_pr_link, session_id, repo, number, linked
    )
    if not done:
        raise not_found("No such session.")
    summary = (await run_in_threadpool(store.summaries_of, [session_id]))[session_id]
    await with_prs(request, store, [summary])
    return respond(
        request,
        {
            "session_id": session_id,
            "prs": summary["prs"],
            "pr": summary["pr"],
            "pr_state": summary["pr_state"],
        },
    )


def _named_pr(owner: str, name: str, number: str) -> tuple[str, int]:
    if not (_PR_REPO.fullmatch(owner) and _PR_REPO.fullmatch(name)):
        raise invalid("repo", "The repository is owner/name.")
    if not number.isascii() or not number.isdigit() or not 1 <= int(number) <= MAX_PR_NUMBER:
        raise invalid("number", f"The pull request's number is 1 to {MAX_PR_NUMBER}.")
    return f"{owner}/{name}", int(number)


def _followed_pr(request: Request, pr_id: str) -> tuple[str, int]:
    index = hub_session_prs.pr_index(request)
    pr = index.by_id.get(pr_id) if index is not None else None
    if pr is None:
        raise not_found("The dev activity does not hold this pull request.")
    return pr.owner_repo, pr.number


# A PR named by owner and repository, or by its id in GET /dev (§7.1), which is how an app
# links one of the PRs it lists: their ``repo`` is the name alone.
@router.put("/sessions/{session_id}/pr-links/{owner}/{name}/{number}")
async def link_session_pr(
    session_id: str, owner: str, name: str, number: str, request: Request, _: AppDevice
) -> Response:
    """Links a pull request to the session by hand (§8.8): any paired app may, as it changes
    no code and runs nothing."""
    repo, n = _named_pr(owner, name, number)
    return await _set_pr_link(request, session_id, repo, n, True)


@router.delete("/sessions/{session_id}/pr-links/{owner}/{name}/{number}")
async def unlink_session_pr(
    session_id: str, owner: str, name: str, number: str, request: Request, _: AppDevice
) -> Response:
    """Unlinks a pull request from the session by hand, one the automatic linking found
    included (§8.8)."""
    repo, n = _named_pr(owner, name, number)
    return await _set_pr_link(request, session_id, repo, n, False)


@router.put("/sessions/{session_id}/pr-links/{pr_id}")
async def link_session_known_pr(
    session_id: str, pr_id: str, request: Request, _: AppDevice
) -> Response:
    repo, n = _followed_pr(request, pr_id)
    return await _set_pr_link(request, session_id, repo, n, True)


@router.delete("/sessions/{session_id}/pr-links/{pr_id}")
async def unlink_session_known_pr(
    session_id: str, pr_id: str, request: Request, _: AppDevice
) -> Response:
    repo, n = _followed_pr(request, pr_id)
    return await _set_pr_link(request, session_id, repo, n, False)


def _managed(body: dict[str, Any]) -> dict[str, Any]:
    """The changes a ``PATCH /sessions/{id}`` asks for, checked; a field left out stays."""
    changes: dict[str, Any] = {}
    unknown = set(body) - {"title", "pinned", "archived", "note", "done_means"}
    if unknown:
        raise invalid(sorted(unknown)[0], "Not a field of a session.")
    if "title" in body:
        title = body["title"]
        if title is not None and (not isinstance(title, str) or len(title) > TITLE_LIMIT * 4):
            raise invalid("title", f"title is a name of at most {TITLE_LIMIT} characters, or null.")
        shown = clean_line(title_text(title), TITLE_LIMIT) if title else ""
        if title and not shown:
            raise invalid("title", "title is a name, or null or empty to take the rename back.")
        changes["title"] = shown or None
    for key in ("pinned", "archived"):
        if key in body:
            if not isinstance(body[key], bool):
                raise invalid(key, f"{key} is true or false.")
            changes[key] = body[key]
    if "note" in body:
        note = body["note"]
        if note is not None and (not isinstance(note, str) or len(note) > MAX_NOTE):
            raise invalid("note", f"note is Markdown text of at most {MAX_NOTE} characters.")
        changes["note"] = clean_text(note, MAX_NOTE).strip() or None if note else None
    if "done_means" in body:
        done = body["done_means"]
        if done is not None and (not isinstance(done, str) or len(done) > MAX_DONE_MEANS * 4):
            raise invalid("done_means", f"done_means is one line of at most {MAX_DONE_MEANS}.")
        changes["done_means"] = clean_line(done, MAX_DONE_MEANS) or None if done else None
    if not changes:
        raise invalid("body", "Send at least one of title, pinned, archived, note, done_means.")
    return changes


def _require_trusted(request: Request, device: Device) -> None:
    """The bar a message to a session needs (hub_sessions_remote.check_trusted): a trusted
    native app, or a browser with a live passkey check."""
    refusal = positions_refusal(request, device)
    if refusal is not None:
        raise HubError(403, refusal.code, refusal.detail)


@router.patch("/sessions/{session_id}")
async def manage_session(session_id: str, request: Request, device: AppDevice) -> Response:
    """Renames, pins, archives or annotates a session on the hub (§8.3, ``sessions_manage``):
    any paired app may pin, archive and annotate, as that changes nothing on a computer. A
    rename reaches the agent's own title on the computer, so it asks for a trusted device,
    as sending a message does."""
    changes = _managed(await read_json(request, 128 * 1024))
    if "title" in changes:
        _require_trusted(request, device)
    store = session_store(request)
    done = _SESSION_ID.fullmatch(session_id) and await run_in_threadpool(
        store.manage, session_id, changes
    )
    if not done:
        raise not_found("No such session.")
    detail = await run_in_threadpool(store.detail, session_id)
    assert detail is not None
    await with_prs(request, store, [detail["session"]])
    return respond(request, detail)


@router.delete("/sessions/{session_id}")
async def delete_session(session_id: str, request: Request, device: AppDevice) -> Response:
    """Forgets a session on the hub (§8.3): its transcript on the computer is untouched.
    Needs a trusted device."""
    _require_trusted(request, device)
    store = session_store(request)
    done = _SESSION_ID.fullmatch(session_id) and await run_in_threadpool(store.delete, session_id)
    if not done:
        raise not_found("No such session.")
    return Response(status_code=204)


@router.get("/sessions/{session_id}/messages")
def get_session_messages(session_id: str, request: Request, device: AppDevice) -> Response:
    stream = request.query_params.get("stream", MAIN)
    anchors = [key for key in ("after", "before", "around") if key in request.query_params]
    if len(anchors) > 1:
        raise bad_request("Send one of after, before or around.")
    anchor = None
    if anchors:
        index = _query_int(request, anchors[0], None, 0, MAX_LINE)
        assert index is not None
        anchor = (anchors[0], index)
    limit = _query_int(request, "limit", MESSAGES_LIMIT[0], 1, MESSAGES_LIMIT[1])
    assert limit is not None
    page = None
    if _SESSION_ID.fullmatch(session_id) and _STREAM.fullmatch(stream):
        page = session_store(request).messages(session_id, stream, anchor, limit)
    if page is None:
        raise not_found("No such session or stream.")
    # This route runs in a thread: it only notes the app looks at the session (the detail,
    # read first, is what clears the notifications on the other devices).
    center = getattr(request.app.state, "hub_push", None)
    if center is not None and getattr(center, "enabled", False):
        center.note_viewing(device.id, session_id)
    return respond(request, page)


def open_sessions(
    app: FastAPI, hub_dir: str, space: Callable[[], str] | None = None
) -> SessionStore:
    """Opens ``sessions.sqlite`` for the app's lifetime; ``space`` gives the sessions'
    space under the rule set of the moment."""
    store = SessionStore(Path(hub_dir) / "sessions.sqlite", space=space)
    app.state.hub_sessions = store
    return store
