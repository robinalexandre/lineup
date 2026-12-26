"""The models' sign-ins, renewed before they end (docs/models.md, "When a sign-in ends").

``TokenLogin`` renews a token of ``claude setup-token`` from the user's phone, on the same
one-time page as the coder's login: the agent runs the command (setup_token.py), tries the new
token, and only then puts it in the old one's place, in the coder too. ``SignInWatch`` tells
the user a month before a Claude token ends, and when a provider keeps refusing a key, a token
or the ChatGPT or GitHub Copilot sign-in. Its messages are the code's own: a model signed out
can't write them.
"""

from __future__ import annotations

import asyncio
import json
import logging
import time
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import httpx

from lineup_agent.claude_login import SignInLinks, sign_in_address
from lineup_agent.hub_cache import write_atomically
from lineup_agent.i18n import strings
from lineup_agent.setup_token import SetupToken
from lineup_agent.sign_ins import (
    CHATGPT,
    COPILOT,
    REFUSED,
    TOKENS,
    ClaudeTokens,
    Refusals,
    fingerprint,
)
from lineup_agent.when import say_day

log = logging.getLogger(__name__)

PLANS = {CHATGPT: "ChatGPT", COPILOT: "GitHub Copilot"}


@dataclass(frozen=True)
class Secret:
    """A key or a Claude token a model answers with. ``label``: the model, as the app names
    it; ``from_app``: added there, not in the server's settings."""

    label: str
    value: str
    from_app: bool = False


class CoderToken:
    """The coder's copy of the settings' token, kept the same as the agent's."""

    def __init__(self, http: httpx.AsyncClient, coder_url: str, coder_token: str) -> None:
        self._http = http
        self._url = f"{coder_url.rstrip('/')}/setup-token"
        self._headers = {"Authorization": f"Bearer {coder_token}"}

    async def follow(self, configured: str, current: str) -> None:
        if current == configured:
            return
        try:
            found = await self._http.get(self._url, headers=self._headers, timeout=20)
            found.raise_for_status()
            if found.json().get("fingerprint") == fingerprint(current):
                return
            sent = await self._http.put(
                self._url,
                headers=self._headers,
                json={"token": current, "replaces": fingerprint(configured)},
                timeout=20,
            )
            sent.raise_for_status()
            log.info("The coder has the renewed Claude token")
        except (httpx.HTTPError, ValueError, AttributeError) as exc:
            log.warning("The coder did not take the renewed Claude token: %s", type(exc).__name__)


class TokenLogin(SignInLinks):
    def __init__(
        self,
        setup: SetupToken,
        public_url: str | None,
        tokens: Callable[[], list[Secret]],
        kept: ClaudeTokens = TOKENS,
        refused: Refusals = REFUSED,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        super().__init__(public_url, clock)
        self._setup = setup
        self.tokens = tokens
        self._kept = kept
        self._refused = refused
        # Called once a token took another's place (the coder's copy).
        self.renewed: Callable[[], Awaitable[None]] | None = None

    def neediest(self) -> str | None:
        """The token to renew when the user names none: a refused one, else the oldest."""
        configured = [t.value for t in self.tokens()]
        if not configured:
            return None
        return min(
            configured,
            key=lambda t: (
                not self._refused.any(fingerprint(self._kept.current(t))),
                self._kept.ends(t)[0],
            ),
        )

    async def address(self) -> str:
        return sign_in_address(await self._setup.start())

    async def take(self, code: str, target: str) -> bool:
        token = await self._setup.finish(code)
        if token is None:
            return False
        old = self._kept.current(target)
        await asyncio.to_thread(self._kept.renew, target, token)
        self._refused.worked(fingerprint(old))
        log.info("A Claude token was renewed from the page")
        if self.renewed is not None:
            await self.renewed()
        return True


class SignInWatch:
    EVERY_SECONDS = 300
    SOON = timedelta(days=30)
    # A token whose age is only known since the agent first saw it is older than it looks.
    SOON_UNSURE = timedelta(days=90)
    HOURS = range(9, 21)

    def __init__(
        self,
        login: TokenLogin,
        keys: Callable[[], list[Secret]],
        file: Path,
        timezone: str,
        language: str,
        tell: Callable[[str], Awaitable[None]],
        coder: Callable[[], Awaitable[None]] | None = None,
        accounts: Callable[[], dict[str, str]] = dict,
        kept: ClaudeTokens = TOKENS,
        refused: Refusals = REFUSED,
        clock: Callable[[], datetime] = lambda: datetime.now(UTC),
    ) -> None:
        """``accounts``: the mail and calendar accounts signed out, id -> label."""
        self._login, self._keys, self._file = login, keys, file
        self._accounts = accounts
        self._tz, self._language = ZoneInfo(timezone), language
        self._tell, self._coder = tell, coder
        self._kept, self._refused, self._clock = kept, refused, clock

    async def once(self) -> None:
        if self._coder is not None:
            await self._coder()
        news = await asyncio.to_thread(self._news)
        if self._clock().astimezone(self._tz).hour not in self.HOURS:
            return
        told = await asyncio.to_thread(self._told)
        for name, text in news.items():
            if name not in told:
                await self._tell(text)
        # What is over is forgotten: the same trouble later is news again.
        if set(news) != told:
            await asyncio.to_thread(write_atomically, self._file, {"told": sorted(news)})

    def _news(self) -> dict[str, str]:
        s = strings(self._language)
        now = self._clock().astimezone(self._tz)
        how = s.claude_plan_how_chat if self._login.page_url else s.claude_plan_how_server
        news: dict[str, str] = {}
        for token in self._login.tokens():
            name = fingerprint(self._kept.current(token.value))
            ends, sure = self._kept.ends(token.value)
            if self._refused.lasting(name):
                news[f"refused {name}"] = f"{s.claude_plan_refused.format(model=token.label)} {how}"
            elif ends - now <= (self.SOON if sure else self.SOON_UNSURE):
                day = say_day(ends.astimezone(self._tz).date(), self._language, now.date())
                said = s.claude_plan_soon if sure else s.claude_plan_old
                news.setdefault(f"soon {name}", f"{said.format(model=token.label, day=day)} {how}")
        for key in self._keys():
            name = fingerprint(key.value)
            if self._refused.lasting(name):
                said = s.model_key_refused_app if key.from_app else s.model_key_refused_server
                news.setdefault(f"refused {name}", said.format(model=key.label))
        for name, plan in PLANS.items():
            if self._refused.any(name):
                news[name] = s.plan_signed_out.format(plan=plan)
        for account_id, label in self._accounts().items():
            news[f"account {account_id}"] = s.account_signed_out.format(account=label)
        return news

    def _told(self) -> set[str]:
        try:
            return set(json.loads(self._file.read_text(encoding="utf-8"))["told"])
        except (OSError, ValueError, KeyError, TypeError):
            return set()

    async def run(self) -> None:
        while True:
            try:
                await self.once()
            except Exception:  # noqa: BLE001 (the loop outlives a bad pass)
                log.exception("Sign-in watch failed")
            await asyncio.sleep(self.EVERY_SECONDS)
