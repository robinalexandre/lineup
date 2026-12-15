"""The pushes of sessions that end and each device's delivery rules (hub_push.py,
docs/hub-api.md §11.3): a run from the app or a terminal session that finishes, fails or is
stopped, and the per-device switches, "only when I'm away" and "not for the session I'm
looking at"."""

import asyncio
import json
import time
from datetime import UTC, datetime

import pytest
from fastapi.testclient import TestClient

from lineup_agent import hub_push, main
from lineup_agent.config import get_settings
from lineup_agent.hub_push import (
    END_KINDS,
    SESSION_ALERTS,
    Event,
    PushCenter,
    SessionAlerts,
    away_from,
    session_alerts_of,
)
from lineup_agent.hub_session_live import precise
from tests.test_hub_needs_you import app_token as _app_token
from tests.test_hub_needs_you import client as _client
from tests.test_hub_needs_you import uploader as _uploader
from tests.test_hub_push import NOW, FakeCache, FakeTransport, register
from tests.test_hub_push import store as _store
from tests.test_hub_session_live import live, state_of
from tests.test_hub_session_live import push_after as _push_after
from tests.test_hub_sessions_remote import (
    AGENT_TOKEN,
    BASE,
    SID,
    FakePush,
    a_session,
    activity,
    bearer,
    claim,
    event,
    get,
    pair,
    pushed,
    ready,
    send,
)
from tests.test_hub_sessions_remote import runner as _runner

store, client, app_token, uploader, runner = _store, _client, _app_token, _uploader, _runner
TOKEN_A, TOKEN_B = "aa" * 32, "bb" * 32


def ended(kind="session.done", **fields) -> Event:
    return Event(
        kind=kind,
        item_id=SID,
        space="perso",
        title="Claude Code on mac finished",
        body="Fix the build",
        thread="sessions",
        url=f"hub://sessions/{SID}",
        occurrence=fields.pop("occurrence", "run:rc_1"),
        repo=fields.pop("repo", "widgets"),
        machine=fields.pop("machine", "mac"),
        session_id=SID,
        **fields,
    )


def center_of(store) -> tuple[PushCenter, FakeTransport]:
    transport = FakeTransport()
    return PushCenter(store, transport, "UTC", cache=FakeCache({}), clock=lambda: NOW), transport


def alerts_sent(transport) -> list:
    return [p for p in transport.sent if "alert" in p.payload["aps"]]


def run(center: PushCenter, *events: Event) -> None:
    async def go() -> None:
        for one in events:
            center.notify(one)
        await center.flush()

    asyncio.run(go())


# --- The kinds and their words -----------------------------------------------------------


def test_each_end_has_its_state_word_first_and_its_level(store):
    center, transport = center_of(store)
    register(store, TOKEN_A)
    run(
        center,
        ended("session.done"),
        ended("session.failed", occurrence="run:rc_2"),
        ended("session.stopped", occurrence="run:rc_3"),
    )
    sent = alerts_sent(transport)
    assert [p.payload["aps"]["alert"]["title"].split(" · ")[0] for p in sent] == [
        "Done",
        "Failed",
        "Idle",
    ]
    assert [p.payload["aps"]["category"] for p in sent] == [
        "session.done",
        "session.failed",
        "session.stopped",
    ]
    assert {p.payload["aps"]["category"] for p in sent} == END_KINDS
    assert [p.payload["aps"]["interruption-level"] for p in sent] == [
        "active",
        "active",
        "passive",
    ]
    assert sent[0].payload["hub"]["url"] == f"hub://sessions/{SID}"


def test_a_turn_is_pushed_once(store):
    center, transport = center_of(store)
    register(store, TOKEN_A)
    run(center, ended(), ended())
    assert len(alerts_sent(transport)) == 1


# --- Each device's rules -----------------------------------------------------------------


def test_a_device_gets_the_kinds_its_switches_allow(store):
    center, transport = center_of(store)
    phone = register(store, TOKEN_A)
    register(store, TOKEN_B)
    center.set_session_alerts(phone, SessionAlerts(done=False, failed=True))
    run(
        center,
        ended("session.done"),
        ended("session.failed", occurrence="run:rc_2"),
        ended("session.stopped", occurrence="run:rc_3"),
    )
    by_token: dict[str, list[str]] = {}
    for push in alerts_sent(transport):
        by_token.setdefault(push.token, []).append(push.payload["aps"]["category"])
    assert by_token[TOKEN_A] == ["session.failed", "session.stopped"], "stopped follows failed"
    assert by_token[TOKEN_B] == ["session.done", "session.failed", "session.stopped"]


def test_the_needs_you_switch_holds_the_prompts_back(store):
    center, transport = center_of(store)
    phone = register(store, TOKEN_A)
    center.set_session_alerts(phone, SessionAlerts(needs_you=False))
    prompt = ended("session.prompt", occurrence="rp_1")
    run(center, prompt)
    assert alerts_sent(transport) == []


def test_only_when_away_waits_for_the_computer_to_report_its_user_away(store):
    center, transport = center_of(store)
    phone = register(store, TOKEN_A)
    center.set_session_alerts(phone, SessionAlerts(only_away=True))
    # No report: the push is not held back.
    run(center, ended(occurrence="run:rc_1"))
    assert len(alerts_sent(transport)) == 1
    center.note_presence("mac", {"idle_seconds": 4, "locked": False})
    run(center, ended(occurrence="run:rc_2"))
    assert len(alerts_sent(transport)) == 1, "the user is at the computer"
    center.note_presence("Mac", {"idle_seconds": 4, "locked": True})
    run(center, ended(occurrence="run:rc_3"))
    assert len(alerts_sent(transport)) == 2
    center.note_presence("mac", {"idle_seconds": 3600, "locked": False})
    run(center, ended(occurrence="run:rc_4"))
    assert len(alerts_sent(transport)) == 3


def test_another_computer_s_presence_does_not_count(store):
    center, transport = center_of(store)
    phone = register(store, TOKEN_A)
    center.set_session_alerts(phone, SessionAlerts(only_away=True))
    center.note_presence("laptop", {"idle_seconds": 4, "locked": False})
    run(center, ended())
    assert len(alerts_sent(transport)) == 1


def test_an_old_report_holds_nothing_back(store, monkeypatch):
    center, transport = center_of(store)
    phone = register(store, TOKEN_A)
    center.set_session_alerts(phone, SessionAlerts(only_away=True))
    center.note_presence("mac", {"idle_seconds": 1, "locked": False})
    later = time.monotonic() + hub_push.PRESENCE_TTL + 1
    monkeypatch.setattr(hub_push.time, "monotonic", lambda: later)
    run(center, ended())
    assert len(alerts_sent(transport)) == 1


def test_a_device_looking_at_the_session_gets_nothing_for_it_by_its_own_choice(store):
    center, transport = center_of(store)
    phone = register(store, TOKEN_A)
    other = register(store, TOKEN_B)
    center.set_session_alerts(other, SessionAlerts(skip_viewed=False))
    center.note_viewing(phone, SID)
    # An app shows the session: a turn that ends meanwhile sends nothing at all.
    run(center, ended())
    assert alerts_sent(transport) == []


def test_not_for_the_session_i_m_looking_at_applies_to_the_prompts_too(store):
    center, transport = center_of(store)
    phone = register(store, TOKEN_A)
    other = register(store, TOKEN_B)
    center.set_session_alerts(other, SessionAlerts(skip_viewed=False))
    center.note_viewing(phone, SID)
    run(center, ended("session.prompt", occurrence="rp_1"))
    assert [p.token for p in alerts_sent(transport)] == [TOKEN_B]


def test_a_session_left_for_half_a_minute_is_no_longer_viewed(store, monkeypatch):
    center, transport = center_of(store)
    phone = register(store, TOKEN_A)
    center.note_viewing(phone, SID)
    later = time.monotonic() + hub_push.VIEWING_WINDOW + 1
    monkeypatch.setattr(hub_push.time, "monotonic", lambda: later)
    run(center, ended())
    assert len(alerts_sent(transport)) == 1


def test_muted_repositories_and_computers_stay_silent(store):
    center, transport = center_of(store)
    register(store, TOKEN_A)
    store.set_state(hub_push.PUSH_RULES, json.dumps({"muted_repos": ["Widgets"]}))
    run(center, ended())
    assert alerts_sent(transport) == []
    store.set_state(hub_push.PUSH_RULES, json.dumps({"muted_machines": ["MAC"]}))
    run(center, ended(repo="other", occurrence="run:rc_2"))
    assert alerts_sent(transport) == []


def test_reading_a_session_clears_what_was_delivered_about_it(store):
    center, transport = center_of(store)
    phone = register(store, TOKEN_A)
    register(store, TOKEN_B)
    run(center, ended())
    (delivered,) = {p.payload["hub"]["n"] for p in alerts_sent(transport)}
    transport.sent.clear()

    async def read() -> None:
        center.read_session(phone, SID)
        center.read_session(phone, SID)
        await center.flush()

    asyncio.run(read())
    (silent,) = {
        json.dumps(p.payload, sort_keys=True)
        for p in transport.sent
        if "alert" not in p.payload["aps"] and "hub" in p.payload
    }
    assert delivered in silent and "overview" in silent
    assert store.clear_notifications([("session", SID)]) == [], "cleared once"


def test_the_rules_are_kept_per_device_and_read_leniently(store):
    center, _ = center_of(store)
    one = register(store, TOKEN_A)
    two = register(store, TOKEN_B)
    center.set_session_alerts(one, SessionAlerts(done=False, only_away=True))
    kept = center.session_alerts()
    assert kept[one] == SessionAlerts(done=False, only_away=True)
    assert two not in kept and kept.get(two, SessionAlerts()) == SessionAlerts()
    store.set_state(SESSION_ALERTS, json.dumps({one: {"done": "no", "failed": False, "x": 1}}))
    assert session_alerts_of(store.state(SESSION_ALERTS))[one] == SessionAlerts(failed=False)
    assert session_alerts_of("{broken") == {}


def test_a_report_of_presence_is_read_loosely():
    assert away_from({"idle_seconds": 30, "locked": False}) is False
    assert away_from({"idle_seconds": 301, "locked": False}) is True
    assert away_from({"locked": True}) is True
    assert away_from({"idle_seconds": 5}) is False
    assert away_from({"idle_seconds": -1, "locked": "yes"}) is None
    assert away_from({"idle_seconds": True}) is None
    assert away_from("away") is None and away_from(None) is None


# --- A run from the app ends --------------------------------------------------------------


@pytest.fixture
def center(client, monkeypatch):
    found = FakePush()
    monkeypatch.setattr(client.app.state, "hub_push", found)
    return found


def a_run(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    command = send(client, app_token).json()["command"]
    claim(client, runner, command["id"])
    return command


@pytest.mark.parametrize(
    ("name", "kind"),
    [("done", "session.done"), ("failed", "session.failed"), ("canceled", "session.stopped")],
)
def test_an_ended_run_pushes_its_outcome(client, app_token, uploader, runner, center, name, kind):
    command = a_run(client, app_token, uploader, runner)
    event(client, runner, command["id"], name, detail="exit 1" if name == "failed" else None)
    (pushed_event,) = pushed(center, 1)
    assert pushed_event.kind == kind and pushed_event.item_id == SID
    assert pushed_event.url == f"hub://sessions/{SID}" and "mac" in pushed_event.title
    assert pushed_event.occurrence == f"run:{command['id']}" and pushed_event.session_id == SID
    assert pushed_event.repo == "widgets" and pushed_event.machine == "mac"
    if name == "failed":
        assert pushed_event.body.endswith("exit 1")


def test_a_repeated_report_of_the_end_pushes_once(client, app_token, uploader, runner, center):
    command = a_run(client, app_token, uploader, runner)
    event(client, runner, command["id"], "done")
    event(client, runner, command["id"], "done")
    assert len(center.events) == 1


def test_a_turn_replaced_by_a_newer_message_does_not_push(
    client, app_token, uploader, runner, center
):
    command = a_run(client, app_token, uploader, runner)
    send(client, app_token, text="Never mind, do this instead")
    event(client, runner, command["id"], "done")
    assert center.events == []


def test_the_runner_s_presence_is_passed_on(client, app_token, uploader, runner, center):
    command = a_run(client, app_token, uploader, runner)
    event(client, runner, command["id"], "done", presence={"idle_seconds": 9, "locked": False})
    assert center.presence == ("mac", {"idle_seconds": 9, "locked": False})


def test_reading_a_session_from_an_app_is_told_to_the_push_center(
    client, app_token, uploader, runner, center
):
    a_session(client, uploader)
    get(client, app_token, f"/sessions/{SID}")
    assert center.read[1] == SID
    activity(client, app_token)
    assert center.read[1] == SID


# --- A terminal session ends --------------------------------------------------------------


@pytest.fixture
def terminal(client, monkeypatch):
    found = FakePush()
    monkeypatch.setattr(client.app.state, "hub_push", found)
    _push_after(monkeypatch, "0.1")
    return found


@pytest.mark.parametrize(
    ("state", "kind"), [("done", "session.done"), ("failed", "session.failed")]
)
def test_a_terminal_turn_that_ended_pushes_once(client, app_token, uploader, terminal, state, kind):
    a_session(client, uploader)
    live(client, uploader, {"session_id": SID, "state": "working"})
    live(client, uploader, {"session_id": SID, "state": state})
    (pushed_event,) = pushed(terminal, 1)
    assert pushed_event.kind == kind and pushed_event.item_id == SID
    assert pushed_event.url == f"hub://sessions/{SID}" and pushed_event.session_id == SID
    live(client, uploader, {"session_id": SID, "state": state})
    time.sleep(0.4)
    assert len(terminal.events) == 1, "a heartbeat of the same state pushes nothing more"


def test_a_terminal_turn_followed_by_a_new_prompt_does_not_push(
    client, app_token, uploader, terminal
):
    a_session(client, uploader)
    live(client, uploader, {"session_id": SID, "state": "done"})
    live(client, uploader, {"session_id": SID, "state": "working"})
    time.sleep(0.4)
    assert terminal.events == []
    assert state_of(client, app_token)["state"] == "working"


def test_a_terminal_session_reports_its_user_s_presence(client, uploader, terminal):
    a_session(client, uploader)
    body = {
        "machine": "mac",
        "events": [{"at": precise_now(), "session_id": SID, "state": "done"}],
        "presence": {"idle_seconds": 700, "locked": False},
    }
    answer = client.post(f"{BASE}/sessions/live", json=body, headers=bearer(uploader))
    assert answer.status_code == 200
    assert terminal.presence == ("mac", {"idle_seconds": 700, "locked": False})


def precise_now() -> str:
    return precise(datetime.now(UTC))


# --- The rules from the apps --------------------------------------------------------------


@pytest.fixture
def pushing(monkeypatch, tmp_path):
    """A hub whose pushes are on, through a relay that is never called here."""
    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN", "NOTES_REPO"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", AGENT_TOKEN)
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("HUB_ENABLED", "true")
    monkeypatch.setenv("HUB_SESSIONS", "true")
    monkeypatch.setenv("HUB_DIR", str(tmp_path / "hub"))
    monkeypatch.setenv("HUB_PUSH", "relay")
    monkeypatch.setenv("HUB_PUSH_RELAY_URL", "https://relay.example.com")
    get_settings.cache_clear()
    with TestClient(main.app) as test_client:
        yield test_client
    get_settings.cache_clear()


@pytest.fixture
def pushing_token(pushing) -> str:
    return pair(pushing, "app")


def push_device(client, token="cc" * 32):
    hub = client.app.state.hub
    code = hub.mint_code("app", None, "agent").code
    device, _ = hub.pair(code, None, "ios", None, None, "Test phone")
    hub.set_push(device.id, token, "production", {})
    return device


def test_the_hub_lists_the_rules_feature_when_pushes_are_on(pushing, pushing_token):
    assert "sessions_alerts" in get(pushing, pushing_token, "/about")["features"]


def test_the_hub_lists_no_rules_when_pushes_are_off(client, app_token):
    assert "sessions_alerts" not in get(client, app_token, "/about")["features"]


def test_the_apps_read_and_change_each_device_s_rules(pushing, pushing_token):
    client, app_token, real_center = pushing, pushing_token, pushing.app.state.hub_push
    phone = push_device(client)
    listed = get(client, app_token, "/sessions/alerts")["devices"]
    row = next(d for d in listed if d["id"] == phone.id)
    assert row["name"] == "Test phone" and row["is_me"] is False
    assert (row["needs_you"], row["done"], row["failed"]) == (True, True, True)
    assert (row["only_away"], row["skip_viewed"]) == (False, True)

    answer = client.put(
        f"{BASE}/sessions/alerts/{phone.id}",
        json={"done": False, "only_away": True},
        headers=bearer(app_token),
    )
    assert answer.status_code == 200
    assert answer.json()["device"]["done"] is False
    again = next(
        d for d in get(client, app_token, "/sessions/alerts")["devices"] if d["id"] == phone.id
    )
    assert (again["done"], again["only_away"], again["failed"]) == (False, True, True)
    assert real_center.session_alerts()[phone.id] == SessionAlerts(done=False, only_away=True)


def test_a_device_without_pushes_is_not_listed_and_has_no_rules(pushing, pushing_token):
    assert get(pushing, pushing_token, "/sessions/alerts")["devices"] == []
    answer = pushing.put(
        f"{BASE}/sessions/alerts/d_nobody", json={"done": False}, headers=bearer(pushing_token)
    )
    assert answer.status_code == 404


def test_the_rules_are_validated(pushing, pushing_token):
    phone = push_device(pushing)
    for body in ({"done": "no"}, {"loud": True}):
        answer = pushing.put(
            f"{BASE}/sessions/alerts/{phone.id}", json=body, headers=bearer(pushing_token)
        )
        assert answer.status_code == 422, body


def test_the_rules_need_a_paired_app(pushing):
    uploader_token = pair(pushing, "uploader", "mac")
    answer = pushing.get(f"{BASE}/sessions/alerts", headers=bearer(uploader_token))
    assert answer.status_code == 403


def test_the_rules_say_so_when_pushes_are_off(client, app_token):
    assert client.get(f"{BASE}/sessions/alerts", headers=bearer(app_token)).status_code == 503
