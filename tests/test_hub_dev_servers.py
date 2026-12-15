"""A session's dev servers seen from the apps (hub_dev_servers.py, docs/hub-api.md §8.15)."""

from __future__ import annotations

import pytest
import test_hub_sessions_remote as base
from test_hub_sessions_remote import BASE, bearer, code_of, get, poll, web_and_untrusted

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

SESSION = "11111111-2222-3333-4444-555555555555"
ROUTE = f"/sessions/{SESSION}/dev-servers"
STRANGER = "99999999-2222-3333-4444-555555555555"


@pytest.fixture(autouse=True)
def the_session(client, uploader):
    base.a_session(client, uploader, SESSION)


def post(client, token, path, body=None):
    return client.post(f"{BASE}{path}", json=body or {}, headers=bearer(token))


def report(client, runner, servers):
    return client.post(
        f"{BASE}/sessions/remote/runner/dev-servers",
        json={"machine": "mac", "servers": servers},
        headers=bearer(runner),
    )


def beat(client, runner, switch="on", host="mac.local"):
    extra = {"dev_servers": switch, "version": "1.16"}
    if host:
        extra["dev_host"] = host
    return poll(client, runner, **extra)["dev_server_requests"]


def server(port=3000, **extra):
    return {"session_id": SESSION, "port": port, "bind": "all", "process": "node", **extra}


def test_a_runner_reports_only_sessions_its_computer_owns(client, app_token, runner):
    beat(client, runner)
    mine, foreign = server(3000), {**server(3001), "session_id": STRANGER}
    report(client, runner, [mine, foreign])
    assert [s["port"] for s in get(client, app_token, ROUTE)["servers"]] == [3000]
    other = f"/sessions/{STRANGER}/dev-servers"
    assert get(client, app_token, other)["servers"] == []
    stopped = post(client, app_token, other + "/3001/stop", {"confirmed": True})
    assert stopped.status_code == 404
    assert beat(client, runner) == []


def test_the_feature_is_listed(client, app_token):
    assert "sessions_dev_servers" in get(client, app_token, "/about")["features"]


def test_nothing_is_shown_for_a_computer_whose_runner_has_not_turned_it_on(
    client, app_token, runner
):
    beat(client, runner, switch="off")
    assert report(client, runner, [server()]).json() == {"kept": False}
    assert get(client, app_token, ROUTE)["servers"] == []
    beat(client, runner)
    assert report(client, runner, [server()]).json() == {"kept": True}
    assert len(get(client, app_token, ROUTE)["servers"]) == 1
    beat(client, runner, switch="off")
    assert get(client, app_token, ROUTE)["servers"] == []


def test_a_server_opens_at_the_address_the_user_set_and_nowhere_else(client, app_token, runner):
    beat(client, runner)
    report(client, runner, [server(3000, path="/docs"), server(4000, bind="local")])
    view = get(client, app_token, ROUTE)
    first, second = view["servers"]
    assert view["host"] == "mac.local" and view["machine"] == "mac"
    assert first["url"] == "http://mac.local:3000/docs" and first["open_blocked"] is None
    assert first["process"] == "node"
    assert second["url"] is None and second["open_blocked"] == "local_only"
    beat(client, runner, host="localhost")
    assert get(client, app_token, ROUTE)["servers"][1]["url"] == "http://localhost:4000"
    beat(client, runner, host=None)
    assert get(client, app_token, ROUTE)["servers"][0]["open_blocked"] == "no_address"


def test_an_address_that_is_not_a_plain_host_is_never_used(client, app_token, runner):
    for bad in ("http://evil.example", "a.example/x?y", "a b", "x;y", "evil.example:80"):
        beat(client, runner, host=bad)
        report(client, runner, [server()])
        view = get(client, app_token, ROUTE)
        assert view["host"] is None and view["servers"][0]["url"] is None


def test_what_a_runner_reports_is_cleaned(client, app_token, runner):
    beat(client, runner)
    junk = [
        server(0),
        server(70000),
        server(True),
        {"session_id": "../x", "port": 80},
        {"port": 80},
        "no",
        server(3000, path="http://evil.example/"),
        server(3001, process="x" * 500, title="Page", pid=1, folder="/Users/me", token="secret"),
    ]
    report(client, runner, junk)
    servers = get(client, app_token, ROUTE)["servers"]
    assert [s["port"] for s in servers] == [3000, 3001]
    assert servers[0]["url"] == "http://mac.local:3000"
    assert len(servers[1]["process"]) == 40
    assert set(servers[1]) == {"port", "process", "bind", "url", "open_blocked", "stop"}


def test_one_runner_cannot_report_for_another_computer(client, app_token, runner):
    beat(client, runner)
    other = client.post(
        f"{BASE}/sessions/remote/runner/dev-servers",
        json={"machine": "pc", "servers": [server()]},
        headers=bearer(runner),
    )
    assert other.status_code == 422
    assert get(client, app_token, ROUTE)["servers"] == []


def test_a_stop_needs_a_trusted_device_and_a_confirmation(client, app_token, runner):
    beat(client, runner)
    report(client, runner, [server()])
    path = ROUTE + "/3000/stop"
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        assert post(client, token, path, {"confirmed": True}).status_code == 403
    assert code_of(post(client, app_token, path), 422) == "invalid"
    assert beat(client, runner) == []
    assert post(client, app_token, path, {"confirmed": True}).status_code == 202
    (asked,) = beat(client, runner)
    assert asked["session_id"] == SESSION and asked["port"] == 3000
    assert beat(client, runner) == []


def test_a_stop_for_a_port_that_was_not_reported_for_the_session_is_refused(
    client, app_token, runner
):
    beat(client, runner)
    report(client, runner, [server()])
    for port in (3001, 22):
        assert (
            post(client, app_token, f"{ROUTE}/{port}/stop", {"confirmed": True}).status_code == 404
        )
    other = "/sessions/99999999-2222-3333-4444-555555555555/dev-servers/3000/stop"
    assert post(client, app_token, other, {"confirmed": True}).status_code == 404
    assert beat(client, runner) == []


def test_a_stop_is_refused_for_a_runner_that_is_too_old(client, app_token, runner):
    poll(client, runner, dev_servers="on", version="1.16")
    report(client, runner, [server()])
    poll(client, runner, dev_servers="on", version="1.15")
    refused = post(client, app_token, ROUTE + "/3000/stop", {"confirmed": True})
    assert code_of(refused, 409) == "runner_too_old"


def test_the_runners_answer_is_kept_with_the_server(client, app_token, runner):
    beat(client, runner)
    report(client, runner, [server()])
    post(client, app_token, ROUTE + "/3000/stop", {"confirmed": True})
    (asked,) = beat(client, runner)
    answered = client.post(
        f"{BASE}/sessions/remote/runner/dev-server-requests/{asked['id']}",
        json={"machine": "mac", "result": "refused", "code": "not_found"},
        headers=bearer(runner),
    )
    assert answered.status_code == 200
    stop = get(client, app_token, ROUTE)["servers"][0]["stop"]
    assert stop == {"id": asked["id"], "state": "refused", "code": "not_found"}
    bad = client.post(
        f"{BASE}/sessions/remote/runner/dev-server-requests/{asked['id']}",
        json={"machine": "mac", "result": "maybe"},
        headers=bearer(runner),
    )
    assert bad.status_code == 422
