"""A computer's agent programs seen from the apps (hub_agent_clis.py, docs/hub-api.md §8.18)."""

from __future__ import annotations

import test_hub_sessions_remote as base
from test_hub_sessions_remote import BASE, bearer, code_of, get, poll, web_and_untrusted

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

ROUTE = "/sessions/computers/mac/agent-clis"


def post(client, token, path, body=None):
    return client.post(f"{BASE}{path}", json=body or {}, headers=bearer(token))


def answer(client, runner, request_id, body, machine="mac"):
    return client.post(
        f"{BASE}/sessions/remote/runner/cli-requests/{request_id}",
        json={"machine": machine, **body},
        headers=bearer(runner),
    )


def taken(client, runner, update="on"):
    return poll(client, runner, version="1.15", cli_update=update, cli_auto="off")["cli_requests"]


def test_the_feature_is_listed(client, app_token):
    assert "computers_clis" in get(client, app_token, "/about")["features"]


def test_an_old_runner_is_said_in_words(client, app_token, runner):
    poll(client, runner, version="1.14")
    assert get(client, app_token, ROUTE)["runner"] == "needs_update"
    assert code_of(post(client, app_token, ROUTE + "/refresh"), 409) == "runner_too_old"


def test_a_scan_is_handed_over_once_and_answered_in_yes_and_no(client, app_token, runner):
    taken(client, runner)
    started = post(client, app_token, ROUTE + "/refresh")
    assert started.status_code == 202
    (sent,) = taken(client, runner)
    assert sent["kind"] == "scan" and sent["target"] is None and taken(client, runner) == []
    claude = {
        "id": "claude",
        "installed": True,
        "version": "2.1.5",
        "latest": "2.2.0",
        "outdated": True,
        "signed_in": True,
        "can_update": True,
        "supports": {"live": True, "plan": False},
        "token": "sk-secret",
        "email": "me@example.com",
    }
    codex = {"id": "codex", "installed": True, "version": "$(rm -rf /)", "signed_in": "maybe"}
    answer(client, runner, sent["id"], {"result": "done", "clis": [claude, codex, {"id": "evil"}]})
    view = get(client, app_token, ROUTE)
    assert view["update"] == "on" and view["runner"] == "ready"
    first, second = view["clis"]
    assert first["version"] == "2.1.5" and first["outdated"] is True and first["signed_in"] is True
    assert first["supports"] == ["live"]
    assert set(first) == {
        "id",
        "installed",
        "version",
        "latest",
        "outdated",
        "signed_in",
        "can_update",
        "minimum",
        "meets_minimum",
        "supports",
    }
    assert second["version"] is None and second["signed_in"] is None
    assert first["minimum"] is None and first["meets_minimum"] is None


def test_the_checks_and_the_log_are_kept_clean(client, app_token, runner):
    taken(client, runner)
    post(client, app_token, ROUTE + "/doctor")
    post(client, app_token, ROUTE + "/log")
    first, second = taken(client, runner)
    assert {first["kind"], second["kind"]} == {"doctor", "log"}
    checks = [
        {"id": "git", "status": "ok"},
        {"id": "tool", "status": "fail", "subject": "widgets:pnpm"},
        {"id": "disk", "status": "warn", "value": 900},
        {"id": "made_up", "status": "fail"},
        {"id": "git", "status": "bad"},
    ]
    done = {"result": "done", "checks": checks}
    answer(client, runner, first["id"] if first["kind"] == "doctor" else second["id"], done)
    lines = {"result": "done", "log": ["2026-12-15 started", 7, "x" * 500]}
    answer(client, runner, first["id"] if first["kind"] == "log" else second["id"], lines)
    view = get(client, app_token, ROUTE)
    assert [c["id"] for c in view["checks"]] == ["git", "tool", "disk"]
    assert view["checks"][2]["value"] == 900
    assert len(view["log"]) == 2 and len(view["log"][1]) == 240


def test_an_update_needs_a_trusted_device_and_a_confirmation(client, app_token, runner):
    taken(client, runner)
    path = ROUTE + "/claude/update"
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        assert post(client, token, path, {"confirmed": True}).status_code == 403
    assert code_of(post(client, app_token, path), 422) == "invalid"
    assert post(client, app_token, ROUTE + "/rm/update", {"confirmed": True}).status_code == 404
    assert taken(client, runner) == []
    assert post(client, app_token, path, {"confirmed": True}).status_code == 202
    (request,) = taken(client, runner)
    assert request["kind"] == "update" and request["target"] == "claude"


def test_an_update_is_refused_at_once_while_the_computers_switch_is_off(client, app_token, runner):
    taken(client, runner, update="off")
    refused = post(client, app_token, ROUTE + "/claude/update", {"confirmed": True})
    assert code_of(refused, 409) == "cli_update_off"
    assert taken(client, runner, update="off") == []


def test_the_outcome_of_an_update_is_shown(client, app_token, runner):
    taken(client, runner)
    post(client, app_token, ROUTE + "/claude/update", {"confirmed": True})
    (request,) = taken(client, runner)
    failed = {"result": "failed", "code": "timeout", "detail": "exit 124 in /Users/me"}
    answer(client, runner, request["id"], failed)
    (said,) = get(client, app_token, ROUTE)["requests"]
    assert said["state"] == "failed" and said["code"] == "timeout"


def test_only_the_runner_of_that_computer_answers(client, app_token, runner):
    taken(client, runner)
    post(client, app_token, ROUTE + "/refresh")
    (sent,) = taken(client, runner)
    assert (
        answer(client, runner, sent["id"], {"result": "done"}, machine="other").status_code == 422
    )
    path = f"{BASE}/sessions/remote/runner/cli-requests/{sent['id']}"
    as_app = client.post(path, json={"machine": "mac", "result": "done"}, headers=bearer(app_token))
    assert as_app.status_code in (401, 403)
