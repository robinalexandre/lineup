"""A session rewound to a message and forked from it, seen from the apps
(hub_session_rewind.py, docs/hub-api.md §8.25): everything goes through the session's own
computer, a restore needs a trusted device, a confirmation and the list the user saw, nothing runs
while the session works, an agent or a runner that cannot is refused in words, and the lines of
the rewound conversation are no longer listed."""

from __future__ import annotations

import threading
import time

import pytest
import test_hub_sessions_remote as base
from test_hub_sessions_remote import BASE, bearer, code_of, get, poll, web_and_untrusted

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

SESSION = "11111111-2222-3333-4444-555555555555"
STRANGER = "99999999-2222-3333-4444-555555555555"
U1 = "aaaaaaaa-0000-4000-8000-000000000001"
U2 = "aaaaaaaa-0000-4000-8000-000000000003"
DIGEST = "d" * 64
CLAUDE = {
    "id": "claude",
    "installed": True,
    "supports": {"rewind": True},
    "models": [],
    "efforts": [],
}
CODEX = {"id": "codex", "installed": True, "supports": {"rewind": False}}


def conversation(client, uploader, session_id=SESSION, agent=None, branch=None):
    """Four messages of the main transcript, the two prompts carrying their ids."""
    rows = [
        (1, "user", "prompt", "Fix the importer", U1),
        (2, "assistant", "text", "Done.", None),
        (3, "user", "prompt", "Now the exporter", U2),
        (4, "assistant", "text", "Exported.", None),
    ]
    session = {"id": session_id, "stream": "main", "cwd": "/Users/x/dev/widgets"}
    session.update({"repo": "widgets", "entrypoint": "cli"})
    if agent:
        session["coding_agent"] = agent
    if branch:
        session["branch"] = branch
    body = {
        "machine": "mac",
        "session": session,
        "from_line": 0,
        "to_line": len(rows),
        "messages": [
            {
                "line": line,
                "role": role,
                "kind": kind,
                "text": text,
                "ts": f"2026-12-19T10:0{line}:00Z",
                **({"uuid": uuid} if uuid else {}),
            }
            for line, role, kind, text, uuid in rows
        ],
    }
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text


@pytest.fixture(autouse=True)
def the_session(client, uploader):
    conversation(client, uploader)


def beat(client, runner, version="1.23", rewind="on", files="on", agents=(CLAUDE,)):
    extra = {"rewind": rewind, "rewind_files": files, "version": version, "agents": list(agents)}
    return poll(client, runner, **extra)


def turned_on(client, app_token, runner):
    """The computer turned on in the app, its runner of 1.23 seen polling."""
    base.switch(client, app_token)
    beat(client, runner)


def requests_of(answer):
    return answer["rewind_requests"]


def call(client, token, runner, path, body, answer=None, route="rewind-requests", headers=None):
    """The app's request in a thread, the runner taking it and answering ``answer`` (a dict, or
    None to leave it unanswered). Returns the app's response and what the runner was given."""
    got: dict = {}

    def app():
        got["response"] = client.post(
            f"{BASE}{path}", json=body, headers={**bearer(token), **(headers or {})}
        )

    thread = threading.Thread(target=app)
    thread.start()
    taken: list = []
    for _ in range(100):
        taken = requests_of(beat(client, runner))
        if taken or not thread.is_alive():
            break
        time.sleep(0.05)
    if taken and answer is not None:
        done = client.post(
            f"{BASE}/sessions/remote/runner/{route}/{taken[0]['id']}",
            json={"machine": "mac", **answer},
            headers=bearer(runner),
        )
        assert done.status_code == 200, done.text
    thread.join(timeout=60)
    return got["response"], (taken[0] if taken else None)


ROUTE = f"/sessions/{SESSION}/rewind"
LISTING = {
    "busy": None,
    "files": "ok",
    "checkpoint": {"n": 2, "at": 1_766_000_000},
    "changes": [
        {"path": "a.txt", "action": "restore"},
        {"path": "made.txt", "action": "delete"},
        {"path": "../etc/passwd", "action": "restore"},
        {"path": "x", "action": "burn"},
        "no",
    ],
    "total": 4,
    "digest": DIGEST,
}


def test_the_feature_is_listed_and_a_message_carries_its_id(client, app_token):
    assert "sessions_rewind" in get(client, app_token, "/about")["features"]
    shown = get(client, app_token, f"/sessions/{SESSION}/messages")["messages"]
    assert [m["uuid"] for m in shown if m["role"] == "user"] == [U1, U2]
    assert all(m["uuid"] is None for m in shown if m["role"] == "assistant")


def test_a_preview_asks_the_runner_and_checks_its_list_again(client, app_token, runner):
    beat(client, runner)
    response, taken = call(
        client,
        app_token,
        runner,
        ROUTE + "/preview",
        {"message_uuid": U2},
        {"result": "done", "data": LISTING},
    )
    assert response.status_code == 200, response.text
    assert taken["op"] == "preview" and taken["message_uuid"] == U2
    found = response.json()
    assert found["busy"] is None and found["files"] == "ok" and found["digest"] == DIGEST
    assert found["checkpoint"] == {"n": 2, "at": 1_766_000_000} and found["total"] == 4
    assert found["changes"] == [
        {"path": "a.txt", "action": "restore"},
        {"path": "made.txt", "action": "delete"},
    ]


def test_a_list_without_a_digest_is_not_shown_as_one_to_confirm(client, app_token, runner):
    beat(client, runner)
    response, _ = call(
        client,
        app_token,
        runner,
        ROUTE + "/preview",
        {"message_uuid": U2},
        {"result": "done", "data": {**LISTING, "digest": "nope"}},
    )
    assert response.json()["files"] == "none" and response.json()["changes"] == []


def test_a_preview_of_a_session_with_a_message_waiting_says_it_works(client, app_token, runner):
    turned_on(client, app_token, runner)
    sent = base.send(client, app_token, session_id=SESSION)
    assert sent.status_code == 201, sent.text
    response, _ = call(
        client,
        app_token,
        runner,
        ROUTE + "/preview",
        {"message_uuid": U2},
        {"result": "done", "data": {**LISTING, "busy": None}},
    )
    assert response.status_code == 200, response.text
    assert response.json()["busy"] == "running"


def test_a_message_that_is_not_an_id_is_refused_before_the_runner(client, app_token, runner):
    beat(client, runner)
    for body in ({}, {"message_uuid": "../x"}, {"message_uuid": 5}, {"message_uuid": U2 + "0"}):
        for path in (ROUTE + "/preview", ROUTE):
            found = client.post(f"{BASE}{path}", json=body, headers=bearer(app_token))
            assert found.status_code == 422, (path, body)
    assert requests_of(beat(client, runner)) == []


def test_a_rewind_goes_to_the_runner_and_hides_what_the_conversation_left(
    client, app_token, runner
):
    beat(client, runner)
    response, taken = call(
        client,
        app_token,
        runner,
        ROUTE,
        {"message_uuid": U2},
        {"result": "done", "data": {"restored": 0, "undo": None}},
    )
    assert response.status_code == 200, response.text
    assert taken["op"] == "rewind" and taken["message_uuid"] == U2
    assert taken["restore_files"] is False and "digest" not in taken
    assert response.json() == {
        "session_id": SESSION,
        "message_uuid": U2,
        "restored": 0,
        "undo": None,
    }
    shown = get(client, app_token, f"/sessions/{SESSION}/messages")["messages"]
    assert [m["text"] for m in shown] == ["Fix the importer", "Done."]


def test_a_message_sent_after_a_rewind_is_listed_after_what_stayed(
    client, app_token, runner, uploader
):
    beat(client, runner)
    call(client, app_token, runner, ROUTE, {"message_uuid": U2}, {"result": "done", "data": {}})
    body = {
        "machine": "mac",
        "session": {"id": SESSION, "stream": "main", "cwd": "/Users/x/dev/widgets"},
        "from_line": 4,
        "to_line": 5,
        "messages": [
            {
                "line": 5,
                "role": "user",
                "kind": "prompt",
                "text": "Now the exporter, in CSV",
                "ts": "2026-12-19T10:09:00Z",
                "uuid": "aaaaaaaa-0000-4000-8000-000000000009",
            }
        ],
    }
    assert (
        client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader)).status_code
        == 200
    )
    shown = get(client, app_token, f"/sessions/{SESSION}/messages")["messages"]
    assert [m["text"] for m in shown] == ["Fix the importer", "Done.", "Now the exporter, in CSV"]


def test_putting_files_back_needs_a_confirmation_the_digest_and_a_trusted_device(
    client, app_token, runner
):
    beat(client, runner)
    body = {"message_uuid": U2, "restore_files": True, "digest": DIGEST, "confirmed": True}
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        assert client.post(f"{BASE}{ROUTE}", json=body, headers=bearer(token)).status_code == 403
    for bad in (
        {"confirmed": False},
        {"digest": "short"},
        {"digest": None},
        {"restore_files": "yes"},
    ):
        found = client.post(f"{BASE}{ROUTE}", json={**body, **bad}, headers=bearer(app_token))
        assert found.status_code == 422, bad
    assert requests_of(beat(client, runner)) == []


def test_a_restore_carries_the_digest_and_brings_back_the_undo(client, app_token, runner):
    beat(client, runner)
    undo = {
        "n": 7,
        "changes": [{"path": "a.txt", "action": "restore"}],
        "total": 1,
        "digest": "e" * 64,
    }
    response, taken = call(
        client,
        app_token,
        runner,
        ROUTE,
        {"message_uuid": U2, "restore_files": True, "digest": DIGEST, "confirmed": True},
        {"result": "done", "data": {"restored": 3, "undo": undo}},
    )
    assert response.status_code == 200, response.text
    assert taken["restore_files"] is True and taken["digest"] == DIGEST
    assert response.json()["restored"] == 3 and response.json()["undo"] == undo


def test_the_undo_goes_back_to_the_checkpoint_it_was_given(client, app_token, runner):
    beat(client, runner)
    path = ROUTE + "/undo"
    body = {"checkpoint": 7, "digest": "e" * 64, "confirmed": True}
    web, untrusted = web_and_untrusted(client)
    assert client.post(f"{BASE}{path}", json=body, headers=bearer(web)).status_code == 403
    for bad in ({"checkpoint": 0}, {"checkpoint": "7"}, {"digest": 1}, {"confirmed": False}):
        found = client.post(f"{BASE}{path}", json={**body, **bad}, headers=bearer(app_token))
        assert found.status_code == 422, bad
    response, taken = call(
        client,
        app_token,
        runner,
        path,
        body,
        {"result": "done", "data": {"restored": 1, "undo": None}},
    )
    assert response.status_code == 200, response.text
    assert taken["op"] == "restore" and taken["checkpoint"] == 7 and taken["digest"] == "e" * 64


def test_nothing_is_asked_while_the_session_has_a_message_waiting_or_running(
    client, app_token, runner
):
    turned_on(client, app_token, runner)
    beat(client, runner)
    base.send(client, app_token, session_id=SESSION)
    body = {"message_uuid": U2}
    assert code_of(client.post(f"{BASE}{ROUTE}", json=body, headers=bearer(app_token)), 409) == (
        "session_busy"
    )
    undo = {"checkpoint": 1, "digest": DIGEST, "confirmed": True}
    found = client.post(f"{BASE}{ROUTE}/undo", json=undo, headers=bearer(app_token))
    assert code_of(found, 409) == "session_busy"
    assert requests_of(beat(client, runner)) == []


def test_the_runners_refusals_become_the_apps_errors(client, app_token, runner):
    beat(client, runner)
    cases = {
        "off": (409, "rewind_off"),
        "files_off": (409, "files_off"),
        "not_found": (404, "message_not_found"),
        "not_prompt": (422, "not_a_prompt"),
        "first_message": (409, "first_message"),
        "running": (409, "session_busy"),
        "open_elsewhere": (409, "open_elsewhere"),
        "no_checkpoint": (409, "no_checkpoint"),
        "changed": (409, "changed"),
        "undo_failed": (409, "undo_failed"),
        "failed": (502, "failed"),
    }
    for code, (status, name) in cases.items():
        response, _ = call(
            client,
            app_token,
            runner,
            ROUTE,
            {"message_uuid": U2},
            {"result": "refused", "code": code},
        )
        assert code_of(response, status) == name, code
    shown = get(client, app_token, f"/sessions/{SESSION}/messages")["messages"]
    assert len(shown) == 4, "a refused rewind hides nothing"


def test_an_agent_that_cannot_rewind_or_a_runner_that_is_too_old_is_refused_in_words(
    client, app_token, uploader, runner
):
    body = {"message_uuid": U2}
    other = "22222222-2222-3333-4444-555555555555"
    conversation(client, uploader, other, agent="codex")
    beat(client, runner, agents=(CLAUDE, CODEX))
    found = client.post(f"{BASE}/sessions/{other}/rewind", json=body, headers=bearer(app_token))
    assert code_of(found, 409) == "agent_unsupported"
    assert "Codex" in found.json()["detail"]
    beat(client, runner, version="1.22", agents=())
    found = client.post(f"{BASE}{ROUTE}", json=body, headers=bearer(app_token))
    assert code_of(found, 409) == "runner_too_old"
    stranger = client.post(
        f"{BASE}/sessions/{STRANGER}/rewind", json=body, headers=bearer(app_token)
    )
    assert stranger.status_code == 404


def test_nothing_is_asked_while_the_computers_switch_is_off(client, app_token, runner):
    beat(client, runner, rewind="off")
    found = client.post(
        f"{BASE}{ROUTE}/preview", json={"message_uuid": U2}, headers=bearer(app_token)
    )
    assert code_of(found, 409) == "rewind_off"
    assert requests_of(beat(client, runner, rewind="off")) == []


def test_a_request_nobody_answers_times_out(client, app_token, runner, monkeypatch):
    from lineup_agent import hub_session_rewind as hub_rewind

    monkeypatch.setattr(hub_rewind, "APP_WAIT", 1)
    beat(client, runner)
    response, taken = call(client, app_token, runner, ROUTE, {"message_uuid": U2}, answer=None)
    assert taken is not None and code_of(response, 504) == "runner_timeout"
    assert len(get(client, app_token, f"/sessions/{SESSION}/messages")["messages"]) == 4


def test_one_runner_cannot_answer_for_another_computer_or_with_junk(client, app_token, runner):
    beat(client, runner)
    path = f"{BASE}/sessions/remote/runner/rewind-requests"
    other = client.post(
        f"{path}/rw_{'0' * 16}", json={"machine": "pc", "result": "done"}, headers=bearer(runner)
    )
    assert other.status_code == 422
    bad = client.post(
        f"{path}/rw_{'0' * 16}", json={"machine": "mac", "result": "maybe"}, headers=bearer(runner)
    )
    assert bad.status_code == 422
    unknown = client.post(
        f"{path}/nope", json={"machine": "mac", "result": "done"}, headers=bearer(runner)
    )
    assert unknown.status_code == 404


# --- Fork ------------------------------------------------------------------------------------


def fork(client, token, runner, body, answer=None):
    return call(
        client, token, runner, f"/sessions/{SESSION}/fork", {"message_uuid": U2, **body}, answer
    )


def queued_starts(client, runner):
    return [c for c in beat(client, runner)["commands"] if c["kind"] == "start"]


def test_a_fork_checks_the_point_then_starts_a_session_from_it_in_the_same_folder(
    client, app_token, runner
):
    turned_on(client, app_token, runner)
    response, taken = fork(client, app_token, runner, {}, {"result": "done", "data": {}})
    assert response.status_code == 201, response.text
    assert taken["op"] == "fork" and taken["message_uuid"] == U2
    found = response.json()
    assert found["forked_from"] == SESSION and found["command"]["session_id"] != SESSION
    (start,) = queued_starts(client, runner)
    assert start["fork"] == {"session_id": SESSION, "message_uuid": U2}
    assert start["text"] == "Now the exporter" and start["repo"] == "widgets"
    assert start["branch"] is None and "base" not in start


def test_a_fork_in_a_new_worktree_names_its_branch_and_a_message_of_its_own(
    client, app_token, runner
):
    turned_on(client, app_token, runner)
    body = {"where": "worktree", "branch": "feat/other-way", "text": "Use CSV instead"}
    response, _ = fork(client, app_token, runner, body, {"result": "done", "data": {}})
    assert response.status_code == 201, response.text
    (start,) = queued_starts(client, runner)
    assert start["branch"] == "feat/other-way" and start["text"] == "Use CSV instead"
    assert start["fork"]["message_uuid"] == U2


def test_a_fork_is_checked_before_anything_is_asked_of_the_runner(client, app_token, runner):
    turned_on(client, app_token, runner)
    web, untrusted = web_and_untrusted(client)
    path = f"{BASE}/sessions/{SESSION}/fork"
    for token in (web, untrusted):
        found = client.post(path, json={"message_uuid": U2}, headers=bearer(token))
        assert found.status_code == 403
    for body in (
        {"message_uuid": U2, "where": "elsewhere"},
        {"message_uuid": U2, "where": "worktree"},
        {"message_uuid": U2, "where": "worktree", "branch": "-b"},
        {"message_uuid": U2, "where": "same", "branch": "feat/x"},
        {"message_uuid": U2, "text": ""},
        {"message_uuid": "x"},
    ):
        found = client.post(path, json=body, headers=bearer(app_token))
        assert found.status_code == 422, body
    unknown = client.post(
        path,
        json={"message_uuid": "bbbbbbbb-0000-4000-8000-000000000001"},
        headers=bearer(app_token),
    )
    assert unknown.status_code == 404
    assert requests_of(beat(client, runner)) == []


def test_a_fork_the_runner_refuses_starts_nothing(client, app_token, runner):
    turned_on(client, app_token, runner)
    response, _ = fork(
        client, app_token, runner, {}, {"result": "refused", "code": "first_message"}
    )
    assert code_of(response, 409) == "first_message"
    assert queued_starts(client, runner) == []


def test_a_fork_of_an_agent_that_cannot_is_refused_in_words(client, app_token, uploader, runner):
    turned_on(client, app_token, runner)
    other = "22222222-2222-3333-4444-555555555555"
    conversation(client, uploader, other, agent="codex")
    beat(client, runner, agents=(CLAUDE, CODEX))
    found = client.post(
        f"{BASE}/sessions/{other}/fork", json={"message_uuid": U2}, headers=bearer(app_token)
    )
    assert code_of(found, 409) == "agent_unsupported"
    assert "Claude Code" in found.json()["detail"]


# --- Code that may come from a fork ----------------------------------------------------------

PR_SESSION = "33333333-2222-3333-4444-555555555555"


def test_a_session_on_a_pr_branch_is_never_forked_and_nothing_is_asked_or_started(
    client, app_token, uploader, runner
):
    turned_on(client, app_token, runner)
    conversation(client, uploader, PR_SESSION, branch="pr/12/fix")
    path = f"{BASE}/sessions/{PR_SESSION}/fork"
    for extra in ({"where": "worktree", "branch": "feat/elsewhere"}, {"where": "same"}, {}):
        refused = client.post(path, json={"message_uuid": U2, **extra}, headers=bearer(app_token))
        assert code_of(refused, 409) == "fork_untrusted", extra
        assert "Start a new session instead" in refused.json()["detail"]
    assert requests_of(beat(client, runner)) == []
    assert queued_starts(client, runner) == []


def test_a_session_started_from_a_fork_pull_request_is_never_forked_either(
    client, app_token, uploader, runner
):
    turned_on(client, app_token, runner)
    conversation(client, uploader, PR_SESSION)
    store = client.app.state.hub_sessions
    with store.lock, store.db:
        store.db.execute(
            "UPDATE sessions SET source = ? WHERE id = ?", ('{"fork": true}', PR_SESSION)
        )
    found = client.post(
        f"{BASE}/sessions/{PR_SESSION}/fork", json={"message_uuid": U2}, headers=bearer(app_token)
    )
    assert code_of(found, 409) == "fork_untrusted"


def test_a_rewind_in_place_of_such_a_session_is_still_asked_of_its_runner(
    client, app_token, uploader, runner
):
    beat(client, runner)
    conversation(client, uploader, PR_SESSION, branch="pr/12/fix")
    response, taken = call(
        client,
        app_token,
        runner,
        f"/sessions/{PR_SESSION}/rewind",
        {"message_uuid": U2},
        {"result": "done", "data": {}},
    )
    assert response.status_code == 200 and taken["op"] == "rewind"
