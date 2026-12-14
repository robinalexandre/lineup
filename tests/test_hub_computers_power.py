"""Computers in Settings › Devices (docs/hub-api.md §8.9, "Wake and sleep"): one computer's
detail, its state, a wake through WAKE_DEVICES (the wake_device tool's path) and a sleep
request its runner takes only when the computer itself allows it."""

import pytest

from lineup_agent.config import WakeDevice
from lineup_agent.device_wake import DEFAULT_MINUTES, WakeError, build_wakers
from lineup_agent.hub_computers import EXPECTED_RUNNER, wakeable
from tests.test_hub_computers import open_session, status
from tests.test_hub_needs_you import app_token as _app_token
from tests.test_hub_needs_you import client as _client
from tests.test_hub_needs_you import uploader as _uploader
from tests.test_hub_sessions_remote import (
    BASE,
    a_session,
    bearer,
    code_of,
    get,
    later,
    pair,
    poll,
    web_and_untrusted,
)

client, app_token, uploader = _client, _app_token, _uploader

MAC = "00:00:5e:00:53:01"


class FakeWaker:
    def __init__(self, outcome="awake", error=None):
        self.outcome, self.error, self.asked = outcome, error, []

    async def wake(self, minutes):
        self.asked.append(minutes)
        if self.error is not None:
            raise self.error
        return self.outcome


class FakeWakers:
    def __init__(self, **machines):
        self.machines = self.all = machines

    def __bool__(self):
        return bool(self.machines)


@pytest.fixture
def runner(client):
    return pair(client, "runner", "mac")


def computer(client, token, machine="mac"):
    return get(client, token, f"/sessions/computers/{machine}")["computer"]


def wake(client, token, machine="mac", **body):
    return client.post(
        f"{BASE}/sessions/computers/{machine}/wake", json=body, headers=bearer(token)
    )


def sleep(client, token, machine="mac", **body):
    return client.post(
        f"{BASE}/sessions/computers/{machine}/sleep",
        json={"wait": 0, **body},
        headers=bearer(token),
    )


def answer(client, runner, sleep_id, result, machine="mac", **extra):
    return client.post(
        f"{BASE}/sessions/remote/runner/sleep/{sleep_id}",
        json={"machine": machine, "result": result, **extra},
        headers=bearer(runner),
    )


def test_the_about_route_lists_the_feature(client, app_token):
    assert "computers_power" in get(client, app_token, "/about")["features"]


# --- The detail and the state -----------------------------------------------------------------


def test_one_computer_is_read_with_its_state(client, app_token, runner):
    poll(client, runner, status=status(), sleep="on")
    found = computer(client, app_token)
    assert found["machine"] == "mac" and found["cpu"]["cores"] == 8
    assert found["state"] == "online" and found["runner_online"] is True
    assert found["sleep"] == "on" and found["wake"] is False
    assert found["last_seen_at"]
    missing = client.get(f"{BASE}/sessions/computers/pc", headers=bearer(app_token))
    assert missing.status_code == 404


def test_a_runner_older_than_sleep_says_nothing_of_it(client, app_token, runner):
    poll(client, runner, status=status())
    assert computer(client, app_token)["sleep"] is None


def test_the_computer_says_whether_it_stays_awake_while_a_session_runs(client, app_token, runner):
    poll(client, runner, status=status(), awake="on")
    assert computer(client, app_token)["awake"] == "on"
    poll(client, runner, awake="off")
    assert computer(client, app_token)["awake"] == "off"
    (listed,) = get(client, app_token, "/sessions/computers")["computers"]
    assert listed["awake"] == "off"


def test_a_runner_older_than_awake_says_nothing_of_it(client, app_token, runner):
    poll(client, runner, status=status())
    assert computer(client, app_token)["awake"] is None


def test_an_odd_awake_switch_is_refused(client, runner):
    refused = client.post(
        f"{BASE}/sessions/remote/runner/poll",
        json={"machine": "mac", "computer": "on", "awake": "maybe"},
        headers=bearer(runner),
    )
    assert refused.status_code == 422


def test_a_runner_before_awake_shows_needs_update(client, app_token, runner):
    poll(client, runner, status=status(), version="1.9")
    assert "runner" in computer(client, app_token)["needs_update"]
    poll(client, runner, version=EXPECTED_RUNNER)
    assert computer(client, app_token)["needs_update"] == []


def test_a_computer_quiet_for_long_is_offline(client, app_token, uploader):
    client.put(f"{BASE}/sessions/status", json=status(), headers=bearer(uploader))
    later(client, hours=2)
    (found,) = get(client, app_token, "/sessions/computers")["computers"]
    assert found["state"] == "offline" and found["runner_online"] is False


def test_a_computer_with_a_session_open_is_running(client, app_token, uploader):
    a_session(client, uploader)
    client.put(f"{BASE}/sessions/status", json=status(), headers=bearer(uploader))
    open_session(client, uploader)
    assert computer(client, app_token)["state"] == "running"


# --- Wake -------------------------------------------------------------------------------------


def test_the_wake_devices_entry_is_matched_by_its_machine_name():
    entries = [
        WakeDevice(name="desktop", machine="studio", method="wol", mac=MAC),
        WakeDevice(name="mac", method="wol", mac=MAC),
    ]

    class App:
        class state:  # noqa: N801
            wakers = build_wakers(entries)

    assert wakeable(App) == frozenset({"studio", "mac"})


def test_a_computer_set_up_for_waking_is_woken_and_says_it_answered(
    client, app_token, runner, monkeypatch
):
    waker = FakeWaker("awake")
    monkeypatch.setattr(client.app.state, "wakers", FakeWakers(mac=waker))
    poll(client, runner, status=status())
    assert computer(client, app_token)["wake"] is True
    woken = wake(client, app_token, minutes=5)
    assert woken.status_code == 200, woken.text
    assert woken.json() == {"machine": "mac", "outcome": "awake", "minutes": 5}
    assert waker.asked == [5]
    assert wake(client, app_token).json()["minutes"] == DEFAULT_MINUTES


def test_waking_says_when_it_could_not(client, app_token, monkeypatch):
    silent = FakeWaker("silent")
    broken = FakeWaker(error=WakeError("The wake packet could not be sent: OSError."))
    monkeypatch.setattr(client.app.state, "wakers", FakeWakers(mac=silent, pc=broken))
    assert wake(client, app_token).json()["outcome"] == "silent"
    assert code_of(wake(client, app_token, "pc"), 502) == "wake_failed"
    assert code_of(wake(client, app_token, "studio"), 409) == "no_wake"
    bad = wake(client, app_token, minutes=0)
    assert bad.status_code == 422 and bad.json()["field"] == "minutes"


def test_no_wake_devices_wakes_nothing(client, app_token):
    assert code_of(wake(client, app_token), 409) == "no_wake"


def test_only_an_app_wakes(client, runner, monkeypatch):
    monkeypatch.setattr(client.app.state, "wakers", FakeWakers(mac=FakeWaker()))
    assert wake(client, runner).status_code == 403


# --- Sleep ------------------------------------------------------------------------------------


def test_sleep_goes_only_to_a_runner_that_allows_it(client, app_token, runner):
    assert code_of(sleep(client, app_token, "pc"), 409) == "no_runner"
    poll(client, runner)
    assert code_of(sleep(client, app_token), 409) == "sleep_unsupported"
    poll(client, runner, sleep="off")
    assert code_of(sleep(client, app_token), 409) == "sleep_off"
    poll(client, runner, sleep="on")
    later(client, minutes=5)
    assert code_of(sleep(client, app_token), 409) == "runner_offline"


def test_only_a_trusted_app_puts_a_computer_to_sleep(client, runner):
    poll(client, runner, sleep="on")
    web, untrusted = web_and_untrusted(client)
    assert code_of(sleep(client, web), 403) == "no_passkey"
    assert code_of(sleep(client, untrusted), 403) == "untrusted_pairing"
    assert sleep(client, runner).status_code == 403


def test_a_sleep_request_rides_the_poll_and_the_computer_reads_asleep(client, app_token, runner):
    poll(client, runner, status=status(), sleep="on")
    assert "sleep" not in poll(client, runner, sleep="on")
    queued = sleep(client, app_token)
    assert queued.status_code == 201, queued.text
    request = queued.json()["sleep"]
    assert request["state"] == "queued" and request["confirmed"] is False
    # The sessions' own switches are off: sleep needs only the computer's own.
    found = poll(client, runner, sleep="on")
    assert found["sleep"] == {"id": request["id"], "confirmed": False}
    assert found["commands"] == []
    done = answer(client, runner, request["id"], "sleeping")
    assert done.status_code == 200 and done.json()["sleep"]["state"] == "sleeping"
    last = get(client, app_token, "/sessions/computers/mac/sleep")["sleep"]
    assert last["id"] == request["id"] and last["ended_at"]
    assert "sleep" not in poll(client, runner, sleep="on")
    assert computer(client, app_token)["state"] == "asleep"
    # Awake again: its runner asks once the grace has passed.
    later(client, minutes=2)
    poll(client, runner, sleep="on")
    assert computer(client, app_token)["state"] == "online"


def test_a_session_that_runs_needs_the_users_confirmation(client, app_token, uploader, runner):
    a_session(client, uploader)
    poll(client, runner, sleep="on")
    open_session(client, uploader)
    assert code_of(sleep(client, app_token), 409) == "session_running"
    confirmed = sleep(client, app_token, confirmed=True).json()["sleep"]
    assert poll(client, runner, sleep="on")["sleep"]["confirmed"] is True
    refused = answer(client, runner, confirmed["id"], "refused", detail="A session runs here.")
    assert refused.json()["sleep"]["detail"] == "A session runs here."
    assert code_of(answer(client, runner, confirmed["id"], "sleeping"), 409) == "not_queued"


def test_a_request_its_runner_never_took_expires(client, app_token, runner):
    poll(client, runner, sleep="on")
    request = sleep(client, app_token).json()["sleep"]
    later(client, minutes=2)
    found = get(client, app_token, "/sessions/computers/mac/sleep")["sleep"]
    assert found["id"] == request["id"] and found["state"] == "expired"
    assert "sleep" not in poll(client, runner, sleep="on")


def test_a_runner_that_turned_sleep_off_refuses_what_waits(client, app_token, runner):
    poll(client, runner, sleep="on")
    request = sleep(client, app_token).json()["sleep"]
    assert "sleep" not in poll(client, runner, sleep="off")
    found = get(client, app_token, "/sessions/computers/mac/sleep")["sleep"]
    assert found["id"] == request["id"] and found["state"] == "refused"
    assert "sleep allow" in found["detail"]


def test_a_failed_sleep_command_follows_sleeping(client, app_token, runner):
    poll(client, runner, sleep="on")
    request = sleep(client, app_token).json()["sleep"]
    answer(client, runner, request["id"], "sleeping")
    failed = answer(client, runner, request["id"], "failed", detail="exit 1")
    assert failed.json()["sleep"]["state"] == "failed"
    bad = answer(client, runner, request["id"], "asleep")
    assert bad.status_code == 422 and bad.json()["field"] == "result"


def test_another_computers_runner_cannot_answer(client, app_token, runner):
    poll(client, runner, sleep="on")
    request = sleep(client, app_token).json()["sleep"]
    other = pair(client, "runner", "pc")
    assert answer(client, other, request["id"], "sleeping", machine="pc").status_code == 404
    assert answer(client, other, request["id"], "sleeping").status_code == 422


def test_the_app_waits_for_the_runners_answer(client, app_token, runner):
    poll(client, runner, sleep="on")
    request = sleep(client, app_token).json()["sleep"]
    answer(client, runner, request["id"], "sleeping")
    found = client.post(
        f"{BASE}/sessions/computers/mac/sleep", json={"wait": 26}, headers=bearer(app_token)
    )
    assert found.status_code == 422 and found.json()["field"] == "wait"
