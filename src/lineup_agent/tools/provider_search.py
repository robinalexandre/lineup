"""The web search a model's provider runs itself, for the providers other than Anthropic.

Chat Completions has no search tool, but these providers search in another call of their API,
with the same key: OpenAI and OpenRouter through the Responses API, Gemini by grounding on
Google Search, Mistral through its Conversations API. One request with the query and nothing
else, as tools/web.py wants: the answer comes back in words, with the addresses it rests on.

Each search is billed by the provider beside the tokens (docs/web.md), so with
``WEB_SEARCH_BACKEND=auto`` it only takes the searches DuckDuckGo refuses.

Written from the providers' documentation; none was run with a real key.
"""

from __future__ import annotations

from typing import Any

import httpx

from lineup_agent.llm import OPENAI_COMPATIBLE, SEARCH_APIS, LLMError

SECONDS = 120.0
MAX_SOURCES = 5
GEMINI = "https://generativelanguage.googleapis.com/v1beta/models"


class ProviderSearch:
    def __init__(self, provider: str, api_key: str, model: str, http: httpx.AsyncClient) -> None:
        self.provider = provider
        self._key = api_key
        self._model = model
        self._http = http

    async def answer(self, system: str, query: str) -> str:
        return (await self.search(system, query))[0]

    async def search(self, system: str, query: str) -> tuple[str, list[str]]:
        """The answer, then the address of each page it rests on, one per line, and those
        the provider cites, apart from what the answer says; raises LLMError."""
        ask = {"gemini": self._gemini, "mistral": self._mistral}.get(self.provider, self._responses)
        try:
            text, sources = await ask(system, query)
        except (LookupError, TypeError, AttributeError) as exc:
            raise LLMError("The provider's web search answered something unusable.") from exc
        if not text.strip():
            raise LLMError("The provider's web search gave no answer.")
        cited = [u for u in dict.fromkeys(sources) if u]
        missing = [u for u in cited if u not in text][:MAX_SOURCES]
        return "\n".join([text.strip(), *missing]), cited

    async def _post(self, url: str, body: dict[str, Any], headers: dict[str, str]) -> Any:
        try:
            response = await self._http.post(url, json=body, headers=headers, timeout=SECONDS)
        except httpx.HTTPError as exc:
            raise LLMError(
                f"The provider's web search can't be reached: {type(exc).__name__}"
            ) from exc
        if response.status_code >= 400:
            # The body says why (a model that can't search, no credit), never the key.
            raise LLMError(
                f"The provider's web search answered {response.status_code}: {response.text[:300]}"
            )
        try:
            return response.json()
        except ValueError as exc:
            raise LLMError("The provider's web search didn't answer in JSON.") from exc

    @property
    def _bearer(self) -> dict[str, str]:
        return {"Authorization": f"Bearer {self._key}"}

    async def _responses(self, system: str, query: str) -> tuple[str, list[str]]:
        kind = "openrouter:web_search" if self.provider == "openrouter" else "web_search"
        body = {
            "model": self._model,
            "instructions": system,
            "input": query,
            "tools": [{"type": kind}],
            "store": False,
        }
        base = OPENAI_COMPATIBLE[self.provider].base_url
        data = await self._post(f"{base}/responses", body, self._bearer)
        parts = [
            part
            for item in data["output"]
            if item.get("type") == "message"
            for part in item.get("content") or []
            if part.get("type") == "output_text"
        ]
        cited = [
            str(note.get("url") or "")
            for part in parts
            for note in part.get("annotations") or []
            if note.get("type") == "url_citation"
        ]
        return "".join(part.get("text") or "" for part in parts), cited

    async def _gemini(self, system: str, query: str) -> tuple[str, list[str]]:
        body = {
            "system_instruction": {"parts": [{"text": system}]},
            "contents": [{"role": "user", "parts": [{"text": query}]}],
            "tools": [{"google_search": {}}],
        }
        model = self._model.removeprefix("models/")
        data = await self._post(
            f"{GEMINI}/{model}:generateContent", body, {"x-goog-api-key": self._key}
        )
        found = data["candidates"][0]
        parts = (found.get("content") or {}).get("parts") or []
        text = "".join(p.get("text") or "" for p in parts if not p.get("thought"))
        chunks = (found.get("groundingMetadata") or {}).get("groundingChunks") or []
        return text, [str((chunk.get("web") or {}).get("uri") or "") for chunk in chunks]

    async def _mistral(self, system: str, query: str) -> tuple[str, list[str]]:
        body = {
            "model": self._model,
            "instructions": system,
            "inputs": query,
            "tools": [{"type": "web_search"}],
            "stream": False,
            "store": False,
        }
        base = OPENAI_COMPATIBLE["mistral"].base_url
        data = await self._post(f"{base}/conversations", body, self._bearer)
        texts: list[str] = []
        cited: list[str] = []
        for output in data["outputs"]:
            if output.get("type") != "message.output":
                continue
            content = output.get("content") or ""
            if isinstance(content, str):
                texts.append(content)
                continue
            for chunk in content:
                if chunk.get("type") == "text":
                    texts.append(chunk.get("text") or "")
                elif chunk.get("type") == "tool_reference":
                    cited.append(str(chunk.get("url") or ""))
        return "".join(texts), cited


def build_provider_search(
    provider: str, api_key: str | None, model: str, base_url: str | None, http: Any
) -> ProviderSearch | None:
    """None for a provider without a search of its own, without a key, or behind an address
    of the user's (a proxy that may not carry that call)."""
    if provider not in SEARCH_APIS or not api_key or base_url or http is None or not model:
        return None
    return ProviderSearch(provider, api_key, model, http)
