"""Each session's coding agent, and sessions started with Codex (hub_sessions.py,
hub_sessions_remote.py, docs/hub-api.md §8.2 and §8.4)."""

from __future__ import annotations

from types import SimpleNamespace

import pytest
from test_hub_sessions_remote import (  # noqa: F401 (the fixtures)
    BASE,
    SID,
    a_session,
    app_token,
    bearer,
    claim,
    client,
    code_of,
    env,
    get,
    poll,
    runner,
    send,
    start,
    switch,
    uploader,
)

from lineup_agent.hub_sessions_remote import AutomationSessions, prompt_event, run_end_event

THREAD = "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
EVERYTHING = dict.fromkeys(
    (
        "prompts",
        "questions",
        "plan_approval",
        "session_rules",
        "images",
        "send_now",
        "follow_up",
        "shell",
        "shared_folders",
        "live",
        "plan",
    ),
    True,
)
CODEX = {**dict.fromkeys(EVERYTHING, False), "prompts": True, "live": True, "plan": True}


def agents(codex: bool = True) -> list[dict]:
    return [
        {"id": "claude", "installed": True, "supports": EVERYTHING},
        {"id": "codex", "installed": codex, "supports": CODEX},
        {"id": "aider", "installed": True, "supports": {}},
    ]


def codex_session(
    client, uploader, session_id: str = THREAD, model: str = "gpt-5.5-codex", **extra
) -> None:
    body = {
        "machine": "mac",
        "session": {
            "id": session_id,
            "stream": "main",
            "coding_agent": "codex",
            "cwd": "/Users/x/dev/widgets",
            "entrypoint": "cli",
            **extra,
        },
        "from_line": 0,
        "to_line": 1,
        "messages": [{"line": 1, "role": "user", "kind": "prompt", "text": "Rename Widget"}],
        "counts": True,
        "usage": [
            {
                "line": 1,
                "id": "codex-1",
                "model": model,
                "input": 4000,
                "output": 600,
                "cache_read": 8000,
                "cache_write": 0,
                "cache_write_1h": 0,
            }
        ],
    }
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text


def listed(client, app_token) -> dict[str, dict]:
    return {s["id"]: s for s in get(client, app_token, "/sessions")["sessions"]}


def test_the_about_route_lists_sessions_agents(client, app_token):
    assert "sessions_agents" in get(client, app_token, "/about")["features"]


def test_a_session_says_its_agent_and_claude_code_is_the_default(client, app_token, uploader):
    a_session(client, uploader)
    codex_session(client, uploader, native_id=SID.replace("3f2a", "4f2a"))
    sessions = listed(client, app_token)
    assert sessions[SID]["agent"] == "claude" and sessions[SID]["native_id"] is None
    assert sessions[THREAD]["agent"] == "codex"
    assert sessions[THREAD]["native_id"] == SID.replace("3f2a", "4f2a")
    detail = get(client, app_token, f"/sessions/{THREAD}")
    assert detail["session"]["agent"] == "codex"
    # Its tokens are counted; a model OpenAI's price page does not list is not priced, and
    # the context window and the Claude plan's share are Claude Code's only.
    usage = sessions[THREAD]["usage"]
    assert usage["input_tokens"] == 4000 and usage["unpriced"] is True
    assert usage["cost_usd"] is None
    assert usage["context"] is None and usage["quota"] is None


def test_a_codex_session_on_a_listed_model_has_a_cost(client, app_token, uploader):
    codex_session(client, uploader, model="gpt-5.4")
    usage = listed(client, app_token)[THREAD]["usage"]
    # 4000 tokens in at 2.5, 600 out at 15, 8000 cached at 0.25, per million.
    assert usage["cost_usd"] == pytest.approx(0.021) and usage["unpriced"] is False


def test_a_start_without_an_agent_takes_one_the_computer_has(client, app_token, runner):
    switch(client, app_token)
    only_codex = [
        {"id": "claude", "installed": False, "supports": EVERYTHING},
        {"id": "codex", "installed": True, "supports": CODEX},
    ]
    poll(client, runner, agents=only_codex)
    assert start(client, app_token).json()["command"]["agent"] == "codex"
    assert code_of(start(client, app_token, agent="claude"), 409) == "agent_unavailable"
    queue = client.app.state.hub_sessions_remote
    arguments = ("mac", "widgets", None, "Bump it", "default", 48, "automation:au_1", {"mac"})
    assert queue.start_with_precheck(*arguments, "true")["agent"] == "codex"
    assert queue.start_with_precheck(*arguments, "true", "codex")["agent"] == "codex"


async def test_an_automation_learns_the_agent_before_it_queues(client, app_token, uploader, runner):
    switch(client, app_token)
    opencode = {"id": "opencode", "installed": True, "supports": {"prompts": True}}
    poll(client, runner, agents=[opencode])
    a_session(client, uploader)
    codex_session(client, uploader)
    sessions = AutomationSessions(client.app)
    assert await sessions.default_agent("mac") == "opencode"
    assert await sessions.default_agent("windows") == "claude"
    assert await sessions.session_agent(THREAD) == "codex"
    assert await sessions.session_agent(SID) == "claude"
    assert await sessions.session_agent("0199a1b2-0000-0000-0000-000000000000") is None


def test_a_push_names_the_session_s_agent():
    prompt = {
        "id": "rp_1",
        "kind": "permission",
        "machine": "mac",
        "session_id": THREAD,
        "tool": "shell",
        "summary": "ls",
        "agent": "codex",
    }
    app = SimpleNamespace(state=SimpleNamespace())
    assert prompt_event(app, prompt).title == "Codex on mac asks for your go"
    # A session of before the agents were told apart is Claude Code's.
    assert prompt_event(app, {**prompt, "agent": None}).title.startswith("Claude Code on mac")
    command = {"id": "rc_1", "session_id": THREAD, "machine": "mac", "agent": "gemini"}
    assert run_end_event(app, command, {}, "done").title == "Gemini CLI on mac finished"


def test_an_unknown_agent_is_refused_at_ingest(client, uploader):
    body = {
        "machine": "mac",
        "session": {"id": THREAD, "stream": "main", "coding_agent": "aider"},
        "from_line": 0,
        "to_line": 0,
        "messages": [],
    }
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert code_of(answer, 422) == "invalid"


def test_each_computer_lists_the_agents_its_runner_found(client, app_token, runner):
    switch(client, app_token)
    poll(client, runner, agents=agents())
    (mac,) = get(client, app_token, "/sessions/remote")["machines"]
    assert [a["id"] for a in mac["agents"]] == ["claude", "codex"]
    # Runner 1.9's auto mode and Remote Control, 1.12's start source: false for a runner that
    # does not say them, and 1.14's compact.
    later = dict.fromkeys(
        (
            "auto",
            "remote_control",
            "start_source",
            "compact",
            "repo_setup",
            "stop_task",
            "take_over",
            "rewind",
            "slash",
        ),
        False,
    )
    assert mac["agents"][1]["supports"] == {**CODEX, **later}
    poll(client, runner, agents=agents(codex=False))
    (mac,) = get(client, app_token, "/sessions/remote")["machines"]
    assert [a["id"] for a in mac["agents"]] == ["claude"]
    # An older runner names none: Claude Code alone, as before.
    poll(client, runner)
    (mac,) = get(client, app_token, "/sessions/remote")["machines"]
    assert mac["agents"] == [
        {
            "id": "claude",
            "supports": {**EVERYTHING, **later},
            "models": [],
            "efforts": [],
            "modes": [],
        }
    ]


def test_a_codex_session_starts_only_where_codex_is_installed(client, app_token, runner):
    switch(client, app_token)
    poll(client, runner)
    assert code_of(start(client, app_token, agent="codex"), 409) == "agent_unavailable"
    poll(client, runner, agents=agents(codex=False))
    assert code_of(start(client, app_token, agent="codex"), 409) == "agent_unavailable"
    assert code_of(start(client, app_token, agent="aider"), 422) == "invalid"
    poll(client, runner, agents=agents())
    answer = start(client, app_token, agent="codex")
    assert answer.status_code == 201, answer.text
    command = answer.json()["command"]
    assert command["agent"] == "codex"
    # Listed at once as a Codex session, and its runner gets the agent with the command.
    assert listed(client, app_token)[command["session_id"]]["agent"] == "codex"
    (queued,) = poll(client, runner, agents=agents())["commands"]
    assert queued["agent"] == "codex"
    claimed = claim(client, runner, command["id"]).json()["command"]
    assert claimed["agent"] == "codex"


def test_a_start_without_an_agent_is_claude_code(client, app_token, runner):
    switch(client, app_token)
    poll(client, runner, agents=agents())
    command = start(client, app_token).json()["command"]
    assert command["agent"] == "claude"
    # The runner's command stays as every runner knows it.
    assert "agent" not in poll(client, runner)["commands"][0]


def test_codex_takes_text_only_and_never_a_shell_command(client, app_token, uploader, runner):
    switch(client, app_token)
    poll(client, runner, agents=agents(), shell="on")
    image = {"type": "image", "media_type": "image/png", "data": "iVBORw0KGgoAAAAA"}
    answer = start(client, app_token, agent="codex", attachments=[image])
    assert code_of(answer, 422) in ("agent_unsupported", "invalid")
    codex_session(client, uploader)
    answer = client.post(
        f"{BASE}/sessions/remote/shell",
        json={"session_id": THREAD, "command": "ls", "confirmed": True},
        headers=bearer(app_token),
    )
    assert code_of(answer, 409) == "agent_unsupported"


def test_a_message_to_a_codex_session_goes_to_codex(client, app_token, uploader, runner):
    switch(client, app_token)
    poll(client, runner, agents=agents())
    codex_session(client, uploader)
    answer = send(client, app_token, session_id=THREAD, now=True)
    assert answer.status_code == 201, answer.text
    command = answer.json()["command"]
    # Codex cannot cut a turn short: "send now" waits like any message.
    assert command["agent"] == "codex" and command["now"] is False
    # Its runner no longer reports Codex: the message ends in words, never run as Claude Code.
    poll(client, runner, agents=agents(codex=False))
    found = get(client, app_token, f"/sessions/remote/commands/{command['id']}")["command"]
    assert found["state"] == "failed" and "Codex" in found["detail"]


def test_an_older_runner_never_gets_a_codex_command(client, app_token, uploader, runner):
    switch(client, app_token)
    poll(client, runner, agents=agents())
    command = start(client, app_token, agent="codex").json()["command"]
    # The computer's runner was replaced by an older one meanwhile.
    assert poll(client, runner)["commands"] == []
    found = get(client, app_token, f"/sessions/remote/commands/{command['id']}")["command"]
    assert found["state"] == "failed"
