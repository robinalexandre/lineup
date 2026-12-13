"""Shell commands in a session from the app (hub_sessions_remote.py, docs/hub-api.md §8.4,
"Shell commands"): a third switch on the computer, a trusted app's confirmed request only,
never run twice, and the output in the transcript."""

from __future__ import annotations

from datetime import datetime, timedelta

import test_hub_sessions_remote as base
from test_hub_sessions_remote import (
    BASE,
    SID,
    a_session,
    bearer,
    claim,
    code_of,
    event,
    get,
    later,
    poll,
    switch,
    web_and_untrusted,
)

env, client, app_token, uploader, runner = (
    base.env,
    base.client,
    base.app_token,
    base.uploader,
    base.runner,
)


def shell(client, token, command="npm test", **extra):
    body = {"session_id": SID, "command": command, "confirmed": True, **extra}
    return client.post(f"{BASE}/sessions/remote/shell", json=body, headers=bearer(token))


def says(client, runner, state="on", **extra):
    """A runner's poll that reports this computer's own shell switch."""
    return poll(client, runner, **{"shell": state}, **extra)


def shell_ready(client, app_token, runner, state="on"):
    switch(client, app_token)
    return says(client, runner, state)


def command_of(client, app_token, command_id):
    return get(client, app_token, f"/sessions/remote/commands/{command_id}")["command"]


def test_the_about_route_lists_sessions_shell(client, app_token):
    assert "sessions_shell" in get(client, app_token, "/about")["features"]


def test_a_computer_that_did_not_turn_it_on_refuses(client, app_token, uploader, runner):
    a_session(client, uploader)
    switch(client, app_token)
    # A runner older than shell commands says nothing: off.
    poll(client, runner)
    mac = next(m for m in get(client, app_token, "/sessions/remote")["machines"])
    assert mac["ready"] is True and mac["shell"] is None
    assert code_of(shell(client, app_token), 409) == "shell_off"
    says(client, runner, "off")
    assert code_of(shell(client, app_token), 409) == "shell_off"
    assert get(client, app_token, "/sessions/remote")["machines"][0]["shell"] == "off"
    # The two switches of every run still hold.
    switch(client, app_token, enabled=False)
    says(client, runner, "on")
    assert code_of(shell(client, app_token), 409) == "remote_off"


def test_the_request_is_a_confirmed_command_of_a_trusted_app(client, app_token, uploader, runner):
    a_session(client, uploader)
    shell_ready(client, app_token, runner)
    assert base.code_of(shell(client, app_token, confirmed=False), 422) == "invalid"
    body = {"session_id": SID, "command": "ls"}
    answer = client.post(f"{BASE}/sessions/remote/shell", json=body, headers=bearer(app_token))
    assert answer.status_code == 422 and answer.json()["field"] == "confirmed"
    for bad in ({"command": "   "}, {"command": "x" * 4001}):
        assert shell(client, app_token, **bad).json()["field"] == "command"
    for timeout in (0, 601, "60", True):
        answer = shell(client, app_token, timeout_seconds=timeout)
        assert answer.status_code == 422 and answer.json()["field"] == "timeout_seconds"
    assert shell(client, app_token, expires_in_hours=25).json()["field"] == "expires_in_hours"
    web, untrusted = web_and_untrusted(client)
    assert code_of(shell(client, web), 403) == "no_passkey"
    assert code_of(shell(client, untrusted), 403) == "untrusted_pairing"
    for token in (uploader, runner):
        assert code_of(shell(client, token), 403) == "forbidden"
    assert code_of(shell(client, app_token, session_id="3f2a9c1e-0000-4000-8000-0000000000ff"), 404)


def test_a_shell_command_reaches_its_runner_with_its_time_limit(
    client, app_token, uploader, runner
):
    a_session(client, uploader)
    shell_ready(client, app_token, runner)
    answer = shell(client, app_token, "npm test\nnpm run lint", timeout_seconds=120)
    assert answer.status_code == 201, answer.text
    command = answer.json()["command"]
    assert command["kind"] == "shell" and command["timeout_seconds"] == 120
    assert command["text"] == "npm test\nnpm run lint" and command["state"] == "queued"
    created = datetime.fromisoformat(command["created_at"].replace("Z", "+00:00"))
    expires = datetime.fromisoformat(command["expires_at"].replace("Z", "+00:00"))
    assert expires - created == timedelta(hours=1), "a command run much later would surprise"
    (offered,) = says(client, runner)["commands"]
    assert offered["kind"] == "shell" and offered["timeout_seconds"] == 120
    claimed = claim(client, runner, command["id"]).json()["command"]
    assert claimed["text"] == "npm test\nnpm run lint" and claimed["attachments"] == []
    event(client, runner, command["id"], "started")
    event(client, runner, command["id"], "done", detail="exit 0 in 2 s")
    found = command_of(client, app_token, command["id"])
    assert found["state"] == "done" and found["detail"] == "exit 0 in 2 s"
    assert found["text"] is None, "the command is not kept past its run"


def test_a_message_command_carries_no_time_limit(client, app_token, uploader, runner):
    a_session(client, uploader)
    shell_ready(client, app_token, runner)
    command = base.send(client, app_token).json()["command"]
    assert command["timeout_seconds"] is None
    assert "timeout_seconds" not in says(client, runner)["commands"][0]


def test_an_older_runner_never_gets_one_and_hears_why(client, app_token, uploader, runner):
    a_session(client, uploader)
    shell_ready(client, app_token, runner)
    command = shell(client, app_token).json()["command"]
    # The computer's runner was replaced by an older one, which does not report the switch.
    assert poll(client, runner)["commands"] == []
    found = command_of(client, app_token, command["id"])
    assert found["state"] == "failed" and "too old" in found["detail"]


def test_a_shell_command_is_never_run_twice(client, app_token, uploader, runner):
    a_session(client, uploader)
    shell_ready(client, app_token, runner)
    command = shell(client, app_token).json()["command"]
    claim(client, runner, command["id"])
    later(client, minutes=3)
    says(client, runner, running=[])
    found = command_of(client, app_token, command["id"])
    assert found["state"] == "failed" and "not run again" in found["detail"]
    assert says(client, runner)["commands"] == []


def test_the_second_confirmation_is_a_risky_prompt_without_always(
    client, app_token, uploader, runner
):
    a_session(client, uploader)
    shell_ready(client, app_token, runner)
    command = shell(client, app_token, "npm install left-pad").json()["command"]
    claim(client, runner, command["id"])
    asked = base.ask(
        client,
        runner,
        command["id"],
        tool="Shell",
        summary="Run a shell command where node_modules/.venv are shared",
        detail="npm install left-pad",
        risk={"level": "high", "reasons": ["changes node_modules/.venv shared with your main"]},
        session_rules=[],
    ).json()["prompt"]
    assert asked["default_decision"] == "deny" and asked["session_rules"] == []
    shown = command_of(client, app_token, command["id"])["prompt"]
    assert shown["tool"] == "Shell" and shown["detail"] == "npm install left-pad"
    answer = client.post(
        f"{BASE}/sessions/remote/prompts/{asked['id']}/answer",
        json={"decision": "allow", "scope": "session"},
        headers=bearer(app_token),
    )
    assert answer.status_code == 422 and answer.json()["field"] == "scope"


def test_the_rights_page_says_what_a_shell_command_may_do(client, app_token, uploader, runner):
    a_session(client, uploader)
    rights = get(client, app_token, f"/sessions/{SID}/rights")
    assert rights["rights"] is None
    assert rights["shell"]["computer"] is None
    shell_ready(client, app_token, runner)
    rights = get(client, app_token, f"/sessions/{SID}/rights")
    assert rights["shell"] == {
        "computer": "on",
        "timeout_seconds": {"default": 60, "max": 600},
        "output_chars": 30000,
        "shared_confirm": True,
    }


def test_the_output_joins_the_transcript_with_how_it_ended(client, app_token, uploader):
    a_session(client, uploader)
    body = {
        "machine": "mac",
        "session": {"id": SID, "stream": "main", "cwd": "/Users/x/dev/widgets"},
        "from_line": 1,
        "to_line": 4,
        "messages": [
            {"line": 2, "role": "user", "kind": "shell", "text": "npm test"},
            {
                "line": 3,
                "role": "user",
                "kind": "shell_output",
                "text": "1 failing\nnpm ERR! Test failed",
                "ok": False,
            },
            {"line": 4, "role": "user", "kind": "shell_output", "text": "fine", "ok": True},
        ],
    }
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text
    messages = get(client, app_token, f"/sessions/{SID}/messages")["messages"]
    shown = [(m["kind"], m["text"], m["ok"]) for m in messages]
    assert shown == [
        ("prompt", "Fix the importer", None),
        ("shell", "npm test", None),
        ("shell_output", "1 failing\nnpm ERR! Test failed", False),
        ("shell_output", "fine", True),
    ]
    # Still the first prompt that names the session, never a command's output.
    session = get(client, app_token, f"/sessions/{SID}")
    assert "failing" not in str(session.get("session", session).get("title"))
