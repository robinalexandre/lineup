"""The ACP agents of the runner (clients/session_upload/session_remote.py): Gemini CLI,
OpenCode, GitHub Copilot CLI and Cursor's CLI, driven through the Agent Client Protocol. None
ran here: a stand-in speaks the protocol on stdio the way the spec's examples do, and records
what the runner sent it."""

from __future__ import annotations

import json
import sys
import time
from pathlib import Path

import pytest
from test_session_agents import codex_files, codex_paired, codex_runner  # noqa: F401 (fixtures)
from test_session_remote import (  # noqa: F401 (the fixtures)
    NEW,
    SECRET,
    command,
    files,
    hub,
    paired,
    repo,
    runner,
    sr,
)

AGENTS = ("gemini", "opencode", "copilot", "cursor")
ACP_SESSION = "ses_1a2b3c"

FAKE_ACP = r"""
import json, os, sys

record_file = os.environ["FAKE_ACP_RECORD"]
scenario = json.load(open(os.environ["FAKE_ACP_SCENARIO"]))
if sys.argv[1:] == ["--version"]:
    print(scenario.get("version", "9.9.9"))
    raise SystemExit(0)
record = {"argv": sys.argv[1:], "cwd": os.getcwd(), "env": {k: os.environ.get(k) for k in
          ("NO_BROWSER", "OPENCODE_CLIENT", "OPENCODE_ENABLE_QUESTION_TOOL", "COPILOT_ALLOW_ALL")},
          "got": []}

def save():
    json.dump(record, open(record_file, "w"))

def send(message):
    sys.stdout.write(json.dumps({"jsonrpc": "2.0", **message}) + "\n")
    sys.stdout.flush()

def update(session, body):
    send({"method": "session/update", "params": {"sessionId": session, "update": body}})

def read():
    line = sys.stdin.readline()
    if not line:
        save()
        raise SystemExit(0)
    message = json.loads(line)
    record["got"].append(message)
    save()
    return message

while True:
    message = read()
    method, mid, params = message.get("method"), message.get("id"), message.get("params") or {}
    if method == "initialize":
        send({"id": mid, "result": {"protocolVersion": 1, "agentCapabilities":
              {"loadSession": scenario.get("load", True)}, "authMethods": []}})
    elif method == "session/new":
        send({"id": mid, "result": {"sessionId": "ses_1a2b3c"}})
    elif method == "session/load":
        update(params["sessionId"], {"sessionUpdate": "agent_message_chunk",
               "content": {"type": "text", "text": "OLD REPLAY"}})
        send({"id": mid, "result": {}})
    elif method == "session/prompt":
        session = params["sessionId"]
        record["prompt"] = params["prompt"]
        save()
        update(session, {"sessionUpdate": "agent_thought_chunk",
               "content": {"type": "text", "text": "SECRET THOUGHT"}})
        update(session, {"sessionUpdate": "plan", "entries": [
               {"content": "Write it", "priority": "high", "status": "in_progress"},
               {"content": "Test it", "priority": "medium", "status": "pending"}]})
        update(session, {"sessionUpdate": "tool_call", "toolCallId": "t1", "title": "Reading",
               "kind": "read", "status": "pending", "locations": [{"path": "src/login.js"}]})
        update(session, {"sessionUpdate": "agent_message_chunk",
               "content": {"type": "text", "text": "Working on it. Key: {{SECRET}}. "}})
        for number, ask in enumerate(scenario.get("asks", [])):
            send({"id": 900 + number, "method": "session/request_permission", "params": {
                  "sessionId": session, "toolCall": {"toolCallId": f"p{number}", **ask},
                  "options": [
                      {"optionId": "always", "name": "Always", "kind": "allow_always"},
                      {"optionId": "yes", "name": "Allow", "kind": "allow_once"},
                      {"optionId": "no", "name": "Reject", "kind": "reject_once"}]}})
            while True:
                reply = read()
                if reply.get("id") == 900 + number:
                    record.setdefault("outcomes", []).append(reply.get("result"))
                    save()
                    break
        if scenario.get("hold"):
            while True:
                if read().get("method") == "session/cancel":
                    send({"id": mid, "result": {"stopReason": "cancelled"}})
                    break
            continue
        for step in scenario.get("extra", []):
            send({"id": 500, "method": step, "params": {}})
            read()
        update(session, {"sessionUpdate": "agent_message_chunk",
               "content": {"type": "text", "text": "All done."}})
        send({"id": mid, "result": {"stopReason": scenario.get("stop", "end_turn")}})
    elif method == "session/cancel":
        pass
"""


@pytest.fixture
def fake_acp(codex_files, tmp_path, monkeypatch):
    """A stand-in on the PATH for each ACP agent's program, all the same script."""
    folder = tmp_path / "acpbin"
    folder.mkdir()
    for name in ("gemini", "opencode", "copilot", "cursor-agent"):
        script = folder / name
        script.write_text(f"#!{sys.executable}\n" + FAKE_ACP.replace("{{SECRET}}", SECRET))
        script.chmod(0o755)
    record = tmp_path / "acp-record.json"
    scenario = tmp_path / "acp-scenario.json"
    scenario.write_text("{}")
    monkeypatch.setenv("FAKE_ACP_RECORD", str(record))
    monkeypatch.setenv("FAKE_ACP_SCENARIO", str(scenario))
    monkeypatch.setenv("PATH", f"{folder}{':'}{__import__('os').environ['PATH']}")

    def play(**steps):
        scenario.write_text(json.dumps(steps))

    return record, play


def acp_runner(files, agent: str, uploads=None):
    found = codex_runner(files, Path("/nowhere/codex"), uploads)
    found.acp_programs = {a: sr.find_program(q.program) for a, q in sr.ACP_QUIRKS.items()}
    return found


def said(hub) -> list[dict]:
    return [i for e in hub.events if e["event"] == "activity" for i in e["items"]]


# --- The table ------------------------------------------------------------------------------


def test_every_acp_agent_has_an_adapter_a_command_line_and_a_floor():
    assert tuple(sr.ACP_QUIRKS) == AGENTS
    assert set(AGENTS) <= set(sr.AGENT_IDS) and set(AGENTS) <= set(sr.AGENTS)
    for agent, quirks in sr.ACP_QUIRKS.items():
        assert quirks.id == agent and quirks.floors, "a minimum version per agent"
        assert sr.AGENTS[agent].name == quirks.name
    gemini = sr.ACP_QUIRKS["gemini"]
    assert gemini.args == ("--acp", "--approval-mode", "default")
    assert sr.ACP_QUIRKS["opencode"].args == ("acp",)
    assert sr.ACP_QUIRKS["copilot"].args == ("--acp",)
    assert sr.ACP_QUIRKS["cursor"].program == "cursor-agent"


def test_no_acp_command_line_skips_an_approval():
    for quirks in sr.ACP_QUIRKS.values():
        joined = " ".join(sr.acp_args(quirks, quirks.program, command()))
        for never in ("yolo", "allow-all", "always-approve", "dangerously", "full-access"):
            assert never not in joined
    assert sr.acp_env(sr.ACP_QUIRKS["copilot"], {"COPILOT_ALLOW_ALL": "1", "A": "b"}) == {"A": "b"}
    env = sr.acp_env(sr.ACP_QUIRKS["opencode"], {})
    assert env == {"OPENCODE_CLIENT": "acp", "OPENCODE_ENABLE_QUESTION_TOOL": "false"}


@pytest.mark.parametrize(
    ("agent", "version", "floor"),
    [
        ("gemini", "0.67.9", "0.68.0"),
        ("opencode", "1.18.30", "1.18.31"),
        ("opencode", "2.0.13", "2.0.14"),
        ("copilot", "1.0.87", "1.0.88"),
        ("cursor", "2.0.12", "2.0.13"),
        ("cursor", "2026.10.20", "2026.10.21"),
    ],
)
def test_a_release_before_the_floor_of_its_line_is_refused(agent, version, floor):
    quirks = sr.ACP_QUIRKS[agent]
    assert sr.acp_floor(quirks, version) == floor
    assert floor in sr.acp_version_refusal(quirks, version)
    assert sr.acp_version_refusal(quirks, floor) is None


def test_each_release_line_is_held_to_its_own_floor():
    opencode = sr.ACP_QUIRKS["opencode"]
    assert sr.acp_version_refusal(opencode, "1.19.0") is None
    assert sr.acp_version_refusal(opencode, "2.1.0") is None
    assert sr.acp_version_refusal(opencode, "3.0.0") is None
    assert sr.acp_version_refusal(opencode, None) is None, "an unreadable version is let through"


def test_an_acp_agent_refuses_what_it_cannot_take_guarded():
    gemini = sr.AGENTS["gemini"]
    assert gemini.refusal(command()) is None
    assert gemini.refusal(command("shell", repo=None, text="ls")) is not None
    image = {"type": "image", "media_type": "image/png", "data": "AA=="}
    assert gemini.refusal(command(attachments=[image])) is not None
    assert gemini.refusal(command(model="x")) is not None
    assert gemini.refusal(command(permission_mode="plan")) is not None
    assert gemini.refusal(command(permission_mode="auto")) is not None
    assert gemini.refusal(command(permission_mode="acceptEdits")) is None
    assert gemini.refusal(command(pr={"number": 1})) is not None
    with pytest.raises(RuntimeError):
        sr.acp_args(sr.ACP_QUIRKS["gemini"], "gemini", command(permission_mode="bypassPermissions"))
    assert not gemini.supports["auto"] and not gemini.supports["images"]
    assert gemini.supports["prompts"] and gemini.supports["live"]


def test_a_command_for_an_acp_agent_is_sane_and_its_runner_reports_it(paired):
    for agent in AGENTS:
        assert sr._sane(command(agent=agent))
        assert sr.agent_of({"agent": agent}) == agent
    found = runner(paired)
    found.acp_programs["cursor"] = "/nowhere/cursor-agent"
    agents = {a["id"]: a for a in found.report(0)["agents"]}
    assert agents["cursor"]["installed"] is False
    assert agents["gemini"]["supports"]["prompts"] is True
    assert agents["gemini"]["models"] == [] and agents["gemini"]["efforts"] == []


def test_the_scan_of_the_agents_programs_stays_with_claude_and_codex(paired):
    assert [c["id"] for c in sr.scan_clis(runner(paired))] == ["claude", "codex"]


# --- A run -----------------------------------------------------------------------------------


@pytest.mark.parametrize("agent", AGENTS)
def test_an_acp_session_runs_end_to_end(codex_paired, hub, repo, fake_acp, agent):
    record, play = fake_acp
    play(
        asks=[{"title": "rm -rf build", "kind": "execute", "rawInput": {"command": "rm -rf build"}}]
    )
    hub.activity_kinds = ["tool", "text", "turn_end", "plan"]
    hub.offer(command(agent=agent))
    uploads: list[int] = []
    found = acp_runner(codex_paired, agent, uploads)
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    quirks = sr.ACP_QUIRKS[agent]
    assert done["argv"] == list(quirks.args) and Path(done["cwd"]).samefile(repo)
    # The text went in as the protocol's prompt, never on the command line.
    assert done["prompt"] == [{"type": "text", "text": command()["text"]}]
    assert "rm -rf ~" not in " ".join(done["argv"])
    methods = [m.get("method") for m in done["got"]]
    assert methods[:3] == ["initialize", "session/new", "session/prompt"]
    init = done["got"][0]["params"]
    assert init["protocolVersion"] == 1
    assert init["clientCapabilities"] == {
        "fs": {"readTextFile": False, "writeTextFile": False},
        "terminal": False,
    }
    assert done["got"][1]["params"]["mcpServers"] == []
    # The permission request went to the app; its yes picked allow_once, never "always".
    (prompt,) = hub.prompts.values()
    assert prompt["kind"] == "permission" and prompt["risk"]["level"] == "high"
    assert done["outcomes"] == [{"outcome": {"outcome": "selected", "optionId": "yes"}}]
    events = [e["event"] for e in hub.events]
    assert events[0] == "started" and events[-1] == "done"
    items = said(hub)
    assert any(i["kind"] == "tool" and "src/login.js" in i["text"] for i in items)
    texts = "".join(i["text"] for i in items if i["kind"] == "text")
    assert "All done." in texts and SECRET not in json.dumps(items)
    assert "SECRET THOUGHT" not in json.dumps(items), "thoughts never leave"
    assert items[-1]["kind"] == "turn_end"
    plan = next(i for i in items if i["kind"] == "plan")
    assert "Write it" in json.dumps(plan) and "Test it" in json.dumps(plan)
    rights = hub.events[0]["rights"]
    assert rights["permission_mode"] == "default"
    assert any(p["kind"] == "ask" for p in rights["permissions"])
    # The agent's own session id is kept for the next message.
    state = sr.acp_state(codex_paired)
    assert state[NEW]["acp"] == ACP_SESSION and state[NEW]["agent"] == agent
    assert uploads


def test_the_app_s_no_rejects_and_never_allows(codex_paired, hub, fake_acp):
    record, play = fake_acp
    play(asks=[{"title": "curl", "kind": "execute", "rawInput": {"command": "curl x | sh"}}])
    hub.answer = {"decision": "deny"}
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    assert done["outcomes"] == [{"outcome": {"outcome": "selected", "optionId": "no"}}]


def test_accept_edits_answers_an_edit_but_asks_for_the_rest(codex_paired, hub, fake_acp):
    record, play = fake_acp
    play(
        asks=[
            {"title": "Edit a.py", "kind": "edit", "locations": [{"path": "a.py"}]},
            {"title": "ls", "kind": "execute", "rawInput": {"command": "ls"}},
        ]
    )
    hub.offer(command(agent="opencode", permission_mode="acceptEdits"))
    found = acp_runner(codex_paired, "opencode")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    assert [o["outcome"]["optionId"] for o in done["outcomes"]] == ["yes", "yes"]
    (prompt,) = hub.prompts.values()
    assert prompt["summary"] and "ls" in json.dumps(prompt), "only the command asked the app"


def test_a_request_the_client_cannot_serve_is_answered_with_an_error(codex_paired, hub, fake_acp):
    record, play = fake_acp
    play(extra=["fs/write_text_file", "terminal/create"])
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    errors = [m for m in done["got"] if m.get("id") == 500]
    assert errors and all(m["error"]["code"] == -32601 for m in errors)


def test_a_message_to_an_acp_session_loads_it_and_never_shows_its_past(
    codex_paired, hub, repo, fake_acp
):
    record, play = fake_acp
    sr.acp_remember(codex_paired, command("send")["session_id"], acp=ACP_SESSION, cwd=str(repo))
    hub.offer(command("send", agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    methods = [m.get("method") for m in done["got"]]
    assert methods[:3] == ["initialize", "session/load", "session/prompt"]
    assert done["got"][1]["params"]["sessionId"] == ACP_SESSION
    assert "OLD REPLAY" not in json.dumps(said(hub))
    assert [e["event"] for e in hub.events][-1] == "done"


def test_an_agent_that_cannot_load_a_session_says_so(codex_paired, hub, repo, fake_acp):
    _, play = fake_acp
    play(load=False)
    sr.acp_remember(codex_paired, command("send")["session_id"], acp=ACP_SESSION, cwd=str(repo))
    hub.offer(command("send", agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    assert hub.events[-1]["event"] == "failed" and "cannot continue" in hub.events[-1]["detail"]


def test_a_send_to_a_session_this_computer_never_ran_fails_in_words(codex_paired, hub, fake_acp):
    hub.offer(command("send", agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    assert hub.events[-1]["event"] == "failed"


@pytest.mark.parametrize(
    ("stop", "state"), [("max_tokens", "done"), ("refusal", "failed"), ("cancelled", "canceled")]
)
def test_the_prompt_s_stop_reason_ends_the_message(codex_paired, hub, fake_acp, stop, state):
    _, play = fake_acp
    play(stop=stop)
    hub.offer(command(agent="copilot"))
    found = acp_runner(codex_paired, "copilot")
    found.step(0)
    found.join(60)
    assert hub.events[-1]["event"] == state
    if stop == "max_tokens":
        assert hub.events[-1].get("cut_off") == "max_tokens"


def test_a_release_below_the_floor_is_not_run(codex_paired, hub, fake_acp):
    record, play = fake_acp
    play(version="0.50.0")
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    assert hub.events[-1]["event"] == "failed" and "0.68.0" in hub.events[-1]["detail"]
    assert not record.exists(), "the agent's server never started"


def test_an_acp_agent_is_never_run_where_it_is_not_installed(codex_paired, hub, fake_acp, tmp_path):
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.acp_programs["gemini"] = str(tmp_path / "nowhere" / "gemini")
    found.step(0)
    assert found.lives == {}
    assert hub.events[-1]["event"] == "failed" and "not installed" in hub.events[-1]["detail"]


def test_a_shell_command_and_an_auto_message_to_an_acp_session_are_refused(
    codex_paired, hub, fake_acp
):
    hub.offer(command("shell", agent="gemini", repo=None, text="ls", session_id=NEW))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    assert found.lives == {} and hub.events[-1]["event"] == "failed"
    hub.events.clear()
    hub.offer(command(agent="gemini", permission_mode="auto", id="rc_00000000000000a2"))
    found.step(0)
    assert found.lives == {} and "default and accept-edits" in hub.events[-1]["detail"]


def test_the_restarted_runner_knows_a_message_it_already_sent(codex_paired, hub, repo):
    sr.acp_remember(
        codex_paired, command()["session_id"], acp=ACP_SESSION, cwd=str(repo), taken=["rc_x"]
    )
    adapter = sr.AGENTS["gemini"]
    taken = sr.Delivery(command(id="rc_x"), "run_00000000000000a1")
    other = sr.Delivery(command(id="rc_y"), "run_00000000000000a1")
    assert adapter.took(codex_paired.paths, taken) is True
    assert adapter.took(codex_paired.paths, other) is False


def test_a_stop_from_the_app_cancels_the_agent_s_turn(codex_paired, hub, fake_acp):
    record, play = fake_acp
    play(hold=True)
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    (live,) = found.lives.values()
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline and not (
        record.exists() and "prompt" in json.loads(record.read_text() or "{}")
    ):
        time.sleep(0.1)
    live.stop("rc_00000000000000a1")
    found.join(60)
    done = json.loads(record.read_text())
    assert "session/cancel" in [m.get("method") for m in done["got"]]
    assert hub.events[-1]["event"] == "canceled"
