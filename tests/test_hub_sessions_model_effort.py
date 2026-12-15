"""The model and the effort of each message (hub_sessions_remote.py, docs/hub-api.md §8.4):
what a runner offers, what a message picks, what the next one keeps, and the context gauge
(hub_sessions.py, §8.3 ``usage.context``)."""

from __future__ import annotations

import pytest
from test_hub_sessions_remote import (  # noqa: F401 (the fixtures)
    BASE,
    SID,
    a_session,
    app_token,
    bearer,
    client,
    env,
    get,
    poll,
    runner,
    send,
    start,
    switch,
    uploader,
)

CLAUDE = {
    "id": "claude",
    "installed": True,
    "supports": {"images": True, "send_now": True, "compact": True},
    "models": ["opus", "sonnet"],
    "efforts": ["low", "medium", "high"],
}


SESSION = {
    "id": SID,
    "stream": "main",
    "cwd": "/Users/x/dev/widgets",
    "repo": "widgets",
    "entrypoint": "cli",
}
PROMPT = {"line": 1, "role": "user", "kind": "prompt", "text": "Go", "ts": "2026-11-26T14:00:00Z"}


def ready(client, app_token, runner, agents=(CLAUDE,)):
    switch(client, app_token)
    poll(client, runner, agents=list(agents))


def last_command(client, runner, **extra):
    commands = poll(client, runner, agents=[CLAUDE], **extra)["commands"]
    return commands[-1] if commands else None


def test_a_computer_lists_the_efforts_next_to_the_models(client, app_token, runner):
    ready(client, app_token, runner)
    (mac,) = get(client, app_token, "/sessions/remote")["machines"]
    (claude,) = mac["agents"]
    assert claude["models"] == ["opus", "sonnet"]
    assert claude["efforts"] == ["low", "medium", "high"]
    assert claude["supports"]["compact"] is True


def test_a_runner_that_names_no_effort_offers_none(client, app_token, runner):
    old = {k: v for k, v in CLAUDE.items() if k != "efforts"}
    ready(client, app_token, runner, agents=(old,))
    (mac,) = get(client, app_token, "/sessions/remote")["machines"]
    assert mac["agents"][0]["efforts"] == []
    answer = start(client, app_token, effort="high")
    assert answer.status_code == 422 and answer.json()["field"] == "effort"


def test_a_start_names_its_model_and_effort_and_the_runner_gets_both(client, app_token, runner):
    ready(client, app_token, runner)
    answer = start(client, app_token, model="opus", effort="high")
    assert answer.status_code == 201, answer.text
    command = answer.json()["command"]
    assert (command["model"], command["effort"]) == ("opus", "high")
    sent = last_command(client, runner)
    assert (sent["model"], sent["effort"]) == ("opus", "high")


@pytest.mark.parametrize("effort", ["max", "--yolo", "HIGH", 3, "rm -rf"])
def test_an_effort_the_computer_does_not_offer_is_refused(client, app_token, runner, effort):
    ready(client, app_token, runner)
    answer = start(client, app_token, effort=effort)
    assert answer.status_code == 422, answer.text
    assert answer.json()["field"] == "effort"


def test_a_message_picks_a_model_and_the_next_one_keeps_it(client, app_token, uploader, runner):
    ready(client, app_token, runner)
    a_session(client, uploader)
    first = send(client, app_token, model="sonnet", effort="low").json()["command"]
    assert (first["model"], first["effort"]) == ("sonnet", "low")
    kept = send(client, app_token, text="And again").json()["command"]
    assert (kept["model"], kept["effort"]) == ("sonnet", "low")
    changed = send(client, app_token, text="Think harder", effort="high").json()["command"]
    assert (changed["model"], changed["effort"]) == (None, "high")
    default = send(client, app_token, text="Back", model=None, effort=None).json()["command"]
    assert (default["model"], default["effort"]) == (None, None)


def test_a_model_or_effort_the_computer_no_longer_offers_is_dropped_not_sent(
    client, app_token, uploader, runner
):
    ready(client, app_token, runner)
    a_session(client, uploader)
    send(client, app_token, model="sonnet", effort="high")
    poll(client, runner, agents=[{**CLAUDE, "models": ["opus"], "efforts": []}])
    kept = send(client, app_token, text="Next").json()["command"]
    assert (kept["model"], kept["effort"]) == (None, None)


def test_a_pick_is_checked_like_a_start(client, app_token, uploader, runner):
    ready(client, app_token, runner)
    a_session(client, uploader)
    assert send(client, app_token, model="gpt-5").status_code == 422
    assert send(client, app_token, effort="max").status_code == 422
    assert send(client, app_token, model="--yolo").status_code == 422


def test_the_session_says_its_context_from_the_last_response(client, app_token, uploader):
    body = {
        "machine": "mac",
        "session": SESSION,
        "from_line": 0,
        "to_line": 3,
        "messages": [PROMPT],
        "counts": True,
        "usage": [
            {"line": 2, "id": "m1", "model": "claude-opus-4-5", "input": 10, "output": 5,
             "cache_read": 50_000, "cache_write": 0, "cache_write_1h": 0,
             "at": "2026-12-01T10:00:00Z"},
            {"line": 3, "id": "m2", "model": "claude-opus-4-5", "input": 20, "output": 5,
             "cache_read": 120_000, "cache_write": 5_000, "cache_write_1h": 0,
             "at": "2026-12-01T10:05:00Z"},
        ],
    }  # fmt: skip
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text
    (found,) = get(client, app_token, "/sessions")["sessions"]
    assert found["usage"]["context"] == {"tokens": 125_020, "window": 200_000}


def test_a_context_past_the_usual_window_counts_against_the_long_one(client, app_token, uploader):
    body = {
        "machine": "mac",
        "session": SESSION,
        "from_line": 0,
        "to_line": 2,
        "messages": [PROMPT],
        "counts": True,
        "usage": [
            {"line": 2, "id": "m1", "model": "claude-opus-4-5", "input": 1, "output": 5,
             "cache_read": 300_000, "cache_write": 0, "cache_write_1h": 0,
             "at": "2026-12-01T10:00:00Z"},
        ],
    }  # fmt: skip
    client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    (found,) = get(client, app_token, "/sessions")["sessions"]
    assert found["usage"]["context"]["window"] == 1_000_000
