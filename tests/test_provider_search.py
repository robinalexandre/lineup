"""The providers' own web search, on answers shaped as their documentation gives them: none was
recorded from a real key."""

from __future__ import annotations

import json

import httpx
import pytest
import respx
from conftest import FakeLLM, text_response
from test_llm import provider_env

from lineup_agent import main
from lineup_agent.llm import LLMError
from lineup_agent.tools import ToolError
from lineup_agent.tools.provider_search import ProviderSearch, build_provider_search
from lineup_agent.watch_sites import SearchUrls

DUCK = "https://html.duckduckgo.com/html/"
OPENAI = "https://api.openai.com/v1/responses"
PAGE = "https://example.com/release"
OPENAI_ANSWER = {
    "output": [
        {"type": "web_search_call", "id": "ws_1", "status": "completed"},
        {
            "type": "message",
            "role": "assistant",
            "content": [
                {
                    "type": "output_text",
                    "text": "Version 12 came out on Monday.",
                    "annotations": [
                        {"type": "url_citation", "url": PAGE, "title": "Release"},
                        {"type": "url_citation", "url": PAGE, "title": "Release"},
                    ],
                }
            ],
        },
    ]
}


@respx.mock
@pytest.mark.parametrize(
    ("provider", "url", "answer", "tool"),
    [
        ("openai", OPENAI, OPENAI_ANSWER, {"type": "web_search"}),
        (
            "openrouter",
            "https://openrouter.ai/api/v1/responses",
            OPENAI_ANSWER,
            {"type": "openrouter:web_search"},
        ),
        (
            "gemini",
            "https://generativelanguage.googleapis.com/v1beta/models/m:generateContent",
            {
                "candidates": [
                    {
                        "content": {
                            "role": "model",
                            "parts": [
                                {"text": "Let me think.", "thought": True},
                                {"text": "Version 12 came out on Monday."},
                            ],
                        },
                        "groundingMetadata": {
                            "groundingChunks": [{"web": {"uri": PAGE, "title": "example.com"}}]
                        },
                    }
                ]
            },
            {"google_search": {}},
        ),
        (
            "mistral",
            "https://api.mistral.ai/v1/conversations",
            {
                "outputs": [
                    {"type": "tool.execution", "name": "web_search"},
                    {
                        "type": "message.output",
                        "content": [
                            {"type": "text", "text": "Version 12 came out on Monday."},
                            {"type": "tool_reference", "tool": "web_search", "url": PAGE},
                        ],
                    },
                ]
            },
            {"type": "web_search"},
        ),
    ],
)
async def test_each_provider_searches_with_its_own_call(provider, url, answer, tool):
    route = respx.post(url).respond(json=answer)
    async with httpx.AsyncClient() as http:
        found = await ProviderSearch(provider, "sk-test", "m", http).answer("Be brief.", "news?")

    assert found == f"Version 12 came out on Monday.\n{PAGE}"
    request = route.calls.last.request
    body = json.loads(request.content)
    assert body["tools"] == [tool]
    assert "sk-test" in str(request.headers.raw) and "sk-test" not in str(request.url)


@respx.mock
async def test_a_refusal_or_an_empty_answer_is_an_error_without_the_key():
    async with httpx.AsyncClient() as http:
        search = ProviderSearch("openai", "sk-secret", "m", http)
        respx.post(OPENAI).respond(400, json={"error": "web_search is not supported"})
        with pytest.raises(LLMError, match="400.*not supported") as caught:
            await search.answer("s", "q")
        assert "sk-secret" not in str(caught.value)
        for shape in ({"output": []}, {"unexpected": 1}):
            respx.post(OPENAI).respond(json=shape)
            with pytest.raises(LLMError):
                await search.answer("s", "q")


def test_only_with_a_key_at_the_providers_own_address():
    http = object()
    assert build_provider_search("openai", "k", "m", None, http) is not None
    for missing in (
        ("openai", None, "m", None),
        ("openai", "k", "m", "https://proxy.example/v1"),
        ("ollama", "k", "m", None),
        ("groq", "k", "m", None),
    ):
        assert build_provider_search(*missing, http) is None


def openai_settings(monkeypatch, **env):
    given = {"LLM_PROVIDER": "openai", "LLM_API_KEY": "sk-test", "LLM_MODEL": "m", **env}
    return provider_env(monkeypatch, **given)


@respx.mock
async def test_the_provider_searches_when_duckduckgo_refuses(monkeypatch, ctx):
    settings = openai_settings(monkeypatch)
    assert settings.web_search_backend == "duckduckgo" and settings.search_by_provider
    respx.post(DUCK).respond(202)
    respx.post(OPENAI).respond(json=OPENAI_ANSWER)
    async with httpx.AsyncClient() as http:
        registry = main.build_registry(settings, None, http, FakeLLM([]))
        found = await registry.get("web_search").handler({"query": "latest version"}, ctx)
        assert found["answer"].startswith("Version 12") and ctx.offered(PAGE)
        # Both refuse: the engine's own reason, which names what to set.
        respx.post(OPENAI).respond(400)
        with pytest.raises(ToolError, match="WEB_SEARCH_BACKEND"):
            await registry.get("web_search").handler({"query": "again"}, ctx)


@respx.mock
async def test_a_search_engine_picked_by_name_never_bills_the_provider(monkeypatch, ctx, tmp_path):
    settings = openai_settings(monkeypatch, WEB_SEARCH_BACKEND="duckduckgo")
    assert not settings.search_by_provider
    respx.post(DUCK).respond(202)
    billed = respx.post(OPENAI).respond(json=OPENAI_ANSWER)
    async with httpx.AsyncClient() as http:
        tool = main.build_registry(settings, None, http, FakeLLM([])).get("web_search")
        with pytest.raises(ToolError, match="limits automated searches"):
            await tool.handler({"query": "latest version"}, ctx)
    assert not billed.called


@respx.mock
async def test_native_asks_the_provider_first_then_duckduckgo(monkeypatch, ctx):
    settings = openai_settings(monkeypatch, WEB_SEARCH_BACKEND="native")
    page = '<a class="result__a" href="https://example.com/a">A</a>'
    duck = respx.post(DUCK).respond(text=page)
    respx.post(OPENAI).respond(json=OPENAI_ANSWER)
    async with httpx.AsyncClient() as http:
        fake = FakeLLM([text_response("From the results.")])
        tool = main.build_registry(settings, None, http, fake).get("web_search")
        assert (await tool.handler({"query": "x"}, ctx))["answer"].startswith("Version 12")
        assert not duck.called
        respx.post(OPENAI).respond(500)
        answer = (await tool.handler({"query": "y"}, ctx))["answer"]
        assert answer == "From the results.\nhttps://example.com/a"


class Engine:
    def __init__(self, urls):
        self.urls = urls

    async def search(self, query, count):
        from lineup_agent.tools.web import SearchResult

        if self.urls is None:
            raise ToolError("refused")
        return [SearchResult("t", u, "s") for u in self.urls]


class Own:
    def __init__(self, answer):
        self.answer_text = answer

    async def answer(self, system, query):
        if self.answer_text is None:
            raise LLMError("no search")
        return self.answer_text


async def test_a_watch_finds_addresses_whichever_search_answers():
    assert await SearchUrls(engine=Engine([PAGE]), provider=Own("never"))("q") == [PAGE]
    assert await SearchUrls(engine=Engine(None), provider=Own(f"See {PAGE}"))("q") == [PAGE]
    with pytest.raises(ToolError, match="refused"):
        await SearchUrls(engine=Engine(None))("q")
    # A ChatGPT plan that can't search, with no search tool in OpenAI's chat.
    plan_alone = SearchUrls(llm=FakeLLM([]), plan=None, fallback=Engine([PAGE]))
    assert await plan_alone("q") == [PAGE]
    both = SearchUrls(llm=FakeLLM([]), provider=Own(None), fallback=Engine([PAGE]))
    assert await both("q") == [PAGE]
