"""A session open in a terminal closed there and continued from the app (runner 1.20,
docs/hub-api.md §8.17): against real processes standing in for Claude Code."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import threading
import time

import pytest
import test_session_remote as base
from test_session_remote import SESSION, command, known_session, runner, sr

files, hub, paired, repo = base.files, base.hub, base.paired, base.repo
fake_claude = base.fake_claude

ID = "rc_00000000000000a1"
pytestmark = pytest.mark.skipif(os.name == "nt", reason="stands in with POSIX processes")


@pytest.fixture
def terminal(paired):
    """``terminal(status, **record)``: a process in the registry as Claude Code writes it."""
    started = []

    def start(status: str | None = "idle", code: str = "", **record):
        process = subprocess.Popen(  # noqa: S603
            [sys.executable, "-c", f"{code}\nprint('up', flush=True)\nimport time; time.sleep(60)"],
            stdout=subprocess.PIPE,
        )
        process.stdout.readline()
        # Reaped as soon as it ends, as a terminal's shell does.
        threading.Thread(target=process.wait, daemon=True).start()
        started.append(process)
        long_ago = (time.time() - 60) * 1000
        data = {
            "pid": process.pid,
            "sessionId": SESSION,
            "kind": "interactive",
            "entrypoint": "cli",
            "startedAt": time.time() * 1000,
            "status": status,
            "statusUpdatedAt": long_ago,
            **record,
        }
        (paired.paths.registry / f"{process.pid}.json").write_text(json.dumps(data))
        return process

    yield start
    for process in started:
        process.kill()


def offered(hub, paired, repo, **extra):
    known_session(paired, repo)
    hub.offer({**command("send"), **extra})


def held_after(found, hub):
    hub_claims = len(hub.claims)
    found.step(0)
    assert len(hub.claims) == hub_claims
    return found.held


def test_now_closes_the_terminal_and_runs_the_message(paired, hub, repo, terminal, fake_claude):
    process = terminal("busy")
    offered(hub, paired, repo, take_over="now")
    found = runner(paired, fake_claude[0])
    found.step(0)
    found.join(60)
    assert process.poll() is not None
    assert found.held == {} and hub.events[-1]["event"] == "done"


def test_a_plain_message_waits_for_the_turns_end(paired, hub, repo, terminal, fake_claude):
    process = terminal("busy")
    offered(hub, paired, repo, take_over="turn_end")
    found = runner(paired, fake_claude[0])
    assert held_after(found, hub) == {ID: "terminal_busy"} and process.poll() is None
    record = paired.paths.registry / f"{process.pid}.json"
    data = json.loads(record.read_text())
    record.write_text(json.dumps({**data, "status": "idle"}))
    offered(hub, paired, repo, take_over="turn_end")
    found.step(0)
    found.join(60)
    assert process.poll() is not None and hub.events[-1]["event"] == "done"


@pytest.mark.parametrize(
    "record",
    [
        {"status": "waiting"},
        {"status": "shell"},
        {"status": None},
        {"statusUpdatedAt": (time.time() + 86_400) * 1000},
    ],
)
def test_the_turn_is_not_over_while_something_waits_or_runs(paired, hub, repo, terminal, record):
    process = terminal(**record)
    offered(hub, paired, repo, take_over="turn_end")
    assert held_after(runner(paired), hub) == {ID: "terminal_busy"}
    assert process.poll() is None


@pytest.mark.parametrize(
    "record",
    [
        {"entrypoint": "claude-vscode"},
        {"kind": "bg"},
        # The number was given to another program since: it started after the session.
        {"startedAt": (time.time() - 3600) * 1000},
        {"startedAt": None},
    ],
)
def test_only_a_claude_code_started_by_hand_is_closed(paired, hub, repo, terminal, record):
    process = terminal("idle", **record)
    offered(hub, paired, repo, take_over="now")
    assert held_after(runner(paired), hub) == {ID: "open_in_terminal"}
    assert process.poll() is None


def test_without_the_users_word_the_message_waits(paired, hub, repo, terminal):
    process = terminal("idle")
    offered(hub, paired, repo)
    assert held_after(runner(paired), hub) == {ID: "open_in_terminal"}
    assert process.poll() is None


def test_nothing_is_closed_when_the_session_could_not_go_on(paired, hub, repo, terminal):
    process = terminal("idle")
    hub.offer({**command("send"), "take_over": "now"})
    assert held_after(runner(paired), hub) == {ID: "open_in_terminal"}
    assert process.poll() is None


def test_one_that_will_not_end_is_never_forced(paired, hub, repo, terminal, monkeypatch):
    process = terminal("busy", "import signal; signal.signal(signal.SIGTERM, signal.SIG_IGN)")
    offered(hub, paired, repo, take_over="now")
    closing = sr.close_terminals
    tries = []
    monkeypatch.setattr(
        sr, "close_terminals", lambda records: tries.append(1) or closing(records, 0.3)
    )
    found = runner(paired)
    assert held_after(found, hub) == {ID: "terminal_stays"}
    offered(hub, paired, repo, take_over="now")
    assert held_after(found, hub) == {ID: "terminal_stays"}
    assert process.poll() is None and len(tries) == 1, "asked again only a minute later"


def test_the_runner_says_claude_code_can_be_taken_over(paired):
    agents = {a["id"]: a for a in runner(paired).agents()}
    assert agents["claude"]["supports"]["take_over"] is True
    assert agents["codex"]["supports"]["take_over"] is False
