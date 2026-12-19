"""The agent's time, the sessions started from the app and the pull requests opened by sessions,
per week, computer and repository (hub_session_stats.py, docs/hub-api.md §8.27)."""

from __future__ import annotations

from datetime import UTC, datetime
from types import SimpleNamespace

from lineup_agent import hub_session_stats as stats
from tests.test_hub_sessions import (
    BASE,
    SID,
    at,
    bearer,
    get,
    prompt,
    reply,
    result,
    send,
    sid,
    tool,
)
from tests.test_hub_sessions import app_token as _app_token
from tests.test_hub_sessions import client as _client
from tests.test_hub_sessions import env as _env
from tests.test_hub_sessions import uploader as _uploader

env, client, uploader, app_token = _env, _client, _uploader, _app_token

# T0 is a Thursday: its week starts on Monday 2026-11-23.
WEEK = "2026-11-23"
NOW = datetime(2026, 12, 1, 9, 0, tzinfo=UTC)


class Rule:
    """The user's rule set: only the repository named ``secret`` is confidential."""

    def space(self, kind, item):
        return "pro" if item.get("repo") == "secret" else "perso"


def app_with(rule=None):
    return SimpleNamespace(state=SimpleNamespace(hub_space=rule))


def a_working_session(client, uploader, session_id=SID, repo="widgets", machine="mac", **fields):
    messages = [
        prompt(1, "Fix the importer", 0),
        reply(2, "On it", 1),
        tool(3, "t1", minutes=2),
        result(4, "t1", minutes=3),
        # Twenty-seven minutes of nobody working: idle, not the agent's time.
        reply(5, "Done", 30),
        prompt(6, "Thanks", 31),
    ]
    sent = send(client, uploader, messages, session_id=session_id, repo=repo, **fields)
    assert sent


def started_from_the_app(store, session_id, machine="mac", repo="widgets"):
    when = at(0)
    with store.lock, store.db:
        store.db.execute(
            "INSERT INTO remote_commands (id, machine, kind, session_id, repo, permission_mode, "
            "state, created_at, created_by, expires_at, started_at) "
            "VALUES (?, ?, 'start', ?, ?, 'default', 'done', ?, 'app', ?, ?)",
            (f"c-{session_id}", machine, session_id, repo, when, when, when),
        )


def test_the_route_is_listed_and_answers_the_apps_only(client, app_token, uploader):
    assert "sessions_stats" in get(client, app_token, "/about")["features"]
    assert client.get(f"{BASE}/sessions/stats", headers=bearer(uploader)).status_code == 403
    found = get(client, app_token, "/sessions/stats", weeks=2)
    assert found["totals"] == {"agent_seconds": 0, "sessions": 0, "prs": 0}
    assert len(found["weeks"]) == 2 and found["repos"] == [] and found["machines"] == []


def test_the_query_is_bounded(client, app_token):
    for weeks in ("0", "27", "x"):
        answer = client.get(
            f"{BASE}/sessions/stats", params={"weeks": weeks}, headers=bearer(app_token)
        )
        assert answer.status_code == 400
    answer = client.get(f"{BASE}/sessions/stats", params={"space": "x"}, headers=bearer(app_token))
    assert answer.status_code == 400


def test_agent_time_counts_the_agents_gaps_and_never_idle_time(client, uploader):
    a_working_session(client, uploader)
    store = client.app.state.hub_sessions
    found = stats.build(store, app_with(), 2, "all", now=NOW)
    # prompt to reply, reply to tool, tool to result: a minute each; the 27 minutes before
    # "Done" are idle, and "Thanks" is the user's.
    assert found["totals"]["agent_seconds"] == 180
    week = next(w for w in found["weeks"] if w["start"] == WEEK)
    assert week["agent_seconds"] == 180
    assert found["idle_gap_seconds"] == stats.IDLE_GAP
    (machine,) = found["machines"]
    assert machine["machine"] == "mac" and machine["agent_seconds"] == 180
    (repo,) = found["repos"]
    assert repo["repo"] == "widgets" and repo["agent_seconds"] == 180


def test_a_sub_agents_stream_is_not_counted_twice(client, uploader):
    a_working_session(client, uploader)
    send(
        client,
        uploader,
        [prompt(1, "side", 0), reply(2, "side", 1)],
        session_id=SID,
        stream="agent-a1",
        repo="widgets",
    )
    found = stats.build(client.app.state.hub_sessions, app_with(), 2, "all", now=NOW)
    assert found["totals"]["agent_seconds"] == 180


def test_sessions_started_from_the_app_are_counted_once_per_session(client, uploader):
    a_working_session(client, uploader)
    store = client.app.state.hub_sessions
    started_from_the_app(store, SID)
    with store.lock, store.db:
        # A start still queued never started anything.
        store.db.execute(
            "INSERT INTO remote_commands (id, machine, kind, session_id, repo, permission_mode, "
            "state, created_at, created_by, expires_at) "
            "VALUES ('q', 'mac', 'start', ?, 'widgets', 'default', 'queued', ?, 'app', ?)",
            (sid("other"), at(0), at(5)),
        )
        # A message to a session is not a start.
        store.db.execute(
            "INSERT INTO remote_commands (id, machine, kind, session_id, repo, permission_mode, "
            "state, created_at, created_by, expires_at, started_at) "
            "VALUES ('s', 'mac', 'send', ?, 'widgets', 'default', 'done', ?, 'app', ?, ?)",
            (SID, at(5), at(9), at(5)),
        )
    found = stats.build(store, app_with(), 2, "all", now=NOW)
    assert found["totals"]["sessions"] == 1
    assert found["repos"][0]["sessions"] == 1


def test_a_pull_request_counts_once_for_the_first_session_that_linked_it(client, uploader):
    link = {"repo": "acme/widgets", "number": 7, "url": "https://github.com/acme/widgets/pull/7"}
    a_working_session(client, uploader, prs=[link, {"repo": "acme/widgets", "number": 8}])
    a_working_session(client, uploader, session_id=sid("two"), prs=[link])
    found = stats.build(client.app.state.hub_sessions, app_with(), 2, "all", now=NOW)
    assert found["totals"]["prs"] == 2


def test_weeks_before_the_window_are_left_out(client, uploader):
    a_working_session(client, uploader)
    far = datetime(2027, 3, 1, tzinfo=UTC)
    found = stats.build(client.app.state.hub_sessions, app_with(), 2, "all", now=far)
    assert found["totals"] == {"agent_seconds": 0, "sessions": 0, "prs": 0}


def test_confidential_repositories_follow_the_space_asked(client, uploader):
    a_working_session(client, uploader, repo="widgets")
    a_working_session(client, uploader, session_id=sid("secret"), repo="secret")
    store = client.app.state.hub_sessions
    everything = stats.build(store, app_with(Rule()), 2, "all", now=NOW)
    assert {r["repo"]: r["space"] for r in everything["repos"]} == {
        "widgets": "perso",
        "secret": "pro",
    }
    assert everything["totals"]["agent_seconds"] == 360
    perso = stats.build(store, app_with(Rule()), 2, "perso", now=NOW)
    assert [r["repo"] for r in perso["repos"]] == ["widgets"]
    assert perso["totals"]["agent_seconds"] == 180
    assert "secret" not in str(perso)
    pro = stats.build(store, app_with(Rule()), 2, "pro", now=NOW)
    assert [r["repo"] for r in pro["repos"]] == ["secret"]


def test_without_a_rule_every_repository_is_confidential(client, uploader):
    a_working_session(client, uploader)
    store = client.app.state.hub_sessions
    assert stats.build(store, app_with(None), 2, "perso", now=NOW)["repos"] == []
    assert stats.build(store, app_with(None), 2, "pro", now=NOW)["repos"][0]["space"] == "pro"


def test_a_rule_that_fails_keeps_the_repository_confidential(client, uploader):
    class Broken:
        def space(self, kind, item):
            raise RuntimeError("no")

    a_working_session(client, uploader)
    found = stats.build(client.app.state.hub_sessions, app_with(Broken()), 2, "perso", now=NOW)
    assert found["repos"] == []


def test_repositories_are_listed_fullest_first_and_capped(client, uploader):
    for index in range(stats.MAX_REPOS + 3):
        a_working_session(
            client, uploader, session_id=sid(f"r{index:02d}"), repo=f"repo{index:02d}"
        )
    found = stats.build(client.app.state.hub_sessions, app_with(), 2, "all", now=NOW)
    assert len(found["repos"]) == stats.MAX_REPOS and found["repos_left"] == 3
