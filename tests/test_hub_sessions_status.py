"""A session's own line and phase (hub_sessions.py, docs/hub-api.md §8.20)."""

# ruff: noqa: F811 - the imported fixtures are used by name as test arguments

from tests.test_hub_sessions import (  # noqa: F401 - fixtures
    BASE,
    SID,
    a_session,
    app_token,
    assert_error,
    bearer,
    client,
    env,
    get,
    pair,
    sid,
    uploader,
)


def report(client, token, session_id=SID, machine="mac", **body):
    return client.put(
        f"{BASE}/sessions/{session_id}/progress",
        json={"machine": machine, **body},
        headers=bearer(token),
    )


def shown(client, app_token):
    return get(client, app_token, f"/sessions/{SID}")["session"]


def test_the_hub_lists_the_feature(client, app_token):
    assert "sessions_status" in get(client, app_token, "/about")["features"]


def test_a_session_without_a_status_says_none(client, uploader, app_token):
    a_session(client, uploader)
    session = shown(client, app_token)
    assert (session["status_line"], session["phase"], session["status_at"]) == (None, None, None)


def test_a_session_publishes_its_line_and_phase(client, uploader, app_token):
    a_session(client, uploader)
    answer = report(client, uploader, line="  Porting the importer ", phase="in_progress")
    assert answer.status_code == 200, answer.text
    assert answer.json()["status_line"] == "Porting the importer"
    session = shown(client, app_token)
    assert (session["status_line"], session["phase"]) == ("Porting the importer", "in_progress")
    assert session["status_at"]
    # A field left out stays; an empty line takes the line back.
    report(client, uploader, phase="in_review")
    assert shown(client, app_token)["status_line"] == "Porting the importer"
    assert shown(client, app_token)["phase"] == "in_review"
    report(client, uploader, line="")
    assert shown(client, app_token)["status_line"] is None
    report(client, uploader, clear=True)
    session = shown(client, app_token)
    assert (session["phase"], session["status_at"]) == (None, None)
    listed = get(client, app_token, "/sessions")["sessions"][0]
    assert listed["phase"] is None


def test_the_line_is_one_redacted_line_cut_to_its_limit(client, uploader, app_token):
    a_session(client, uploader)
    report(client, uploader, line="step one\n\nstep two " + "x" * 400)
    line = shown(client, app_token)["status_line"]
    assert "\n" not in line and line.startswith("step one step two") and len(line) <= 140
    report(client, uploader, line="key sk-ant-api03-" + "a" * 40)
    assert "sk-ant" not in shown(client, app_token)["status_line"]


def test_what_is_not_a_phase_or_a_field_is_refused(client, uploader):
    a_session(client, uploader)
    assert_error(report(client, uploader, phase="blocked"), 422, "invalid", field="phase")
    assert_error(report(client, uploader, line=5), 422, "invalid", field="line")
    assert_error(report(client, uploader, clear="yes"), 422, "invalid", field="clear")
    assert_error(report(client, uploader, title="x"), 422, "invalid", field="title")
    assert_error(report(client, uploader), 422, "invalid", field="body")


def test_only_the_sessions_own_computers_uploader_may(client, uploader, app_token):
    a_session(client, uploader)
    # The app's token is not an uploader's; an unknown session reads as not found.
    assert report(client, app_token, line="x").status_code == 403
    assert_error(report(client, uploader, session_id=sid("none"), line="x"), 404, "not_found")
    wrong = report(client, uploader, machine="other", line="x")
    assert_error(wrong, 422, "invalid", field="machine")
    other = pair(client, "uploader", "linux")
    assert_error(report(client, other, machine="linux", line="x"), 404, "not_found")
    assert shown(client, app_token)["status_line"] is None
