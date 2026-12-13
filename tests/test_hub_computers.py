"""Each computer's battery, CPU, memory, disk and uptime (hub_computers.py,
docs/hub-api.md §8.9): reported by an uploader or a runner, kept per computer, read by the
app, and pushed when the disk is almost full or the battery low while a session runs."""

from datetime import UTC, datetime, timedelta

import pytest

from lineup_agent.hub_computers import (
    BATTERY_LOW,
    DISK_LOW_BYTES,
    parse_status,
    warnings_of,
)
from tests.test_hub_needs_you import app_token as _app_token
from tests.test_hub_needs_you import client as _client
from tests.test_hub_needs_you import uploader as _uploader
from tests.test_hub_sessions_remote import (
    BASE,
    SID,
    FakePush,
    a_session,
    bearer,
    get,
    pair,
    poll,
)

client, app_token, uploader = _client, _app_token, _uploader

GB = 2**30


def status(**changes) -> dict:
    body = {
        "machine": "mac",
        "os": "macos",
        "observed_at": datetime.now(UTC).isoformat(),
        "battery": {"percent": 80, "charging": False, "plugged": False},
        "cpu": {"percent": 23.5, "cores": 8},
        "memory": {"total": 16 * GB, "available": 6 * GB},
        "disk": {"total": 500 * GB, "free": 200 * GB},
        "uptime_seconds": 3600,
    }
    body.update(changes)
    return body


def report(client, token, body=None, status_code=200):
    answer = client.put(f"{BASE}/sessions/status", json=body or status(), headers=bearer(token))
    assert answer.status_code == status_code, answer.text
    return answer.json()


def computers(client, token) -> list[dict]:
    return get(client, token, "/sessions/computers")["computers"]


def open_session(client, token, machine="mac") -> None:
    answer = client.put(
        f"{BASE}/sessions/open", json={"machine": machine, "open": [SID]}, headers=bearer(token)
    )
    assert answer.status_code == 200, answer.text


@pytest.fixture
def center(client, monkeypatch):
    found = FakePush()
    monkeypatch.setattr(client.app.state, "hub_push", found)
    return found


def test_the_about_route_lists_the_feature(client, app_token):
    assert "computers_status" in get(client, app_token, "/about")["features"]


def test_a_computer_that_never_reported_is_not_listed(client, app_token):
    assert computers(client, app_token) == []


def test_a_report_is_kept_and_read_back(client, app_token, uploader):
    assert report(client, uploader) == {"machine": "mac", "stored": True}
    (found,) = computers(client, app_token)
    assert found["machine"] == "mac" and found["os"] == "macos"
    assert found["battery"] == {"percent": 80, "charging": False, "plugged": False}
    assert found["cpu"] == {"percent": 23.5, "cores": 8}
    assert found["memory"] == {"total": 16 * GB, "available": 6 * GB}
    assert found["disk"] == {"total": 500 * GB, "free": 200 * GB}
    assert found["uptime_seconds"] == 3600
    assert found["warnings"] == [] and found["running"] is False
    assert found["observed_at"].endswith("Z")


def test_a_desktop_has_no_battery_and_a_probe_may_fail(client, app_token, uploader):
    report(client, uploader, status(battery=None, cpu=None, memory=None, uptime_seconds=None))
    (found,) = computers(client, app_token)
    assert found["battery"] is None and found["cpu"] is None and found["memory"] is None
    assert found["uptime_seconds"] is None and found["disk"]["free"] == 200 * GB


def test_a_newer_report_replaces_and_an_older_one_does_not(client, app_token, uploader):
    now = datetime.now(UTC)
    report(client, uploader, status(observed_at=now.isoformat(), uptime_seconds=100))
    answer = report(
        client,
        uploader,
        status(observed_at=(now - timedelta(minutes=5)).isoformat(), uptime_seconds=50),
    )
    assert answer["stored"] is False
    assert computers(client, app_token)[0]["uptime_seconds"] == 100
    report(client, uploader, status(observed_at=(now + timedelta(minutes=5)).isoformat()))
    assert computers(client, app_token)[0]["uptime_seconds"] == 3600


def test_an_unknown_os_and_unknown_fields_are_taken(client, app_token, uploader):
    report(client, uploader, status(os="haiku", battery_health="good"))
    assert computers(client, app_token)[0]["os"] == "other"


@pytest.mark.parametrize(
    ("changes", "field"),
    [
        ({"battery": {"percent": 101}}, "battery.percent"),
        ({"battery": {"percent": "full"}}, "battery.percent"),
        ({"battery": {"percent": 5, "charging": "yes"}}, "battery.charging"),
        ({"battery": "low"}, "battery"),
        ({"cpu": {"percent": 140}}, "cpu.percent"),
        ({"memory": {"total": 0, "available": 0}}, "memory.total"),
        ({"memory": {"total": 8 * GB}}, "memory.available"),
        ({"disk": {"total": -1, "free": 0}}, "disk.total"),
        ({"uptime_seconds": -3}, "uptime_seconds"),
        ({"uptime_seconds": True}, "uptime_seconds"),
    ],
)
def test_a_malformed_figure_is_refused(client, uploader, changes, field):
    answer = client.put(f"{BASE}/sessions/status", json=status(**changes), headers=bearer(uploader))
    assert answer.status_code == 422 and answer.json()["field"] == field


def test_only_the_computers_own_uploader_reports(client, app_token, uploader):
    other = client.put(
        f"{BASE}/sessions/status", json=status(machine="pc"), headers=bearer(uploader)
    )
    assert other.status_code == 422
    app = client.put(f"{BASE}/sessions/status", json=status(), headers=bearer(app_token))
    assert app.status_code == 403
    assert client.get(f"{BASE}/sessions/computers", headers=bearer(uploader)).status_code == 403


def test_a_future_or_unreadable_instant_is_now():
    now = datetime(2026, 12, 13, 10, 0, tzinfo=UTC)
    future = parse_status({"observed_at": "2099-01-01T00:00:00Z"}, now)
    assert future["observed_at"] == now
    assert parse_status({"observed_at": "yesterday"}, now)["observed_at"] == now
    assert parse_status({}, now)["battery"] is None


# --- The warnings --------------------------------------------------------------------------


def test_the_thresholds_start_and_end_apart():
    full = {"disk": {"total": 100 * GB, "free": 4 * GB}}
    assert warnings_of(full) == ["disk_low"]
    roomy = {"disk": {"total": 100 * GB, "free": 6 * GB}}
    assert warnings_of(roomy) == []
    assert warnings_of(roomy, {"disk_low"}) == ["disk_low"], "6 % is not enough to end it"
    assert warnings_of({"disk": {"total": 100 * GB, "free": 9 * GB}}, {"disk_low"}) == []
    assert warnings_of({"disk": {"total": 10 * GB, "free": DISK_LOW_BYTES - 1}}) == ["disk_low"]
    low = {"battery": {"percent": BATTERY_LOW, "charging": False, "plugged": False}}
    assert warnings_of(low) == ["battery_low"]
    assert warnings_of({"battery": {**low["battery"], "plugged": True}}) == []
    higher = {"battery": {"percent": 20, "charging": False, "plugged": False}}
    assert warnings_of(higher) == []
    assert warnings_of(higher, {"battery_low"}) == ["battery_low"]
    assert warnings_of({"battery": None, "disk": None}) == []


def test_the_app_sees_the_warnings_of_each_computer(client, app_token, uploader):
    report(client, uploader, status(disk={"total": 500 * GB, "free": 10 * GB}))
    assert computers(client, app_token)[0]["warnings"] == ["disk_low"]


def test_a_full_disk_with_a_session_open_pushes_once(client, app_token, uploader, center):
    a_session(client, uploader)
    open_session(client, uploader)
    low = status(disk={"total": 500 * GB, "free": 10 * GB})
    report(client, uploader, low)
    (event,) = center.events
    assert event.kind == "session.prompt" and event.category == "session_prompt"
    assert event.machine == "mac" and event.url == "hub://sessions"
    assert "mac" in event.title and "10.0 GB" in event.body and "500 GB" in event.body
    assert event.occurrence.startswith("disk_low:")
    report(client, uploader, {**low, "observed_at": datetime.now(UTC).isoformat()})
    assert len(center.events) == 1, "the same warning pushes nothing more"
    # Back above the second threshold, then low again: a new warning.
    report(client, uploader, status(observed_at=datetime.now(UTC).isoformat()))
    report(
        client,
        uploader,
        status(
            observed_at=(datetime.now(UTC) + timedelta(seconds=30)).isoformat(),
            disk={"total": 500 * GB, "free": 5 * GB},
        ),
    )
    assert len(center.events) == 2


def test_no_push_while_no_session_runs_until_one_does(client, app_token, uploader, center):
    low = status(battery={"percent": 9, "charging": False, "plugged": False})
    report(client, uploader, low)
    assert center.events == []
    a_session(client, uploader)
    open_session(client, uploader)
    report(client, uploader, {**low, "observed_at": datetime.now(UTC).isoformat()})
    (event,) = center.events
    assert event.occurrence.startswith("battery_low:") and "9%" in event.body
    assert computers(client, app_token)[0]["running"] is True


def test_a_plugged_in_battery_never_warns(client, uploader, center):
    a_session(client, uploader)
    open_session(client, uploader)
    report(client, uploader, status(battery={"percent": 4, "charging": True, "plugged": True}))
    assert center.events == []


def test_both_warnings_push_apart(client, uploader, center):
    a_session(client, uploader)
    open_session(client, uploader)
    report(
        client,
        uploader,
        status(
            battery={"percent": 9, "charging": False, "plugged": False},
            disk={"total": 500 * GB, "free": GB},
        ),
    )
    assert sorted(e.occurrence.split(":")[0] for e in center.events) == [
        "battery_low",
        "disk_low",
    ]


def test_a_muted_computer_is_left_to_the_push_rules(client, uploader):
    """The event names its computer, which is what the user's mutes read."""
    from lineup_agent.hub_computers import alert_event

    event = alert_event(
        "mac", "disk_low", {"disk": {"total": 100 * GB, "free": GB}}, "2026-12-13T10:00:00Z"
    )
    assert event.machine == "mac" and event.category == "session_prompt"


# --- A runner's poll -----------------------------------------------------------------------


def test_a_runners_poll_carries_the_status(client, app_token):
    runner = pair(client, "runner", "mac")
    poll(client, runner, status=status())
    (found,) = computers(client, app_token)
    assert found["machine"] == "mac" and found["cpu"]["cores"] == 8


def test_a_bad_status_never_fails_a_poll(client, app_token):
    runner = pair(client, "runner", "mac")
    poll(client, runner, status={"disk": {"total": "lots"}})
    poll(client, runner, status="nothing")
    assert computers(client, app_token) == []
