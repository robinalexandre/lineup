"""Long-term memory: durable facts about the user, in a file they can read and edit.

One fact per line. The agent reads it at every request and adds or removes lines only when
the user asks, in a request that read nothing else: a fact comes back in every future
request, so an email or a web page must never be able to plant one.

The file lives in one of two places (MEMORY_STORE, docs/memory.md):

- ``LocalFile``: a file in DATA_DIR, the default. No account needed.
- ``GitHubFile``: a path in a GitHub repository, so the user reads and edits it from any
  computer and git keeps its history. The repository may encrypt the folder with
  git-crypt (config_crypt.py): the file is then read and written in that format.
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import logging
import os
import re
import time
from collections.abc import Callable
from datetime import datetime
from pathlib import Path
from typing import Any, Protocol
from zoneinfo import ZoneInfo

import httpx

from lineup_agent.config_crypt import ConfigCrypt, CryptError
from lineup_agent.i18n import strings
from lineup_agent.tools.base import Tool, ToolContext, ToolError
from lineup_agent.tools.github import API_URL
from lineup_agent.when import say_when

log = logging.getLogger(__name__)

CACHE_SECONDS = 300
MAX_FACT_CHARS = 300
MAX_MEMORY_CHARS = 6_000
# What must never be kept: keys and tokens by their shape, passwords by their name.
SECRET = re.compile(
    r"\b(ghp_|gho_|github_pat_|sk-|AKIA|xox[abp]-)[A-Za-z0-9_\-]{8,}"
    r"|-----BEGIN [A-Z ]*PRIVATE KEY"
)
PASSWORD = re.compile(
    r"pass\s?word|passcode|passphrase|\bpwd\b|mot de passe|passwort|kennwort|contraseña"
    r"|wachtwoord|\bsenha\b",
    re.IGNORECASE,
)


def memory_header(assistant: str) -> str:
    return (
        f"# {assistant} — long-term memory\n\n"
        f"Durable facts {assistant} keeps about you, read at every request. One fact per "
        'line starting with "- "; edit or delete lines freely.\n\n'
    )


def folder_name(assistant: str) -> str:
    """The assistant's name as a folder of a repository: "Nova" keeps its files in nova/."""
    return re.sub(r"[^a-z0-9]+", "-", assistant.lower()).strip("-") or "assistant"


def assistant_folder(settings: Any) -> str:
    """The folder the assistant's files live in: ASSISTANT_FOLDER once the assistant was
    renamed in the app, so that a new name moves nothing; else named after it."""
    return folder_name(settings.assistant_folder or settings.assistant_name)


class TextFile(Protocol):
    """Where a file of the agent's lives. ``version`` is whatever ``read`` returned: a write
    made on an older version is refused (False), so an edit the user made meanwhile is
    never overwritten."""

    async def read(self) -> tuple[str | None, Any]: ...

    async def write(self, text: str, version: Any, message: str) -> bool: ...


class LocalFile:
    """A file on the agent's disk (DATA_DIR)."""

    def __init__(self, path: Path) -> None:
        self._path = path

    async def read(self) -> tuple[str | None, Any]:
        try:
            raw = self._path.read_bytes()
        except FileNotFoundError:
            return None, None
        except OSError as exc:
            raise ToolError(f"{self._path.name} could not be read: {exc}") from exc
        return raw.decode("utf-8", "replace"), hashlib.sha256(raw).hexdigest()

    async def write(self, text: str, version: Any, message: str) -> bool:
        if (await self.read())[1] != version:  # edited by hand meanwhile
            return False
        try:
            self._path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self._path.with_name(self._path.name + ".tmp")
            tmp.write_text(text, encoding="utf-8")
            os.chmod(tmp, 0o600)
            tmp.replace(self._path)
        except OSError as exc:
            raise ToolError(f"{self._path.name} could not be saved: {exc}") from exc
        return True


class GitHubFile:
    """A file of a GitHub repository, through the contents API. The token must be allowed
    to write the repository's contents."""

    def __init__(
        self,
        http: httpx.AsyncClient,
        token: str,
        repo: str,
        path: str,
        crypt: ConfigCrypt | None = None,
        api_url: str = API_URL,
    ) -> None:
        self._http = http
        self._path = path.strip("/")
        self._url = f"{api_url.rstrip('/')}/repos/{repo}/contents/{self._path}"
        # The repository's encrypted folders (git-crypt): the file is kept in that format
        # there.
        self._crypt = crypt
        self._headers = {
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
        }
        self._encrypted = False

    async def read(self) -> tuple[str | None, Any]:
        try:
            resp = await self._http.get(self._url, headers=self._headers)
        except httpx.HTTPError as exc:
            raise ToolError(f"{self._path} unavailable: {exc}") from exc
        if resp.status_code == 404:
            return None, None
        if resp.is_error:
            raise ToolError(f"{self._path} unavailable: HTTP {resp.status_code}")
        data = resp.json()
        raw = base64.b64decode(data["content"])
        # A file found encrypted stays so when written back, whatever the perimeter says.
        self._encrypted = ConfigCrypt.is_encrypted(raw)
        if self._crypt is not None:
            try:
                raw = self._crypt.decrypt(raw)
            except CryptError as exc:
                raise ToolError(f"{self._path} unreadable: {exc}") from exc
        elif self._encrypted:
            raise ToolError(f"{self._path} is encrypted (git-crypt) and the agent has no key.")
        return raw.decode("utf-8", "replace"), data["sha"]

    async def write(self, text: str, version: Any, message: str) -> bool:
        raw = text.encode()
        if self._crypt is not None:
            try:
                raw = (
                    self._crypt.encrypt(raw)
                    if self._encrypted
                    else self._crypt.encode(self._path, raw)
                )
            except CryptError as exc:
                raise ToolError(f"{self._path} could not be encrypted: {exc}") from exc
        body: dict[str, Any] = {"message": message, "content": base64.b64encode(raw).decode()}
        if version:
            body["sha"] = version
        try:
            resp = await self._http.put(self._url, json=body, headers=self._headers)
        except httpx.HTTPError as exc:
            raise ToolError(f"{self._path} unavailable: {exc}") from exc
        if resp.status_code in (409, 422):  # changed meanwhile (the user edited it)
            return False
        if resp.is_error:
            raise ToolError(f"{self._path} could not be saved: HTTP {resp.status_code}")
        return True


class Memory:
    """``copy``: a file on the agent's disk kept in step with the last text read or
    written, for a file that lives elsewhere (a repository): when that place can't be
    reached, every request still gets the facts as they were last seen."""

    def __init__(
        self,
        file: TextFile,
        timezone: str,
        assistant: str = "Assistant",
        copy: Path | None = None,
    ) -> None:
        self._file = file
        self._timezone = timezone
        self._assistant = assistant
        self._header = memory_header(assistant)
        self._lock = asyncio.Lock()
        self._cached: tuple[str, float] | None = None
        self._copy = copy
        self._last_good: str | None = self._read_copy()
        self._watchers: list[Callable[[], None]] = []

    def on_change(self, watcher: Callable[[], None]) -> None:
        """``watcher`` is called after each change this server makes to the file."""
        self._watchers.append(watcher)

    async def text(self) -> str | None:
        """The whole file as it is now; None when there is none. Unlike ``read``, never
        the copy last seen: what is built from it must not outlive a hand edit."""
        text = (await self._file.read())[0]
        if text is not None:
            self._keep(text)
        return text

    def _read_copy(self) -> str | None:
        if self._copy is None:
            return None
        try:
            return self._copy.read_text(encoding="utf-8")
        except OSError:
            return None

    def _keep(self, text: str) -> None:
        if text == self._last_good:
            return
        self._last_good = text
        if self._copy is None:
            return
        try:
            self._copy.parent.mkdir(parents=True, exist_ok=True)
            tmp = self._copy.with_name(self._copy.name + ".tmp")
            tmp.write_text(text, encoding="utf-8")
            os.chmod(tmp, 0o600)
            tmp.replace(self._copy)
        except OSError as exc:
            log.warning("Copy of %s not saved: %s", self._copy.name, exc)

    def _today(self) -> str:
        return datetime.now(ZoneInfo(self._timezone)).strftime("%Y-%m-%d")

    async def read(self) -> str:
        """The file's text; "" when it does not exist yet. When it can't be read, the copy
        last seen, if there is one."""
        try:
            text = (await self._file.read())[0] or ""
        except ToolError as exc:
            if self._last_good is None:
                raise
            log.warning("File unreadable, using the copy last seen: %s", exc)
            return self._last_good
        self._keep(text)
        return text

    async def update(self, change: Callable[[str], tuple[str, Any]], message: str) -> Any:
        """Apply ``change`` (text -> new text, result) to the file as it is now, again when
        it was edited meanwhile. ``message``: the commit message, where there is one."""
        async with self._lock:
            for _ in range(3):
                text, version = await self._file.read()
                new_text, result = change(text or "")
                if new_text == (text or ""):
                    return result
                if await self._file.write(new_text, version, message):
                    self._cached = None
                    self._keep(new_text)
                    for watcher in self._watchers:
                        # The change is made: a watcher's failure must not report it failed.
                        try:
                            watcher()
                        except Exception:
                            log.exception("a watcher of the file failed")
                    return result
            raise ToolError("The file keeps changing: try again in a moment.")

    async def facts(self) -> list[str]:
        if self._cached and time.monotonic() - self._cached[1] < CACHE_SECONDS:
            text = self._cached[0]
        else:
            text = await self.read()
            self._cached = (text, time.monotonic())
        return [line[2:].strip() for line in text.splitlines() if line.startswith("- ")]

    async def prompt_text(self) -> str:
        """The facts for the system prompt, newest kept when there are too many, the ones
        whose last day has passed left out."""
        try:
            facts = await self.facts()
        except ToolError:
            return ""
        today = self._today()
        facts = [fact for fact in facts if not _expired(fact, today)]
        kept: list[str] = []
        size = 0
        for fact in reversed(facts):
            size += len(fact) + 3
            if size > MAX_MEMORY_CHARS:
                break
            kept.append(f"- {fact}")
        return "\n".join(reversed(kept))

    async def remember(self, fact: str, until: str = "") -> str:
        """``until``: the fact's last day (YYYY-MM-DD); it leaves the memory after it."""
        fact = " ".join(fact.split())[:MAX_FACT_CHARS]
        if not fact:
            raise ToolError("fact is required.")
        if SECRET.search(fact) or PASSWORD.search(fact):
            raise ToolError("Never keep passwords, keys or tokens in memory.")
        today = self._today()
        until = until.strip()
        if until:
            if not _DATE.fullmatch(until):
                raise ToolError("until must be a date written YYYY-MM-DD.")
            if until < today:
                raise ToolError(f"until ({until}) is already past: today is {today}.")
        line = f"- {fact} ({today}, until {until})" if until else f"- {fact} ({today})"

        def add(text: str) -> tuple[str, str]:
            if any(fact in existing for existing in text.splitlines()):
                return text, "already known"
            text = _without_expired(text, today)
            return (text or self._header).rstrip("\n") + "\n" + line + "\n", "remembered"

        return await self.update(add, f"chore(memory): {self._assistant} remembers a fact")

    async def forget(self, words: str) -> int:
        needle = words.strip().lower()
        if len(needle) < 3:
            raise ToolError("Say which fact to forget, in a few words.")
        today = self._today()

        def remove(text: str) -> tuple[str, int]:
            lines = text.splitlines(keepends=True)
            kept = [ln for ln in lines if not (ln.startswith("- ") and needle in ln.lower())]
            return _without_expired("".join(kept), today), len(lines) - len(kept)

        return await self.update(remove, f"chore(memory): {self._assistant} forgets a fact")

    async def lines(self) -> list[str]:
        """The fact lines as the file holds them now (``- fact (day)``), for the app."""
        text = await self.text() or ""
        return [line.rstrip() for line in text.splitlines() if line.startswith("- ")]

    async def forget_line(self, line: str) -> bool:
        """Removes exactly this fact line, as the user chose it in the app; False when the
        file no longer holds it."""

        def remove(text: str) -> tuple[str, bool]:
            lines = text.splitlines(keepends=True)
            kept = [ln for ln in lines if ln.rstrip() != line]
            return "".join(kept), len(kept) != len(lines)

        return await self.update(remove, f"chore(memory): {self._assistant} forgets a fact")

    async def replace_line(self, line: str, fact: str) -> str | None:
        """The fact line reworded by the user in the app, dated today and with the same
        guards as ``remember``; None when the file no longer holds the line."""
        fact = " ".join(fact.split())[:MAX_FACT_CHARS]
        if not fact:
            raise ToolError("fact is required.")
        if SECRET.search(fact) or PASSWORD.search(fact):
            raise ToolError("Never keep passwords, keys or tokens in memory.")
        _text, _since, until = fact_parts(line)
        today = self._today()
        new = f"- {fact} ({today}, until {until})" if until else f"- {fact} ({today})"

        def change(text: str) -> tuple[str, str | None]:
            lines = text.splitlines(keepends=True)
            for n, existing in enumerate(lines):
                if existing.rstrip() == line:
                    lines[n] = new + "\n"
                    return "".join(lines), new
            return text, None

        return await self.update(change, f"chore(memory): {self._assistant} rewords a fact")


_DATE = re.compile(r"\d{4}-\d{2}-\d{2}")
# The day ``remember`` adds at the end of a line: "(2026-01-05)" or "(2026-01-05, until …)".
_WRITTEN = re.compile(r"\s*\((\d{4}-\d{2}-\d{2})(?:, until (\d{4}-\d{2}-\d{2}))?\)\s*$")


def fact_parts(line: str) -> tuple[str, str | None, str | None]:
    """A fact line's words, the day it was written and its last day, when it says them."""
    text = line.removeprefix("- ").strip()
    written = _WRITTEN.search(text)
    if written:
        return text[: written.start()].strip(), written.group(1), written.group(2)
    until = _UNTIL.search(text)
    if until:
        return text[: until.start()].rstrip(" (").strip(), None, until.group(1)
    return text, None, None


# "(2026-01-05, until 2026-01-20)" as remember writes it, or "(until 2026-01-20)" typed by
# the user, at the end of the line.
_UNTIL = re.compile(r"\buntil (\d{4}-\d{2}-\d{2})\)\s*$")


def _expired(fact: str, today: str) -> bool:
    match = _UNTIL.search(fact)
    return bool(match) and match.group(1) < today


def _without_expired(text: str, today: str) -> str:
    lines = text.splitlines(keepends=True)
    return "".join(ln for ln in lines if not (ln.startswith("- ") and _expired(ln, today)))


def build_memory_tools(
    memory: Memory | None, language: str = "en", timezone: str = "UTC"
) -> list[Tool]:
    if memory is None:
        return []
    s = strings(language)

    async def remember(args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        fact = str(args.get("fact") or "")
        return {"result": await memory.remember(fact, str(args.get("until") or ""))}

    async def forget(args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        removed = await memory.forget(str(args.get("words") or ""))
        return {"removed": removed}

    async def describe_remember(args: dict[str, Any]) -> str:
        summary = s.remember_summary.format(fact=args.get("fact") or "")
        until = str(args.get("until") or "").strip()
        if _DATE.fullmatch(until):
            day = say_when(until, timezone, language, relative=False)
            return s.remember_until.format(summary=summary, until=day)
        return summary

    async def describe_forget(args: dict[str, Any]) -> str:
        return s.forget_summary.format(words=args.get("words") or "")

    return [
        Tool(
            name="remember",
            description=(
                "Keep a durable fact about the user for every future conversation: people "
                '("my plumber is Sam Lee, sam@example.com"), preferences, accounts, '
                "habits. One short sentence. Only when the user asks or tells you such a "
                "fact. A fact true only for a while (a trip, a guest staying, a temporary "
                'address, "not available until Wednesday") gets `until`, its last day: it '
                "leaves the memory by itself after that day."
            ),
            input_schema={
                "type": "object",
                "properties": {
                    "fact": {"type": "string"},
                    "until": {
                        "type": "string",
                        "description": "Last day the fact holds, YYYY-MM-DD. Omit for a "
                        "lasting fact.",
                    },
                },
                "required": ["fact"],
            },
            handler=remember,
            needs_clean_turn=True,
            # After a read or in a quoted reply, the user's go keeps it: the list under the
            # reply shows the very sentence that would go into every future prompt.
            proposable=True,
            describe=describe_remember,
        ),
        Tool(
            name="forget",
            description="Remove the remembered facts containing these words.",
            input_schema={
                "type": "object",
                "properties": {"words": {"type": "string"}},
                "required": ["words"],
            },
            handler=forget,
            needs_clean_turn=True,
            describe=describe_forget,
        ),
    ]
