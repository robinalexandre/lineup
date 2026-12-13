"""Saved quick commands per repo and the versions each computer reports (hub_sessions_remote.py,
hub_computers.py, docs/hub-api.md §8.4 "Quick commands" and §8.9). A saved command is text the
app fills the `!` box with: running it is the shell route, with all its rules."""

from __future__ import annotations

import test_hub_sessions_remote as base
from test_hub_sessions_remote import (
    BASE,
    SID,
    a_session,
    bearer,
    code_of,
    get,
    poll,
    switch,
    web_and_untrusted,
)

from lineup_agent.hub_computers import (
    EXPECTED_RUNNER,
    EXPECTED_UPLOADER,
    is_older,
    needs_update,
    version_key,
)

env, client, app_token, uploader, runner = (
    base.env,
    base.client,
    base.app_token,
    base.uploader,
    base.runner,
)

ROUTE = f"{BASE}/sessions/remote/quick-commands"


def save(client, token, repo="widgets", commands=None):
    body = {"repo": repo, "commands": commands if commands is not None else []}
    return client.put(ROUTE, json=body, headers=bearer(token))


def listed(client, token):
    return {
        r["repo"]: r["commands"]
        for r in get(client, token, "/sessions/remote/quick-commands")["repos"]
    }


def test_the_about_route_lists_the_feature(client, app_token):
    assert "sessions_quick_commands" in get(client, app_token, "/about")["features"]


def test_a_list_is_kept_per_repo_in_order(client, app_token):
    assert listed(client, app_token) == {}
    answer = save(
        client,
        app_token,
        commands=[{"label": "Tests", "command": "npm test"}, {"command": "git status\ngit diff"}],
    )
    assert answer.status_code == 200, answer.text
    first, second = answer.json()["commands"]
    assert first["label"] == "Tests" and first["command"] == "npm test"
    assert second["label"] == "git status", "a missing label is the command's first line"
    assert first["id"].startswith("qc_") and first["id"] != second["id"]
    save(client, app_token, "gadgets", [{"command": "make"}])
    found = listed(client, app_token)
    assert [c["command"] for c in found["widgets"]] == ["npm test", "git status\ngit diff"]
    assert list(found) == ["gadgets", "widgets"]
    assert get(client, app_token, "/sessions/remote/quick-commands")["limits"]["per_repo"] == 12


def test_a_list_is_replaced_and_an_empty_one_forgets_the_repo(client, app_token):
    kept = save(client, app_token, commands=[{"command": "a"}, {"command": "b"}]).json()["commands"]
    save(client, app_token, commands=[{"id": kept[1]["id"], "command": "b2"}])
    (only,) = listed(client, app_token)["widgets"]
    assert only["id"] == kept[1]["id"] and only["command"] == "b2"
    save(client, app_token, commands=[])
    assert listed(client, app_token) == {}


def test_a_bad_list_is_refused(client, app_token):
    many = [{"command": f"c{n}"} for n in range(13)]
    cases = [
        ({"repo": "", "commands": []}, "repo"),
        ({"repo": "x" * 201, "commands": []}, "repo"),
        ({"repo": "widgets"}, "commands"),
        ({"repo": "widgets", "commands": many}, "commands"),
        ({"repo": "widgets", "commands": ["npm test"]}, "commands[0]"),
        ({"repo": "widgets", "commands": [{"command": "  "}]}, "command"),
        ({"repo": "widgets", "commands": [{"command": "x" * 4001}]}, "command"),
        ({"repo": "widgets", "commands": [{"command": "ls", "label": 4}]}, "commands[0]"),
        ({"repo": "widgets", "commands": [{"command": "ls", "id": "nope"}]}, "commands[0]"),
    ]
    for body, field in cases:
        answer = client.put(ROUTE, json=body, headers=bearer(app_token))
        assert answer.status_code == 422 and answer.json()["field"] == field, (body, answer.text)


def test_the_label_is_one_short_line(client, app_token):
    (item,) = save(
        client, app_token, commands=[{"label": "L" * 90 + "\nsecond", "command": "ls"}]
    ).json()["commands"]
    assert item["label"] == "L" * 40


def test_only_a_trusted_app_edits_but_any_app_reads(client, app_token, uploader, runner):
    web, untrusted = web_and_untrusted(client)
    assert code_of(save(client, web), 403) == "no_passkey"
    assert code_of(save(client, untrusted), 403) == "untrusted_pairing"
    for token in (uploader, runner):
        assert save(client, token).status_code == 403
    save(client, app_token, commands=[{"command": "ls"}])
    assert listed(client, web)["widgets"][0]["command"] == "ls"
    assert client.get(ROUTE, headers=bearer(uploader)).status_code == 403


def test_saving_one_runs_nothing_and_a_run_is_the_shell_route(client, app_token, uploader, runner):
    a_session(client, uploader)
    switch(client, app_token)
    poll(client, runner, **{"shell": "on"})
    saved = save(client, app_token, commands=[{"command": "npm test"}]).json()["commands"][0]
    assert get(client, app_token, "/sessions/remote/commands")["commands"] == []
    assert client.post(f"{ROUTE}/{saved['id']}/run", headers=bearer(app_token)).status_code in (
        404,
        405,
    )
    unconfirmed = {"session_id": SID, "command": saved["command"]}
    answer = client.post(
        f"{BASE}/sessions/remote/shell", json=unconfirmed, headers=bearer(app_token)
    )
    assert answer.status_code == 422 and answer.json()["field"] == "confirmed"
    confirmed = {**unconfirmed, "confirmed": True}
    answer = client.post(f"{BASE}/sessions/remote/shell", json=confirmed, headers=bearer(app_token))
    assert answer.status_code == 201 and answer.json()["command"]["text"] == "npm test"


def test_a_session_carries_its_folder(client, app_token, uploader):
    a_session(client, uploader)
    (row,) = get(client, app_token, "/sessions")["sessions"]
    assert "cwd" in row


def test_versions_compare_as_numbers():
    assert version_key("1.10") == (1, 10) and version_key("x") is None and version_key(None) is None
    assert is_older("1.9", "1.10") and not is_older("1.10", "1.9")
    assert is_older("1", "1.1") and not is_older("1.0", "1") and not is_older("2", "1.9")
    assert not is_older(None, "1.0") and not is_older("garbage", "1.0")
    assert needs_update("0.1", "0.1") == ["uploader", "runner"]
    assert needs_update(EXPECTED_RUNNER, EXPECTED_UPLOADER) == []
    assert needs_update(None, None) == []


def status_body(**extra):
    return {
        "machine": "mac",
        "os": "macos",
        "observed_at": "2026-12-01T10:00:00Z",
        "uploader_version": EXPECTED_UPLOADER,
        **extra,
    }


def put_status(client, token, body):
    answer = client.put(f"{BASE}/sessions/status", json=body, headers=bearer(token))
    assert answer.status_code == 200, answer.text


def test_an_outdated_runner_and_uploader_need_an_update(client, app_token, uploader, runner):
    put_status(client, uploader, status_body(uploader_version="1.0"))
    poll(client, runner, version="1.1")
    answer = get(client, app_token, "/sessions/computers")
    (mac,) = answer["computers"]
    assert mac["uploader_version"] == "1.0" and mac["runner_version"] == "1.1"
    assert mac["needs_update"] == ["uploader", "runner"]
    assert answer["expected_versions"] == {"uploader": EXPECTED_UPLOADER, "runner": EXPECTED_RUNNER}
    machine = get(client, app_token, "/sessions/remote")["machines"][0]
    assert machine["runner_needs_update"] is True


def test_current_versions_need_nothing_and_a_silent_uploader_is_unknown(
    client, app_token, uploader, runner
):
    put_status(client, uploader, status_body())
    poll(client, runner, version=EXPECTED_RUNNER)
    (mac,) = get(client, app_token, "/sessions/computers")["computers"]
    assert mac["needs_update"] == []
    # An older uploader sends no version: nothing is claimed, and a later report keeps the
    # last version known rather than wiping it.
    body = status_body()
    del body["uploader_version"]
    put_status(client, uploader, body)
    (mac,) = get(client, app_token, "/sessions/computers")["computers"]
    assert mac["uploader_version"] == EXPECTED_UPLOADER and mac["needs_update"] == []
    machine = get(client, app_token, "/sessions/remote")["machines"][0]
    assert machine["runner_needs_update"] is False


def test_a_computer_with_no_runner_has_no_runner_version(client, app_token, uploader):
    put_status(client, uploader, status_body(uploader_version="not a version"))
    (mac,) = get(client, app_token, "/sessions/computers")["computers"]
    assert mac["runner_version"] is None and mac["uploader_version"] is None
    assert mac["needs_update"] == []
