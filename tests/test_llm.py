from __future__ import annotations

import json

import httpx
import pytest
import respx

from lineup_agent import main
from lineup_agent.llm import (
    AnthropicClient,
    LLMError,
    OpenAICompatibleClient,
    build_llm_client,
    from_chat_choice,
    to_chat_messages,
)

BASE = "http://model.test/v1"
TOOLS = [
    {
        "name": "get_weather",
        "description": "Weather in a city.",
        "input_schema": {"type": "object", "properties": {"city": {"type": "string"}}},
    }
]
# One full turn in the Messages format: a question, a tool call, its result.
HISTORY = [
    {"role": "user", "content": "Weather in Paris?"},
    {
        "role": "assistant",
        "content": [
            {"type": "text", "text": "Let me check."},
            {"type": "tool_use", "id": "call_1", "name": "get_weather", "input": {"city": "Paris"}},
        ],
    },
    {
        "role": "user",
        "content": [{"type": "tool_result", "tool_use_id": "call_1", "content": '{"temp": 18}'}],
    },
]


def test_history_becomes_chat_messages():
    assert to_chat_messages("Be brief.", HISTORY) == [
        {"role": "system", "content": "Be brief."},
        {"role": "user", "content": "Weather in Paris?"},
        {
            "role": "assistant",
            "content": "Let me check.",
            "tool_calls": [
                {
                    "id": "call_1",
                    "type": "function",
                    "function": {"name": "get_weather", "arguments": '{"city": "Paris"}'},
                }
            ],
        },
        {"role": "tool", "tool_call_id": "call_1", "content": '{"temp": 18}'},
    ]


def test_a_failed_tool_result_says_so():
    failed = {
        "type": "tool_result",
        "tool_use_id": "c",
        "content": "No such city.",
        "is_error": True,
    }
    assert to_chat_messages(None, [{"role": "user", "content": [failed]}]) == [
        {"role": "tool", "tool_call_id": "c", "content": "Error: No such city."}
    ]


def test_tool_calls_come_back_as_tool_use_even_when_the_server_says_stop():
    call = {"function": {"name": "get_weather", "arguments": '{"city": "Paris"}'}}
    response = from_chat_choice(
        {"finish_reason": "stop", "message": {"content": None, "tool_calls": [call]}}
    )
    assert response.stop_reason == "tool_use"
    assert response.content == [
        {"type": "tool_use", "id": "call_0", "name": "get_weather", "input": {"city": "Paris"}}
    ]


def test_arguments_that_are_not_json_become_no_arguments():
    call = {"id": "c", "function": {"name": "get_weather", "arguments": "{city:"}}
    response = from_chat_choice({"message": {"tool_calls": [call]}})
    assert response.content[0]["input"] == {}


def test_a_cut_answer_is_reported_as_max_tokens():
    response = from_chat_choice({"finish_reason": "length", "message": {"content": "It is"}})
    assert (response.stop_reason, response.content) == (
        "max_tokens",
        [{"type": "text", "text": "It is"}],
    )


GEMINI = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"


def signed_call(call_id: str, signature: str | None = None) -> dict:
    """A tool call as Gemini's OpenAI-compatible API gives it (shape from its users' reports
    and its documentation: no key to record one)."""
    signed = {"extra_content": {"google": {"thought_signature": signature}}} if signature else {}
    function = {"name": "get_weather", "arguments": '{"city": "Paris"}'}
    return {**signed, "function": function, "id": call_id, "type": "function"}


@respx.mock
async def test_gemini_gets_its_thought_signatures_back_and_nobody_else_does():
    # Parallel calls: only the first is signed.
    calls = [signed_call("call_1", "SigA=="), signed_call("call_2")]
    message = {"role": "assistant", "content": None, "tool_calls": calls}
    route = respx.post(GEMINI).respond(
        json={"choices": [{"finish_reason": "tool_calls", "message": message}]}
    )
    gemini = build_llm_client("gemini", "k")
    ask = {"model": "m", "max_tokens": 5, "tools": TOOLS}
    history = [{"role": "user", "content": "Weather in Paris?"}]
    answer = await gemini.create(**ask, messages=history)
    assert [b["id"] for b in answer.content] == ["call_1", "call_2"]

    results = [
        {"type": "tool_result", "tool_use_id": b["id"], "content": "18"} for b in answer.content
    ]
    # As it comes back from the conversation saved on disk.
    history += json.loads(
        json.dumps(
            [{"role": "assistant", "content": answer.content}, {"role": "user", "content": results}]
        )
    )
    await gemini.create(**ask, messages=history)
    assert json.loads(route.calls.last.request.content)["messages"][1]["tool_calls"] == calls

    # The model changed in the middle of the conversation: another provider sees none of it.
    other = respx.post("https://api.mistral.ai/v1/chat/completions").respond(
        json={"choices": [{"message": {"content": "ok"}}]}
    )
    await build_llm_client("mistral", "k").create(**ask, messages=history)
    assert b"SigA" not in other.calls.last.request.content

    seen = {}

    class Messages:
        async def create(self, **kwargs):
            seen.update(kwargs)
            raise RuntimeError

    claude = AnthropicClient("sk-test")
    claude._messages = Messages()
    with pytest.raises(RuntimeError):
        await claude.create(**ask, messages=history)
    assert "vendor" not in json.dumps(seen["messages"])
    assert "vendor" in json.dumps(history)


@respx.mock
async def test_another_model_at_the_same_address_never_gets_the_first_one_s_reasoning():
    details = [{"type": "reasoning.encrypted", "data": "abc"}]
    message = {"content": "Hi.", "reasoning_details": details}
    route = respx.post("https://openrouter.ai/api/v1/chat/completions").respond(
        json={"choices": [{"message": message}]}
    )
    client = build_llm_client("openrouter", "k")
    ask = [{"role": "user", "content": "Hello"}]
    answer = await client.create(model="vendor/a", max_tokens=5, messages=ask)
    history = [*ask, {"role": "assistant", "content": answer.content}, *ask]
    for model, kept in (("vendor/a", True), ("other/b", False)):
        await client.create(model=model, max_tokens=5, messages=history)
        assert (b"reasoning_details" in route.calls.last.request.content) == kept


def test_what_a_message_asks_back_is_kept_with_its_first_block():
    details = [{"type": "reasoning.encrypted", "data": "abc"}]
    message = {"content": "Let me look.", "reasoning_details": details}
    message["tool_calls"] = [signed_call("c", "SigB")]
    answer = from_chat_choice({"message": message}, "https://openrouter.ai/x")
    turn = [{"role": "assistant", "content": answer.content}]
    (sent,) = to_chat_messages(None, turn, "https://openrouter.ai/x")
    assert sent["reasoning_details"] == details and "SigB" in json.dumps(sent["tool_calls"])
    (elsewhere,) = to_chat_messages(None, turn, "https://api.example/x")
    assert set(elsewhere) == {"role", "content", "tool_calls"}
    assert set(elsewhere["tool_calls"][0]) == {"id", "type", "function"}


@respx.mock
async def test_a_model_that_cannot_see_still_answers_a_conversation():
    refusal = httpx.Response(400, json={"error": "image input is not supported"})
    ok = httpx.Response(200, json={"choices": [{"message": {"content": "I can't see it."}}]})
    route = respx.post(f"{BASE}/chat/completions").mock(side_effect=[refusal, ok])
    image = {"type": "base64", "media_type": "image/png", "data": "aW1n"}
    content = [{"type": "image", "source": image}, {"type": "text", "text": "What is this?"}]
    ask = {"model": "m", "max_tokens": 5, "messages": [{"role": "user", "content": content}]}
    client = OpenAICompatibleClient(BASE)
    answer = await client.create(**ask, tools=TOOLS)
    assert answer.content[0]["text"] == "I can't see it."
    sent = json.loads(route.calls.last.request.content)["messages"][0]["content"]
    assert "can't see pictures" in sent and sent.endswith("What is this?")
    # A call made to look at the picture: a guess would be worse than the error.
    route.mock(side_effect=[refusal])
    with pytest.raises(LLMError, match="not supported"):
        await client.create(**ask)


@respx.mock
async def test_a_request_round_trip():
    route = respx.post(f"{BASE}/chat/completions").respond(
        json={"choices": [{"finish_reason": "stop", "message": {"content": "18 degrees."}}]}
    )
    client = OpenAICompatibleClient(BASE, "sk-test")
    response = await client.create(
        model="some-model", max_tokens=100, system="Be brief.", tools=TOOLS, messages=HISTORY
    )
    assert (response.stop_reason, response.content[0]["text"]) == ("end_turn", "18 degrees.")
    request = route.calls.last.request
    assert request.headers["authorization"] == "Bearer sk-test"
    body = json.loads(request.content)
    assert body["model"] == "some-model" and body["max_tokens"] == 100
    assert body["tools"][0]["function"]["parameters"] == TOOLS[0]["input_schema"]


@respx.mock
async def test_a_local_server_gets_no_key_and_openai_its_own_token_limit():
    local = respx.post("http://localhost:11434/v1/chat/completions").respond(
        json={"choices": [{"message": {"content": "ok"}}]}
    )
    openai = respx.post("https://api.openai.com/v1/chat/completions").respond(
        json={"choices": [{"message": {"content": "ok"}}]}
    )
    ask = {"model": "m", "max_tokens": 5, "messages": [{"role": "user", "content": "hi"}]}
    await build_llm_client("ollama").create(**ask)
    await build_llm_client("openai", "sk-test").create(**ask)
    assert "authorization" not in local.calls.last.request.headers
    assert "tools" not in json.loads(local.calls.last.request.content)
    assert json.loads(openai.calls.last.request.content)["max_completion_tokens"] == 5


@respx.mock
async def test_errors_name_the_status_and_never_the_key():
    respx.post(f"{BASE}/chat/completions").respond(404, json={"error": "model not found"})
    client = OpenAICompatibleClient(BASE, "sk-secret")
    with pytest.raises(LLMError, match="404.*model not found") as error:
        await client.create(model="nope", max_tokens=5, messages=[])
    assert "sk-secret" not in str(error.value)
    respx.post(f"{BASE}/chat/completions").mock(side_effect=httpx.ConnectError("refused"))
    with pytest.raises(LLMError, match="can't be reached"):
        await client.create(model="m", max_tokens=5, messages=[])
    respx.post(f"{BASE}/chat/completions").respond(json={"unexpected": True})
    with pytest.raises(LLMError, match="isn't a chat completion"):
        await client.create(model="m", max_tokens=5, messages=[])


async def test_a_server_side_tool_of_another_provider_is_refused():
    client = OpenAICompatibleClient(BASE)
    with pytest.raises(LLMError, match="web_search"):
        await client.create(
            model="m",
            max_tokens=5,
            messages=[],
            tools=[{"type": "web_search_20250305", "name": "web_search"}],
        )


def test_build_picks_the_client_and_says_what_is_missing():
    assert isinstance(build_llm_client("anthropic", "sk-test"), AnthropicClient)
    assert isinstance(build_llm_client("mistral", "sk-test"), OpenAICompatibleClient)
    assert isinstance(build_llm_client("openai-compatible", None, BASE), OpenAICompatibleClient)
    for provider, match in (
        ("anthropic", "LLM_API_KEY"),
        ("openai", "LLM_API_KEY"),
        ("openai-compatible", "LLM_BASE_URL"),
        ("opencode", "LLM_API_KEY"),
        ("github-copilot", "no API"),
        ("skynet", "Unknown LLM_PROVIDER"),
    ):
        with pytest.raises(ValueError, match=match):
            build_llm_client(provider)


@respx.mock
async def test_opencode_is_called_at_its_pay_as_you_go_address_and_says_why_it_refuses():
    url = "https://opencode.ai/inference/openai/v1/chat/completions"
    refused = {
        "type": "error",
        "error": {"type": "ModelError", "message": "Model is unavailable."},
    }
    route = respx.post(url).mock(return_value=httpx.Response(400, json=refused))
    client = build_llm_client("opencode", "oc_sk_test")
    ask = {"model": "an-image-model", "max_tokens": 5, "messages": []}
    with pytest.raises(LLMError, match="Model is unavailable"):
        await client.create(**ask)
    assert route.calls[0].request.headers["authorization"] == "Bearer oc_sk_test"
    # Its Go plan is for coding agents: never its address.
    assert "/go" not in url


def provider_env(monkeypatch, **env):
    for name in (
        "ANTHROPIC_API_KEY",
        "ANTHROPIC_MODEL",
        "LLM_API_KEY",
        "LLM_MODEL",
        "LLM_PROVIDER",
    ):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", "secret-token")
    for key, value in env.items():
        monkeypatch.setenv(key, value)
    return main.Settings(_env_file=None)


def test_settings_per_provider(monkeypatch):
    settings = provider_env(monkeypatch, LLM_API_KEY="sk-test")
    assert (settings.llm_provider, settings.llm_model) == ("anthropic", "claude-sonnet-5-6")
    settings = provider_env(monkeypatch, LLM_PROVIDER="Ollama", LLM_MODEL="some-local-model")
    assert settings.llm_provider == "ollama" and settings.llm_api_key is None
    with pytest.raises(ValueError, match="needs LLM_API_KEY"):
        provider_env(monkeypatch, LLM_PROVIDER="openai", LLM_MODEL="m")
    with pytest.raises(ValueError, match="set LLM_MODEL"):
        provider_env(monkeypatch, LLM_PROVIDER="openai", LLM_API_KEY="sk-test")
    with pytest.raises(ValueError, match="needs LLM_BASE_URL"):
        provider_env(monkeypatch, LLM_PROVIDER="openai-compatible", LLM_MODEL="m")
    with pytest.raises(ValueError, match="unknown provider"):
        provider_env(monkeypatch, LLM_PROVIDER="skynet", LLM_API_KEY="k", LLM_MODEL="m")


def test_web_search_follows_the_provider(monkeypatch):
    settings = provider_env(monkeypatch, LLM_API_KEY="sk-test")
    assert (settings.web_search_backend, settings.web_search_model) == (
        "native",
        "claude-haiku-5-5",
    )
    settings = provider_env(monkeypatch, LLM_PROVIDER="ollama", LLM_MODEL="local-model")
    assert (settings.web_search_backend, settings.web_search_model) == (
        "duckduckgo",
        "local-model",
    )
    assert "web_search" in main.build_registry(settings, None, None, None).names()
    env = {"LLM_PROVIDER": "ollama", "LLM_MODEL": "m"}
    for backend, match in (
        ("native", "own search tool"),
        ("searxng", "WEB_SEARCH_URL"),
        ("brave", "WEB_SEARCH_API_KEY"),
    ):
        with pytest.raises(ValueError, match=match):
            provider_env(monkeypatch, WEB_SEARCH_BACKEND=backend, **env)
    monkeypatch.setenv("WEB_SEARCH_ENABLED", "false")
    settings = provider_env(monkeypatch, WEB_SEARCH_BACKEND="brave", **env)
    assert "web_search" not in main.build_registry(settings, None, None, None).names()


def test_a_chatgpt_plan_searches_with_codex_s_own_search(monkeypatch):
    settings = provider_env(monkeypatch, LLM_PROVIDER="openai", ENGINE="chatgpt-subscription")
    # Codex's own default model, not a Claude one.
    assert (settings.web_search_backend, settings.web_search_model) == ("native", "")
    assert "web_search" in main.build_registry(settings, None, None, None).names()
    monkeypatch.delenv("ENGINE")
    settings = provider_env(
        monkeypatch, LLM_PROVIDER="openai", LLM_API_KEY="sk-test", LLM_MODEL="gpt-test"
    )
    assert settings.web_search_backend == "duckduckgo"


def test_a_copilot_plan_needs_nothing_else_and_searches_with_duckduckgo(monkeypatch):
    plan = {"LLM_PROVIDER": "github-copilot", "ENGINE": "copilot-subscription"}
    settings = provider_env(monkeypatch, **plan)
    assert settings.copilot_enabled and settings.plan_enabled and settings.llm_model == ""
    # Copilot's own search is one of the tools it is never given.
    assert (settings.web_search_backend, settings.web_search_model) == ("duckduckgo", "")
    assert "web_search" in main.build_registry(settings, None, None, None).names()
    with pytest.raises(ValueError, match="own search tool"):
        provider_env(monkeypatch, **plan, WEB_SEARCH_BACKEND="native")
    monkeypatch.delenv("WEB_SEARCH_BACKEND")
    with pytest.raises(ValueError, match="remove LLM_API_KEY"):
        provider_env(monkeypatch, **plan, LLM_API_KEY="k")
    monkeypatch.delenv("ENGINE")
    with pytest.raises(ValueError, match="needs ENGINE=copilot-subscription"):
        provider_env(monkeypatch, LLM_PROVIDER="github-copilot")
    with pytest.raises(ValueError, match="needs LLM_PROVIDER=github-copilot, not openai"):
        provider_env(monkeypatch, LLM_PROVIDER="openai", ENGINE="copilot-subscription")


def test_codex_as_the_coder_never_gets_a_claude_model(monkeypatch):
    settings = provider_env(
        monkeypatch, LLM_API_KEY="sk-test", JOBS_ENGINE="codex", JOBS_MODEL_COMPLEX="gpt-x"
    )
    assert (settings.jobs_model_simple, settings.jobs_model_normal) == ("", "")
    assert settings.jobs_model_complex == "gpt-x"
    monkeypatch.delenv("JOBS_ENGINE")
    monkeypatch.delenv("JOBS_MODEL_COMPLEX")
    settings = provider_env(monkeypatch, LLM_API_KEY="sk-test")
    assert settings.jobs_engine == ""  # the coder's to say, and to fit the model
    assert settings.jobs_model_simple.startswith("claude-")


def test_what_only_the_messages_format_knows_is_carried_as_well_as_chat_allows():
    image = {"type": "base64", "media_type": "image/png", "data": "aW1n"}
    history = [
        {
            "role": "user",
            "content": [
                {"type": "document", "source": {"type": "base64"}, "title": "bill.pdf"},
                {"type": "image", "source": image},
                {"type": "text", "text": "What is this?", "cache_control": {"type": "ephemeral"}},
            ],
        },
        {
            "role": "assistant",
            "content": [{"type": "tool_use", "id": "c1", "name": "look", "input": {}}],
        },
        {
            "role": "user",
            "content": [
                {
                    "type": "tool_result",
                    "tool_use_id": "c1",
                    "content": [
                        {"type": "image", "source": image},
                        {"type": "text", "text": '{"clicked": true}'},
                    ],
                },
                {"type": "text", "text": "A note."},
            ],
        },
    ]
    system = [{"type": "text", "text": "Be brief.", "cache_control": {"type": "ephemeral"}}]

    system_message, sent, _, result, shown = to_chat_messages(system, history)

    assert system_message == {"role": "system", "content": "Be brief."}
    note, picture, question = sent["content"]
    assert note["type"] == "text" and "bill.pdf: a PDF this model can't read" in note["text"]
    assert picture == {"type": "image_url", "image_url": {"url": "data:image/png;base64,aW1n"}}
    assert question == {"type": "text", "text": "What is this?"}
    # A tool message only holds text: the picture follows it in a user message.
    assert result == {"role": "tool", "tool_call_id": "c1", "content": '{"clicked": true}'}
    assert shown["role"] == "user" and shown["content"][1] == picture
    assert shown["content"][-1] == {"type": "text", "text": "A note."}
    assert "cache_control" not in json.dumps([system_message, sent, result, shown])


@respx.mock
async def test_out_of_rounds_asks_for_words_and_cache_markers_are_not_sent():
    route = respx.post(f"{BASE}/chat/completions").respond(
        json={"choices": [{"message": {"content": "Done."}, "finish_reason": "stop"}]}
    )
    client = OpenAICompatibleClient(BASE)
    marked = [{**TOOLS[0], "cache_control": {"type": "ephemeral"}}]

    await client.create(
        model="m", max_tokens=10, tools=marked, tool_choice={"type": "none"}, messages=HISTORY
    )

    body = json.loads(route.calls.last.request.content)
    assert body["tool_choice"] == "none"
    assert "cache_control" not in json.dumps(body)


async def test_anthropic_errors_come_out_as_one_line_without_the_key():
    import anthropic

    client = AnthropicClient("sk-test-key")
    request = httpx.Request("POST", "https://api.anthropic.com/v1/messages")

    class Refusing:
        async def create(self, **kwargs):
            raise anthropic.AuthenticationError(
                "invalid x-api-key", response=httpx.Response(401, request=request), body=None
            )

    class Unreachable:
        async def create(self, **kwargs):
            raise anthropic.APIConnectionError(request=request)

    client._messages = Refusing()
    with pytest.raises(LLMError, match="answered 401: invalid x-api-key") as caught:
        await client.create(model="m", max_tokens=5, messages=[])
    assert "sk-test-key" not in str(caught.value)
    client._messages = Unreachable()
    with pytest.raises(LLMError, match="can't be reached: APIConnectionError"):
        await client.create(model="m", max_tokens=5, messages=[])
