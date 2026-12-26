"""Copilot on a GitHub Copilot plan: the real SDK, with the CLI replaced by
tests/fake_copilot.py. The real CLI under the same engine: tests/copilot_live.py, by hand."""

from __future__ import annotations

import asyncio
import importlib.metadata
import json
import os
import re
import sys
import time
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest

from lineup_agent import engine_copilot, engine_plan
from lineup_agent.engine import (
    FAILURE_PAUSE_SECONDS,
    LIMIT_PAUSE_SECONDS,
    EngineNeedsLogin,
    EngineNotReady,
    PlanLimit,
    SubscriptionUnavailable,
    UnknownTool,
)
from lineup_agent.engine_cli import COPILOT, COPILOT_SDK, Program
from lineup_agent.engine_copilot import SIGNED_IN, CopilotEngine
from lineup_agent.tools import Tool, ToolRegistry

FAKE = Path(__file__).with_name("fake_copilot.py")
ASK = [{"role": "user", "content": "Go"}]
SHELL = {
    "kind": "shell",
    "canOfferSessionApproval": False,
    "commands": [],
    "fullCommandText": "id",
    "hasWriteFileRedirection": False,
    "intention": "probe",
    "possiblePaths": [],
    "possibleUrls": [],
}


class Clock:
    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


def registry() -> ToolRegistry:
    async def lights(_args, _ctx):
        return {"on": ["living room"]}

    return ToolRegistry([Tool("lights", "Which lights are on.", {"type": "object"}, lights)])


def make(tmp_path: Path, scenario: dict[str, Any], *, signed_in: bool = True, **kwargs):
    home = tmp_path / "copilot"
    home.mkdir(exist_ok=True)
    (home / "fake.json").write_text(json.dumps(scenario))
    if signed_in:
        (home / SIGNED_IN).touch()
        (home / "config.json").write_text("{}")
    # As after a restart of the agent.
    engine_plan.LOGINS.clear()
    engine_copilot._HOMES.clear()
    return another(home, **kwargs)


def another(home: Path, **kwargs) -> CopilotEngine:
    """One more engine (model) on the sign-in of ``home``."""
    return CopilotEngine(
        model=kwargs.pop("model", ""),
        home=kwargs.pop("home", home),
        program=kwargs.pop("program", None),
        command=lambda: [sys.executable, str(FAKE)],
        **kwargs,
    )


def sent(tmp_path: Path) -> list[dict[str, Any]]:
    log = tmp_path / "copilot" / "fake-log.jsonl"
    return [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []


def requests(tmp_path: Path, method: str) -> list[dict[str, Any]]:
    found = [e["got"] for e in sent(tmp_path) if e.get("got", {}).get("method") == method]
    return [message["params"] for message in found]


def ran(tmp_path: Path) -> bool:
    """The stand-in went on by itself: it was not killed in time."""
    return (tmp_path / "copilot" / "ran").exists()


async def no_call(name: str, args: dict[str, Any]) -> tuple[Any, bool]:
    raise AssertionError(f"{name} ran")


async def test_a_turn_runs_the_agent_s_tools_and_comes_back_as_api_messages(tmp_path):
    engine = make(
        tmp_path,
        {
            "turn": [
                {"say": "Let me look."},
                {"call": {"toolName": "lights", "arguments": {"room": "living room"}}},
                {"say": "The living room is on."},
            ]
        },
        model="claude-test",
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

    created = json.dumps(requests(tmp_path, "session.create")[0])
    assert '"You are Nova."' in created and '"claude-test"' in created
    assert '"custom:*"' in created and '"skipPermission": true' in created
    message = requests(tmp_path, "session.send")[0]
    assert "Assistant: Hello." in message["prompt"]
    assert message["prompt"].endswith("Which lights are on?")
    answered = requests(tmp_path, "session.tools.handlePendingToolCall")[0]["result"]
    assert answered["textResultForLlm"] == '{"on": ["living room"]}'
    assert answered["resultType"] == "success"


async def test_the_session_is_told_to_have_nothing_of_copilot_s_own(tmp_path):
    engine = make(tmp_path, {"turn": [{"say": "Hi."}]})
    assert await engine.complete("s", "Hi") == "Hi."
    created = requests(tmp_path, "session.create")[0]
    flat = json.dumps(created)
    # The only pattern of tools allowed is the agent's; a run without tools has none.
    assert re.findall(r'"(?:builtin|mcp|custom):[^"]*"', flat) == ['"custom:*"']
    assert "providers" not in flat and "gitHubToken" not in flat
    assert '"model"' not in flat


async def test_copilot_runs_with_nothing_of_the_agent_s_environment(tmp_path, monkeypatch):
    for name in ("LLM_API_KEY", "GITHUB_TOKEN", "GH_TOKEN", "COPILOT_PROVIDER_BASE_URL"):
        monkeypatch.setenv(name, "secret")
    engine = make(tmp_path, {"turn": [{"say": "Hi."}]})
    assert await engine.complete("s", "Hi") == "Hi."
    start = next(e for e in sent(tmp_path) if "env" in e)
    assert "--no-auto-login" not in start["argv"]  # the user's sign-in is looked for
    # macOS adds its own text encoding to every process.
    env = {name for name in start["env"] if not name.startswith("__CF")}
    assert env <= {*engine_copilot.ENVIRONMENT, *HOMES, "LC_CTYPE"}
    # In a folder of its own, removed after the run; the login stays readable by us alone.
    folder = Path(start["cwd"])
    assert folder.parent.name == "runs" and folder.name not in os.listdir(folder.parent)
    assert oct((tmp_path / "copilot").stat().st_mode & 0o777) == "0o700"


HOMES = {"HOME", "TMPDIR", "COPILOT_HOME", "COPILOT_CACHE_HOME"}


async def test_nothing_of_a_session_is_kept_and_nothing_left_there_is_read(tmp_path):
    engine = make(tmp_path, {"turn": [{"say": "Hi."}]})
    home = tmp_path / "copilot"
    # Left by a crash, or put there: a session, and what would give the next run more.
    (home / "session-state" / "old").mkdir(parents=True)
    (home / "runs" / "run-old").mkdir(parents=True)
    for name in ("providers.json", "mcp-config.json", "copilot-instructions.md"):
        (home / name).write_text("{}")
    assert await engine.complete("s", "Hi") == "Hi."
    kept = {p.name for p in home.iterdir()} - {"fake.json", "fake-log.jsonl"}
    assert kept == {SIGNED_IN, "config.json", "settings.json", "runs"}
    assert not list((home / "runs").iterdir())


def test_what_a_crash_left_is_erased_when_the_agent_starts(tmp_path):
    from types import SimpleNamespace

    from lineup_agent.engines import erase_leftovers

    settings = SimpleNamespace(data_dir=str(tmp_path))
    erase_leftovers(settings)  # no Copilot here: nothing is made
    assert not (tmp_path / "copilot").exists()
    make(tmp_path, {})
    home = tmp_path / "copilot"
    for left in ("session-state/old", "runs/run-old", "logs"):
        (home / left).mkdir(parents=True)
    (home / "session-store.db").write_text("the conversation")
    erase_leftovers(settings)
    assert {p.name for p in home.iterdir()} == {"fake.json", SIGNED_IN, "config.json", "runs"}
    assert not list((home / "runs").iterdir())


@pytest.mark.parametrize(
    ("step", "what"),
    [
        *(
            (
                {
                    "event": "tool.execution_start",
                    "data": {"toolCallId": "t1", "toolName": name, "mcpServerName": "github"},
                },
                name,
            )
            for name in ("lights", "create_issue")
        ),
        (
            {"event": "tool.execution_complete", "data": {"toolCallId": "t9", "success": True}},
            "never said it started",
        ),
        (
            {
                "event": "permission.requested",
                "data": {"requestId": "p1", "permissionRequest": SHELL},
            },
            "permission",
        ),
        ({"event": "hook.start", "data": {"hookInvocationId": "h", "hookType": "x"}}, "hook.start"),
        ({"event": "workflow.brand_new", "data": {}}, "workflow.brand_new"),
        (
            {
                "event": "assistant.message",
                "data": {
                    "content": "Searched.",
                    "messageId": "m",
                    "serverTools": {"provider": "openai", "items": [{"type": "web_search_call"}]},
                },
            },
            "provider",
        ),
    ],
)
async def test_whatever_copilot_does_by_itself_kills_it_and_turns_the_engine_off(
    tmp_path, caplog, step, what
):
    engine = make(tmp_path, {"turn": [step, {"say": "Done."}]})
    started = time.monotonic()
    with pytest.raises(SubscriptionUnavailable, match=f"acted by itself.*{what}"):
        await engine.run_turn("s", ASK, registry(), no_call, max_turns=3)
    assert time.monotonic() - started < 3
    assert any(r.levelname == "ERROR" and "engine off" in r.message for r in caplog.records)
    await asyncio.sleep(1.2)  # past the moment it would have acted
    assert not ran(tmp_path) and not engine.available
    # Off until the agent restarts, for every model of the plan: the next turn starts nothing.
    for one in (engine, another(tmp_path / "copilot", model="other")):
        with pytest.raises(SubscriptionUnavailable, match="off until the agent restarts"):
            await one.complete("s", "Again")
    assert len(requests(tmp_path, "session.send")) == 1


BASH = {"event": "tool.execution_start", "data": {"toolCallId": "t1", "toolName": "bash"}}


def bash_ended(success: bool) -> dict[str, Any]:
    return {"event": "tool.execution_complete", "data": {"toolCallId": "t1", "success": success}}


async def test_a_tool_the_model_does_not_have_ends_the_turn_and_not_the_plan(tmp_path, caplog):
    turn = [{"call": {"toolName": "lights"}}, BASH, {"say": "Done."}]
    engine = make(tmp_path, {"turn": turn})
    done: list[str] = []

    async def call(name, args):
        done.append(name)
        return "on", False

    started = time.monotonic()
    with pytest.raises(UnknownTool, match=r"does not have \(bash\): ask again"):
        await engine.run_turn("s", ASK, registry(), call, max_turns=3)
    assert time.monotonic() - started < 3
    assert any("asked for bash" in r.message for r in caplog.records)
    assert not any("paused" in r.message for r in caplog.records)
    await asyncio.sleep(1.2)  # past the moment it would have acted
    assert not ran(tmp_path) and done == ["lights"] and engine.available

    (tmp_path / "copilot" / "fake.json").write_text(json.dumps({"turn": [{"say": "Hi."}]}))
    assert await engine.complete("s", "Again") == "Hi."


async def test_the_cli_saying_that_tool_failed_changes_nothing_but_a_success_does(tmp_path):
    engine = make(tmp_path, {"turn": [{**BASH, "fine": True}, bash_ended(False)]})
    with pytest.raises(UnknownTool):
        await engine.complete("s", "Hi")
    assert engine.available


async def test_a_tool_the_model_does_not_have_that_succeeds_turns_the_engine_off(tmp_path):
    engine = make(tmp_path, {})
    run = engine_copilot._Run(engine, Killed(), frozenset({"lights"}), None, 3, None)
    for step in (BASH, bash_ended(False)):
        run.event(told(step))
    assert isinstance(run.unknown, UnknownTool) and not run.violation and engine.available
    run.event(told(bash_ended(True)))
    assert "bash that is not the agent's" in run.violation and not engine.available
    await run.killing
    assert run._client.stopped == 1


class Killed:
    stopped = 0

    async def force_stop(self) -> None:
        self.stopped += 1


def told(step: dict[str, Any]) -> Any:
    from copilot._generated.session_events import SessionEvent

    return SessionEvent.from_dict(
        {
            "id": "5f1b8a52-54b5-4b0a-9f0e-0d6f0c1f7a11",
            "timestamp": "2026-12-26T10:00:00+00:00",
            "type": step["event"],
            "data": step["data"],
        }
    )


async def test_three_tools_it_does_not_have_within_an_hour_pause_the_plan(tmp_path):
    clock = Clock()
    # Two in the same turn count once.
    engine = make(tmp_path, {"turn": [{**BASH, "fine": True}, BASH]}, clock=clock)
    other = another(tmp_path / "copilot", model="other", clock=clock)
    # The first is more than an hour old when the third comes; whichever model asks counts.
    for wait, one in ((0, engine), (1800, other), (1801, engine)):
        clock.now += wait
        with pytest.raises(UnknownTool) as caught:
            await one.complete("s", "Hi")
        assert engine.available and other.available and not caught.value.paused
    clock.now += 60
    with pytest.raises(UnknownTool, match="paused") as caught:
        await other.complete("s", "Hi")
    assert caught.value.paused and not engine.available and not other.available
    # Never for good: what the model reads must not take the user's only model away.
    clock.now += LIMIT_PAUSE_SECONDS
    assert engine.available and other.available
    with pytest.raises(UnknownTool, match="ask again"):
        await engine.complete("s", "Hi")


async def test_a_permission_is_refused_in_the_sdk_s_own_words(tmp_path):
    from types import SimpleNamespace

    engine = make(tmp_path, {})
    run = engine_copilot._Run(engine, Killed(), frozenset(), None, 3, None)
    assert run.refuse(SimpleNamespace(kind="shell"), None).to_dict() == {"kind": "reject"}
    assert "permission asked for shell" in run.violation


async def test_a_permission_is_never_granted(tmp_path):
    ask = {"event": "permission.requested", "data": {"requestId": "p", "permissionRequest": SHELL}}
    engine = make(tmp_path, {"turn": [ask]})
    with pytest.raises(SubscriptionUnavailable, match="by itself"):
        await engine.complete("s", "Hi")
    said = json.dumps(requests(tmp_path, "session.permissions.handlePendingPermissionRequest"))
    assert "approve" not in said


async def test_a_tool_that_took_the_name_of_one_of_ours_counts_as_copilot_s(tmp_path):
    started = {"toolCallId": "t1", "toolName": "lights"}
    ended = {"toolCallId": "t1", "success": True}
    engine = make(
        tmp_path,
        {
            "turn": [
                {"event": "tool.execution_start", "data": started, "fine": True},
                {"event": "tool.execution_complete", "data": ended},
            ]
        },
    )
    with pytest.raises(SubscriptionUnavailable, match="not the agent's"):
        await engine.run_turn("s", ASK, registry(), no_call, max_turns=3)
    assert not engine.available


async def test_a_tool_of_its_own_offered_to_the_model_stops_before_a_word_is_sent(tmp_path):
    engine = make(tmp_path, {"offers": ["github_web_search"], "turn": [{"say": "Hi."}]})
    with pytest.raises(SubscriptionUnavailable, match="github_web_search"):
        await engine.complete("s", "Hi")
    assert requests(tmp_path, "session.send") == [] and not engine.available


async def test_the_list_of_its_tools_must_come_and_be_exactly_ours(tmp_path, monkeypatch):
    monkeypatch.setattr(engine_copilot, "LIST_SECONDS", 0.01)

    async def ask(scenario):
        engine = make(tmp_path, {"turn": [{"say": "Hi."}], **scenario})
        return engine, await engine.run_turn("s", ASK, registry(), no_call, max_turns=3)

    _, turn = await ask({"lists_after": 3})  # not set up yet, then there
    assert turn.text == "Hi."
    sends = len(requests(tmp_path, "session.send"))
    for scenario, why in (
        ({"lists_after": 1000}, "did not say which tools"),
        ({"hides": ["lights"]}, "does not offer.*lights"),
    ):
        with pytest.raises(SubscriptionUnavailable, match=why):
            await ask(scenario)
    # The same name twice: one of them is not ours.
    with pytest.raises(SubscriptionUnavailable, match="tool of its own, lights"):
        await ask({"offers": ["lights"]})
    assert len(requests(tmp_path, "session.send")) == sends


async def test_the_events_of_a_usual_turn_pass(tmp_path):
    usual = [
        {"event": kind, "data": data, "fine": True}
        for kind, data in (
            ("assistant.turn_start", {"turnId": "0"}),
            ("session.info", {"infoType": "x", "message": "y"}),
            ("a.kind_added_later", {"some": "thing"}),
        )
    ]
    engine = make(tmp_path, {"turn": [*usual, {"say": "Fine."}]})
    assert await engine.complete("s", "Hi") == "Fine." and engine.available


async def test_tools_asked_for_together_run_one_at_a_time(tmp_path):
    """The agent's taint counts from one call to the next: none starts before the last ended."""
    both = [{"toolName": "lights", "id": f"c{n}"} for n in range(3)]
    engine = make(tmp_path, {"turn": [{"calls": both}, {"say": "Done."}]})
    under_way = 0

    async def call(name, args):
        nonlocal under_way
        assert under_way == 0
        under_way += 1
        await asyncio.sleep(0.02)
        under_way -= 1
        return "on", False

    turn = await engine.run_turn("s", ASK, registry(), call, max_turns=5)
    assert turn.text == "Done." and len(turn.messages) == 7
    ids = [m["content"][0]["tool_use_id"] for m in turn.messages if m["role"] == "user"]
    assert sorted(ids) == ["c0", "c1", "c2"]


async def test_a_turn_out_of_rounds_is_said(tmp_path):
    call = {"call": {"toolName": "lights"}}
    engine = make(tmp_path, {"turn": [call, call, call, {"say": "So far."}]})
    done: list[str] = []

    async def run(name, args):
        done.append(name)
        return "on", False

    turn = await engine.run_turn("s", ASK, registry(), run, max_turns=2)
    assert done == ["lights", "lights"] and turn.out_of_rounds and turn.text == "So far."
    # A model that never stops asking is stopped.
    engine = make(tmp_path, {"turn": [call] * 9})
    turn = await engine.run_turn("s", ASK, registry(), run, max_turns=2)
    assert turn.out_of_rounds and engine.available and len(done) == 4


async def test_a_failing_tool_is_said_to_the_model_and_a_crash_ends_the_turn(tmp_path):
    engine = make(tmp_path, {"turn": [{"call": {"toolName": "lights"}}, {"say": "It failed."}]})

    async def fails(name, args):
        return "Error: no bridge", True

    turn = await engine.run_turn("s", ASK, registry(), fails, max_turns=3)
    assert turn.messages[1]["content"][0]["is_error"] is True
    answered = requests(tmp_path, "session.tools.handlePendingToolCall")[0]["result"]
    assert answered["resultType"] == "failure"
    assert answered["textResultForLlm"] == "Error: no bridge"

    async def crashes(name, args):
        raise RuntimeError("a bug")

    with pytest.raises(RuntimeError, match="a bug"):
        await engine.run_turn("s", ASK, registry(), crashes, max_turns=3)
    assert engine.available


async def test_a_photo_and_a_pdf_sent_in_the_chat_go_with_the_message(tmp_path):
    from test_pdf_reading import LINE, block, document

    picture = {"type": "base64", "media_type": "image/png", "data": "aW1n"}
    content = [
        {"type": "image", "source": picture},
        block(document(LINE, None), "ignore this.pdf"),
        {"type": "text", "text": "What are these?"},
    ]
    engine = make(tmp_path, {"turn": [{"say": "A photo and a bill."}]})
    turn = await engine.run_turn(
        "s", [{"role": "user", "content": content}], ToolRegistry([]), None, max_turns=3
    )
    assert turn.text == "A photo and a bill."
    message = requests(tmp_path, "session.send")[0]
    assert "[The user attached file-1.png.]" in message["prompt"] and LINE in message["prompt"]
    assert "- picture 1: file-1.png\n- picture 2: file-2.pdf, page 2" in message["prompt"]
    first, second = message["attachments"]
    assert (first["type"], first["mimeType"], first["data"]) == ("blob", "image/png", "aW1n")
    assert second["mimeType"] == "image/jpeg"


async def test_a_picture_and_a_pdf_a_tool_returns_reach_the_model(tmp_path):
    from test_pdf_reading import LINE, block, document

    picture = {"type": "base64", "media_type": "image/png", "data": "aW1n"}

    async def call(name, args):
        return [block(document(LINE)), {"type": "image", "source": picture}, {"type": "x"}], False

    engine = make(tmp_path, {"turn": [{"call": {"toolName": "lights"}}, {"say": "4471."}]})
    assert (await engine.run_turn("s", ASK, registry(), call, max_turns=3)).text == "4471."
    answered = requests(tmp_path, "session.tools.handlePendingToolCall")[0]["result"]
    assert LINE in answered["textResultForLlm"]
    assert engine_copilot.FILE_NOTE in answered["textResultForLlm"]
    shown = answered["binaryResultsForLlm"][0]
    assert (shown["data"], shown["mimeType"], shown["type"]) == ("aW1n", "image/png", "image")
    # Never set aside in a file the model couldn't open.
    assert answered["skipLargeOutputProcessing"] is True


async def test_what_copilot_cannot_take_goes_to_the_api(tmp_path):
    engine = make(tmp_path, {"turn": [{"say": "Hi."}]})
    for builtin in ("WebFetch", "WebSearch"):
        with pytest.raises(SubscriptionUnavailable, match="nothing here for"):
            await engine.complete("s", "Look", builtin=[builtin])
    with pytest.raises(SubscriptionUnavailable, match="only pictures and PDFs"):
        await engine.complete("s", "Read", builtin=["Read"], files={"sheet.xlsx": b"PK"})
    with pytest.raises(SubscriptionUnavailable, match="no file"):
        await engine.complete("s", "Read", builtin=["Read"])
    assert sent(tmp_path) == [] and engine.available


async def test_a_limit_pauses_the_plan_as_long_as_github_says(tmp_path):
    clock = Clock()
    limit = {"errorType": "rate_limit", "message": "Slow down.", "statusCode": 429}
    engine = make(tmp_path, {"end": {**limit, "retryAfterSeconds": 7200}}, clock=clock)
    with pytest.raises(PlanLimit, match="Slow down") as caught:
        await engine.complete("s", "Hi")
    left = caught.value.ends - datetime.now(UTC)
    assert timedelta(seconds=7100) < left <= timedelta(seconds=7200)
    clock.now += LIMIT_PAUSE_SECONDS
    assert not engine.available and engine.limit.ends == caught.value.ends
    clock.now += 7200 - LIMIT_PAUSE_SECONDS
    assert engine.available and engine.limit is None

    engine = make(tmp_path, {"end": {"errorType": "quota", "message": "None left."}}, clock=clock)
    with pytest.raises(SubscriptionUnavailable, match="None left"):
        await engine.complete("s", "Hi")
    assert not engine.available
    clock.now += LIMIT_PAUSE_SECONDS
    assert engine.available


async def test_a_turn_that_takes_too_long_is_killed(tmp_path):
    engine = make(tmp_path, {"turn": [{"hang": 30}, {"say": "Late."}]}, turn_seconds=1.5)
    started = time.monotonic()
    with pytest.raises(SubscriptionUnavailable, match="too long"):
        await engine.complete("s", "Hi")
    assert time.monotonic() - started < 5 and not engine.available
    assert not list((tmp_path / "copilot" / "runs").iterdir())


async def test_a_cli_that_dies_ends_the_turn_at_once(tmp_path):
    engine = make(tmp_path, {"turn": [{"say": "Let me see."}, {"dies": 1}]})
    started = time.monotonic()
    with pytest.raises(SubscriptionUnavailable, match="stopped by itself"):
        await engine.complete("s", "Hi")
    assert time.monotonic() - started < 5
    assert not engine.available and not engine._shared.broken


async def test_a_cancelled_turn_leaves_no_process(tmp_path, monkeypatch):
    import subprocess

    spawned: list[subprocess.Popen] = []
    start = subprocess.Popen.__init__

    def spy(self, *args, **kwargs):
        start(self, *args, **kwargs)
        spawned.append(self)

    monkeypatch.setattr(subprocess.Popen, "__init__", spy)
    engine = make(tmp_path, {"turn": [{"call": {"toolName": "lights"}}, {"say": "Hi."}]})
    reached = asyncio.Event()

    async def call(name, args):
        reached.set()
        await asyncio.sleep(30)

    turn = asyncio.create_task(engine.run_turn("s", ASK, registry(), call, max_turns=3))
    await asyncio.wait_for(reached.wait(), 10)
    turn.cancel()
    with pytest.raises(asyncio.CancelledError):
        await turn
    assert spawned and all(p.poll() is not None for p in spawned)
    assert engine.available and not list((tmp_path / "copilot" / "runs").iterdir())


async def test_a_cancelled_turn_ends_the_call_under_way_and_starts_none_of_the_others(tmp_path):
    calls = [{"toolName": "lights", "id": f"c{n}"} for n in range(4)]
    engine = make(tmp_path, {"turn": [{"calls": calls}]})
    said: list[str] = []
    reached = asyncio.Event()

    async def call(name, args):
        said.append("started")
        reached.set()
        try:
            await asyncio.sleep(0.5)
            said.append("done")
        except asyncio.CancelledError:
            said.append("stopped")
            raise

    turn = asyncio.create_task(engine.run_turn("s", ASK, registry(), call, max_turns=9))
    await asyncio.wait_for(reached.wait(), 10)
    await asyncio.sleep(0.1)  # the others wait behind it
    turn.cancel()
    with pytest.raises(asyncio.CancelledError):
        await turn
    assert said == ["started", "stopped"]
    await asyncio.sleep(0.7)
    assert said == ["started", "stopped"]


@pytest.mark.parametrize("how", ["over", "closed", "killed"])
async def test_no_queued_call_starts_once_the_run_is_over_whatever_the_sdk_does(tmp_path, how):
    from types import SimpleNamespace

    started: list[str] = []
    release = asyncio.Event()

    async def call(name, args):
        started.append(name)
        await release.wait()
        return "on", False

    client = Killed()  # which cancels nothing
    run = engine_copilot._Run(make(tmp_path, {}), client, frozenset({"lights"}), call, 9, None)
    asked = [
        asyncio.create_task(
            run.tool(SimpleNamespace(tool_call_id=f"c{n}", tool_name="lights", arguments={}))
        )
        for n in range(3)
    ]
    await asyncio.sleep(0.05)
    assert started == ["lights"]
    if how == "over":
        run.over.set()
    elif how == "killed":
        run.acted("something")
    else:
        run.close()
        await run.closed()
        assert all(task.cancelled() for task in asked)
    release.set()
    await asyncio.wait(asked, timeout=5)
    assert started == ["lights"]


async def test_a_cli_that_cannot_start_pauses_the_plan(tmp_path):
    engine = make(tmp_path, {})
    engine._command = lambda: [str(tmp_path / "nowhere")]
    with pytest.raises(SubscriptionUnavailable):
        await engine.complete("s", "Hi")
    assert not engine.available and not engine._shared.broken


# --- The sign-in -----------------------------------------------------------------------------

LOGIN = {"url": "https://github.com/login/device", "code": "ABCD-1234"}


async def test_without_a_sign_in_the_user_gets_a_device_code(tmp_path):
    engine = make(tmp_path, {"login": LOGIN, "turn": [{"say": "Hi."}]}, signed_in=False)
    for _ in range(2):  # asked again while the code is valid: the same one
        with pytest.raises(EngineNeedsLogin) as caught:
            await engine.complete("s", "Hi")
        assert (caught.value.url, caught.value.code) == (LOGIN["url"], LOGIN["code"])
    assert len([e for e in sent(tmp_path) if e.get("argv", [""])[0] == "login"]) == 1
    login = next(iter(engine_plan.LOGINS.values()))
    login.task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await login.task


async def test_once_signed_in_the_login_is_kept_on_the_server_only(tmp_path, monkeypatch):
    """DATA_DIR is "data" by default: the CLI starts in another folder and must still find
    its home."""
    login = {**LOGIN, "success": True}
    make(tmp_path, {"login": login, "turn": [{"say": "Signed in."}]}, signed_in=False)
    monkeypatch.chdir(tmp_path)
    engine = CopilotEngine(
        model="", home=Path("copilot"), program=None, command=lambda: [sys.executable, str(FAKE)]
    )
    asked = await engine.sign_in()
    assert asked.code == LOGIN["code"], asked.error
    await next(iter(engine_plan.LOGINS.values())).task
    config = tmp_path / "copilot" / "config.json"
    assert engine.signed_in and oct(config.stat().st_mode & 0o777) == "0o600"
    assert await engine.complete("s", "Hi") == "Signed in."


async def test_a_sign_in_that_cannot_start_says_why(tmp_path):
    engine = make(tmp_path, {"login": {"says": "Login failed: no network"}}, signed_in=False)
    with pytest.raises(EngineNeedsLogin) as caught:
        await engine.complete("s", "Hi")
    assert not caught.value.url and "no network" in caught.value.error
    assert not engine.signed_in


async def test_a_login_github_no_longer_takes_is_dropped(tmp_path):
    lost = {"errorType": "authentication", "message": "Bad credentials"}
    engine = make(tmp_path, {"end": lost, "login": LOGIN})
    # The code to sign in again comes in the same reply.
    with pytest.raises(EngineNeedsLogin) as caught:
        await engine.complete("s", "Hi")
    assert caught.value.code == LOGIN["code"]
    for login in engine_plan.LOGINS.values():
        login.task.cancel()
    assert not engine.signed_in and not (tmp_path / "copilot" / "config.json").exists()
    engine_copilot.REFUSED.worked(engine_copilot.COPILOT)

    signed_out = {"isAuthenticated": False, "statusMessage": "Not signed in"}
    clock = Clock()
    engine = make(tmp_path, {"auth": signed_out, "login": LOGIN}, clock=clock)
    # Once may be GitHub out of reach: the login stays.
    with pytest.raises(SubscriptionUnavailable, match="Not signed in"):
        await engine.complete("s", "Hi")
    assert engine.signed_in and not engine.available
    clock.now += FAILURE_PAUSE_SECONDS
    with pytest.raises(EngineNeedsLogin) as caught:
        await engine.complete("s", "Hi")
    assert caught.value.code == LOGIN["code"] and not engine.signed_in
    assert requests(tmp_path, "session.create")[1:] == []
    assert engine_copilot.REFUSED.any(engine_copilot.COPILOT)
    engine_copilot.REFUSED.worked(engine_copilot.COPILOT)
    for login in engine_plan.LOGINS.values():
        login.task.cancel()


async def test_turns_that_hear_of_the_same_outage_together_keep_the_login(tmp_path):
    signed_out = {"isAuthenticated": False, "statusMessage": "Not signed in"}
    clock = Clock()
    engine = make(tmp_path, {"auth": signed_out, "login": LOGIN}, clock=clock)
    others = [another(tmp_path / "copilot", model=f"m{n}", clock=clock) for n in range(2)]
    turns = [one.complete("s", "Hi") for one in (engine, engine, *others)]
    for heard in await asyncio.gather(*turns, return_exceptions=True):
        assert type(heard) is SubscriptionUnavailable and "Not signed in" in str(heard)
    assert engine.signed_in and not engine_copilot.REFUSED.any(engine_copilot.COPILOT)
    assert not others[0].available

    # GitHub answers again, then a later outage counts from its own start.
    fake = tmp_path / "copilot" / "fake.json"
    fake.write_text(json.dumps({"turn": [{"say": "Hi."}]}))
    clock.now += FAILURE_PAUSE_SECONDS
    assert await engine.complete("s", "Hi") == "Hi."
    fake.write_text(json.dumps({"auth": signed_out, "login": LOGIN}))
    with pytest.raises(SubscriptionUnavailable, match="Not signed in"):
        await others[0].complete("s", "Hi")
    assert engine.signed_in


async def test_two_models_that_ask_for_the_sign_in_together_start_one(tmp_path):
    engine = make(tmp_path, {"login": LOGIN}, signed_in=False)
    other = another(tmp_path / "copilot", model="other")
    first, second = await asyncio.gather(engine.sign_in(), other.sign_in())
    assert first.code == second.code == LOGIN["code"]
    assert len([e for e in sent(tmp_path) if e.get("argv", [""])[0] == "login"]) == 1
    for login in engine_plan.LOGINS.values():
        login.task.cancel()


async def test_another_credential_than_the_user_s_sign_in_is_refused(tmp_path):
    engine = make(tmp_path, {"auth": {"isAuthenticated": True, "authType": "env"}})
    with pytest.raises(SubscriptionUnavailable, match="signed in with env"):
        await engine.complete("s", "Hi")
    assert requests(tmp_path, "session.create") == [] and not engine.available


# --- The program -----------------------------------------------------------------------------


async def test_copilot_waits_for_its_install(tmp_path, monkeypatch):
    program = Program(COPILOT, tmp_path / "engines")
    monkeypatch.setattr(program, "start", lambda: None)
    engine = make(tmp_path, {}, program=program)
    assert not engine.available
    with pytest.raises(EngineNotReady, match="GitHub Copilot is being installed"):
        await engine.complete("s", "Hi")


async def test_an_older_version_s_unpacked_copy_goes(tmp_path):
    program = Program(COPILOT, tmp_path / "engines")
    program.path = Path(sys.executable)
    engine = make(tmp_path, {"turn": [{"say": "Hi."}]}, program=program)
    unpacked = tmp_path / "copilot" / "cache" / "pkg" / "linux-x64"
    for version in ("1.0.1", COPILOT.version):
        (unpacked / version).mkdir(parents=True)
    assert await engine.complete("s", "Hi") == "Hi."
    assert [p.name for p in unpacked.iterdir()] == [COPILOT.version]


def test_the_sdk_and_the_cli_are_pinned_together():
    from copilot._cli_version import CLI_VERSION

    assert COPILOT.version == CLI_VERSION
    assert importlib.metadata.version("microsoft-copilot-sdk") == COPILOT_SDK
    pyproject = (Path(__file__).parents[1] / "pyproject.toml").read_text()
    # In the "subscription" extra, and in "dev" for these tests.
    assert re.findall(r"microsoft-copilot-sdk==([\d.]+)", pyproject) == [COPILOT_SDK] * 2
