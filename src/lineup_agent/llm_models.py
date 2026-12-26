"""Several models, and the one that answers picked from the Lineup app (docs/models.md,
docs/hub-api.md §36; hub_models.py serves it).

The model of ``.env`` is always listed first, as the server's own (``"source": "server"``,
id ``server``): it answers until another is picked, and takes every call the model picked
can't. Two roles (model_roles.py): the chat, and the background (the server's own model
calls: a web search's answer, a scan to read, the night's dream), which follows the chat's
model unless the app gives it another (``roles.background`` in models.json). Its
settings live in ``.env``, so the app can't remove it: it turns it off (``server_off``),
which takes it out of the choices, never while it answers. It answers anyway when the model
picked can't at startup, and whenever the Models feature is off. A model added in the app is
a provider, a model name and how it answers: ``api`` (an API key, or a local server's
address), ``subscription`` (Claude on a Claude plan, with the token ``claude setup-token``
prints), ``chatgpt-subscription`` (ChatGPT on a ChatGPT plan) or ``copilot-subscription``
(GitHub Copilot on a Copilot plan), these two signed in with a device code, one login per
server (engines.SIGN_IN_PLANS). A plan's model may carry an API key too: the API then takes
what the plan can't, as with ``.env``; GitHub Copilot has no API, so never.

Picking one swaps the agent's model (``Agent.use``) from the next turn: the conversations,
the memory, the tools, the tasks and the features are the server's and stay as they are.

Secrets go one way: an API key or a token comes in once, in a request body, and is kept in
``DATA_DIR/models.json`` (mode 600, written through a temporary file); no answer and no log
line holds one. A local server's address typed in the app is called only over http(s), on a
public or a home network address, never the server's own (loopback), a link-local one (the
cloud's metadata service) or a multicast one, checked at every connection; its error bodies
are never repeated.
"""

from __future__ import annotations

import asyncio
import ipaddress
import json
import logging
import os
import re
import secrets
import tempfile
import threading
from collections.abc import Callable
from dataclasses import dataclass, replace
from datetime import UTC, datetime
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit, urlunsplit

import httpcore
import httpx
from pydantic import SecretStr

from lineup_agent import dev_providers
from lineup_agent.agent import Brain
from lineup_agent.config import CHATGPT_ENGINE, COPILOT_ENGINE, Settings
from lineup_agent.engine import (
    ClaudeCodeEngine,
    EngineNeedsLogin,
    EngineNotReady,
    NoApi,
    SubscriptionUnavailable,
    sdk_installed,
)
from lineup_agent.engine_cli import CLAUDE_CODE, Program
from lineup_agent.engines import SIGN_IN_PLANS, PlanEngine, config_dir, program_for
from lineup_agent.llm import (
    ANTHROPIC,
    CUSTOM,
    DEFAULT_ANTHROPIC_MODEL,
    GITHUB_COPILOT,
    OPENAI_COMPATIBLE,
    PROVIDERS,
    LLMError,
    build_llm_client,
    needs_key,
)
from lineup_agent.model_roles import Background, Role

log = logging.getLogger(__name__)

MODELS_FILE = "models.json"
SERVER = "server"
API = "api"
CLAUDE_PLAN = "subscription"
ENGINES = (API, CLAUDE_PLAN, *SIGN_IN_PLANS)
# Providers whose address the user types (a server of their own); the others are called at
# their usual address only.
LOCAL = ("ollama", "lmstudio", CUSTOM)
NAMES = {
    ANTHROPIC: "Anthropic (Claude)",
    "openai": "OpenAI",
    "mistral": "Mistral",
    "groq": "Groq",
    "openrouter": "OpenRouter",
    "gemini": "Google Gemini",
    "opencode": "OpenCode",
    "ollama": "Ollama",
    "lmstudio": "LM Studio",
    GITHUB_COPILOT: "GitHub Copilot",
    CUSTOM: "OpenAI-compatible",
}
MAX_MODELS = 20
TEST_SECONDS = 60.0
TEST_TOKENS = 2048
PLAN_TEST_SECONDS = 120.0
_ID = re.compile(r"\Amdl_[0-9a-f]{8}\Z")
_MODEL = re.compile(r"\A[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,199}\Z")
_SECRET = re.compile(r"\A[\x21-\x7e]{8,4096}\Z")


class ModelError(Exception):
    """A change the hub answers with an error code (hub_models.py)."""

    def __init__(self, status: int, code: str, detail: str, field: str | None = None) -> None:
        super().__init__(detail)
        self.status, self.code, self.detail, self.field = status, code, detail, field


@dataclass(frozen=True)
class ModelSpec:
    id: str
    provider: str
    engine: str
    model: str
    source: str = "app"
    label: str = ""
    base_url: str | None = None
    api_key: SecretStr | None = None
    token: SecretStr | None = None
    created_at: str = ""

    @property
    def typed_url(self) -> bool:
        """An address typed in the app: guarded at every connection."""
        return self.source == "app" and self.base_url is not None

    @property
    def shown_label(self) -> str:
        if self.label:
            return self.label
        return f"{NAMES.get(self.provider, self.provider)} {self.model}".strip()

    def same_as(self, other: ModelSpec) -> bool:
        return (self.provider, self.engine, self.model, self.base_url) == (
            other.provider,
            other.engine,
            other.model,
            other.base_url,
        )


def env_spec(settings: Settings) -> ModelSpec:
    """The model of .env, as the list shows it."""
    model = settings.llm_model
    if settings.engine != API:
        model = settings.subscription_model or settings.llm_model
    return ModelSpec(
        id=SERVER,
        provider=settings.llm_provider,
        engine=settings.engine,
        model=model,
        source="server",
        base_url=settings.llm_base_url,
        api_key=settings.llm_api_key,
        token=settings.claude_code_oauth_token,
    )


# --- Addresses typed in the app ----------------------------------------------------------------


async def lan_addresses(host: str, port: int) -> list[str]:
    """The addresses of a model server typed in the app, each a public or a home network one;
    ``dev_providers.HostNotAllowed`` otherwise, its reason never naming an address."""
    try:
        ipaddress.ip_address(host)
        addresses = [host]
    except ValueError:
        try:
            addresses = await dev_providers.resolve(host, port)
        except OSError as exc:
            raise dev_providers.HostNotAllowed(f"{host} could not be resolved") from exc
    if not addresses:
        raise dev_providers.HostNotAllowed(f"{host} could not be resolved")
    for address in addresses:
        if (why := dev_providers.address_refused(address, True)) is not None:
            if _loopback(address):
                raise dev_providers.HostNotAllowed(LOOPBACK_REFUSED.format(host))
            raise dev_providers.HostNotAllowed(f"{host} is {why}: the server never calls it")
    return addresses


# Said in the app's language through hub_messages.py: keep the two in step.
LOOPBACK_REFUSED = (
    "{} is the server itself: type the model server's container name, such as "
    "http://ollama:11434, or host.docker.internal for a model on the server's host."
)


def _loopback(address: str) -> bool:
    try:
        ip = ipaddress.ip_address(address.split("%")[0])
    except ValueError:
        return False
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped is not None:
        ip = ip.ipv4_mapped
    return ip.is_loopback


def public_url(url: str | None) -> str | None:
    """An address as the apps may see it: scheme, host, port and path, without a login, a
    query or a fragment (.env's LLM_BASE_URL may carry a key in any of them)."""
    if not url:
        return None
    try:
        parts = urlsplit(url)
        port = parts.port
    except ValueError:
        return None
    if not parts.scheme or not parts.hostname:
        return None
    host = parts.hostname
    if ":" in host:
        host = f"[{host}]"
    netloc = f"{host}:{port}" if port is not None else host
    return urlunsplit((parts.scheme, netloc, parts.path, "", ""))


class _LanBackend(dev_providers.GuardedBackend):
    async def connect_tcp(
        self,
        host: str,
        port: int,
        timeout: float | None = None,  # noqa: ASYNC109 - httpcore's own signature
        local_address: str | None = None,
        socket_options: Any = None,
    ) -> httpcore.AsyncNetworkStream:
        try:
            addresses = await lan_addresses(host, port)
        except dev_providers.HostNotAllowed as exc:
            raise httpcore.ConnectError(str(exc)) from exc
        failed: Exception | None = None
        for address in addresses:
            try:
                return await self.inner.connect_tcp(
                    address, port, timeout, local_address, socket_options
                )
            except httpcore.ConnectError as exc:
                failed = exc
        raise failed or httpcore.ConnectError(f"{host} could not be reached")


class _LanTransport(httpx.AsyncHTTPTransport):
    def __init__(self) -> None:
        # No proxy from the environment: a proxy would connect where nothing was checked.
        super().__init__(trust_env=False)
        ssl_context = self._pool._ssl_context  # type: ignore[union-attr]
        self._pool = httpcore.AsyncConnectionPool(
            ssl_context=ssl_context, network_backend=_LanBackend(True)
        )


def lan_http(timeout: float = 120.0) -> httpx.AsyncClient:
    """The client a model server typed in the app is called through: each connection
    checked, no redirect, no proxy."""
    return httpx.AsyncClient(
        transport=_LanTransport(), trust_env=False, follow_redirects=False, timeout=timeout
    )


def base_url_field(value: Any) -> str:
    """A model server's address as typed: http(s), a host, no login, query or fragment."""
    if not isinstance(value, str) or not value.strip():
        raise ModelError(422, "invalid", "base_url is required for this provider.", "base_url")
    url = value.strip().rstrip("/")
    try:
        parts = urlsplit(url)
        parts.port  # noqa: B018 - raises on a port that isn't a number
    except ValueError as exc:
        raise ModelError(422, "invalid", "base_url is not an address.", "base_url") from exc
    if (
        len(url) > 500
        or parts.scheme not in ("http", "https")
        or not parts.hostname
        or parts.username
        or parts.password
        or parts.query
        or parts.fragment
    ):
        raise ModelError(
            422,
            "invalid",
            "base_url is an http(s) address such as http://192.168.1.50:11434/v1.",
            "base_url",
        )
    return url


async def check_base_url(url: str) -> None:
    parts = urlsplit(url)
    port = parts.port or (443 if parts.scheme == "https" else 80)
    try:
        await lan_addresses(parts.hostname or "", port)
    except dev_providers.HostNotAllowed as exc:
        raise ModelError(422, "invalid", str(exc), "base_url") from None


# --- The file ---------------------------------------------------------------------------------


class ModelStore:
    """``models.json``: the models added in the app, the one picked and whether .env's is
    turned off, written whole through a temporary file, mode 600."""

    def __init__(self, path: Path) -> None:
        self.path = path
        self._lock = threading.RLock()
        self.models: list[ModelSpec] = []
        self.active = SERVER
        self.server_off = False
        # The background role's model; None follows the chat's (a file without roles too).
        self.background: str | None = None
        self._read()

    def _read(self) -> None:
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            return
        except (OSError, ValueError) as exc:
            log.warning("Models file %s unreadable (%s): .env's model only", self.path, exc)
            return
        if not isinstance(data, dict):
            return
        for item in data.get("models") or []:
            try:
                self.models.append(_from_json(item))
            except (KeyError, TypeError, ValueError):
                log.warning("A model of %s is unreadable: skipped", self.path)
        active = data.get("active")
        if isinstance(active, str) and any(m.id == active for m in self.models):
            self.active = active
        self.server_off = data.get("server_off") is True
        roles = data.get("roles")
        background = roles.get("background") if isinstance(roles, dict) else None
        if background == SERVER or any(m.id == background for m in self.models):
            self.background = background

    def save(self) -> None:
        with self._lock:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            data = {
                "active": self.active,
                "server_off": self.server_off,
                "roles": {"background": self.background},
                "models": [_to_json(m) for m in self.models],
            }
            handle, temporary = tempfile.mkstemp(dir=self.path.parent, prefix=".models-")
            try:
                with os.fdopen(handle, "w", encoding="utf-8") as file:
                    json.dump(data, file, ensure_ascii=False, indent=1)
                    file.flush()
                    os.fsync(file.fileno())
                os.chmod(temporary, 0o600)
                os.replace(temporary, self.path)
            except BaseException:
                Path(temporary).unlink(missing_ok=True)
                raise


def _secret_value(secret: SecretStr | None) -> str | None:
    return secret.get_secret_value() if secret is not None else None


def _to_json(spec: ModelSpec) -> dict[str, Any]:
    return {
        "id": spec.id,
        "provider": spec.provider,
        "engine": spec.engine,
        "model": spec.model,
        "label": spec.label,
        "base_url": spec.base_url,
        "api_key": _secret_value(spec.api_key),
        "token": _secret_value(spec.token),
        "created_at": spec.created_at,
    }


def _from_json(item: dict[str, Any]) -> ModelSpec:
    if not _ID.fullmatch(item["id"]) or item["provider"] not in PROVIDERS:
        raise ValueError("unknown model")
    if item["engine"] not in ENGINES:
        raise ValueError("unknown engine")
    key, token = item.get("api_key"), item.get("token")
    return ModelSpec(
        id=item["id"],
        provider=item["provider"],
        engine=item["engine"],
        model=str(item.get("model") or ""),
        label=str(item.get("label") or ""),
        base_url=item.get("base_url") or None,
        api_key=SecretStr(key) if key else None,
        token=SecretStr(token) if token else None,
        created_at=str(item.get("created_at") or ""),
    )


# --- Who answers --------------------------------------------------------------------------------


def plan_engine(spec: ModelSpec, settings: Settings) -> PlanEngine:
    """The plan's engine of a model added in the app: the same program, the same Claude
    Code folder and the same ChatGPT or GitHub login as .env's."""
    if plan := SIGN_IN_PLANS.get(spec.engine):
        if not plan.installed():
            raise ModelError(
                409,
                "not_available",
                f'{plan.name} needs the "subscription" extra on the server.',
                "engine",
            )
        return plan.build(settings, spec.model)
    if not sdk_installed():
        raise ModelError(
            409,
            "not_available",
            'Claude on a Claude plan needs the "subscription" extra on the server.',
            "engine",
        )
    token = _secret_value(spec.token)
    if not token:
        raise ModelError(422, "invalid", "token is required for a Claude plan.", "token")
    return ClaudeCodeEngine(
        model=spec.model,
        token=token,
        config_dir=config_dir(settings),
        program=program_for(settings, CLAUDE_CODE),
    )


def app_brain(spec: ModelSpec, settings: Settings) -> Brain:
    """Who answers with a model added in the app."""
    key = _secret_value(spec.api_key)
    displays = frozenset(settings.subscription_displays)
    if spec.engine == API:
        http = lan_http() if spec.typed_url else None
        llm = build_llm_client(spec.provider, key, spec.base_url, http=http, quiet=spec.typed_url)
        return Brain(llm, spec.model, None, displays, True)
    engine = plan_engine(spec, settings)
    llm = build_llm_client(spec.provider, key) if key else NoApi()
    return Brain(llm, spec.model, engine, displays, api_fallback=key is not None)


# --- The list, as the app sees it and changes it ----------------------------------------------


def provider_engines(provider: str) -> list[str]:
    if provider == ANTHROPIC:
        return [API, CLAUDE_PLAN] if sdk_installed() else [API]
    if provider == "openai":
        return [API, CHATGPT_ENGINE]
    if provider == GITHUB_COPILOT:
        return [COPILOT_ENGINE] if SIGN_IN_PLANS[COPILOT_ENGINE].installed() else []
    return [API]


def model_required(provider: str) -> bool:
    return provider not in (ANTHROPIC, GITHUB_COPILOT)


def providers_json() -> list[dict[str, Any]]:
    out = []
    for provider in PROVIDERS:
        if not provider_engines(provider):
            continue
        endpoint = OPENAI_COMPATIBLE.get(provider)
        out.append(
            {
                "id": provider,
                "name": NAMES.get(provider, provider),
                "engines": provider_engines(provider),
                "needs_key": needs_key(provider),
                "local": provider in LOCAL,
                "default_url": endpoint.base_url if endpoint and provider in LOCAL else None,
                "model_required": model_required(provider),
                "default_model": DEFAULT_ANTHROPIC_MODEL if provider == ANTHROPIC else None,
            }
        )
    return out


class ModelsRuntime:
    """The list (.env's model first), the one picked, and the agent it is handed to."""

    def __init__(
        self,
        settings: Settings,
        store: ModelStore,
        server_brain: Brain,
        apply: Callable[[Brain], None],
        builder: Callable[[ModelSpec, Settings], Brain] = app_brain,
        clock: Callable[[], datetime] = lambda: datetime.now(UTC),
    ) -> None:
        self.settings = settings
        self.store = store
        self.server_brain = server_brain
        self._apply = apply
        self._builder = builder
        self._clock = clock
        self._lock = asyncio.Lock()
        # One brain per model added in the app, shared by the chat and the background.
        self._brains: dict[str, Brain] = {}
        self._paused = False
        self._unusable: set[str] = set()
        self._programs: list[Program] = []

    def _brain(self, spec: ModelSpec) -> Brain:
        if spec.id == SERVER:
            return self.server_brain
        if spec.id not in self._brains:
            self._brains[spec.id] = self._builder(spec, self.settings)
        return self._brains[spec.id]

    @property
    def background(self) -> str | None:
        """The background role's model as the app set it; None follows the chat's."""
        return self.store.background

    def background_role(self) -> Role | None:
        """The model the server's own calls go to now (model_roles.Background reads it at
        each call); None for .env's: the Models feature off, or .env's picked."""
        if self._paused:
            return None
        model_id = self.store.background or self.store.active
        spec = self.find(model_id)
        if spec is None or spec.id == SERVER:
            return None
        try:
            brain = self._brain(spec)
        except (ModelError, ValueError) as exc:
            if spec.id not in self._unusable:
                self._unusable.add(spec.id)
                log.warning("The background model %s can't answer (%s): .env's does", spec.id, exc)
            return None
        return Role(spec.id, spec.provider, brain)

    async def set_background(self, model_id: str | None) -> None:
        """The background role given a model of the list (on), or back to the chat's."""
        if model_id is not None:
            spec = self.find(model_id)
            if spec is None:
                raise ModelError(404, "not_found", "No such model.", "background")
            if spec.id == SERVER and self.server_off:
                raise ModelError(
                    409, "off", "The server's model is turned off: turn it on first.", "background"
                )
            if spec.id != SERVER:
                try:
                    self._brain(spec)
                except ValueError as exc:
                    raise ModelError(409, "not_available", str(exc), "background") from None
        async with self._lock:
            self.store.background = model_id
            self.store.save()
        log.info("Background work: %s", model_id or "the chat's model")

    @property
    def server(self) -> ModelSpec:
        return env_spec(self.settings)

    @property
    def models(self) -> list[ModelSpec]:
        return [self.server, *self.store.models]

    @property
    def active(self) -> str:
        return self.store.active

    def find(self, model_id: str) -> ModelSpec | None:
        return next((m for m in self.models if m.id == model_id), None)

    @property
    def server_off(self) -> bool:
        """.env's model turned off in the app: not offered, unless it is the one answering
        (the model picked could not answer at startup)."""
        return self.store.server_off and self.store.active != SERVER

    def start(self) -> None:
        """At startup, and when the Models feature is turned on again: the model picked
        answers, or .env's when it can't, even turned off."""
        self._paused = False
        spec = self.find(self.store.active)
        if spec is None or spec.id == SERVER:
            self._apply(self.server_brain)
            return
        try:
            self._apply(self._brain(spec))
            log.info("model: %s (%s) picked in the app", spec.model or "plan default", spec.engine)
        except (ModelError, ValueError) as exc:
            log.warning("The model picked in the app can't answer (%s): .env's answers", exc)
            self.store.active = SERVER
            self._apply(self.server_brain)

    def pause(self) -> None:
        """The Models feature turned off: .env's model answers from the next turn; the model
        picked stays in models.json for when it is turned on again."""
        self._paused = True
        self._apply(self.server_brain)
        log.info("Models turned off in the app: .env's model answers")

    def model_json(self, spec: ModelSpec) -> dict[str, Any]:
        signed_in: bool | None = None
        if plan := SIGN_IN_PLANS.get(spec.engine):
            signed_in = plan.signed_in(self.settings)
        elif spec.engine == CLAUDE_PLAN:
            signed_in = spec.token is not None
        return {
            "id": spec.id,
            "label": spec.shown_label,
            "provider": spec.provider,
            "provider_name": NAMES.get(spec.provider, spec.provider),
            "engine": spec.engine,
            "model": spec.model or None,
            "base_url": public_url(spec.base_url),
            "source": spec.source,
            "active": spec.id == self.store.active,
            "has_api_key": spec.api_key is not None,
            "signed_in": signed_in,
            "removable": spec.source == "app",
            "off": spec.id == SERVER and self.server_off,
        }

    def list_json(self) -> dict[str, Any]:
        return {
            "active": self.store.active,
            # Who does what: an app that reads no roles shows only the chat's model.
            "roles": {"chat": self.store.active, "background": self.store.background},
            "providers": providers_json(),
            "models": [self.model_json(m) for m in self.models],
        }

    async def parse(self, body: dict[str, Any]) -> ModelSpec:
        """A model as the app describes it, checked; not kept."""
        provider = body.get("provider")
        if provider not in PROVIDERS:
            raise ModelError(422, "invalid", "provider is not one this server knows.", "provider")
        engines = provider_engines(provider)
        if not engines:
            raise ModelError(
                409,
                "not_available",
                f'{NAMES[provider]} needs the "subscription" extra on the server.',
                "provider",
            )
        engine = body.get("engine") or API
        if engine == API and API not in engines:
            # An app older than this plan knows none of its engines and sends "api": the
            # provider has one way to answer, so that one is meant.
            engine = engines[0]
        if engine not in engines:
            raise ModelError(
                422, "invalid", f"engine must be one of: {', '.join(engines)}.", "engine"
            )
        model = _text(body, "model", 200)
        if model and not _MODEL.fullmatch(model):
            raise ModelError(422, "invalid", "model is a model's name, such as gpt-5.", "model")
        api_key = _secret(body, "api_key")
        token = _secret(body, "token")
        base_url = None
        if provider in LOCAL and (body.get("base_url") or provider == CUSTOM):
            base_url = base_url_field(body.get("base_url"))
            await check_base_url(base_url)
        elif body.get("base_url"):
            raise ModelError(
                422, "invalid", "This provider is called at its own address.", "base_url"
            )
        if provider in ("ollama", "lmstudio") and base_url is None:
            # Its usual address is the server's own loopback, which an app may not point at.
            raise ModelError(422, "invalid", "base_url is required for this provider.", "base_url")
        if engine == API:
            if needs_key(provider) and api_key is None:
                raise ModelError(422, "invalid", "api_key is required.", "api_key")
            token = None
        elif engine == CLAUDE_PLAN and token is None:
            raise ModelError(422, "invalid", "token is required for a Claude plan.", "token")
        elif engine in SIGN_IN_PLANS:
            token = None
        if provider == GITHUB_COPILOT and api_key is not None:
            raise ModelError(
                422, "invalid", "GitHub Copilot takes no API key: it signs in.", "api_key"
            )
        if not model:
            if provider == ANTHROPIC:
                model = DEFAULT_ANTHROPIC_MODEL
            elif not (engine in SIGN_IN_PLANS and api_key is None):
                # On such a plan alone Codex and Copilot pick the plan's own model.
                raise ModelError(422, "invalid", "model is required.", "model")
        label = _text(body, "label", 60) or ""
        return ModelSpec(
            id="",
            provider=provider,
            engine=engine,
            model=model or "",
            label=label,
            base_url=base_url,
            api_key=api_key,
            token=token,
        )

    async def add(self, body: dict[str, Any]) -> ModelSpec:
        spec = await self.parse(body)
        async with self._lock:
            if len(self.store.models) >= MAX_MODELS:
                raise ModelError(409, "too_many", f"At most {MAX_MODELS} models.")
            if any(spec.same_as(m) for m in self.models):
                raise ModelError(409, "exists", "This model is in the list already.")
            spec = replace(
                spec,
                id=f"mdl_{secrets.token_hex(4)}",
                created_at=self._clock().isoformat(timespec="seconds"),
            )
            self.store.models.append(spec)
            self.store.save()
        log.info("Model %s added (%s, %s)", spec.id, spec.provider, spec.engine)
        return spec

    async def remove(self, model_id: str) -> None:
        """A model added in the app, gone with its key. The one answering removed, .env's
        answers again, turned on if it was off: nothing else can."""
        if model_id == SERVER:
            await self.turn_server(False)
            return
        async with self._lock:
            kept = [m for m in self.store.models if m.id != model_id]
            if len(kept) == len(self.store.models):
                return
            self.store.models = kept
            self._brains.pop(model_id, None)
            if self.store.background == model_id:
                self.store.background = None
            if self.store.active == model_id:
                self.store.active = SERVER
                self.store.server_off = False
                self._apply(self.server_brain)
            self.store.save()
        log.info("Model %s removed", model_id)

    async def turn_server(self, on: bool) -> None:
        """.env's model turned off or on again. Its settings live in .env, so the app can't
        remove it; off, it can't be picked, and it can't be turned off while it answers."""
        async with self._lock:
            if not on and self.store.active == SERVER:
                raise ModelError(
                    409, "answering", "The server's model answers now: pick another model first."
                )
            self.store.server_off = not on
            if not on and self.store.background == SERVER:
                self.store.background = None
            self.store.save()
        log.info(".env's model turned %s in the app", "on" if on else "off")

    async def pick(self, model_id: str) -> ModelSpec:
        spec = self.find(model_id)
        if spec is None:
            raise ModelError(404, "not_found", "No such model.")
        if spec.id == SERVER and self.server_off:
            raise ModelError(409, "off", "The server's model is turned off: turn it on first.")
        async with self._lock:
            try:
                brain = self._brain(spec)
            except ValueError as exc:
                raise ModelError(409, "not_available", str(exc)) from None
            self._apply(brain)
            self.store.active = spec.id
            self.store.save()
        log.info("Model %s picked: it answers from the next turn", spec.id)
        return spec

    async def test(self, spec: ModelSpec) -> dict[str, Any]:
        """One short question to the model: ``{"ok": true}``, or why not."""
        try:
            brain = self.server_brain if spec.id == SERVER else self._builder(spec, self.settings)
        except ModelError as exc:
            return {"ok": False, "error": exc.code, "detail": exc.detail}
        except ValueError as exc:
            return {"ok": False, "error": "invalid", "detail": str(exc)}
        system = "You check a connection. Answer with the single word OK."
        question = "Say OK."
        plan = getattr(brain.engine, "plan", "")
        signed_out = {"ok": False, "error": "sign_in", "detail": f"Sign in to {plan} first."}
        try:
            if brain.engine is not None:
                engine: Any = brain.engine
                if getattr(engine, "signed_in", True) is False:
                    return signed_out
                await engine.settle()
                if why := engine.not_ready():
                    return {"ok": False, "error": "installing", "detail": str(why)}
                async with asyncio.timeout(PLAN_TEST_SECONDS):
                    await engine.complete(system, question)
            else:
                async with asyncio.timeout(TEST_SECONDS):
                    await brain.llm.create(
                        model=brain.model,
                        # A reasoning model spends its first tokens thinking, and OpenAI
                        # refuses a request it can't finish thinking about.
                        max_tokens=TEST_TOKENS,
                        system=system,
                        messages=[{"role": "user", "content": question}],
                    )
        except TimeoutError:
            return {"ok": False, "error": "timeout", "detail": "The model did not answer in time."}
        except EngineNeedsLogin:
            return signed_out
        except EngineNotReady as exc:
            return {"ok": False, "error": "installing", "detail": str(exc)}
        except SubscriptionUnavailable as exc:
            return {"ok": False, "error": "unavailable", "detail": str(exc)}
        except LLMError as exc:
            return {"ok": False, "error": "refused", "detail": refusal(exc)}
        return {"ok": True}

    def start_programs(self) -> None:
        """At startup: the programs of the models picked in the app, for the chat and for the
        background, installed or checked before the first message needs them."""
        for model_id in {self.store.active, self.store.background}:
            spec = self.find(model_id) if model_id else None
            if spec is None or spec.id == SERVER or spec.engine == API:
                continue
            plan = SIGN_IN_PLANS.get(spec.engine)
            if plan.installed() if plan else sdk_installed():
                program = program_for(self.settings, plan.cli if plan else CLAUDE_CODE)
                program.start()
                self._programs.append(program)

    async def stop_programs(self) -> None:
        for program in self._programs:
            await program.stop()

    async def sign_in(self, model_id: str) -> dict[str, Any]:
        """The device code of a model on a ChatGPT or GitHub Copilot plan: the address and the
        code to type there, or that the server is signed in already."""
        spec = self.find(model_id)
        if spec is None:
            raise ModelError(404, "not_found", "No such model.")
        plan = SIGN_IN_PLANS.get(spec.engine)
        if plan is None:
            raise ModelError(
                409, "not_available", "Only a ChatGPT or GitHub Copilot plan signs in here."
            )
        engine = plan.build(self.settings, spec.model)
        if engine.signed_in:
            return {"signed_in": True}
        await engine.settle()
        if why := engine.not_ready():
            raise ModelError(409, "installing", str(why))
        login = await engine.sign_in()
        if not login.url:
            raise ModelError(502, "upstream", f"The sign-in could not start: {login.error}")
        return {"signed_in": False, "url": login.url, "code": login.code}


def refusal(exc: LLMError) -> str:
    """Why a provider refused the test, with nothing of its answer but its own message; the
    hub says it in the app's language (hub_messages.py)."""
    if not exc.status:
        return str(exc)
    refused = exc.status == 401
    what = "This key isn't accepted." if refused else f"The provider answered {exc.status}."
    says = "The provider says" if refused else "It says"
    return f"{what} {says}: {exc.reason}" if exc.reason else what


def _text(body: dict[str, Any], key: str, limit: int) -> str | None:
    value = body.get(key)
    if value is None:
        return None
    if not isinstance(value, str):
        raise ModelError(422, "invalid", f"{key} must be a string.", key)
    text = " ".join(value.split())
    if len(text) > limit:
        raise ModelError(422, "invalid", f"{key} is too long (at most {limit} characters).", key)
    return text or None


def _secret(body: dict[str, Any], key: str) -> SecretStr | None:
    value = body.get(key)
    if value is None or value == "":
        return None
    if not isinstance(value, str) or not _SECRET.fullmatch(value.strip()):
        raise ModelError(422, "invalid", f"{key} is not a key this server can keep.", key)
    return SecretStr(value.strip())


_OFF_NOTE = {
    "en": "When off, the server's model answers: {model}.",
    "fr": "Une fois désactivé, le modèle du serveur répond : {model}.",
    "es": "Si se desactiva, responde el modelo del servidor: {model}.",
    "zh": "关闭后，由服务器的模型回答：{model}。",
}


def off_note(settings: Settings, language: str) -> str:
    """The Models feature's row in the app's Features list: who answers once it is off."""
    words = _OFF_NOTE.get(language) or _OFF_NOTE["en"]
    return words.format(model=env_spec(settings).shown_label)


def open_models(
    settings: Settings,
    server_brain: Brain,
    apply: Callable[[Brain], None],
    background: Background | None = None,
) -> ModelsRuntime:
    runtime = ModelsRuntime(
        settings, ModelStore(Path(settings.data_dir) / MODELS_FILE), server_brain, apply
    )
    runtime.start()
    if background is not None:
        background.follow(runtime.background_role)
    return runtime
