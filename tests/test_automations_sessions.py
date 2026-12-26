"""What automations ask of the hub's session queue: a start with a precheck, a message into
a session, and what a run leaves (hub_sessions_remote.py, automations.py)."""

import test_hub_sessions_remote as base
from test_hub_sessions_remote import SID, a_session, claim, event, poll, switch

from lineup_agent.hub_sessions_remote import PRECHECK_RUNNER

# The fixtures of the hub's own session tests.
env, client, app_token, uploader, runner = (
    base.env,
    base.client,
    base.app_token,
    base.uploader,
    base.runner,
)
QUEUE_ARGS = ("mac", "widgets", None, "Bump it", "default", 48, "automation:au_1", {"mac"})


def queue_of(client):
    return client.app.state.hub_sessions_remote


def test_a_runner_that_knows_prechecks_gets_the_command_and_a_stop_drops_the_session(
    client, app_token, runner
):
    switch(client, app_token)
    poll(client, runner, version=PRECHECK_RUNNER)
    command = queue_of(client).start_with_precheck(*QUEUE_ARGS, "git diff --quiet")
    assert command["precheck"] == "queued"
    (polled,) = poll(client, runner, version=PRECHECK_RUNNER)["commands"]
    assert polled["precheck"] == "git diff --quiet" and polled["kind"] == "start"
    claimed = claim(client, runner, command["id"]).json()["command"]
    assert claimed["precheck"] == "git diff --quiet"
    event(client, runner, command["id"], "canceled", detail="skipped_precheck: failed (exit 1)")
    found = queue_of(client).command(command["id"])
    assert found["state"] == "canceled" and found["detail"].startswith("skipped_precheck")
    db = client.app.state.hub_sessions.db
    assert (
        db.execute("SELECT 1 FROM sessions WHERE id = ?", (command["session_id"],)).fetchone()
        is None
    )


def test_an_older_runner_gets_the_start_without_the_precheck(client, app_token, runner):
    switch(client, app_token)
    poll(client, runner, version="1.9")
    command = queue_of(client).start_with_precheck(
        *QUEUE_ARGS, "git diff --quiet", title="Nightly bump"
    )
    (listed,) = base.get(client, app_token, "/sessions")["sessions"]
    assert listed["title"] == "Nightly bump"
    assert command["precheck"] == "unsupported"
    (polled,) = poll(client, runner, version="1.9")["commands"]
    assert "precheck" not in polled


def test_an_ordinary_start_carries_no_precheck(client, app_token, runner):
    switch(client, app_token)
    poll(client, runner, version=PRECHECK_RUNNER)
    queue_of(client).start(*QUEUE_ARGS)
    (polled,) = poll(client, runner, version=PRECHECK_RUNNER)["commands"]
    assert "precheck" not in polled


def test_a_run_leaves_the_end_of_its_last_reply(client, app_token, uploader, runner):
    a_session(client, uploader)
    switch(client, app_token)
    poll(client, runner, version=PRECHECK_RUNNER)
    sent = queue_of(client).send(SID, "Go on", "default", 48, "automation:au_1", {"mac"})
    claim(client, runner, sent["id"])
    reply = [{"kind": "text", "key": "msg_1:0", "text": "Opened the pull request. " * 60}]
    assert event(client, runner, sent["id"], "activity", items=reply).status_code == 200
    event(client, runner, sent["id"], "done")
    outcome = queue_of(client).automation_outcome(sent["id"])
    assert outcome["last_reply"].endswith("Opened the pull request.")
    assert len(outcome["last_reply"]) <= 600
    assert queue_of(client).automation_outcome("rc_0000000000000000") is None
