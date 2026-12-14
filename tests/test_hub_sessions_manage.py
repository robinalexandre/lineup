"""Rename, pin, archive, note, done means and delete (hub_sessions.py, docs/hub-api.md §8.3)."""

# ruff: noqa: F811 - the imported fixtures are used by name as test arguments

from datetime import timedelta

from tests.test_hub_sessions import (  # noqa: F401 - fixtures
    BASE,
    SID,
    T0,
    a_session,
    app_token,
    assert_error,
    bearer,
    client,
    env,
    get,
    ingest,
    prompt,
    send,
    sid,
    uploader,
)
from tests.test_hub_sessions_remote import (
    a_session as remote_session,
)
from tests.test_hub_sessions_remote import (
    poll as runner_poll,
)
from tests.test_hub_sessions_remote import (  # noqa: F401 - fixtures
    ready,
    runner,
    start,
)

OTHER = sid("other")


def patch(client, token, session_id=SID, **body):
    return client.patch(f"{BASE}/sessions/{session_id}", json=body, headers=bearer(token))


def listed(client, token, **params):
    return [s["id"] for s in get(client, token, "/sessions", **params)["sessions"]]


def test_the_hub_lists_the_feature(client, app_token):
    assert "sessions_manage" in get(client, app_token, "/about")["features"]


def test_a_rename_wins_over_the_generated_title_and_is_searchable(client, uploader, app_token):
    a_session(client, uploader, title="Generated name", title_source="ai")
    answer = patch(client, app_token, title="  Importer rewrite ")
    assert answer.status_code == 200, answer.text
    shown = answer.json()["session"]
    assert (shown["title"], shown["title_source"]) == ("Importer rewrite", "custom")
    # The uploader's next batch brings its own custom title: the hub's still wins.
    send(
        client,
        uploader,
        [prompt(4, "More", 5)],
        from_line=3,
        title="Typed in the terminal",
        title_source="custom",
    )
    assert get(client, app_token, f"/sessions/{SID}")["session"]["title"] == "Importer rewrite"
    found = get(client, app_token, "/sessions/search", q="rewrite", **{"in": "titles"})
    assert [r["session"]["id"] for r in found["results"]] == [SID]
    assert patch(client, app_token, title=None).json()["session"]["title"] != "Importer rewrite"


def test_a_change_is_validated(client, uploader, app_token):
    a_session(client, uploader)
    assert_error(patch(client, app_token), 422, "invalid", "body")
    assert_error(patch(client, app_token, title="   "), 422, "invalid", "title")
    assert_error(patch(client, app_token, pinned="yes"), 422, "invalid", "pinned")
    assert_error(patch(client, app_token, color="red"), 422, "invalid", "color")
    assert_error(patch(client, app_token, session_id=sid("none"), pinned=True), 404, "not_found")


def test_only_an_app_changes_a_session(client, uploader):
    a_session(client, uploader)
    assert patch(client, uploader, pinned=True).status_code == 403


def test_a_pinned_session_opens_the_list_whatever_its_age(client, uploader, app_token):
    a_session(client, uploader, session_id=SID)
    send(client, uploader, [prompt(1, "Newer", 30)], session_id=OTHER)
    assert listed(client, app_token) == [OTHER, SID]
    assert patch(client, app_token, pinned=True).json()["session"]["pinned"] is True
    assert listed(client, app_token) == [SID, OTHER]
    third = sid("third")
    send(client, uploader, [prompt(1, "Newest", 40)], session_id=third)
    paged = get(client, app_token, "/sessions", limit=1)
    assert [s["id"] for s in paged["sessions"]] == [SID, third]
    after = get(client, app_token, "/sessions", limit=1, cursor=paged["next_cursor"])
    assert [s["id"] for s in after["sessions"]] == [OTHER]
    patch(client, app_token, pinned=False)
    assert listed(client, app_token) == [third, OTHER, SID]


def test_an_archived_session_leaves_the_list_but_stays_searchable(client, uploader, app_token):
    a_session(client, uploader)
    assert patch(client, app_token, archived=True).json()["session"]["archived"] is True
    assert listed(client, app_token) == []
    assert listed(client, app_token, archived="only") == [SID]
    assert listed(client, app_token, archived="include") == [SID]
    found = get(client, app_token, "/sessions/search", q="importer")
    assert [r["session"]["id"] for r in found["results"]] == [SID]
    assert get(client, app_token, f"/sessions/{SID}")["session"]["archived"] is True


def test_a_new_message_restores_an_archived_session(client, uploader, app_token):
    a_session(client, uploader)
    client.app.state.hub_sessions.now = lambda: T0 + timedelta(hours=1)
    patch(client, app_token, archived=True)
    send(client, uploader, [prompt(1, "Fix the importer", 0)], from_line=0, to_line=3)
    assert listed(client, app_token) == []
    send(client, uploader, [prompt(4, "One more thing", 120)], from_line=3)
    assert listed(client, app_token) == [SID]


def test_a_message_sent_from_the_app_restores_an_archived_session(
    client, uploader, app_token, runner
):
    remote_session(client, uploader)
    ready(client, app_token, runner)
    patch(client, app_token, archived=True)
    sent = client.post(
        f"{BASE}/sessions/remote/send",
        json={"session_id": SID, "text": "Carry on"},
        headers=bearer(app_token),
    )
    assert sent.status_code == 201, sent.text
    assert listed(client, app_token) == [SID]


def test_a_note_and_done_means_are_kept_on_the_hub(client, uploader, app_token):
    a_session(client, uploader)
    answer = patch(client, app_token, note="## Plan\n- migrate\n", done_means="CI green and merged")
    body = answer.json()
    assert body["note"] == "## Plan\n- migrate"
    assert body["session"]["done_means"] == "CI green and merged"
    assert body["session"]["has_note"] is True
    row = get(client, app_token, "/sessions")["sessions"][0]
    assert (row["has_note"], row["done_means"]) == (True, "CI green and merged")
    assert "note" not in row
    cleared = patch(client, app_token, note=None, done_means=None).json()
    assert cleared["note"] == ""
    assert cleared["session"]["has_note"] is False
    assert cleared["session"]["done_means"] is None


def test_delete_forgets_the_session_and_the_uploader_does_not_bring_it_back(
    client, uploader, app_token
):
    a_session(client, uploader)
    answer = client.delete(f"{BASE}/sessions/{SID}", headers=bearer(app_token))
    assert answer.status_code == 204
    assert listed(client, app_token, archived="include") == []
    assert client.get(f"{BASE}/sessions/{SID}", headers=bearer(app_token)).status_code == 404
    again = ingest(client, uploader, [prompt(4, "Late", 9)], from_line=3)
    assert again.status_code == 200
    assert again.json()["next_line"] == 4
    assert listed(client, app_token, archived="include") == []
    assert client.delete(f"{BASE}/sessions/{SID}", headers=bearer(app_token)).status_code == 204
    assert client.delete(f"{BASE}/sessions/{OTHER}", headers=bearer(app_token)).status_code == 404


def test_done_means_goes_to_the_agent_with_the_first_message(client, uploader, app_token, runner):
    ready(client, app_token, runner)
    answer = start(client, app_token, done_means="the export is tested")
    assert answer.status_code == 201, answer.text
    command = answer.json()["command"]
    polled = runner_poll(client, runner)["commands"]
    assert polled[0]["text"] == "Add a CSV export\n\nDone means: the export is tested"
    session = get(client, app_token, f"/sessions/{command['session_id']}")["session"]
    assert session["done_means"] == "the export is tested"
    assert session["title"] == "Add a CSV export"


def test_a_rename_rides_the_runners_poll_until_it_says_it_wrote_it(
    client, uploader, app_token, runner
):
    remote_session(client, uploader)
    ready(client, app_token, runner)
    assert runner_poll(client, runner)["renames"] == []
    patch(client, app_token, title="Importer rewrite")
    assert runner_poll(client, runner)["renames"] == [
        {"session_id": SID, "title": "Importer rewrite"}
    ]
    answer = runner_poll(client, runner, renamed={SID: "Importer rewrite"})
    assert answer["renames"] == []
    patch(client, app_token, title="Another name")
    again = runner_poll(client, runner, renamed={SID: "Importer rewrite"})
    assert again["renames"] == [{"session_id": SID, "title": "Another name"}]


def test_an_untrusted_device_cannot_rename_or_delete_but_can_pin_and_archive(
    client, uploader, app_token
):
    from tests.test_hub_sessions_remote import web_and_untrusted

    a_session(client, uploader)
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        assert patch(client, token, title="Sneaky").status_code == 403
        assert client.delete(f"{BASE}/sessions/{SID}", headers=bearer(token)).status_code == 403
        assert patch(client, token, pinned=True, note="mine").status_code == 200
        assert patch(client, token, archived=True).status_code == 200
    shown = get(client, app_token, "/sessions", archived="only")["sessions"][0]
    assert shown["title"] != "Sneaky"


def test_a_runner_with_its_computer_off_gets_no_rename(client, uploader, app_token, runner):
    remote_session(client, uploader)
    patch(client, app_token, title="Importer rewrite")
    assert "renames" not in runner_poll(client, runner, computer="off")
