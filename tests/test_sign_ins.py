"""The models' sign-ins: a Claude token renewed from a page, and the user told in time."""

from __future__ import annotations

import json
import os
import stat
import sys
from datetime import UTC, datetime, timedelta
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

import httpx
import pytest
from fastapi.testclient import TestClient
from test_agent import FakeEngine
from test_engine import FakeSdk, ResultMessage, init

from coder import app as coder_app
from coder import setup_token as coder_token
from lineup_agent import main, sign_ins
from lineup_agent.agent import Agent
from lineup_agent.config import get_settings
from lineup_agent.conversations import Conversation
from lineup_agent.engine import ClaudeCodeEngine, NoApi, SubscriptionUnavailable
from lineup_agent.llm import LLMError, OpenAICompatibleClient
from lineup_agent.prompts import PromptConfig
from lineup_agent.setup_token import SetupToken
from lineup_agent.sign_in_watch import CoderToken, Secret, SignInWatch, TokenLogin
from lineup_agent.sign_ins import CHATGPT, COPILOT, ClaudeTokens, Refusals, fingerprint
from lineup_agent.tools import ToolError, ToolRegistry

OLD = "sk-ant-oat01-" + "o" * 60
NEW = "sk-ant-oat01-" + "n" * 60
OTHER = "sk-ant-oat01-" + "x" * 60
ADDRESS = "https://claude.ai/oauth/authorize?code=true&state=s1"
GOOD = "good-code#s1"
NOON = datetime(2026, 5, 4, 10, 0, tzinfo=UTC)

# `claude setup-token` on a terminal, as Claude Code 2.1.355 draws it, then `claude -p`.
FAKE_CLAUDE = f"""#!{sys.executable}
import json, os, sys, termios, fcntl, struct
assert "LLM_API_KEY" not in os.environ
if sys.argv[1] == "-p":
    print(json.dumps({{"is_error": os.environ["CLAUDE_CODE_OAUTH_TOKEN"] != {NEW!r}}}))
    sys.exit(0)
assert sys.argv[1:] == ["setup-token"] and sys.stdin.isatty()
wide = struct.unpack("HHHH", fcntl.ioctl(0, termios.TIOCGWINSZ, b"0" * 8))[1]
assert wide >= 500
out = lambda text: (sys.stdout.write(text), sys.stdout.flush())
out("\\x1b[1mBrowser didn't open?\\x1b[0m\\r\\n")
out("\\x1b]8;;{ADDRESS}\\x07{ADDRESS}\\x1b]8;;\\x07\\r\\n> ")
code = sys.stdin.readline().strip()
if code != {GOOD!r}:
    out("\\x1b[31mOAuth\\x1b[1Cerror\\x1b[0m: That code wasn't accepted.\\r\\nPress Enter")
    sys.stdin.readline()
token = os.environ.get("FAKE_TOKEN", {NEW!r})
out("Your token:\\r\\n\\x1b[33m" + token + "\\x1b[39m\\r\\nStore it.")
sys.stdin.readline()
"""


@pytest.fixture(autouse=True)
def fresh(monkeypatch):
    monkeypatch.setattr(sign_ins.TOKENS, "_renewed", {})
    monkeypatch.setattr(sign_ins.TOKENS, "_dates", {})
    monkeypatch.setattr(sign_ins.TOKENS, "_file", None)
    monkeypatch.setattr(sign_ins.REFUSED, "_counts", {})
    monkeypatch.setattr(sign_ins, "RENEWAL_LINKS", [])


@pytest.fixture
def program(tmp_path, monkeypatch):
    monkeypatch.setenv("LLM_API_KEY", "sk-secret-of-the-agent")
    path = tmp_path / "claude"
    path.write_text(FAKE_CLAUDE)
    path.chmod(path.stat().st_mode | stat.S_IXUSR)

    async def ensure() -> Path:
        return path

    return ensure


def there(folder: Path) -> bool:
    return folder.exists()


# --- The command ---------------------------------------------------------------------------------


async def test_the_command_gives_an_address_then_a_token_that_works(program):
    setup = SetupToken(program)
    assert await setup.start() == ADDRESS
    folder, process = Path(setup._folder), setup._process
    assert await setup.start() == ADDRESS and setup._process is process
    assert await setup.finish(f" {GOOD}\n") == NEW
    await process.wait()
    assert not there(folder)


async def test_a_refused_code_gives_nothing_and_a_new_sign_in_works(program):
    setup = SetupToken(program)
    await setup.start()
    assert await setup.finish("wrong-code#s1") is None
    with pytest.raises(ToolError, match="No Claude sign-in"):
        await setup.finish(GOOD)
    await setup.start()
    assert await setup.finish("bad\x1bcode#s1") is None
    assert await setup.finish(GOOD) == NEW


async def test_a_token_that_does_not_work_replaces_nothing(program, monkeypatch):
    from lineup_agent import setup_token

    plain = setup_token._environment
    monkeypatch.setattr(setup_token, "_environment", lambda f: plain(f) | {"FAKE_TOKEN": OTHER})
    setup = SetupToken(program)
    await setup.start()
    with pytest.raises(ToolError, match="does not work"):
        await setup.finish(GOOD)


async def test_without_the_program_there_is_no_sign_in():
    async def missing():
        return None

    with pytest.raises(ToolError, match="not installed"):
        await SetupToken(missing).start()


# --- The tokens ----------------------------------------------------------------------------------


def test_a_renewed_token_stands_for_the_old_one_until_the_settings_change(tmp_path):
    file = tmp_path / "claude-tokens.json"
    tokens = ClaudeTokens(clock=lambda: NOON)
    tokens.open(file)
    assert tokens.current(OLD) == OLD
    assert tokens.ends(OLD) == (NOON + timedelta(days=365), False)
    tokens.renew(OLD, NEW)

    again = ClaudeTokens(clock=lambda: NOON + timedelta(days=100))
    again.open(file)
    assert again.current(OLD) == NEW
    assert again.ends(OLD) == (NOON + timedelta(days=365), True)
    assert again.current(OTHER) == OTHER
    assert oct(file.stat().st_mode & 0o777) == "0o600"
    assert OLD not in file.read_text()


def test_an_unreadable_file_leaves_the_settings_tokens(tmp_path):
    for text in ("{", "[]", '{"renewed": 1, "dates": {}}', '{"renewed": {}, "dates": {"a": 1}}'):
        file = tmp_path / "claude-tokens.json"
        file.write_text(text)
        tokens = ClaudeTokens()
        tokens.open(file)
        assert tokens.current(OLD) == OLD


# --- What answers --------------------------------------------------------------------------------

SIGNED_OUT = "Failed to authenticate. API Error: 401 OAuth access token is invalid."


async def test_a_refused_token_is_noticed_and_a_new_one_answers_at_once(tmp_path):
    sdk = FakeSdk([init(), ResultMessage(is_error=True, result=SIGNED_OUT)])
    engine = ClaudeCodeEngine(model="m", token=OLD, config_dir=tmp_path, sdk=sdk)
    sign_ins.RENEWAL_LINKS.append(lambda token: f"link for {fingerprint(token)}")
    assert engine.renewal_link() is None
    with pytest.raises(SubscriptionUnavailable, match="authenticate"):
        await engine.complete("s", "Hi")
    assert not engine.available
    assert engine.renewal_link() == f"link for {fingerprint(OLD)}"

    sign_ins.TOKENS.renew(OLD, NEW)
    sdk.script = [init(), ResultMessage(result="Hello.")]
    assert engine.available and engine.renewal_link() is None
    assert await engine.complete("s", "Hi") == "Hello."
    assert sdk.options.env["CLAUDE_CODE_OAUTH_TOKEN"] == NEW


async def test_another_error_is_not_a_refused_token(tmp_path):
    sdk = FakeSdk([init(), ResultMessage(is_error=True, result="API Error: 529 overloaded")])
    engine = ClaudeCodeEngine(model="m", token=OLD, config_dir=tmp_path, sdk=sdk)
    with pytest.raises(SubscriptionUnavailable):
        await engine.complete("s", "Hi")
    sign_ins.TOKENS.renew(OLD, NEW)
    assert not engine.available and not sign_ins.REFUSED.any(fingerprint(OLD))


async def test_signed_out_the_code_itself_gives_the_link():
    class SignedOut(FakeEngine):
        def renewal_link(self):
            return "https://agent.example.com/v1/claude/login?state=s7"

    agent = Agent(
        NoApi(),
        ToolRegistry([]),
        PromptConfig(assistant_name="Nova", language="en", timezone="UTC"),
        model="m",
        max_tokens=256,
        max_tool_iterations=4,
        max_history_messages=40,
        engine=SignedOut([], "", fail_after=0),
        api_fallback=False,
    )
    conversation = Conversation(id="c")
    answer = await agent.ask(conversation, "Hello?")
    assert "state=s7" in getattr(answer, "text", answer)
    assert "state=s7" not in json.dumps(conversation.messages)
    task = await agent.ask(Conversation(id="t"), "Hello?", scheduled=True)
    assert "state=s7" not in getattr(task, "text", task)


async def test_a_refused_api_key_is_noticed_and_a_good_answer_clears_it():
    status = [401]

    def answer(_request):
        return httpx.Response(
            status[0], json={"choices": [{"message": {"content": "OK"}, "finish_reason": "stop"}]}
        )

    http = httpx.AsyncClient(transport=httpx.MockTransport(answer))
    client = OpenAICompatibleClient("https://api.example.com/v1", "sk-key", http=http)
    ask = {"model": "m", "max_tokens": 5, "messages": [{"role": "user", "content": "Hi"}]}
    for _ in range(2):
        with pytest.raises(LLMError):
            await client.create(**ask)
    assert sign_ins.REFUSED.lasting(fingerprint("sk-key"))
    status[0] = 429
    with pytest.raises(LLMError):
        await client.create(**ask)
    assert sign_ins.REFUSED.lasting(fingerprint("sk-key"))
    status[0] = 200
    await client.create(**ask)
    assert not sign_ins.REFUSED.any(fingerprint("sk-key"))


# --- The watch -----------------------------------------------------------------------------------


class Setup:
    def __init__(self, token: str | None = NEW) -> None:
        self.token = token

    async def start(self) -> str:
        return ADDRESS

    async def finish(self, code: str) -> str | None:
        return self.token if code == GOOD else None


class Watched:
    def __init__(self, tmp_path, tokens=(), keys=(), public_url="https://agent.example.com"):
        self.now = NOON
        self.told: list[str] = []
        self.kept = ClaudeTokens(clock=lambda: self.now)
        self.refused = Refusals()
        self.login = TokenLogin(
            Setup(), public_url, lambda: list(tokens), kept=self.kept, refused=self.refused
        )
        self._make = lambda: SignInWatch(
            self.login,
            lambda: list(keys),
            tmp_path / "sign-ins.json",
            "Europe/Paris",
            "en",
            self.tell,
            kept=self.kept,
            refused=self.refused,
            clock=lambda: self.now,
        )

    async def tell(self, text: str) -> None:
        self.told.append(text)

    async def once(self) -> list[str]:
        self.told.clear()
        await self._make().once()
        return list(self.told)


def state_of(link: str) -> str:
    return parse_qs(urlsplit(link).query)["state"][0]


async def test_a_month_before_a_token_ends_the_user_is_told_once(tmp_path):
    watched = Watched(tmp_path, [Secret("Claude Opus", OLD)])
    watched.kept.renew(OLD, NEW)
    watched.now = NOON + timedelta(days=334)
    assert await watched.once() == []
    watched.now = NOON + timedelta(days=336)
    (text,) = await watched.once()
    assert "Claude Opus" in text and "ends Tuesday" in text and "renew your Claude" in text
    assert await watched.once() == []

    assert await watched.login.submit(state_of(watched.login.link(OLD)), GOOD)
    assert await watched.once() == []
    watched.now += timedelta(days=340)
    assert len(await watched.once()) == 1


async def test_a_token_of_unknown_age_is_told_about_earlier(tmp_path):
    watched = Watched(tmp_path, [Secret("Claude Opus", OLD)])
    assert await watched.once() == []
    watched.now = NOON + timedelta(days=280)
    (text,) = await watched.once()
    assert "at the latest" in text


async def test_refusals_are_told_once_they_last_and_again_if_they_come_back(tmp_path):
    watched = Watched(
        tmp_path,
        [Secret("Claude Opus", OLD)],
        [Secret("Mistral", "sk-app", True), Secret("OpenAI", "sk-env")],
    )
    for name in (OLD, "sk-app", "sk-env", "sk-only-tested-in-the-app"):
        watched.refused.refused(fingerprint(name))
    assert await watched.once() == []
    for name in (OLD, "sk-app", "sk-env", "sk-only-tested-in-the-app"):
        watched.refused.refused(fingerprint(name))
    watched.refused.refused(CHATGPT)
    watched.refused.refused(COPILOT)
    told = await watched.once()
    assert len(told) == 5
    assert "Claude no longer accepts" in told[0]
    assert "Mistral" in told[1] and "remove it" in told[1]
    assert "OpenAI" in told[2] and "LLM_API_KEY" in told[2]
    assert "signed out of ChatGPT" in told[3] and "signed out of GitHub Copilot" in told[4]
    assert not any("sk-" in text for text in told)
    assert await watched.once() == []

    watched.refused.worked(fingerprint("sk-app"))
    assert await watched.once() == []
    for _ in range(2):
        watched.refused.refused(fingerprint("sk-app"))
    assert len(await watched.once()) == 1


async def test_a_signed_out_mail_or_calendar_account_is_told_once(tmp_path):
    watched = Watched(tmp_path)
    out = {"acc_1": "Work"}
    watched._make = lambda: SignInWatch(
        watched.login,
        list,
        tmp_path / "sign-ins.json",
        "Europe/Paris",
        "en",
        watched.tell,
        accounts=lambda: out,
        clock=lambda: NOON,
    )
    (text,) = await watched.once()
    assert "Work" in text and "Settings, Accounts" in text
    assert await watched.once() == []
    out.clear()
    await watched.once()
    out["acc_1"] = "Work"
    assert len(await watched.once()) == 1


async def test_nothing_is_told_at_night_and_it_is_not_lost(tmp_path):
    watched = Watched(tmp_path, keys=[Secret("Mistral", "sk-app", True)])
    for _ in range(2):
        watched.refused.refused(fingerprint("sk-app"))
    watched.now = NOON.replace(hour=1)
    assert await watched.once() == []
    watched.now = NOON
    assert len(await watched.once()) == 1


async def test_without_a_public_address_the_message_gives_the_command(tmp_path):
    watched = Watched(tmp_path, [Secret("Claude Opus", OLD)], public_url=None)
    for _ in range(2):
        watched.refused.refused(fingerprint(OLD))
    (text,) = await watched.once()
    assert "claude setup-token" in text


async def test_the_refused_token_is_renewed_first(tmp_path):
    watched = Watched(tmp_path, [Secret("A", OLD), Secret("B", OTHER)])
    watched.kept.renew(OTHER, OTHER)
    assert watched.login.neediest() == OLD
    watched.refused.refused(fingerprint(OTHER))
    assert watched.login.neediest() == OTHER
    assert Watched(tmp_path).login.neediest() is None


async def test_a_refused_code_keeps_the_old_token(tmp_path):
    watched = Watched(tmp_path, [Secret("A", OLD)])
    assert not await watched.login.submit(state_of(watched.login.link(OLD)), "wrong-code")
    assert watched.kept.current(OLD) == OLD


# --- The coder's copy ----------------------------------------------------------------------------


@pytest.fixture
def coder(monkeypatch, tmp_path):
    monkeypatch.setattr(coder_app, "TOKEN", "coder-token")
    monkeypatch.setattr(coder_token, "FILE", tmp_path / "work" / "setup-token.json")
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", OLD)
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=coder_app.app))


async def test_the_coder_gets_the_renewed_token_and_keeps_it(coder):
    copy = CoderToken(coder, "http://coder:8100", "coder-token")
    await copy.follow(OLD, OLD)
    assert not coder_token.FILE.exists()
    await copy.follow(OLD, NEW)
    assert os.environ["CLAUDE_CODE_OAUTH_TOKEN"] == NEW
    assert oct(coder_token.FILE.stat().st_mode & 0o777) == "0o600"
    written = coder_token.FILE.stat().st_mtime_ns
    await copy.follow(OLD, NEW)
    assert coder_token.FILE.stat().st_mtime_ns == written
    # After a restart: the settings still hold the old one, or the user changed it.
    assert coder_token.current(OLD) == NEW and coder_token.current(OTHER) == OTHER


async def test_the_coder_s_token_route_is_guarded_and_checks_what_it_takes(coder):
    url = "http://coder:8100/setup-token"
    body = {"token": NEW, "replaces": fingerprint(OLD)}
    assert (await coder.get(url)).status_code == 401
    assert (await coder.put(url, json=body)).status_code == 401
    auth = {"Authorization": "Bearer coder-token"}
    odd = await coder.put(url, json=body | {"token": f"{NEW}\nX=1"}, headers=auth)
    assert odd.status_code == 422
    state = await coder.get(url, headers=auth)
    assert state.json() == {"fingerprint": fingerprint(OLD)} and OLD not in state.text


async def test_a_coder_that_does_not_answer_is_tried_again_later():
    def down(_request):
        raise httpx.ConnectError("down")

    http = httpx.AsyncClient(transport=httpx.MockTransport(down))
    await CoderToken(http, "http://coder:8100", "t").follow(OLD, NEW)


# --- The app -------------------------------------------------------------------------------------


def test_the_page_renews_the_token_the_assistant_answers_with(monkeypatch, tmp_path):
    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", "secret-token")
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", OLD)
    monkeypatch.setenv("PUBLIC_URL", "https://agent.example.com")
    monkeypatch.setenv("DATA_DIR", str(tmp_path))
    get_settings.cache_clear()
    try:
        with TestClient(main.app) as client:
            tools = client.app.state.agent.tools
            tool = tools.get("claude_login")
            assert tool.input_schema["properties"]["which"]["enum"] == ["assistant"]
            login = tools.token_login
            monkeypatch.setattr(login, "_setup", Setup())
            state = state_of(login.link(login.neediest()))
            page = client.get(f"/v1/claude/login?state={state}")
            assert page.status_code == 200 and "claude.ai/oauth" in page.text
            done = client.post("/v1/claude/login", data={"state": state, "code": GOOD})
            assert done.status_code == 200 and "connected again" in done.text
            assert sign_ins.TOKENS.current(OLD) == NEW
        with TestClient(main.app):
            assert sign_ins.TOKENS.current(OLD) == NEW
    finally:
        get_settings.cache_clear()
