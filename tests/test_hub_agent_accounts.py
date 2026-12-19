"""A computer's accounts per agent seen from the apps (hub_agent_accounts.py, docs/hub-api.md
§8.27), and the plan windows read for the account in use (hub_session_usage.py, §8.6)."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

import test_hub_sessions_remote as base
from test_hub_sessions_remote import BASE, bearer, code_of, get, poll, web_and_untrusted

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

ROUTE = "/sessions/computers/mac/agent-accounts"


def post(client, token, path, body=None):
    return client.post(f"{BASE}{path}", json=body or {}, headers=bearer(token))


def answer(client, runner, request_id, body, machine="mac"):
    return client.post(
        f"{BASE}/sessions/remote/runner/account-requests/{request_id}",
        json={"machine": machine, **body},
        headers=bearer(runner),
    )


def taken(client, runner):
    return poll(client, runner, version="1.23")["account_requests"]


def view(**changes):
    found = {
        "auto": False,
        "agents": [
            {
                "agent": "claude",
                "accounts": [
                    {
                        "id": "default",
                        "label": None,
                        "active": True,
                        "signed_in": True,
                        "limited_until": None,
                    },
                    {
                        "id": "work",
                        "label": "Work",
                        "active": False,
                        "signed_in": False,
                        "limited_until": None,
                    },
                ],
            }
        ],
        "events": [],
    }
    found.update(changes)
    return found


def scanned(client, app_token, runner, accounts=None):
    taken(client, runner)
    post(client, app_token, ROUTE + "/refresh")
    (sent,) = taken(client, runner)
    done = {"result": "done", "accounts": accounts or view()}
    assert answer(client, runner, sent["id"], done).status_code == 200


def test_the_feature_is_listed(client, app_token):
    features = get(client, app_token, "/about")["features"]
    assert "computers_accounts" in features and "sessions_stats" in features


def test_an_old_runner_is_said_in_words(client, app_token, runner):
    poll(client, runner, version="1.22")
    assert get(client, app_token, ROUTE)["runner"] == "needs_update"
    assert code_of(post(client, app_token, ROUTE + "/refresh"), 409) == "runner_too_old"


def test_a_scan_is_handed_over_once_and_the_view_kept_clean(client, app_token, runner):
    taken(client, runner)
    assert post(client, app_token, ROUTE + "/refresh").status_code == 202
    (sent,) = taken(client, runner)
    assert sent["kind"] == "scan" and taken(client, runner) == []
    dirty = view()
    dirty["agents"][0]["accounts"][1].update(
        home="/Users/me/.claude-work", email="me@example.com", token="sk-secret"
    )
    dirty["agents"][0]["accounts"].append({"id": "../etc", "label": "Evil", "active": True})
    dirty["agents"].append({"agent": "evil", "accounts": [{"id": "x"}]})
    dirty["events"] = [
        {
            "at": "2026-12-01T10:00:00Z",
            "kind": "auto_switch",
            "agent": "claude",
            "from": "default",
            "to": "work",
            "resets_at": "2026-12-01T15:00:00Z",
            "path": "/Users/me",
        },
        {"at": "not a date", "kind": "auto_switch"},
    ]
    answer(client, runner, sent["id"], {"result": "done", "accounts": dirty})
    seen = get(client, app_token, ROUTE)
    assert seen["runner"] == "ready" and seen["auto"] is False
    (agent,) = seen["agents"]
    assert [a["id"] for a in agent["accounts"]] == ["default", "work"]
    assert set(agent["accounts"][1]) == {"id", "label", "active", "signed_in", "limited_until"}
    (kept,) = seen["events"]
    assert kept["from"] == "default" and kept["to"] == "work" and "path" not in kept
    for secret in ("/Users/me", "me@example.com", "sk-secret"):
        assert secret not in str(seen)


def test_the_view_survives_a_new_request_and_is_kept_by_the_hub(client, app_token, runner):
    scanned(client, app_token, runner)
    post(client, app_token, ROUTE + "/refresh")
    seen = get(client, app_token, ROUTE)
    assert len(seen["agents"][0]["accounts"]) == 2 and seen["reported_at"]


def test_switching_needs_a_trusted_device(client, app_token, runner):
    scanned(client, app_token, runner)
    web, untrusted = web_and_untrusted(client)
    body = {"agent": "claude", "account": "work"}
    for token in (web, untrusted):
        assert post(client, token, ROUTE + "/switch", body).status_code == 403
    assert taken(client, runner) == []
    assert post(client, app_token, ROUTE + "/switch", body).status_code == 202
    (request,) = taken(client, runner)
    assert request["kind"] == "switch" and request["target"] == "claude:work"


def test_the_hub_names_only_an_id_the_runner_declared(client, app_token, runner):
    scanned(client, app_token, runner)
    for account in ("other", "default2"):
        body = {"agent": "claude", "account": account}
        assert post(client, app_token, ROUTE + "/switch", body).status_code == 404
    assert (
        post(
            client, app_token, ROUTE + "/switch", {"agent": "codex", "account": "work"}
        ).status_code
        == 404
    )
    assert (
        post(client, app_token, ROUTE + "/switch", {"agent": "x", "account": "work"}).status_code
        == 422
    )
    assert (
        post(
            client, app_token, ROUTE + "/switch", {"agent": "claude", "account": "../x"}
        ).status_code
        == 422
    )
    assert taken(client, runner) == []


def test_a_switch_before_any_scan_is_refused(client, app_token, runner):
    taken(client, runner)
    body = {"agent": "claude", "account": "work"}
    assert post(client, app_token, ROUTE + "/switch", body).status_code == 404


def test_the_runner_answers_only_for_its_own_computer(client, app_token, runner):
    taken(client, runner)
    post(client, app_token, ROUTE + "/refresh")
    (sent,) = taken(client, runner)
    other = answer(client, runner, sent["id"], {"result": "done"}, machine="pc")
    assert other.status_code == 422
    assert answer(client, runner, "ac_nothere", {"result": "done"}).status_code == 404
    assert answer(client, runner, sent["id"], {"result": "maybe"}).status_code == 422


def test_an_unasked_report_replaces_the_view(client, app_token, runner):
    scanned(client, app_token, runner)
    event = {
        "at": "2026-12-01T10:00:00Z",
        "kind": "auto_switch",
        "agent": "claude",
        "from": "default",
        "to": "work",
        "resets_at": None,
    }
    switched = view(events=[event])
    switched["agents"][0]["accounts"][0]["active"] = False
    switched["agents"][0]["accounts"][1]["active"] = True
    sent = client.post(
        f"{BASE}/sessions/remote/runner/accounts",
        json={"machine": "mac", "accounts": switched},
        headers=bearer(runner),
    )
    assert sent.status_code == 200
    seen = get(client, app_token, ROUTE)
    assert [a["active"] for a in seen["agents"][0]["accounts"]] == [False, True]
    assert seen["events"][0]["kind"] == "auto_switch"
    bad = client.post(
        f"{BASE}/sessions/remote/runner/accounts",
        json={"machine": "mac", "accounts": "nope"},
        headers=bearer(runner),
    )
    assert bad.status_code == 422
    assert client.post(
        f"{BASE}/sessions/remote/runner/accounts",
        json={"machine": "mac", "accounts": view()},
        headers=bearer(app_token),
    ).status_code in (401, 403)


def test_the_apps_cannot_answer_for_the_runner(client, app_token, runner):
    taken(client, runner)
    post(client, app_token, ROUTE + "/refresh")
    (sent,) = taken(client, runner)
    forged = client.post(
        f"{BASE}/sessions/remote/runner/account-requests/{sent['id']}",
        json={"machine": "mac", "result": "done"},
        headers=bearer(app_token),
    )
    assert forged.status_code in (401, 403)


# --- The plan windows read for the account in use ------------------------------------------


def window(used, hours=3):
    stamp = (datetime.now(UTC) + timedelta(hours=hours)).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {"used_percentage": used, "resets_at": stamp}


def report(client, uploader, minutes_ago, used, source="statusline", **extra):
    seen = (datetime.now(UTC) - timedelta(minutes=minutes_ago)).strftime("%Y-%m-%dT%H:%M:%SZ")
    body = {
        "machine": "mac",
        "observed_at": seen,
        "source": source,
        "five_hour": window(used),
        **extra,
    }
    return client.put(f"{BASE}/sessions/usage", json=body, headers=bearer(uploader))


def test_a_reading_for_another_account_replaces_a_newer_one(client, app_token, uploader):
    assert report(client, uploader, 1, 90).json()["stored"] is True
    # Older, same account: history only.
    assert report(client, uploader, 5, 10).json()["stored"] is False
    # Older, but for the account the user just switched to: it is what the gauge shows now.
    assert report(client, uploader, 5, 10, account="work").json()["stored"] is True
    (machine,) = get(client, app_token, "/sessions/usage")["machines"]
    assert machine["account"] == "work"
    assert machine["windows"][0]["used_percentage"] == 10
    # Back on the computer's own account, whose reading is older than the stored one.
    assert report(client, uploader, 8, 20).json()["stored"] is True
    (machine,) = get(client, app_token, "/sessions/usage")["machines"]
    assert "account" not in machine


def test_the_codex_windows_follow_the_account_too(client, app_token, uploader):
    assert report(client, uploader, 1, 90, source="codex").json()["stored"] is True
    assert report(client, uploader, 5, 10, source="codex").json()["stored"] is False
    assert report(client, uploader, 5, 10, source="codex", account="alt").json()["stored"] is True
    codex = get(client, app_token, "/sessions/usage")["codex"]
    assert codex["machines"][0]["account"] == "alt"


def test_an_account_that_is_not_an_id_is_refused(client, uploader):
    assert report(client, uploader, 1, 10, account="../x").status_code == 422
    assert report(client, uploader, 1, 10, account=5).status_code == 422
