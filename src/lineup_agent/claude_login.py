"""The coder's full Claude login, watched and renewed from the user's phone (docs/jobs.md).

Remote Control and the ``claude`` commands a job runs use a login that ends after about a
month. The watch tells the user a few days before, and once when it has ended. claude_login
then gives a link to a page of the agent's own (PAGE_PATH), valid ten minutes: it leads to
Claude's sign-in and takes the code Claude shows, which goes to the coder
(coder/claude_login.py) and never through the chat or the model.
"""

from __future__ import annotations

import asyncio
import json
import logging
import secrets
import time
from collections.abc import Awaitable, Callable
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit
from zoneinfo import ZoneInfo

import httpx

from lineup_agent.hub_cache import write_atomically
from lineup_agent.i18n import strings
from lineup_agent.tools.base import Tool, ToolContext, ToolError
from lineup_agent.when import say_day

log = logging.getLogger(__name__)

COMMAND = "scripts/dc exec -it coder env -u CLAUDE_CODE_OAUTH_TOKEN claude auth login"
SIGN_IN_HOSTS = ("claude.ai", "claude.com", "anthropic.com")


def sign_in_address(url: object) -> str:
    """The address the coder gave, only when it is Claude's: jobs run in that container, and
    the user is about to sign in there."""
    try:
        parts = urlsplit(url if isinstance(url, str) else "")
        host = parts.hostname or ""
    except ValueError:
        host = ""
    if host and parts.scheme == "https" and parts.username is None:
        if any(host == known or host.endswith(f".{known}") for known in SIGN_IN_HOSTS):
            return url
    raise ToolError("The coder gave an address that is not Claude's: nothing was opened.")


class ClaudeLogin:
    PAGE_PATH = "/v1/claude/login"
    VALID_SECONDS = 600
    TRIES = 5

    def __init__(
        self,
        http: httpx.AsyncClient,
        coder_url: str,
        coder_token: str,
        public_url: str | None,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self._http = http
        self._url = f"{coder_url.rstrip('/')}/claude-login"
        self._headers = {"Authorization": f"Bearer {coder_token}"}
        self._clock = clock
        self.page_url = public_url.rstrip("/") + self.PAGE_PATH if public_url else None
        # state -> (valid until, refused codes)
        self._links: dict[str, tuple[float, int]] = {}

    def link(self) -> str:
        now = self._clock()
        self._links = {s: kept for s, kept in self._links.items() if kept[0] > now}
        state = secrets.token_urlsafe(24)
        self._links[state] = (now + self.VALID_SECONDS, 0)
        return f"{self.page_url}?state={state}"

    def link_valid(self, state: str) -> bool:
        return self._links.get(state, (0.0, 0))[0] > self._clock()

    async def _call(self, method: str, path: str = "", **kwargs: Any) -> dict[str, Any]:
        try:
            resp = await self._http.request(
                method, self._url + path, headers=self._headers, timeout=75, **kwargs
            )
            resp.raise_for_status()
            found = resp.json()
        except (httpx.HTTPError, ValueError) as exc:
            raise ToolError(f"The coder did not answer: {type(exc).__name__}") from exc
        return found if isinstance(found, dict) else {}

    async def state(self) -> dict[str, Any]:
        return await self._call("GET")

    async def address(self) -> str:
        return sign_in_address((await self._call("POST")).get("url"))

    async def submit(self, state: str, code: str) -> bool:
        """The code typed on the page: whether Claude took it. A refused one can be tried
        again on the same link, a few times; an accepted one spends it."""
        if not self.link_valid(state):
            raise ToolError("This link is unknown or expired: ask for a new one.")
        until, refused = self._links.pop(state)
        if refused + 1 < self.TRIES:
            self._links[state] = (until, refused + 1)
        found = await self._call("POST", "/code", json={"code": "".join(code.split())})
        if found.get("signed_in") is not True:
            return False
        self._links.pop(state, None)
        log.info("Claude login of the coder renewed from the page")
        return True


class LoginWatch:
    """Tells the user, once each, that the login ends soon and that it has ended."""

    EVERY_SECONDS = 3600
    SOON = timedelta(days=4)
    HOURS = range(9, 21)

    def __init__(
        self,
        login: ClaudeLogin,
        file: Path,
        timezone: str,
        language: str,
        tell: Callable[[str], Awaitable[None]],
        clock: Callable[[], datetime] = lambda: datetime.now(UTC),
    ) -> None:
        self._login = login
        self._file = file
        self._tz = ZoneInfo(timezone)
        self._language = language
        self._tell = tell
        self._clock = clock

    async def once(self) -> None:
        now = self._clock().astimezone(self._tz)
        if now.hour not in self.HOURS:
            return
        try:
            state = await self._login.state()
        except ToolError as exc:
            # The coder is down, or older than this route.
            log.debug("Claude login not checked: %s", exc)
            return
        if not state.get("known"):
            return
        ends = state.get("expires_at")
        s = strings(self._language)
        if not state.get("signed_in"):
            news, text = f"ended {ends}", s.claude_login_ended
        else:
            try:
                day = datetime.fromisoformat(ends).astimezone(self._tz)
            except (TypeError, ValueError):
                return
            if day - now > self.SOON:
                return
            when = say_day(day.date(), self._language, now.date())
            news, text = f"soon {ends}", s.claude_login_soon.format(day=when)
        if self._told() == news:
            return
        how = (
            s.claude_login_how_chat
            if self._login.page_url
            else s.claude_login_how_server.format(command=COMMAND)
        )
        await self._tell(f"{text} {how}")
        await asyncio.to_thread(write_atomically, self._file, {"told": news})

    def _told(self) -> str | None:
        try:
            return json.loads(self._file.read_text()).get("told")
        except (OSError, ValueError, AttributeError):
            return None

    async def run(self) -> None:
        while True:
            try:
                await self.once()
            except Exception:  # noqa: BLE001 (the loop outlives a bad pass)
                log.exception("Claude login watch failed")
            await asyncio.sleep(self.EVERY_SECONDS)


def build_claude_login_tools(login: ClaudeLogin) -> list[Tool]:
    async def claude_login(args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        if ctx.scheduled and not ctx.approved_plan:
            raise ToolError("A Claude login needs the user at their phone: not from a task.")
        return {
            "link": login.link(),
            "login_now": await login.state(),
            "note": (
                "Valid 10 minutes. The user opens it, signs in to Claude from there and pastes "
                "the code Claude shows on that same page, never in the chat. The page says "
                "when it worked; Remote Control starts again by itself within a minute."
            ),
        }

    return [
        Tool(
            name="claude_login",
            description=(
                "Renew the coder's Claude login from the chat, when it ends soon or has ended "
                "(Remote Control is off, or a job says `claude -p` can't sign in) and the user "
                'asks for it ("reconnect Claude"). Gives a one-time link: send it as is, in '
                "writing, and never ask for the code in the chat. login_now says whether the "
                "login works and until when."
            ),
            input_schema={"type": "object", "properties": {}},
            handler=claude_login,
        )
    ]
