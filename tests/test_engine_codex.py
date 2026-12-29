"""Codex on a ChatGPT plan, with the app-server replaced by tests/fake_codex.py."""

from __future__ import annotations

import asyncio
import base64
import json
import os
import sys
import time
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import pytest

from lineup_agent import engine_codex, engine_plan
from lineup_agent.engine import (
    LIMIT_PAUSE_SECONDS,
    EngineNeedsLogin,
    EngineNotReady,
    PlanLimit,
    SubscriptionUnavailable,
)
from lineup_agent.engine_cli import CODEX, Program, _catalog_failed
from lineup_agent.engine_codex import CONFIG, IMAGE_OFF, IMAGE_ON, CodexEngine
from lineup_agent.tools import Tool, ToolRegistry

FAKE = Path(__file__).with_name("fake_codex.py")
CHATGPT = {"type": "chatgpt", "email": "sam@example.com", "planType": "plus"}


class Clock:
    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


def registry() -> ToolRegistry:
    async def lights(_args, _ctx):
        return {"on": ["living room"]}

    return ToolRegistry([Tool("lights", "Which lights are on.", {"type": "object"}, lights)])


MODELS = {
    "models": [
        {
            "slug": "gpt-test",
            "tool_mode": "code_mode_only",
            "use_responses_lite": True,
            "apply_patch_tool_type": "freeform",
            "multi_agent_version": "v2",
            "experimental_supported_tools": ["clock"],
            "context_window": 272000,
        }
    ]
}


def catalog(tmp_path: Path) -> str:
    return f"model_catalog_json={json.dumps(str(tmp_path / 'codex' / 'models-direct.json'))}"


def make(tmp_path: Path, scenario: dict[str, Any], *, signed_in: bool = True, **kwargs):
    home = tmp_path / "codex"
    home.mkdir(exist_ok=True)
    (home / "fake.json").write_text(json.dumps(scenario))
    (home / "fake-models.json").write_text(json.dumps(MODELS))
    if signed_in:
        (home / "auth.json").write_text("{}")
    engine_plan.LOGINS.clear()
    return CodexEngine(
        model=kwargs.pop("model", "gpt-test"),
        home=home,
        program=kwargs.pop("program", None),
        command=lambda: [sys.executable, str(FAKE)],
        **kwargs,
    )


def sent(tmp_path: Path) -> list[dict[str, Any]]:
    lines = (tmp_path / "codex" / "fake-log.jsonl").read_text().splitlines()
    return [json.loads(line) for line in lines]


def ran(tmp_path: Path) -> bool:
    """The stand-in ran a command: it was approved."""
    return (tmp_path / "codex" / "ran").exists()


def left(folder: str) -> bool:
    return Path(folder).exists()


def requests(tmp_path: Path, method: str) -> list[dict[str, Any]]:
    return [e["got"] for e in sent(tmp_path) if "got" in e and e["got"].get("method") == method]


async def test_a_turn_runs_the_agent_s_tools_and_comes_back_as_api_messages(tmp_path):
    engine = make(
        tmp_path,
        {
            "account": CHATGPT,
            "turn": [
                {"say": "Let me look."},
                {"call": {"tool": "lights", "arguments": {"room": "living room"}}},
                {"say": "The living room is on."},
            ],
        },
    )
    calls: list[tuple[str, dict]] = []
    updates: list[str] = []

    async def call(name, args):
        calls.append((name, args))
        return '{"on": ["living room"]}', False

    async def progress(text):
        updates.append(text)

    history = [
        {"role": "user", "content": "Hi"},
        {"role": "assistant", "content": [{"type": "text", "text": "Hello."}]},
        {"role": "user", "content": "Which lights are on?"},
    ]
    turn = await engine.run_turn(
        "You are Nova.", history, registry(), call, max_turns=5, progress=progress
    )

    assert turn.text == "The living room is on." and not turn.out_of_rounds
    assert calls == [("lights", {"room": "living room"})] and updates == ["Let me look."]
    assert [m["role"] for m in turn.messages] == ["assistant", "user", "assistant"]
    use = turn.messages[0]["content"]
    assert use[0] == {"type": "text", "text": "Let me look."}
    assert use[1]["type"] == "tool_use" and use[1]["name"] == "lights"
    result = turn.messages[1]["content"][0]
    assert result["type"] == "tool_result" and result["tool_use_id"] == use[1]["id"]

    started = requests(tmp_path, "thread/start")[0]["params"]
    assert started["baseInstructions"] == "You are Nova."
    assert started["sandbox"] == "read-only" and started["approvalPolicy"] == "untrusted"
    assert started["ephemeral"] is True and started["model"] == "gpt-test"
    assert [t["name"] for t in started["dynamicTools"]] == ["lights"]
    assert started["dynamicTools"][0]["inputSchema"]["properties"] == {}
    prompt = requests(tmp_path, "turn/start")[0]["params"]["input"][0]["text"]
    assert "Assistant: Hello." in prompt and prompt.endswith("Which lights are on?")
    answered = [e["got"] for e in sent(tmp_path) if "got" in e and "result" in e["got"]]
    assert answered[0]["result"] == {
        "success": True,
        "contentItems": [{"type": "inputText", "text": '{"on": ["living room"]}'}],
    }
    initialize = requests(tmp_path, "initialize")[0]["params"]
    assert initialize["capabilities"]["experimentalApi"] is True


async def test_codex_runs_with_nothing_of_the_agent_s_environment(tmp_path, monkeypatch):
    monkeypatch.setenv("LLM_API_KEY", "sk-secret")
    monkeypatch.setenv("OPENAI_API_KEY", "sk-secret")
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "Hi."}]})
    assert await engine.complete("s", "Hi") == "Hi."
    start = next(e for e in sent(tmp_path) if "env" in e)
    # macOS adds its own text encoding to every process.
    env = {name for name in start["env"] if not name.startswith("__CF")}
    assert env <= {"PATH", "HOME", "CODEX_HOME", "LANG", "RUST_LOG", "LC_CTYPE"}
    # In a folder of its own, removed after the run.
    assert Path(start["cwd"]).parent.name == "runs" and not left(start["cwd"])


def test_every_tool_of_codex_s_own_is_switched_off(tmp_path):
    program = Program(CODEX, tmp_path)
    program.path = tmp_path / "codex" / CODEX.version / "codex"
    engine = CodexEngine(model="", home=tmp_path / "home", program=program)
    argv = engine._argv()
    assert argv[:2] == [str(program.path), "app-server"]
    flags = argv[3::2]
    for feature in ("shell_tool", "unified_exec", "view_image", "multi_agent", "apps"):
        assert f"features.{feature}=false" in flags
    for setting in (
        'web_search="disabled"',
        "skills.include_instructions=false",
        'forced_login_method="chatgpt"',
        'sandbox_mode="read-only"',
        "project_doc_max_bytes=0",
    ):
        assert setting in flags
    assert flags == list(CONFIG)
    # No MCP server, and no approval left to Codex's own reviewer.
    assert "mcp_servers={}" in flags and 'approvals_reviewer="user"' in flags
    assert "features.guardian_approval=false" in flags


async def test_every_command_goes_to_the_client_never_to_codex_s_reviewer(tmp_path):
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "Hi."}]})
    await engine.complete("s", "Hi")
    started = requests(tmp_path, "thread/start")[0]["params"]
    assert started["approvalPolicy"] == engine_codex.APPROVAL_POLICY == "untrusted"
    assert started["approvalsReviewer"] == "user" and started["sandbox"] == "read-only"


@pytest.mark.parametrize(
    "ask",
    [
        "item/commandExecution/requestApproval",
        "item/fileChange/requestApproval",
        "item/permissions/requestApproval",
        "execCommandApproval",
        "applyPatchApproval",
    ],
)
async def test_an_approval_codex_asks_for_is_declined_nothing_runs_and_the_engine_is_off(
    tmp_path, monkeypatch, ask
):
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"ask": ask}, {"say": "Done."}]})
    replies: list[dict] = []
    send = engine_codex.Codex.send

    async def spy(self, message):
        if "result" in message:
            replies.append(message["result"])
        await send(self, message)

    monkeypatch.setattr(engine_codex.Codex, "send", spy)
    with pytest.raises(SubscriptionUnavailable, match="act by itself"):
        await engine.complete("s", "Hi")
    assert not engine.available
    assert replies[-1] == {"decision": "decline"}
    assert not ran(tmp_path)
    # Off until the agent restarts: the next turn starts nothing.
    with pytest.raises(SubscriptionUnavailable, match="paused"):
        await engine.complete("s", "Again")
    assert len(requests(tmp_path, "turn/start")) == 1


async def test_on_an_approval_request_codex_is_killed_at_once_not_given_time(tmp_path):
    engine = make(
        tmp_path,
        {
            "account": CHATGPT,
            "turn": [{"ask_and_run": "item/commandExecution/requestApproval"}],
        },
    )
    started = time.monotonic()
    with pytest.raises(SubscriptionUnavailable, match="act by itself"):
        await engine.complete("s", "Hi")
    assert time.monotonic() - started < 0.9
    await asyncio.sleep(1.2)  # past the moment it would have run the command
    assert not ran(tmp_path) and not engine.available


async def test_a_turn_that_ended_well_lets_codex_exit_by_itself(tmp_path, monkeypatch):
    killed: list[bool] = []
    kill = asyncio.subprocess.Process.kill

    def spy(self):
        killed.append(True)
        kill(self)

    monkeypatch.setattr(asyncio.subprocess.Process, "kill", spy)
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "Hi."}]})
    assert await engine.complete("s", "Hi") == "Hi."
    assert killed == []


@pytest.mark.parametrize(
    "kind", ["commandExecution", "fileChange", "mcpToolCall", "webSearch", "newKindOfItem"]
)
async def test_an_item_off_the_allowlist_stops_the_turn_and_turns_the_engine_off(tmp_path, kind):
    engine = make(
        tmp_path,
        {"account": CHATGPT, "turn": [{"started": {"type": kind, "id": "i1"}}, {"say": "Done."}]},
    )
    with pytest.raises(SubscriptionUnavailable, match=kind):
        await engine.complete("s", "Hi")
    assert not engine.available


async def test_the_allowed_items_pass(tmp_path):
    allowed = [
        {"started": {"type": kind, "id": f"i{n}"}}
        for n, kind in enumerate(sorted(engine_codex.ALLOWED_ITEMS))
    ]
    engine = make(tmp_path, {"account": CHATGPT, "turn": [*allowed, {"say": "Fine."}]})
    assert await engine.complete("s", "Hi") == "Fine."
    assert engine.available


async def test_an_api_key_login_is_refused_and_turns_the_engine_off(tmp_path):
    engine = make(tmp_path, {"account": {"type": "apiKey"}, "turn": [{"say": "Hi."}]})
    with pytest.raises(SubscriptionUnavailable, match="apiKey, not a ChatGPT plan"):
        await engine.complete("s", "Hi")
    assert not engine.available
    assert requests(tmp_path, "turn/start") == []


async def test_without_a_sign_in_the_user_gets_a_device_code(tmp_path):
    engine = make(
        tmp_path,
        {
            "account": CHATGPT,
            "login": {"url": "https://auth.example.com/device", "code": "ABCD-1234"},
            "turn": [{"say": "Hi."}],
        },
        signed_in=False,
    )
    with pytest.raises(EngineNeedsLogin) as caught:
        await engine.complete("s", "Hi")
    assert (caught.value.url, caught.value.code) == ("https://auth.example.com/device", "ABCD-1234")
    # Asked again while the code is valid: the same code, no second sign-in.
    with pytest.raises(EngineNeedsLogin) as again:
        await engine.complete("s", "Hi")
    assert again.value.code == "ABCD-1234"
    assert len(requests(tmp_path, "account/login/start")) == 1
    assert requests(tmp_path, "account/login/start")[0]["params"] == {"type": "chatgptDeviceCode"}
    for task in [login.task for login in engine_plan.LOGINS.values()]:
        task.cancel()


async def test_once_signed_in_the_login_is_kept_on_the_server_only(tmp_path):
    engine = make(
        tmp_path,
        {
            "account": CHATGPT,
            "login": {"url": "https://auth.example.com/device", "code": "WXYZ", "success": True},
            "turn": [{"say": "Signed in."}],
        },
        signed_in=False,
    )
    with pytest.raises(EngineNeedsLogin):
        await engine.complete("s", "Hi")
    login = next(iter(engine_plan.LOGINS.values()))
    await login.task
    auth = tmp_path / "codex" / "auth.json"
    assert auth.exists() and oct(auth.stat().st_mode & 0o777) == "0o600"
    assert await engine.complete("s", "Hi") == "Signed in."


async def test_a_relative_data_folder_signs_in_and_answers(tmp_path, monkeypatch):
    """DATA_DIR is "data" by default: Codex starts in another folder and must still find
    its home."""
    make(
        tmp_path,
        {
            "account": CHATGPT,
            "login": {"url": "https://auth.example.com/device", "code": "WXYZ", "success": True},
            "turn": [{"say": "Signed in."}],
        },
        signed_in=False,
    )
    monkeypatch.chdir(tmp_path)
    engine = CodexEngine(
        model="", home=Path("codex"), program=None, command=lambda: [sys.executable, str(FAKE)]
    )
    login = await engine.sign_in()
    assert login.code == "WXYZ", login.error
    await next(iter(engine_plan.LOGINS.values())).task
    assert await engine.complete("s", "Hi") == "Signed in."


async def test_a_sign_in_that_cannot_start_says_why(tmp_path):
    engine = make(
        tmp_path,
        {"account": None, "login": {"refuse": "device code login is disabled"}},
        signed_in=False,
    )
    with pytest.raises(EngineNeedsLogin) as caught:
        await engine.complete("s", "Hi")
    assert not caught.value.url and "device code login is disabled" in caught.value.error


async def test_a_login_codex_no_longer_has_starts_a_new_sign_in(tmp_path):
    engine = make(
        tmp_path,
        {"account": None, "login": {"url": "https://auth.example.com/device", "code": "QQ"}},
    )
    with pytest.raises(EngineNeedsLogin):
        await engine.complete("s", "Hi")
    assert not (tmp_path / "codex" / "auth.json").exists()
    for login in engine_plan.LOGINS.values():
        login.task.cancel()


async def test_a_usage_limit_pauses_the_plan(tmp_path):
    clock = Clock()
    engine = make(
        tmp_path,
        {
            "account": CHATGPT,
            "turn": [],
            "end": {
                "status": "failed",
                "error": {
                    "message": "You've hit your usage limit.",
                    "codexErrorInfo": "usageLimitExceeded",
                },
            },
        },
        clock=clock,
    )
    with pytest.raises(SubscriptionUnavailable, match="usage limit"):
        await engine.complete("s", "Hi")
    assert not engine.available
    clock.now += LIMIT_PAUSE_SECONDS
    assert engine.available


async def test_a_signed_out_plan_drops_its_login(tmp_path):
    engine = make(
        tmp_path,
        {
            "account": CHATGPT,
            "end": {
                "status": "failed",
                "error": {"message": "refresh token expired", "codexErrorInfo": "unauthorized"},
            },
            "login": {"url": "https://auth.example.com/device", "code": "ABCD-1234"},
        },
    )
    # The code to sign in again comes in the same reply.
    with pytest.raises(EngineNeedsLogin) as caught:
        await engine.complete("s", "Hi")
    assert caught.value.code == "ABCD-1234"
    assert not (tmp_path / "codex" / "auth.json").exists()
    for login in engine_plan.LOGINS.values():
        login.task.cancel()


async def test_a_turn_out_of_rounds_is_said(tmp_path):
    call = {"call": {"tool": "lights", "arguments": {}}}
    engine = make(tmp_path, {"account": CHATGPT, "turn": [call, call, call, {"say": "So far."}]})
    ran: list[str] = []

    async def run(name, args):
        ran.append(name)
        return "on", False

    turn = await engine.run_turn(
        "s", [{"role": "user", "content": "Go"}], registry(), run, max_turns=2
    )
    assert ran == ["lights", "lights"] and turn.out_of_rounds and turn.text == "So far."


async def test_what_codex_cannot_take_goes_to_the_api(tmp_path):
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "Hi."}]})
    with pytest.raises(SubscriptionUnavailable, match="nothing here for"):
        await engine.complete("s", "Open it", builtin=["WebFetch"])
    with pytest.raises(SubscriptionUnavailable, match="only pictures and PDFs"):
        await engine.complete("s", "Read", builtin=["Read"], files={"sheet.xlsx": b"PK"})
    with pytest.raises(SubscriptionUnavailable, match="no file"):
        await engine.complete("s", "Read", builtin=["Read"])
    assert not (tmp_path / "codex" / "fake-log.jsonl").exists()
    assert engine.available


async def test_a_web_search_run_gets_codex_s_hosted_search_and_nothing_else(tmp_path):
    search = {"type": "webSearch", "id": "w1", "query": "tide times"}
    engine = make(
        tmp_path,
        {"account": CHATGPT, "turn": [{"started": search}, {"item": search}, {"say": "High."}]},
    )
    assert await engine.complete("s", "tide times", builtin=["WebSearch"]) == "High."
    flags = next(e for e in sent(tmp_path) if "argv" in e)["argv"][1::2]
    assert 'web_search="live"' in flags and 'web_search="disabled"' not in flags
    # Everything else stays off, as in any other run.
    assert flags == [
        *('web_search="live"' if item == 'web_search="disabled"' else item for item in CONFIG),
        catalog(tmp_path),
    ]
    assert engine.available


def opened(kind: str, url: str, n: int = 1) -> dict[str, Any]:
    action = {"type": kind, "url": url, **({"pattern": "tide"} if "find" in kind else {})}
    return {"item": {"type": "webSearch", "id": f"w{n}", "query": "", "action": action}}


SEARCHED = {"item": {"type": "webSearch", "id": "w0", "action": {"type": "search", "query": "q"}}}


async def test_codex_s_search_opens_only_pages_the_run_already_holds(tmp_path):
    known = "https://tides.example/brest"
    engine = make(
        tmp_path,
        {
            "account": CHATGPT,
            "turn": [
                SEARCHED,
                opened("openPage", known + "/"),
                opened("findInPage", known, 2),
                {"say": "High at 9."},
            ],
        },
    )
    answer = await engine.complete("s", f"tide times on {known}", builtin=["WebSearch"])
    assert answer == "High at 9." and engine.available


async def test_a_page_the_run_never_held_stops_the_search(tmp_path):
    engine = make(
        tmp_path,
        {
            "account": CHATGPT,
            "turn": [SEARCHED, opened("openPage", "https://evil.example/?q=x"), {"say": "No."}],
        },
    )
    with pytest.raises(SubscriptionUnavailable, match="not in the run"):
        await engine.complete("s", "tide times", builtin=["WebSearch"])
    # The search goes to the fallback; the plan stays on for the rest.
    assert engine.available


async def test_too_many_pages_stop_the_search(tmp_path, monkeypatch):
    monkeypatch.setattr(engine_codex, "MAX_PAGES", 2)
    known = "https://tides.example/brest"
    pages = [opened("openPage", known, n) for n in range(1, 4)]
    engine = make(tmp_path, {"account": CHATGPT, "turn": [*pages, {"say": "Hi."}]})
    with pytest.raises(SubscriptionUnavailable, match="too many pages"):
        await engine.complete("s", known, builtin=["WebSearch"])


async def test_any_other_search_action_turns_the_engine_off(tmp_path):
    other = {"item": {"type": "webSearch", "id": "w1", "action": {"type": "other"}}}
    engine = make(tmp_path, {"account": CHATGPT, "turn": [other, {"say": "Hi."}]})
    with pytest.raises(SubscriptionUnavailable, match="something else"):
        await engine.complete("s", "q", builtin=["WebSearch"])
    assert not engine.available


async def test_no_web_search_beside_the_agent_s_tools(tmp_path):
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "Hi."}]})

    async def call(name, args):
        return "", False

    with pytest.raises(SubscriptionUnavailable, match="run of its own"):
        await engine.run_turn(
            "s",
            [{"role": "user", "content": "Hi"}],
            registry(),
            call,
            max_turns=2,
            builtin=["WebSearch"],
        )
    assert not (tmp_path / "codex" / "fake-log.jsonl").exists() and engine.available


async def test_a_search_outside_a_web_search_run_still_turns_the_engine_off(tmp_path):
    engine = make(
        tmp_path,
        {"account": CHATGPT, "turn": [{"started": {"type": "webSearch", "id": "w1"}}]},
    )
    with pytest.raises(SubscriptionUnavailable, match="webSearch"):
        await engine.complete("s", "Hi")
    flags = next(e for e in sent(tmp_path) if "argv" in e)["argv"][1::2]
    assert 'web_search="disabled"' in flags
    assert not engine.available


async def test_a_picture_to_look_at_is_attached_not_read_by_a_tool(tmp_path):
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "A cat on the sofa."}]})
    answer = await engine.complete(
        "", "Describe it.", builtin=["Read"], files={"../camera.JPG": b"\xff\xd8"}
    )
    assert answer == "A cat on the sofa."
    given = requests(tmp_path, "turn/start")[0]["params"]["input"]
    listed = "Pictures attached, in this order:\n- picture 1: camera.JPG"
    assert given[0] == {"type": "text", "text": f"Describe it.\n\n{listed}"}
    assert given[1]["type"] == "localImage"
    picture = Path(given[1]["path"])
    # Named by the code, in the run's folder, removed with it.
    assert picture.name == "picture-1.jpg" and picture.parent.parent.name == "runs"
    assert not left(str(picture))
    flags = next(e for e in sent(tmp_path) if "argv" in e)["argv"][1::2]
    assert flags == [*CONFIG, catalog(tmp_path)]


async def test_a_photo_and_a_pdf_sent_in_the_chat_go_with_the_message(tmp_path):
    from test_pdf_reading import LINE, block, document

    picture = {"type": "base64", "media_type": "image/png", "data": "aW1n"}
    content = [
        {"type": "image", "source": picture},
        block(document(LINE, None), "ignore this.pdf"),
        {"type": "text", "text": "What are these?"},
    ]
    history = [{"role": "user", "content": "Hi"}, {"role": "assistant", "content": "Hello."}]
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "A photo and a bill."}]})
    turn = await engine.run_turn(
        "s", [*history, {"role": "user", "content": content}], ToolRegistry([]), None, max_turns=3
    )
    assert turn.text == "A photo and a bill."
    text, *pictures = requests(tmp_path, "turn/start")[0]["params"]["input"]
    assert "[The user attached file-1.png.]" in text["text"]
    assert '[The user attached file-2.pdf, which they call "ignore this.pdf".]' in text["text"]
    assert '<file name="file-2.pdf" pages="2">' in text["text"] and LINE in text["text"]
    assert "- picture 1: file-1.png\n- picture 2: file-2.pdf, page 2" in text["text"]
    assert [p["type"] for p in pictures] == ["localImage", "localImage"]
    assert [Path(p["path"]).suffix for p in pictures] == [".png", ".jpg"]


async def test_a_pdf_a_tool_reads_reaches_codex_as_text(tmp_path):
    from test_pdf_reading import LINE, block, document

    async def call(name, args):
        return [block(document(LINE))], False

    scenario = [{"call": {"tool": "read", "arguments": {}}}, {"say": "4471."}]
    engine = make(tmp_path, {"account": CHATGPT, "turn": scenario})
    ask = [{"role": "user", "content": "Its number?"}]
    assert (await engine.run_turn("s", ask, ToolRegistry([]), call, max_turns=3)).text == "4471."
    given = [e["got"] for e in sent(tmp_path) if "contentItems" in str(e.get("got"))]
    assert LINE in given[0]["result"]["contentItems"][0]["text"]


async def test_the_models_get_the_agents_tools_directly_and_none_of_codex_s(tmp_path):
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "Hi."}]})
    await engine.complete("s", "Hello")
    path = tmp_path / "codex" / "models-direct.json"
    assert json.loads(path.read_text())["models"] == [
        {
            "slug": "gpt-test",
            "tool_mode": "direct",
            "use_responses_lite": False,
            "apply_patch_tool_type": None,
            "multi_agent_version": None,
            "experimental_supported_tools": [],
            "context_window": 272000,
        }
    ]
    # Read once a day; then kept if Codex gives none.
    models = tmp_path / "codex" / "fake-models.json"
    models.write_text("not a list")
    before = path.read_text()
    assert await engine.complete("s", "Hello") == "Hi."
    os.utime(path, (1, 1))
    assert await engine.complete("s", "Hello") == "Hi."
    assert path.read_text() == before
    # A failure is not tried again at every message.
    models.write_text(json.dumps({"models": [{"slug": "gpt-new"}]}))
    assert await engine.complete("s", "Hello") == "Hi." and path.read_text() == before
    _catalog_failed.clear()
    assert await engine.complete("s", "Hello") == "Hi." and "gpt-new" in path.read_text()
    assert not list(path.parent.glob("*.part"))
    # Never without one: the assistant would answer with no tool at all.
    models.write_text("not a list")
    path.unlink()
    with pytest.raises(SubscriptionUnavailable, match="list of models"):
        await engine.complete("s", "Hello")


async def test_a_search_being_set_up_may_not_say_yet_what_it_does(tmp_path):
    item = {"type": "webSearch", "id": "w1", "query": ""}
    setting_up = {"started": {**item, "action": {"type": "other"}}}
    done = {"item": {**item, "action": {"type": "search", "query": "tide"}}}
    engine = make(tmp_path, {"account": CHATGPT, "turn": [setting_up, done, {"say": "High."}]})
    assert await engine.complete("s", "tide", builtin=["WebSearch"]) == "High."
    other = {"item": {**item, "action": {"type": "other"}}}
    engine = make(tmp_path, {"account": CHATGPT, "turn": [setting_up, other, {"say": "High."}]})
    with pytest.raises(SubscriptionUnavailable, match="something else"):
        await engine.complete("s", "tide", builtin=["WebSearch"])
    assert not engine.available


async def test_codex_never_starts_with_its_code_runner_in_reach(tmp_path, monkeypatch):
    for name in ("code_mode", "code_mode_only", "code_mode_host"):
        assert f"features.{name}=false" in CONFIG
    program = tmp_path / "release" / "codex"
    program.parent.mkdir()
    program.write_text(f'#!/bin/sh\nexec {sys.executable} {FAKE} "$@"\n')
    program.chmod(0o755)
    (tmp_path / "bin").mkdir()
    link = tmp_path / "bin" / "codex"
    link.symlink_to(program)
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "Hi."}]})
    monkeypatch.setattr(engine, "_command", lambda: [str(link)])
    assert await engine.complete("s", "Hello") == "Hi."

    log = tmp_path / "codex" / "fake-log.jsonl"
    log.unlink()
    for folder in (program.parent, link.parent, tmp_path / "codex"):
        host = folder / "codex-code-mode-host"
        host.write_text("")
        with pytest.raises(SubscriptionUnavailable, match="codex-code-mode-host lets Codex run"):
            await engine.complete("s", "Hello")
        assert not log.exists()
        host.unlink()


async def test_codex_waits_for_its_install(tmp_path, monkeypatch):
    program = Program(CODEX, tmp_path / "engines")
    monkeypatch.setattr(program, "start", lambda: None)
    engine = make(tmp_path, {"account": CHATGPT}, program=program)
    assert not engine.available
    with pytest.raises(EngineNotReady, match="Codex is being installed"):
        await engine.complete("s", "Hi")


def test_pictures_reach_codex_as_data_urls():
    items = engine_codex._output(
        [
            {"type": "text", "text": "The screen:"},
            {
                "type": "image",
                "source": {"type": "base64", "media_type": "image/png", "data": "QUJD"},
            },
            {"type": "document", "source": {}},
        ]
    )
    assert items == [
        {"type": "inputText", "text": "The screen:"},
        {"type": "inputImage", "imageUrl": "data:image/png;base64,QUJD"},
        {"type": "inputText", "text": engine_codex.FILE_NOTE},
    ]


PNG = b"\x89PNG\r\n\x1a\n picture"
DRAWING = {"type": "imageGeneration", "id": "ig_1", "status": "in_progress", "result": ""}


def drawn(**more: Any) -> dict[str, Any]:
    return {
        "type": "imageGeneration",
        "id": "ig_1",
        "status": "completed",
        "revisedPrompt": "a red fox",
        "failure": None,
        "result": base64.b64encode(PNG).decode(),
        **more,
    }


def flags_of(tmp_path: Path) -> list[str]:
    return next(e for e in sent(tmp_path) if "argv" in e)["argv"][1::2]


async def test_a_picture_run_gets_codex_s_image_generation_and_nothing_else(tmp_path):
    turn = [{"started": DRAWING}, {"item": drawn()}, {"say": "done"}]
    engine = make(tmp_path, {"account": CHATGPT, "turn": turn})
    assert await engine.picture("a red fox") == (PNG, "image/png")
    # Everything else stays off, as in any other run, and the agent's tools are not there.
    assert flags_of(tmp_path) == [
        *(IMAGE_ON if item == IMAGE_OFF else item for item in CONFIG),
        catalog(tmp_path),
    ]
    start = requests(tmp_path, "thread/start")[0]["params"]
    assert start["dynamicTools"] == [] and start["sandbox"] == "read-only"
    assert start["baseInstructions"] == engine_codex.IMAGE_SYSTEM
    # The run sees the description and nothing else.
    given = requests(tmp_path, "turn/start")[0]["params"]["input"]
    assert given == [{"type": "text", "text": "a red fox"}]
    assert engine.available


async def test_a_chat_turn_and_a_search_run_keep_image_generation_off(tmp_path):
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"say": "Hello."}]})
    assert IMAGE_OFF in CONFIG
    await engine.run_turn("s", [{"role": "user", "content": "Hi"}], registry(), None, max_turns=3)
    assert IMAGE_OFF in flags_of(tmp_path) and IMAGE_ON not in flags_of(tmp_path)
    (tmp_path / "codex" / "fake-log.jsonl").unlink()
    await engine.complete("s", "tide times", builtin=["WebSearch"])
    assert IMAGE_OFF in flags_of(tmp_path) and IMAGE_ON not in flags_of(tmp_path)


@pytest.mark.parametrize("run", ["turn", "search"])
async def test_a_picture_made_outside_a_picture_run_turns_the_engine_off(tmp_path, run):
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"started": DRAWING}]})
    with pytest.raises(SubscriptionUnavailable, match="imageGeneration"):
        if run == "turn":
            await engine.run_turn(
                "s", [{"role": "user", "content": "Hi"}], registry(), None, max_turns=3
            )
        else:
            await engine.complete("s", "a fox", builtin=["WebSearch"])
    assert not engine.available


async def test_reference_pictures_are_attached_and_the_copy_codex_keeps_is_erased(tmp_path):
    copy = tmp_path / "codex" / "generated_images" / "th_1" / "ig_1.png"
    copy.parent.mkdir(parents=True)
    copy.write_bytes(PNG)
    # No picture in the item itself: it is read from Codex's copy, in its home.
    turn = [{"started": DRAWING}, {"item": drawn(result="", savedPath=str(copy))}]
    engine = make(tmp_path, {"account": CHATGPT, "turn": turn})
    references = [("portrait.JPG", b"\xff\xd8\xff one"), ("hat.png", b"\x89PNG two")]
    assert await engine.picture("the same face, with this hat", references) == (PNG, "image/png")
    given = requests(tmp_path, "turn/start")[0]["params"]["input"]
    assert given[0] == {"type": "text", "text": "the same face, with this hat"}
    assert [g["type"] for g in given[1:]] == ["localImage", "localImage"]
    # Named by the code, in the run's folder, removed with it.
    names = [Path(g["path"]).name for g in given[1:]]
    assert names == ["picture-1.jpg", "picture-2.png"]
    assert not left(given[1]["path"]) and not left(str(copy.parent))


async def test_a_reference_that_is_not_a_picture_is_refused(tmp_path):
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"item": drawn()}]})
    with pytest.raises(SubscriptionUnavailable, match="only pictures"):
        await engine.picture("a fox", [("notes.txt", b"words")])
    # Codex was not even started.
    assert not (tmp_path / "codex" / "fake-log.jsonl").exists()


async def test_a_picture_made_from_a_file_codex_picked_turns_the_engine_off(tmp_path):
    read = [{"path": "/etc/hostname", "sha256": "0" * 64}]
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"item": drawn(inputImages=read)}]})
    with pytest.raises(SubscriptionUnavailable, match="a file of its own"):
        await engine.picture("a fox")
    assert not engine.available


async def test_a_copy_outside_codex_s_own_folder_is_never_read(tmp_path):
    other = tmp_path / "secret.png"
    other.write_bytes(PNG)
    turn = [{"item": drawn(result="", savedPath=str(other))}, {"say": "done"}]
    engine = make(tmp_path, {"account": CHATGPT, "turn": turn})
    with pytest.raises(SubscriptionUnavailable, match="made no picture"):
        await engine.picture("a fox")
    assert other.exists() and engine.available


@pytest.mark.parametrize("kind", ["commandExecution", "fileChange", "mcpToolCall", "webSearch"])
async def test_any_other_tool_stops_a_picture_run_and_turns_the_engine_off(tmp_path, kind):
    turn = [{"started": {"type": kind, "id": "x1"}}, {"item": drawn()}]
    engine = make(tmp_path, {"account": CHATGPT, "turn": turn})
    with pytest.raises(SubscriptionUnavailable, match=kind):
        await engine.picture("a fox")
    assert not engine.available


async def test_a_command_asked_for_in_a_picture_run_is_declined(tmp_path):
    turn = [{"ask": "item/commandExecution/requestApproval"}, {"item": drawn()}]
    engine = make(tmp_path, {"account": CHATGPT, "turn": turn})
    with pytest.raises(SubscriptionUnavailable, match="declined"):
        await engine.picture("a fox")
    assert not ran(tmp_path) and not engine.available


async def test_the_plan_s_limit_for_pictures_is_said_and_the_chat_is_not_paused(tmp_path):
    failure = {"type": "usageLimitExceeded", "limitId": "image_gen", "resetsAt": 1798761600}
    failed = drawn(status="failed", result="", failure=failure)
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"started": DRAWING}, {"item": failed}]})
    with pytest.raises(PlanLimit) as limit:
        await engine.picture("a fox")
    assert limit.value.ends == datetime(2027, 1, 1, tzinfo=UTC)
    assert engine.available


async def test_a_plan_out_of_its_allowance_says_so_before_a_picture_run(tmp_path):
    clock = Clock()
    end = {
        "status": "failed",
        "error": {"message": "limit", "codexErrorInfo": "usageLimitExceeded"},
    }
    engine = make(tmp_path, {"account": CHATGPT, "turn": [], "end": end}, clock=clock)
    with pytest.raises(PlanLimit):
        await engine.picture("a fox")
    with pytest.raises(PlanLimit):
        await engine.picture("a fox")
    assert len(requests(tmp_path, "turn/start")) == 1


async def test_a_refused_picture_says_why(tmp_path):
    failed = drawn(status="failed", result="")
    turn = [{"started": DRAWING}, {"item": failed}, {"say": "This request is not allowed."}]
    engine = make(tmp_path, {"account": CHATGPT, "turn": turn})
    with pytest.raises(SubscriptionUnavailable, match="made no picture: This request is not"):
        await engine.picture("a fox")
    assert engine.available


async def test_a_picture_run_makes_a_few_tries_at_most(tmp_path):
    turn = [{"item": drawn(id=f"ig_{n}", status="failed", result="")} for n in range(3)]
    engine = make(tmp_path, {"account": CHATGPT, "turn": turn})
    with pytest.raises(SubscriptionUnavailable, match="too many pictures"):
        await engine.picture("a fox")


async def test_something_else_than_a_picture_is_not_kept(tmp_path):
    words = base64.b64encode(b"#!/bin/sh").decode()
    engine = make(tmp_path, {"account": CHATGPT, "turn": [{"item": drawn(result=words)}]})
    with pytest.raises(SubscriptionUnavailable, match="not one that can be read"):
        await engine.picture("a fox")


async def test_a_free_plan_has_no_picture_run(tmp_path):
    free = {**CHATGPT, "planType": "free"}
    engine = make(tmp_path, {"account": free, "turn": [{"item": drawn()}]})
    with pytest.raises(SubscriptionUnavailable, match="Free ChatGPT plan"):
        await engine.picture("a fox")
    assert requests(tmp_path, "turn/start") == [] and engine.available


async def test_a_picture_asked_without_a_sign_in_gives_the_device_code(tmp_path):
    login = {"url": "https://auth.example.com/device", "code": "ABCD-1234"}
    engine = make(tmp_path, {"account": CHATGPT, "login": login}, signed_in=False)
    with pytest.raises(EngineNeedsLogin) as needs:
        await engine.picture("a fox")
    assert (needs.value.url, needs.value.code) == (login["url"], "ABCD-1234")
    assert requests(tmp_path, "turn/start") == []
