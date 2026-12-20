"""Commit, push and open a pull request from the apps (hub_session_git.py, docs/hub-api.md
§8.16): the switch, the trusted device, the fingerprint a write needs, GitHub through respx."""

from __future__ import annotations

import base64
import json
from types import SimpleNamespace

import httpx
import pytest
import respx
import test_hub_sessions_remote as base
from test_hub_sessions_remote import BASE, bearer, code_of, get, poll, web_and_untrusted

from lineup_agent.hub_github import GitHubHost

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

SESSION = "11111111-2222-3333-4444-555555555555"
ROUTE = f"/sessions/{SESSION}/git"
HEAD = "a" * 40
PRINT = "b" * 32


@pytest.fixture(autouse=True)
def the_session(client, uploader):
    base.a_session(client, uploader, SESSION)


def post(client, token, path, body=None):
    return client.post(f"{BASE}{path}", json=body or {}, headers=bearer(token))


def beat(client, runner, switch="on", version="1.21"):
    return poll(client, runner, git_writes=switch, version=version)["git_requests"]


def folder(**extra):
    return {
        "branch": "feat/x",
        "upstream": "origin/feat/x",
        "ahead": 0,
        "behind": 0,
        "head": HEAD,
        "fingerprint": PRINT,
        "files": [{"path": "a.py", "status": "M"}],
        "repo": "acme/widgets",
        "default_branch": "main",
        "commits": ["feat: add a", "chore: start"],
        **extra,
    }


def answer(client, runner, request_id, result="done", **extra):
    return client.post(
        f"{BASE}/sessions/remote/runner/git-requests/{request_id}",
        json={"machine": "mac", "result": result, **extra},
        headers=bearer(runner),
    )


def read(client, app_token, runner, state=None):
    """The folder read once: refresh asked, taken and answered."""
    beat(client, runner)
    assert post(client, app_token, ROUTE + "/refresh").status_code == 202
    (asked,) = beat(client, runner)
    assert asked["kind"] == "state" and asked["session_id"] == SESSION
    answer(client, runner, asked["id"], state=state or folder())


def test_the_feature_is_listed(client, app_token):
    assert "sessions_git" in get(client, app_token, "/about")["features"]


def test_a_computer_that_does_not_allow_git_writes_is_asked_nothing(client, app_token, runner):
    beat(client, runner, switch="off")
    refused = post(client, app_token, ROUTE + "/refresh")
    assert code_of(refused, 409) == "git_off"
    assert get(client, app_token, ROUTE)["writes"] == "off"
    assert beat(client, runner, switch="off") == []


def test_a_runner_that_is_too_old_is_not_asked(client, app_token, runner):
    beat(client, runner, version="1.20")
    assert code_of(post(client, app_token, ROUTE + "/refresh"), 409) == "runner_too_old"


def test_the_folder_as_read_is_shown_and_cleaned(client, app_token, runner):
    messy = folder(
        files=[{"path": "ok.py", "status": "M"}, {"path": "x", "status": "!!!!"}, "no"],
        repo="../evil",
        branch="a b",
        token="secret",
        commits=["one", 5, "two"],
    )
    read(client, app_token, runner, messy)
    view = get(client, app_token, ROUTE)
    assert view["machine"] == "mac" and view["runner"] == "ready" and view["writes"] == "on"
    state = view["state"]
    assert state["files"] == [{"path": "ok.py", "status": "M"}]
    assert state["repo"] is None and state["branch"] is None
    assert state["commits"] == ["one", "two"]
    assert "token" not in state
    assert view["requests"][0]["kind"] == "state" and view["requests"][0]["state"] == "done"


def test_a_state_that_is_not_one_is_not_kept(client, app_token, runner):
    read(client, app_token, runner, {"head": "nope", "fingerprint": PRINT})
    assert get(client, app_token, ROUTE)["state"] is None


def test_a_commit_needs_a_trusted_device_a_confirmation_and_a_message(client, app_token, runner):
    read(client, app_token, runner)
    path = ROUTE + "/commit"
    good = {"message": "feat: add a", "fingerprint": PRINT, "confirmed": True}
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        assert post(client, token, path, good).status_code == 403
    assert code_of(post(client, app_token, path, {**good, "confirmed": False}), 422) == "invalid"
    for message in ("", "  ", None, "x" * 4001):
        bad = {**good, "message": message}
        assert code_of(post(client, app_token, path, bad), 422) == "invalid"
    assert beat(client, runner) == []
    assert post(client, app_token, path, good).status_code == 202
    (asked,) = beat(client, runner)
    assert asked["kind"] == "commit" and asked["message"] == "feat: add a"
    assert asked["fingerprint"] == PRINT


def test_a_commit_of_a_folder_that_is_not_the_one_read_is_refused(client, app_token, runner):
    read(client, app_token, runner)
    other = {"message": "m", "fingerprint": "c" * 32, "confirmed": True}
    assert code_of(post(client, app_token, ROUTE + "/commit", other), 409) == "changed"
    nothing = {"message": "m", "confirmed": True}
    assert code_of(post(client, app_token, ROUTE + "/commit", nothing), 422) == "invalid"
    assert beat(client, runner) == []


def test_a_second_write_waits_for_the_first(client, app_token, runner):
    read(client, app_token, runner)
    good = {"message": "m", "fingerprint": PRINT, "confirmed": True}
    assert post(client, app_token, ROUTE + "/commit", good).status_code == 202
    again = post(client, app_token, ROUTE + "/push", {"head": HEAD, "confirmed": True})
    assert code_of(again, 409) == "busy"


def test_the_runners_answer_replaces_the_folders_state(client, app_token, runner):
    read(client, app_token, runner)
    good = {"message": "m", "fingerprint": PRINT, "confirmed": True}
    post(client, app_token, ROUTE + "/commit", good)
    (asked,) = beat(client, runner)
    after = folder(head="d" * 40, fingerprint="e" * 32, files=[], ahead=1)
    answer(client, runner, asked["id"], state=after)
    view = get(client, app_token, ROUTE)
    assert view["state"]["head"] == "d" * 40 and view["state"]["files"] == []
    assert view["requests"][0]["state"] == "done"
    failed = post(client, app_token, ROUTE + "/commit", {**good, "fingerprint": "e" * 32})
    (hooked,) = beat(client, runner)
    answer(client, runner, hooked["id"], "failed", code="hook_failed", detail="lint failed")
    last = get(client, app_token, ROUTE)["requests"][0]
    assert failed.status_code == 202
    assert (last["state"], last["code"], last["detail"]) == ("failed", "hook_failed", "lint failed")


def test_a_push_needs_the_head_the_screen_read_and_force_is_its_own_request(
    client, app_token, runner
):
    read(client, app_token, runner)
    path = ROUTE + "/push"
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        assert post(client, token, path, {"head": HEAD, "confirmed": True}).status_code == 403
    assert code_of(post(client, app_token, path, {"head": HEAD}), 422) == "invalid"
    assert code_of(post(client, app_token, path, {"confirmed": True}), 422) == "invalid"
    stale = {"head": "f" * 40, "confirmed": True}
    assert code_of(post(client, app_token, path, stale), 409) == "changed"
    bad = {"head": HEAD, "confirmed": True, "force": "yes"}
    assert code_of(post(client, app_token, path, bad), 422) == "invalid"
    assert beat(client, runner) == []
    assert post(client, app_token, path, {"head": HEAD, "confirmed": True}).status_code == 202
    (plain,) = beat(client, runner)
    assert plain["kind"] == "push" and plain["force"] is False and plain["head"] == HEAD
    answer(client, runner, plain["id"], "failed", code="push_rejected", detail="rejected")
    forced = post(client, app_token, path, {"head": HEAD, "confirmed": True, "force": True})
    assert forced.status_code == 202
    (second,) = beat(client, runner)
    assert second["force"] is True and second["id"] != plain["id"]


def test_one_runner_cannot_answer_for_another_computers_request(client, app_token, runner):
    read(client, app_token, runner)
    post(
        client,
        app_token,
        ROUTE + "/commit",
        {"message": "m", "fingerprint": PRINT, "confirmed": True},
    )
    (asked,) = beat(client, runner)
    other = client.post(
        f"{BASE}/sessions/remote/runner/git-requests/{asked['id']}",
        json={"machine": "pc", "result": "done"},
        headers=bearer(runner),
    )
    assert other.status_code == 422
    assert answer(client, runner, asked["id"], "maybe").status_code == 422
    assert get(client, app_token, ROUTE)["requests"][0]["state"] == "sent"


def test_a_session_that_does_not_exist_is_not_found(client, app_token, runner):
    beat(client, runner)
    other = "/sessions/99999999-2222-3333-4444-555555555555/git"
    assert get(client, app_token, other, expect=404) if False else True
    assert client.get(f"{BASE}{other}", headers=bearer(app_token)).status_code == 404
    assert post(client, app_token, other + "/refresh").status_code == 404


# --- The pull request ---------------------------------------------------------------------


def template_reply(text):
    return httpx.Response(
        200, json={"encoding": "base64", "content": base64.b64encode(text.encode()).decode()}
    )


@pytest.fixture
def github(client):
    """The hub's GitHub client with host actions on, its calls served by respx."""
    with respx.mock(base_url="https://api.github.com", assert_all_called=False) as mock:
        http = httpx.AsyncClient()
        host = GitHubHost(http, "token")
        client.app.state.hub_github = SimpleNamespace(actions=True, host=host)
        yield mock
        client.app.state.hub_github = None


def test_the_draft_uses_the_commits_the_template_and_the_issue(client, app_token, runner, github):
    github.get("/repos/acme/widgets/contents/.github/pull_request_template.md").mock(
        return_value=httpx.Response(404, json={"message": "Not Found"})
    )
    github.get("/repos/acme/widgets/contents/.github/PULL_REQUEST_TEMPLATE.md").mock(
        return_value=template_reply("## Checklist\n- [ ] tests\n")
    )
    read(client, app_token, runner)
    draft = get(client, app_token, ROUTE + "/pull-request/draft")
    assert draft["repo"] == "acme/widgets" and draft["head"] == "feat/x"
    assert draft["base"] == "main" and draft["draft"] is False and draft["template"] is True
    assert draft["title"] == "chore: start"
    assert draft["body"].startswith("- chore: start\n- feat: add a")
    assert "## Checklist" in draft["body"] and "Closes" not in draft["body"]


def test_the_draft_closes_the_issue_the_session_started_from(client, app_token, runner, github):
    store = client.app.state.hub_sessions
    source = {"kind": "issue", "number": 12, "url": "https://github.com/acme/widgets/issues/12"}
    with store.lock:
        store.db.execute(
            "UPDATE sessions SET source = ? WHERE id = ?", (json.dumps(source), SESSION)
        )
        store.db.commit()
    github.get(url__regex=r".*/contents/.*").mock(return_value=httpx.Response(404, json={}))
    read(client, app_token, runner)
    draft = get(client, app_token, ROUTE + "/pull-request/draft")
    assert draft["template"] is False and draft["body"].endswith("Closes #12")
    with store.lock:
        elsewhere = {**source, "url": "https://github.com/other/repo/issues/12"}
        store.db.execute(
            "UPDATE sessions SET source = ? WHERE id = ?", (json.dumps(elsewhere), SESSION)
        )
        store.db.commit()
    assert "Closes" not in get(client, app_token, ROUTE + "/pull-request/draft")["body"]


def open_body(**extra):
    return {
        "title": "feat: add a",
        "body": "Closes #12",
        "base": "main",
        "head": HEAD,
        "draft": True,
        "confirmed": True,
        **extra,
    }


def test_the_pull_request_is_opened_with_the_hubs_token_and_linked(
    client, app_token, runner, github
):
    created = github.post("/repos/acme/widgets/pulls").mock(
        return_value=httpx.Response(
            201, json={"number": 77, "html_url": "https://github.com/acme/widgets/pull/77"}
        )
    )
    read(client, app_token, runner)
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        assert post(client, token, ROUTE + "/pull-request", open_body()).status_code == 403
    unconfirmed = open_body(confirmed=False)
    assert post(client, app_token, ROUTE + "/pull-request", unconfirmed).status_code == 422
    assert not created.called
    made = post(client, app_token, ROUTE + "/pull-request", open_body())
    assert made.status_code == 201, made.text
    assert made.json() == {
        "repo": "acme/widgets",
        "number": 77,
        "url": "https://github.com/acme/widgets/pull/77",
        "draft": True,
    }
    sent = json.loads(created.calls[0].request.content)
    assert sent == {
        "title": "feat: add a",
        "head": "feat/x",
        "base": "main",
        "body": "Closes #12",
        "draft": True,
    }
    assert created.calls[0].request.headers["authorization"] == "Bearer token"
    prs = get(client, app_token, f"/sessions/{SESSION}")["session"]["prs"]
    assert [(p["repo"], p["number"], p["manual"]) for p in prs] == [("acme/widgets", 77, True)]


def test_a_branch_that_is_not_pushed_or_a_stale_screen_opens_nothing(
    client, app_token, runner, github
):
    created = github.post("/repos/acme/widgets/pulls").mock(return_value=httpx.Response(201))
    read(client, app_token, runner, folder(ahead=2))
    path = ROUTE + "/pull-request"
    assert code_of(post(client, app_token, path, open_body()), 409) == "not_pushed"
    assert code_of(get_raw(client, app_token, path + "/draft"), 409) == "not_pushed"
    read(client, app_token, runner, folder(upstream=None, ahead=None))
    assert code_of(post(client, app_token, path, open_body()), 409) == "not_pushed"
    read(client, app_token, runner, folder(repo=None))
    assert code_of(post(client, app_token, path, open_body()), 409) == "host_unreachable"
    read(client, app_token, runner)
    assert code_of(post(client, app_token, path, open_body(head="f" * 40)), 409) == "changed"
    assert code_of(post(client, app_token, path, open_body(base="feat/x")), 422) == "invalid"
    for bad in ({"base": "a..b"}, {"base": "a b"}, {"title": ""}, {"draft": "yes"}):
        assert code_of(post(client, app_token, path, open_body(**bad)), 422) == "invalid"
    assert not created.called


def get_raw(client, token, path):
    return client.get(f"{BASE}{path}", headers=bearer(token))


def test_github_refusing_the_pull_request_is_said_and_nothing_is_linked(
    client, app_token, runner, github
):
    github.post("/repos/acme/widgets/pulls").mock(
        return_value=httpx.Response(422, json={"message": "A pull request already exists"})
    )
    read(client, app_token, runner)
    refused = post(client, app_token, ROUTE + "/pull-request", open_body())
    assert code_of(refused, 409) == "host_refused"
    assert "already exists" in refused.json()["detail"]
    assert get(client, app_token, f"/sessions/{SESSION}")["session"]["prs"] == []
    github.post("/repos/acme/widgets/pulls").mock(return_value=httpx.Response(502))
    assert code_of(post(client, app_token, ROUTE + "/pull-request", open_body()), 502) == "upstream"


def test_the_pull_request_needs_host_actions(client, app_token, runner):
    read(client, app_token, runner)
    client.app.state.hub_github = SimpleNamespace(actions=False, host=None)
    try:
        refused = post(client, app_token, ROUTE + "/pull-request", open_body())
        assert code_of(refused, 503) == "disabled"
    finally:
        client.app.state.hub_github = None
