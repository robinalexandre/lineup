"""Staying awake while a session runs (clients/session_upload/session_remote.py,
docs/sessions.md): the computer's own switch, on by default; the system's idle-sleep
inhibitor held while the runner has something going, tied to the runner's pid, and let go
when the last run ends. The inhibitor is always stubbed: no test keeps this computer awake."""

from __future__ import annotations

import ctypes
import os
import threading
from typing import Any

import pytest
import test_session_remote as base
from test_session_remote import sr

files = base.files


class Child:
    def __init__(self, argv: list[str]) -> None:
        self.argv, self.ended = argv, False

    def poll(self) -> int | None:
        return 0 if self.ended else None

    def terminate(self) -> None:
        self.ended = True

    def wait(self, timeout: float | None = None) -> int:
        return 0


@pytest.fixture
def inhibitors(monkeypatch):
    """Every inhibitor started, answered here; the programs found on any system."""
    started: list[Child] = []

    def fake(argv):
        child = Child(argv)
        started.append(child)
        return child

    monkeypatch.setattr(sr, "awake_exec", fake)
    monkeypatch.setattr(sr.shutil, "which", lambda name, **_: f"/usr/bin/{name}")
    return started


class Hub:
    def __init__(self) -> None:
        self.token = "hub_test"

    def call(self, method: str, path: str, body: Any = None, seconds: float = 0) -> Any:
        return {"enabled": True, "commands": [], "stop": []}


def a_runner(files, config: dict[str, Any] | None = None) -> sr.Runner:
    sr.save_config(files, {"enabled": True, "repos": {}, **(config or {})})
    return sr.Runner(files, Hub(), sr.load_config(files), "claude", lambda: None)


def test_it_is_on_until_turned_off_on_the_computer(files, capsys):
    assert sr.main(["awake"], files) == 0
    assert "on on this computer" in capsys.readouterr().out
    assert sr.awake_on(sr.load_config(files)) is True
    assert sr.main(["awake", "off"], files) == 0
    assert sr.awake_on(sr.load_config(files)) is False
    assert sr.main(["awake", "on"], files) == 0
    assert sr.awake_on(sr.load_config(files)) is True


def test_the_poll_says_the_switch(files):
    assert a_runner(files).report(0)["awake"] == "on"
    assert a_runner(files, {"awake": {"enabled": False}}).report(0)["awake"] == "off"


def test_the_status_says_the_switch(files, capsys):
    sr.main(["status"], files)
    assert "Kept awake" in capsys.readouterr().out


def test_macos_ties_caffeinate_to_the_runner(inhibitors):
    assert sr.awake_command("macos", 4242) == ["caffeinate", "-i", "-w", "4242"]


def test_linux_holds_an_idle_inhibitor_that_ends_with_the_runner(inhibitors):
    argv = sr.awake_command("linux", 4242)
    assert argv[:3] == ["systemd-inhibit", "--what=idle", "--who=Lineup"]
    assert "--mode=block" in argv
    assert argv[-4:] == ["tail", "--pid=4242", "-f", "/dev/null"]


def test_no_inhibitor_program_means_nothing_held(monkeypatch):
    monkeypatch.setattr(sr.shutil, "which", lambda *_a, **_k: None)
    assert sr.awake_command("macos", 1) is None
    assert sr.awake_command("linux", 1) is None
    assert sr.awake_command("windows", 1) is None
    assert sr.awake_command("freebsd", 1) is None


def test_it_holds_while_wanted_and_lets_go_after(inhibitors):
    awake = sr.KeepAwake("macos")
    awake.sync(True)
    awake.sync(True)
    assert awake.held and len(inhibitors) == 1
    assert inhibitors[0].argv == ["caffeinate", "-i", "-w", str(os.getpid())]
    awake.sync(False)
    assert not awake.held and inhibitors[0].ended


def test_an_inhibitor_that_died_is_held_again(inhibitors):
    awake = sr.KeepAwake("linux")
    awake.sync(True)
    inhibitors[0].ended = True
    assert not awake.held
    awake.sync(True)
    assert awake.held and len(inhibitors) == 2


def test_a_system_without_the_program_holds_nothing_and_says_so_once(
    files, monkeypatch, inhibitors
):
    monkeypatch.setattr(sr.shutil, "which", lambda *_a, **_k: None)
    awake = sr.KeepAwake("macos", files)
    awake.sync(True)
    awake.sync(True)
    assert not awake.held and inhibitors == []
    assert files.log.read_text().count("keep awake: no idle-sleep inhibitor found") == 1


def test_windows_sets_the_execution_state_from_one_thread_and_clears_it(monkeypatch):
    calls: list[tuple[int, int]] = []

    def set_state(value: int) -> int:
        calls.append((value, threading.get_ident()))
        return value

    kernel = type("K", (), {"SetThreadExecutionState": staticmethod(set_state)})
    monkeypatch.setattr(ctypes, "windll", type("W", (), {"kernel32": kernel}), raising=False)
    awake = sr.KeepAwake("windows")
    awake.sync(True)
    for _ in range(100):
        if calls:
            break
        threading.Event().wait(0.01)
    assert awake.held
    awake.sync(False)
    assert not awake.held
    assert [v for v, _ in calls] == [0x80000001, 0x80000000]
    assert len({thread for _, thread in calls}) == 1


def test_the_runner_holds_while_a_run_goes_on_and_not_after(files, inhibitors, monkeypatch):
    runner = a_runner(files)
    runner.awake = sr.KeepAwake("macos")
    busy = ["rc_00000000000000b2"]
    monkeypatch.setattr(runner, "running", lambda: busy)
    runner.step(0)
    assert runner.awake.held
    busy.clear()
    runner.step(0)
    assert not runner.awake.held and inhibitors[0].ended


def test_switched_off_the_runner_holds_nothing(files, inhibitors, monkeypatch):
    runner = a_runner(files, {"awake": {"enabled": False}})
    runner.awake = sr.KeepAwake("macos")
    monkeypatch.setattr(runner, "running", lambda: ["rc_00000000000000b2"])
    runner.step(0)
    assert not runner.awake.held and inhibitors == []


def test_turning_it_off_lets_go_of_a_hold(files, inhibitors, monkeypatch):
    runner = a_runner(files)
    runner.awake = sr.KeepAwake("macos")
    monkeypatch.setattr(runner, "running", lambda: ["rc_00000000000000b2"])
    runner.step(0)
    assert runner.awake.held
    runner.config = {**runner.config, "awake": {"enabled": False}}
    runner.step(0)
    assert not runner.awake.held


def test_a_failed_poll_still_lets_go(files, inhibitors, monkeypatch):
    runner = a_runner(files)
    runner.awake = sr.KeepAwake("macos")
    busy = ["rc_00000000000000b2"]
    monkeypatch.setattr(runner, "running", lambda: busy)
    runner.step(0)
    busy.clear()

    def down(*_a, **_k):
        raise sr.su.Unreachable("hub down")

    monkeypatch.setattr(runner.hub, "call", down)
    with pytest.raises(sr.su.Unreachable):
        runner.step(0)
    assert not runner.awake.held
