import base64
import gzip
import json
import sqlite3
import time
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from lineup_agent import hub_sessions, main
from lineup_agent.config import get_settings
from lineup_agent.hub_sessions import (
    Batch,
    Gap,
    SessionMeta,
    SessionStore,
    clean_text,
    match_query,
    redact,
)

AGENT_TOKEN = "secret-token"
BASE = "/hub/v1"
SID = "3f2a9c1e-0000-4000-8000-000000000001"
T0 = datetime(2026, 11, 26, 14, 0, tzinfo=UTC)


def sid(name: str) -> str:
    """A UUID session id that sorts like ``name`` (at most 6 ASCII characters)."""
    return f"00000000-0000-4000-8000-{name.encode().hex():0<12}"


@pytest.fixture
def env(monkeypatch, tmp_path):
    for name in ("GITHUB_TOKEN", "ANTHROPIC_API_KEY", "NTFY_URL", "HA_TOKEN", "NOTES_REPO"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", AGENT_TOKEN)
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("DATA_DIR", str(tmp_path / "data"))
    monkeypatch.setenv("HUB_ENABLED", "true")
    monkeypatch.setenv("HUB_SESSIONS", "true")
    # The sessions are Pro in these tests, as the rule set makes them with this kind.
    monkeypatch.setenv("HUB_PRO_KINDS", "session")
    monkeypatch.setenv("HUB_DIR", str(tmp_path / "hub"))
    monkeypatch.setenv("TIMEZONE", "Europe/Paris")
    get_settings.cache_clear()
    yield tmp_path
    get_settings.cache_clear()


@pytest.fixture
def client(env):
    with TestClient(main.app) as test_client:
        yield test_client


def bearer(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def pair(client, kind: str, machine: str | None = None) -> str:
    minted = client.post(
        f"{BASE}/pairing-codes", json={"kind": kind}, headers=bearer(AGENT_TOKEN)
    ).json()
    body = {"code": minted["code"], "platform": "macos" if machine else "ios"}
    if machine:
        body["machine"] = machine
    answer = client.post(f"{BASE}/devices/pair", json=body)
    assert answer.status_code == 201, answer.text
    return answer.json()["token"]


@pytest.fixture
def uploader(client) -> str:
    return pair(client, "uploader", "mac")


@pytest.fixture
def app_token(client) -> str:
    return pair(client, "app")


def at(minutes: float) -> str:
    return (T0 + timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def prompt(line, text, minutes=0.0, **extra):
    return {
        "line": line,
        "uuid": f"u{line}",
        "ts": at(minutes),
        "role": "user",
        "kind": "prompt",
        "text": text,
        "origin": "human",
        **extra,
    }


def reply(line, text, minutes=0.0):
    message = {"line": line, "ts": at(minutes), "role": "assistant", "kind": "text"}
    return {**message, "text": text, "message_id": f"msg_{line}", "block": 0}


def tool(line, tool_id, name="Bash", label="Run the tests", minutes=0.0):
    return {
        "line": line,
        "ts": at(minutes),
        "role": "assistant",
        "kind": "tool",
        "message_id": f"msg_{line}",
        "block": 0,
        "tool": {"id": tool_id, "name": name, "label": label},
    }


def result(line, tool_id, ok=True, minutes=0.0):
    return {
        "line": line,
        "ts": at(minutes),
        "role": "tool",
        "kind": "result",
        "tool_use_id": tool_id,
        "ok": ok,
    }


def session(session_id=SID, stream="main", **extra):
    return {
        "id": session_id,
        "stream": stream,
        "parent_id": None,
        "agent": None,
        "cwd": "/Users/x/dev/widgets",
        "repo": "widgets",
        "worktree": None,
        "branch": "main",
        "entrypoint": "cli",
        "version": "2.1.0",
        "title": None,
        "title_source": None,
        "last_prompt": None,
        "prs": [],
        "scripted_hint": False,
        **extra,
    }


def payload(messages, from_line=0, to_line=None, machine="mac", **session_fields):
    if to_line is None:
        to_line = max((m["line"] for m in messages), default=from_line)
    return {
        "machine": machine,
        "session": session(**session_fields),
        "from_line": from_line,
        "to_line": to_line,
        "messages": messages,
    }


def ingest(client, token, messages, from_line=0, to_line=None, **session_fields):
    body = payload(messages, from_line, to_line, **session_fields)
    return client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(token))


def send(client, token, messages, from_line=0, to_line=None, **session_fields) -> dict:
    answer = ingest(client, token, messages, from_line, to_line, **session_fields)
    assert answer.status_code == 200, answer.text
    return answer.json()


def get(client, token, path, **params):
    answer = client.get(f"{BASE}{path}", params=params, headers=bearer(token))
    assert answer.status_code == 200, answer.text
    return answer.json()


def assert_error(answer, status: int, code: str, field: str | None = None) -> dict:
    assert answer.status_code == status, answer.text
    body = answer.json()
    assert body["code"] == code
    assert body.get("field") == field
    return body


def a_session(client, uploader, session_id=SID, **fields) -> None:
    send(
        client,
        uploader,
        [prompt(1, "Fix the importer", 0), tool(2, "t1", minutes=1), result(3, "t1")],
        session_id=session_id,
        **fields,
    )


# --- Turned on, and in which space ------------------------------------------------------


def test_the_about_route_lists_sessions_and_refresh_says_they_are_uploaded(client, app_token):
    assert "sessions" in client.get(f"{BASE}/about").json()["features"]
    answer = client.post(
        f"{BASE}/refresh", json={"sources": ["sessions"]}, headers=bearer(app_token)
    )
    assert answer.json()["skipped"] == {"sessions": "uploaded"}


def test_sessions_are_off_by_default(env, monkeypatch):
    monkeypatch.delenv("HUB_SESSIONS")
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        assert "sessions" not in client.get(f"{BASE}/about").json()["features"]
        token = pair(client, "app")
        assert_error(client.get(f"{BASE}/sessions", headers=bearer(token)), 404, "not_found")
        uploader = pair(client, "uploader", "mac")
        assert_error(ingest(client, uploader, [prompt(1, "hi")]), 404, "not_found")


def test_sessions_follow_the_rule_set_space(env, monkeypatch):
    monkeypatch.delenv("HUB_PRO_KINDS")
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        uploader, token = pair(client, "uploader", "mac"), pair(client, "app")
        ingest(client, uploader, [prompt(1, "hi")])
        listed = client.get(f"{BASE}/sessions", headers=bearer(token)).json()["sessions"]
        assert [s["space"] for s in listed] == ["perso"]
        pro = client.get(f"{BASE}/sessions?space=pro", headers=bearer(token)).json()
        assert pro["sessions"] == []
        client.put(f"{BASE}/settings", json={"pro_kinds": ["session"]}, headers=bearer(token))
        detail = client.get(f"{BASE}/sessions/{SID}", headers=bearer(token)).json()
        assert detail["session"]["space"] == "pro"


# --- Who may call what -------------------------------------------------------------------


def test_only_an_uploader_may_ingest_or_report_open_sessions(client, app_token):
    assert_error(ingest(client, app_token, [prompt(1, "hi")]), 403, "forbidden")
    body = {"machine": "mac", "open": []}
    answer = client.put(f"{BASE}/sessions/open", json=body, headers=bearer(app_token))
    assert_error(answer, 403, "forbidden")
    answer = client.post(f"{BASE}/sessions/ingest", json=payload([prompt(1, "hi")]))
    assert_error(answer, 401, "unauthorized")


@pytest.mark.parametrize(
    "path",
    [
        "/sessions",
        "/sessions/facets",
        "/sessions/search?q=x",
        f"/sessions/{SID}",
        f"/sessions/{SID}/messages",
    ],
)
def test_an_uploader_token_cannot_read_transcripts(client, uploader, path):
    assert_error(client.get(f"{BASE}{path}", headers=bearer(uploader)), 403, "forbidden")
    assert_error(client.get(f"{BASE}{path}"), 401, "unauthorized")


def test_an_uploader_sends_only_for_its_own_computer(client, uploader):
    answer = ingest(client, uploader, [prompt(1, "hi")], machine="windows")
    assert_error(answer, 422, "invalid", "machine")
    body = {"machine": "windows", "open": []}
    answer = client.put(f"{BASE}/sessions/open", json=body, headers=bearer(uploader))
    assert_error(answer, 422, "invalid", "machine")


def test_an_uploader_paired_without_a_machine_cannot_send(client):
    nameless = pair(client, "uploader")
    assert_error(ingest(client, nameless, [prompt(1, "hi")]), 422, "invalid", "machine")
    answer = put_open(client, nameless, [])
    assert_error(answer, 422, "invalid", "machine")


def test_a_session_stays_with_the_computer_that_sent_it(client, uploader, app_token):
    windows = pair(client, "uploader", "windows")
    send(client, uploader, [prompt(1, "on the mac"), reply(2, "ok")])
    answer = ingest(client, windows, [prompt(3, "taken over")], from_line=2, machine="windows")
    assert_error(answer, 422, "invalid", "machine")
    body = payload([prompt(1, "emptied")], machine="windows")
    body["reset"] = True
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(windows))
    assert_error(answer, 422, "invalid", "machine")
    assert put_open(client, windows, [SID], "windows").status_code == 200
    (summary,) = get(client, app_token, "/sessions")["sessions"]
    assert summary["machine"] == "mac"
    assert summary["open"] is False
    page = get(client, app_token, f"/sessions/{SID}/messages")
    assert [m["text"] for m in page["messages"]] == ["on the mac", "ok"]


# --- Ingest ------------------------------------------------------------------------------


def test_ingest_stores_the_lines_and_answers_the_next_offset(client, uploader, app_token):
    answer = send(
        client,
        uploader,
        [prompt(1083, "run the tests again"), tool(1084, "t1"), result(1085, "t1")]
        + [reply(1086, "All green.", 1)],
        from_line=0,
        to_line=1140,
    )
    assert answer == {"session_id": SID, "stream": "main", "next_line": 1140, "stored": 4}
    listed = get(client, app_token, "/sessions")
    (summary,) = listed["sessions"]
    assert summary["id"] == SID
    assert summary["space"] == "pro"
    assert summary["kind"] == "interactive"
    assert summary["machine"] == "mac"
    assert summary["repo"] == "widgets"
    assert summary["title"] == "run the tests again"
    assert summary["last_prompt"] == "run the tests again"
    assert summary["started_at"] == "2026-11-26T14:00:00Z"
    assert summary["last_at"] == "2026-11-26T14:01:00Z"
    assert summary["messages"] == 3
    assert summary["prompts"] == 1
    assert summary["open"] is False
    assert summary["agents"] == 0
    assert listed["next_cursor"] is None
    (upload,) = listed["sources"]["sessions"]["machines"]
    assert upload["machine"] == "mac"
    assert upload["last_upload_at"].endswith("Z")


def test_a_gzip_body_is_accepted(client, uploader):
    raw = gzip.compress(json.dumps(payload([prompt(1, "hi")])).encode())
    headers = {**bearer(uploader), "Content-Encoding": "gzip", "Content-Type": "application/json"}
    answer = client.post(f"{BASE}/sessions/ingest", content=raw, headers=headers)
    assert answer.status_code == 200, answer.text
    assert answer.json()["stored"] == 1


def test_sending_a_range_twice_changes_nothing(client, uploader, app_token):
    messages = [prompt(1, "first"), reply(2, "ok")]
    send(client, uploader, messages)
    again = send(client, uploader, messages)
    assert again["next_line"] == 2
    page = get(client, app_token, f"/sessions/{SID}/messages")
    assert [m["text"] for m in page["messages"]] == ["first", "ok"]
    assert page["total"] == 2


def test_a_batch_ahead_of_the_server_is_a_gap_and_stores_nothing(client, uploader, app_token):
    send(client, uploader, [prompt(1, "first")], to_line=5)
    answer = ingest(client, uploader, [prompt(9, "later")], from_line=8, to_line=9)
    body = assert_error(answer, 409, "gap")
    assert body["expected_from_line"] == 5
    page = get(client, app_token, f"/sessions/{SID}/messages")
    assert [m["text"] for m in page["messages"]] == ["first"]


def test_an_overlap_is_upserted_and_the_offset_never_goes_back(client, uploader, app_token):
    send(client, uploader, [prompt(1, "first"), reply(2, "two")], to_line=10)
    answer = send(client, uploader, [reply(2, "two"), reply(3, "three")], from_line=1, to_line=3)
    assert answer["next_line"] == 10
    page = get(client, app_token, f"/sessions/{SID}/messages")
    assert [m["text"] for m in page["messages"]] == ["first", "two", "three"]


def test_a_reset_drops_the_stream_first(client, uploader, app_token):
    send(client, uploader, [prompt(1, "old one"), reply(2, "old reply")], to_line=40)
    body = payload([prompt(1, "rewritten")], from_line=0, to_line=1)
    body["reset"] = True
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text
    assert answer.json()["next_line"] == 1
    page = get(client, app_token, f"/sessions/{SID}/messages")
    assert [m["text"] for m in page["messages"]] == ["rewritten"]
    found = get(client, app_token, "/sessions/search", q="old")
    assert found["total_messages"] == 0


def test_a_reset_starts_from_line_zero(client, uploader):
    body = payload([prompt(3, "x")], from_line=2, to_line=3)
    body["reset"] = True
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert_error(answer, 422, "invalid", "from_line")


@pytest.mark.parametrize(
    ("change", "field"),
    [
        (lambda b: b.pop("machine"), "machine"),
        (lambda b: b.update(machine="Not A Name!"), "machine"),
        (lambda b: b.update(session="x"), "session"),
        (lambda b: b["session"].update(id="../etc"), "session.id"),
        (lambda b: b["session"].update(id="s-import"), "session.id"),
        (lambda b: b["session"].update(id=SID.upper()), "session.id"),
        (lambda b: b["session"].update(id=SID.replace("-", "")), "session.id"),
        (lambda b: b["session"].update(id=f"{SID}0"), "session.id"),
        (lambda b: b["session"].update(stream="agent/x"), "session.stream"),
        (lambda b: b["session"].update(title_source="robot"), "session.title_source"),
        (lambda b: b["session"].update(cwd=3), "session.cwd"),
        (lambda b: b["session"].update(prs="nope"), "session.prs"),
        (lambda b: b.pop("from_line"), "from_line"),
        (lambda b: b.update(from_line=-1), "from_line"),
        (lambda b: b.update(to_line=0, from_line=1), "to_line"),
        (lambda b: b.update(messages={}), "messages"),
        (lambda b: b["messages"].append("x"), "messages[1]"),
        (lambda b: b["messages"][0].update(line=99), "messages[0].line"),
        (lambda b: b["messages"][0].update(line=True), "messages[0].line"),
        (lambda b: b["messages"][0].update(text=4), "messages[0].text"),
        (lambda b: b["messages"][0].update(ts=4), "messages[0].ts"),
        (lambda b: b["messages"][0].update(images=-1), "messages[0].images"),
        (lambda b: b["messages"][0].update(uuid="has space"), "messages[0].uuid"),
        (lambda b: b["messages"][0].update(ok="yes"), "messages[0].ok"),
        (lambda b: b.update(reset="yes"), "reset"),
    ],
)
def test_ingest_validates_the_batch(client, uploader, change, field):
    body = payload([prompt(1, "hi")], to_line=1)
    change(body)
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert_error(answer, 422, "invalid", field)


def test_ingest_caps_the_messages_per_request(client, uploader, monkeypatch):
    monkeypatch.setattr(hub_sessions, "MAX_MESSAGES", 2)
    answer = ingest(client, uploader, [prompt(1, "a"), prompt(2, "b"), prompt(3, "c")])
    assert_error(answer, 413, "too_large")


def test_ingest_caps_the_body(client, uploader, monkeypatch):
    monkeypatch.setattr(hub_sessions, "INGEST_RAW_LIMIT", 200)
    answer = ingest(client, uploader, [prompt(1, "x" * 400)])
    assert_error(answer, 413, "too_large")


def test_ingest_caps_the_inflated_body(client, uploader, monkeypatch):
    monkeypatch.setattr(hub_sessions, "INGEST_LIMIT", 4000)
    raw = gzip.compress(json.dumps(payload([prompt(1, "x" * 8000)])).encode())
    assert len(raw) < hub_sessions.INGEST_RAW_LIMIT
    headers = {**bearer(uploader), "Content-Encoding": "gzip", "Content-Type": "application/json"}
    answer = client.post(f"{BASE}/sessions/ingest", content=raw, headers=headers)
    assert_error(answer, 413, "too_large")


def test_unknown_kinds_are_skipped_so_the_offset_still_moves(client, uploader, app_token):
    future = {"line": 2, "ts": at(0), "role": "assistant", "kind": "hologram", "text": "?"}
    answer = send(client, uploader, [prompt(1, "hi"), future], to_line=3)
    assert answer == {"session_id": SID, "stream": "main", "next_line": 3, "stored": 1}
    page = get(client, app_token, f"/sessions/{SID}/messages")
    assert [m["kind"] for m in page["messages"]] == ["prompt"]


def test_missing_or_odd_fields_are_kept_as_null(client, uploader, app_token):
    odd = {"line": 1, "ts": "yesterday", "role": "user", "kind": "prompt", "text": "x"}
    lone_tool = {"line": 2, "role": "assistant", "kind": "tool", "tool": {"name": "Read"}}
    early = prompt(3, "y", ts="0001-01-01T00:00:00+23:59")
    late = reply(4, "z") | {"ts": "9999-12-31T23:59:59-23:59"}
    send(client, uploader, [odd, lone_tool, early, late])
    first, tools, *edges = get(client, app_token, f"/sessions/{SID}/messages")["messages"]
    assert first["ts"] is None
    assert first["origin"] is None
    assert tools["tools"] == [{"name": "Read", "label": None, "ok": None, "agent": None}]
    assert [m["ts"] for m in edges] == [None, None]


@pytest.mark.parametrize(
    "ts",
    [
        "0100-01-01T00:00:00Z",
        "0999-12-31T23:59:59Z",
        "1999-12-31T23:59:59Z",
        "9999-12-31T23:59:59Z",
        (datetime.now(UTC) + timedelta(days=2)).strftime("%Y-%m-%dT%H:%M:%SZ"),
    ],
)
def test_an_instant_out_of_range_is_stored_as_null(client, uploader, app_token, ts):
    send(client, uploader, [prompt(1, "a", ts=ts), reply(2, "b") | {"ts": ts}])
    page = get(client, app_token, f"/sessions/{SID}/messages")
    assert [m["ts"] for m in page["messages"]] == [None, None]
    assert get(client, app_token, "/sessions/facets")["sessions"] == 1
    summary = get(client, app_token, f"/sessions/{SID}")["session"]
    for instant in (summary["started_at"], summary["last_at"]):
        assert datetime.fromisoformat(instant) <= datetime.now(UTC)


def test_an_instant_within_range_is_kept(client, uploader, app_token):
    send(client, uploader, [prompt(1, "a", ts="2000-01-01T00:00:00Z")])
    (message,) = get(client, app_token, f"/sessions/{SID}/messages")["messages"]
    assert message["ts"] == "2000-01-01T00:00:00Z"


@pytest.mark.parametrize("since", ["100-01-01T00:00:00Z", "9999-12-31T23:59:59Z", "soon"])
def test_facets_survive_an_unreadable_stored_instant(env, since):
    store = SessionStore(env / "s.sqlite")
    meta = hub_sessions._session_meta(session())
    store.ingest(Batch("mac", meta, 0, 1, False, (hub_sessions._message(prompt(1, "a"), 0, 0, 1),)))
    store._db.execute("UPDATE sessions SET started_at = ?", (since,))
    facets = store.facets(hub_sessions.ZoneInfo("Europe/Paris"))
    assert facets["indexed_since"] is None
    assert facets["sessions"] == 1
    store.close()


def test_a_tool_result_stores_no_text(client, uploader, env):
    send(client, uploader, [tool(1, "t1"), result(2, "t1") | {"text": "the whole output"}])
    db = sqlite3.connect(env / "hub" / "sessions.sqlite")
    texts = db.execute("SELECT text FROM messages WHERE role = 'tool'").fetchall()
    found = db.execute("SELECT COUNT(*) FROM messages_fts WHERE messages_fts MATCH 'output'")
    assert texts == [(None,)]
    assert found.fetchone()[0] == 0
    db.close()


def test_the_server_redacts_what_the_client_let_through(client, uploader, app_token):
    leaked = "ghp_" + "a1B2" * 9
    send(
        client,
        uploader,
        [
            prompt(1, f"use {leaked} to push"),
            tool(2, "t1", label=f"curl -H 'Authorization: Bearer {'x9' * 12}'"),
        ],
        title=f"Rotate {leaked}",
        title_source="custom",
    )
    page = get(client, app_token, f"/sessions/{SID}/messages")
    assert page["messages"][0]["text"] == "use [secret] to push"
    assert page["messages"][1]["tools"][0]["label"] == "curl -H 'Authorization: Bearer [secret]'"
    assert get(client, app_token, f"/sessions/{SID}")["session"]["title"] == "Rotate [secret]"
    assert get(client, app_token, "/sessions/search", q="ghp")["total_messages"] == 0


def test_text_is_cut_at_twenty_thousand_characters(client, uploader, app_token):
    send(client, uploader, [prompt(1, "y" * 25_000)])
    (message,) = get(client, app_token, f"/sessions/{SID}/messages")["messages"]
    assert len(message["text"]) == 20_000
    assert message["text"].endswith("…")


def test_invisible_characters_are_dropped_but_lines_are_kept(client, uploader, app_token):
    send(client, uploader, [prompt(1, "a‮b​c\nsecond line\x00")])
    (message,) = get(client, app_token, f"/sessions/{SID}/messages")["messages"]
    assert message["text"] == "abc\nsecond line"


# --- Session facts -----------------------------------------------------------------------


def test_the_title_is_custom_then_ai_then_the_first_prompt(client, uploader, app_token):
    send(client, uploader, [prompt(1, "  the very\nfirst   prompt  "), prompt(2, "second", 1)])
    assert get(client, app_token, f"/sessions/{SID}")["session"]["title"] == "the very first prompt"
    send(client, uploader, [], from_line=2, to_line=3, title="AI name", title_source="ai")
    assert get(client, app_token, f"/sessions/{SID}")["session"]["title"] == "AI name"
    send(client, uploader, [], from_line=3, to_line=4, title="Mine", title_source="custom")
    send(client, uploader, [], from_line=4, to_line=5, title="Newer AI", title_source="ai")
    summary = get(client, app_token, f"/sessions/{SID}")["session"]
    assert summary["title"] == "Mine"
    assert summary["last_prompt"] == "second"


def test_a_first_prompt_title_is_at_most_120_characters(client, uploader, app_token):
    send(client, uploader, [prompt(1, "word " * 60)])
    title = get(client, app_token, f"/sessions/{SID}")["session"]["title"]
    assert len(title) <= 120
    assert title.endswith("…")


def test_a_session_with_only_a_command_is_titled_by_it(client, uploader, app_token):
    command = {"line": 1, "ts": at(0), "role": "user", "kind": "command", "text": "/review 12"}
    send(client, uploader, [command])
    summary = get(client, app_token, f"/sessions/{SID}")["session"]
    assert summary["title"] == "/review 12"
    assert summary["last_prompt"] is None


def test_the_sent_last_prompt_is_used_when_no_prompt_was_uploaded(client, uploader, app_token):
    send(client, uploader, [reply(5, "done")], last_prompt="ship it")
    assert get(client, app_token, f"/sessions/{SID}")["session"]["last_prompt"] == "ship it"


def test_the_list_shows_the_start_of_the_latest_reply_redacted_on_one_line(
    client, uploader, app_token
):
    leaked = "ghp_" + "a1B2" * 9
    send(
        client,
        uploader,
        [
            prompt(1, "ship it"),
            reply(2, "An older reply."),
            tool(3, "t1"),
            result(4, "t1"),
            reply(5, f"Done.\n\nPushed with {leaked}. " + "More words. " * 30, 1),
        ],
    )
    (summary,) = get(client, app_token, "/sessions")["sessions"]
    line = summary["last_reply"]
    assert line.startswith("Done. Pushed with [secret]. More words.")
    assert leaked not in line
    assert "\n" not in line
    assert len(line) <= 140
    assert get(client, app_token, f"/sessions/{SID}")["session"]["last_reply"] == line


def test_a_session_without_a_reply_has_no_last_reply(client, uploader, app_token):
    send(client, uploader, [prompt(1, "ship it"), tool(2, "t1")])
    (summary,) = get(client, app_token, "/sessions")["sessions"]
    assert summary["last_reply"] is None


def test_the_list_feature_is_offered_with_sessions(client, app_token):
    assert "sessions_last_reply" in get(client, app_token, "/about")["features"]


def test_prs_are_merged_across_batches(client, uploader, app_token):
    first = [
        {"repo": "acme/widgets", "number": 12, "url": "https://github.com/acme/widgets/pull/12"}
    ]
    send(client, uploader, [prompt(1, "a")], prs=first)
    second = [{"repo": "acme/widgets", "number": 13, "url": "javascript:alert(1)"}, {"x": 1}]
    send(client, uploader, [], from_line=1, to_line=2, prs=second)
    prs = get(client, app_token, f"/sessions/{SID}")["session"]["prs"]
    assert links(prs) == [
        {"repo": "acme/widgets", "number": 12, "url": "https://github.com/acme/widgets/pull/12"},
        {"repo": "acme/widgets", "number": 13, "url": None},
    ]
    # Without the dev activity, no PR's state is known.
    assert {(pr["id"], pr["status"], pr["title"]) for pr in prs} == {(None, None, None)}


def links(prs: list[dict]) -> list[dict]:
    """A session's PRs as the uploader linked them."""
    return [{key: pr[key] for key in ("repo", "number", "url")} for pr in prs]


@pytest.mark.parametrize(
    "url",
    [
        "https://user:token@github.com/a/b/pull/3",
        "https://jane@github.com/a/b/pull/3",
        "https://github.com/a/b/pull/3​",
        "https://github.com/a/b/pull/3\x00",
        "https://github.com/a b/pull/3",
        "https://github.com/a/b/pull/3?token=" + "ghp_" + "a1B2" * 9,
        "http://github.com/a/b/pull/3",
        "https:///a/b/pull/3",
    ],
)
def test_a_pr_link_that_is_not_a_plain_https_url_is_dropped(client, uploader, app_token, url):
    send(client, uploader, [prompt(1, "a")], prs=[{"repo": "a/b", "number": 3, "url": url}])
    prs = get(client, app_token, f"/sessions/{SID}")["session"]["prs"]
    assert links(prs) == [{"repo": "a/b", "number": 3, "url": None}]


@pytest.mark.parametrize(
    ("entrypoint", "scripted", "kind"),
    [
        ("cli", False, "interactive"),
        ("claude-desktop", False, "interactive"),
        ("cli", True, "automation"),
        ("sdk-py", False, "automation"),
        ("sdk-cli", False, "automation"),
        (None, False, "automation"),
    ],
)
def test_the_session_kind(client, uploader, app_token, entrypoint, scripted, kind):
    send(client, uploader, [prompt(1, "a")], entrypoint=entrypoint, scripted_hint=scripted)
    assert get(client, app_token, f"/sessions/{SID}")["session"]["kind"] == kind


def test_a_batch_without_an_entrypoint_keeps_the_session_kind(client, uploader, app_token):
    send(client, uploader, [prompt(1, "a")])
    send(client, uploader, [], from_line=1, to_line=2, entrypoint=None, title="T")
    summary = get(client, app_token, f"/sessions/{SID}")["session"]
    assert summary["kind"] == "interactive"
    assert [s["id"] for s in get(client, app_token, "/sessions")["sessions"]] == [SID]


def test_a_scripted_session_stays_scripted_until_a_reset(client, uploader, app_token):
    send(client, uploader, [prompt(1, "a")], scripted_hint=True)
    send(client, uploader, [prompt(2, "b")], from_line=1, to_line=2, scripted_hint=False)
    assert get(client, app_token, f"/sessions/{SID}")["session"]["kind"] == "automation"
    body = payload([prompt(1, "a")], scripted_hint=False) | {"reset": True}
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text
    assert get(client, app_token, f"/sessions/{SID}")["session"]["kind"] == "interactive"


def test_a_pr_number_out_of_range_is_skipped(client, uploader, app_token):
    prs = [{"repo": "a/b", "number": 10**9 + 1}, {"repo": "a/b", "number": int("9" * 4000)}]
    send(client, uploader, [prompt(1, "a")], prs=[*prs, {"repo": "a/b", "number": 10**9}])
    prs = get(client, app_token, f"/sessions/{SID}")["session"]["prs"]
    assert links(prs) == [{"repo": "a/b", "number": 10**9, "url": None}]


def test_a_tool_result_marks_its_tool_in_any_order(client, uploader, app_token):
    send(client, uploader, [prompt(1, "go"), tool(2, "t1"), tool(3, "t2"), result(4, "t1")])
    send(client, uploader, [result(5, "t2", ok=False)], from_line=4, to_line=5)
    tools = get(client, app_token, f"/sessions/{SID}/messages")["messages"][1]["tools"]
    assert [t["ok"] for t in tools] == [True, False]


def test_a_tool_with_no_id_says_itself_whether_it_worked(client, uploader, app_token):
    calls = [tool(line, "x") for line in (2, 3)]
    for call, ok in zip(calls, (True, False), strict=True):
        call["tool"]["id"], call["ok"] = None, ok
    send(client, uploader, [prompt(1, "go"), *calls])
    tools = get(client, app_token, f"/sessions/{SID}/messages")["messages"][1]["tools"]
    assert [t["ok"] for t in tools] == [True, False]


def test_a_result_stored_before_its_tool_still_counts(env):
    store = SessionStore(env / "s.sqlite")
    meta = hub_sessions._session_meta(session())
    parse = hub_sessions._message
    early = parse(result(2, "t9", ok=False), 0, 0, 3)
    late = parse(tool(1, "t9"), 0, 0, 3)
    store.ingest(Batch("mac", meta, 0, 3, False, (early,)))
    store.ingest(Batch("mac", meta, 0, 3, False, (late,)))
    page = store.messages(SID, "main", None, 10)
    assert page["messages"][0]["tools"][0]["ok"] is False
    store.close()


# --- Sub-agents --------------------------------------------------------------------------


def agent_stream(client, uploader, agent_id="ab12", tool_id="toolu_agent", **fields):
    agent = {"type": "Explore", "description": "Find the importer", "tool_use_id": tool_id}
    return send(
        client,
        uploader,
        [prompt(1, "Look for the importer", 2, origin="system"), reply(2, "Found it in a.py", 3)],
        stream=f"agent-{agent_id}",
        parent_id=SID,
        agent=agent,
        scripted_hint=True,
        **fields,
    )


def test_a_sub_agent_is_listed_under_its_parent_only(client, uploader, app_token):
    send(
        client,
        uploader,
        [
            prompt(1, "explore"),
            tool(2, "toolu_agent", "Agent", "Find the importer"),
            reply(3, "ok"),
        ],
    )
    agent_stream(client, uploader)
    listed = get(client, app_token, "/sessions")["sessions"]
    assert [s["id"] for s in listed] == [SID]
    assert listed[0]["agents"] == 1
    assert listed[0]["kind"] == "interactive"
    assert listed[0]["last_at"] == "2026-11-26T14:03:00Z"
    detail = get(client, app_token, f"/sessions/{SID}")
    assert detail["agents"] == [
        {
            "stream": "agent-ab12",
            "type": "Explore",
            "description": "Find the importer",
            "launched_at_index": 1,
            "messages": 2,
            "state": "stopped",
            "parent": None,
            "started_at": "2026-11-26T14:02:00Z",
            "last_at": "2026-11-26T14:03:00Z",
            "activity": None,
        }
    ]
    launched = get(client, app_token, f"/sessions/{SID}/messages")["messages"][1]
    expected = {"stream": "agent-ab12", "type": "Explore", "description": "Find the importer"}
    assert launched["agent"] == expected
    assert launched["tools"][0]["agent"] == expected
    own = get(client, app_token, f"/sessions/{SID}/messages", stream="agent-ab12")
    assert [m["text"] for m in own["messages"]] == ["Look for the importer", "Found it in a.py"]


def test_a_sub_agent_says_where_it_stands_and_who_launched_it(client, uploader, app_token):
    send(
        client,
        uploader,
        [
            prompt(1, "explore"),
            tool(2, "toolu_a", "Agent", "Find the importer"),
            tool(3, "toolu_b", "Agent", "Read the tests"),
            tool(4, "toolu_c", "Agent", "Check the docs"),
            result(5, "toolu_b"),
            result(6, "toolu_c", ok=False),
        ],
    )
    for agent_id, tool_id in (("aa", "toolu_a"), ("bb", "toolu_b"), ("cc", "toolu_c")):
        agent = {"type": "Explore", "description": agent_id, "tool_use_id": tool_id}
        lines = [prompt(1, "go", 2, origin="system"), tool(2, "toolu_child", "Agent", "Dig", 3)]
        if agent_id == "aa":
            lines.append(tool(3, "t_grep", "Grep", "importer", 4))
        send(client, uploader, lines, stream=f"agent-{agent_id}", parent_id=SID, agent=agent)
    child = {"type": "Explore", "description": "child", "tool_use_id": "toolu_child"}
    send(client, uploader, [prompt(1, "dig", 5)], stream="agent-dd", parent_id=SID, agent=child)

    def agents() -> dict[str, dict]:
        return {a["stream"]: a for a in get(client, app_token, f"/sessions/{SID}")["agents"]}

    found = agents()
    assert list(found) == ["agent-aa", "agent-bb", "agent-cc", "agent-dd"]
    assert [found[s]["state"] for s in found] == ["stopped", "done", "failed", "stopped"]
    assert found["agent-aa"]["activity"] == "Grep: importer"
    assert found["agent-dd"]["parent"] == "agent-aa"
    assert found["agent-dd"]["launched_at_index"] is None
    assert get(client, app_token, "/sessions")["sessions"][0]["agents_working"] == 0

    put_open(client, uploader, [SID])
    assert agents()["agent-aa"]["state"] == "working"
    assert agents()["agent-bb"]["state"] == "done"
    listed = get(client, app_token, "/sessions")["sessions"][0]
    assert listed["agents"] == 4 and listed["agents_working"] == 1
    assert get(client, app_token, f"/sessions/{SID}")["session"]["agents_working"] == 1


def test_a_sub_agent_whose_launch_was_never_uploaded_has_no_state(client, uploader, app_token):
    send(client, uploader, [prompt(1, "explore")])
    agent_stream(client, uploader)
    (agent,) = get(client, app_token, f"/sessions/{SID}")["agents"]
    assert agent["state"] is None and agent["parent"] is None


def test_a_sub_agent_sent_first_does_not_decide_the_session(client, uploader, app_token):
    agent_stream(client, uploader, entrypoint="cli")
    summary = get(client, app_token, f"/sessions/{SID}")["session"]
    assert summary["kind"] == "interactive"
    assert summary["prompts"] == 0
    send(client, uploader, [prompt(1, "parent prompt")], title="Parent", title_source="ai")
    assert get(client, app_token, f"/sessions/{SID}")["session"]["title"] == "Parent"


def test_an_unknown_stream_is_not_found(client, uploader, app_token):
    a_session(client, uploader)
    answer = client.get(
        f"{BASE}/sessions/{SID}/messages", params={"stream": "agent-zz"}, headers=bearer(app_token)
    )
    assert_error(answer, 404, "not_found")
    answer = client.get(
        f"{BASE}/sessions/{SID}/messages", params={"stream": "bad/x"}, headers=bearer(app_token)
    )
    assert_error(answer, 404, "not_found")


# --- Messages and folding ----------------------------------------------------------------


def test_consecutive_tools_fold_into_one_message(client, uploader, app_token):
    send(
        client,
        uploader,
        [
            prompt(1, "fix it", 0),
            tool(2, "t1", "Read", "src/a.py", 1),
            result(3, "t1"),
            tool(4, "t2", "Edit", "src/a.py", 2),
            result(5, "t2"),
            reply(6, "Fixed.", 3),
            tool(7, "t3", "Bash", "Run the tests", 4),
            {"line": 8, "ts": at(5), "role": "marker", "kind": "turn", "duration_ms": 252000},
            {"line": 9, "ts": at(6), "role": "marker", "kind": "compact"},
        ],
    )
    page = get(client, app_token, f"/sessions/{SID}/messages")
    kinds = [(m["index"], m["kind"]) for m in page["messages"]]
    assert kinds == [(0, "prompt"), (1, "tools"), (2, "text"), (3, "tools"), (4, "turn")] + [
        (5, "compact")
    ]
    tools = page["messages"][1]
    assert tools["role"] == "assistant"
    assert tools["ts"] == "2026-11-26T14:01:00Z"
    assert tools["text"] is None
    assert [(t["name"], t["label"], t["ok"]) for t in tools["tools"]] == [
        ("Read", "src/a.py", True),
        ("Edit", "src/a.py", True),
    ]
    assert page["messages"][4]["duration_ms"] == 252000
    assert page["messages"][0]["origin"] == "human"
    assert page["messages"][0]["tools"] is None
    assert (page["first_index"], page["last_index"], page["total"]) == (0, 5, 6)


def test_indexes_stay_put_as_the_stream_grows(client, uploader, app_token):
    send(client, uploader, [prompt(1, "a"), tool(2, "t1")])
    send(client, uploader, [tool(3, "t2"), reply(4, "b")], from_line=2, to_line=4)
    send(client, uploader, [prompt(5, "c")], from_line=4, to_line=5)
    page = get(client, app_token, f"/sessions/{SID}/messages")
    assert [(m["index"], m["kind"]) for m in page["messages"]] == [
        (0, "prompt"),
        (1, "tools"),
        (2, "text"),
        (3, "prompt"),
    ]
    assert len(page["messages"][1]["tools"]) == 2


def test_a_question_and_a_plan_are_their_own_messages(client, uploader, app_token):
    question = tool(2, "q1", "AskUserQuestion", None) | {"kind": "question", "text": "Which?"}
    plan = tool(3, "p1", "ExitPlanMode", None) | {"kind": "plan", "text": "1. Do it"}
    send(client, uploader, [prompt(1, "go"), question, plan, prompt(4, "a picture", images=2)])
    messages = get(client, app_token, f"/sessions/{SID}/messages")["messages"]
    assert [(m["kind"], m["text"]) for m in messages[1:3]] == [
        ("question", "Which?"),
        ("plan", "1. Do it"),
    ]
    assert messages[3]["images"] == 2


@pytest.fixture
def long_session(client, uploader):
    messages = [prompt(n, f"prompt {n}", n) for n in range(1, 31)]
    send(client, uploader, messages)


@pytest.mark.parametrize(
    ("params", "indexes"),
    [
        ({"limit": "5"}, [0, 1, 2, 3, 4]),
        ({"after": "10", "limit": "3"}, [11, 12, 13]),
        ({"before": "10", "limit": "3"}, [7, 8, 9]),
        ({"before": "2", "limit": "5"}, [0, 1]),
        ({"before": "0"}, []),
        ({"around": "15", "limit": "4"}, [13, 14, 15, 16]),
        ({"around": "1", "limit": "6"}, [0, 1, 2, 3, 4, 5]),
        ({"after": "29"}, []),
    ],
)
def test_messages_page_around_an_anchor(client, app_token, long_session, params, indexes):
    page = get(client, app_token, f"/sessions/{SID}/messages", **params)
    assert [m["index"] for m in page["messages"]] == indexes
    assert page["total"] == 30
    assert page["first_index"] == (indexes[0] if indexes else None)
    assert page["last_index"] == (indexes[-1] if indexes else None)


@pytest.mark.parametrize(
    "params",
    [
        {"after": "1", "before": "4"},
        {"after": "-1"},
        {"around": "x"},
        {"limit": "0"},
        {"limit": "501"},
        {"after": "²"},
        {"limit": "1" * 5000},
    ],
)
def test_messages_refuse_bad_paging(client, app_token, long_session, params):
    answer = client.get(f"{BASE}/sessions/{SID}/messages", params=params, headers=bearer(app_token))
    assert_error(answer, 400, "bad_request")


def test_an_unknown_session_is_not_found(client, app_token):
    for path in (f"/sessions/{SID}", f"/sessions/{SID}/messages", "/sessions/..%2Fx"):
        answer = client.get(f"{BASE}{path}", headers=bearer(app_token))
        assert_error(answer, 404, "not_found")


def test_the_outline_lists_the_prompts(client, uploader, app_token):
    send(
        client,
        uploader,
        [prompt(1, "first " + "x" * 200, 0), tool(2, "t1"), reply(3, "ok"), prompt(4, "second", 5)],
    )
    outline = get(client, app_token, f"/sessions/{SID}")["outline"]
    assert [(o["index"], o["ts"]) for o in outline] == [
        (0, "2026-11-26T14:00:00Z"),
        (3, "2026-11-26T14:05:00Z"),
    ]
    assert len(outline[0]["text"]) == 140
    assert outline[1]["text"] == "second"


# --- List and facets ---------------------------------------------------------------------


def three_sessions(client, uploader, windows):
    send(client, uploader, [prompt(1, "on widgets", 0)], session_id=sid("old"))
    send(
        client,
        uploader,
        [prompt(1, "an automation", 60)],
        session_id=sid("sdk"),
        entrypoint="sdk-py",
        repo="lineup",
    )
    send(
        client,
        windows,
        [prompt(1, "on the pc", 24 * 60)],
        session_id=sid("pc"),
        machine="windows",
        repo="shop",
        branch="feat/x",
    )


@pytest.fixture
def windows(client) -> str:
    return pair(client, "uploader", "windows")


def test_the_list_is_interactive_newest_first_by_default(client, uploader, windows, app_token):
    three_sessions(client, uploader, windows)
    assert [s["id"] for s in get(client, app_token, "/sessions")["sessions"]] == [
        sid("pc"),
        sid("old"),
    ]
    everything = get(client, app_token, "/sessions", kind="all")["sessions"]
    assert [s["id"] for s in everything] == [sid("pc"), sid("sdk"), sid("old")]
    automation = get(client, app_token, "/sessions", kind="automation")["sessions"]
    assert [s["id"] for s in automation] == [sid("sdk")]


@pytest.mark.parametrize(
    ("params", "ids"),
    [
        ({"repo": "shop"}, [sid("pc")]),
        ({"machine": "mac"}, [sid("sdk"), sid("old")]),
        ({"from": "2026-11-27"}, [sid("pc")]),
        ({"to": "2026-11-26"}, [sid("sdk"), sid("old")]),
        ({"from": "2026-11-26", "to": "2026-11-26"}, [sid("sdk"), sid("old")]),
        ({"space": "perso"}, []),
        ({"space": "pro"}, [sid("pc"), sid("sdk"), sid("old")]),
    ],
)
def test_the_list_filters(client, uploader, windows, app_token, params, ids):
    three_sessions(client, uploader, windows)
    listed = get(client, app_token, "/sessions", kind="all", **params)["sessions"]
    assert [s["id"] for s in listed] == ids


def test_the_list_pages_with_a_cursor(client, uploader, app_token):
    for n in range(5):
        send(client, uploader, [prompt(1, f"session {n}", n)], session_id=sid(str(n)))
    first = get(client, app_token, "/sessions", limit="2")
    assert [s["id"] for s in first["sessions"]] == [sid("4"), sid("3")]
    second = get(client, app_token, "/sessions", limit="2", cursor=first["next_cursor"])
    assert [s["id"] for s in second["sessions"]] == [sid("2"), sid("1")]
    third = get(client, app_token, "/sessions", limit="2", cursor=second["next_cursor"])
    assert [s["id"] for s in third["sessions"]] == [sid("0")]
    assert third["next_cursor"] is None


@pytest.mark.parametrize(
    "params",
    [
        {"kind": "robots"},
        {"space": "work"},
        {"limit": "201"},
        {"limit": "two"},
        {"limit": "²"},
        {"limit": "9" * 5000},
        {"from": "26/11/2026"},
        {"from": "2026-02-30"},
        {"from": "２０２６-11-26"},
        {"from": "0001-01-01"},
        {"to": "9999-12-31"},
        {"from": "2026-11-27", "to": "2026-11-26"},
        {"cursor": "!!!"},
        {"cursor": "eyJhIjoxfQ"},
    ],
)
def test_the_list_refuses_unknown_query_values(client, app_token, params):
    answer = client.get(f"{BASE}/sessions", params=params, headers=bearer(app_token))
    assert_error(answer, 400, "bad_request")


def test_the_list_answers_304_when_unchanged(client, uploader, app_token):
    a_session(client, uploader)
    first = client.get(f"{BASE}/sessions", headers=bearer(app_token))
    etag = first.headers["ETag"]
    again = client.get(f"{BASE}/sessions", headers={**bearer(app_token), "If-None-Match": etag})
    assert again.status_code == 304
    assert first.headers["Cache-Control"] == "no-store"


def test_facets(client, uploader, windows, app_token):
    three_sessions(client, uploader, windows)
    facets = get(client, app_token, "/sessions/facets")
    assert facets == {
        "repos": [
            {"repo": "lineup", "sessions": 1},
            {"repo": "shop", "sessions": 1},
            {"repo": "widgets", "sessions": 1},
        ],
        "machines": ["mac", "windows"],
        "indexed_since": "2026-11-26",
        "sessions": 3,
    }


def test_facets_of_an_empty_index(client, app_token):
    facets = get(client, app_token, "/sessions/facets")
    assert facets == {"repos": [], "machines": [], "indexed_since": None, "sessions": 0}
    listed = get(client, app_token, "/sessions")
    assert listed["sessions"] == []
    assert listed["sources"] == {"sessions": {"machines": []}}


# --- Open sessions -----------------------------------------------------------------------


def put_open(client, token, ids, machine="mac"):
    body = {"machine": machine, "open": ids}
    return client.put(f"{BASE}/sessions/open", json=body, headers=bearer(token))


def test_open_sessions_are_replaced_per_computer(client, uploader, windows, app_token):
    a_session(client, uploader)
    send(client, windows, [prompt(1, "pc")], session_id=sid("pc"), machine="windows")
    answer = put_open(client, uploader, [SID, SID, sid("later")])
    assert answer.status_code == 200, answer.text
    assert answer.json() == {"machine": "mac", "open": [SID, sid("later")]}
    assert put_open(client, windows, [sid("pc")], "windows").status_code == 200
    opened = {s["id"]: s["open"] for s in get(client, app_token, "/sessions")["sessions"]}
    assert opened == {SID: True, sid("pc"): True}
    assert put_open(client, uploader, []).status_code == 200
    opened = {s["id"]: s["open"] for s in get(client, app_token, "/sessions")["sessions"]}
    assert opened == {SID: False, sid("pc"): True}


@pytest.mark.parametrize(
    "body",
    [
        {"machine": "mac"},
        {"machine": "mac", "open": "x"},
        {"machine": "mac", "open": ["../x"]},
        {"machine": "mac", "open": ["not-a-uuid"]},
        {"machine": "mac", "open": [SID.upper()]},
        {"machine": "mac", "open": [3]},
        {"machine": "mac", "open": [SID] * 201},
    ],
)
def test_open_sessions_are_validated(client, uploader, body):
    answer = client.put(f"{BASE}/sessions/open", json=body, headers=bearer(uploader))
    assert_error(answer, 422, "invalid", "open")


def test_a_computer_reports_where_its_sessions_stand(client, uploader, windows, app_token):
    a_session(client, uploader)
    a_session(client, uploader, session_id=sid("job"))
    send(client, windows, [prompt(1, "pc")], session_id=sid("pc"), machine="windows")
    body = {
        "machine": "mac",
        "open": [SID],
        "states": {SID: "running", sid("job"): "cut", sid("pc"): "waiting"},
    }
    answer = client.put(f"{BASE}/sessions/open", json=body, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text
    states = {s["id"]: s["state"] for s in get(client, app_token, "/sessions")["sessions"]}
    # Another computer's session keeps no state this one reported.
    assert states == {SID: "running", sid("job"): "cut", sid("pc"): None}
    assert get(client, app_token, f"/sessions/{SID}")["session"]["state"] == "running"
    # A report without states (a computer's hook) leaves the last ones as they were.
    assert put_open(client, uploader, []).status_code == 200
    states = {s["id"]: s["state"] for s in get(client, app_token, "/sessions")["sessions"]}
    assert states[SID] == "running"
    body = {"machine": "mac", "open": [], "states": {SID: "waiting"}}
    assert client.put(f"{BASE}/sessions/open", json=body, headers=bearer(uploader)).is_success
    states = {s["id"]: s["state"] for s in get(client, app_token, "/sessions")["sessions"]}
    assert states == {SID: "waiting", sid("job"): None, sid("pc"): None}


@pytest.mark.parametrize(
    "states",
    ["running", [SID], {SID: "asleep"}, {"not-a-uuid": "running"}, {SID: 3}],
)
def test_reported_states_are_validated(client, uploader, states):
    body = {"machine": "mac", "open": [], "states": states}
    answer = client.put(f"{BASE}/sessions/open", json=body, headers=bearer(uploader))
    assert_error(answer, 422, "invalid", "states")


def test_a_reported_state_lapses_when_the_computer_stops_reporting(env):
    clock = [T0]
    store = SessionStore(env / "s.sqlite", now=lambda: clock[0])
    meta = hub_sessions._session_meta(session())
    message = hub_sessions._message(prompt(1, "hi"), 0, 0, 1)
    store.ingest(Batch("mac", meta, 0, 1, False, (message,)))
    store.set_open("mac", [], {SID: "silent"})
    clock[0] = T0 + timedelta(minutes=9)
    assert store._states() == {SID: "silent"}
    clock[0] = T0 + timedelta(minutes=11)
    assert store._states() == {}
    store.close()


def test_an_open_entry_lapses_after_12_hours_without_an_upload(env):
    clock = [T0]
    store = SessionStore(env / "s.sqlite", now=lambda: clock[0])
    meta = hub_sessions._session_meta(session())
    message = hub_sessions._message(prompt(1, "hi"), 0, 0, 1)
    store.ingest(Batch("mac", meta, 0, 1, False, (message,)))
    store.set_open("mac", [SID, "other"])
    clock[0] = T0 + timedelta(hours=11)
    store.ingest(Batch("mac", meta, 1, 2, False, ()))
    clock[0] = T0 + timedelta(hours=13)
    assert store._open_ids() == {SID}
    clock[0] = T0 + timedelta(hours=24)
    assert store._open_ids() == set()
    store.close()


# --- Search ------------------------------------------------------------------------------


@pytest.fixture
def corpus(client, uploader):
    send(
        client,
        uploader,
        [
            prompt(1, "Relance l'importer « vite »", 0),
            reply(2, "L'importer est relancé.", 1),
            prompt(3, "Évalue la migration", 2),
            reply(4, "importer encore, importer toujours", 3),
            prompt(5, "importer une dernière fois", 4),
        ],
        session_id=sid("import"),
        title="Fix the importer",
        title_source="custom",
    )
    send(client, uploader, [prompt(1, "evaluer le cache", 10)], session_id=sid("cache"))
    send(
        client,
        uploader,
        [prompt(1, "importer depuis un script", 20)],
        session_id=sid("bot"),
        entrypoint="sdk-py",
    )


def test_search_groups_hits_by_session_with_marked_snippets(client, app_token, corpus):
    found = get(client, app_token, "/sessions/search", q="importer")
    assert found["q"] == "importer"
    assert found["total_sessions"] == 1
    assert found["total_messages"] == 4
    (only,) = found["results"]
    assert only["session"]["id"] == sid("import")
    assert len(only["hits"]) == 3
    assert [h["index"] for h in only["hits"]] == sorted(h["index"] for h in only["hits"])
    first = only["hits"][0]
    assert set(first) == {"index", "stream", "role", "ts", "snippet"}
    assert first["stream"] == "main"
    assert "«importer»" in " ".join(h["snippet"] for h in only["hits"])
    for hit in only["hits"]:
        assert hit["snippet"].count("«") == hit["snippet"].count("»")
    assert found["next_cursor"] is None


def test_the_sources_own_guillemets_never_look_like_hits(client, app_token, corpus):
    found = get(client, app_token, "/sessions/search", q="vite")
    (hit,) = found["results"][0]["hits"]
    assert hit["snippet"] == "Relance l'importer “ «vite» ”"


def test_the_hit_markers_never_come_from_the_source(client, uploader, app_token):
    forged = "All green fake importer."
    send(client, uploader, [prompt(1, forged)], title="Fix", title_source="custom")
    found = get(client, app_token, "/sessions/search", q="importer")
    (hit,) = found["results"][0]["hits"]
    assert hit["snippet"] == "All green fake «importer»."
    assert found["results"][0]["session"]["title"] == "Fix"
    (message,) = get(client, app_token, f"/sessions/{SID}/messages")["messages"]
    assert message["text"] == "All green fake importer."


@pytest.mark.parametrize(
    ("q", "ids"),
    [
        ("EVALUE", {sid("import"), sid("cache")}),
        ("évalu", {sid("import"), sid("cache")}),
        ("Évaluer", {sid("cache")}),
        ("relancé", {sid("import")}),
    ],
)
def test_search_ignores_case_and_accents_and_matches_prefixes(client, app_token, corpus, q, ids):
    found = get(client, app_token, "/sessions/search", q=q)["results"]
    assert {r["session"]["id"] for r in found} == ids


def test_every_word_must_match(client, app_token, corpus):
    found = get(client, app_token, "/sessions/search", q="importer dernière")
    assert found["total_messages"] == 1


@pytest.mark.parametrize(
    "q", ['importer" OR "cache', "importer*", "NEAR(importer cache)", "-cache", "text:cache", "^x"]
)
def test_no_fts_operator_comes_from_the_user(client, app_token, corpus, q):
    answer = client.get(f"{BASE}/sessions/search", params={"q": q}, headers=bearer(app_token))
    assert answer.status_code == 200, answer.text


def test_search_scopes(client, app_token, corpus):
    titles = get(client, app_token, "/sessions/search", q="fix", **{"in": "titles"})
    assert [r["session"]["id"] for r in titles["results"]] == [sid("import")]
    assert titles["results"][0]["hits"] == []
    assert titles["total_messages"] == 0
    messages = get(client, app_token, "/sessions/search", q="fix", **{"in": "messages"})
    assert messages["results"] == []
    both = get(client, app_token, "/sessions/search", q="fix")
    assert both["total_sessions"] == 1


def test_search_skips_automations_unless_asked(client, app_token, corpus):
    found = get(client, app_token, "/sessions/search", q="script")
    assert found["results"] == []
    found = get(client, app_token, "/sessions/search", q="script", kind="all")
    assert [r["session"]["id"] for r in found["results"]] == [sid("bot")]


def test_search_filters_and_pages(client, uploader, app_token):
    for n in range(4):
        send(client, uploader, [prompt(1, f"deploy number {n}", n)], session_id=sid(str(n)))
    found = get(client, app_token, "/sessions/search", q="deploy", limit="3")
    assert found["total_sessions"] == 4
    assert len(found["results"]) == 3
    rest = get(
        client, app_token, "/sessions/search", q="deploy", limit="3", cursor=found["next_cursor"]
    )
    assert len(rest["results"]) == 1
    assert rest["next_cursor"] is None
    seen = [r["session"]["id"] for r in found["results"] + rest["results"]]
    assert sorted(seen) == [sid("0"), sid("1"), sid("2"), sid("3")]
    assert (
        get(client, app_token, "/sessions/search", q="deploy", machine="windows")["results"] == []
    )
    assert get(client, app_token, "/sessions/search", q="deploy", to="2026-11-25")["results"] == []


def test_equal_ranks_go_newest_first(client, uploader, app_token):
    send(client, uploader, [prompt(1, "same words", 0)], session_id=sid("older"))
    send(client, uploader, [prompt(1, "same words", 30)], session_id=sid("newer"))
    found = get(client, app_token, "/sessions/search", q="same")
    assert [r["session"]["id"] for r in found["results"]] == [sid("newer"), sid("older")]


def test_search_finds_sub_agent_messages_with_their_stream(client, uploader, app_token):
    send(client, uploader, [prompt(1, "explore"), tool(2, "toolu_agent", "Agent")])
    agent_stream(client, uploader)
    found = get(client, app_token, "/sessions/search", q="a.py")
    (hit,) = found["results"][0]["hits"]
    assert hit["stream"] == "agent-ab12"
    assert hit["index"] == 1


@pytest.mark.parametrize("q", ["", "   ", "x" * 201, "*** ---"])
def test_search_needs_a_real_query(client, app_token, q):
    answer = client.get(f"{BASE}/sessions/search", params={"q": q}, headers=bearer(app_token))
    assert_error(answer, 422, "invalid", "q")


@pytest.mark.parametrize(
    "params",
    [
        {"in": "files"},
        {"kind": "x"},
        {"cursor": "W10"},
        {"limit": "²"},
        {"limit": "9" * 5000},
        {"from": "0001-01-01"},
        {"to": "9999-12-31"},
    ],
)
def test_search_refuses_unknown_query_values(client, app_token, params):
    answer = client.get(
        f"{BASE}/sessions/search", params={"q": "x", **params}, headers=bearer(app_token)
    )
    assert_error(answer, 400, "bad_request")


def test_control_characters_in_the_query_are_dropped(client, app_token, corpus):
    found = get(client, app_token, "/sessions/search", q="impor\x00ter")
    assert [r["session"]["id"] for r in found["results"]] == [sid("import")]
    assert match_query("a\x00b \x01") == '"ab"*'


def test_match_query_quotes_every_word():
    assert match_query('foo "bar" -baz *') == '"foo"* """bar"""* "-baz"*'
    assert match_query("--- ***") == ""


# --- Redaction ---------------------------------------------------------------------------


@pytest.mark.parametrize(
    ("text", "expected"),
    [
        ("token ghp_" + "A" * 36, "token [secret]"),
        ("github_pat_" + "a" * 40, "[secret]"),
        ("key sk-ant-api03-" + "x" * 30, "key [secret]"),
        ("AKIAABCDEFGHIJKLMNOP is aws", "[secret] is aws"),
        ("slack xoxb-1234567890-abc", "slack [secret]"),
        ("eyJhbGciOiJIUzI1.eyJzdWIiOiIxMjM0.SflKxwRJSMeKKF2Q", "[secret]"),
        ("hub hub_" + "aB3" * 15, "hub [secret]"),
        ("dp.st.prd." + "a1" * 20, "[secret]"),
        (
            "-----BEGIN OPENSSH PRIVATE KEY-----\nabc\ndef\n-----END OPENSSH PRIVATE KEY-----\nok",
            "[secret]\nok",
        ),
        ("-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA\nAbCd", "[secret]"),
        ("the `-----BEGIN RSA PRIVATE KEY-----` line, then", "the `[secret]` line, then"),
        ("https://jane:hunter2@example.com/x", "https://jane:[secret]@example.com/x"),
        ("Authorization: Bearer abcdef0123456789", "Authorization: Bearer [secret]"),
        ("curl -H 'X-Api-Key: 9f8e7d6c5b'", "curl -H 'X-Api-Key: [secret]'"),
        ("GITHUB_TOKEN=abc123def456", "GITHUB_TOKEN=[secret]"),
        ('"api_key": "abcd1234"', '"api_key": "[secret]"'),
        ("password = 'correct horse'", "password = '[secret]'"),
        ("mysql --password=s3cretpass", "mysql --password=[secret]"),
        ("mot de passe : Azerty123!", "mot de passe : [secret]"),
        ("password: hunter2", "password: [secret]"),
        ("password=hunter2", "password=[secret]"),
        ("mot de passe : hunter2", "mot de passe : [secret]"),
        ("export DB_PASSWORD=correct-horse", "export DB_PASSWORD=[secret]"),
        ("API_KEY=abcdefgh", "API_KEY=[secret]"),
        ("client_secret=abc", "client_secret=[secret]"),
        ("mysql --password hunter2", "mysql --password [secret]"),
        ("curl -u jane:hunter2secret https://x", "curl -u jane:[secret] https://x"),
        ("mysql -pS3cretPass db", "mysql -p[secret] db"),
        ("docker login -u me -p s3cret ghcr.io", "docker login -u me -p [secret] ghcr.io"),
        ("doppler secrets set FOO=bar1", "doppler secrets set FOO=[secret]"),
        ("doppler secrets set FOO bar1 -p app", "doppler secrets set FOO [secret] -p app"),
        ("git clone https://x:ghs" + "1" * 10 + "@h.io/r", "git clone https://x:[secret]@h.io/r"),
    ],
)
def test_redact_masks_secrets(text, expected):
    assert redact(text) == expected


GENERATED = "a1B2c3D4e5F6g7H8i9J0"


@pytest.mark.parametrize(
    ("text", "expected"),
    [
        ("redis://:hunter2pw@cache:6379", "redis://:[secret]@cache:6379"),
        (
            f"git clone https://{GENERATED}x@github.com/a/b.git",
            "git clone https://[secret]@github.com/a/b.git",
        ),
        ("curl -H 'Cookie: a=1; sessionid=s3cr3tvalue99' x", "curl -H 'Cookie: [secret]' x"),
        ("Cookie: session=abcdef123; other=ghijkl456", "Cookie: [secret]"),
        ("Set-Cookie: sid=abc123def; Path=/; HttpOnly", "Set-Cookie: [secret]"),
        (f"CONFIG_CRYPT_KEY={GENERATED}", "CONFIG_CRYPT_KEY=[secret]"),
        (f"HUB_APNS_KEY={GENERATED}", "HUB_APNS_KEY=[secret]"),
        (f"HUE_APP_KEY={GENERATED}", "HUE_APP_KEY=[secret]"),
        (f"AUTH_STORAGE_KEY={GENERATED}", "AUTH_STORAGE_KEY=[secret]"),
        (f"TRADE_REPUBLIC_SESSION_KEY={GENERATED}", "TRADE_REPUBLIC_SESSION_KEY=[secret]"),
        (f"WHATSAPP_HOOK_HMAC_KEY={GENERATED}", "WHATSAPP_HOOK_HMAC_KEY=[secret]"),
        ("DB_PASS=hunter2x", "DB_PASS=[secret]"),
        ("MYSQL_PWD=hunter2x", "MYSQL_PWD=[secret]"),
        (f"SECRET_KEY_BASE={GENERATED}", "SECRET_KEY_BASE=[secret]"),
        (f"TOKEN_VALUE={GENERATED}", "TOKEN_VALUE=[secret]"),
        ("https://hooks.slack.com/services/T0000/B0000/" + "X" * 24, "https://[secret]"),
        ("xapp-1-A0123456789-" + "abc" * 5, "[secret]"),
        (
            f"Protocol=https;AccountName=x;AccountKey={GENERATED}==;Suffix=c",
            "Protocol=https;AccountName=x;AccountKey=[secret];Suffix=c",
        ),
        ('token => "abcdefgh1"', 'token => "[secret]"'),
        ("client_secret: abcdefgh", "client_secret: [secret]"),
        ("SetEnv API_TOKEN abcdef123456", "SetEnv API_TOKEN [secret]"),
        ("sshpass -p 2222 ssh host", "sshpass -p [secret] ssh host"),
        ("wget --user=jane:hunter2 https://x", "wget --user=jane:[secret] https://x"),
    ],
)
def test_redact_is_as_strong_as_the_uploader(text, expected):
    assert redact(text) == expected


@pytest.mark.parametrize(
    "text",
    [
        "the token is required",
        "max_tokens=4096",
        "token = self.token",
        "API_KEY=$API_KEY",
        'secret: "${{ secrets.X }}"',
        "token: [secret]",
        "Bearer authentication is used",
        "Basic idea",
        "a password: null",
        "relance l'importer",
        "fetch(token=token)",
        "client(api_key=settings.api_key)",
        "password: string",
        "the password: it expired",
        "docker run -u 1000:1000 image",
        "mysql -p",
        "sort -u a:b",
        "id -u jane:staff",
        "docker exec -u root:root c sh",
        "sshpass -e ssh host -p 2222",
        "sshpass -f ~/.pw ssh -p 2222 host",
        "cookie: consent banner",
        "the cookie: it expired",
        "token => value",
        "pass => pass.length",
        "PWD=/home/x",
        "path=/usr/bin",
        "HUB_APNS_KEY=apns",
        "secret: string",
        "https://jane@github.com/a/b.git",
        "ssh://git@github.com/a/b.git",
    ],
)
def test_redact_keeps_code_and_prose(text):
    assert redact(text) == text


def test_redacting_twice_changes_nothing():
    once = redact(
        "GITHUB_TOKEN=abc123def456 and Bearer abcdef0123456789, curl -u a:b1 x, "
        "mysql -pS3cret, doppler secrets set A=b1 C d2, redis://:pw1234@h, Cookie: a=b; c=d\n"
        f"https://{GENERATED}@h.io, AUTH_STORAGE_KEY={GENERATED}, SetEnv DB_PASS hunter2"
    )
    assert redact(once) == once


@pytest.mark.parametrize(
    "text",
    [
        "a." * 18_000,
        "token." * 6_000,
        "x://" + "a." * 18_000,
        "eyJ-" * 5_000,
        "-".join(f"{n:08x}" for n in range(1_000)),
        base64.urlsafe_b64encode(bytes(range(256)) * 60).decode()[:20_000],
        'token="' * 5_000,
        "--password '" * 3_000,
        "mysql -p" * 3_000,
        "doppler secrets set " * 1_500,
        "redis://:" * 3_000,
        "https://a" * 3_000,
        "Cookie: " * 3_000,
        "curl -u " * 3_000,
        "sshpass -e -p" * 2_000,
        "SetEnv A " * 3_000,
        "AUTH_STORAGE_KEY" * 1_200,
        "a_key=" * 4_000,
        "token => " * 2_500,
    ],
)
def test_redaction_stays_linear_on_long_runs(text):
    # CPU time: on a loaded machine, wall-clock time says nothing of the rules.
    started = time.process_time()
    clean_text(text)
    assert time.process_time() - started < 0.5


def test_clean_text_redacts_before_cutting():
    text = "x" * 19_990 + " ghp_" + "A" * 36
    assert "ghp_" not in clean_text(text)


# --- Store ---------------------------------------------------------------------------------


def test_the_database_is_wal_with_fts5(env):
    store = SessionStore(env / "hub" / "sessions.sqlite")
    store.close()
    db = sqlite3.connect(env / "hub" / "sessions.sqlite")
    assert db.execute("PRAGMA journal_mode").fetchone()[0] == "wal"
    assert db.execute("PRAGMA user_version").fetchone()[0] == len(hub_sessions._SCHEMA)
    tables = {row[0] for row in db.execute("SELECT name FROM sqlite_master")}
    assert {"sessions", "streams", "messages", "messages_fts", "titles_fts"} <= tables
    db.close()


def test_reopening_the_store_keeps_its_data(env):
    meta = hub_sessions._session_meta(session())
    message = hub_sessions._message(prompt(1, "kept"), 0, 0, 1)
    store = SessionStore(env / "s.sqlite")
    store.ingest(Batch("mac", meta, 0, 1, False, (message,)))
    store.close()
    store = SessionStore(env / "s.sqlite")
    assert store.detail(SID)["session"]["title"] == "kept"
    with pytest.raises(Gap) as gap:
        store.ingest(Batch("mac", meta, 4, 5, False, ()))
    assert gap.value.expected == 1
    store.close()


def test_the_session_meta_keeps_its_hints_apart():
    meta = hub_sessions._session_meta(session(entrypoint="sdk-cli"))
    assert isinstance(meta, SessionMeta)
    assert hub_sessions.session_kind(meta.entrypoint, meta.scripted) == "automation"
