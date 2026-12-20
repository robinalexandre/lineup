"""A real health check of one MCP server, asked from a trusted app (hub_agent_mcp.py,
docs/hub-api.md §8.23): the runner looks the entry up itself, the hub only ever holds one
word: ok, sign_in or failed."""

from __future__ import annotations

import test_hub_agent_mcp as mcp
from test_hub_agent_mcp import ROUTE, SERVER, answer, post
from test_hub_sessions_remote import code_of, get, poll, web_and_untrusted

client, app_token, runner = mcp.client, mcp.app_token, mcp.runner
env, uploader = mcp.env, mcp.uploader


def taken(client, runner, probe="on"):
    return poll(client, runner, version="1.23", mcp_set="on")["mcp_requests"]


def scanned(client, app_token, runner, probe="on"):
    taken(client, runner)
    post(client, app_token, ROUTE + "/refresh")
    (sent,) = taken(client, runner)
    body = {"result": "done", "servers": [SERVER], "skills": [], "probe": probe}
    assert answer(client, runner, sent["id"], body).status_code == 200


GOOD = {"agent": "claude", "name": "notes"}


def test_a_check_needs_a_trusted_device_and_a_server_the_scan_listed(client, app_token, runner):
    scanned(client, app_token, runner)
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        assert post(client, token, ROUTE + "/health", GOOD).status_code == 403
    assert code_of(post(client, app_token, ROUTE + "/health", {**GOOD, "name": "x"}), 404)
    elsewhere = {**GOOD, "folder": "widgets"}
    assert code_of(post(client, app_token, ROUTE + "/health", elsewhere), 404)
    for bad in ({"agent": "evil"}, {"name": "$(rm)"}, {"folder": 5}):
        assert code_of(post(client, app_token, ROUTE + "/health", {**GOOD, **bad}), 422)
    assert taken(client, runner) == []


def test_the_request_names_only_the_server_and_the_answer_is_one_word(client, app_token, runner):
    scanned(client, app_token, runner)
    assert post(client, app_token, ROUTE + "/health", GOOD).status_code == 202
    (asked,) = taken(client, runner)
    assert asked["kind"] == "health"
    assert (asked["agent"], asked["name"], asked["folder"]) == ("claude", "notes", None)
    done = {"result": "done", "health": "sign_in", "command": "npx --token sk-secret"}
    answer(client, runner, asked["id"], done)
    view = get(client, app_token, ROUTE)
    assert view["servers"][0]["checked"]["state"] == "sign_in"
    assert view["requests"][0]["health"] == "sign_in" and "sk-secret" not in str(view)


def test_an_answer_that_is_not_a_known_word_is_not_kept(client, app_token, runner):
    scanned(client, app_token, runner)
    post(client, app_token, ROUTE + "/health", GOOD)
    (asked,) = taken(client, runner)
    answer(client, runner, asked["id"], {"result": "done", "health": "Traceback: secret"})
    view = get(client, app_token, ROUTE)
    assert view["servers"][0]["checked"] is None and "Traceback" not in str(view)


def test_a_computer_that_does_not_start_servers_is_asked_nothing(client, app_token, runner):
    scanned(client, app_token, runner, probe="off")
    assert get(client, app_token, ROUTE)["probe"] == "off"
    assert code_of(post(client, app_token, ROUTE + "/health", GOOD), 409) == "health_off"
    assert taken(client, runner) == []


def test_the_switch_turned_on_at_the_computer_counts_from_its_next_poll(client, app_token, runner):
    scanned(client, app_token, runner, probe="off")
    poll(client, runner, version="1.23", mcp_set="on", mcp_probe="on")
    assert get(client, app_token, ROUTE)["probe"] == "on"
    assert post(client, app_token, ROUTE + "/health", GOOD).status_code == 202


def test_a_runner_that_cannot_check_is_said_in_words(client, app_token, runner):
    scanned(client, app_token, runner)
    poll(client, runner, version="1.22", mcp_set="on")
    assert code_of(post(client, app_token, ROUTE + "/health", GOOD), 409) == "runner_too_old"


def test_a_server_the_agent_has_not_approved_is_refused_in_words(client, app_token, runner):
    scanned(client, app_token, runner)
    post(client, app_token, ROUTE + "/health", GOOD)
    (asked,) = taken(client, runner)
    answer(client, runner, asked["id"], {"result": "refused", "code": "not_approved"})
    last = get(client, app_token, ROUTE)["requests"][0]
    assert (last["state"], last["code"], last["health"]) == ("refused", "not_approved", None)


def test_a_refusal_of_the_runner_is_shown(client, app_token, runner):
    scanned(client, app_token, runner)
    post(client, app_token, ROUTE + "/health", GOOD)
    (asked,) = taken(client, runner)
    answer(client, runner, asked["id"], {"result": "refused", "code": "untrusted"})
    last = get(client, app_token, ROUTE)["requests"][0]
    assert (last["state"], last["code"], last["health"]) == ("refused", "untrusted", None)
