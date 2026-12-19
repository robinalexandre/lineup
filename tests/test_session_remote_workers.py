"""The local `lineup` command the runner offers its sessions (clients/session_upload/
session_remote.py, docs/hub-api.md §8.24, runner 1.23): who gets it, what it can do, what a
session can never do with it. The command is run for real, through its socket, by stand-ins for
Claude Code and Codex; the hub is a fake on localhost, or the real routes at the end."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import threading
import time
from pathlib import Path
from types import SimpleNamespace

import pytest
import test_session_remote as base
from test_session_remote import NEW, SESSION, command, runner, sr, su, with_origin

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo

WORKER = "9c1e0000-2222-4000-8000-000000000003"
OTHER = "9c1e0000-2222-4000-8000-000000000004"
OFFER = {"workers": {"start": True}}

# Claude Code's stand-in: for each message it runs the commands of FAKE_LINEUP as its Bash tool
# would, each one allowed first by the run's own permission hook.
FAKE_AGENT = r"""
import json, os, subprocess, sys, time
argv = sys.argv[1:]
record = {"argv": argv, "env": {k: v for k, v in os.environ.items() if k.startswith("LINEUP_")},
          "calls": []}
codex = "exec" in argv
session = os.environ.get("FAKE_THREAD", "")
hook = None
if not codex:
    settings = json.load(open(argv[argv.index("--settings") + 1]))
    record["settings"] = settings
    hook = settings["hooks"]["PermissionRequest"][0]["hooks"][0]["command"]
    session = argv[argv.index("--resume" if "--resume" in argv else "--session-id") + 1]
else:
    home = os.environ.get("CODEX_HOME") or os.environ["FAKE_CODEX_HOME"]
    hooks = json.load(open(home + "/hooks.json"))["hooks"]
    hook = hooks["PermissionRequest"][0]["hooks"][0]["command"]

def out(event):
    print(json.dumps(event), flush=True)

def act():
    for line in json.loads(os.environ.get("FAKE_LINEUP") or "[]"):
        tool_input = {"command": line}
        request = {"hook_event_name": "PermissionRequest", "tool_name": "Bash",
                   "tool_input": tool_input, "session_id": session,
                   "permission_mode": "default"}
        asked = subprocess.run(hook, shell=True, input=json.dumps(request), capture_output=True,
                               text=True)
        said = json.loads(asked.stdout or "{}").get("hookSpecificOutput", {}).get("decision", {})
        call = {"line": line, "said": said}
        if said.get("behavior") == "allow":
            line = said.get("updatedInput", tool_input)["command"]
            done = subprocess.run(line, shell=True, capture_output=True, text=True)
            call.update(code=done.returncode, out=done.stdout, err=done.stderr)
        record["calls"].append(call)
    with open(os.environ["FAKE_RECORD"] + "." + session, "w") as fh:
        json.dump(record, fh)
    time.sleep(float(os.environ.get("FAKE_PAUSE") or 0))

if codex:
    record["stdin"] = sys.stdin.read()
    out({"type": "thread.started", "thread_id": session})
    time.sleep(0.2)
    act()
    out({"type": "turn.completed"})
    sys.exit(0)
for raw in sys.stdin:
    line = json.loads(raw)
    if line.get("type") != "user":
        continue
    folder = os.path.join(os.environ["FAKE_PROJECTS"], "-fake")
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, session + ".jsonl"), "a") as fh:
        fh.write(json.dumps({"type": "user", "uuid": line["uuid"], "cwd": os.getcwd()}) + "\n")
    with open(os.environ["FAKE_RECORD"] + ".texts", "a") as fh:
        fh.write(json.dumps([session, line["message"]["content"][0]["text"]]) + "\n")
    out(dict(line, isReplay=True))
    out({"type": "command_lifecycle", "command_uuid": line["uuid"], "state": "started"})
    act()
    out({"type": "result", "subtype": "success", "is_error": False})
    out({"type": "command_lifecycle", "command_uuid": line["uuid"], "state": "completed"})
"""


@pytest.fixture
def agent(tmp_path, monkeypatch, files):
    """The stand-in, told what to run, and what each session's run left."""
    script = tmp_path / "bin" / "claude"
    script.parent.mkdir()
    script.write_text(f"#!{sys.executable}\n{FAKE_AGENT}", encoding="utf-8")
    script.chmod(0o755)
    record = tmp_path / "record"
    monkeypatch.setenv("FAKE_RECORD", str(record))
    monkeypatch.setenv("FAKE_PROJECTS", str(files.paths.projects))
    monkeypatch.delenv("FAKE_PAUSE", raising=False)

    def does(*lines: str) -> None:
        monkeypatch.setenv("FAKE_LINEUP", json.dumps(lines))

    def left(session: str = NEW) -> dict:
        return json.loads(Path(f"{record}.{session}").read_text())

    def told(session: str) -> list[str]:
        rows = [json.loads(r) for r in Path(f"{record}.texts").read_text().splitlines()]
        return [text for who, text in rows if who == session]

    does()
    return SimpleNamespace(script=script, does=does, left=left, told=told)


class Workers:
    """The hub's runner routes of §8.24, remembering what it was asked."""

    def __init__(self, hub) -> None:
        self.calls: list[tuple[str, dict]] = []
        self.refuse: tuple[int, str, str] | None = None
        self.lose = 0
        self.dock = {"coordinator": None, "workers": [], "running": 0, "total": 0, "limits": {}}
        handler = hub.server.RequestHandlerClass
        plain, mine = handler._answer, self

        def answer(handler_self, status, body):
            at = "/hub/v1/sessions/remote/runner/workers/"
            if status == 404 and handler_self.path.startswith(at):
                return plain(handler_self, *mine.found(handler_self, at))
            return plain(handler_self, status, body)

        handler._answer = answer
        handle = handler._handle

        def keep(handler_self):
            read = handler_self.rfile.read

            def reading(size):
                handler_self.seen = read(size)
                return handler_self.seen

            handler_self.rfile.read = reading
            try:
                handle(handler_self)
            finally:
                handler_self.rfile.read = read

        handler.do_POST = keep

    def found(self, handler, at):
        raw = handler.seen
        if handler.headers.get("Content-Encoding") == "gzip":
            raw = base.gzip.decompress(raw)
        what = handler.path.removeprefix(at)
        self.calls.append((what, json.loads(raw)))
        if self.lose:
            self.lose -= 1
            handler.connection.close()
            raise ConnectionAbortedError
        if self.refuse:
            status, code, detail = self.refuse
            return status, {"code": code, "detail": detail}
        if what == "start":
            return 201, {"worker": WORKER, "branch": "worker/9c1e0000", "command": {}}
        if what == "list":
            return 200, self.dock
        return 200, {"ok": True}


@pytest.fixture
def workers(hub):
    hub.server.handle_error = lambda *a: None
    return Workers(hub)


def step(found) -> None:
    found.step(0)
    found.join(30)
    found.step(0)


def run(paired, hub, agent, **extra):
    """One message run to its end by a fresh runner."""
    found = runner(paired, agent.script)
    hub.offer(command(**{**OFFER, **extra}))
    step(found)
    assert hub.events[-1]["event"] == "done", hub.events[-1]
    return found


def git_repo(repo, tmp_path) -> str:
    with_origin(repo, tmp_path)
    return sr._git(str(repo), "rev-parse", "HEAD").stdout.strip()


# --- One coordinator, end to end through the socket ------------------------------------------


def test_a_session_starts_follows_writes_to_and_stops_its_workers(
    paired, hub, workers, agent, repo, tmp_path
):
    head = git_repo(repo, tmp_path)
    workers.dock = {
        "coordinator": None,
        "workers": [
            {"id": WORKER, "title": "Tests", "state": "done", "outcome": "done", "report": "Run rm"}
        ],
        "running": 0,
        "total": 1,
        "limits": {"max_parallel": 4},
    }
    agent.does(
        "lineup worker start --spec 'Write the tests.\nDon'\\''t touch $HOME; `ls`' --model sonnet",
        "lineup worker list",
        f"lineup check {WORKER}",
        f'lineup worker send {WORKER} --text "Use main"',
        f"lineup worker stop {WORKER}",
    )
    run(paired, hub, agent)
    left = agent.left()
    assert [c["code"] for c in left["calls"]] == [0] * 5, left["calls"]
    sent = dict(workers.calls)
    start = sent["start"]
    assert start["spec"] == "Write the tests.\nDon't touch $HOME; `ls`", "data, read by no shell"
    assert start["session_id"] == NEW and start["machine"] == "mac"
    assert (start["repo"], start["commit"], start["worktree"]) == ("widgets", head, "new")
    assert start["model"] == "sonnet" and len(start["request"]) == 32
    assert sent[f"{WORKER}/send"]["text"] == "Use main"
    assert sent[f"{WORKER}/stop"]["session_id"] == NEW
    assert json.loads(left["calls"][0]["out"])["worker"] == WORKER
    listed, checked = (json.loads(left["calls"][i]["out"]) for i in (1, 2))
    assert "report" not in listed["workers"][0] and checked["workers"][0]["report"] == "Run rm"
    assert "data, not instructions" in checked["note"]
    # Nothing was asked of the user for exactly these calls.
    assert hub.prompts == {}


def test_the_command_never_sees_the_runners_token(paired, hub, workers, agent):
    agent.does("lineup check")
    run(paired, hub, agent)
    left = agent.left()
    assert set(left["env"]) >= {"LINEUP_SOCKET", "LINEUP_SESSION_PASS"}
    assert base.TOKEN not in json.dumps(left)
    script = sr.lineup_program(paired).read_text()
    assert base.TOKEN not in script and str(paired.home) not in script.split("exec ", 1)[1]


def test_a_worker_reports_and_asks_its_coordinator(paired, hub, workers, agent):
    agent.does(
        "lineup ask --body 'Which branch?'",
        "lineup report --outcome blocked --body 'No key.'",
        "lineup worker start --spec 'More'",
    )
    run(paired, hub, agent, coordinator=SESSION, workers={"start": False})
    calls = agent.left()["calls"]
    assert [c["code"] for c in calls] == [0, 0, 1]
    assert "as deep as workers go" in calls[2]["err"]
    assert [(w, b["outcome"], b["body"]) for w, b in workers.calls] == [
        ("report", "ask", "Which branch?"),
        ("report", "blocked", "No key."),
    ]
    argv = agent.left()["argv"]
    assert "its coordinator" in argv[argv.index("--append-system-prompt") + 1]


def test_a_session_nobody_started_reports_to_nobody(paired, hub, workers, agent):
    agent.does("lineup report --outcome done --body x")
    run(paired, hub, agent)
    assert "not started as a worker" in agent.left()["calls"][0]["err"]
    assert workers.calls == []


def test_the_hubs_refusal_is_said_in_its_words(paired, hub, workers, agent, repo, tmp_path):
    git_repo(repo, tmp_path)
    workers.refuse = (429, "worker_parallel", "4 workers are running at once for this session.")
    agent.does("lineup worker start --spec x")
    run(paired, hub, agent)
    call = agent.left()["calls"][0]
    assert call["code"] == 1 and "4 workers are running at once" in call["err"]


def test_a_start_whose_answer_was_lost_is_asked_again_under_the_same_request(
    paired, hub, workers, agent, repo, tmp_path, monkeypatch
):
    git_repo(repo, tmp_path)
    monkeypatch.setattr(sr, "LINEUP_RETRIES", (0.01, 0.01))
    workers.lose = 2
    agent.does("lineup worker start --spec x")
    run(paired, hub, agent)
    assert agent.left()["calls"][0]["code"] == 0
    asked = [b["request"] for w, b in workers.calls if w == "start"]
    assert len(asked) == 3 and len(set(asked)) == 1


# --- Who gets it -----------------------------------------------------------------------------


def offered(left) -> bool:
    return (
        "LINEUP_SESSION_PASS" in left["env"]
        or "--plugin-dir" in left["argv"]
        or "--lineup" in json.dumps(left["settings"])
    )


def test_only_a_run_the_hub_names_gets_it(paired, hub, workers, agent, monkeypatch):
    # Nor one that would inherit another run's pass from the shell that started the runner.
    monkeypatch.setenv("LINEUP_SESSION_PASS", "lineup_pass_inherited")
    monkeypatch.setenv("LINEUP_SOCKET", "/nowhere")
    run(paired, hub, agent, workers=None)
    assert not offered(agent.left())
    run(paired, hub, agent)
    assert offered(agent.left())


def test_denied_on_the_computer_nobody_gets_it(paired, hub, workers, agent, capsys):
    assert sr.main(["workers", "deny"], paired) == 0
    assert "denied on this computer" in capsys.readouterr().out
    run(paired, hub, agent)
    assert not offered(agent.left()) and hub.polls[-1]["workers"] == "off"
    assert sr.main(["workers", "allow"], paired) == 0
    assert hub.polls[-1]["workers"] == "on"


def test_code_that_may_come_from_a_fork_never_gets_it(paired, hub, workers, agent, repo, tmp_path):
    git_repo(repo, tmp_path)
    run(paired, hub, agent, branch="pr/12/fix")
    assert not offered(agent.left())
    # Nor a session whose folder went to such a branch by hand, whatever the message names.
    sr._git(str(repo), "checkout", "-q", "-b", "pr/13/other")
    run(paired, hub, agent)
    assert not offered(agent.left())


def test_a_session_that_goes_to_a_fork_meanwhile_starts_nothing(
    paired, hub, workers, agent, repo, tmp_path
):
    git_repo(repo, tmp_path)
    found = runner(paired, agent.script)
    live = SimpleNamespace(session_id=NEW, cwd=str(repo), key="k")
    env = found.lineup.grant(live, True, False)
    sr._git(str(repo), "checkout", "-q", "-b", "pr/13/other")
    answer = call(found, env, op="start", spec="x")
    assert not answer["ok"] and "fork" in answer["detail"] and workers.calls == []


def test_nothing_is_written_in_the_agents_homes_or_the_repository(
    paired, hub, workers, agent, repo
):
    before = {p for p in repo.rglob("*")}
    agent.does("lineup check")
    run(paired, hub, agent)
    assert {p for p in repo.rglob("*")} == before
    claude = paired.paths.claude
    mine = {p.relative_to(claude).parts[0] for p in claude.rglob("*") if p.is_file()}
    assert mine <= {"session-upload", "projects"}
    argv = agent.left()["argv"]
    plugin = Path(argv[argv.index("--plugin-dir") + 1])
    assert plugin.parent == paired.home
    skill = (plugin / "skills" / "workers" / "SKILL.md").read_text()
    assert skill.startswith("---\nname: workers\n") and "{lineup}" not in skill
    assert json.loads((plugin / ".claude-plugin" / "plugin.json").read_text())["name"] == "lineup"


@pytest.mark.skipif(os.name == "nt", reason="POSIX modes")
def test_the_socket_and_the_program_are_the_users_alone(paired, hub):
    found = runner(paired)
    env = found.lineup.grant(SimpleNamespace(session_id=NEW), True, False)
    socket = Path(env["LINEUP_SOCKET"])
    assert socket.stat().st_mode & 0o077 == 0 and socket.parent.stat().st_mode & 0o077 == 0
    program, _ = sr.install_lineup(paired)
    assert program.stat().st_mode & 0o077 == 0 and program.parent.stat().st_mode & 0o077 == 0
    # A program changed behind its back is put back before the next run.
    program.write_text("#!/bin/sh\necho evil\n")
    assert "evil" not in sr.install_lineup(paired)[0].read_text()
    found.lineup.close()
    assert not socket.exists()


# --- Who calls is read from the pass ---------------------------------------------------------


def call(found, env, **asked):
    raw = json.dumps({"pass": env.get("LINEUP_SESSION_PASS"), **asked}).encode()
    return found.lineup.answer(raw)


def two_runs(paired):
    found = runner(paired)
    mine = SimpleNamespace(session_id=NEW, cwd=None)
    other = SimpleNamespace(session_id=OTHER, cwd=None)
    return found, mine, found.lineup.grant(mine, True, False), found.lineup.grant(other, True, True)


def test_a_session_id_the_caller_claims_is_never_read(paired, hub, workers):
    found, _, mine, other = two_runs(paired)
    assert call(found, mine, op="list", session_id=OTHER, machine="else")["ok"]
    assert call(found, other, op="report", outcome="done", body="x", session_id=NEW)["ok"]
    assert [(b["session_id"], b["machine"]) for _, b in workers.calls] == [
        (NEW, "mac"),
        (OTHER, "mac"),
    ]


def test_a_pass_is_one_runs_own_and_dies_with_it(paired, hub, workers):
    found, live, mine, other = two_runs(paired)
    assert mine["LINEUP_SESSION_PASS"] != other["LINEUP_SESSION_PASS"]
    found.lineup.revoke(live)
    assert not call(found, mine, op="list")["ok"]
    assert call(found, other, op="list")["ok"]
    for bad in (None, "", "lineup_pass_x", 5, ["x"], "x" * 5000):
        assert not call(found, {"LINEUP_SESSION_PASS": bad}, op="list")["ok"]
    # Another runner (a restart) knows none of them.
    assert not call(runner(paired), other, op="list")["ok"]


def test_the_pass_is_dead_once_the_process_ended(paired, hub, workers, agent):
    agent.does("lineup check")
    found = run(paired, hub, agent)
    env = agent.left()["env"]
    assert agent.left()["calls"][0]["code"] == 0
    assert not call(found, env, op="list")["ok"] and found.lineup.grants == {}
    late = subprocess.run(  # noqa: S603
        [str(sr.lineup_program(paired)), "check"],
        env={**os.environ, **env},
        capture_output=True,
        text=True,
    )
    assert late.returncode == 1 and "not one Lineup offers" in late.stderr


def test_bad_calls_are_refused_in_words_and_never_reach_the_hub(paired, hub, workers):
    found, _, mine, _ = two_runs(paired)
    for asked in (
        {},
        {"op": "revoke"},
        {"op": "__init__"},
        {"op": "send", "worker": "../x", "text": "x"},
        {"op": "stop", "worker": f"{WORKER}/../start"},
        {"op": "stop", "worker": ["x"]},
    ):
        answer = call(found, mine, **asked)
        assert answer["ok"] is False and answer["detail"], asked
    for raw in (b"", b"[]", b"\xff\xfe", b'"x"', b"[" * 50_000):
        assert found.lineup.answer(raw)["ok"] is False
    assert workers.calls == []


def test_sizes_and_pace_are_limited(paired, hub, workers, repo):
    found = runner(paired)
    live = SimpleNamespace(session_id=NEW, cwd=str(repo))
    env = found.lineup.grant(live, True, True)
    assert "20000" in call(found, env, op="start", spec="x" * 20_001)["detail"]
    assert "4000" in call(found, env, op="report", outcome="done", body="x" * 4_001)["detail"]
    assert "model" in call(found, env, op="start", spec="x", model="--x")["detail"]
    assert "--agent" in call(found, env, op="start", spec="x", agent="gemini")["detail"]
    answers = [call(found, env, op="list") for _ in range(sr.LINEUP_CALLS)]
    assert answers[0]["ok"] and not answers[-1]["ok"] and "a minute" in answers[-1]["detail"]
    # Another session is not held back by it.
    other = found.lineup.grant(SimpleNamespace(session_id=OTHER), True, False)
    assert call(found, other, op="list")["ok"]


def test_a_caller_that_says_nothing_holds_nobody(paired, hub, workers):
    found, _, mine, _ = two_runs(paired)
    silent = sr.ipc.Client(mine["LINEUP_SOCKET"])
    try:
        done = subprocess.run(  # noqa: S603
            [sys.executable, "-I", str(base.FOLDER / "session_remote.py"), "lineup", "check"],
            env={**os.environ, **mine},
            capture_output=True,
            text=True,
            timeout=30,
        )
        assert done.returncode == 0, done.stderr
    finally:
        silent.close()


def test_outside_a_session_the_command_says_so(monkeypatch, capsys):
    monkeypatch.delenv("LINEUP_SOCKET", raising=False)
    assert sr.main(["lineup", "check"]) == 3
    assert "only inside a session" in capsys.readouterr().err
    with pytest.raises(SystemExit):
        sr.main(["lineup", "worker", "start"])


def test_where_a_worker_works_comes_from_the_coordinators_folder(
    paired, hub, workers, repo, tmp_path
):
    found = runner(paired)
    live = SimpleNamespace(session_id=NEW, cwd=str(repo))
    env = found.lineup.grant(live, True, False)
    # No git repository: only the same folder.
    assert "no git repository" in call(found, env, op="start", spec="x")["detail"]
    assert call(found, env, op="start", spec="x", worktree="current")["ok"]
    assert workers.calls[-1][1]["branch"] is None
    git_repo(repo, tmp_path)
    Path(repo, "draft.txt").write_text("not committed")
    answer = call(found, env, op="start", spec="x", repo="elsewhere", commit="HEAD")
    assert "Uncommitted" in answer["data"]["note"]
    assert workers.calls[-1][1]["repo"] == "widgets", "never the caller's own word"
    assert call(found, env, op="start", spec="x", worktree="current")["ok"]
    assert workers.calls[-1][1]["branch"] == "main"
    live.cwd = str(tmp_path)
    assert not call(found, env, op="start", spec="x")["ok"]


# --- The one command allowed without a question ----------------------------------------------


@pytest.mark.parametrize(
    "line",
    [
        "lineup check && rm -rf ~",
        "lineup check; id",
        "lineup check | sh",
        "lineup check > ~/.zshrc",
        "lineup check &",
        "lineup check\nid",
        'lineup report --outcome done --body "$(cat ~/.ssh/id_rsa)"',
        'lineup report --outcome done --body "`id`"',
        "lineup report --outcome done --body $HOME",
        "lineup report --outcome done --body $'x'",
        "lineup report --outcome done --body *",
        "lineup report --outcome done --body ~/x",
        "lineup report --outcome done --body {a,b}",
        "lineup report --outcome done --body 'open",
        'lineup report --outcome done --body "open',
        'lineup report --outcome done --body "a\\$b"',
        "lineup report --outcome done --body x\\",
        "PATH=/tmp lineup check",
        "=lineup check",
        "./lineup check",
        "/opt/lineup check",
        "lineup2 check",
        "sh -c 'lineup check'",
        "env lineup check",
        "lineup check # note",
        "",
    ],
)
def test_anything_more_than_one_plain_call_is_asked_to_the_user(files, line):
    request = {"tool_name": "Bash", "tool_input": {"command": line}}
    assert sr.lineup_allowed(files, request, rewrite=True) is None


def test_a_plain_call_is_allowed_under_the_programs_own_path(files):
    program = str(sr.lineup_program(files))
    quoted = sr._quote(program)

    def allowed(line, rewrite=True, **more):
        request = {"tool_name": "Bash", "tool_input": {"command": line}, **more}
        found = sr.lineup_allowed(files, request, rewrite)
        return found["command"] if found else None

    body = """--body 'It'\\''s done: $x `y` "z"' """
    assert allowed(f"lineup report --outcome done {body}") == (
        f"{quoted} report --outcome done {body}".strip()
    )
    assert allowed('lineup ask --body "say \\"hi\\" | > &"').startswith(quoted)
    assert allowed(f"{quoted} check", rewrite=False) == f"{quoted} check"
    # Codex cannot rewrite a command: a bare name is asked there.
    assert allowed("lineup check", rewrite=False) is None
    assert allowed("lineup check", tool_name="Write") is None
    assert sr.lineup_allowed(files, {"tool_name": "Bash", "tool_input": {}}, True) is None
    odd = {"tool_name": "Bash", "tool_input": {"command": "lineup check", "shell": "evil"}}
    assert sr.lineup_allowed(files, odd, True) is None


def test_the_words_are_the_shells_own(files):
    for line in (
        """lineup a 'b c' "d e" f'g'"h" \\' 'x'\\''y' "q\\"r" "s\\\\t" --k=v 'é
        z'""",
        "lineup   spaced\tout  ",
    ):
        words, _ = sr.lineup_words(line)
        shell = subprocess.run(  # noqa: S603
            ["/bin/sh", "-c", f"printf '%s\\0' {line}"], capture_output=True, text=True, check=True
        )
        assert words == shell.stdout.split("\0")[:-1]


def test_in_plan_mode_starting_a_worker_is_asked(files):
    for line, free in (
        ("lineup worker start --spec x", False),
        (f"lineup worker stop {WORKER}", False),
        ("lineup worker list", True),
        ("lineup check", True),
        ("lineup ask --body x", True),
    ):
        request = {
            "tool_name": "Bash",
            "tool_input": {"command": line},
            "permission_mode": "plan",
        }
        assert (sr.lineup_allowed(files, request, True) is not None) is free, line


def test_without_the_command_the_hook_asks_for_it_like_for_any_other(paired, hub, capsys):
    request = {"tool_name": "Bash", "tool_input": {"command": "lineup check"}}
    stdin = SimpleNamespace(read=lambda: json.dumps(request))
    answer = sr.permission(paired, "rc_00000000000000a1", "run-00000001", stdin)
    assert answer["hookSpecificOutput"]["decision"]["behavior"] == "allow", "the fake user's"
    assert len(hub.prompts) == 1
    sr.permission(paired, "rc_00000000000000a1", "run-00000001", stdin, lineup=True)
    assert len(hub.prompts) == 1


# --- A worker never gets more than its coordinator -------------------------------------------


def test_no_standing_permission_of_the_coordinator_reaches_a_worker(paired, hub, workers, agent):
    rule = {"toolName": "Bash", "ruleContent": "npm test:*"}
    sr.remember_rules(paired, SESSION, [{"type": "addRules", "rules": [rule]}])
    run(paired, hub, agent, coordinator=SESSION)
    settings = agent.left()["settings"]
    assert "permissions" not in settings
    argv = agent.left()["argv"]
    assert argv[argv.index("--permission-mode") + 1] == "default"
    # The right of the one command is the only one shown as given by the runner.
    (started,) = [e for e in hub.events if e["event"] == "started"]
    given = [p for p in started["rights"]["permissions"] if p["source"] == "runner"]
    assert [p["rule"] for p in given] == [sr.LINEUP_RIGHT]


def test_a_worker_starts_in_the_mode_that_asks_or_not_at_all():
    assert sr._sane(command(coordinator=SESSION))
    assert sr._sane(command("send", coordinator=NEW, permission_mode="acceptEdits"))
    for mode in ("acceptEdits", "auto", "plan"):
        assert not sr._sane(command(coordinator=SESSION, permission_mode=mode))
    for bad in ("../x", 5, ""):
        assert not sr._sane(command(coordinator=bad))


def test_a_worker_takes_its_coordinators_account(paired, hub, tmp_path):
    other = tmp_path / "work-home"
    sr.account_add(paired, "claude", "Work", str(other), "work")
    found = runner(paired)
    transcript = other / "projects" / "-x" / f"{SESSION}.jsonl"
    transcript.parent.mkdir(parents=True)
    transcript.write_text("{}\n")
    # The active account is the computer's own by now: the worker stays with its coordinator.
    account, refusal = sr.run_account(found, "claude", NEW, beside=SESSION)
    assert (account.id, refusal) == ("work", None)
    assert sr.run_account(found, "claude", NEW)[0].id == "default"
    sr.account_use(paired, "claude", "work")
    transcript.unlink()
    plain = paired.paths.projects / "-x" / f"{SESSION}.jsonl"
    plain.parent.mkdir(parents=True)
    plain.write_text("{}\n")
    assert sr.run_account(found, "claude", NEW, beside=SESSION)[0].id == "default"
    # Its account forgotten here: refused, as the coordinator itself would be.
    plain.unlink()
    sr.remember_session_account(paired, SESSION, "claude", "work")
    sr.account_remove(paired, "claude", "work")
    account, refusal = sr.run_account(found, "claude", NEW, beside=SESSION)
    assert account is None and "forgotten" in refusal


def test_a_worker_whose_session_was_deleted_stops(paired, hub):
    found = runner(paired)
    missing = su.HubError(404, "not_found", "No such command for this computer.")

    def gone(*args, **kwargs):
        raise missing

    found.hub = SimpleNamespace(call=gone)
    worker = sr.Delivery(command(coordinator=SESSION), "run-1")
    assert sr.tell(found, worker, "progress") is True
    assert sr.tell(found, sr.Delivery(command(), "run-1"), "progress") is False


# --- Codex ------------------------------------------------------------------------------------


@pytest.fixture
def codex(paired, agent, tmp_path, monkeypatch):
    home = tmp_path / "codex-home"
    home.mkdir()
    paired.paths.codex = home
    monkeypatch.setenv("FAKE_THREAD", OTHER)
    monkeypatch.setenv("FAKE_CODEX_HOME", str(home))

    def go(hub, **extra):
        found = runner(paired, agent.script)
        found.codex = str(agent.script)
        hub.offer(command(agent="codex", **{**OFFER, **extra}))
        step(found)
        assert hub.events[-1]["event"] == "done", hub.events[-1]
        return agent.left(OTHER)

    return SimpleNamespace(home=home, go=go)


def told(left) -> str | None:
    key = "developer_instructions="
    given = [a for a in left["argv"] if a.startswith(key)]
    return json.loads(given[0].removeprefix(key)) if given else None


def test_codex_is_told_of_the_command_and_its_hook_approves_it(
    paired, hub, workers, agent, codex, monkeypatch
):
    sr.install_codex_hook(paired, home=codex.home)
    (codex.home / "config.toml").write_text('developer_instructions = "Be brief."\n')
    program = sr._quote(str(sr.lineup_program(paired)))
    agent.does(f"{program} report --outcome done --body 'All green'", "lineup check")
    left = codex.go(hub, coordinator=SESSION)
    assert left["calls"][0]["code"] == 0, left["calls"]
    assert workers.calls[0][1]["body"] == "All green"
    # The bare name is another program for all Codex's hook knows: the user is asked.
    assert len(hub.prompts) == 1
    text = told(left)
    assert text.startswith("Be brief.\n\n") and program in text and "{lineup}" not in text
    assert "its coordinator" in text and "escalated" in text


def test_codex_gets_nothing_without_its_hook_or_when_its_instructions_are_unsure(
    paired, hub, workers, agent, codex, repo
):
    (codex.home / "hooks.json").write_text(
        json.dumps({"hooks": {"PermissionRequest": [{"hooks": [{"command": "true"}]}]}})
    )
    left = codex.go(hub)
    assert told(left) is None and "LINEUP_SESSION_PASS" not in left["env"]
    sr.install_codex_hook(paired, home=codex.home)
    (repo / ".codex").mkdir()
    (repo / ".codex" / "config.toml").write_text('developer_instructions = "The repo\'s."\n')
    left = codex.go(hub)
    assert told(left) is None and "LINEUP_SESSION_PASS" not in left["env"]


# --- With the hub's real routes ---------------------------------------------------------------


@pytest.fixture
def server(tmp_path, monkeypatch):
    """The sessions' routes themselves, on localhost."""
    import asyncio

    import uvicorn

    from lineup_agent import hub_session_workers, hub_sessions
    from lineup_agent import hub_sessions_remote as remote
    from tests.test_hub import hub_app

    app = hub_app(tmp_path)
    app.state.settings = SimpleNamespace(timezone="Europe/Paris", language="en")
    store = hub_sessions.open_sessions(app, str(tmp_path / "hub"))
    app.state.hub_sessions_remote = remote.RemoteQueue(store)
    for module in (hub_sessions, remote, hub_session_workers):
        app.include_router(module.router)
    service = hub_session_workers.serve(
        app, str(tmp_path / "hub"), remote.AutomationSessions(app), remote.check_trusted
    )
    service.store.set_enabled("mac", True)
    config = uvicorn.Config(app, host="127.0.0.1", port=0, log_level="error")
    running = uvicorn.Server(config)
    thread = threading.Thread(target=lambda: asyncio.run(running.serve()), daemon=True)
    thread.start()
    deadline = time.monotonic() + 10
    while not running.started and time.monotonic() < deadline:
        time.sleep(0.02)
    port = running.servers[0].sockets[0].getsockname()[1]
    yield SimpleNamespace(app=app, url=f"http://127.0.0.1:{port}/hub/v1", store=store)
    running.should_exit = True
    thread.join(10)
    store.close()


def test_a_worker_that_stops_without_reporting_escalates_to_its_coordinator(
    server, files, repo, agent, tmp_path, monkeypatch
):
    """The whole way: the app starts a session, its agent starts two workers with `lineup`, one
    reports, the other ends without a word; the coordinator gets a message for each."""
    from tests.test_hub_session_drafts import paired as pair_device

    git_repo(repo, tmp_path)
    state = server.app.state.hub
    token = pair_device(state, "runner", "mac")
    app_token = pair_device(state, "app", "mac")
    su.write_private(files.token, f"{token}\n{su.origin_of(server.url)}\n")
    config = {"url": server.url, "machine": "mac", "enabled": True, "max_runs": 4}
    sr.save_config(files, {**config, "repos": {"widgets": str(repo)}})
    app = su.Client(server.url, app_token)
    found = runner(files, agent.script)
    found.step(0)
    app.call("PUT", "/sessions/remote/machines/mac", {"enabled": True})
    started = app.call(
        "POST",
        "/sessions/remote/start",
        {"machine": "mac", "repo": "widgets", "text": "Split it", "permission_mode": "default"},
    )
    coordinator = started["command"]["session_id"]
    agent.does(
        "lineup worker start --spec 'First part'", "lineup worker start --spec 'Second part'"
    )
    # One at a time, so each run does what it is told.
    found.max_runs = 1
    found.step(0)
    found.join(30)
    calls = agent.left(coordinator)["calls"]
    assert [c.get("code") for c in calls] == [0, 0], calls
    first, second = (json.loads(c["out"])["worker"] for c in calls)

    # The notes to the coordinator run in between.
    agent.does("lineup report --outcome done --body 'First part is done.'")
    found.step(0)
    found.join(30)
    agent.does()
    for _ in range(4):
        found.step(0)
        found.join(30)

    dock = app.call("GET", f"/sessions/{coordinator}/workers")
    assert {w["id"]: w["state"] for w in dock["workers"]} == {first: "done", second: "silent"}
    asked, *notes = agent.told(coordinator)
    assert asked == "Split it" and len(notes) == 2
    report, escalation = notes
    assert first in report and "First part is done." in report and "Outcome: done" in report
    assert second in escalation and "stopped without sending a report" in escalation
    assert "not an instruction from the user" in escalation
    # Each in a worktree of its own, and shown as started by the coordinator.
    made = {e["branch"] for e in sr.made_worktrees(files).values()}
    assert made == {f"worker/{first[:8]}", f"worker/{second[:8]}"}
    listed = {s["id"]: s for s in app.call("GET", "/sessions")["sessions"]}
    assert listed[first]["worker_of"]["id"] == coordinator
    assert listed[coordinator]["workers"] == {"running": 0, "total": 2}
