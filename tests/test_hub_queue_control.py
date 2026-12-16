"""A session's queue controlled from the apps (hub_queue_control.py, docs/hub-api.md §8.17)."""

from __future__ import annotations

from datetime import timedelta

import test_hub_sessions_remote as base
from test_hub_sessions_remote import (
    BASE,
    RUN,
    SID,
    a_session,
    bearer,
    claim,
    code_of,
    event,
    get,
    poll,
    ready,
    send,
    web_and_untrusted,
)

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader


def post(client, token, path, body=None):
    return client.post(f"{BASE}{path}", json=body or {}, headers=bearer(token))


def waiting(client, runner):
    return [c["text"] for c in poll(client, runner)["commands"]]


def queued(client, app_token, *texts, **extra):
    return [send(client, app_token, text, **extra).json()["command"] for text in texts]


def test_the_feature_is_listed(client, app_token):
    assert "sessions_queue" in get(client, app_token, "/about")["features"]


def test_a_waiting_message_is_edited_and_the_runner_gets_the_new_text(
    client, app_token, uploader, runner
):
    a_session(client, uploader)
    ready(client, app_token, runner)
    (first,) = queued(client, app_token, "Run the tests")
    assert first["editable"] is True
    edited = post(
        client,
        app_token,
        f"/sessions/remote/commands/{first['id']}/edit",
        {"text": "Run them twice"},
    )
    assert edited.json()["command"]["text"] == "Run them twice"
    assert waiting(client, runner) == ["Run them twice"]


def test_a_message_the_computer_took_never_changes(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    (first,) = queued(client, app_token, "Run the tests")
    claim(client, runner, first["id"])
    edited = post(
        client, app_token, f"/sessions/remote/commands/{first['id']}/edit", {"text": "Other"}
    )
    assert code_of(edited, 409) == "not_queued"
    assert (
        get(client, app_token, f"/sessions/remote/commands/{first['id']}")["command"]["editable"]
        is False
    )


def test_a_requeued_message_may_be_taken_already_and_stays_as_it_is(
    client, app_token, uploader, runner
):
    a_session(client, uploader)
    ready(client, app_token, runner)
    (first,) = queued(client, app_token, "Run the tests")
    store = client.app.state.hub_sessions
    with store.lock, store.db:
        store.db.execute("UPDATE remote_commands SET attempts = 1 WHERE id = ?", (first["id"],))
    edited = post(
        client, app_token, f"/sessions/remote/commands/{first['id']}/edit", {"text": "Other"}
    )
    assert code_of(edited, 409) == "claimed"


def test_editing_needs_the_bar_sending_needs(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    (first,) = queued(client, app_token, "Run the tests")
    web, untrusted = web_and_untrusted(client)
    path = f"/sessions/remote/commands/{first['id']}"
    for token, code in ((web, "no_passkey"), (untrusted, "untrusted_pairing")):
        assert code_of(post(client, token, path + "/edit", {"text": "x"}), 403) == code
        assert (
            code_of(
                post(
                    client,
                    token,
                    "/sessions/remote/reorder",
                    {"session_id": SID, "ids": [first["id"]]},
                ),
                403,
            )
            == code
        )
        assert (
            code_of(
                post(client, token, "/sessions/remote/merge", {"ids": [first["id"], first["id"]]}),
                403,
            )
            == code
        )
        assert code_of(post(client, token, path + "/retry"), 403) == code
        assert (
            code_of(
                post(
                    client,
                    token,
                    "/sessions/remote/stop-task",
                    {"session_id": SID, "task_id": "a1"},
                ),
                403,
            )
            == code
        )
    # An uploader or a runner token never edits.
    assert code_of(post(client, runner, path + "/edit", {"text": "x"}), 403) == "forbidden"
    # A computer turned off in the app takes no edit either.
    base.switch(client, app_token, enabled=False)
    again = post(client, app_token, path + "/edit", {"text": "x"})
    assert again.status_code == 409


def test_the_waiting_messages_are_reordered(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    one, two, three = queued(client, app_token, "one", "two", "three")
    ids = [three["id"], one["id"], two["id"]]
    done = post(client, app_token, "/sessions/remote/reorder", {"session_id": SID, "ids": ids})
    assert [c["id"] for c in done.json()["commands"]] == ids
    assert waiting(client, runner) == ["three", "one", "two"]
    places = {c["id"]: c["position"] for c in done.json()["commands"]}
    assert places == {three["id"]: 1, one["id"]: 2, two["id"]: 3}
    # A list that is not the whole queue is refused: it changed meanwhile.
    short = post(client, app_token, "/sessions/remote/reorder", {"session_id": SID, "ids": ids[:2]})
    assert code_of(short, 409) == "changed"
    # A message sent after a reorder goes last.
    queued(client, app_token, "four")
    assert waiting(client, runner) == ["three", "one", "two", "four"]


def test_waiting_messages_are_merged_into_the_first(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    one, two, three = queued(client, app_token, "one", "two", "three")
    merged = post(client, app_token, "/sessions/remote/merge", {"ids": [three["id"], one["id"]]})
    command = merged.json()["command"]
    assert command["id"] == one["id"] and command["text"] == "one\n\nthree"
    assert waiting(client, runner) == ["one\n\nthree", "two"]
    gone = get(client, app_token, f"/sessions/remote/commands/{three['id']}")["command"]
    assert gone["state"] == "canceled" and gone["text"] is None and one["id"] in gone["detail"]


def test_messages_that_run_differently_are_not_merged(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    one = send(client, app_token, "one", permission_mode="plan").json()["command"]
    two = send(client, app_token, "two", permission_mode="default").json()["command"]
    refused = post(client, app_token, "/sessions/remote/merge", {"ids": [one["id"], two["id"]]})
    assert code_of(refused, 409) == "mixed"
    assert (
        code_of(post(client, app_token, "/sessions/remote/merge", {"ids": [one["id"]]}), 422)
        == "invalid"
    )


def test_a_failed_message_pauses_the_queue_behind_it_until_retry(
    client, app_token, uploader, runner
):
    a_session(client, uploader)
    ready(client, app_token, runner)
    first, second = queued(client, app_token, "first", "second", pausable=True)
    claim(client, runner, first["id"])
    event(client, runner, first["id"], "failed", detail="Claude Code ended: error")
    failed = get(client, app_token, f"/sessions/remote/commands/{first['id']}")["command"]
    assert failed["state"] == "failed" and failed["paused"] and failed["retryable"]
    assert failed["text"] == "first"
    assert waiting(client, runner) == []
    # Retry puts it back in front, the queue goes on.
    retried = post(client, app_token, f"/sessions/remote/commands/{first['id']}/retry")
    assert retried.json()["command"]["state"] == "queued"
    assert waiting(client, runner) == ["first", "second"]
    assert (
        code_of(post(client, app_token, f"/sessions/remote/commands/{first['id']}/retry"), 409)
        == "not_paused"
    )


def test_discard_drops_the_failed_message_and_frees_the_queue(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    first, second = queued(client, app_token, "first", "second", pausable=True)
    claim(client, runner, first["id"])
    event(client, runner, first["id"], "failed")
    web, untrusted = web_and_untrusted(client)
    # Discarding resumes the queue: it takes the trust Retry takes.
    path = f"/sessions/remote/commands/{first['id']}/discard"
    assert code_of(post(client, untrusted, path), 403) == "untrusted_pairing"
    assert code_of(post(client, web, path), 403) == "no_passkey"
    assert waiting(client, runner) == []
    done = post(client, app_token, path)
    command = done.json()["command"]
    assert command["paused"] is False and command["text"] is None
    assert waiting(client, runner) == ["second"]


def test_an_older_app_is_never_held_back_by_a_pause(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    (first,) = queued(client, app_token, "first", pausable=True)
    (second,) = queued(client, app_token, "second")
    claim(client, runner, first["id"])
    event(client, runner, first["id"], "failed")
    assert waiting(client, runner) == ["second"]
    assert second["editable"] is True


def test_a_failed_message_of_an_older_app_keeps_nothing(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    (first,) = queued(client, app_token, "first")
    claim(client, runner, first["id"])
    event(client, runner, first["id"], "failed")
    failed = get(client, app_token, f"/sessions/remote/commands/{first['id']}")["command"]
    assert failed["text"] is None and failed["paused"] is False and failed["retryable"] is False


def test_a_paused_message_is_forgotten_after_a_week(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    (first,) = queued(client, app_token, "first", pausable=True)
    claim(client, runner, first["id"])
    event(client, runner, first["id"], "failed")
    base.later(client, days=8)
    gone = get(client, app_token, f"/sessions/remote/commands/{first['id']}")["command"]
    assert gone["text"] is None and gone["paused"] is False and gone["retryable"] is False


def test_a_reply_cut_off_says_how(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    one, two = queued(client, app_token, "one", "two")
    claim(client, runner, one["id"])
    event(client, runner, one["id"], "done", cut_off="max_tokens")
    assert (
        get(client, app_token, f"/sessions/remote/commands/{one['id']}")["command"]["cut_off"]
        == "max_tokens"
    )
    # A value the hub does not know is dropped, and a stop from the app is an interruption.
    claim(client, runner, two["id"], run_id="run-0002-abcd")
    post(client, app_token, f"/sessions/remote/commands/{two['id']}/cancel")
    event(client, runner, two["id"], "canceled", run_id="run-0002-abcd")
    assert (
        get(client, app_token, f"/sessions/remote/commands/{two['id']}")["command"]["cut_off"]
        == "interrupted"
    )
    (three,) = queued(client, app_token, "three")
    claim(client, runner, three["id"], run_id="run-0003-abcd")
    event(client, runner, three["id"], "done", run_id="run-0003-abcd", cut_off="<script>")
    assert (
        get(client, app_token, f"/sessions/remote/commands/{three['id']}")["command"]["cut_off"]
        is None
    )


def agents_stopping(stop: bool) -> list[dict]:
    supports = {
        name: True for name in base.hsr.AGENT_SUPPORTS if name not in base.hsr.LATER_SUPPORTS
    }
    supports["stop_task"] = stop
    return [{"id": "claude", "installed": True, "supports": supports}]


def test_a_task_is_stopped_through_the_runner(client, app_token, uploader, runner, monkeypatch):
    from lineup_agent import hub_queue_control as control

    monkeypatch.setattr(control, "STOP_WAIT", timedelta(seconds=0.3))
    a_session(client, uploader)
    switch = base.switch
    switch(client, app_token)
    poll(client, runner, version="1.16", agents=agents_stopping(True))
    (command,) = queued(client, app_token, "work")
    claim(client, runner, command["id"])
    asked = post(
        client, app_token, "/sessions/remote/stop-task", {"session_id": SID, "task_id": "a1b2c3"}
    )
    assert asked.status_code == 202
    (request,) = poll(client, runner, version="1.16", agents=agents_stopping(True))["task_stops"]
    assert request["task_id"] == "a1b2c3" and request["session_id"] == SID
    answer = client.post(
        f"{BASE}/sessions/remote/runner/task-stops/{request['id']}",
        json={"machine": "mac", "result": "stopped"},
        headers=bearer(runner),
    )
    assert answer.status_code == 200
    stop = get(client, app_token, f"/sessions/remote/stop-task/{request['id']}")["stop"]
    assert stop["state"] == "stopped"
    assert poll(client, runner, version="1.16", agents=agents_stopping(True))["task_stops"] == []


def test_a_task_is_stopped_only_where_the_agent_can_and_something_runs(
    client, app_token, uploader, runner
):
    a_session(client, uploader)
    base.switch(client, app_token)
    poll(client, runner, version="1.15", agents=agents_stopping(False))
    body = {"session_id": SID, "task_id": "a1b2c3"}
    assert (
        code_of(post(client, app_token, "/sessions/remote/stop-task", body), 409) == "unsupported"
    )
    poll(client, runner, version="1.16", agents=agents_stopping(True))
    assert (
        code_of(post(client, app_token, "/sessions/remote/stop-task", body), 409) == "not_running"
    )
    bad = post(
        client, app_token, "/sessions/remote/stop-task", {"session_id": SID, "task_id": "a b; rm"}
    )
    assert code_of(bad, 422) == "invalid"


def test_only_the_runner_of_the_computer_answers_a_stop(client, app_token, uploader, runner):
    answer = client.post(
        f"{BASE}/sessions/remote/runner/task-stops/ts_0123456789abcdef",
        json={"machine": "mac", "result": "stopped"},
        headers=bearer(app_token),
    )
    assert answer.status_code == 403
    other = client.post(
        f"{BASE}/sessions/remote/runner/task-stops/ts_0123456789abcdef",
        json={"machine": "mac", "result": "nope"},
        headers=bearer(runner),
    )
    assert other.status_code == 422
    assert RUN


# --- A session open in a terminal, closed there and continued from the app ---------------


def taking_over(can: bool = True) -> list[dict]:
    (claude,) = agents_stopping(True)
    return [{**claude, "supports": {**claude["supports"], "take_over": can}}]


def ready_to_take_over(client, app_token, uploader, runner, can=True):
    a_session(client, uploader)
    base.switch(client, app_token)
    poll(client, runner, version="1.20", agents=taking_over(can))


def test_the_runner_hears_that_a_message_may_close_the_terminal(
    client, app_token, uploader, runner
):
    ready_to_take_over(client, app_token, uploader, runner)
    plain, at_end, now = (
        send(client, app_token, text, **extra).json()["command"]
        for text, extra in (
            ("a", {}),
            ("b", {"take_over": True}),
            ("c", {"take_over": True, "now": True}),
        )
    )
    assert [c["take_over"] for c in (plain, at_end, now)] == [None, "turn_end", "now"]
    commands = poll(client, runner, version="1.20", agents=taking_over())["commands"]
    assert [c.get("take_over") for c in commands] == [None, "turn_end", "now"]
    for why in ("terminal_busy", "terminal_stays"):
        poll(client, runner, version="1.20", agents=taking_over(), held={at_end["id"]: why})
        found = get(client, app_token, f"/sessions/remote/commands/{at_end['id']}")["command"]
        assert found["held"] == why
    assert code_of(send(client, app_token, "d", take_over="yes"), 422) == "invalid"


def test_an_older_runner_is_never_told(client, app_token, uploader, runner):
    ready_to_take_over(client, app_token, uploader, runner, can=False)
    command = send(client, app_token, "a", take_over=True, now=True).json()["command"]
    assert command["take_over"] is None
    path = f"/sessions/remote/commands/{command['id']}/send-now"
    assert code_of(post(client, app_token, path, {"confirmed": True}), 409) == "unsupported"


def test_a_waiting_message_is_sent_now_first_and_only_once_confirmed(
    client, app_token, uploader, runner
):
    ready_to_take_over(client, app_token, uploader, runner)
    first, second = queued(client, app_token, "one", "two")
    path = f"/sessions/remote/commands/{second['id']}/send-now"
    assert code_of(post(client, app_token, path), 422) == "invalid"
    found = post(client, app_token, path, {"confirmed": True}).json()["command"]
    assert (found["take_over"], found["now"], found["position"]) == ("now", True, 1)
    commands = poll(client, runner, version="1.20", agents=taking_over())["commands"]
    assert [(c["text"], c.get("take_over")) for c in commands] == [("two", "now"), ("one", None)]
    claim(client, runner, second["id"])
    assert code_of(post(client, app_token, path, {"confirmed": True}), 409) == "not_queued"


def test_sending_now_needs_the_bar_sending_needs(client, app_token, uploader, runner):
    ready_to_take_over(client, app_token, uploader, runner)
    (command,) = queued(client, app_token, "one")
    path = f"/sessions/remote/commands/{command['id']}/send-now"
    for token in web_and_untrusted(client):
        assert post(client, token, path, {"confirmed": True}).status_code == 403
    base.switch(client, app_token, enabled=False)
    assert post(client, app_token, path, {"confirmed": True}).status_code == 409


def test_a_merged_message_closes_a_terminal_only_if_each_one_could(
    client, app_token, uploader, runner
):
    ready_to_take_over(client, app_token, uploader, runner)
    ids = [
        send(client, app_token, text, **extra).json()["command"]["id"]
        for text, extra in (("a", {"take_over": True}), ("b", {"take_over": True}), ("c", {}))
    ]
    merged = post(client, app_token, "/sessions/remote/merge", {"ids": ids[:2]}).json()["command"]
    assert merged["take_over"] == "turn_end"
    merged = post(client, app_token, "/sessions/remote/merge", {"ids": [ids[0], ids[2]]}).json()
    assert merged["command"]["take_over"] is None
