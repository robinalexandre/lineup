from __future__ import annotations

import json
import logging
from urllib.parse import parse_qs, urlsplit

import httpx
import pytest
import respx
from conftest import FakeLLM, text_response, tool_response
from fastapi.testclient import TestClient

from lineup_agent import main
from lineup_agent.agent import Agent
from lineup_agent.config import get_settings
from lineup_agent.conversations import Conversation
from lineup_agent.drive_login import (
    DriveLogin,
    build_drive_login_tools,
    build_drive_logins,
    remotes_behind,
)
from lineup_agent.prompts import PromptConfig
from lineup_agent.tools import RcloneDrive, ToolContext, ToolError, ToolRegistry

URL = "http://drive.test:5572"
APPLE_ID = "sam@example.com"
PASSWORD = "right & proper"
CODE = "123456"
ICLOUD = {"type": "iclouddrive", "apple_id": APPLE_ID, "password": "obscured", "cookies": "c=1"}


class FakeRclone:
    """The sidecar through an iCloud login: rclone's config and its questions. As the real
    one, it sends a refused request back whole beside its error."""

    def __init__(self, remotes=None, *, first="2fa_do", router=respx):
        self.remotes = remotes or {"icloud": dict(ICLOUD)}
        self.first = first
        self.logged_in = False
        self.calls = []
        router.post(url__startswith=URL).mock(side_effect=self.answer)

    def called(self, command):
        return [body for path, body in self.calls if path == command]

    def answer(self, request):
        command, body = request.url.path.strip("/"), json.loads(request.content)
        self.calls.append((command, body))
        if command == "config/get":
            return httpx.Response(200, json=self.remotes.get(body["name"], {}))
        if command == "config/update":
            return self.update(body)
        if command == "operations/list" and not self.logged_in:
            return self.refused(body, "trust token expired, please reauth")
        return httpx.Response(200, json={"list": []})

    def refused(self, body, error):
        return httpx.Response(500, json={"error": error, "input": body, "status": 500})

    def update(self, body):
        opt = body["opt"]
        if not opt.get("continue"):
            if body["parameters"]["password"] != PASSWORD:
                return self.refused(body, "sign in failed: incorrect username or password")
            self.logged_in = not self.first
            return httpx.Response(200, json={"State": self.first, "Option": None, "Error": ""})
        if opt["result"] != CODE:
            return self.refused(body, "validate2FACode failed: HTTP error 400")
        self.logged_in = True
        return httpx.Response(200, json={"State": "", "Option": None, "Error": "", "Result": ""})


class Clock:
    def __init__(self):
        self.now = 1000.0

    def __call__(self):
        return self.now


@pytest.fixture
async def http():
    async with httpx.AsyncClient() as client:
        yield client


def a_drive(http, name="icloud", remote="icloud:", backend="iclouddrive"):
    return RcloneDrive(http, URL, "agent", "pw", name, remote, backend=backend)


def a_login(http, **kwargs):
    clock = Clock()
    return DriveLogin(a_drive(http, **kwargs), "https://agent.example.com/", clock), clock


def state_of(link):
    return parse_qs(urlsplit(link).query)["state"][0]


@respx.mock
async def test_the_password_on_the_page_then_the_code_in_the_chat_open_the_drive(http):
    rclone = FakeRclone()
    login, _ = a_login(http)
    with pytest.raises(ToolError, match="login was refused.*30 days.*icloud_drive_login"):
        await login.drive.folder("")

    link = await login.new_link()
    assert link.startswith("https://agent.example.com/v1/icloud/login?state=")
    assert login.apple_id == APPLE_ID
    assert await login.submit_password(state_of(link), PASSWORD) == "code_needed"
    assert login.code_waiting and PASSWORD not in repr(vars(login))

    assert await login.finish(" 123 456 ") == {"status": "connected", "drive": "icloud"}
    first, second = rclone.called("config/update")
    # Plain, whatever it looks like: rclone obscures it.
    assert first == {
        "name": "icloud",
        "parameters": {"password": PASSWORD},
        "opt": {"nonInteractive": True, "obscure": True},
    }
    assert second == {
        "name": "icloud",
        "parameters": {},
        "opt": {"nonInteractive": True, "continue": True, "state": "2fa_do", "result": CODE},
    }
    assert not login.code_waiting and not rclone.called("fscache/clear")
    assert await login.drive.folder("") == []


@respx.mock
async def test_a_login_apple_trusts_needs_no_code(http):
    FakeRclone(first="")
    login, _ = a_login(http)
    assert await login.submit_password(state_of(await login.new_link()), PASSWORD) == "connected"
    assert not login.code_waiting


@respx.mock
async def test_the_login_behind_a_wrapper_is_the_one_renewed(http):
    rclone = FakeRclone(
        {
            "shared": {"type": "alias", "remote": "papers:Documents"},
            "papers": {
                "type": "combine",
                "upstreams": '"My docs=icloud:My Documents" Desktop=icloud:Desktop',
            },
            "icloud": dict(ICLOUD),
        }
    )
    login, _ = a_login(http, remote="shared:")
    await login.submit_password(state_of(await login.new_link()), PASSWORD)
    await login.finish(CODE)
    assert {body["name"] for body in rclone.called("config/update")} == {"icloud"}
    # The check opens iCloud itself, which listing the root of a combine does not.
    assert rclone.called("operations/list") == [{"fs": "icloud:", "remote": ""}]
    # The wrappers rclone holds open are on the old login.
    assert len(rclone.called("fscache/clear")) == 1


def test_the_remotes_behind_a_wrapper():
    assert remotes_behind({"remote": "icloud:Docs"}) == ["icloud"]
    assert remotes_behind({"upstreams": "icloud:Docs nas:Papers:ro"}) == ["icloud", "nas"]
    assert remotes_behind({"type": "sftp"}) == [] and remotes_behind({"remote": "/data"}) == []


@respx.mock
async def test_without_a_first_login_by_hand_there_is_no_link(http):
    rclone = FakeRclone({"loop": {"type": "alias", "remote": "loop:"}})
    for remote in ("icloud:", "loop:"):
        login, _ = a_login(http, remote=remote)
        with pytest.raises(ToolError, match="no iCloud Drive login behind.*by hand"):
            await login.new_link()
    assert len(rclone.calls) == 2


@respx.mock
async def test_a_wrong_password_spends_the_link_and_is_never_logged(http, caplog):
    FakeRclone()
    login, _ = a_login(http)
    state = state_of(await login.new_link())
    with caplog.at_level(logging.DEBUG):
        with pytest.raises(ToolError, match="Apple refused the password") as refused:
            await login.submit_password(state, "hunter2")
        with pytest.raises(ToolError, match="unknown or expired"):
            await login.submit_password(state, PASSWORD)
    assert "hunter2" not in caplog.text + str(refused.value)
    assert not login.code_waiting


@respx.mock
async def test_a_failing_sidecar_says_nothing_of_the_password(http, caplog):
    login, _ = a_login(http)
    route = respx.post(f"{URL}/config/update")
    respx.post(f"{URL}/config/get").mock(return_value=httpx.Response(200, json=ICLOUD))
    echoed = {"error": "sign in failed: 503", "input": {"parameters": {"password": "hunter2"}}}
    answers = {
        "sidecar's log": httpx.Response(500, json=echoed),
        "sidecar's log says": httpx.Response(502, text="hunter2"),
        "DRIVE_PASSWORD": httpx.Response(401, json=echoed),
        "can't be reached": httpx.ConnectError("down"),
    }
    with caplog.at_level(logging.DEBUG):
        for said, answer in answers.items():
            route.mock(side_effect=[answer])
            with pytest.raises(ToolError, match=said) as failed:
                await login.submit_password(state_of(await login.new_link()), "hunter2")
            assert "hunter2" not in str(failed.value)
    assert "hunter2" not in caplog.text


@respx.mock
async def test_a_wrong_code_can_be_retried_then_the_login_starts_again(http, caplog):
    rclone = FakeRclone()
    login, clock = a_login(http)
    await login.submit_password(state_of(await login.new_link()), PASSWORD)
    # "sms" is a command to rclone, not a code.
    with pytest.raises(ToolError, match="6 digits"):
        await login.finish("sms")
    assert len(rclone.called("config/update")) == 1
    for _ in range(DriveLogin.CODE_TRIES - 1):
        with pytest.raises(ToolError, match="refused this code"):
            await login.finish("000000")
    with pytest.raises(ToolError, match="too many times"):
        await login.finish("000000")
    with pytest.raises(ToolError, match=r"No iCloud login is waiting.*icloud_drive_login"):
        await login.finish(CODE)

    await login.submit_password(state_of(await login.new_link()), PASSWORD)
    clock.now += DriveLogin.VALID_SECONDS + 1
    with pytest.raises(ToolError, match="No iCloud login is waiting"):
        await login.finish(CODE)
    assert "000000" not in caplog.text


@respx.mock
async def test_a_text_messages_code_works_once(http):
    FakeRclone(first="2fa_sms_1_sms")
    login, _ = a_login(http)
    await login.submit_password(state_of(await login.new_link()), PASSWORD)
    with pytest.raises(ToolError, match="must start again"):
        await login.finish("000000")
    assert not login.code_waiting
    await login.submit_password(state_of(await login.new_link()), PASSWORD)
    assert (await login.finish(CODE))["status"] == "connected"


@respx.mock
async def test_a_choice_of_phone_numbers_is_left_to_the_terminal(http):
    FakeRclone(first="2fa_sms_select")
    login, _ = a_login(http)
    with pytest.raises(ToolError, match="chosen in a terminal"):
        await login.submit_password(state_of(await login.new_link()), PASSWORD)
    assert not login.code_waiting


@respx.mock
async def test_a_drive_that_still_does_not_open_is_said(http):
    rclone = FakeRclone()
    login, _ = a_login(http)
    await login.submit_password(state_of(await login.new_link()), PASSWORD)
    rclone.update = lambda body: httpx.Response(200, json={"State": ""})
    with pytest.raises(ToolError, match="Advanced Data Protection"):
        await login.finish(CODE)


@respx.mock
async def test_the_tool_gives_a_link_then_takes_the_code(http, ctx):
    FakeRclone({"icloud": dict(ICLOUD), "jo": {**ICLOUD, "apple_id": "jo@example.com"}})
    drives = [
        a_drive(http),
        a_drive(http, "jo", "jo:"),
        a_drive(http, "nas", "nas:", "sftp"),
        a_drive(http, "other", "other:", ""),
    ]
    logins = build_drive_logins(drives, "https://agent.example.com")
    assert [login.drive.name for login in logins] == ["icloud", "jo"]
    assert [d.chat_login for d in drives] == [True, True, False, False]
    (tool,) = build_drive_login_tools(logins)
    assert set(tool.input_schema["properties"]) == {"drive", "code"}

    with pytest.raises(ToolError, match="Say which drive"):
        await tool.handler({}, ctx)
    given = await tool.handler({"drive": "jo"}, ctx)
    assert "never in the chat" in given["note"] and logins[1].apple_id == "jo@example.com"
    await logins[1].submit_password(state_of(given["link"]), PASSWORD)
    # The code goes to the login that waits for one.
    assert await tool.handler({"code": CODE}, ctx) == {"status": "connected", "drive": "jo"}

    task = ToolContext(conversation=Conversation(id="t", turn=1), scheduled=True)
    with pytest.raises(ToolError, match="not from a task"):
        await tool.handler({"drive": "jo"}, task)
    assert build_drive_login_tools([]) == []


@respx.mock
async def test_the_log_never_shows_the_code(http, caplog):
    FakeRclone()
    login, _ = a_login(http)
    await login.submit_password(state_of(await login.new_link()), PASSWORD)
    fake = FakeLLM(
        [tool_response(("t1", "icloud_drive_login", {"code": CODE})), text_response("Done.")]
    )
    agent = Agent(
        fake,
        ToolRegistry(build_drive_login_tools([login])),
        PromptConfig(assistant_name="Assistant", language="en", timezone="UTC"),
        model="test-model",
        max_tokens=256,
        max_tool_iterations=4,
        max_history_messages=40,
    )
    with caplog.at_level(logging.INFO):
        await agent.ask(Conversation(id="c"), "Here is the code")
    assert "icloud_drive_login" in caplog.text
    assert CODE not in caplog.text


def start(monkeypatch, **env):
    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN", "PUBLIC_URL"):
        monkeypatch.delenv(name, raising=False)
    drives = [{"name": "icloud", "remote": "icloud:", "backend": "iclouddrive"}]
    env = {
        "AGENT_API_TOKEN": "secret-token",
        "LLM_API_KEY": "sk-test",
        "ASSISTANT_NAME": "Nova",
        "DRIVE_URL": URL,
        "DRIVE_PASSWORD": "pw",
        "DRIVES": json.dumps(drives),
        **env,
    }
    for name, value in env.items():
        monkeypatch.setenv(name, value)
    get_settings.cache_clear()
    return TestClient(main.app)


@pytest.mark.parametrize("apps", [False, True])
def test_the_page_takes_the_drives_password_once(monkeypatch, caplog, apps):
    if apps:
        pytest.importorskip("pyicloud")
        monkeypatch.setenv("ICLOUD_APPLE_ID", "jo@example.com")
    try:
        with respx.mock(assert_all_called=False) as router, caplog.at_level(logging.DEBUG):
            FakeRclone(router=router)
            with start(monkeypatch, PUBLIC_URL="https://agent.example.com") as client:
                tools = client.app.state.agent.tools
                assert (tools.get("icloud_login") is not None) is apps
                assert tools.get("icloud_drive_login") is not None
                (login,) = tools.drive_logins
                state = state_of(client.portal.call(login.new_link))

                page = client.get(f"/v1/icloud/login?state={state}")
                # The page names the drive's account and says who keeps the password.
                assert page.status_code == 200 and APPLE_ID in page.text
                assert "rclone" in page.text and "jo@example.com" not in page.text

                form = {"state": state, "password": PASSWORD}
                sent = client.post("/v1/icloud/login", data=form)
                assert sent.status_code == 200 and "give it to Nova in the chat" in sent.text
                assert login.code_waiting and PASSWORD not in sent.text
                assert client.post("/v1/icloud/login", data=form).status_code == 400
                assert client.get(f"/v1/icloud/login?state={state}").status_code == 400
        assert PASSWORD not in caplog.text
    finally:
        get_settings.cache_clear()


def test_without_a_public_address_the_login_stays_by_hand(monkeypatch):
    try:
        with respx.mock(assert_all_called=False) as router:
            FakeRclone(router=router)
            with start(monkeypatch) as client:
                assert client.app.state.agent.tools.get("icloud_drive_login") is None
                assert client.get("/v1/icloud/login?state=x").status_code == 404
    finally:
        get_settings.cache_clear()
