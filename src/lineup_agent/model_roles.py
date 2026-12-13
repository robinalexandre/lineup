"""Which model takes the server's own model calls (docs/models.md, "Who does what").

The chat is one role, answered by the model picked in the app (``Agent.use``). The
background is the other: every model call the assistant makes by itself (a web search's
answer, a scan or a picture to read, the night's dream, a summary, a meal's estimate).
By default it follows the model picked for the chat; the app may give it another
(llm_models.ModelsRuntime.set_background).

The callers keep the client and the plan's engine they were built with; both are wrapped
here and ask :class:`Background` at each call which model to use, so a change in the app
counts from the next call, and a call under way ends on its model. ``None`` means the model
of ``.env``, called exactly as before. When the background model can't answer (signed out,
a limit, unreachable, a request only ``.env``'s provider can take), the call goes to
``.env``'s model and a line is logged.
"""

from __future__ import annotations

import logging
from collections.abc import Awaitable, Callable, Sequence
from dataclasses import dataclass
from typing import Any

import httpx

from lineup_agent.agent import Brain
from lineup_agent.engine import SubscriptionUnavailable, _one_prompt, _system_text
from lineup_agent.llm import DOCUMENT_PROVIDERS, WEB_SEARCH_PROVIDERS, LLMError, LLMResponse

log = logging.getLogger(__name__)

# What makes a call go to .env's model instead: the model, its plan or its server said no.
FALLBACK_ERRORS = (LLMError, SubscriptionUnavailable, httpx.HTTPError, OSError, TimeoutError)


@dataclass(frozen=True)
class Role:
    """The model a role resolves to now: its id in the list, its provider, how it answers."""

    model_id: str
    provider: str
    brain: Brain


class Background:
    """The one accessor of the background model, read at call time."""

    def __init__(self) -> None:
        self._source: Callable[[], Role | None] = lambda: None

    def follow(self, source: Callable[[], Role | None]) -> None:
        self._source = source

    def role(self) -> Role | None:
        try:
            return self._source()
        except Exception:
            log.exception("The background model could not be read: .env's model takes the call")
            return None


def fell_back(role: Role, exc: BaseException) -> None:
    log.warning(
        "The background model %s can't answer (%s: %s): .env's model takes the call",
        role.model_id,
        type(exc).__name__,
        str(exc)[:200],
    )


def portable(kwargs: dict[str, Any], provider: str) -> bool:
    """Whether a request can go to another provider than .env's: no server-side tool its
    API lacks, no file uploaded to .env's account, no PDF it would not read."""
    for tool in kwargs.get("tools") or []:
        if "input_schema" not in tool and provider not in WEB_SEARCH_PROVIDERS:
            return False
    for message in kwargs.get("messages") or []:
        content = message.get("content") if isinstance(message, dict) else None
        if not isinstance(content, list):
            continue
        for block in content:
            if not isinstance(block, dict):
                continue
            kind = block.get("type")
            source = block.get("source")
            if kind == "container_upload":
                return False
            if isinstance(source, dict) and source.get("type") == "file":
                return False
            if kind == "document" and provider not in DOCUMENT_PROVIDERS:
                return False
    return True


async def ask_role(role: Role, kwargs: dict[str, Any]) -> LLMResponse:
    """One request to the role's model: its plan for a plain prompt when it has one, its API
    for the rest, with the role's own model name."""
    brain = role.brain
    prompt = None if kwargs.get("tools") else _one_prompt(kwargs.get("messages") or [])
    if brain.engine is not None and prompt is not None and brain.engine.available:
        try:
            answer = await brain.engine.complete(_system_text(kwargs.get("system")), prompt)
            return LLMResponse("end_turn", [{"type": "text", "text": answer}])
        except SubscriptionUnavailable:
            if not brain.api_fallback:
                raise
    return await brain.llm.create(**{**kwargs, "model": brain.model})


class RoleClient:
    """An LLMClient for the server's own model calls: the background model first, .env's
    client (``env``) for what it can't take."""

    def __init__(self, background: Background, env: Any) -> None:
        self.background = background
        self.env = env

    def __getattr__(self, name: str) -> Any:
        # What else .env's client offers (its file store), as it is.
        return getattr(self.env, name)

    async def create(self, **kwargs: Any) -> LLMResponse:
        return await self.background_first(kwargs, lambda: self.env.create(**kwargs))

    async def background_first(
        self, kwargs: dict[str, Any], otherwise: Callable[[], Awaitable[LLMResponse]]
    ) -> LLMResponse:
        """The request on the background model, ``otherwise()`` (.env's way) when it follows
        .env's or can't answer."""
        role = self.background.role()
        if role is None or not portable(kwargs, role.provider):
            return await otherwise()
        try:
            return await ask_role(role, kwargs)
        except FALLBACK_ERRORS as exc:
            fell_back(role, exc)
        return await otherwise()

    def plan_first(self, engine: Any) -> RoleEngine:
        """.env's plan engine for a call that runs on a plan (one of Claude Code's or Codex's
        own tools, files to read), behind the background model's."""
        return RoleEngine(self.background, engine)


class RoleEngine:
    """Stands where .env's plan engine goes in ``subscription_first``: the background
    model's plan first, then .env's. A plain prompt goes to a background model on the API
    too; a run that needs a plan's own tools or files goes to .env's plan when the
    background model has none."""

    def __init__(self, background: Background, env: Any) -> None:
        self.background = background
        self.env = env

    @property
    def available(self) -> bool:
        if self.background.role() is not None:
            return True
        return self.env is not None and self.env.available

    async def complete(
        self,
        system: str,
        text: str,
        *,
        builtin: Sequence[str] = (),
        files: dict[str, bytes] | None = None,
        max_turns: int = 1,
    ) -> str:
        role = self.background.role()
        if role is not None:
            try:
                return await _role_complete(role, system, text, builtin, files, max_turns)
            except _Skip:
                pass
            except FALLBACK_ERRORS as exc:
                fell_back(role, exc)
        if self.env is None or not self.env.available:
            raise SubscriptionUnavailable("no plan for this run")
        return await self.env.complete(
            system, text, builtin=builtin, files=files, max_turns=max_turns
        )


class _Skip(Exception):
    """A run the background model can't take by its nature: .env's, without a log line."""


async def _role_complete(
    role: Role,
    system: str,
    text: str,
    builtin: Sequence[str],
    files: dict[str, bytes] | None,
    max_turns: int,
) -> str:
    engine = role.brain.engine
    if engine is not None and engine.available:
        return await engine.complete(
            system, text, builtin=builtin, files=files, max_turns=max_turns
        )
    if builtin or files:
        raise _Skip
    response = await role.brain.llm.create(
        model=role.brain.model,
        max_tokens=4096,
        system=system,
        messages=[{"role": "user", "content": text}],
    )
    return "".join(b.get("text", "") for b in response.content if b.get("type") == "text")


def plan_for(llm: Any, engine: Any) -> Any:
    """.env's plan engine as a background caller should get it: behind the background
    model when ``llm`` is the server's own client (main.build_registry)."""
    if isinstance(llm, RoleClient):
        return llm.plan_first(engine)
    return engine


def env_client(llm: Any) -> Any:
    """.env's client behind a RoleClient, or the client itself."""
    return llm.env if isinstance(llm, RoleClient) else llm
