"""A computer's worktrees managed from the apps (hub_worktree_manage.py, docs/hub-api.md §8.13)."""

from __future__ import annotations

import test_hub_sessions_remote as base
from test_hub_sessions_remote import BASE, bearer, code_of, get, poll, web_and_untrusted

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

WT = "wt_0123456789abcdef"
BR = "br_0123456789abcdef"


def listing():
    item = {
        "id": WT,
        "repo": "widgets",
        "branch": "feat/export",
        "name": "lineup-feat-export",
        "sessions": [base.SID, 7],
        "size_bytes": 1234,
        "size_complete": True,
        "last_activity": "2026-12-14T10:00:00Z",
        "local": "uncommitted",
        "uncommitted": 2,
        "unpushed": 0,
        "ignored_files": 0,
        "made_branch": True,
    }
    return {
        "worktrees": [item, {"id": "nope"}],
        "branches": [{"id": BR, "repo": "widgets", "branch": "feat/old", "commits": 3}],
    }


ROUTE = "/sessions/computers/mac/worktrees"


def post(client, token, path, body=None):
    return client.post(f"{BASE}{path}", json=body or {}, headers=bearer(token))


def answer(client, runner, request_id, body, machine="mac"):
    return client.post(
        f"{BASE}/sessions/remote/runner/worktree-requests/{request_id}",
        json={"machine": machine, **body},
        headers=bearer(runner),
    )


def taken(client, runner):
    return poll(client, runner, version="1.14", manage="on")["worktree_requests"]


def listed(client, app_token, runner):
    taken(client, runner)
    post(client, app_token, ROUTE + "/refresh")
    (sent,) = taken(client, runner)
    answer(client, runner, sent["id"], {"result": "done", "inventory": listing()})


def test_the_feature_is_listed(client, app_token):
    assert "sessions_worktrees" in get(client, app_token, "/about")["features"]


def test_an_old_runner_is_said_in_words(client, app_token, runner):
    poll(client, runner, version="1.13")
    view = get(client, app_token, ROUTE)
    assert view["runner"] == "needs_update" and view["worktrees"] == []
    assert code_of(post(client, app_token, ROUTE + "/refresh"), 409) == "runner_too_old"


def test_a_refresh_is_handed_over_once_and_its_list_shown(client, app_token, runner):
    taken(client, runner)
    started = post(client, app_token, ROUTE + "/refresh")
    assert started.status_code == 202
    again = post(client, app_token, ROUTE + "/refresh").json()["request"]
    assert again["id"] == started.json()["request"]["id"], "the one waiting is reused"
    (sent,) = taken(client, runner)
    assert sent["kind"] == "list" and sent["target"] is None
    assert taken(client, runner) == []
    answer(client, runner, sent["id"], {"result": "done", "inventory": listing()})
    view = get(client, app_token, ROUTE)
    assert view["manage"] == "on" and view["requests"][0]["state"] == "done"
    (shown,) = view["worktrees"]
    assert shown["size_bytes"] == 1234 and shown["local"] == "uncommitted"
    assert shown["sessions"] == [base.SID] and shown["prs"] == []
    assert view["branches"] == [{"id": BR, "repo": "widgets", "branch": "feat/old", "commits": 3}]


def test_a_removal_names_the_worktree_by_id_and_leaves_the_list(client, app_token, runner):
    listed(client, app_token, runner)
    removal = post(client, app_token, f"{ROUTE}/{WT}/remove", {"confirmed": True})
    assert removal.status_code == 202, removal.text
    (request,) = taken(client, runner)
    assert request == {"id": request["id"], "kind": "remove", "target": WT, "force": False}
    answer(client, runner, request["id"], {"result": "done", "freed_bytes": 4096})
    view = get(client, app_token, ROUTE)
    assert view["worktrees"] == []
    done = [r for r in view["requests"] if r["kind"] == "remove"][0]
    assert done["state"] == "done" and done["freed_bytes"] == 4096


def test_lost_work_asks_again_and_force_needs_a_trusted_device(client, app_token, runner):
    taken(client, runner)
    first = post(client, app_token, f"{ROUTE}/{WT}/remove", {"confirmed": True}).json()
    (request,) = taken(client, runner)
    lost = {"uncommitted": 2, "unpushed": 1, "ignored_files": 0, "path": "/etc"}
    refused = {"result": "refused", "code": "needs_force", "detail": "Work would go.", "lost": lost}
    answer(client, runner, request["id"], refused)
    view = get(client, app_token, ROUTE)
    said = [r for r in view["requests"] if r["id"] == first["request"]["id"]][0]
    assert said["state"] == "refused" and said["code"] == "needs_force"
    assert said["lost"] == {"uncommitted": 2, "unpushed": 1, "ignored_files": 0}
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        forced = post(client, token, f"{ROUTE}/{WT}/remove", {"confirmed": True, "force": True})
        assert forced.status_code == 403, forced.text
    forced = post(client, app_token, f"{ROUTE}/{WT}/remove", {"confirmed": True, "force": True})
    assert forced.status_code == 202
    (again,) = taken(client, runner)
    assert again["force"] is True


def test_a_removal_needs_a_trusted_device_even_without_force(client, app_token, runner):
    taken(client, runner)
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        removal = post(client, token, f"{ROUTE}/{WT}/remove", {"confirmed": True})
        assert removal.status_code == 403, removal.text
    assert taken(client, runner) == []


def test_nothing_is_queued_unconfirmed_or_for_a_made_up_id(client, app_token, runner):
    taken(client, runner)
    assert code_of(post(client, app_token, f"{ROUTE}/{WT}/remove"), 422) == "invalid"
    assert post(client, app_token, f"{ROUTE}/wt_zz/remove", {"confirmed": True}).status_code == 404
    bad = "/sessions/computers/mac/branches/main/delete"
    assert post(client, app_token, bad, {"confirmed": True}).status_code == 404
    assert taken(client, runner) == []


def test_deleting_a_branch_needs_a_trusted_device(client, app_token, runner):
    taken(client, runner)
    path = f"/sessions/computers/mac/branches/{BR}/delete"
    web, untrusted = web_and_untrusted(client)
    assert post(client, web, path, {"confirmed": True}).status_code == 403
    assert post(client, untrusted, path, {"confirmed": True}).status_code == 403
    assert code_of(post(client, app_token, path), 422) == "invalid"
    assert post(client, app_token, path, {"confirmed": True}).status_code == 202
    (request,) = taken(client, runner)
    assert request["kind"] == "delete_branch" and request["target"] == BR


def test_a_branch_kept_by_a_removal_asks_for_a_fresh_list(client, app_token, runner):
    taken(client, runner)
    post(client, app_token, f"{ROUTE}/{WT}/remove", {"confirmed": True})
    (request,) = taken(client, runner)
    done = {"result": "done", "freed_bytes": 1, "branch_kept": True}
    answer(client, runner, request["id"], done)
    (relist,) = taken(client, runner)
    assert relist["kind"] == "list"


def test_only_the_runner_of_that_computer_answers(client, app_token, runner):
    taken(client, runner)
    post(client, app_token, ROUTE + "/refresh")
    (sent,) = taken(client, runner)
    wrong = answer(client, runner, sent["id"], {"result": "done"}, machine="other")
    assert wrong.status_code == 422
    path = f"{BASE}/sessions/remote/runner/worktree-requests/{sent['id']}"
    as_app = client.post(path, json={"machine": "mac", "result": "done"}, headers=bearer(app_token))
    assert as_app.status_code in (401, 403)
