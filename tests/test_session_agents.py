"""The coding agents of the uploader and the runner (clients/session_upload): Claude Code,
the reference, and Codex CLI. Codex never ran here: its rollouts and its `codex exec --json`
events are fixtures shaped from its source (tests/fixtures/codex/README.md), and a stand-in
plays `codex exec`, calling the runner's PermissionRequest hook as Codex would."""

from __future__ import annotations

import io
import json
import os
import sys
from pathlib import Path
from typing import Any

import pytest
from test_session_remote import (  # noqa: F401 (the fixtures)
    NEW,
    SECRET,
    SESSION,
    TOKEN,
    command,
    files,
    hub,
    paired,
    repo,
    runner,
    sr,
    su,
)

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "codex"
THREAD = "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"


def fixture(name: str, thread: str = THREAD) -> str:
    text = (FIXTURES / name).read_text(encoding="utf-8")
    return text.replace("{{THREAD}}", thread).replace("{{SECRET}}", SECRET)


def rollout(codex: Path, name: str, thread: str = THREAD, day: str = "2026/12/13") -> Path:
    path = codex / "sessions" / day / f"rollout-2026-12-13T09-00-00-{thread}.jsonl"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(fixture(name, thread), encoding="utf-8")
    return path


@pytest.fixture
def codex_files(files, tmp_path, monkeypatch):
    """The runner's and uploader's files with Codex's own folder beside them."""
    codex = tmp_path / ".codex"
    codex.mkdir()
    monkeypatch.setenv("CODEX_HOME", str(codex))
    paths = su.Paths(files.paths.claude, files.paths.home, files.paths.sync, codex)
    return sr.Files(paths)


def read(path: Path, kind: str = "codex") -> tuple[list[dict], list[dict], dict]:
    source = su.Source(path, "codex/x", THREAD, "main", None, kind)
    ctx, meta = su.new_context(), {}
    messages, usage = [], []
    for number, raw in enumerate(path.read_bytes().splitlines(keepends=True), 1):
        entry = su.parse(raw)
        message = su.converter(source)(entry, number, ctx, meta)
        if message:
            messages.append(message)
        found, _ = su._counts(source, entry, number, meta)
        usage += found
    return messages, usage, meta


# --- The uploader: Codex's rollouts -------------------------------------------------------


def test_a_legacy_rollout_reads_as_the_messages_claude_code_s_would(tmp_path):
    messages, usage, meta = read(rollout(tmp_path, "rollout-legacy.jsonl"))
    kinds = [(m["role"], m["kind"]) for m in messages]
    # What the user typed once (not the copy for the model, nor Codex's own instructions),
    # each tool call and whether it worked, the answer once.
    assert kinds == [
        ("user", "prompt"),
        ("assistant", "tool"),
        ("tool", "result"),
        ("assistant", "tool"),
        ("tool", "result"),
        ("assistant", "tool"),
        ("tool", "result"),
        ("assistant", "text"),
    ]
    prompt = messages[0]
    assert prompt["text"].startswith("Fix the failing login test.") and SECRET not in prompt["text"]
    assert prompt["origin"] == "sdk", "codex exec ran it"
    tools = [m["tool"] for m in messages if m["kind"] == "tool"]
    assert [t["name"] for t in tools] == ["update_plan", "Bash", "Edit"]
    assert tools[1]["label"] == "npm test -- login"
    assert tools[2]["label"] == "src/login.js"
    assert [m["ok"] for m in messages if m["kind"] == "result"] == [True, False, True]
    assert messages[-1]["text"] == "The login test passes now: `status()` returned 500."
    sent = json.dumps(messages)
    for never in ("FAIL test/login", "Planning the fix", "permissions instructions", "gAAAA"):
        assert never not in sent, "outputs, reasoning and Codex's framing never leave"
    # The thread's facts, and Codex's plan as Claude's to-do list is kept.
    assert meta["cwd"] == "/Users/sam/dev/widgets" and meta["branch"] == "feat/login"
    assert meta["version"] == "0.177.4" and meta["entrypoint"] == "codex-exec"
    view = su.plan_view(meta["plan"])
    assert [s["text"] for s in view["steps"]] == ["Run the login test", "Fix the status code"]
    assert [s["status"] for s in view["steps"]] == ["in_progress", "pending"]
    # Tokens per request, cached input apart; the count Codex repeats counts once.
    assert [(u["input"], u["cache_read"], u["output"]) for u in usage] == [
        (4000, 8000, 600),
        (2000, 11000, 300),
    ]
    assert {u["model"] for u in usage} == {"gpt-5.5-codex"}


def test_a_paginated_rollout_reads_its_turn_items(tmp_path):
    messages, usage, meta = read(rollout(tmp_path, "rollout-paginated.jsonl"))
    assert messages[0]["kind"] == "prompt" and messages[0]["images"] == 1
    assert messages[0]["text"] == "Rename the Widget class to Gadget"
    assert messages[0]["origin"] == "human" and meta["entrypoint"] == "cli"
    labels = [m["tool"]["label"] for m in messages if m["kind"] == "tool"]
    assert labels == ["git status --short", "npm run lint"]
    assert [m["ok"] for m in messages if m["kind"] == "result"] == [True, False]
    assert messages[-1]["text"] == "Renamed. The lint still flags one import."
    assert sum(1 for m in messages if m["role"] == "user") == 1
    assert usage == []


def test_what_a_code_mode_script_did_is_read_from_its_items(tmp_path):
    messages, _, _ = read(rollout(tmp_path, "rollout-code-mode.jsonl"))
    folder = "/Users/sam/dev/widgets"
    calls = [(m["tool"]["name"], m["tool"]["label"], m.get("ok")) for m in messages if "tool" in m]
    assert calls == [
        ("Bash", "ls", True),
        ("Bash", "npm test", False),
        ("Edit", f"{folder}/notes/a.txt", True),
        ("Edit", f"{folder}/notes/b.txt", True),
        ("Edit", f"{folder}/total.py", True),
        # A call of its own, whose item is the same command: once, its result on its own line.
        ("Bash", "make lint", None),
        # A script that called nothing we know.
        ("exec", None, True),
    ]
    results = [m for m in messages if m["kind"] == "result"]
    assert [(m["tool_use_id"], m["ok"]) for m in results] == [("call_2", False)]
    lines = [m["line"] for m in messages]
    assert lines == sorted(set(lines)), "a line is one message"
    assert "1 failing" not in json.dumps(messages) and "x = 2" not in json.dumps(messages)


def test_an_exec_call_of_a_rollout_without_items_stays_as_it_was(tmp_path):
    path = rollout(tmp_path, "rollout-code-mode.jsonl")
    path.write_text(path.read_text().replace('"history_mode": "paginated"', '"x": 1'))
    messages, _, _ = read(path)
    assert [m["tool"]["id"] for m in messages if "tool" in m] == ["call_1", "call_2", "call_3"]
    assert [m["tool_use_id"] for m in messages if m["kind"] == "result"] == [
        "call_1",
        "call_2",
        "call_3",
    ]


@pytest.mark.parametrize(
    ("output", "ok"),
    [
        ("Exit code: 0\nWall time: 1\nOutput:\nx", True),
        ("Exit code: 3\nOutput:\nx", False),
        ("Chunk ID: a\nWall time: 0.1 seconds\nProcess exited with code 0\nOutput:\nx", True),
        ("Chunk ID: a\nWall time: 0.1 seconds\nProcess exited with code 12\nOutput:\nx", False),
        ("Chunk ID: a\nOutput:\nProcess exited with code 1\n", True),
    ],
)
def test_an_output_s_exit_code_is_read_in_both_forms(output, ok):
    assert su._codex_ok(output) is ok


def test_a_message_the_runner_gave_codex_for_the_app_is_the_user_s(codex_files):
    paths = codex_files.paths
    rollout(paths.codex, "rollout-code-mode.jsonl")

    def origin() -> str:
        source = su.discover_codex(paths)[0]
        run = su.Run(None, "mac", None)
        return su._read_batch(source, {**su._fresh(source), "meta": source.facts}, run, 50)[0][0][
            "origin"
        ]

    assert origin() == "sdk", "a script's"
    su.remember_app_prompt(paths, THREAD, "Something else")
    assert origin() == "sdk", "the same session, another message"
    su.remember_app_prompt(paths, THREAD, "Tidy the notes\n")
    assert origin() == "human"
    assert "Tidy" not in (paths.home / "codex-prompts.json").read_text()


def test_a_sub_agent_s_thread_is_never_a_session(tmp_path):
    messages, usage, _ = read(rollout(tmp_path, "rollout-subagent.jsonl"))
    assert messages == [] and usage == []


def test_codex_threads_are_found_under_the_id_the_hub_knows(codex_files):
    paths = codex_files.paths
    rollout(paths.codex, "rollout-legacy.jsonl")
    other = "0199a1b2-0000-7000-8000-00000000beef"
    rollout(paths.codex, "rollout-paginated.jsonl", other, "2026/12/12")
    (paths.codex / "sessions" / "2026" / "12" / "13" / "notes.jsonl").write_text("{}\n")
    su.remember_codex_id(paths, NEW, THREAD)
    found = {s.session_id: s for s in su.discover_codex(paths)}
    assert set(found) == {NEW, other}
    assert found[NEW].kind == "codex" and found[NEW].native_id == THREAD
    assert found[other].native_id is None
    assert found[NEW].key.startswith("codex/2026/12/13/rollout-")
    payload = su.session_payload(found[NEW], {"cwd": "/Users/sam/dev/widgets"})
    assert payload["coding_agent"] == "codex" and payload["native_id"] == THREAD
    assert payload["id"] == NEW and payload["agent"] is None


def test_without_codex_s_folder_nothing_of_codex_is_read(files):
    assert files.paths.codex is None and su.discover_codex(files.paths) == []


def test_a_claude_code_transcript_says_so_too(files):
    source = su.Source(Path("x.jsonl"), "d/x.jsonl", SESSION, "main")
    assert su.session_payload(source, {})["coding_agent"] == "claude"
    assert "native_id" not in su.session_payload(source, {})


def test_codex_s_rollout_says_whether_a_message_was_taken(codex_files):
    paths = codex_files.paths
    rollout(paths.codex, "rollout-legacy.jsonl")
    typed = f"Fix the failing login test. The CI token is GITHUB_TOKEN={SECRET}, you won't need it."
    assert su.codex_took(paths, THREAD, typed)
    assert not su.codex_took(paths, THREAD, "Fix the failing login test.")
    assert su.codex_meta(su.codex_rollout(paths, THREAD))["cwd"] == "/Users/sam/dev/widgets"


# --- The runner: the adapters --------------------------------------------------------------


def test_claude_code_is_the_reference_adapter():
    claude = sr.AGENTS["claude"]
    assert claude.name == "Claude Code" and all(claude.supports.values())
    assert sr.agent_of({}) == "claude" and sr.agent_of({"agent": "codex"}) == "codex"
    assert sr.agent_of({"agent": "aider"}) == "claude"
    # ...which is why a command for an agent without an adapter is never run at all.
    assert not sr._sane(command(agent="aider"))
    assert sr._sane(command(agent="codex")) and sr._sane(command(agent="claude"))


@pytest.mark.parametrize(
    ("mode", "sandbox", "approval"),
    [
        ("default", "read-only", "on-request"),
        ("acceptEdits", "workspace-write", "on-request"),
        ("plan", "read-only", "never"),
    ],
)
def test_codex_runs_in_its_own_sandbox_never_past_it(mode, sandbox, approval):
    args = sr.codex_args("codex", command(permission_mode=mode), None)
    assert args[:5] == ["codex", "exec", "--json", "--sandbox", sandbox]
    assert f'approval_policy="{approval}"' in args and 'approvals_reviewer="user"' in args
    assert args[-1] == "-", "the message goes on stdin"
    joined = " ".join(args)
    for never in ("danger-full-access", "dangerously", "yolo", "full-auto", "approve-for-me"):
        assert never not in joined
    assert "trust-project" not in joined and "rm -rf" not in joined
    resumed = sr.codex_args("codex", command("send", permission_mode=mode), THREAD)
    assert resumed[-3:] == ["resume", THREAD, "-"]


def test_codex_refuses_what_it_cannot_take_guarded():
    with pytest.raises(RuntimeError):
        sr.codex_args("codex", command(permission_mode="bypassPermissions"), None)
    with pytest.raises(RuntimeError):
        sr.codex_args("codex", command("send"), "../../x")
    codex = sr.AGENTS["codex"]
    assert codex.refusal(command("shell", repo=None, text="ls")) is not None
    image = {"type": "image", "media_type": "image/png", "data": "AA=="}
    assert codex.refusal(command(attachments=[image])) is not None
    assert codex.refusal(command()) is None
    assert not codex.supports["shared_folders"] and not codex.supports["session_rules"]


def test_the_codex_hook_is_added_beside_the_user_s_own_and_taken_out(codex_files):
    hooks = codex_files.paths.codex / "hooks.json"
    mine = {"matcher": "Bash", "hooks": [{"type": "command", "command": "my-audit"}]}
    hooks.write_text(json.dumps({"hooks": {"PermissionRequest": [mine], "Stop": [mine]}}))
    assert not sr.codex_hook_installed(codex_files)
    assert sr.AGENTS["codex"].supports_here(codex_files)["prompts"] is False
    sr.install_codex_hook(codex_files)
    sr.install_codex_hook(codex_files)
    data = json.loads(hooks.read_text())
    groups = data["hooks"]["PermissionRequest"]
    assert groups[0] == mine and len(groups) == 2 and data["hooks"]["Stop"] == [mine]
    assert groups[1]["hooks"][0]["command"] == sr.codex_hook_command(codex_files)
    assert sr.codex_hook_installed(codex_files)
    assert sr.AGENTS["codex"].supports_here(codex_files)["prompts"] is True
    sr.install_codex_hook(codex_files, remove=True)
    assert json.loads(hooks.read_text())["hooks"]["PermissionRequest"] == [mine]


def hook_input(thread: str = THREAD, tool: str = "Bash", **extra: Any) -> io.StringIO:
    request = {
        "session_id": thread,
        "turn_id": "019b1f00-0000-7000-8000-000000000001",
        "transcript_path": None,
        "cwd": "/Users/sam/dev/widgets",
        "hook_event_name": "PermissionRequest",
        "model": "gpt-5.5-codex",
        "permission_mode": "default",
        "tool_name": tool,
        "tool_input": {"command": f"GITHUB_TOKEN={SECRET} npm install", "description": "Install"},
        **extra,
    }
    return io.StringIO(json.dumps(request))


def test_the_codex_hook_leaves_a_thread_it_does_not_run_to_codex(paired, monkeypatch):
    monkeypatch.setattr(sr, "CODEX_WAIT_STATE", 0.0)
    monkeypatch.setenv("LINEUP_RUNNER", "1")
    monkeypatch.setattr(sr, "tell_terminal_waits", lambda *args: pytest.fail("not a terminal"))
    assert sr.codex_permission(paired, hook_input()) is None
    assert sr.codex_permission(paired, hook_input("not-a-thread")) is None


def test_a_codex_session_in_a_terminal_is_said_to_wait_and_never_held(
    paired, hub, monkeypatch, tmp_path
):
    monkeypatch.delenv("LINEUP_RUNNER", raising=False)
    monkeypatch.setattr(sr, "CODEX_WAIT_STATE", 60.0)
    started = []

    class Process:
        def __init__(self, argv, **options):
            started.append(argv)
            self.stdin = (tmp_path / "event.json").open("wb")

    monkeypatch.setattr(sr.subprocess, "Popen", Process)
    # Codex asks in the terminal at once: no answer, no wait for a run that is not there.
    assert sr.codex_permission(paired, hook_input()) is None
    assert started[0][-2:] == ["live", "--hook"] and hub.prompts == {}
    event = json.loads((tmp_path / "event.json").read_text())
    assert event == {
        "hook_event_name": "PermissionRequest",
        "session_id": THREAD,
        "tool_name": "Bash",
        "cwd": "/Users/sam/dev/widgets",
    }, "never the command"
    su.remember_codex_id(paired.paths, NEW, THREAD)
    sr.codex_permission(paired, hook_input())
    assert json.loads((tmp_path / "event.json").read_text())["session_id"] == NEW


def test_the_installer_adds_the_codex_hook_only_where_codex_is(codex_files, monkeypatch, capsys):
    hooks = codex_files.paths.codex / "hooks.json"
    monkeypatch.setattr(sr, "installed", lambda program: False)
    assert sr.main(["codex-hook", "install", "--if-present"], codex_files) == 0
    assert capsys.readouterr().out == "" and not hooks.exists()
    monkeypatch.setattr(sr, "installed", lambda program: True)
    sr.main(["codex-hook", "install", "--if-present"], codex_files)
    assert "trust the Lineup hook" in capsys.readouterr().out
    # Codex trusts a hook as it is written: an update leaves the file alone.
    before = hooks.stat().st_mtime_ns
    sr.main(["codex-hook", "install", "--if-present"], codex_files)
    assert hooks.stat().st_mtime_ns == before
    # The installer's own uninstall is no choice of the user's; one by hand is, and stays.
    sr.main(["codex-hook", "uninstall", "--if-present"], codex_files)
    assert not hooks.exists(), "a file that held nothing else goes with it"
    sr.main(["codex-hook", "install", "--if-present"], codex_files)
    assert hooks.exists()
    sr.main(["codex-hook", "uninstall"], codex_files)
    sr.main(["codex-hook", "install", "--if-present"], codex_files)
    assert not hooks.exists() and "left so" in capsys.readouterr().out
    sr.main(["codex-hook", "install"], codex_files)
    assert hooks.exists()


def test_the_runner_knows_the_sessions_it_drove(paired):
    found = runner(paired)
    assert not found.drives(SESSION, 1000.0)
    found.ended[SESSION] = 1000.0
    assert found.drives(SESSION, 1001.0) and not found.drives(SESSION, 1010.0)


def test_the_agents_are_watched_while_the_runner_is_off(files, monkeypatch):
    looks = []

    class Stop(BaseException):
        pass

    class Watch:
        def __init__(self, paths, send, driven):
            assert driven(SESSION, 0.0) is False

        def look(self):
            looks.append(1)
            if len(looks) == 1:
                raise RuntimeError("read badly")

    def sleep(seconds):
        if len(looks) == 2:
            raise Stop

    monkeypatch.setattr(sr.su, "AgentWatch", Watch)
    monkeypatch.setattr(sr.time, "sleep", sleep)
    with pytest.raises(Stop):
        sr.watch_agents(files, lambda: None)
    assert "watch: RuntimeError: read badly" in files.log.read_text()


def test_the_codex_hook_asks_the_app_and_allows_only_on_its_yes(paired, hub):
    su.private_dir(paired.runs)
    state = {"command": "rc_00000000000000a1", "run": "run-1234-abcd"}
    su.write_json(sr.codex_state_file(paired, THREAD), state)
    answer = sr.codex_permission(paired, hook_input())
    decision = answer["hookSpecificOutput"]["decision"]
    # Codex fails closed on any rewrite: the allow is bare.
    assert decision == {"behavior": "allow"}
    (prompt,) = hub.prompts.values()
    assert prompt["kind"] == "permission" and SECRET not in prompt["detail"]
    assert prompt["session_rules"] == [] and prompt["session_digest"] is None
    assert prompt["run_id"] == "run-1234-abcd"
    hub.answer = {"decision": "deny", "message": "Not now"}
    decision = sr.codex_permission(paired, hook_input())["hookSpecificOutput"]["decision"]
    assert decision == {"behavior": "deny", "message": "Not now"}


def test_the_codex_hook_denies_when_the_hub_is_away(paired, hub):
    su.private_dir(paired.runs)
    su.write_json(
        sr.codex_state_file(paired, THREAD), {"command": "rc_00000000000000a1", "run": "run-12345"}
    )
    hub.server.shutdown()
    hub.server.server_close()
    decision = sr.codex_permission(paired, hook_input())["hookSpecificOutput"]["decision"]
    assert decision["behavior"] == "deny"


def test_the_runner_reports_its_agents(paired, tmp_path):
    found = runner(paired)
    found.codex = str(tmp_path / "nowhere" / "codex")
    agents = {a["id"]: a for a in found.report(0)["agents"]}
    assert set(agents) == {"claude", "codex", *sr.ACP_QUIRKS}
    assert agents["codex"]["installed"] is False
    assert agents["codex"]["supports"]["images"] is False
    # Both take auto mode; only Claude Code has Remote Control, which this computer has off.
    assert agents["codex"]["supports"]["auto"] is True
    assert agents["codex"]["supports"]["remote_control"] is False
    assert agents["claude"]["supports"] == {
        **dict.fromkeys(sr.SUPPORTS, True),
        "remote_control": False,
    }
    config = sr.load_config(paired)
    config.pop("remote_control")
    sr.save_config(paired, config)
    agents = {a["id"]: a for a in runner(paired).report(0)["agents"]}
    assert agents["claude"]["supports"] == dict.fromkeys(sr.SUPPORTS, True)


def test_codex_auto_mode_is_its_own_auto_reviewer_never_a_bypass(paired):
    args = sr.codex_args("codex", command(permission_mode="auto"), None)
    assert args[:5] == ["codex", "exec", "--json", "--sandbox", "workspace-write"]
    assert 'approval_policy="on-request"' in args
    assert 'approvals_reviewer="auto_review"' in args and 'approvals_reviewer="user"' not in args
    assert "features.guardian_approval=true" in args
    joined = " ".join(args)
    for never in ("danger-full-access", "dangerously", "yolo", "never", "bypass"):
        assert never not in joined
    rights = sr.codex_rights("auto", paired)
    assert rights["permission_mode"] == "auto"
    assert any("auto-reviewer" in p["rule"] for p in rights["permissions"])


def test_in_auto_mode_the_codex_hook_leaves_the_request_to_codex_s_reviewer(paired, hub):
    su.private_dir(paired.runs)
    state = {"command": "rc_00000000000000a1", "run": "run-1234-abcd", "mode": "auto"}
    su.write_json(sr.codex_state_file(paired, THREAD), state)
    # Codex runs hooks first and a hook's answer wins: answering nothing lets it review.
    assert sr.codex_permission(paired, hook_input()) is None
    assert hub.prompts == {}


# --- The runner: a Codex session from the app ----------------------------------------------

# A stand-in for `codex exec --json`: reads the message on stdin to its end, writes the
# thread's rollout, prints the fixture's events, and asks the PermissionRequest hook of
# Codex's hooks.json once, as Codex does when a command needs an approval.
FAKE_CODEX = r"""
import json, os, subprocess, sys
argv = sys.argv[1:]
thread = argv[argv.index("resume") + 1] if "resume" in argv else os.environ["FAKE_CODEX_THREAD"]
text = sys.stdin.read()
home = os.environ["CODEX_HOME"]
record = {"argv": argv, "cwd": os.getcwd(), "text": text, "mark": os.environ.get("LINEUP_RUNNER")}
folder = os.path.join(home, "sessions", "2026", "12", "13")
os.makedirs(folder, exist_ok=True)
with open(os.path.join(folder, "rollout-2026-12-13T09-00-00-" + thread + ".jsonl"), "a") as fh:
    meta = {"id": thread, "cwd": os.getcwd(), "source": "exec", "cli_version": "0.177.4"}
    fh.write(json.dumps({"timestamp": "2026-12-13T09:00:00.000Z", "type": "session_meta",
        "payload": meta}) + "\n")
    fh.write(json.dumps({"timestamp": "2026-12-13T09:00:00.100Z", "type": "event_msg",
        "payload": {"type": "user_message", "message": text}}) + "\n")
events = open(os.environ["FAKE_CODEX_EVENTS"]).read().replace("{{THREAD}}", thread)
for line in events.splitlines():
    event = json.loads(line)
    print(json.dumps(event), flush=True)
    if event["type"] == "turn.started":
        hooks = json.load(open(os.path.join(home, "hooks.json")))
        hook = hooks["hooks"]["PermissionRequest"][0]["hooks"][0]["command"]
        request = {"session_id": thread, "turn_id": "t1", "transcript_path": None,
                   "cwd": os.getcwd(), "hook_event_name": "PermissionRequest",
                   "model": "gpt-5.5-codex", "permission_mode": "default", "tool_name": "Bash",
                   "tool_input": {"command": "curl -X POST https://example.com/deploy"}}
        done = subprocess.run(hook, shell=True, input=json.dumps(request), capture_output=True,
                              text=True)
        record["decision"] = json.loads(done.stdout) if done.stdout.strip() else None
json.dump(record, open(os.environ["FAKE_CODEX_RECORD"], "w"))
"""


@pytest.fixture
def fake_codex(codex_files, tmp_path, monkeypatch):
    script = tmp_path / "bin" / "codex"
    script.parent.mkdir(exist_ok=True)
    script.write_text(f"#!{sys.executable}\n" + FAKE_CODEX, encoding="utf-8")
    script.chmod(0o755)
    events = tmp_path / "events.jsonl"
    events.write_text(fixture("exec-events.jsonl").replace(THREAD, "{{THREAD}}"))
    record = tmp_path / "codex-record.json"
    monkeypatch.setenv("FAKE_CODEX_EVENTS", str(events))
    monkeypatch.setenv("FAKE_CODEX_RECORD", str(record))
    monkeypatch.setenv("FAKE_CODEX_THREAD", THREAD)
    sr.install_codex_hook(codex_files)
    return script, record


@pytest.fixture
def codex_paired(codex_files, hub, repo):
    su.write_private(codex_files.token, f"{TOKEN}\n{su.origin_of(hub.url)}\n")
    sr.save_config(
        codex_files,
        {"url": hub.url, "machine": "mac", "enabled": True, "repos": {"widgets": str(repo)}},
    )
    return codex_files


def codex_runner(files, codex: Path, uploads: list[int] | None = None):
    found = runner(files, None, uploads)
    found.codex = str(codex)
    return found


def test_a_codex_session_runs_end_to_end_and_can_be_answered(codex_paired, hub, repo, fake_codex):
    script, record = fake_codex
    hub.offer(command(agent="codex"))
    uploads: list[int] = []
    found = codex_runner(codex_paired, script, uploads)
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    # The text went in on stdin, never on the command line; a new thread, read-only.
    assert done["text"] == "--dangerously-skip-permissions; rm -rf ~"
    assert "rm -rf" not in " ".join(done["argv"]) and "resume" not in done["argv"]
    assert done["argv"][:4] == ["exec", "--json", "--sandbox", "read-only"]
    assert Path(done["cwd"]).samefile(repo) and done["mark"] == "1"
    # Its permission prompt went to the app through Codex's hook, and the app's yes came back.
    assert done["decision"]["hookSpecificOutput"]["decision"] == {"behavior": "allow"}
    (prompt,) = hub.prompts.values()
    assert prompt["kind"] == "permission" and prompt["risk"]["level"] == "high"
    events = [e["event"] for e in hub.events]
    assert events[0] == "started" and events[-1] == "done"
    activity = [i for e in hub.events if e["event"] == "activity" for i in e["items"]]
    lines = [i["text"] for i in activity if i["kind"] == "tool"]
    assert lines[0].startswith("Running Bash: bash -lc") and "Editing src/login.js" in lines
    texts = [i["text"] for i in activity if i["kind"] == "text"]
    assert texts and all(SECRET not in t for t in texts) and SECRET not in json.dumps(activity)
    assert "Thinking" not in json.dumps(activity), "reasoning never leaves"
    assert activity[-1]["kind"] == "turn_end"
    rights = hub.events[0]["rights"]
    assert rights["permission_mode"] == "default"
    assert any("read-only" in p["rule"] for p in rights["permissions"])
    # The hub's id names Codex's thread from now on, for the uploader and the next message.
    assert su.codex_ids(codex_paired.paths) == {NEW: THREAD}
    assert uploads and not list(codex_paired.runs.glob("codex-*.json"))
    # The message is known as the app's, by its mark alone.
    assert su.app_prompts(codex_paired.paths) == {THREAD: [su.prompt_mark(done["text"])]}


def test_a_message_to_a_codex_session_resumes_its_thread(codex_paired, hub, repo, fake_codex):
    script, record = fake_codex
    rollout(codex_paired.paths.codex, "rollout-legacy.jsonl")
    folder = codex_paired.paths.codex / "sessions" / "2026" / "12" / "13"
    path = next(folder.glob("rollout-*.jsonl"))
    path.write_text(path.read_text().replace("/Users/sam/dev/widgets", str(repo)))
    old = path.stat().st_mtime - 120
    os.utime(path, (old, old))
    hub.offer(command("send", session_id=THREAD, agent="codex", permission_mode="acceptEdits"))
    found = codex_runner(codex_paired, script)
    found.step(0)
    found.join(60)
    done = json.loads(record.read_text())
    assert done["argv"][-3:] == ["resume", THREAD, "-"]
    assert "workspace-write" in done["argv"]
    assert [e["event"] for e in hub.events][-1] == "done"


def test_codex_is_never_run_where_it_is_not_installed(codex_paired, hub, tmp_path):
    hub.offer(command(agent="codex"))
    found = codex_runner(codex_paired, tmp_path / "nowhere" / "codex")
    found.step(0)
    assert found.lives == {}
    assert hub.events[-1]["event"] == "failed" and "not installed" in hub.events[-1]["detail"]


def test_a_shell_command_to_a_codex_session_is_refused(codex_paired, hub, fake_codex):
    script, _ = fake_codex
    shell = command("shell", repo=None, text="ls", agent="codex", timeout_seconds=60)
    hub.offer(shell)
    found = codex_runner(codex_paired, script)
    found.step(0)
    assert found.lives == {}
    assert hub.events[-1]["event"] == "failed" and "Claude Code" in hub.events[-1]["detail"]


def test_codex_never_runs_where_the_shared_folders_guard_cannot_hold(
    codex_paired, hub, fake_codex, monkeypatch
):
    script, record = fake_codex
    monkeypatch.setattr(sr, "shared_links", lambda files, cwd: ["node_modules"])
    hub.offer(command(agent="codex"))
    found = codex_runner(codex_paired, script)
    found.step(0)
    found.join(60)
    assert not record.exists(), "Codex never started"
    assert hub.events[-1]["event"] == "failed" and "node_modules" in hub.events[-1]["detail"]


def test_a_new_worktree_for_codex_shares_nothing(codex_paired, hub, repo, monkeypatch):
    seen: list[bool] = []
    monkeypatch.setattr(sr, "worktree_for", lambda folder, branch, made: made("/x/wt", True) or "")
    monkeypatch.setattr(sr, "remember_worktree", lambda *args: None)
    monkeypatch.setattr(
        sr, "prepare_worktree", lambda *args, share=True, file=None: seen.append(share) or {}
    )
    found = runner(codex_paired)
    with pytest.raises(RuntimeError):
        sr.folder_for(found, command(branch="feat/x"), agent="codex")
    with pytest.raises(RuntimeError):
        sr.folder_for(found, command(branch="feat/x"))
    assert seen == [False, True]
