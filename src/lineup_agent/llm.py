"""The language model behind the agent, behind one small interface.

The agent loop, the conversation memory and the tools all speak one message format: the
Messages format (a list of ``{"role", "content"}`` messages whose content is a string or
a list of blocks: ``text``, ``tool_use``, ``tool_result``, and ``image`` or ``document``
for the files the user sends or a tool returns). A provider takes a request in
that format and returns an :class:`LLMResponse` in that format, so nothing else in the
code depends on a vendor SDK.

Two clients are shipped:

- :class:`AnthropicClient`, the Messages API as it is;
- :class:`OpenAICompatibleClient`, the Chat Completions API that OpenAI, Mistral, Groq,
  OpenRouter, Gemini and local servers (Ollama, LM Studio, llama.cpp, vLLM) all speak.
  :data:`OPENAI_COMPATIBLE` lists the ones known by name; any other server works with
  ``LLM_PROVIDER=openai-compatible`` and ``LLM_BASE_URL``.

To add a provider with another API, write a class with an async
``create(**kwargs) -> LLMResponse`` that converts ``system``, ``tools`` (``name``,
``description``, ``input_schema``) and ``messages`` to the vendor's format and the answer
back, map its stop reason to ``end_turn`` / ``tool_use`` / ``max_tokens``, then make
:func:`build_llm_client` return it. See AGENTS.md.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from typing import Any, Protocol

import httpx

from lineup_agent.pdf_reading import MAX_SCANS, messages_without_pdfs
from lineup_agent.sign_ins import REFUSED, fingerprint

ANTHROPIC = "anthropic"
DEFAULT_ANTHROPIC_MODEL = "claude-sonnet-5-6"
DEFAULT_ANTHROPIC_SEARCH_MODEL = "claude-haiku-5-5"
CUSTOM = "openai-compatible"


@dataclass(frozen=True)
class Endpoint:
    base_url: str
    # Local servers take any key, or none.
    needs_key: bool = True
    # The pictures one request may hold, where the provider sets a low limit.
    max_images: int = MAX_SCANS


# Chat Completions endpoints known by name. Model names change often and differ from one
# to the next, so none is assumed: LLM_MODEL is required for all of them.
OPENAI_COMPATIBLE: dict[str, Endpoint] = {
    "openai": Endpoint("https://api.openai.com/v1"),
    "mistral": Endpoint("https://api.mistral.ai/v1", max_images=8),
    "groq": Endpoint("https://api.groq.com/openai/v1", max_images=5),
    "openrouter": Endpoint("https://openrouter.ai/api/v1"),
    "gemini": Endpoint("https://generativelanguage.googleapis.com/v1beta/openai"),
    # OpenCode Console's pay-as-you-go API, which serves its text models in this format whoever
    # makes them. Never its Go plan's address: that one is for coding agents (docs/models.md).
    "opencode": Endpoint("https://opencode.ai/inference/openai/v1"),
    "ollama": Endpoint("http://localhost:11434/v1", needs_key=False),
    "lmstudio": Endpoint("http://localhost:1234/v1", needs_key=False),
}
# A plan without an API of its own: only ENGINE=copilot-subscription answers with it
# (engine_copilot.py), never a key.
GITHUB_COPILOT = "github-copilot"
PROVIDERS = (ANTHROPIC, *OPENAI_COMPATIBLE, GITHUB_COPILOT, CUSTOM)
# Providers that run the server-side web search tool used by tools/web.py.
WEB_SEARCH_PROVIDERS = {ANTHROPIC}
# Those that search in a call of their own instead (tools/provider_search.py).
SEARCH_APIS = frozenset({"openai", "openrouter", "gemini", "mistral"})
# Providers whose client sends a PDF to the model as a document; the OpenAI-compatible
# client sends its text, and its scanned pages as pictures (pdf_reading.py).
DOCUMENT_PROVIDERS = {ANTHROPIC}
# On a block of an answer: what its provider wants back as it gave it, and who it was
# ({"at": its address, "model", "call": {...}, "message": {...}}). Gemini 3 signs its tool calls
# (extra_content.google.thought_signature) and refuses the next request of the turn without
# the signature; OpenRouter gives a message's reasoning_details for the same reason. Sent back
# to that provider's same model only: another one, picked in the middle of a conversation,
# never sees it.
VENDOR = "vendor"
CALL_EXTRAS = ("extra_content",)
MESSAGE_EXTRAS = ("extra_content", "reasoning_details")


def needs_key(provider: str) -> bool:
    if provider in (CUSTOM, GITHUB_COPILOT):
        return False
    return provider == ANTHROPIC or OPENAI_COMPATIBLE[provider].needs_key


class LLMError(Exception):
    """The provider refused the request or answered something unusable. ``status`` is its HTTP
    answer's, ``reason`` what it says of it, when there are any."""

    def __init__(self, text: str = "", *, status: int = 0, reason: str = "") -> None:
        super().__init__(text)
        self.status, self.reason = status, reason


def said_by_provider(body: object) -> str:
    """The message in a provider's error, whichever shape it has; "" when it has none."""
    if isinstance(body, list) and body:
        return said_by_provider(body[0])
    if isinstance(body, str):
        return " ".join(body.split())[:300]
    if not isinstance(body, dict):
        return ""
    found = (said_by_provider(body.get(name)) for name in ("error", "message", "detail"))
    return next((text for text in found if text), "")


@dataclass
class LLMResponse:
    # "end_turn", "tool_use", "max_tokens", or "pause_turn" (a server-side tool such as
    # web search paused and must be sent back unchanged).
    stop_reason: str
    content: list[dict[str, Any]] = field(default_factory=list)


class LLMClient(Protocol):
    """Accepts ``model``, ``max_tokens``, ``system`` (text, or text blocks), ``tools``,
    ``messages`` and, optionally, ``tool_choice`` (``{"type": "none"}``). Blocks may carry
    a ``cache_control`` marker, which a provider without prompt caching ignores."""

    async def create(self, **kwargs: Any) -> LLMResponse: ...


class AnthropicClient:
    def __init__(self, api_key: str) -> None:
        from anthropic import AsyncAnthropic

        sdk = AsyncAnthropic(api_key=api_key)
        self._key = fingerprint(api_key)
        self._messages = sdk.messages
        # The Files API, for the code execution sandbox (tools/code_runner.py); None with
        # an SDK too old to have it, and run_code is then off.
        self.files = getattr(sdk, "files", None)

    async def create(self, **kwargs: Any) -> LLMResponse:
        from anthropic import APIError, APIStatusError

        kwargs["messages"] = without_vendor(kwargs["messages"])
        try:
            response = await self._messages.create(**kwargs)
        except APIStatusError as exc:
            if exc.status_code == 401:
                REFUSED.refused(self._key)
            # The API says why (a wrong key, an unknown model, no credit), never the key.
            raise LLMError(
                f"Anthropic's API answered {exc.status_code}: {exc.message}",
                status=exc.status_code,
                reason=said_by_provider(exc.body),
            ) from exc
        except APIError as exc:
            raise LLMError(f"Anthropic's API can't be reached: {type(exc).__name__}") from exc
        REFUSED.worked(self._key)
        return LLMResponse(
            stop_reason=response.stop_reason or "end_turn",
            content=[block.model_dump(exclude_none=True) for block in response.content],
        )


class OpenAICompatibleClient:
    """Chat Completions over plain HTTP: no vendor SDK, any server that speaks it."""

    def __init__(
        self,
        base_url: str,
        api_key: str | None = None,
        *,
        timeout: float = 120.0,
        http: httpx.AsyncClient | None = None,
        quiet: bool = False,
        max_images: int = MAX_SCANS,
    ) -> None:
        self._url = base_url.rstrip("/") + "/chat/completions"
        self._max_images = max_images
        self._headers = {"Authorization": f"Bearer {api_key}"} if api_key else {}
        self._key = fingerprint(api_key) if api_key else None
        self._http = http or httpx.AsyncClient(timeout=timeout)
        # A server typed in the app: its error bodies are never repeated, so the address
        # can't be used to read what another server on the network answers.
        self._quiet = quiet
        # OpenAI's own recent models refuse max_tokens; the other servers only know it.
        self._limit_key = "max_completion_tokens" if "api.openai.com" in base_url else "max_tokens"

    async def create(self, **kwargs: Any) -> LLMResponse:
        messages = await messages_without_pdfs(kwargs["messages"], self._max_images)
        body: dict[str, Any] = {
            "model": kwargs["model"],
            self._limit_key: kwargs["max_tokens"],
            "messages": to_chat_messages(
                kwargs.get("system"), messages, self._url, kwargs["model"]
            ),
        }
        if tools := kwargs.get("tools"):
            body["tools"] = [to_chat_tool(tool) for tool in tools]
            # {"type": "none"}: answer in words, as when the agent is out of tool rounds.
            if (kwargs.get("tool_choice") or {}).get("type") == "none":
                body["tool_choice"] = "none"
        response = await self._post(body)
        if response.status_code in UNSEEN and tools and _has_images(body["messages"]):
            # A model that doesn't see refuses the whole request: in a conversation it can
            # still answer, knowing what it wasn't shown. A call of the server's own, made to
            # look at the picture, fails instead.
            unseen = await self._post({**body, "messages": _without_images(body["messages"])})
            response = unseen if unseen.is_success else response
        if self._key is not None and response.status_code == 401:
            REFUSED.refused(self._key)
        elif self._key is not None and response.is_success:
            REFUSED.worked(self._key)
        if response.status_code >= 400:
            status = response.status_code
            if self._quiet:
                raise LLMError(f"The model server answered {status}.", status=status)
            # The body says why (unknown model, no tool support...), never the key.
            try:
                reason = said_by_provider(response.json())
            except ValueError:
                reason = ""
            raise LLMError(
                f"The model server answered {status}: {reason or response.text[:300]}",
                status=status,
                reason=reason,
            )
        try:
            choice = response.json()["choices"][0]
            return from_chat_choice(choice, self._url, kwargs["model"])
        except (ValueError, LookupError, TypeError, AttributeError) as exc:
            raise LLMError("The model server's answer isn't a chat completion.") from exc

    async def _post(self, body: dict[str, Any]) -> httpx.Response:
        try:
            return await self._http.post(self._url, json=body, headers=self._headers)
        except httpx.HTTPError as exc:
            raise LLMError(f"The model server can't be reached: {type(exc).__name__}") from exc


# How a server refuses a picture sent to a model that takes none.
UNSEEN = frozenset({400, 404, 415, 422})
UNSEEN_NOTE = (
    "[A picture was here and the model configured can't see pictures: say so plainly if the "
    "answer depends on it.]"
)


def _has_images(messages: list[dict[str, Any]]) -> bool:
    return any(
        part.get("type") == "image_url"
        for message in messages
        if isinstance(message.get("content"), list)
        for part in message["content"]
    )


def _without_images(messages: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The same messages in words only, as a model without sight takes them."""
    out = []
    for message in messages:
        content = message.get("content")
        if isinstance(content, list):
            words = [p["text"] if p.get("type") == "text" else UNSEEN_NOTE for p in content]
            message = {**message, "content": "\n".join(words)}
        out.append(message)
    return out


def without_vendor(messages: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The messages without what another provider asked to get back (VENDOR), which an API
    that checks its fields refuses."""
    out = []
    for message in messages:
        content = message["content"]
        if isinstance(content, list) and any(isinstance(b, dict) and VENDOR in b for b in content):
            kept = [
                {k: v for k, v in b.items() if k != VENDOR} if isinstance(b, dict) else b
                for b in content
            ]
            message = {**message, "content": kept}
        out.append(message)
    return out


def to_chat_tool(tool: dict[str, Any]) -> dict[str, Any]:
    if "input_schema" not in tool:
        # A provider's own server-side tool (e.g. Anthropic's web search) has no equivalent.
        raise LLMError(f"Tool {tool.get('name')!r} only exists at another provider.")
    return {
        "type": "function",
        "function": {
            "name": tool["name"],
            "description": tool.get("description", ""),
            "parameters": tool["input_schema"],
        },
    }


def to_chat_messages(
    system: str | list[dict[str, Any]] | None,
    messages: list[dict[str, Any]],
    at: str = "",
    model: str = "",
) -> list[dict[str, Any]]:
    """Messages format to Chat Completions: tool calls and results become their own shape.

    What only the Messages API knows is carried as well as the other format allows: cache
    markers are dropped, an image becomes an ``image_url`` data URL (for models that see),
    and an image inside a tool result follows it in a user message, as a tool message only
    holds text. A PDF is text and pictures by now (pdf_reading.py); a document of another
    kind becomes a note saying it can't be read. ``at`` and ``model``: where the request
    goes, which gets back what it asked to (VENDOR).
    """
    out: list[dict[str, Any]] = []
    if system:
        if not isinstance(system, str):
            system = "\n\n".join(block.get("text", "") for block in system)
        out.append({"role": "system", "content": system})
    for message in messages:
        role, content = message["role"], message["content"]
        if isinstance(content, str):
            out.append({"role": role, "content": content})
            continue
        if role == "assistant":
            texts = [block["text"] for block in content if block.get("type") == "text"]
            calls = [
                {
                    "id": block["id"],
                    "type": "function",
                    "function": {
                        "name": block["name"],
                        "arguments": json.dumps(block.get("input") or {}, ensure_ascii=False),
                    },
                    **_vendor(block, at, model, "call"),
                }
                for block in content
                if block.get("type") == "tool_use"
            ]
            entry: dict[str, Any] = {"role": "assistant", "content": "\n".join(texts) or None}
            for block in content:
                entry |= _vendor(block, at, model, "message")
            if calls:
                entry["tool_calls"] = calls
            out.append(entry)
            continue
        # Results must directly follow the assistant message that made the calls.
        seen: list[dict[str, Any]] = []
        for block in content:
            if block.get("type") == "tool_result":
                out.append(
                    {
                        "role": "tool",
                        "tool_call_id": block["tool_use_id"],
                        "content": _result_text(block),
                    }
                )
                inner = block.get("content")
                if isinstance(inner, list):
                    seen += [_image_part(b) for b in inner if b.get("type") == "image"]
        parts = [part for block in content if (part := _user_part(block)) is not None]
        if seen:
            parts = [{"type": "text", "text": "[Image returned by the tool above]"}, *seen, *parts]
        if not parts:
            continue
        if all(part["type"] == "text" for part in parts):
            out.append({"role": "user", "content": "\n".join(part["text"] for part in parts)})
        else:
            out.append({"role": "user", "content": parts})
    return out


def _vendor(block: dict[str, Any], at: str, model: str, what: str) -> dict[str, Any]:
    kept = block.get(VENDOR)
    if not at or not isinstance(kept, dict):
        return {}
    if (kept.get("at"), kept.get("model", "")) != (at, model):
        return {}
    given = kept.get(what)
    return dict(given) if isinstance(given, dict) else {}


def _given(value: dict[str, Any], names: tuple[str, ...]) -> dict[str, Any]:
    return {name: value[name] for name in names if value.get(name)}


def _image_part(block: dict[str, Any]) -> dict[str, Any]:
    source = block.get("source") or {}
    url = source.get("url") or f"data:{source.get('media_type')};base64,{source.get('data')}"
    return {"type": "image_url", "image_url": {"url": url}}


def _document_note(block: dict[str, Any]) -> str:
    name = block.get("title") or "A document"
    return (
        f"[{name}: a PDF this model can't read here; it can still be attached or passed to "
        "a tool by its name.]"
    )


def _user_part(block: dict[str, Any]) -> dict[str, Any] | None:
    kind = block.get("type")
    if kind == "text":
        return {"type": "text", "text": block["text"]}
    if kind == "image":
        return _image_part(block)
    if kind == "document":
        return {"type": "text", "text": _document_note(block)}
    return None


def _result_text(block: dict[str, Any]) -> str:
    content = block.get("content", "")
    if not isinstance(content, str):
        texts = []
        for part in content:
            if not isinstance(part, dict):
                continue
            if part.get("type") == "document":
                texts.append(_document_note(part))
            elif part.get("text"):
                texts.append(part["text"])
        content = "\n".join(texts)
    return f"Error: {content}" if block.get("is_error") else content


def from_chat_choice(choice: dict[str, Any], at: str = "", model: str = "") -> LLMResponse:
    """``at`` and ``model``: who answered, noted with what it wants back (VENDOR)."""
    message = choice["message"]
    content: list[dict[str, Any]] = []
    if text := (message.get("content") or "").strip():
        content.append({"type": "text", "text": text})
    for index, call in enumerate(message.get("tool_calls") or []):
        function = call["function"]
        try:
            args = json.loads(function.get("arguments") or "{}")
        except ValueError:
            args = {}
        block = {
            "type": "tool_use",
            # Some local servers leave the id out.
            "id": call.get("id") or f"call_{index}",
            "name": function["name"],
            "input": args if isinstance(args, dict) else {},
        }
        if extras := _given(call, CALL_EXTRAS):
            block[VENDOR] = {"at": at, "model": model, "call": extras}
        content.append(block)
    if content and (extras := _given(message, MESSAGE_EXTRAS)):
        kept = content[0].get(VENDOR, {})
        content[0][VENDOR] = {"at": at, "model": model, **kept, "message": extras}
    if any(block["type"] == "tool_use" for block in content):
        # Some servers say "stop" even when the answer holds tool calls.
        return LLMResponse("tool_use", content)
    stop = "max_tokens" if choice.get("finish_reason") == "length" else "end_turn"
    return LLMResponse(stop, content)


def build_llm_client(
    provider: str,
    api_key: str | None = None,
    base_url: str | None = None,
    *,
    http: httpx.AsyncClient | None = None,
    quiet: bool = False,
) -> LLMClient:
    """``http`` and ``quiet`` are for a server typed in the app (llm_models.py): every
    connection checked, its error bodies never repeated."""
    if provider == ANTHROPIC:
        if not api_key:
            raise ValueError("LLM_PROVIDER=anthropic needs LLM_API_KEY")
        return AnthropicClient(api_key)
    if provider == CUSTOM:
        if not base_url:
            raise ValueError("LLM_PROVIDER=openai-compatible needs LLM_BASE_URL")
        return OpenAICompatibleClient(base_url, api_key, http=http, quiet=quiet)
    if provider == GITHUB_COPILOT:
        raise ValueError(
            "GitHub Copilot has no API: it answers with ENGINE=copilot-subscription only"
        )
    try:
        endpoint = OPENAI_COMPATIBLE[provider]
    except KeyError:
        raise ValueError(
            f"Unknown LLM_PROVIDER {provider!r}; available: {', '.join(PROVIDERS)}"
        ) from None
    if endpoint.needs_key and not api_key:
        raise ValueError(f"LLM_PROVIDER={provider} needs LLM_API_KEY")
    return OpenAICompatibleClient(
        base_url or endpoint.base_url,
        api_key,
        http=http,
        quiet=quiet,
        max_images=endpoint.max_images,
    )
