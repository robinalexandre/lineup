"""The live state of terminal sessions (hub_session_live.py, docs/hub-api.md §8.7): what the
hooks report, kept per session, shown on the summaries, listed in "Needs you" as rows the app
cannot answer, and pushed once a wait lasted."""

import time
from datetime import UTC, datetime, timedelta
from types import SimpleNamespace

import pytest

from lineup_agent.config import get_settings
from lineup_agent.hub_session_live import precise, wait_item
from lineup_agent.hub_store import iso
from tests.test_hub_needs_you import app_token as _app_token
from tests.test_hub_needs_you import client as _client
from tests.test_hub_needs_you import seen, today
from tests.test_hub_needs_you import uploader as _uploader
from tests.test_hub_sessions_remote import (
    BASE,
    SID,
    FakePush,
    FakeRule,
    a_session,
    bearer,
    get,
    later,
    pair,
    pushed,
)

client, app_token, uploader = _client, _app_token, _uploader
OTHER = "3f2a9c1e-0000-4000-8000-000000000002"


def stamp(seconds: float = 0.0) -> str:
    return precise(datetime.now(UTC) + timedelta(seconds=seconds))


def live(client, token, *events, machine="mac", status=200) -> dict:
    body = {"machine": machine, "events": [{"at": stamp(), **event} for event in events]}
    answer = client.post(f"{BASE}/sessions/live", json=body, headers=bearer(token))
    assert answer.status_code == status, answer.text
    return answer.json()


def state_of(client, token, session_id=SID) -> dict | None:
    return get(client, token, f"/sessions/{session_id}")["session"]["live"]


def terminal_rows(body: dict) -> list[dict]:
    return [item for item in body["attention"] if item["kind"] == "terminal"]


def needs_you_with_live(client, token) -> dict:
    return get(client, token, "/overview", needs_you="1", live="1")


def test_the_about_route_lists_the_live_state(client, app_token):
    assert "sessions_live_state" in get(client, app_token, "/about")["features"]


def test_a_terminal_session_shows_what_its_hooks_say(client, app_token, uploader):
    a_session(client, uploader)
    assert state_of(client, app_token) is None
    live(client, uploader, {"session_id": SID, "state": "working"})
    working = state_of(client, app_token)
    assert working["state"] == "working" and working["reason"] is None
    live(
        client,
        uploader,
        {"session_id": SID, "state": "needs_you", "reason": "permission", "tool": "Bash"},
    )
    waiting = state_of(client, app_token)
    assert (waiting["state"], waiting["reason"], waiting["tool"]) == (
        "needs_you",
        "permission",
        "Bash",
    )
    live(client, uploader, {"session_id": SID, "state": "done"})
    assert state_of(client, app_token)["state"] == "done"
    (listed,) = get(client, app_token, "/sessions")["sessions"]
    assert listed["live"]["state"] == "done"
    # The session ended (or the user interrupted it): nothing runs, nothing is asked.
    live(client, uploader, {"session_id": SID, "state": "idle"})
    assert state_of(client, app_token) is None


def test_an_older_event_never_replaces_a_newer_one(client, app_token, uploader):
    a_session(client, uploader)
    newer = {"session_id": SID, "state": "needs_you", "reason": "question", "at": stamp()}
    older = {"session_id": SID, "state": "working", "at": stamp(-2)}
    live(client, uploader, newer)
    assert live(client, uploader, older)["changed"] == 0
    assert state_of(client, app_token)["state"] == "needs_you"
    # Both in one batch, out of order: the latest wins.
    live(client, uploader, {**newer, "state": "done", "at": stamp(1)}, {**older, "at": stamp()})
    assert state_of(client, app_token)["state"] == "done"


def test_working_lapses_without_a_heartbeat_and_a_wait_holds(client, app_token, uploader):
    a_session(client, uploader)
    live(client, uploader, {"session_id": SID, "state": "working"})
    later(client, minutes=9)
    assert state_of(client, app_token)["state"] == "working"
    later(client, minutes=11)
    assert state_of(client, app_token) is None
    later(client)
    live(client, uploader, {"session_id": SID, "state": "needs_you", "reason": "auth"})
    later(client, hours=11)
    assert state_of(client, app_token)["reason"] == "auth"
    later(client, hours=13)
    assert state_of(client, app_token) is None


def test_a_heartbeat_moves_the_time_not_the_start(client, app_token, uploader):
    a_session(client, uploader)
    first = live(client, uploader, {"session_id": SID, "state": "working", "at": stamp(-60)})
    again = live(client, uploader, {"session_id": SID, "state": "working"})
    assert (first["changed"], again["changed"]) == (1, 0)
    shown = state_of(client, app_token)
    assert shown["since"] < shown["at"]


def test_only_the_sessions_own_computer_reports_its_state(client, app_token, uploader):
    a_session(client, uploader)
    laptop = pair(client, "uploader", "laptop")
    answer = live(client, laptop, {"session_id": SID, "state": "working"}, machine="laptop")
    assert answer["changed"] == 0 and state_of(client, app_token) is None
    # And an uploader speaks for its own computer only.
    live(client, laptop, {"session_id": SID, "state": "working"}, machine="mac", status=422)


@pytest.mark.parametrize(
    ("event", "field"),
    [
        ({"session_id": "not-a-uuid", "state": "working"}, "events[0].session_id"),
        ({"session_id": SID, "state": "asleep"}, "events[0].state"),
        ({"session_id": SID, "state": "needs_you", "tool": "rm -rf /"}, "events[0].tool"),
        ({"session_id": SID, "state": "working", "at": 12}, "events[0].at"),
        ({"session_id": SID, "state": "working", "repo": ["x"]}, "events[0].repo"),
    ],
)
def test_events_are_checked(client, uploader, event, field):
    answer = client.post(
        f"{BASE}/sessions/live",
        json={"machine": "mac", "events": [{"at": stamp(), **event}]},
        headers=bearer(uploader),
    )
    assert answer.status_code == 422 and answer.json()["field"] == field


def test_too_many_or_no_events_are_refused(client, uploader):
    for events in ([], [{"session_id": SID, "state": "working", "at": stamp()}] * 21):
        answer = client.post(
            f"{BASE}/sessions/live",
            json={"machine": "mac", "events": events},
            headers=bearer(uploader),
        )
        assert answer.status_code == 422


def test_an_unknown_reason_is_still_a_wait_and_text_is_never_kept(client, app_token, uploader):
    a_session(client, uploader)
    live(
        client,
        uploader,
        {
            "session_id": SID,
            "state": "needs_you",
            "reason": "something-new",
            "message": "the prompt text",
        },
    )
    shown = state_of(client, app_token)
    assert shown == {**shown, "state": "needs_you", "reason": "input"}
    assert "the prompt text" not in str(get(client, app_token, f"/sessions/{SID}"))


def test_only_an_uploader_reports(client, app_token):
    body = {"machine": "mac", "events": [{"session_id": SID, "state": "working", "at": stamp()}]}
    answer = client.post(f"{BASE}/sessions/live", json=body, headers=bearer(app_token))
    assert answer.status_code == 403


# --- Today's "Needs you" ---------------------------------------------------------------------


def test_a_terminal_wait_is_an_informational_row_for_an_app_that_asks(client, app_token, uploader):
    a_session(client, uploader)
    live(
        client,
        uploader,
        {"session_id": SID, "state": "needs_you", "reason": "permission", "tool": "Bash"},
    )
    (row,) = terminal_rows(needs_you_with_live(client, app_token))
    assert row == {
        **row,
        "kind": "terminal",
        "id": SID,
        "reason": "permission",
        "severity": 1,
        "tone": "pending",
        "ref": "widgets · mac",
        "repo": "widgets",
        "machine": "mac",
        "needs_answer": False,
        "informational": True,
        "answer_in": "terminal",
        "session_id": SID,
        "tool": "Bash",
        "seen": False,
        "muted": False,
    }
    # An app that does not know the rows (needs_you=1 alone, or an older one) never gets them.
    assert terminal_rows(today(client, app_token)) == []
    assert terminal_rows(today(client, app_token, needs_you=False)) == []
    # Opened on one device: read on every device, as any row.
    seen(client, app_token, [row])
    (again,) = terminal_rows(needs_you_with_live(client, app_token))
    assert again["seen"] is True
    # Answered in the terminal: the row leaves.
    live(client, uploader, {"session_id": SID, "state": "working"})
    assert terminal_rows(needs_you_with_live(client, app_token)) == []


def test_a_terminal_row_is_never_counted_as_unread(client, app_token, uploader):
    a_session(client, uploader)
    live(client, uploader, {"session_id": SID, "state": "needs_you", "reason": "permission"})
    body = needs_you_with_live(client, app_token)
    assert terminal_rows(body)
    counts = body["counts"]
    assert counts["unseen"] == counts["pro_unseen"] == counts["perso_unseen"] == 0


def test_a_wait_of_a_session_not_uploaded_yet_still_shows(client, app_token, uploader):
    live(
        client,
        uploader,
        {"session_id": OTHER, "state": "needs_you", "reason": "question", "repo": "gadgets"},
    )
    (row,) = terminal_rows(needs_you_with_live(client, app_token))
    assert (row["title"], row["ref"], row["reason"]) == ("gadgets", "gadgets · mac", "question")


def test_a_muted_computer_keeps_its_row_marked(client, app_token, uploader):
    a_session(client, uploader)
    client.put(
        f"{BASE}/needs-you/settings", json={"muted_machines": ["mac"]}, headers=bearer(app_token)
    )
    live(client, uploader, {"session_id": SID, "state": "needs_you", "reason": "plan"})
    (row,) = terminal_rows(needs_you_with_live(client, app_token))
    assert row["muted"] is True


# --- Pushes ----------------------------------------------------------------------------------


def push_after(monkeypatch, seconds: str) -> None:
    monkeypatch.setenv("HUB_SESSIONS_LIVE_PUSH_SECONDS", seconds)
    get_settings.cache_clear()


@pytest.fixture
def center(client, monkeypatch):
    found = FakePush()
    monkeypatch.setattr(client.app.state, "hub_push", found)
    push_after(monkeypatch, "0.1")
    return found


def test_a_wait_that_lasts_pushes_once(client, app_token, uploader, center):
    a_session(client, uploader)
    live(
        client,
        uploader,
        {"session_id": SID, "state": "needs_you", "reason": "permission", "tool": "Bash"},
    )
    (event,) = pushed(center, 1)
    assert event.kind == "session.prompt" and event.item_id == SID
    assert event.url == f"hub://sessions/{SID}" and "mac" in event.title
    assert "Bash" in event.body and "terminal" in event.body
    assert (event.machine, event.repo) == ("mac", "widgets")
    live(client, uploader, {"session_id": SID, "state": "needs_you", "reason": "permission"})
    time.sleep(0.3)
    assert len(center.events) == 1, "a heartbeat of the same wait pushes nothing more"
    # A wait raised then ended: every device reads Today again, the notification goes.
    live(client, uploader, {"session_id": SID, "state": "working"})
    assert center.refreshed[0] == ({"sessions", "overview"}, [])
    assert center.refreshed[-1] == ({"sessions", "overview"}, [f"n_{SID}"])


def test_a_wait_answered_at_the_keyboard_never_pushes(client, app_token, uploader, center):
    a_session(client, uploader)
    live(client, uploader, {"session_id": SID, "state": "needs_you", "reason": "question"})
    live(client, uploader, {"session_id": SID, "state": "working"})
    time.sleep(0.4)
    assert center.events == []
    # Working alone refreshes the sessions, not Today.
    live(client, uploader, {"session_id": SID, "state": "done"})
    assert center.refreshed[-1] == ({"sessions"}, [])


def test_no_push_when_the_delay_is_zero(client, app_token, uploader, center, monkeypatch):
    push_after(monkeypatch, "0")
    a_session(client, uploader)
    live(client, uploader, {"session_id": SID, "state": "needs_you", "reason": "permission"})
    time.sleep(0.3)
    assert center.events == []


def test_the_wait_takes_the_space_the_rule_gives(client, app_token, uploader, center, monkeypatch):
    rule = FakeRule("perso")
    monkeypatch.setattr(client.app.state, "hub_space", rule)
    a_session(client, uploader)
    live(client, uploader, {"session_id": SID, "state": "needs_you", "reason": "permission"})
    (event,) = pushed(center, 1)
    assert event.space == "perso" and rule.items[-1][1]["repo"] == "widgets"
    broken = SimpleNamespace(state=SimpleNamespace(hub_space=FakeRule(fails=True)))
    waiting = {"machine": "mac", "reason": "plan", "tool": None, "since": stamp()}
    facts = {"title": "", "repo": "widgets", "branch": "", "machine": "mac"}
    assert wait_item(broken, SID, waiting, facts)["space"] == "pro"


def test_instants_are_shown_to_the_second(client, app_token, uploader):
    a_session(client, uploader)
    live(client, uploader, {"session_id": SID, "state": "working"})
    shown = state_of(client, app_token)
    assert shown["at"] == iso(datetime.fromisoformat(shown["at"]))
    assert shown["at"].endswith("Z") and "." not in shown["at"]
