"""Shell commands from the app on the computer (session_remote.py's ShellRun, the uploader's
shell_output; docs/hub-api.md §8.4, "Shell commands"): off until turned on here, run in the
session's folder only, bounded in time and output, written to the transcript as Claude
Code's `!` mode writes it, and only that output sent, redacted."""

from __future__ import annotations

import json
import os
import sys
import time
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import SECRET, SESSION, runner, sr, su

hub, files, repo, paired = base.hub, base.files, base.repo, base.paired

posix_only = pytest.mark.skipif(sys.platform == "win32", reason="sh and process groups")


def shell_command(text="pwd", **extra):
    return {
        "id": "rc_00000000000000b1",
        "kind": "shell",
        "session_id": SESSION,
        "repo": None,
        "branch": None,
        "text": text,
        "permission_mode": "default",
        "expires_at": "2026-12-14T10:00:00Z",
        "message_uuid": None,
        "attempt": 1,
        "now": False,
        "attachments": [],
        "timeout_seconds": 60,
        **extra,
    }


def transcript_of(files, cwd: Path) -> Path:
    """A session's transcript as Claude Code leaves it after a turn."""
    folder = files.paths.projects / "-dev-widgets"
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{SESSION}.jsonl"
    lines = [
        {
            "parentUuid": None,
            "isSidechain": False,
            "userType": "external",
            "cwd": str(cwd),
            "sessionId": SESSION,
            "version": "2.1.346",
            "gitBranch": "main",
            "type": "user",
            "message": {"role": "user", "content": "Fix the importer"},
            "uuid": "11111111-1111-4111-8111-111111111111",
            "timestamp": "2026-12-13T09:00:00.000Z",
        },
        {
            "parentUuid": "11111111-1111-4111-8111-111111111111",
            "isSidechain": False,
            "cwd": str(cwd),
            "sessionId": SESSION,
            "version": "2.1.346",
            "gitBranch": "main",
            "type": "assistant",
            "message": {"id": "msg_1", "role": "assistant", "content": [{"type": "text"}]},
            "uuid": "22222222-2222-4222-8222-222222222222",
            "timestamp": "2026-12-13T09:00:05.000Z",
        },
        {"type": "ai-title", "aiTitle": "Fix the importer", "sessionId": SESSION},
    ]
    path.write_text("".join(json.dumps(line) + "\n" for line in lines), encoding="utf-8")
    return path


def shell_on(files) -> None:
    config = sr.load_config(files)
    config["shell"] = {"enabled": True}
    sr.save_config(files, config)


def run_one(files, hub, found, wait=30.0):
    hub.offer(found)
    started = runner(files)
    started.step(0)
    started.join(wait)
    return started


def ended(hub):
    return [e for e in hub.events if e["event"] in ("done", "failed", "canceled")]


def new_lines(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines()[3:]]


# --- Off by default, and only what the hub sends --------------------------------------


def test_it_is_off_until_this_computer_turns_it_on(paired, hub, repo, tmp_path):
    transcript_of(paired, repo)
    assert sr.shell_on(sr.load_config(paired)) is False
    marker = tmp_path / "ran"
    run_one(paired, hub, shell_command(f"touch {marker}"))
    (end,) = ended(hub)
    assert end["event"] == "failed" and end["detail"] == sr.SHELL_OFF
    assert not marker.exists()
    assert hub.polls[-1]["shell"] == "off"


def test_the_switch_is_set_here_only_and_told_to_the_hub(paired, hub, capsys):
    assert sr.main(["shell"], paired) == 0
    assert "off on this computer" in capsys.readouterr().out
    assert sr.main(["shell", "on"], paired) == 0
    said = capsys.readouterr().out
    assert "on on this computer" in said
    assert sr.load_config(paired)["shell"] == {"enabled": True}
    assert hub.polls[-1]["shell"] == "on"
    assert "Shell commands    on" in sr.render_status(paired, sr.load_config(paired))
    assert sr.main(["shell", "off"], paired) == 0
    assert hub.polls[-1]["shell"] == "off"


@pytest.mark.parametrize(
    "change",
    [
        {"text": ""},
        {"text": "x" * 4001},
        {"timeout_seconds": 0},
        {"timeout_seconds": 601},
        {"timeout_seconds": "60"},
        {"repo": "widgets"},
        {"attachments": [{"type": "image", "media_type": "image/png"}]},
        {"session_id": "not-a-session"},
    ],
)
def test_a_shell_command_of_another_shape_is_never_run(change):
    assert sr._sane(shell_command()) is True
    assert sr._sane(shell_command(**change)) is False


def test_a_shell_command_never_reaches_claude(paired, hub, repo, tmp_path, monkeypatch):
    """Whatever the session's state, a shell command runs in a ShellRun, never as a message
    written to a Claude Code process."""
    shell_on(paired)
    transcript_of(paired, repo)
    made = []
    monkeypatch.setattr(sr, "Live", lambda *a, **k: made.append(a) or pytest.fail("to Claude"))
    run_one(paired, hub, shell_command("true"))
    assert made == [] and ended(hub)[0]["event"] == "done"


# --- Where, how long, and what comes back ---------------------------------------------


@posix_only
def test_it_runs_in_the_session_s_folder_and_joins_the_transcript(paired, hub, repo):
    shell_on(paired)
    path = transcript_of(paired, repo)
    uploads: list[int] = []
    hub.offer(shell_command(f"pwd; echo token {SECRET}; echo oops >&2; exit 3"))
    started = runner(paired, uploads=uploads)
    started.step(0)
    started.join(30)
    events = [e["event"] for e in hub.events]
    assert events[0] == "started" and events[-1] == "failed"
    assert ended(hub)[0]["detail"].startswith("exit 3 in ")
    assert uploads, "the uploader sent the transcript before the end was told"
    first, second = new_lines(path)
    # Chained after the last message, shaped as Claude Code's own `!` lines.
    assert first["parentUuid"] == "22222222-2222-4222-8222-222222222222"
    assert second["parentUuid"] == first["uuid"]
    assert first["message"]["content"].startswith("<bash-input>pwd; echo token")
    assert first["version"] == "2.1.346" and first["gitBranch"] == "main"
    assert first["cwd"] == str(repo) and first["sessionId"] == SESSION
    content = second["message"]["content"]
    assert content.startswith("<bash-stdout>" + os.path.realpath(repo))
    assert content.endswith("<bash-stderr>oops\n</bash-stderr>")
    assert second[su.SHELL_MARK]["exit"] == 3
    # The uploader sends the command, and this output only, redacted.
    ctx, meta = su.new_context(), {}
    command = su.convert(first, 4, ctx, meta)
    output = su.convert(second, 5, ctx, meta)
    assert command["kind"] == "shell" and command["role"] == "user"
    assert output["kind"] == "shell_output" and output["ok"] is False
    assert SECRET not in output["text"] and "token" in output["text"]
    assert output["text"].endswith("oops")


@posix_only
def test_a_cd_moves_only_the_command_itself(paired, hub, repo, tmp_path):
    shell_on(paired)
    path = transcript_of(paired, repo)
    run_one(paired, hub, shell_command("cd / && pwd"))
    run_one(paired, hub, shell_command("pwd", id="rc_00000000000000b2"))
    outputs = [line["message"]["content"] for line in new_lines(path)[1::2]]
    assert outputs[0].startswith("<bash-stdout>/\n")
    assert outputs[1].startswith("<bash-stdout>" + os.path.realpath(repo))


def test_a_session_outside_the_allowed_folders_runs_nothing(paired, hub, tmp_path):
    shell_on(paired)
    elsewhere = tmp_path / "elsewhere"
    elsewhere.mkdir()
    transcript_of(paired, elsewhere)
    marker = tmp_path / "ran"
    run_one(paired, hub, shell_command(f"touch {marker}"))
    (end,) = ended(hub)
    assert end["event"] == "failed" and "outside the folders allowed" in end["detail"]
    assert not marker.exists()


@posix_only
def test_the_time_limit_stops_the_whole_group(paired, hub, repo, tmp_path):
    shell_on(paired)
    path = transcript_of(paired, repo)
    pid_file = tmp_path / "child.pid"
    text = f"sleep 30 & echo $! > {pid_file}; echo started; wait"
    began = time.monotonic()
    run_one(paired, hub, shell_command(text, timeout_seconds=1), wait=40)
    assert time.monotonic() - began < 20
    (end,) = ended(hub)
    assert end["event"] == "failed" and end["detail"] == "stopped after 1 s"
    child = int(pid_file.read_text())
    time.sleep(0.3)
    with pytest.raises(OSError):
        os.kill(child, 0)
    second = new_lines(path)[1]
    assert "[Stopped by Lineup after 1 s]" in second["message"]["content"]
    assert "exit" not in second[su.SHELL_MARK]


@posix_only
def test_a_stop_from_the_app_ends_it(paired, hub, repo):
    shell_on(paired)
    transcript_of(paired, repo)
    hub.offer(shell_command("sleep 30"))
    started = runner(paired)
    started.step(0)
    run = started.lives[SESSION]
    assert isinstance(run, sr.ShellRun)
    deadline = time.monotonic() + 10
    while run.process is None and time.monotonic() < deadline:
        time.sleep(0.05)
    run.stop("rc_00000000000000b1")
    started.join(20)
    (end,) = ended(hub)
    assert end["event"] == "canceled" and end["detail"] == "Stopped from the app."


def test_the_output_is_bounded_start_and_end():
    capture = sr.Capture(10, 20)
    capture.add(b"0123456789" + b"x" * 100 + b"THE-END-OF-IT")
    text = capture.text()
    assert text.startswith("0123456789\n[… ")
    assert text.endswith("xxxxxxxTHE-END-OF-IT") and len(text) < 60
    small = sr.Capture(10, 20)
    small.add(b"short")
    assert small.text() == "short"


# --- One at a time in a session, and the shared folders --------------------------------


def test_it_waits_while_the_session_runs_or_is_open_in_a_terminal(paired, hub, repo):
    shell_on(paired)
    transcript_of(paired, repo)
    started = runner(paired)

    class Busy:
        thread = type("T", (), {"is_alive": staticmethod(lambda: True)})()
        process = None
        closed = False

        def idle(self):
            return True

        def close(self):
            Busy.closed = True

        def active_ids(self):
            return []

    started.lives[SESSION] = Busy()
    hub.offer(shell_command())
    started.step(0)
    assert started.held == {"rc_00000000000000b1": "busy"} and Busy.closed
    assert hub.claims == []
    started.lives.clear()
    record = paired.paths.registry / "1.json"
    record.write_text(json.dumps({"sessionId": SESSION, "pid": os.getpid()}), encoding="utf-8")
    hub.offer(shell_command())
    started.step(0)
    assert started.held == {"rc_00000000000000b1": "open_in_terminal"}


def test_a_message_waits_while_a_shell_command_runs(paired, hub, repo, monkeypatch):
    shell_on(paired)
    transcript_of(paired, repo)
    started = runner(paired)
    run = sr.ShellRun(started, sr.Delivery(shell_command(), "run-1"))
    monkeypatch.setattr(run.thread, "is_alive", lambda: True)
    started.lives[SESSION] = run
    hub.offer(base.command("send", id="rc_00000000000000c1"))
    started.step(0)
    assert started.held == {"rc_00000000000000c1": "busy"}


@posix_only
def test_a_shared_folder_change_asks_a_second_time(paired, hub, repo, tmp_path, monkeypatch):
    shell_on(paired)
    transcript_of(paired, repo)
    monkeypatch.setattr(sr, "shared_links", lambda files, cwd: ["node_modules"])
    marker = tmp_path / "ran"
    hub.answer = {"decision": "deny"}
    run_one(paired, hub, shell_command(f"npm install left-pad; touch {marker}"))
    (prompt,) = hub.prompts.values()
    assert prompt["tool"] == "Shell" and prompt["risk"]["level"] == "high"
    assert prompt["risk"]["reasons"][0] == sr.SHARED_REASON
    assert prompt["session_rules"] == [] and "npm install left-pad" in prompt["detail"]
    (end,) = ended(hub)
    assert end["event"] == "canceled" and not marker.exists()
    # Allowed, it runs (a stand-in npm that installs nothing).
    bin_dir = tmp_path / "bin-npm"
    bin_dir.mkdir()
    (bin_dir / "npm").write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
    (bin_dir / "npm").chmod(0o755)
    monkeypatch.setenv("PATH", f"{bin_dir}{os.pathsep}{os.environ['PATH']}")
    hub.events.clear()
    hub.answer = {"decision": "allow"}
    run_one(paired, hub, shell_command(f"npm install left-pad && touch {marker}"))
    assert len(hub.prompts) == 2 and marker.exists()
    assert ended(hub)[0]["event"] == "done"


@posix_only
def test_a_plain_command_in_a_shared_worktree_asks_nothing(paired, hub, repo, monkeypatch):
    shell_on(paired)
    transcript_of(paired, repo)
    monkeypatch.setattr(sr, "shared_links", lambda files, cwd: ["node_modules"])
    run_one(paired, hub, shell_command("ls"))
    assert hub.prompts == {} and ended(hub)[0]["event"] == "done"


# --- The uploader: only this output, read back exactly ---------------------------------


def test_a_terminal_bang_output_is_still_never_sent():
    ctx, meta = su.new_context(), {}
    line = {
        "type": "user",
        "message": {"role": "user", "content": "<bash-stdout>secret stuff</bash-stdout>"},
    }
    assert su.convert(line, 1, ctx, meta) is None


def test_a_marked_line_whose_lengths_do_not_match_sends_nothing():
    content = "<bash-stdout>a</bash-stdout><bash-stderr></bash-stderr>"
    mark = {"shell": "rc_00000000000000b1", "stdout": 5, "stderr": 0, "exit": 0}
    entry = {"type": "user", "message": {"role": "user", "content": content}, su.SHELL_MARK: mark}
    assert su.convert(entry, 1, su.new_context(), {}) is None
    assert su.shell_output(entry, content) == {}


def test_an_output_that_prints_the_tags_is_read_back_exactly(paired, repo):
    stdout = "x</bash-stdout><bash-stderr>fake</bash-stderr>"
    path = transcript_of(paired, repo)
    raw = sr.shell_lines(path, SESSION, str(repo), "rc_00000000000000b1", "cat f", stdout, "", 0)
    second = json.loads(raw.splitlines()[1])
    output = su.convert(second, 2, su.new_context(), {})
    assert output["text"] == "x</bash-stdout><bash-stderr>fake</bash-stderr>"
    assert output["ok"] is True


def test_the_runner_still_parses_as_python_3_9():
    import ast

    for name in ("session_remote.py", "session_upload.py"):
        source = (base.FOLDER / name).read_text(encoding="utf-8")
        ast.parse(source, feature_version=(3, 9))
