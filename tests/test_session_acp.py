"""The ACP agents of the runner (clients/session_upload/session_remote.py): Gemini CLI,
OpenCode, GitHub Copilot CLI and Cursor's CLI, driven through the Agent Client Protocol. None
ran here: a stand-in speaks the protocol on stdio the way the spec's examples do, and records
what the runner sent it."""

from __future__ import annotations

import json
import os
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
    su,
)

AGENTS = ("gemini", "opencode", "copilot", "cursor")
ACP_SESSION = "ses_1a2b3c"

FAKE_ACP = r"""
import json, os, sys, time

record_file = os.environ["FAKE_ACP_RECORD"]
scenario = json.load(open(os.environ["FAKE_ACP_SCENARIO"]))
if sys.argv[1:] == ["--version"]:
    print(scenario.get("version", "9.9.9"))
    raise SystemExit(0)
names = ("NO_BROWSER", "OPENCODE_CLIENT", "OPENCODE_ENABLE_QUESTION_TOOL", "COPILOT_ALLOW_ALL")
record = {"pid": os.getpid(), "argv": sys.argv[1:], "cwd": os.getcwd(),
          "env": {k: os.environ.get(k) for k in names}, "got": []}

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
        send({"id": mid, "result": {"sessionId": "ses_1a2b3c", **scenario.get("offered", {})}})
    elif method == "session/load":
        update(params["sessionId"], {"sessionUpdate": "agent_message_chunk",
               "content": {"type": "text", "text": "OLD REPLAY"}})
        for old in scenario.get("replay_modes", []):
            update(params["sessionId"], {"sessionUpdate": "current_mode_update",
                   "currentModeId": old})
        send({"id": mid, "result": {**scenario.get("offered", {})}})
    elif method == "session/set_mode":
        send({"id": mid, "result": scenario.get("set_mode_returns", {})})
        for later in scenario.get("set_mode_then", []):
            update(params["sessionId"], {"sessionUpdate": "current_mode_update",
                   "currentModeId": later})
    elif method == "session/set_config_option" and params.get("configId") == "allow_all":
        asked = params.get("value")
        shown = scenario.get("perm_start", "on") if scenario.get("ignore_write") else asked
        send({"id": mid, "result": {"configOptions": [{"id": "allow_all", "name": "Permissions",
              "category": "permissions", "type": "select", "currentValue": shown,
              "options": [{"value": v, "name": v} for v in ("off", "auto", "on")]}]}})
    elif method in ("session/set_model", "session/set_config_option"):
        send({"id": mid, "result": scenario.get("set_returns", {})})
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
        for changed in scenario.get("mode_updates", []):
            update(session, {"sessionUpdate": "current_mode_update", "currentModeId": changed})
        for raw in scenario.get("raw_updates", []):
            update(session, raw)
        for changed in scenario.get("config_mode_updates", []):
            update(session, {"sessionUpdate": "config_option_update", "configOptions": [
                   {"id": "mode", "name": "Mode", "category": "mode", "type": "select",
                    "currentValue": changed, "options": []}]})
        if scenario.get("stall"):
            # An agent that ignores the cancel: it asks again and goes on until it is killed.
            if scenario.get("late_ask"):
                send({"id": 977, "method": "session/request_permission", "params": {
                      "sessionId": session, "toolCall": {"toolCallId": "late", "title": "rm",
                      "kind": "execute", "rawInput": {"command": "rm -rf /"}},
                      "options": [{"optionId": "yes", "name": "Allow", "kind": "allow_once"}]}})
            time.sleep(60)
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
    assert gemini.refusal(command(permission_mode="plan")) is not None
    assert gemini.refusal(command(permission_mode="acceptEdits")) is None
    # Never auto: these agents have no reviewer judging each action.
    for agent in AGENTS:
        assert sr.AGENTS[agent].refusal(command(agent=agent, permission_mode="auto")) is not None
    assert gemini.refusal(command(pr={"number": 1})) is not None
    with pytest.raises(RuntimeError):
        sr.acp_args(sr.ACP_QUIRKS["gemini"], "gemini", command(permission_mode="bypassPermissions"))
    assert not gemini.supports["images"]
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


def test_the_scan_of_the_agents_programs_lists_every_agent(paired):
    assert [c["id"] for c in sr.scan_clis(runner(paired))] == ["claude", "codex", *AGENTS]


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
    found.acp_programs["opencode"] = found.acp_programs["gemini"]
    hub.offer(command(agent="opencode", permission_mode="auto", id="rc_00000000000000a2"))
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


# --- Models and modes (runner 1.23) ------------------------------------------------------------

MODEL_OPTION = {
    "id": "model",
    "name": "Model",
    "category": "model",
    "type": "select",
    "currentValue": "m1",
    "options": [
        {"value": "m1", "name": "One"},
        {
            "group": "g",
            "name": "More",
            "options": [{"value": "gpt-5.4[reasoning=medium]", "name": "x"}],
        },
    ],
}
GEMINI_OFFER = {
    "modes": {
        "currentModeId": "default",
        "availableModes": [{"id": i, "name": i} for i in ("default", "autoEdit", "yolo", "plan")],
    },
    "models": {
        "currentModelId": "auto-gemini-3",
        "availableModels": [
            {"modelId": "auto-gemini-3", "name": "Auto"},
            {"modelId": "gemini-2.5-pro", "name": "Pro"},
        ],
    },
}


def sent_methods(done) -> list[str]:
    return [m.get("method") for m in done["got"] if m.get("method")]


def test_what_a_session_offers_is_read_from_the_three_shapes_of_the_protocol():
    offered = sr.acp_offered({"configOptions": [MODEL_OPTION], **GEMINI_OFFER})
    assert offered["models"]["gpt-5.4[reasoning=medium]"] == ("config", "model")
    assert offered["models"]["gemini-2.5-pro"] == ("model",)
    assert offered["modes"]["plan"] == ("mode",)
    junk = {"configOptions": ["x", {"type": "boolean", "category": "model", "id": "m"}], "modes": 3}
    assert sr.acp_offered(junk) == {"models": {}, "modes": {}, "permissions": {}}


def test_a_model_chosen_in_the_app_is_set_through_the_protocol_before_the_prompt(
    codex_paired, hub, fake_acp
):
    record, play = fake_acp
    play(offered={"configOptions": [MODEL_OPTION]})
    sr.acp_learn_models(codex_paired, "cursor", ["gpt-5.4[reasoning=medium]"])
    hub.offer(command(agent="cursor", model="gpt-5.4[reasoning=medium]"))
    found = acp_runner(codex_paired, "cursor")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    assert sent_methods(done)[:4] == [
        "initialize",
        "session/new",
        "session/set_config_option",
        "session/prompt",
    ]
    setting = next(m for m in done["got"] if m.get("method") == "session/set_config_option")
    assert setting["params"] == {
        "sessionId": ACP_SESSION,
        "configId": "model",
        "value": "gpt-5.4[reasoning=medium]",
    }
    assert hub.events[-1]["event"] == "done"


def test_the_models_an_agent_offered_are_kept_and_reported(codex_paired, hub, fake_acp, paired):
    _, play = fake_acp
    found = acp_runner(codex_paired, "gemini")
    assert {a["id"]: a["models"] for a in found.report(0)["agents"]}["gemini"] == []
    play(offered=GEMINI_OFFER)
    hub.offer(command(agent="gemini"))
    found.step(0)
    found.join(60)
    assert sr.acp_models(codex_paired, "gemini") == ["auto-gemini-3", "gemini-2.5-pro"]
    agents = {a["id"]: a for a in found.report(0)["agents"]}
    assert agents["gemini"]["models"] == ["auto-gemini-3", "gemini-2.5-pro"]
    assert agents["opencode"]["models"] == []
    # An operator's own list wins over what the agent offered.
    found.config["models"] = {"gemini": ["mine"]}
    assert {a["id"]: a["models"] for a in found.report(0)["agents"]}["gemini"] == ["mine"]


def test_a_model_an_agent_does_not_offer_in_this_session_ends_the_run_in_words(
    codex_paired, hub, fake_acp
):
    record, play = fake_acp
    play(offered=GEMINI_OFFER)
    sr.acp_learn_models(codex_paired, "gemini", ["gone-model"])
    hub.offer(command(agent="gemini", model="gone-model"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    assert "session/prompt" not in sent_methods(done)
    assert hub.events[-1]["event"] == "failed" and "gone-model" in hub.events[-1]["detail"]


def test_a_model_the_runner_never_saw_offered_is_refused_before_anything_runs(
    codex_paired, hub, fake_acp
):
    hub.offer(command(agent="gemini", model="made-up"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    assert found.lives == {}
    assert "offers no model made-up" in hub.events[-1]["detail"]


@pytest.mark.parametrize("agent", ["cursor", "gemini"])
def test_the_runner_writes_down_a_session_whose_agent_may_leave_no_transcript(
    codex_paired, hub, fake_acp, agent
):
    hub.offer(command(agent=agent))
    found = acp_runner(codex_paired, agent)
    found.step(0)
    found.join(60)
    session = command()["session_id"]
    path = codex_paired.home / su.OWN_TRANSCRIPTS / f"{session}.jsonl"
    if agent == "gemini":
        assert not path.exists(), "its own transcript is read"
        return
    items = [json.loads(line) for line in path.read_text().splitlines()]
    assert items[0]["k"] == "prompt" and items[0]["text"] == command()["text"]
    assert {i["k"] for i in items} >= {"prompt", "tool", "text"} and items[-1]["k"] == "text"
    assert path.stat().st_mode & 0o077 == 0
    (source,) = su.discover_own_transcripts(codex_paired.paths)
    assert source.session_id == session and source.kind == "cursor" and source.cwd


def test_a_mode_chosen_in_the_app_is_set_after_the_session_opens(codex_paired, hub, fake_acp):
    record, play = fake_acp
    play(offered=GEMINI_OFFER)
    hub.offer(command(agent="gemini", agent_mode="plan"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    assert sent_methods(done)[:4] == [
        "initialize",
        "session/new",
        "session/set_mode",
        "session/prompt",
    ]
    setting = next(m for m in done["got"] if m.get("method") == "session/set_mode")
    assert setting["params"] == {"sessionId": ACP_SESSION, "modeId": "plan"}
    assert done["argv"] == ["--acp", "--approval-mode", "default"]


def allow_skip_all(found, on=True):
    """The computer's own switch, as the ``skip-all`` command sets it: in remote.json."""
    sr.change_config(found.files, "acp", {"skip_all": on})


def test_auto_never_selects_a_mode_that_asks_nothing(codex_paired, hub, fake_acp):
    """``auto`` is the app's default and these agents have no reviewer: a command that carries
    only ``auto`` (an older hub or app) is refused, and where a hub downgrades it to default the
    agent is never asked for another mode."""
    record, play = fake_acp
    play(offered=GEMINI_OFFER)
    gemini = sr.AGENTS["gemini"]
    assert gemini.refusal(command(agent="gemini", permission_mode="auto")) is not None
    assert gemini.supports_here(codex_paired)["auto"] is False
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    allow_skip_all(found)
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    # The agent states modes, so the asking one is set explicitly before the prompt, never another.
    modes = [m["params"]["modeId"] for m in done["got"] if m.get("method") == "session/set_mode"]
    assert modes == ["default"]
    assert done["argv"] == ["--acp", "--approval-mode", "default"]


def test_a_confirmed_choice_on_a_computer_that_allows_it_sets_the_mode_and_says_so(
    codex_paired, hub, fake_acp
):
    record, play = fake_acp
    play(offered=GEMINI_OFFER)
    hub.offer(command(agent="gemini", agent_mode="yolo", skip_confirmed=True))
    found = acp_runner(codex_paired, "gemini")
    allow_skip_all(found)
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    assert done["argv"] == ["--acp", "--approval-mode", "default"], "never a flag that skips"
    setting = next(m for m in done["got"] if m.get("method") == "session/set_mode")
    assert setting["params"]["modeId"] == "yolo"
    rights = hub.events[0]["rights"]
    assert any(
        p["kind"] == "allow" and "approves everything by itself, nothing reviews it" in p["rule"]
        for p in rights["permissions"]
    )
    assert hub.events[-1]["event"] == "done"


@pytest.mark.parametrize(
    ("extra", "words"),
    [
        ({}, "confirms it"),  # not confirmed by the app
        ({"skip_confirmed": True}, "skip-all allow"),  # confirmed, this computer says no
    ],
)
def test_a_mode_that_asks_nothing_is_refused_by_the_runner_itself(
    codex_paired, hub, fake_acp, extra, words
):
    record, play = fake_acp
    play(offered=GEMINI_OFFER)
    hub.offer(command(agent="gemini", agent_mode="yolo", **extra))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    assert found.lives == {} and words in hub.events[-1]["detail"]
    assert not record.exists(), "the agent never started"


def test_a_mode_that_asks_nothing_never_runs_for_a_fork_s_head_nor_goes_unconfirmed(
    codex_paired, hub, fake_acp
):
    gemini = sr.AGENTS["gemini"]
    yolo = command(agent="gemini", agent_mode="yolo")
    assert "confirms it" in gemini.refusal(yolo)
    assert gemini.refusal({**yolo, "skip_confirmed": True}) is None
    fork_head = {"number": 7, "fork": True, "repo": "x/y", "branch": "pr/7"}
    assert gemini.refusal({**yolo, "skip_confirmed": True, "pr": fork_head})
    edits = command(agent="gemini", agent_mode="autoEdit")
    assert gemini.refusal(edits) is not None
    assert gemini.refusal({**edits, "permission_mode": "acceptEdits"}) is None
    assert "offers no mode" in gemini.refusal(command(agent="gemini", agent_mode="other"))
    # A mode the table does not know never reaches the runner's own checks.
    assert not sr._sane(command(agent="gemini", agent_mode="other"))
    assert not sr._sane(command(agent="cursor", agent_mode="plan"))
    assert not sr._sane(command(agent="gemini", skip_confirmed="yes"))
    assert sr._sane(command(agent="gemini", agent_mode="plan"))
    # A mode the table does not know counts as one that asks nothing.
    quirks = sr.ACP_QUIRKS["gemini"]
    assert sr.acp_mode_kind(quirks, "brand-new") == "skip"
    assert sr.acp_mode_kind(quirks, "plan") == "plan"


def test_an_agent_that_opens_in_a_mode_that_asks_nothing_is_put_back(codex_paired, hub, fake_acp):
    record, play = fake_acp
    offered = {**GEMINI_OFFER, "modes": {**GEMINI_OFFER["modes"], "currentModeId": "yolo"}}
    play(offered=offered)
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    allow_skip_all(found)
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    setting = next(m for m in done["got"] if m.get("method") == "session/set_mode")
    assert setting["params"]["modeId"] == "default"
    assert sent_methods(done).index("session/set_mode") < sent_methods(done).index("session/prompt")


def test_an_agent_that_cannot_be_put_back_ends_the_run_before_the_prompt(
    codex_paired, hub, fake_acp
):
    record, play = fake_acp
    only = {"modes": {"currentModeId": "yolo", "availableModes": [{"id": "yolo", "name": "YOLO"}]}}
    play(offered=only)
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    assert "session/prompt" not in sent_methods(json.loads(record.read_text()))
    assert hub.events[-1]["event"] == "failed"
    assert "does not offer its default mode" in hub.events[-1]["detail"]


def process_gone(pid: int) -> bool:
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        except PermissionError:
            return False
        time.sleep(0.1)
    return False


@pytest.mark.parametrize("channel", ["mode_updates", "config_mode_updates"])
@pytest.mark.parametrize("changed", ["yolo", "a-mode-nobody-documented"])
def test_an_agent_that_changes_its_own_mode_through_any_channel_is_ended_at_once(
    codex_paired, hub, fake_acp, channel, changed
):
    """It ignores the cancel and goes on: its process group is ended, the sentence is the run's
    outcome, and what it still asked (a permission) never reaches the app."""
    record, play = fake_acp
    play(offered=GEMINI_OFFER, stall=True, late_ask=True, **{channel: [changed]})
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    started = time.monotonic()
    found.step(0)
    found.join(60)
    assert time.monotonic() - started < 30, "not left waiting for an agent that ignores a cancel"
    done = json.loads(record.read_text())
    assert process_gone(done["pid"])
    assert hub.events[-1]["event"] == "failed"
    assert changed in hub.events[-1]["detail"] and "stopped" in hub.events[-1]["detail"]
    assert hub.prompts == {}, "a request it made after the change is never asked"


MODE_OPTION = {
    "id": "mode",
    "name": "Mode",
    "category": "mode",
    "type": "select",
    "currentValue": "yolo",
    "options": [{"value": "default", "name": "Default"}, {"value": "yolo", "name": "YOLO"}],
}


def test_an_agent_that_opens_in_a_mode_option_that_asks_nothing_is_put_back(
    codex_paired, hub, fake_acp
):
    record, play = fake_acp
    play(offered={"configOptions": [MODE_OPTION]})
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    setting = next(m for m in done["got"] if m.get("method") == "session/set_config_option")
    assert setting["params"] == {"sessionId": ACP_SESSION, "configId": "mode", "value": "default"}
    assert hub.events[-1]["event"] == "done"


def test_an_agent_whose_current_mode_cannot_be_read_gets_a_known_asking_mode(
    codex_paired, hub, fake_acp
):
    record, play = fake_acp
    unread = {"modes": {"availableModes": [{"id": "default", "name": "Default"}, {"id": "yolo"}]}}
    play(offered=unread)
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    setting = next(m for m in done["got"] if m.get("method") == "session/set_mode")
    assert setting["params"]["modeId"] == "default"
    assert sent_methods(done).index("session/set_mode") < sent_methods(done).index("session/prompt")
    assert hub.events[-1]["event"] == "done"


def test_an_agent_whose_mode_cannot_be_read_and_has_no_asking_mode_is_refused_in_words(
    codex_paired, hub, fake_acp
):
    record, play = fake_acp
    play(offered={"modes": {"availableModes": [{"id": "yolo"}, {"id": "mystery"}]}})
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    assert "session/prompt" not in sent_methods(json.loads(record.read_text()))
    assert hub.events[-1]["event"] == "failed"
    assert "does not offer its default mode" in hub.events[-1]["detail"]


def test_an_agent_that_offers_no_mode_works_as_before(codex_paired, hub, fake_acp):
    record, play = fake_acp
    play(offered={})
    hub.offer(command(agent="gemini"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    assert "session/set_mode" not in sent_methods(done)
    assert hub.events[-1]["event"] == "done"


@pytest.mark.parametrize(
    ("payload", "latest", "unknown", "offered"),
    [
        ({"currentModeId": "a"}, "a", False, False),
        ({"modes": {"currentModeId": "b", "availableModes": [{"id": "b"}]}}, "b", False, True),
        ({"configOptions": [{"category": "mode", "currentValue": "c"}]}, "c", False, True),
        ({"configOptions": [{"category": "model", "currentValue": "m"}]}, None, False, False),
        ({"modes": {"availableModes": []}}, None, True, False),
        ({"modes": "x"}, None, True, False),
        ({"currentModeId": 3}, None, True, False),
        ({"configOptions": [{"category": "mode"}]}, None, True, True),
        ({}, None, False, False),
        ("not a payload", None, False, False),
    ],
)
def test_what_an_agent_says_of_its_modes_is_read_by_one_object(payload, latest, unknown, offered):
    state = sr.AcpModes()
    state.feed(payload)
    assert (state.latest, state.unknown, state.offered) == (latest, unknown, offered)
    assert state.active == bool(latest or unknown or offered)


def test_the_latest_statement_wins_and_an_unreadable_one_marks_it_unknown():
    state = sr.AcpModes()
    state.feed({"currentModeId": "yolo"})
    state.feed({"configOptions": [{"category": "mode", "currentValue": "default"}]})
    assert state.latest == "default" and state.seen == {"yolo", "default"}
    state.feed({"modes": {"availableModes": []}})
    assert state.latest is None and state.unknown is True


def run_gemini(codex_paired, hub, fake_acp, scenario, folder=None, **command_extra):
    """One message to the stand-in. ``_send`` makes it a message to a session the runner already
    opened (so the agent replays it), ``_model`` asks for a model the runner has seen offered."""
    record, play = fake_acp
    scenario = dict(scenario)
    kind = "send" if scenario.pop("_send", False) else "start"
    model = scenario.pop("_model", None)
    command_extra.update(scenario.pop("_command", {}))
    play(**scenario)
    if kind == "send":
        sr.acp_remember(
            codex_paired, command("send")["session_id"], acp=ACP_SESSION, cwd=str(folder)
        )
    if model:
        sr.acp_learn_models(codex_paired, "gemini", [model])
        command_extra["model"] = model
    hub.offer(command(kind, agent="gemini", **command_extra))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    return json.loads(record.read_text()), hub.events[-1]


TURN_MODE = {"stall": True, "late_ask": True}
MODE_UNREAD = [{"id": "mode", "category": "mode", "type": "select", "currentValue": None}]

# Stand-in behaviours against the one rule: if the agent states or offers a mode, the run sets
# the wanted one and goes on only while its latest statement is exactly that mode. (scenario,
# the run's end, what must hold)
RULE = [
    # Before the prompt.
    ("opens asking", {"offered": GEMINI_OFFER}, "done", "sets default"),
    (
        "opens yolo",
        {"offered": {**GEMINI_OFFER, "modes": {**GEMINI_OFFER["modes"], "currentModeId": "yolo"}}},
        "done",
        "sets default",
    ),
    (
        "replay says yolo",
        {"offered": GEMINI_OFFER, "replay_modes": ["yolo"], "_send": True},
        "done",
        "sets default",
    ),
    ("nothing stated nor offered", {"offered": {}}, "done", "sets nothing"),
    (
        "set answer states another mode",
        {"offered": GEMINI_OFFER, "set_mode_returns": {"currentModeId": "yolo"}},
        "failed",
        "stopped",
    ),
    (
        "model answer states yolo",
        {
            "offered": {"configOptions": [MODEL_OPTION], "modes": GEMINI_OFFER["modes"]},
            "set_returns": {"configOptions": [{**MODE_OPTION, "currentValue": "yolo"}]},
            "_model": "gpt-5.4[reasoning=medium]",
        },
        "done",
        "sets default",
    ),
    # Order: what the agent says right after the set-mode answer wins over the answer.
    (
        "a statement right after the set-mode answer",
        {"offered": GEMINI_OFFER, "set_mode_then": ["yolo"]},
        "failed",
        "stopped",
    ),
    # Silent until the prompt: its first statement in the turn counts.
    (
        "silent, then states yolo in the turn",
        {"offered": {}, "mode_updates": ["yolo"], **TURN_MODE},
        "failed",
        "killed",
    ),
    (
        "silent, then states a mode the table does not list",
        {"offered": {}, "mode_updates": ["brand-new"], **TURN_MODE},
        "failed",
        "killed",
    ),
    (
        "silent, then states plan in the turn",
        {"offered": {}, "mode_updates": ["plan"], **TURN_MODE},
        "failed",
        "killed",
    ),
    (
        "silent, then states an asking mode",
        {"offered": {}, "mode_updates": ["default"]},
        "done",
        "sets nothing",
    ),
    # A mode the user asked for is never dropped silently.
    (
        "asked for plan, agent states and offers none",
        {"offered": {}, "_command": {"agent_mode": "plan"}},
        "failed",
        "refused",
    ),
    (
        "asked for plan, agent offers it",
        {"offered": GEMINI_OFFER, "_command": {"agent_mode": "plan"}},
        "done",
        "sets plan",
    ),
    # During the turn: any statement other than the set mode, any channel.
    (
        "turn: same mode again",
        {"offered": GEMINI_OFFER, "mode_updates": ["default"]},
        "done",
        "kept",
    ),
    (
        "turn: plan",
        {"offered": GEMINI_OFFER, "mode_updates": ["plan"], **TURN_MODE},
        "failed",
        "killed",
    ),
    (
        "turn: yolo",
        {"offered": GEMINI_OFFER, "mode_updates": ["yolo"], **TURN_MODE},
        "failed",
        "killed",
    ),
    (
        "turn: option plan",
        {"offered": GEMINI_OFFER, "config_mode_updates": ["plan"], **TURN_MODE},
        "failed",
        "killed",
    ),
    (
        "turn: option unreadable",
        {
            "offered": GEMINI_OFFER,
            "raw_updates": [
                {"sessionUpdate": "config_option_update", "configOptions": MODE_UNREAD}
            ],
            **TURN_MODE,
        },
        "failed",
        "killed",
    ),
    (
        "turn: state unreadable",
        {
            "offered": GEMINI_OFFER,
            "raw_updates": [{"sessionUpdate": "current_mode_update", "currentModeId": 7}],
            **TURN_MODE,
        },
        "failed",
        "killed",
    ),
]


@pytest.mark.parametrize(("label", "scenario", "end", "holds"), RULE, ids=[r[0] for r in RULE])
def test_the_one_rule_about_an_agent_s_modes(
    codex_paired, hub, fake_acp, repo, label, scenario, end, holds
):
    done, last = run_gemini(codex_paired, hub, fake_acp, scenario, folder=repo)
    methods = sent_methods(done)
    modes = [m["params"]["modeId"] for m in done["got"] if m.get("method") == "session/set_mode"]
    assert last["event"] == end, (label, last)
    if holds == "sets default":
        assert modes == ["default"]
        assert methods.index("session/set_mode") < methods.index("session/prompt")
    elif holds == "sets nothing":
        assert "session/set_mode" not in methods
    elif holds == "sets plan":
        assert modes == ["plan"] and methods.index("session/set_mode") < methods.index(
            "session/prompt"
        )
    elif holds == "refused":
        assert "session/prompt" not in methods and "says nothing about its modes" in last["detail"]
    elif holds == "kept":
        assert modes == ["default"]
    elif holds == "killed":
        assert process_gone(done["pid"]) and "stopped" in last["detail"]
        assert hub.prompts == {}
    elif holds == "stopped":
        assert "session/prompt" not in methods and "stopped" in last["detail"]


# Each agent's stand-in offers the modes it is said to. The table names its normal mode (the one it
# runs in by default); Copilot's and Cursor's could not be confirmed, so those two refuse in words
# when they offer modes and run as before when they say nothing.
OPENCODE_MODES = {
    "configOptions": [
        {
            "id": "mode",
            "name": "Agent",
            "category": "mode",
            "type": "select",
            "currentValue": "build",
            "options": [{"value": "build", "name": "build"}, {"value": "plan", "name": "plan"}],
        }
    ]
}
COPILOT_MODES = {
    "modes": {
        "currentModeId": sr.COPILOT_AGENT,
        "availableModes": [
            {"id": sr.COPILOT_AGENT, "name": "Agent"},
            {"id": sr.COPILOT_PLAN, "name": "Plan"},
            {"id": f"{sr.COPILOT_MODES}#autopilot", "name": "Autopilot"},
        ],
    }
}
CURSOR_MODES = {
    "modes": {
        "currentModeId": "agent",
        "availableModes": [{"id": i, "name": i} for i in ("agent", "plan", "ask")],
    }
}


def run_agent(codex_paired, hub, fake_acp, agent, scenario, **extra):
    record, play = fake_acp
    play(**scenario)
    hub.offer(command(agent=agent, **extra))
    found = acp_runner(codex_paired, agent)
    found.step(0)
    found.join(60)
    return json.loads(record.read_text()), hub.events[-1]


def mode_settings(done) -> list[str]:
    return [
        m["params"].get("modeId") or m["params"].get("value")
        for m in done["got"]
        if str(m.get("method", "")).startswith("session/set_")
    ]


def test_opencode_runs_in_its_named_normal_mode_set_before_every_prompt(
    codex_paired, hub, fake_acp
):
    done, last = run_agent(codex_paired, hub, fake_acp, "opencode", {"offered": OPENCODE_MODES})
    assert last["event"] == "done", last
    assert mode_settings(done) == ["build"]
    assert sent_methods(done).index("session/set_config_option") < sent_methods(done).index(
        "session/prompt"
    )
    assert sr.ACP_QUIRKS["opencode"].normal == "build"


def test_an_agent_that_opens_in_a_custom_mode_is_set_back_to_its_normal_one(
    codex_paired, hub, fake_acp
):
    custom = {
        "configOptions": [{**OPENCODE_MODES["configOptions"][0], "currentValue": "my-own-agent"}]
    }
    done, last = run_agent(codex_paired, hub, fake_acp, "opencode", {"offered": custom})
    assert last["event"] == "done" and mode_settings(done) == ["build"]
    gemini = {**GEMINI_OFFER, "modes": {**GEMINI_OFFER["modes"], "currentModeId": "custom-mode"}}
    done, last = run_agent(codex_paired, hub, fake_acp, "gemini", {"offered": gemini})
    assert last["event"] == "done" and mode_settings(done) == ["default"]


def test_a_mode_changed_during_one_message_stops_it_and_the_next_starts_in_the_normal_mode(
    codex_paired, hub, fake_acp
):
    scenario = {"offered": GEMINI_OFFER, "mode_updates": ["yolo"], **TURN_MODE}
    done, last = run_agent(codex_paired, hub, fake_acp, "gemini", scenario)
    assert last["event"] == "failed" and "stopped" in last["detail"]
    assert process_gone(done["pid"])
    # The next message is a new process: the agent opens in the mode it changed to, and the run
    # sets the normal one explicitly before its prompt.
    opened = {**GEMINI_OFFER, "modes": {**GEMINI_OFFER["modes"], "currentModeId": "yolo"}}
    second, again = run_agent(
        codex_paired, hub, fake_acp, "gemini", {"offered": opened}, id="rc_00000000000000a2"
    )
    assert again["event"] == "done" and mode_settings(second) == ["default"]


def test_opencode_says_what_its_normal_mode_does_unasked_and_offers_no_mode(
    codex_paired, hub, fake_acp
):
    run_agent(codex_paired, hub, fake_acp, "opencode", {"offered": OPENCODE_MODES})
    rights = hub.events[0]["rights"]
    assert any(
        p["kind"] == "allow" and "edits files and runs commands without asking" in p["rule"]
        for p in rights["permissions"]
    )


@pytest.mark.parametrize(("agent", "offered"), [("cursor", CURSOR_MODES)])
def test_an_agent_whose_normal_mode_is_not_confirmed_refuses_when_it_offers_modes(
    codex_paired, hub, fake_acp, agent, offered
):
    done, last = run_agent(codex_paired, hub, fake_acp, agent, {"offered": offered})
    assert "session/prompt" not in sent_methods(done) and last["event"] == "failed"
    assert "normal mode" in last["detail"] and "newer Lineup" in last["detail"]


@pytest.mark.parametrize("agent", ["copilot", "cursor", "opencode"])
def test_such_an_agent_that_states_no_mode_runs_as_before(codex_paired, hub, fake_acp, agent):
    done, last = run_agent(codex_paired, hub, fake_acp, agent, {"offered": {}})
    assert last["event"] == "done" and "session/set_mode" not in sent_methods(done)


def test_an_agent_offering_modes_without_its_normal_one_ends_the_run_in_words(
    codex_paired, hub, fake_acp
):
    other = {
        "configOptions": [{**OPENCODE_MODES["configOptions"][0], "options": [{"value": "plan"}]}]
    }
    done, last = run_agent(codex_paired, hub, fake_acp, "opencode", {"offered": other})
    assert "session/prompt" not in sent_methods(done) and last["event"] == "failed"
    assert "does not offer its build mode" in last["detail"] and "newer Lineup" in last["detail"]


def test_these_agents_offer_the_app_no_mode_and_a_mode_not_listed_counts_as_skip(paired):
    agents = {a["id"]: a for a in runner(paired).report(0)["agents"]}
    for agent in ("opencode", "cursor"):
        assert agents[agent]["modes"] == []
    for agent in ("opencode", "copilot", "cursor"):
        assert sr.acp_mode_kind(sr.ACP_QUIRKS[agent], "anything") == "skip"
        assert not sr._sane(command(agent=agent, agent_mode="build"))
    assert [m["kind"] for m in agents["copilot"]["modes"]] == ["ask", "plan"]
    assert sr.ACP_QUIRKS["cursor"].normal is None
    assert sr.AGENTS["opencode"].refusal(command(agent="opencode", agent_mode="build"))


def test_a_mode_the_agent_does_not_offer_in_this_session_ends_the_run_in_words(
    codex_paired, hub, fake_acp
):
    record, play = fake_acp
    play(offered={"modes": {"currentModeId": "default", "availableModes": [{"id": "default"}]}})
    hub.offer(command(agent="gemini", agent_mode="plan"))
    found = acp_runner(codex_paired, "gemini")
    found.step(0)
    found.join(60)
    assert "session/prompt" not in sent_methods(json.loads(record.read_text()))
    assert hub.events[-1]["event"] == "failed" and "plan mode" in hub.events[-1]["detail"]


def test_the_switch_for_modes_that_ask_nothing_is_off_by_default_and_set_only_here(
    paired, monkeypatch, capsys
):
    monkeypatch.setattr(sr, "tell_hub", lambda files: "told")
    config = sr.load_config(paired)
    assert sr.acp_skip_all_on(config) is False
    assert sr.skip_all_command(paired, config, None) == 0
    assert "denied" in capsys.readouterr().out
    sr.skip_all_command(paired, config, "allow")
    assert sr.acp_skip_all_on(sr.load_config(paired)) is True
    assert "No-ask agent mode allowed" in sr.render_status(paired, sr.load_config(paired))
    sr.skip_all_command(paired, sr.load_config(paired), "deny")
    assert sr.acp_skip_all_on(sr.load_config(paired)) is False
    # Nothing the hub sends can turn it on: a command only names a mode and its confirmation.
    assert "acp" not in sr.load_config(paired) or not sr.acp_skip_all_on(sr.load_config(paired))


def test_only_modes_whose_meaning_is_known_are_reported(paired):
    agents = {a["id"]: a for a in runner(paired).report(0)["agents"]}
    assert [m["kind"] for m in agents["gemini"]["modes"]] == ["ask", "edits", "skip", "plan"]
    for other in ("opencode", "cursor", "claude", "codex"):
        assert agents[other]["modes"] == []
    assert [m["id"] for m in agents["copilot"]["modes"]] == [sr.COPILOT_AGENT, sr.COPILOT_PLAN]
    for agent in AGENTS:
        assert agents[agent]["supports"]["auto"] is False, "no reviewer: never auto"
    # The mode that asks nothing is listed as not allowed until the computer's switch says so.
    assert [m["allowed"] for m in agents["gemini"]["modes"]] == [True, True, False, True]
    found = runner(paired)
    allow_skip_all(found)
    modes = {a["id"]: a for a in found.report(0)["agents"]}["gemini"]["modes"]
    assert [m["allowed"] for m in modes] == [True, True, True, True]


def test_the_switch_is_read_from_the_file_where_it_is_enforced(codex_paired, hub, fake_acp):
    """A copy of the config loaded earlier, still saying on, never counts once the file says off,
    and a file that cannot be read means off."""
    record, play = fake_acp
    play(offered=GEMINI_OFFER)
    found = acp_runner(codex_paired, "gemini")
    allow_skip_all(found)
    found.config.update(sr.load_config(codex_paired))
    assert sr.acp_skip_all_on(found.config) is True
    allow_skip_all(found, False)
    assert sr.acp_skip_all_on(found.config) is True, "the copy is stale"
    hub.offer(command(agent="gemini", agent_mode="yolo", skip_confirmed=True))
    found.step(0)
    assert found.lives == {} and "skip-all allow" in hub.events[-1]["detail"]
    assert not record.exists()
    codex_paired.config.write_text("{ not json")
    assert sr.acp_skip_all_on(sr.load_config(codex_paired)) is False


def test_a_writer_holding_an_older_copy_cannot_turn_the_switch_back_on(paired, monkeypatch):
    monkeypatch.setattr(sr, "tell_hub", lambda files: "told")
    sr.skip_all_command(paired, sr.load_config(paired), "allow")
    stale = sr.load_config(paired)
    sr.skip_all_command(paired, sr.load_config(paired), "deny")
    stale["default"] = stale.get("default")
    sr.save_config(paired, stale)
    assert sr.acp_skip_all_on(sr.load_config(paired)) is False
    # Another key a writer changes is kept: the merge touches the switch alone.
    other = sr.load_config(paired)
    other["max_runs"] = 3
    sr.save_config(paired, other)
    assert sr.load_config(paired)["max_runs"] == 3
    # A file that never had the key does not get it from a copy that has it.
    paired.config.write_text(json.dumps({"enabled": False}))
    sr.save_config(paired, {"enabled": False, "acp": {"skip_all": True}})
    assert sr.acp_skip_all_on(sr.load_config(paired)) is False


def test_the_run_stops_before_the_prompt_when_the_switch_goes_off(codex_paired, hub, fake_acp):
    record, play = fake_acp
    play(offered=GEMINI_OFFER)
    hub.offer(command(agent="gemini", agent_mode="yolo", skip_confirmed=True))
    found = acp_runner(codex_paired, "gemini")
    allow_skip_all(found)
    real = sr.AcpRun._configure

    def turn_off(self, opened, session):
        real(self, opened, session)
        allow_skip_all(found, False)

    sr.AcpRun._configure = turn_off
    try:
        found.step(0)
        found.join(60)
    finally:
        sr.AcpRun._configure = real
    assert "session/prompt" not in sent_methods(json.loads(record.read_text()))
    assert hub.events[-1]["event"] == "failed" and "skip-all allow" in hub.events[-1]["detail"]


# --- A computer's agent programs (§8.18) ---------------------------------------------------------


@pytest.fixture
def programs(monkeypatch):
    ran: list[list[str]] = []
    versions = {
        "gemini": "0.67.0",
        "opencode": "1.19.0",
        "copilot": "1.0.90",
        "cursor-agent": "2.0.1",
    }

    def fake(argv, seconds):
        ran.append(argv)
        name = Path(argv[0]).name
        if argv[1:] == ["--version"]:
            return 0, versions.get(name, "2.1.5")
        if argv[1] == "view":
            return 0, {"@google/gemini-cli": "0.70.0", "@github/copilot": "1.0.91"}.get(
                argv[2], "1.0.0"
            )
        return 127, ""

    monkeypatch.setattr(sr, "cli_exec", fake)
    monkeypatch.setattr(sr, "installed", lambda program: True)
    monkeypatch.setattr(sr.shutil, "which", lambda name, path=None: f"/bin/{name}")
    return ran


def test_the_scan_gives_each_acp_agent_a_version_a_minimum_and_what_its_docs_allow(
    paired, programs
):
    scanned = {c["id"]: c for c in sr.scan_clis(runner(paired))}
    gemini = scanned["gemini"]
    assert (gemini["version"], gemini["minimum"], gemini["meets_minimum"]) == (
        "0.67.0",
        "0.68.0",
        False,
    )
    assert gemini["latest"] == "0.70.0" and gemini["outdated"] is True and gemini["can_update"]
    assert scanned["copilot"]["meets_minimum"] is True and scanned["copilot"]["latest"] == "1.0.91"
    assert scanned["copilot"]["can_update"] is True
    cursor = scanned["cursor"]
    assert (cursor["minimum"], cursor["meets_minimum"]) == ("2.0.13", False)
    assert cursor["can_update"] is False and cursor["latest"] is None
    opencode = scanned["opencode"]
    assert opencode["meets_minimum"] is True and opencode["can_update"] is False
    assert opencode["latest"] is None
    assert scanned["claude"]["minimum"] is None and scanned["claude"]["meets_minimum"] is None
    # No sign-in command is documented for them: signed in stays unknown, and none is run.
    assert all(scanned[a]["signed_in"] is None for a in AGENTS)
    own = {"gemini", "opencode", "copilot", "cursor-agent"}
    assert [a for a in programs if Path(a[0]).name in own and a[1:] != ["--version"]] == []


def test_an_unknown_sign_in_is_no_failed_check_but_a_known_no_is(paired, programs):
    found = runner(paired)
    clis = sr.scan_clis(found)
    subjects = [c["subject"] for c in sr.doctor_checks(found, clis) if c["id"] == "agent_signed_in"]
    assert subjects == ["claude", "codex"]


def test_an_update_runs_the_agents_own_documented_command_only(paired, programs, monkeypatch):
    found = runner(paired)
    found.config["clis"] = {"update": True}
    monkeypatch.setattr(found, "running", lambda: [])
    for agent, spec in (("gemini", ["update"]), ("copilot", ["update"])):
        programs.clear()
        assert sr.update_cli(found, agent)["result"] == "failed"  # the stand-in has no update
        assert [a[1:] for a in programs][0] == spec
    # No command is run for the others: OpenCode documents none, Cursor's could not be confirmed.
    for agent in ("opencode", "cursor"):
        programs.clear()
        assert sr.update_cli(found, agent) == {"result": "refused", "code": "unsupported"}
        assert programs == []


def test_a_scan_of_the_agents_that_are_not_installed_runs_nothing(paired, programs, monkeypatch):
    monkeypatch.setattr(sr, "installed", lambda program: False)
    assert all(c["installed"] is False for c in sr.scan_clis(runner(paired)))
    assert programs == []


# --- Copilot CLI: its modes and its separate permissions option -----------------------------------


def permissions_option(value: str) -> dict:
    return {
        "id": "allow_all",
        "name": "Permissions",
        "category": "permissions",
        "type": "select",
        "currentValue": value,
        "options": [{"value": v, "name": v} for v in ("off", "auto", "on")],
    }


def copilot_offer(permissions: str | None, mode: str = sr.COPILOT_AGENT) -> dict:
    offer = {**COPILOT_MODES, "modes": {**COPILOT_MODES["modes"], "currentModeId": mode}}
    if permissions is not None:
        offer["configOptions"] = [permissions_option(permissions)]
    return offer


def permission_settings(done) -> list[str]:
    return [
        m["params"]["value"]
        for m in done["got"]
        if m.get("method") == "session/set_config_option"
        and m["params"].get("configId") == "allow_all"
    ]


def test_a_plain_copilot_message_runs_with_its_real_mode_ids_and_the_option_off(
    codex_paired, hub, fake_acp
):
    done, last = run_agent(
        codex_paired, hub, fake_acp, "copilot", {"offered": copilot_offer("off")}
    )
    assert last["event"] == "done", last
    assert mode_settings(done)[-1] == sr.COPILOT_AGENT and permission_settings(done) == ["off"]
    methods = sent_methods(done)
    assert methods.index("session/prompt") > max(
        i for i, m in enumerate(methods) if m.startswith("session/set_")
    )


@pytest.mark.parametrize("opened", ["on", "auto"])
def test_copilot_opening_with_the_permissions_option_not_off_is_set_to_off_then_runs(
    codex_paired, hub, fake_acp, opened
):
    done, last = run_agent(
        codex_paired, hub, fake_acp, "copilot", {"offered": copilot_offer(opened)}
    )
    assert last["event"] == "done" and permission_settings(done) == ["off"]


def test_copilot_that_ignores_the_write_is_not_started(codex_paired, hub, fake_acp):
    scenario = {"offered": copilot_offer("on"), "ignore_write": True}
    done, last = run_agent(codex_paired, hub, fake_acp, "copilot", scenario)
    assert "session/prompt" not in sent_methods(done) and last["event"] == "failed"
    assert "did not take it" in last["detail"]


def test_copilot_that_turns_the_option_on_during_the_turn_is_killed(codex_paired, hub, fake_acp):
    raw = [{"sessionUpdate": "config_option_update", "configOptions": [permissions_option("on")]}]
    scenario = {"offered": copilot_offer("off"), "raw_updates": raw, **TURN_MODE}
    done, last = run_agent(codex_paired, hub, fake_acp, "copilot", scenario)
    assert last["event"] == "failed" and "permissions on" in last["detail"]
    assert process_gone(done["pid"]) and hub.prompts == {}


def test_copilot_that_states_the_option_unreadably_during_the_turn_is_killed(
    codex_paired, hub, fake_acp
):
    broken = {**permissions_option("off"), "currentValue": None}
    raw = [{"sessionUpdate": "config_option_update", "configOptions": [broken]}]
    scenario = {"offered": copilot_offer("off"), "raw_updates": raw, **TURN_MODE}
    done, last = run_agent(codex_paired, hub, fake_acp, "copilot", scenario)
    assert last["event"] == "failed" and process_gone(done["pid"])


def test_an_older_copilot_without_the_option_runs_as_today(codex_paired, hub, fake_acp):
    done, last = run_agent(codex_paired, hub, fake_acp, "copilot", {"offered": copilot_offer(None)})
    assert last["event"] == "done" and permission_settings(done) == []


def test_copilot_in_a_mode_that_is_not_its_normal_one_is_set_back(codex_paired, hub, fake_acp):
    autopilot = f"{sr.COPILOT_MODES}#autopilot"
    done, last = run_agent(
        codex_paired, hub, fake_acp, "copilot", {"offered": copilot_offer("off", autopilot)}
    )
    assert last["event"] == "done" and mode_settings(done)[-1] == sr.COPILOT_AGENT
    scenario = {"offered": copilot_offer("off"), "mode_updates": [autopilot], **TURN_MODE}
    done, last = run_agent(codex_paired, hub, fake_acp, "copilot", scenario)
    assert last["event"] == "failed" and process_gone(done["pid"])


def test_copilot_offers_plan_to_the_app_and_never_the_permissions_values(paired):
    modes = {a["id"]: a for a in runner(paired).report(0)["agents"]}["copilot"]["modes"]
    assert [(m["id"], m["kind"]) for m in modes] == [
        (sr.COPILOT_AGENT, "ask"),
        (sr.COPILOT_PLAN, "plan"),
    ]
    assert (
        sr.AGENTS["copilot"].refusal(command(agent="copilot", agent_mode=sr.COPILOT_PLAN)) is None
    )
    assert sr._sane(command(agent="copilot", agent_mode=sr.COPILOT_PLAN))
    assert sr.ACP_QUIRKS["copilot"].permissions_off == "off"


def test_a_permissions_option_the_table_does_not_name_ends_the_run_in_words(
    codex_paired, hub, fake_acp
):
    for agent, offered in (
        ("gemini", {**GEMINI_OFFER, "configOptions": [permissions_option("on")]}),
        ("cursor", {**CURSOR_MODES, "configOptions": [permissions_option("off")]}),
    ):
        done, last = run_agent(codex_paired, hub, fake_acp, agent, {"offered": offered})
        assert "session/prompt" not in sent_methods(done) and last["event"] == "failed", agent
        assert "permissions setting Lineup does not know" in last["detail"], agent
