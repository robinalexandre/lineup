"""A computer's MCP servers and skills seen from the apps (hub_agent_mcp.py, docs/hub-api.md
§8.23)."""

from __future__ import annotations

import test_hub_sessions_remote as base
from test_hub_sessions_remote import (
    BASE,
    RIGHTS,
    SID,
    a_session,
    bearer,
    claim,
    code_of,
    event,
    get,
    poll,
    ready,
    send,
    web_and_untrusted,
)

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

ROUTE = "/sessions/computers/mac/agent-mcp"


def post(client, token, path, body=None):
    return client.post(f"{BASE}{path}", json=body or {}, headers=bearer(token))


def answer(client, runner, request_id, body, machine="mac"):
    return client.post(
        f"{BASE}/sessions/remote/runner/mcp-requests/{request_id}",
        json={"machine": machine, **body},
        headers=bearer(runner),
    )


def taken(client, runner, allow="on"):
    return poll(client, runner, version="1.22", mcp_set=allow)["mcp_requests"]


SERVER = {
    "agent": "claude",
    "name": "notes",
    "scope": "user",
    "folder": None,
    "origin": "~/.claude.json",
    "transport": "stdio",
    "health": "ok",
    "off": False,
}


def scanned(client, app_token, runner, servers=None, skills=None):
    taken(client, runner)
    post(client, app_token, ROUTE + "/refresh")
    (sent,) = taken(client, runner)
    body = {"result": "done", "servers": servers or [SERVER], "skills": skills or []}
    assert answer(client, runner, sent["id"], body).status_code == 200


def test_the_feature_is_listed(client, app_token):
    assert "computers_mcp" in get(client, app_token, "/about")["features"]


def test_an_old_runner_is_said_in_words(client, app_token, runner):
    poll(client, runner, version="1.20")
    assert get(client, app_token, ROUTE)["runner"] == "needs_update"
    assert code_of(post(client, app_token, ROUTE + "/refresh"), 409) == "runner_too_old"


def test_a_scan_is_handed_over_once_and_kept_clean(client, app_token, runner):
    taken(client, runner)
    assert post(client, app_token, ROUTE + "/refresh").status_code == 202
    (sent,) = taken(client, runner)
    assert sent["kind"] == "scan" and taken(client, runner) == []
    dirty = {
        **SERVER,
        "command": "npx --token sk-secret",
        "url": "https://x.example/?k=1",
        "origin": "~/.claude.json\x07",
    }
    servers = [
        dirty,
        {**SERVER, "name": "$(rm -rf /)"},
        {**SERVER, "agent": "evil"},
        {**SERVER, "scope": "somewhere"},
        {**SERVER, "name": "web", "transport": "carrier pigeon", "health": "great", "off": "yes"},
    ]
    skills = [
        {
            "agent": "codex",
            "name": "review",
            "scope": "project",
            "folder": "widgets",
            "origin": ".agents/skills",
            "path": "/Users/me",
        }
    ]
    done = {"result": "done", "servers": servers, "skills": skills, "extra": 1}
    answer(client, runner, sent["id"], done)
    view = get(client, app_token, ROUTE)
    assert view["allow"] == "on" and view["runner"] == "ready"
    first, second = view["servers"]
    assert set(first) == {
        "agent",
        "name",
        "scope",
        "folder",
        "origin",
        "transport",
        "health",
        "off",
        "checked",
    }
    assert first["origin"] == "~/.claude.json"
    assert second["transport"] is None and second["health"] == "unknown" and second["off"] is False
    assert view["skills"] == [
        {
            "agent": "codex",
            "name": "review",
            "scope": "project",
            "folder": "widgets",
            "origin": ".agents/skills",
        }
    ]
    assert "sk-secret" not in str(view)


def test_turning_a_server_off_needs_a_trusted_device(client, app_token, runner):
    scanned(client, app_token, runner)
    web, untrusted = web_and_untrusted(client)
    body = {"agent": "claude", "name": "notes", "off": True}
    for token in (web, untrusted):
        assert post(client, token, ROUTE + "/servers", body).status_code == 403
    assert taken(client, runner) == []
    assert post(client, app_token, ROUTE + "/servers", body).status_code == 202
    (request,) = taken(client, runner)
    assert request["kind"] == "set" and request["target"] == "claude:notes:off"


def test_only_a_server_the_scan_listed_can_be_turned_off(client, app_token, runner):
    scanned(client, app_token, runner)
    route = ROUTE + "/servers"
    made_up = post(client, app_token, route, {"agent": "claude", "name": "ghost", "off": True})
    assert code_of(made_up, 404) == "not_found"
    for bad in (
        {"agent": "rm", "name": "notes", "off": True},
        {"agent": "claude", "name": "a;b", "off": True},
        {"agent": "claude", "name": "notes", "off": "yes"},
    ):
        assert code_of(post(client, app_token, route, bad), 422) == "invalid"
    # Turning one back on is always asked, even for a name no longer listed.
    on = post(client, app_token, route, {"agent": "claude", "name": "ghost", "off": False})
    assert on.status_code == 202


def test_the_computers_switch_refuses_at_once(client, app_token, runner):
    scanned(client, app_token, runner)
    taken(client, runner, allow="off")
    refused = post(
        client, app_token, ROUTE + "/servers", {"agent": "claude", "name": "notes", "off": True}
    )
    assert code_of(refused, 409) == "mcp_set_off"
    assert taken(client, runner, allow="off") == []


def test_the_outcome_of_a_request_is_shown(client, app_token, runner):
    scanned(client, app_token, runner)
    post(client, app_token, ROUTE + "/servers", {"agent": "claude", "name": "notes", "off": True})
    (request,) = taken(client, runner)
    done = {"result": "done", "servers": [{**SERVER, "off": True}], "skills": []}
    answer(client, runner, request["id"], done)
    view = get(client, app_token, ROUTE)
    assert view["servers"][0]["off"] is True
    assert view["requests"][0]["state"] == "done" and view["requests"][0]["kind"] == "set"


def test_only_the_runner_of_that_computer_answers(client, app_token, runner):
    taken(client, runner)
    post(client, app_token, ROUTE + "/refresh")
    (sent,) = taken(client, runner)
    other = answer(client, runner, sent["id"], {"result": "done"}, machine="other")
    assert other.status_code == 422
    path = f"{BASE}/sessions/remote/runner/mcp-requests/{sent['id']}"
    as_app = client.post(path, json={"machine": "mac", "result": "done"}, headers=bearer(app_token))
    assert as_app.status_code in (401, 403)


def test_a_session_rights_page_gets_what_its_run_loaded(client, app_token, uploader, runner):
    a_session(client, uploader)
    ready(client, app_token, runner)
    command = send(client, app_token).json()["command"]
    claim(client, runner, command["id"])
    mcp = {
        "servers": [
            {
                "name": "notes",
                "scope": "user",
                "origin": "~/.claude.json",
                "off": True,
                "command": "npx",
            },
            {"name": "$(x)", "scope": "user", "origin": "x", "off": False},
        ],
        "skills": [{"name": "review", "scope": "project", "origin": ".claude/skills"}],
    }
    assert (
        event(client, runner, command["id"], "started", rights={**RIGHTS, "mcp": mcp}).status_code
        == 200
    )
    rights = get(client, app_token, f"/sessions/{SID}/rights")["rights"]
    assert rights["mcp"] == {
        "servers": [{"name": "notes", "scope": "user", "origin": "~/.claude.json", "off": True}],
        "skills": [{"name": "review", "scope": "project", "origin": ".claude/skills"}],
        "truncated": False,
    }
