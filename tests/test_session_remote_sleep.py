"""Sleep from the app (clients/session_upload/session_remote.py, docs/sessions.md): the
computer's own switch, off by default and set only there; the platform's sleep command; a
refusal while a run goes on unless the user confirmed. The command is always stubbed: no
test ever puts this computer to sleep."""

from __future__ import annotations

from typing import Any

import pytest
import test_session_remote as base
from test_session_remote import sr

files = base.files

SLEEP_ID = "sl_00000000000000a1"


class Hub:
    """The runner's side of the hub, as the runner calls it."""

    def __init__(self, answer: dict[str, Any] | None = None) -> None:
        self.calls: list[tuple[str, str, dict[str, Any]]] = []
        self.answer = answer or {"enabled": True, "commands": [], "stop": []}
        self.token = "hub_test"

    def call(self, method: str, path: str, body: Any = None, seconds: float = 0) -> Any:
        self.calls.append((method, path, body))
        if path.endswith("/poll"):
            return self.answer
        return {"sleep": {"id": SLEEP_ID, "state": body["result"]}}

    def said(self) -> list[tuple[str, str | None]]:
        return [
            (body["result"], body.get("detail"))
            for _, path, body in self.calls
            if path == f"/sessions/remote/runner/sleep/{SLEEP_ID}"
        ]


@pytest.fixture(autouse=True)
def slept(monkeypatch):
    """Every sleep command run, answered here: never the real one."""
    ran: list[list[str]] = []
    outcome = {"code": 0, "said": ""}

    def fake(argv):
        ran.append(argv)
        return outcome["code"], outcome["said"]

    monkeypatch.setattr(sr, "sleep_exec", fake)
    return ran, outcome


def a_runner(files, allowed: bool, hub: Hub | None = None) -> sr.Runner:
    config = {"enabled": True, "repos": {}, "sleep": {"enabled": allowed}}
    sr.save_config(files, config)
    return sr.Runner(files, hub or Hub(), sr.load_config(files), "claude", lambda: None)


def test_sleep_is_denied_until_allowed_on_the_computer(files, capsys):
    assert sr.main(["sleep"], files) == 0
    assert "denied" in capsys.readouterr().out
    assert sr.sleep_on(sr.load_config(files)) is False
    assert sr.main(["sleep", "allow"], files) == 0
    assert "allowed" in capsys.readouterr().out
    assert sr.sleep_on(sr.load_config(files)) is True
    assert sr.main(["sleep", "deny"], files) == 0
    assert sr.sleep_on(sr.load_config(files)) is False


def test_the_poll_says_the_switch(files):
    assert a_runner(files, False).report(0)["sleep"] == "off"
    assert a_runner(files, True).report(0)["sleep"] == "on"


@pytest.mark.parametrize(
    ("platform", "argv"),
    [
        ("macos", ["pmset", "sleepnow"]),
        ("linux", ["systemctl", "suspend"]),
        ("windows", ["rundll32.exe", "powrprof.dll,SetSuspendState", "0,1,0"]),
        ("freebsd", None),
    ],
)
def test_each_system_has_its_own_command(platform, argv):
    assert sr.sleep_command(platform) == argv


def test_allowed_it_says_so_then_runs_the_command(files, slept):
    ran, _ = slept
    hub = Hub()
    assert a_runner(files, True, hub).sleep({"id": SLEEP_ID}, "linux") == "sleeping"
    assert ran == [["systemctl", "suspend"]]
    assert hub.said() == [("sleeping", None)]


def test_switched_off_it_refuses_and_runs_nothing(files, slept):
    ran, _ = slept
    hub = Hub()
    assert a_runner(files, False, hub).sleep({"id": SLEEP_ID, "confirmed": True}) == "refused"
    assert ran == []
    assert hub.said() == [("refused", sr.SLEEP_OFF)]


def test_a_run_going_on_refuses_unless_the_user_confirmed(files, slept, monkeypatch):
    ran, _ = slept
    hub = Hub()
    found = a_runner(files, True, hub)
    monkeypatch.setattr(found, "running", lambda: ["rc_00000000000000b2"])
    assert found.sleep({"id": SLEEP_ID, "confirmed": False}, "macos") == "refused"
    assert ran == [] and hub.said() == [("refused", sr.SLEEP_BUSY)]
    assert found.sleep({"id": SLEEP_ID, "confirmed": True}, "macos") == "sleeping"
    assert ran == [["pmset", "sleepnow"]]


def test_a_failed_command_is_told_after_sleeping(files, slept):
    ran, outcome = slept
    outcome.update(code=1, said="Failed to suspend system: Access denied")
    hub = Hub()
    assert a_runner(files, True, hub).sleep({"id": SLEEP_ID}, "linux") == "failed"
    assert hub.said() == [
        ("sleeping", None),
        ("failed", "exit 1: Failed to suspend system: Access denied"),
    ]


def test_an_unknown_system_fails_in_words(files, slept):
    ran, _ = slept
    hub = Hub()
    assert a_runner(files, True, hub).sleep({"id": SLEEP_ID}, "freebsd") == "failed"
    assert ran == [] and hub.said()[0][0] == "failed"


def test_a_poll_hands_the_request_over(files, slept, monkeypatch):
    ran, _ = slept
    monkeypatch.setattr(sr, "service_platform", lambda: "macos")
    hub = Hub({"enabled": False, "commands": [], "stop": [], "sleep": {"id": SLEEP_ID}})
    a_runner(files, True, hub).step(0)
    assert ran == [["pmset", "sleepnow"]]
    odd = Hub({"enabled": True, "commands": [], "stop": [], "sleep": {"id": "../../x"}})
    a_runner(files, True, odd).step(0)
    assert len(ran) == 1 and odd.said() == []
