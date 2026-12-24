"""The coder's Claude login: driven without a terminal, watched, renewed from a page."""

from __future__ import annotations

import json
import stat
import sys
import time
from datetime import UTC, datetime, timedelta
from urllib.parse import parse_qs, urlsplit

import httpx
import pytest
from fastapi.testclient import TestClient

from coder import app as coder_app
from coder import claude_login as coder_login
from coder import remote_control
from lineup_agent import main
from lineup_agent.claude_login import (
    ClaudeLogin,
    LoginWatch,
    build_claude_login_tools,
    sign_in_address,
)
from lineup_agent.config import get_settings
from lineup_agent.conversations import Conversation
from lineup_agent.tools import ToolContext, ToolError, ToolRegistry

ADDRESS = "https://claude.ai/oauth/authorize?code=true&state=s1"
GOOD = "good-code#s1"

# What `claude auth login` does over pipes (Claude Code 2.1.355).
FAKE_CLAUDE = f"""#!{sys.executable}
import json, os, sys, time
assert sys.argv[1:] == ["auth", "login"]
assert "CLAUDE_CODE_OAUTH_TOKEN" not in os.environ
print("Opening browser to sign in\\u2026\\nIf the browser didn't open, visit:")
print({ADDRESS!r})
print("Paste code here if prompted > ", end="", flush=True)
if sys.stdin.readline().strip() != {GOOD!r}:
    print("Couldn't log in: That code wasn't accepted.")
    sys.exit(1)
ends = (time.time() + 29 * 86400) * 1000
login = {{"accessToken": "a", "refreshToken": "r", "refreshTokenExpiresAt": ends}}
with open(os.path.join(os.environ["CLAUDE_CONFIG_DIR"], ".credentials.json"), "w") as out:
    json.dump({{"claudeAiOauth": login}}, out)
"""


@pytest.fixture
def container(monkeypatch, tmp_path):
    program = tmp_path / "claude"
    program.write_text(FAKE_CLAUDE)
    program.chmod(program.stat().st_mode | stat.S_IXUSR)
    config = tmp_path / "config"
    config.mkdir()
    monkeypatch.setenv("CLAUDE_CONFIG_DIR", str(config))
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "setup-token")
    monkeypatch.setattr(coder_login, "COMMAND", [str(program), "auth", "login"])
    monkeypatch.setattr(remote_control, "CONFIG", config)
    monkeypatch.setattr(remote_control, "ENABLED", config / "remote-control-on")
    return config


def write_login(config, *, refresh: str = "r", ends_in: float | None = 86400) -> None:
    ends = None if ends_in is None else (time.time() + ends_in) * 1000
    login = {"accessToken": "a", "refreshToken": refresh, "refreshTokenExpiresAt": ends}
    (config / ".credentials.json").write_text(json.dumps({"claudeAiOauth": login}))


async def test_the_coder_signs_in_with_the_code(container):
    login = coder_login.ClaudeLogin()
    assert await login.start() == ADDRESS
    assert remote_control.login_state()["known"] is False
    assert await login.finish(GOOD) is True
    assert remote_control.login_state()["signed_in"] is True


async def test_the_same_sign_in_waits_until_its_code(container):
    login = coder_login.ClaudeLogin()
    await login.start()
    first = login._process
    await login.start()
    assert login._process is first
    await login._stop()
    assert first.returncode is not None


async def test_a_refused_code_ends_the_sign_in_and_the_next_one_works(container):
    login = coder_login.ClaudeLogin()
    await login.start()
    assert await login.finish("wrong-code#s1") is False
    with pytest.raises(coder_login.LoginError):
        await login.finish(GOOD)
    await login.start()
    assert await login.finish(GOOD) is True


async def test_a_code_with_a_line_break_never_reaches_the_program(container):
    login = coder_login.ClaudeLogin()
    await login.start()
    assert await login.finish("good-code\n#s1") is False
    assert await login.finish(GOOD) is True


async def test_a_sign_in_too_old_is_replaced(container, monkeypatch):
    login = coder_login.ClaudeLogin()
    await login.start()
    old = login._process
    login._until = 0.0
    with pytest.raises(coder_login.LoginError):
        await login.finish(GOOD)
    await login.start()
    assert old.returncode is not None and login._process is not old
    await login._stop()


async def test_a_program_that_gives_no_address_is_an_error(container, monkeypatch):
    monkeypatch.setattr(coder_login, "COMMAND", [sys.executable, "-c", "print('no')"])
    with pytest.raises(coder_login.LoginError, match="no address"):
        await coder_login.ClaudeLogin().start()
    monkeypatch.setattr(coder_login, "COMMAND", ["/nowhere/claude"])
    with pytest.raises(coder_login.LoginError, match="could not be started"):
        await coder_login.ClaudeLogin().start()


def test_remote_control_waits_for_a_login_that_works(container):
    remote_control.ENABLED.touch()
    assert not remote_control.ready()
    write_login(container)
    assert remote_control.ready()
    write_login(container, ends_in=None)
    assert remote_control.ready()
    write_login(container, ends_in=-60)
    assert not remote_control.ready()
    # What Claude Code leaves once the login has ended.
    write_login(container, refresh="", ends_in=-60)
    assert not remote_control.ready()
    assert remote_control.login_state()["known"] is True


def test_remote_controls_log_starts_over_once_large(tmp_path, monkeypatch):
    log = tmp_path / "remote-control.log"
    monkeypatch.setattr(remote_control, "LOG", log)
    remote_control.trim_log()
    monkeypatch.setattr(remote_control, "LOG_MAX_BYTES", 10)
    log.write_text("short")
    remote_control.trim_log()
    assert log.read_text() == "short"
    log.write_text("far too long")
    remote_control.trim_log()
    assert log.read_text() == ""


def test_the_coders_routes_need_its_token_and_show_no_secret(container, monkeypatch):
    monkeypatch.setattr(coder_app, "TOKEN", "coder-token")
    write_login(container, refresh="refresh-secret")
    with TestClient(coder_app.app) as client:
        for method, path in (("GET", ""), ("POST", ""), ("POST", "/code")):
            assert client.request(method, f"/claude-login{path}").status_code == 401
        auth = {"Authorization": "Bearer coder-token"}
        state = client.get("/claude-login", headers=auth)
        assert set(state.json()) == {"known", "signed_in", "expires_at"}
        assert "refresh-secret" not in state.text
        early = client.post("/claude-login/code", headers=auth, json={"code": GOOD})
        assert early.status_code == 409


class Coder:
    """A stand-in for the coder's /claude-login routes."""

    def __init__(self, **state) -> None:
        self.state = {"known": True, "signed_in": True, "expires_at": None} | state
        self.url = ADDRESS
        self.up = True
        self.codes: list[str] = []

    def handle(self, request: httpx.Request) -> httpx.Response:
        if not self.up:
            raise httpx.ConnectError("down")
        assert request.headers["Authorization"] == "Bearer coder-token"
        if request.method == "GET":
            return httpx.Response(200, json=self.state)
        if request.url.path == "/claude-login":
            return httpx.Response(200, json={"url": self.url})
        self.codes.append(json.loads(request.content)["code"])
        return httpx.Response(200, json={"signed_in": self.codes[-1] == GOOD})


def login_with(coder: Coder, public_url: str | None = "https://agent.example.com/", **kwargs):
    http = httpx.AsyncClient(transport=httpx.MockTransport(coder.handle))
    return ClaudeLogin(http, "http://coder:8100/", "coder-token", public_url, **kwargs)


def state_of(link: str) -> str:
    return parse_qs(urlsplit(link).query)["state"][0]


@pytest.mark.parametrize(
    "url",
    [
        "http://claude.ai/oauth",
        "https://claude.ai.evil.example/oauth",
        "https://notclaude.ai/oauth",
        "https://claude.ai@evil.example/oauth",
        "https://user@claude.ai/oauth",
        "javascript:alert(1)",
        "https://[claude.ai",
        "https://evil.example\\.claude.ai/",
        "https://evil.example\\@claude.ai/",
        "https://evil.example#.claude.ai/",
        "https://evil.example?.claude.ai/",
        "https://evil.example\t.claude.ai/",
        "https://claude.ai:8443/oauth",
        "https://claude.ai/oauth\n",
        "https://claude.ai",
        "",
        None,
    ],
)
def test_only_claudes_own_address_is_shown(url):
    with pytest.raises(ToolError, match="not Claude's"):
        sign_in_address(url)


def test_claudes_addresses_are_shown():
    for url in (ADDRESS, "https://platform.claude.com/oauth", "https://console.anthropic.com/x"):
        assert sign_in_address(url) == url


async def test_a_link_ends_after_ten_minutes_five_refusals_or_a_success():
    now = [0.0]
    coder = Coder()
    login = login_with(coder, clock=lambda: now[0])
    state = state_of(login.link())
    for left in range(ClaudeLogin.TRIES - 1, -1, -1):
        assert login.link_valid(state)
        assert await login.submit(state, "wrong") is False
        assert login.link_valid(state) is (left > 0)
    with pytest.raises(ToolError, match="unknown or expired"):
        await login.submit(state, GOOD)

    state = state_of(login.link())
    assert await login.submit(state, f" {GOOD[:4]} {GOOD[4:]}\n") is True
    assert not login.link_valid(state)

    state = state_of(login.link())
    now[0] += ClaudeLogin.VALID_SECONDS + 1
    assert not login.link_valid(state)
    assert not login.link_valid("forged")


async def test_the_tool_gives_a_link_and_waits_for_the_user_in_a_task(ctx):
    (tool,) = build_claude_login_tools(login_with(Coder()))
    given = await tool.handler({}, ctx)
    assert given["link"].startswith("https://agent.example.com/v1/claude/login?state=")
    assert "never in the chat" in given["note"]
    assert tool.input_schema["properties"] == {"which": {"type": "string", "enum": ["coder"]}}
    with pytest.raises(ToolError, match="must be one of: coder"):
        await tool.handler({"which": "assistant"}, ctx)
    task = ToolContext(conversation=Conversation(id="t", turn=1), scheduled=True)
    with pytest.raises(ToolError, match="not from a task"):
        await tool.handler({}, task)


async def test_the_link_waits_for_the_user_once_others_words_were_read():
    login = login_with(Coder())
    registry = ToolRegistry(build_claude_login_tools(login))
    conversation = Conversation(id="t", turn=1)
    parked = await registry.run(
        "claude_login", {}, ToolContext(conversation=conversation, tainted=True)
    )
    assert parked["status"] == "waiting_for_the_user"
    assert login._links == {}
    assert conversation.proposals[0].summary == "Create a link to renew your server's Claude login"

    clean = ToolContext(conversation=Conversation(id="c", turn=1))
    assert (await registry.run("claude_login", {}, clean))["link"]
    # Nothing it opens afterwards can carry the link away.
    assert clean.account_read


class Watched:
    def __init__(self, tmp_path, coder: Coder, now: datetime, **kwargs) -> None:
        self.now = now
        self.told: list[str] = []
        self._make = lambda: LoginWatch(
            login_with(coder, **kwargs),
            tmp_path / "claude-login.json",
            "Europe/Paris",
            "en",
            self.tell,
            clock=lambda: self.now,
        )

    async def tell(self, text: str) -> None:
        self.told.append(text)

    async def once(self) -> None:
        # A new watch each time: what was told outlives a restart.
        await self._make().once()


NOON = datetime(2026, 5, 4, 10, 0, tzinfo=UTC)


async def test_the_user_is_told_once_before_the_end_and_once_after(tmp_path):
    coder = Coder(expires_at=(NOON + timedelta(days=10)).isoformat())
    watched = Watched(tmp_path, coder, NOON)
    await watched.once()
    assert watched.told == []

    watched.now = NOON + timedelta(days=7)
    await watched.once()
    await watched.once()
    assert len(watched.told) == 1
    assert "ends Thursday" in watched.told[0] and "reconnect Claude" in watched.told[0]

    watched.now = NOON + timedelta(days=10, hours=1)
    coder.state["signed_in"] = False
    await watched.once()
    await watched.once()
    assert len(watched.told) == 2 and "has ended" in watched.told[1]

    # Renewed, then near its next end.
    coder.state |= {"signed_in": True, "expires_at": (NOON + timedelta(days=40)).isoformat()}
    await watched.once()
    assert len(watched.told) == 2
    watched.now = NOON + timedelta(days=38)
    await watched.once()
    assert len(watched.told) == 3


async def test_the_watch_stays_quiet_at_night_and_when_there_is_nothing_to_say(tmp_path):
    ended = Coder(signed_in=False)
    night = Watched(tmp_path, ended, datetime(2026, 5, 4, 1, 0, tzinfo=UTC))
    await night.once()
    assert night.told == []

    never = Watched(tmp_path, Coder(known=False, signed_in=False), NOON)
    await never.once()
    ended.up = False
    down = Watched(tmp_path, ended, NOON)
    await down.once()
    assert never.told == down.told == []


async def test_without_a_public_address_the_message_gives_the_command(tmp_path):
    watched = Watched(tmp_path, Coder(signed_in=False), NOON, public_url=None)
    await watched.once()
    assert "claude auth login" in watched.told[0] and "reconnect Claude" not in watched.told[0]


@pytest.fixture
def client(monkeypatch):
    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", "secret-token")
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("ASSISTANT_NAME", "Nova")
    monkeypatch.setenv("PUBLIC_URL", "https://agent.example.com")
    get_settings.cache_clear()
    with TestClient(main.app) as test_client:
        yield test_client
    get_settings.cache_clear()


def test_the_page_leads_to_claude_and_takes_the_code(client, monkeypatch):
    coder = Coder()
    login = login_with(coder)
    monkeypatch.setattr(client.app.state.agent.tools, "claude_login", login, raising=False)
    state = state_of(login.link())

    page = client.get(f"/v1/claude/login?state={state}")
    assert page.status_code == 200
    assert 'href="https://claude.ai/oauth/authorize?code=true&amp;state=s1"' in page.text
    assert page.headers["cache-control"] == "no-store"
    assert "frame-ancestors 'none'" in page.headers["content-security-policy"]

    refused = client.post("/v1/claude/login", data={"state": state, "code": "wrong"})
    assert refused.status_code == 400
    assert "did not work" in refused.text and "claude.ai/oauth" in refused.text
    assert "wrong" not in refused.text

    done = client.post("/v1/claude/login", data={"state": state, "code": GOOD})
    assert done.status_code == 200 and "connected again" in done.text
    assert coder.codes == ["wrong", GOOD]

    again = client.post("/v1/claude/login", data={"state": state, "code": GOOD})
    assert again.status_code == 400 and "ask Nova" in again.text
    assert client.get("/v1/claude/login?state=forged").status_code == 400
    assert client.post("/v1/claude/login", content=b"x" * 5000).status_code == 413
    assert len(coder.codes) == 2


def test_the_page_never_shows_an_address_that_is_not_claudes(client, monkeypatch):
    coder = Coder()
    coder.url = "https://claude.example.com/oauth"
    login = login_with(coder)
    monkeypatch.setattr(client.app.state.agent.tools, "claude_login", login, raising=False)
    link = f"/v1/claude/login?state={state_of(login.link())}"
    page = client.get(link)
    assert page.status_code == 502 and "claude.example.com" not in page.text
    coder.up = False
    assert client.get(link).status_code == 502


def test_without_a_claude_sign_in_there_is_no_tool_and_no_link_works(client):
    assert client.app.state.agent.tools.get("claude_login") is None
    assert client.get("/v1/claude/login?state=x").status_code == 400
