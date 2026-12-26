"""Several models from the app (docs/hub-api.md §36, llm_models.py): no answer ever holds a
key, the one picked answers from the next turn with the conversation carried on, .env's stays
listed and answers again when the picked one goes, typed addresses stay off the server's own
network."""

import json
import os
import stat
from pathlib import Path

import httpx
import pytest
import respx
from conftest import FakeLLM, text_response
from fastapi import FastAPI
from test_accounts import env
from test_agent import make_agent
from test_hub_autonomy import _pair, assert_error

from lineup_agent import dev_providers, llm_models
from lineup_agent.agent import Brain
from lineup_agent.conversations import Conversation
from lineup_agent.engine import NoApi, SubscriptionFirst
from lineup_agent.hub import install
from lineup_agent.hub_models import router
from lineup_agent.hub_store import HubStore
from lineup_agent.llm import LLMError
from lineup_agent.llm_models import (
    MODELS_FILE,
    SERVER,
    ModelSpec,
    ModelsRuntime,
    ModelStore,
    app_brain,
)
from lineup_agent.model_roles import Background, Role, RoleClient, plan_for
from lineup_agent.tools import ToolRegistry

BASE = "/hub/v1"
ENV_KEY = "sk-env-key-0123456789"
APP_KEY = "sk-app-key-9876543210"
CLAUDE_TOKEN = "sk-ant-oat01-plan-token-000"
SECRETS = (ENV_KEY, APP_KEY, CLAUDE_TOKEN)
OPENAI = "https://api.openai.com/v1/chat/completions"


def completion(text: str) -> dict:
    return {"choices": [{"message": {"content": text}, "finish_reason": "stop"}]}


class Rig:
    def __init__(self, http: httpx.AsyncClient, token: str, app: FastAPI, agent) -> None:
        self.http, self.token, self.app, self.agent = http, token, app, agent
        self.answers: list[str] = []
        self.built: dict[str, FakeLLM] = {}

    @property
    def models(self) -> ModelsRuntime:
        return self.app.state.models

    async def call(self, method: str, path: str, body=None, **headers):
        sent = {"Authorization": f"Bearer {self.token}", **headers}
        answer = await self.http.request(method, f"{BASE}{path}", json=body, headers=sent)
        self.answers.append(answer.text)
        return answer


@pytest.fixture
def no_dns(monkeypatch):
    """No test resolves a real name: these do, as the test says."""
    names = {
        "ollama.example.com": ["192.168.1.50"],
        "own.example.com": ["127.0.0.1"],
        "localhost": ["127.0.0.1", "::1"],
        # Another container of the server's Docker network, by its service name.
        "ollama": ["172.18.0.5"],
    }

    async def resolve(host: str, _port: int) -> list[str]:
        if host not in names:
            raise OSError("unknown")
        return names[host]

    monkeypatch.setattr(dev_providers, "resolve", resolve)


@pytest.fixture
async def rig(tmp_path: Path, no_dns):
    app = FastAPI()
    install(app)
    app.include_router(router)
    store = HubStore(tmp_path / "hub" / "hub.sqlite")
    app.state.hub = store
    settings = env(tmp_path, llm_api_key=ENV_KEY)
    app.state.settings = settings
    server = FakeLLM([text_response("From the server's model.")] * 5)
    agent = make_agent(server, ToolRegistry([]))
    rig_box: list[Rig] = []

    def builder(spec: ModelSpec, _settings) -> Brain:
        fake = FakeLLM([text_response(f"From {spec.model}.")] * 5)
        rig_box[0].built[spec.id] = fake
        return Brain(fake, spec.model)

    app.state.models = ModelsRuntime(
        settings, ModelStore(tmp_path / MODELS_FILE), agent.brain, agent.use, builder=builder
    )
    token = _pair(store, "app", "ios", None)
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://hub") as http:
        rig = Rig(http, token, app, agent)
        rig_box.append(rig)
        yield rig
    # Whatever happened, no answer carried a key or a token.
    for text in rig.answers:
        for secret in SECRETS:
            assert secret not in text


async def add(rig: Rig, **body):
    body = {"provider": "openai", "engine": "api", "model": "gpt-test", "api_key": APP_KEY, **body}
    return await rig.call("POST", "/models", body, **{"Idempotency-Key": os.urandom(8).hex()})


async def test_a_server_set_by_env_shows_its_model_as_the_only_one(rig):
    answer = await rig.call("GET", "/models")
    assert answer.status_code == 200, answer.text
    data = answer.json()
    assert data["active"] == SERVER
    [server] = data["models"]
    assert server["source"] == "server" and server["active"] and not server["removable"]
    assert server["provider"] == "anthropic" and server["has_api_key"]
    providers = {p["id"]: p for p in data["providers"]}
    assert providers["openai"]["engines"][:1] == ["api"]
    assert "chatgpt-subscription" in providers["openai"]["engines"]
    assert providers["ollama"]["local"] and not providers["ollama"]["needs_key"]


async def test_a_model_added_keeps_its_key_on_the_server_only(rig, tmp_path):
    answer = await add(rig, label="Work")
    assert answer.status_code == 201, answer.text
    model = answer.json()["model"]
    assert model["id"].startswith("mdl_") and model["has_api_key"] and model["label"] == "Work"
    assert not model["active"] and model["removable"]
    path = tmp_path / MODELS_FILE
    assert stat.S_IMODE(path.stat().st_mode) == 0o600
    kept = json.loads(path.read_text())
    assert kept["models"][0]["api_key"] == APP_KEY
    # The same one again is refused.
    assert_error(await add(rig, label="Again"), 409, "exists")


async def test_picking_a_model_answers_the_next_turn_and_the_conversation_carries_on(rig):
    conv = Conversation(id="chat")
    assert (await rig.agent.ask(conv, "First")).text == "From the server's model."
    model_id = (await add(rig)).json()["model"]["id"]

    answer = await rig.call("PUT", "/models/active", {"id": model_id})
    assert answer.status_code == 200, answer.text
    assert answer.json()["active"] == model_id

    assert (await rig.agent.ask(conv, "Second")).text == "From gpt-test."
    request = rig.built[model_id].requests[0]
    assert request["model"] == "gpt-test"
    said = json.dumps(request["messages"])
    assert "First" in said and "From the server's model." in said and "Second" in said


async def test_removing_the_picked_model_hands_back_to_the_servers(rig):
    model_id = (await add(rig)).json()["model"]["id"]
    await rig.call("PUT", "/models/active", {"id": model_id})
    answer = await rig.call("DELETE", f"/models/{model_id}")
    assert answer.status_code == 204
    data = (await rig.call("GET", "/models")).json()
    assert data["active"] == SERVER and [m["id"] for m in data["models"]] == [SERVER]
    assert (await rig.agent.ask(Conversation(id="c"), "Hi")).text == "From the server's model."


async def test_the_servers_own_model_cant_be_turned_off_while_it_answers(rig):
    assert_error(await rig.call("DELETE", "/models/server"), 409, "answering")
    assert_error(await rig.call("PUT", "/models/server", {"on": False}), 409, "answering")
    assert_error(await rig.call("PUT", "/models/server", {"on": "no"}), 422, "invalid", "on")
    assert_error(await rig.call("PUT", "/models/active", {"id": "mdl_00000000"}), 404, "not_found")
    assert_error(await rig.call("PUT", "/models/active", {"id": "../x"}), 404, "not_found")
    assert (await rig.call("DELETE", "/models/mdl_00000000")).status_code == 204


async def test_the_servers_model_is_turned_off_and_on_never_removed(rig, tmp_path):
    model_id = (await add(rig)).json()["model"]["id"]
    await rig.call("PUT", "/models/active", {"id": model_id})

    answer = await rig.call("PUT", "/models/server", {"on": False})
    assert answer.status_code == 200, answer.text
    server = answer.json()["models"][0]
    assert server["id"] == SERVER and server["off"] and not server["active"]
    assert json.loads((tmp_path / MODELS_FILE).read_text())["server_off"] is True
    # Off, it can't be picked; it stays listed.
    assert_error(await rig.call("PUT", "/models/active", {"id": SERVER}), 409, "off")
    assert (await rig.call("DELETE", "/models/server")).status_code == 204

    answer = await rig.call("PUT", "/models/server", {"on": True})
    assert not answer.json()["models"][0]["off"]
    assert (await rig.call("PUT", "/models/active", {"id": SERVER})).status_code == 200


async def test_removing_the_model_answering_turns_the_servers_back_on(rig):
    model_id = (await add(rig)).json()["model"]["id"]
    await rig.call("PUT", "/models/active", {"id": model_id})
    await rig.call("PUT", "/models/server", {"on": False})
    assert (await rig.call("DELETE", f"/models/{model_id}")).status_code == 204
    [server] = (await rig.call("GET", "/models")).json()["models"]
    assert server["active"] and not server["off"]
    assert (await rig.agent.ask(Conversation(id="c"), "Hi")).text == "From the server's model."


async def test_the_servers_address_reaches_the_app_without_a_login_query_or_fragment(rig):
    url = "https://sam:hunter2-secret@proxy.example.com:8443/v1?key=sk-in-query#frag"
    rig.models.settings = rig.models.settings.model_copy(update={"llm_base_url": url})
    answer = await rig.call("GET", "/models")
    assert answer.json()["models"][0]["base_url"] == "https://proxy.example.com:8443/v1"
    for leaked in ("sam", "hunter2", "sk-in-query", "frag"):
        assert leaked not in answer.text
    assert llm_models.public_url("http://[::1]:11434/v1?x=1") == "http://[::1]:11434/v1"
    assert llm_models.public_url("not an address") is None


@pytest.mark.parametrize(
    ("body", "field"),
    [
        ({"api_key": None}, "api_key"),
        ({"provider": "nope"}, "provider"),
        ({"engine": "subscription"}, "engine"),
        ({"model": "a b; rm"}, "model"),
        ({"model": None}, "model"),
        ({"base_url": "https://evil.example.com/v1"}, "base_url"),
        ({"provider": "ollama", "api_key": None}, "base_url"),
        ({"provider": "ollama", "base_url": "http://own.example.com:11434/v1"}, "base_url"),
        ({"provider": "ollama", "base_url": "http://169.254.169.254/v1"}, "base_url"),
        ({"provider": "openai-compatible", "base_url": "file:///etc/passwd"}, "base_url"),
        (
            {"provider": "openai-compatible", "base_url": "http://u:p@ollama.example.com"},
            "base_url",
        ),  # noqa: E501
        ({"api_key": "short"}, "api_key"),
    ],
)
async def test_what_is_refused(rig, body, field):
    assert_error(await add(rig, **body), 422, "invalid", field)


async def test_a_local_server_on_the_home_network_is_accepted_without_a_key(rig):
    answer = await add(
        rig,
        provider="ollama",
        model="llama3.1:8b",
        api_key=None,
        base_url="http://ollama.example.com:11434/v1/",
    )
    assert answer.status_code == 201, answer.text
    model = answer.json()["model"]
    assert model["base_url"] == "http://ollama.example.com:11434/v1" and not model["has_api_key"]
    answer = await add(
        rig, provider="lmstudio", model="qwen", api_key=None, base_url="http://192.168.1.51:1234/v1"
    )
    assert answer.status_code == 201, answer.text


async def test_a_container_of_the_servers_docker_network_is_accepted(rig):
    answer = await add(
        rig, provider="ollama", model="llama3.1:8b", api_key=None, base_url="http://ollama:11434"
    )
    assert answer.status_code == 201, answer.text
    assert answer.json()["model"]["base_url"] == "http://ollama:11434"


async def test_localhost_is_refused_with_what_to_type_instead(rig):
    body = {"provider": "ollama", "api_key": None, "base_url": "http://localhost:11434/v1"}
    answer = await add(rig, **body)
    assert_error(answer, 422, "invalid", "base_url")
    detail = answer.json()["detail"]
    assert "http://ollama:11434" in detail and "host.docker.internal" in detail
    sent = {"engine": "api", "model": "llama3.1:8b", **body}
    answer = await rig.call("POST", "/models/test", sent, **{"Accept-Language": "fr"})
    assert answer.json()["detail"].startswith("localhost est le serveur lui-même :")


async def test_a_chatgpt_plan_needs_no_key_nor_model_and_signs_in_only_there(rig):
    answer = await add(rig, engine="chatgpt-subscription", model=None, api_key=None)
    assert answer.status_code == 201, answer.text
    model = answer.json()["model"]
    assert model["engine"] == "chatgpt-subscription" and model["signed_in"] is False
    assert_error(await rig.call("POST", "/models/server/sign-in"), 409, "not_available")


COPILOT = {"provider": "github-copilot", "model": None, "api_key": None}


async def test_github_copilot_is_a_plan_and_never_an_api(rig, tmp_path, monkeypatch):
    listed = (await rig.call("GET", "/models")).json()["providers"]
    offered = next(p for p in listed if p["id"] == "github-copilot")
    assert offered["engines"] == ["copilot-subscription"] and offered["name"] == "GitHub Copilot"
    assert not (offered["needs_key"] or offered["model_required"] or offered["local"])
    answer = await add(rig, **COPILOT, engine="copilot-subscription")
    assert answer.status_code == 201, answer.text
    model = answer.json()["model"]
    assert (model["engine"], model["signed_in"]) == ("copilot-subscription", False)
    assert model["label"] == "GitHub Copilot" and model["model"] is None
    # An app older than this plan sends the only engine it knows.
    answer = await add(rig, **{**COPILOT, "model": "claude-test"}, engine="api")
    assert answer.json()["model"]["engine"] == "copilot-subscription"
    answer = await add(rig, **{**COPILOT, "api_key": APP_KEY}, engine="copilot-subscription")
    assert_error(answer, 422, "invalid", "api_key")
    answer = await add(rig, **COPILOT, engine="chatgpt-subscription")
    assert_error(answer, 422, "invalid", "engine")

    login = tmp_path / "copilot" / "signed-in"
    login.parent.mkdir()
    login.touch()
    models = (await rig.call("GET", "/models")).json()["models"]
    assert next(m for m in models if m["id"] == model["id"])["signed_in"] is True
    signed = (await rig.call("POST", f"/models/{model['id']}/sign-in")).json()
    assert signed.get("signed_in") is True or signed.get("sign_in", {}).get("signed_in") is True


async def test_signing_in_to_github_gives_the_page_and_the_code(rig, monkeypatch):
    from lineup_agent.engine import EngineNeedsLogin
    from lineup_agent.engine_copilot import CopilotEngine

    async def sign_in(self):
        return EngineNeedsLogin("https://github.com/login/device", "ABCD-1234")

    monkeypatch.setattr(CopilotEngine, "sign_in", sign_in)
    monkeypatch.setattr(CopilotEngine, "not_ready", lambda self: None)
    model = (await add(rig, **COPILOT, engine="copilot-subscription")).json()["model"]
    answer = await rig.call("POST", f"/models/{model['id']}/sign-in")
    assert "https://github.com/login/device" in answer.text and "ABCD-1234" in answer.text

    runtime = ModelsRuntime(
        rig.app.state.settings,
        ModelStore(Path(rig.app.state.settings.data_dir) / "o.json"),
        None,
        lambda _: None,
    )
    spec = rig.app.state.models.find(model["id"])
    test = await runtime.test(spec)
    assert test == {"ok": False, "error": "sign_in", "detail": "Sign in to GitHub Copilot first."}

    # The plan turned itself off on another engine (model): the test starts nothing.
    home = Path(rig.app.state.settings.data_dir) / "copilot"
    home.mkdir(exist_ok=True)
    (home / "signed-in").touch()
    CopilotEngine(model="other", home=home, program=None).break_down()
    test = await runtime.test(spec)
    detail = "the engine is off until the agent restarts"
    assert test == {"ok": False, "error": "unavailable", "detail": detail}


async def test_without_its_sdk_github_copilot_is_not_offered(rig, monkeypatch):
    from dataclasses import replace

    from lineup_agent import engines

    plan = engines.SIGN_IN_PLANS["copilot-subscription"]
    absent = replace(plan, installed=lambda: False)
    monkeypatch.setitem(engines.SIGN_IN_PLANS, "copilot-subscription", absent)
    listed = (await rig.call("GET", "/models")).json()["providers"]
    assert "github-copilot" not in {p["id"] for p in listed}
    answer = await add(rig, **COPILOT, engine="copilot-subscription")
    assert_error(answer, 409, "not_available", "provider")


async def test_the_screen_is_off_without_models_in_app(rig):
    rig.app.state.settings = rig.app.state.settings.model_copy(update={"models_in_app": False})
    assert_error(await rig.call("GET", "/models"), 404, "not_found")


async def test_only_a_paired_app_may_change_the_list(rig):
    rig.token = "lu_" + "x" * 40
    assert (await add(rig)).status_code == 401
    assert (await rig.call("PUT", "/models/active", {"id": SERVER})).status_code == 401


# --- Who answers, and the tests of a connection -------------------------------------------------


@respx.mock
async def test_a_test_before_saving_asks_the_model_and_never_repeats_the_key(rig, tmp_path):
    runtime = ModelsRuntime(
        rig.app.state.settings, ModelStore(tmp_path / "other.json"), rig.agent.brain, rig.agent.use
    )
    rig.app.state.models = runtime
    route = respx.post(OPENAI).mock(return_value=httpx.Response(200, json=completion("OK")))
    body = {"provider": "openai", "engine": "api", "model": "gpt-test", "api_key": APP_KEY}
    answer = await rig.call("POST", "/models/test", body)
    assert answer.status_code == 200, answer.text
    assert answer.json()["test"] == {"ok": True}
    request = route.calls[0].request
    assert request.headers["authorization"] == f"Bearer {APP_KEY}"
    # Room for a reasoning model to think before its one word.
    assert json.loads(request.content)["max_completion_tokens"] >= 1024
    assert not (tmp_path / "other.json").exists()

    # A provider's error: a sentence in the app's language, its own message and no JSON.
    said = {"error": {"message": "Invalid API key.", "type": "AuthError"}}
    for status, answered, french in (
        (401, said, "Cette clé n'est pas acceptée. Le fournisseur dit : Invalid API key."),
        (401, None, "Cette clé n'est pas acceptée."),
        (404, [{"error": "No such model"}], "Le fournisseur a répondu 404. Il dit : No such model"),
    ):
        reply = httpx.Response(status, json=answered) if answered else httpx.Response(status)
        respx.post(OPENAI).mock(return_value=reply)
        headers = {"Accept-Language": "fr"}
        test = (await rig.call("POST", "/models/test", body, **headers)).json()["test"]
        assert test == {"ok": False, "error": "refused", "detail": french}


def test_the_programs_of_the_models_picked_are_started_with_the_agent(tmp_path, monkeypatch):
    from lineup_agent.engine_cli import Program

    started: list[str] = []
    monkeypatch.setattr(Program, "start", lambda self: started.append(self.cli.name))
    monkeypatch.setattr(llm_models, "sdk_installed", lambda: True)
    store = ModelStore(tmp_path / MODELS_FILE)
    for n, (provider, engine) in enumerate(
        [("openai", "chatgpt-subscription"), ("anthropic", "subscription"), ("openai", "api")]
    ):
        store.models.append(ModelSpec(id=f"mdl_{n}", provider=provider, engine=engine, model="m"))
    server = Brain(FakeLLM([]), "server-model")
    runtime = ModelsRuntime(env(tmp_path), store, server, lambda _: None)
    for active, background, expected in (
        (SERVER, None, []),
        ("mdl_0", None, ["codex"]),
        ("mdl_1", "mdl_0", ["claude-code", "codex"]),
        ("mdl_2", None, []),
    ):
        started.clear()
        store.active, store.background = active, background
        runtime.start_programs()
        assert sorted(started) == expected


@respx.mock
async def test_a_typed_servers_error_body_is_never_repeated(no_dns, tmp_path):
    settings = env(tmp_path)
    spec = ModelSpec(
        id="mdl_00000001",
        provider="openai-compatible",
        engine="api",
        model="m",
        base_url="http://ollama.example.com:8080/v1",
    )
    respx.post("http://ollama.example.com:8080/v1/chat/completions").mock(
        return_value=httpx.Response(500, text="internal secret page")
    )
    runtime = ModelsRuntime(settings, ModelStore(tmp_path / MODELS_FILE), None, lambda _: None)
    test = await runtime.test(spec)
    assert test["ok"] is False and "internal secret page" not in test["detail"]


async def test_typed_addresses_stay_off_the_servers_own_network(no_dns):
    assert await llm_models.lan_addresses("ollama.example.com", 11434) == ["192.168.1.50"]
    assert await llm_models.lan_addresses("203.0.113.7", 80) == ["203.0.113.7"]
    for host in ("own.example.com", "127.0.0.1", "169.254.169.254", "::1", "nowhere.example"):
        with pytest.raises(dev_providers.HostNotAllowed):
            await llm_models.lan_addresses(host, 80)


async def test_a_typed_server_is_checked_at_every_connection(monkeypatch):
    async def to_loopback(_host: str, _port: int) -> list[str]:
        return ["127.0.0.1"]

    monkeypatch.setattr(dev_providers, "resolve", to_loopback)
    async with llm_models.lan_http(timeout=2) as http:
        with pytest.raises(httpx.ConnectError):
            await http.get("http://ollama.example.com:11434/v1/models")


def test_an_api_model_with_a_typed_address_goes_through_the_guard(tmp_path):
    spec = ModelSpec(
        id="mdl_00000002",
        provider="ollama",
        engine="api",
        model="m",
        base_url="http://192.168.1.50:11434/v1",
    )
    brain = app_brain(spec, env(tmp_path))
    assert brain.model == "m" and brain.engine is None and brain.api_fallback
    assert brain.llm._quiet and isinstance(brain.llm._http._transport, llm_models._LanTransport)


def test_a_chatgpt_plan_with_a_key_falls_back_on_the_api_and_without_one_doesnt(tmp_path):
    settings = env(tmp_path)
    plan = ModelSpec(id="mdl_00000003", provider="openai", engine="chatgpt-subscription", model="")
    brain = app_brain(plan, settings)
    assert brain.engine is not None and not brain.api_fallback
    from pydantic import SecretStr

    keyed = ModelSpec(
        id="mdl_00000004",
        provider="openai",
        engine="chatgpt-subscription",
        model="gpt-test",
        api_key=SecretStr(APP_KEY),
    )
    brain = app_brain(keyed, settings)
    assert brain.engine is not None and brain.api_fallback


def test_the_model_picked_answers_again_after_a_restart_or_the_servers_when_it_cant(tmp_path):
    path = tmp_path / MODELS_FILE
    path.write_text(
        json.dumps(
            {
                "active": "mdl_0000000a",
                "models": [
                    {
                        "id": "mdl_0000000a",
                        "provider": "openai",
                        "engine": "api",
                        "model": "gpt-test",
                        "api_key": APP_KEY,
                    },
                ],
            }
        )
    )
    settings = env(tmp_path)
    applied: list[Brain] = []
    server = Brain(FakeLLM([]), "server-model")

    runtime = ModelsRuntime(
        settings,
        ModelStore(path),
        server,
        applied.append,
        builder=lambda spec, _s: Brain(FakeLLM([]), spec.model),
    )
    runtime.start()
    assert [b.model for b in applied] == ["gpt-test"] and runtime.active == "mdl_0000000a"

    def broken(_spec, _settings):
        raise llm_models.ModelError(409, "not_available", "no extra")

    # Even turned off in the app, .env's model answers when the one picked can't.
    kept = json.loads(path.read_text())
    path.write_text(json.dumps({**kept, "server_off": True}))
    applied.clear()
    runtime = ModelsRuntime(settings, ModelStore(path), server, applied.append, builder=broken)
    runtime.start()
    assert applied == [server] and runtime.active == SERVER
    listed = runtime.list_json()["models"][0]
    assert listed["active"] and not listed["off"]


def test_models_off_in_the_app_hands_the_turns_to_the_servers_model_at_once(tmp_path):
    from lineup_agent.main import live_switches

    settings = env(tmp_path, llm_api_key=ENV_KEY)
    agent = make_agent(FakeLLM([]), ToolRegistry([]))
    server = agent.brain
    picked = Brain(FakeLLM([]), "gpt-test")
    store = ModelStore(tmp_path / MODELS_FILE)
    store.models.append(ModelSpec(id="mdl_0000000b", provider="openai", engine="api", model="m"))
    store.active = "mdl_0000000b"
    runtime = ModelsRuntime(settings, store, server, agent.use, builder=lambda _s, _t: picked)
    runtime.start()
    app = FastAPI()
    app.state.agent, app.state.models, app.state.settings = agent, runtime, settings
    app.state.hub_features = set()
    switch = live_switches(app, settings, ToolRegistry([]))["models"]

    assert agent.brain.model == "gpt-test"
    assert switch(False) and agent.brain == server
    assert runtime.active == "mdl_0000000b" and not app.state.settings.models_in_app
    assert switch(True) and agent.brain.model == "gpt-test"
    assert app.state.settings.models_in_app and "models" in app.state.hub_features


def test_models_on_in_the_app_opens_the_list_when_the_server_started_without_it(tmp_path):
    from lineup_agent.main import live_switches

    settings = env(tmp_path, llm_api_key=ENV_KEY, models_in_app=False)
    agent = make_agent(FakeLLM([]), ToolRegistry([]))
    app = FastAPI()
    app.state.agent, app.state.models, app.state.settings = agent, None, settings
    app.state.hub_features = set()
    assert live_switches(app, settings, ToolRegistry([]))["models"](True)
    assert isinstance(app.state.models, ModelsRuntime) and app.state.models.active == SERVER
    assert app.state.settings.models_in_app and "models" in app.state.hub_features


def test_the_features_list_names_the_model_that_answers_once_models_is_off(tmp_path):
    from lineup_agent.hub_features import BY_NAME, _description

    settings = env(tmp_path, llm_api_key=ENV_KEY, llm_model="claude-sonnet-5-6")
    app = FastAPI()
    app.state.feature_notes = {"models": lambda language: llm_models.off_note(settings, language)}
    english = _description(app, BY_NAME["models"], "en")
    assert english.endswith(
        "When off, the server's model answers: Anthropic (Claude) claude-sonnet-5-6."
    )
    assert " : Anthropic (Claude) claude-sonnet-5-6." in _description(app, BY_NAME["models"], "fr")
    for language in ("es", "zh"):
        assert "claude-sonnet-5-6" in _description(app, BY_NAME["models"], language)
    assert _description(app, BY_NAME["meals"], "en") == BY_NAME["meals"].about["en"]


def test_an_unreadable_file_leaves_the_servers_model(tmp_path):
    path = tmp_path / MODELS_FILE
    path.write_text("{not json")
    store = ModelStore(path)
    assert store.models == [] and store.active == SERVER
    path.write_text(json.dumps({"active": "x", "models": [{"id": "../etc", "provider": "openai"}]}))
    store = ModelStore(path)
    assert store.models == [] and store.active == SERVER


# --- Who does what: the background role ---------------------------------------------------


def ask(text: str = "Summarize this.") -> dict:
    return {
        "model": "claude-haiku-env",
        "max_tokens": 50,
        "system": "You summarize.",
        "messages": [{"role": "user", "content": text}],
    }


def background_of(rig: Rig, env_llm: FakeLLM) -> RoleClient:
    background = Background()
    background.follow(rig.models.background_role)
    return RoleClient(background, env_llm)


def said(response) -> str:
    return response.content[0]["text"]


async def test_background_work_follows_the_model_picked_for_the_chat_by_default(rig):
    env_llm = FakeLLM([text_response("From .env.")] * 3)
    client = background_of(rig, env_llm)
    data = (await rig.call("GET", "/models")).json()
    assert data["roles"] == {"chat": SERVER, "background": None}
    assert said(await client.create(**ask())) == "From .env."
    assert env_llm.requests[0]["model"] == "claude-haiku-env"

    model_id = (await add(rig)).json()["model"]["id"]
    await rig.call("PUT", "/models/active", {"id": model_id})
    assert said(await client.create(**ask())) == "From gpt-test."
    # The background model's own name, not the one .env set for this job.
    assert rig.built[model_id].requests[-1]["model"] == "gpt-test"
    # The chat and the background share one brain for the model.
    assert rig.agent.brain.llm is rig.built[model_id]


async def test_background_work_given_its_own_model_from_the_next_call(rig, tmp_path):
    env_llm = FakeLLM([])
    client = background_of(rig, env_llm)
    chat = (await add(rig)).json()["model"]["id"]
    cheap = (await add(rig, model="gpt-mini")).json()["model"]["id"]
    await rig.call("PUT", "/models/active", {"id": chat})

    answer = await rig.call("PUT", "/models/roles", {"background": cheap})
    assert answer.status_code == 200, answer.text
    assert answer.json()["roles"] == {"chat": chat, "background": cheap}
    assert answer.json()["active"] == chat
    assert said(await client.create(**ask())) == "From gpt-mini."
    assert json.loads((tmp_path / MODELS_FILE).read_text())["roles"] == {"background": cheap}
    assert ModelStore(tmp_path / MODELS_FILE).background == cheap
    # The chat stays on its model.
    assert (await rig.agent.ask(Conversation(id="c"), "Hi")).text == "From gpt-test."

    answer = await rig.call("PUT", "/models/roles", {"background": None})
    assert answer.json()["roles"]["background"] is None
    assert said(await client.create(**ask())) == "From gpt-test."

    # .env's model may take the background while another answers the chat.
    await rig.call("PUT", "/models/roles", {"background": SERVER})
    env_llm._responses.append(text_response("From .env."))
    assert said(await client.create(**ask())) == "From .env."
    assert env_llm.requests[0]["model"] == "claude-haiku-env"


async def test_a_background_model_that_cant_answer_hands_the_call_to_envs(rig, caplog):
    class Refusing:
        async def create(self, **_kwargs):
            raise LLMError("The model server answered 429.")

    model_id = (await add(rig)).json()["model"]["id"]
    rig.models._brains[model_id] = Brain(Refusing(), "gpt-test")
    await rig.call("PUT", "/models/roles", {"background": model_id})
    env_llm = FakeLLM([text_response("From .env.")])
    with caplog.at_level("WARNING", logger="lineup_agent.model_roles"):
        assert said(await background_of(rig, env_llm).create(**ask())) == "From .env."
    assert env_llm.requests[0]["model"] == "claude-haiku-env"
    assert model_id in caplog.text and "LLMError" in caplog.text


async def test_what_only_envs_provider_can_take_stays_on_envs_model(rig):
    model_id = (await add(rig)).json()["model"]["id"]
    await rig.call("PUT", "/models/roles", {"background": model_id})
    env_llm = FakeLLM([text_response("From .env.")] * 2)
    client = background_of(rig, env_llm)
    search = {**ask(), "tools": [{"type": "web_search_20250305", "name": "web_search"}]}
    assert said(await client.create(**search)) == "From .env."
    upload = {"type": "document", "source": {"type": "file", "file_id": "file_1"}}
    scan = {**ask(), "messages": [{"role": "user", "content": [upload]}]}
    assert said(await client.create(**scan)) == "From .env."
    assert rig.built[model_id].requests == []


async def test_removing_or_turning_off_the_background_model_follows_the_chat_again(rig):
    chat = (await add(rig)).json()["model"]["id"]
    other = (await add(rig, model="gpt-mini")).json()["model"]["id"]
    await rig.call("PUT", "/models/active", {"id": chat})
    await rig.call("PUT", "/models/roles", {"background": other})
    assert (await rig.call("DELETE", f"/models/{other}")).status_code == 204
    assert (await rig.call("GET", "/models")).json()["roles"]["background"] is None

    await rig.call("PUT", "/models/roles", {"background": SERVER})
    answer = await rig.call("PUT", "/models/server", {"on": False})
    assert answer.json()["roles"] == {"chat": chat, "background": None}
    assert_error(
        await rig.call("PUT", "/models/roles", {"background": SERVER}), 409, "off", "background"
    )


async def test_the_roles_route_refuses_what_it_cant_do(rig):
    assert_error(await rig.call("PUT", "/models/roles", {}), 422, "invalid", "background")
    assert_error(
        await rig.call("PUT", "/models/roles", {"background": "mdl_00000000"}),
        404,
        "not_found",
        "background",
    )
    assert_error(await rig.call("PUT", "/models/roles", {"background": 3}), 404, "not_found")
    rig.app.state.settings = rig.app.state.settings.model_copy(update={"models_in_app": False})
    assert (await rig.call("PUT", "/models/roles", {"background": None})).status_code == 404


async def test_models_off_sends_the_background_to_envs_model(rig):
    model_id = (await add(rig)).json()["model"]["id"]
    await rig.call("PUT", "/models/active", {"id": model_id})
    assert rig.models.background_role() is not None
    rig.models.pause()
    assert rig.models.background_role() is None
    rig.models.start()
    assert rig.models.background_role().model_id == model_id


def test_a_file_written_before_roles_reads_as_following_the_chat(tmp_path):
    path = tmp_path / MODELS_FILE
    model = {"id": "mdl_0000000a", "provider": "openai", "engine": "api", "model": "m"}
    path.write_text(json.dumps({"active": "mdl_0000000a", "models": [model]}))
    assert ModelStore(path).background is None
    path.write_text(json.dumps({"models": [model], "roles": {"background": "mdl_0000000f"}}))
    assert ModelStore(path).background is None
    path.write_text(json.dumps({"models": [model], "roles": {"background": "mdl_0000000a"}}))
    assert ModelStore(path).background == "mdl_0000000a"


class FakePlan:
    def __init__(self, answer: str) -> None:
        self.answer, self.calls, self.available = answer, [], True

    async def complete(self, system, text, *, builtin=(), files=None, max_turns=1) -> str:
        self.calls.append((text, tuple(builtin)))
        return self.answer


async def test_plan_calls_go_to_the_background_models_plan_then_envs():
    env_plan, role_plan = FakePlan("From .env's plan."), FakePlan("From the role's plan.")
    role: list[Role | None] = [None]
    background = Background()
    background.follow(lambda: role[0])
    env_llm = FakeLLM([text_response("From .env's API.")])
    client = RoleClient(background, env_llm)

    # Following .env's: its plan first, as before.
    first = SubscriptionFirst(env_plan, client)
    assert said(await first.create(**ask())) == "From .env's plan."
    engine = plan_for(client, env_plan)
    assert await engine.complete("s", "q", builtin=["WebSearch"]) == "From .env's plan."

    # A background model on a plan: its plan takes plain prompts and searches alike.
    role[0] = Role("mdl_0000000a", "anthropic", Brain(NoApi(), "m", role_plan))
    assert said(await first.create(**ask())) == "From the role's plan."
    assert await engine.complete("s", "q", builtin=["WebSearch"]) == "From the role's plan."

    # On the API: a plain prompt goes to it, a search with a plan's own tool to .env's plan.
    api = FakeLLM([text_response("From the role's API.")] * 2)
    role[0] = Role("mdl_0000000b", "openai", Brain(api, "gpt-mini"))
    assert said(await first.create(**ask())) == "From the role's API."
    assert await engine.complete("s", "q") == "From the role's API."
    assert await engine.complete("s", "q", builtin=["WebSearch"]) == "From .env's plan."
    assert [r["model"] for r in api.requests] == ["gpt-mini", "gpt-mini"]


def test_open_models_hands_the_background_to_the_registry(tmp_path):
    background = Background()
    agent = make_agent(FakeLLM([]), ToolRegistry([]))
    settings = env(tmp_path, llm_api_key=ENV_KEY)
    runtime = llm_models.open_models(settings, agent.brain, agent.use, background)
    assert background.role() is None and runtime.background is None
