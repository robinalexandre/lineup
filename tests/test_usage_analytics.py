"""Local usage analytics (docs/usage-analytics.md): names, counts and durations only, kept
on this server."""

from __future__ import annotations

import logging
import stat
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from lineup_agent import main
from lineup_agent.config import get_settings
from lineup_agent.usage_analytics import (
    COMMON_FIELDS,
    EXTRA_FIELDS,
    KINDS,
    MAX_BATCH,
    UsageError,
    UsageStore,
    validate_batch,
    validate_event,
)
from tests.test_hub_guides import AGENT_TOKEN, BASE, _pair, assert_error

NOW = datetime(2026, 12, 13, 12, 0, tzinfo=UTC)


def stamp(minutes: float = 0) -> str:
    return (NOW - timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%SZ")


def screen(name: str = "sessions", minutes: float = 0, **more) -> dict:
    return {"kind": "screen_opened", "name": name, "at": stamp(minutes), **more}


def add(store: UsageStore, events: list[dict], device: str = "dev1") -> int:
    return store.add(device, [validate_event(e, NOW) for e in events], NOW)


@pytest.fixture
def store(tmp_path):
    held = UsageStore(tmp_path / "usage.sqlite")
    yield held
    held.close()


# --- the allow-list: no content, ever -------------------------------------------------

FREE_TEXT_FIELDS = (
    "text",
    "message",
    "body",
    "subject",
    "title",
    "label",
    "query",
    "transcript",
    "prompt",
    "url",
    "email",
    "repo",
    "branch",
    "pr_title",
    "detail",
    "error",
    "comment",
    "note",
    "path",
)


@pytest.mark.parametrize("kind", KINDS)
@pytest.mark.parametrize("field", FREE_TEXT_FIELDS)
def test_a_free_text_field_is_refused_whatever_the_kind(kind, field):
    event = {"kind": kind, "name": "sessions", "at": stamp(), field: "Lunch with Sam at noon"}
    if kind == "slow_load":
        event["ms"] = 2000
    if kind == "notification_opened":
        event["target"] = "sessions"
    with pytest.raises(UsageError) as refused:
        validate_event(event, NOW)
    assert refused.value.field == field


@pytest.mark.parametrize(
    "text",
    (
        "Lunch with Sam at noon",
        "Re: your invoice",
        "sam@example.com",
        "https://example.com/pull/12",
        "Sessions",
        "sessions list",
        "sessions/abc123",
        "1sessions",
        "séances",
        "会话",
        "fix: crash on start",
        "a" * 41,
        "",
        None,
        12,
        ["sessions"],
        {"name": "sessions"},
    ),
)
def test_a_name_is_a_short_slug_never_a_phrase(text):
    for kind, extra in (
        ("screen_opened", {}),
        ("action_used", {}),
        ("slow_load", {"ms": 1800}),
        ("notification_opened", {"target": "sessions"}),
    ):
        with pytest.raises(UsageError):
            validate_event({"kind": kind, "name": text, "at": stamp(), **extra}, NOW)
    with pytest.raises(UsageError):
        validate_event(
            {
                "kind": "notification_opened",
                "name": "session.prompt",
                "at": stamp(),
                "target": text,
            },
            NOW,
        )


def test_the_event_the_list_accepts_is_names_and_numbers_only():
    event = validate_event(
        {
            "kind": "slow_load",
            "name": "api.reminders",
            "at": stamp(),
            "ms": 2300,
            "id": "a1b2c3d4-e5",
        },
        NOW,
    )
    assert set(event) == {"kind", "name", "at", "id", "ms", "target"}
    assert event["name"] == "api.reminders" and event["ms"] == 2300
    assert isinstance(event["at"], int)


@pytest.mark.parametrize(
    "event",
    (
        {"kind": "typed_text", "name": "sessions", "at": "2026-12-13T11:00:00Z"},
        {"kind": "screen_opened", "name": "sessions", "at": "yesterday"},
        {"kind": "screen_opened", "name": "sessions", "at": "2026-12-13T11:00:00"},
        {"kind": "screen_opened", "name": "sessions", "at": "2027-01-20T11:00:00Z"},
        {"kind": "screen_opened", "name": "sessions", "at": "2026-12-13T11:00:00Z", "ms": 5},
        {"kind": "screen_opened", "name": "sessions", "at": "2026-12-13T11:00:00Z", "id": "x y"},
        {"kind": "slow_load", "name": "api.x", "at": "2026-12-13T11:00:00Z"},
        {"kind": "slow_load", "name": "api.x", "at": "2026-12-13T11:00:00Z", "ms": "slow"},
        {"kind": "slow_load", "name": "api.x", "at": "2026-12-13T11:00:00Z", "ms": True},
        {"kind": "slow_load", "name": "api.x", "at": "2026-12-13T11:00:00Z", "ms": -1},
        {"kind": "slow_load", "name": "api.x", "at": "2026-12-13T11:00:00Z", "ms": 600_001},
        {"kind": "notification_opened", "name": "session.prompt", "at": "2026-12-13T11:00:00Z"},
        "screen_opened",
        None,
    ),
)
def test_anything_outside_the_shape_is_refused(event):
    with pytest.raises(UsageError):
        validate_event(event, NOW)


def test_a_batch_is_one_to_a_hundred_events_in_one_object():
    one = screen()
    assert len(validate_batch({"events": [one] * MAX_BATCH}, NOW)) == MAX_BATCH
    for body in ({}, {"events": []}, {"events": [one] * (MAX_BATCH + 1)}, {"events": one}, []):
        with pytest.raises(UsageError):
            validate_batch(body, NOW)
    with pytest.raises(UsageError):
        validate_batch({"events": [one], "device_name": "Sam's iPhone"}, NOW)


def test_the_kept_columns_are_the_fixed_list_and_no_text_column_exists(store):
    columns = {row[1]: row[2] for row in store._db.execute("PRAGMA table_info(events)")}
    assert columns == {
        "device": "TEXT",
        "event_id": "TEXT",
        "kind": "TEXT",
        "name": "TEXT",
        "at": "INTEGER",
        "ms": "INTEGER",
        "target": "TEXT",
    }
    fields = {f for kind in KINDS for f in (*COMMON_FIELDS, *EXTRA_FIELDS[kind])}
    assert fields == {"kind", "name", "at", "id", "ms", "target"}


def test_what_is_stored_never_holds_more_than_a_slug(store):
    add(
        store,
        [
            screen("sessions"),
            {"kind": "action_used", "name": "mark_done", "at": stamp()},
            {"kind": "slow_load", "name": "api.sessions", "at": stamp(), "ms": 4000},
            {
                "kind": "notification_opened",
                "name": "session.prompt",
                "at": stamp(),
                "target": "sessions",
            },
        ],
    )
    rows = store._db.execute("SELECT kind, name, ms, target FROM events").fetchall()
    assert len(rows) == 4
    for kind, name, ms, target in rows:
        assert kind in KINDS and name.isascii() and name == name.lower() and " " not in name
        assert ms is None or isinstance(ms, int)
        assert target is None or " " not in target


# --- the store ---------------------------------------------------------------------------


def test_the_file_is_private(tmp_path):
    held = UsageStore(tmp_path / "usage.sqlite")
    assert stat.S_IMODE((tmp_path / "usage.sqlite").stat().st_mode) == 0o600
    held.close()


def test_an_event_sent_again_with_its_id_is_kept_once(store):
    event = screen(id="same-event-1")
    assert add(store, [event]) == 1
    assert add(store, [event]) == 0
    assert store.status()["events"] == 1
    assert add(store, [event], device="dev2") == 1


def test_events_older_than_the_retention_are_not_kept_and_old_ones_are_purged(store):
    assert store.retention_days == 90
    assert add(store, [screen(minutes=91 * 24 * 60)]) == 0
    add(store, [screen(minutes=80 * 24 * 60), screen()])
    store.set_retention(30)
    assert store.retention_days == 30
    assert store.status()["events"] == 1
    assert store.purge(NOW + timedelta(days=31)) == 1
    assert store.status()["events"] == 0


def test_the_retention_default_is_the_setting_until_the_user_chooses(tmp_path):
    held = UsageStore(tmp_path / "usage.sqlite", default_retention=180)
    assert held.retention_days == 180
    held.set_retention(7)
    held.close()
    again = UsageStore(tmp_path / "usage.sqlite", default_retention=180)
    assert again.retention_days == 7
    again.close()


def test_clear_drops_everything(store):
    add(store, [screen(), screen("reminders")])
    assert store.clear() == 2
    assert store.status() == {"events": 0, "since": None}


def test_the_summary_ranks_screens_and_actions_and_times_slow_loads(store):
    add(
        store,
        [screen("sessions", m) for m in range(5)]
        + [screen("reminders", m) for m in range(2)]
        + [screen("meals")]
        + [{"kind": "action_used", "name": "mark_done", "at": stamp(m)} for m in range(3)]
        + [{"kind": "action_used", "name": "snooze", "at": stamp()}]
        + [
            {"kind": "slow_load", "name": "api.sessions", "at": stamp(m), "ms": ms}
            for m, ms in enumerate((2000, 3000, 9000, 4000, 2500))
        ]
        + [{"kind": "slow_load", "name": "api.meals", "at": stamp(), "ms": 1600}],
    )
    summary = store.summary(30, NOW)
    assert summary["events"] == 5 + 2 + 1 + 3 + 1 + 5 + 1
    assert [r["name"] for r in summary["screens"]["most"]] == ["sessions", "reminders", "meals"]
    assert summary["screens"]["most"][0] == {"name": "sessions", "count": 5}
    assert [r["name"] for r in summary["screens"]["least"]] == ["meals", "reminders", "sessions"]
    assert summary["actions"]["most"][0] == {"name": "mark_done", "count": 3}
    slow = summary["slow"]
    assert [r["name"] for r in slow] == ["api.sessions", "api.meals"]
    assert slow[0]["count"] == 5 and slow[0]["max_ms"] == 9000 and slow[0]["median_ms"] == 3000
    assert summary["first_event_at"] is not None


def test_the_summary_window_leaves_older_events_out(store):
    add(store, [screen("old", 20 * 24 * 60), screen("new", 60)])
    names = [r["name"] for r in store.summary(7, NOW)["screens"]["most"]]
    assert names == ["new"]
    assert {r["name"] for r in store.summary(30, NOW)["screens"]["most"]} == {"old", "new"}


def test_a_notification_is_followed_when_its_screen_opens_soon_after_on_the_same_device(store):
    tap = {"kind": "notification_opened", "name": "session.prompt", "target": "sessions"}
    add(store, [{**tap, "at": stamp(60)}, screen("sessions", 59.8)])
    add(store, [{**tap, "at": stamp(50)}, screen("sessions", 40)])
    add(store, [{**tap, "at": stamp(30)}], device="dev2")
    add(store, [screen("sessions", 29.9)], device="dev3")
    assert store.summary(7, NOW)["notifications"] == [
        {"name": "session.prompt", "opened": 3, "followed": 1}
    ]


# --- the hub ----------------------------------------------------------------------------


@pytest.fixture
def env(monkeypatch, tmp_path):
    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN", "NOTES_REPO"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", AGENT_TOKEN)
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("HUB_ENABLED", "true")
    monkeypatch.setenv("HUB_DIR", str(tmp_path / "hub"))
    monkeypatch.delenv("USAGE_ANALYTICS_ENABLED", raising=False)
    get_settings.cache_clear()
    yield tmp_path
    get_settings.cache_clear()


@pytest.fixture
def app(env):
    with TestClient(main.app) as client:
        client.headers["Authorization"] = f"Bearer {_pair(client)}"
        yield client


def now_event(name: str = "sessions", **more) -> dict:
    moment = datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {"kind": "screen_opened", "name": name, "at": moment, **more}


def test_events_go_through_the_hub_and_the_summary_reads_them(app, caplog):
    caplog.set_level(logging.DEBUG)
    body = {
        "events": [
            now_event("sessions", id="evt-0000001"),
            now_event("sessions"),
            now_event("reminders"),
            {**now_event("mark_done"), "kind": "action_used"},
        ]
    }
    for expected in (4, 3):
        answer = app.post(f"{BASE}/usage/events", json=body)
        assert answer.status_code == 200, answer.text
        assert answer.json() == {"stored": expected}
    summary = app.get(f"{BASE}/usage/summary?days=7").json()
    assert summary["days"] == 7 and summary["first_event_at"].endswith("Z")
    assert summary["screens"]["most"][0]["name"] == "sessions"
    assert summary["actions"]["most"] == [{"name": "mark_done", "count": 2}]
    assert "mark_done" not in caplog.text and "reminders" not in caplog.text
    settings = app.get(f"{BASE}/usage/settings").json()
    assert settings["retention_days"] == 90 and settings["retention_options"] == [
        7,
        30,
        90,
        180,
        365,
    ]
    assert settings["events"] == 7 and settings["max_batch"] == 100


def test_a_text_field_is_refused_with_its_name_and_nothing_is_kept(app):
    sent = {"events": [now_event(), now_event("meals", message="Lunch with Sam")]}
    assert_error(app.post(f"{BASE}/usage/events", json=sent), 422, "invalid", "message")
    assert app.get(f"{BASE}/usage/settings").json()["events"] == 0
    assert_error(
        app.post(f"{BASE}/usage/events", json={"events": [now_event("Lunch with Sam")]}),
        422,
        "invalid",
        "name",
    )
    assert_error(app.post(f"{BASE}/usage/events", json={}), 422, "invalid", "events")


def test_the_retention_is_chosen_from_the_list_and_the_summary_window_too(app):
    changed = app.put(f"{BASE}/usage/settings", json={"retention_days": 30})
    assert changed.status_code == 200 and changed.json()["retention_days"] == 30
    assert app.get(f"{BASE}/usage/settings").json()["retention_days"] == 30
    for days in (0, 45, "30", True, None):
        assert_error(
            app.put(f"{BASE}/usage/settings", json={"retention_days": days}),
            422,
            "invalid",
            "retention_days",
        )
    assert_error(app.get(f"{BASE}/usage/summary?days=5"), 422, "invalid", "days")


def test_delete_forgets_every_event(app):
    app.post(f"{BASE}/usage/events", json={"events": [now_event()]})
    assert app.delete(f"{BASE}/usage").status_code == 204
    assert app.get(f"{BASE}/usage/settings").json()["events"] == 0


def test_the_routes_need_a_paired_app(env):
    with TestClient(main.app) as client:
        for method, path in (
            ("get", "/usage/settings"),
            ("put", "/usage/settings"),
            ("post", "/usage/events"),
            ("get", "/usage/summary"),
            ("delete", "/usage"),
        ):
            assert getattr(client, method)(f"{BASE}{path}").status_code == 401


def test_the_feature_is_listed_and_the_switch_off_drops_what_was_kept(app, env):
    assert "usage_analytics" in app.get(f"{BASE}/about").json()["features"]
    app.post(f"{BASE}/usage/events", json={"events": [now_event()]})
    held = app.put(f"{BASE}/features/usage_analytics", json={"on": False})
    assert held.status_code == 200, held.text
    assert "usage_analytics" not in app.get(f"{BASE}/about").json()["features"]
    assert_error(app.get(f"{BASE}/usage/settings"), 404, "not_found")
    assert_error(app.post(f"{BASE}/usage/events", json={"events": [now_event()]}), 404, "not_found")
    again = app.put(f"{BASE}/features/usage_analytics", json={"on": True})
    assert again.status_code == 200, again.text
    assert app.get(f"{BASE}/usage/settings").json()["events"] == 0


def test_off_in_the_environment_lists_nothing_answers_404_and_drops_the_file(app, env, monkeypatch):
    app.post(f"{BASE}/usage/events", json={"events": [now_event()]})
    assert (env / "hub" / "usage.sqlite").exists()
    monkeypatch.setenv("USAGE_ANALYTICS_ENABLED", "false")
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        client.headers["Authorization"] = f"Bearer {_pair(client)}"
        assert "usage_analytics" not in client.get(f"{BASE}/about").json()["features"]
        assert_error(client.get(f"{BASE}/usage/summary"), 404, "not_found")
    assert not (env / "hub" / "usage.sqlite").exists()
