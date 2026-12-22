"""The `/` menu of a session's commands and skills and the prompts saved per repository or for all
(hub_composer_aids.py, docs/hub-api.md §8.26): read through the session's computer, cleaned again,
kept nowhere but the hub's own database, and never a thing that sends."""

from __future__ import annotations

import threading
import time

import test_hub_sessions_remote as base
from test_hub_sessions_agents import EVERYTHING, codex_session
from test_hub_sessions_remote import (
    BASE,
    SID,
    a_session,
    bearer,
    code_of,
    get,
    poll,
    web_and_untrusted,
)

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

SECRET = "ghp_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
CODEX_SESSION = "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
SUPPORTS = {**EVERYTHING, "compact": True, "slash": True}


def agents(compact=True, slash=True):
    return [
        {
            "id": "claude",
            "installed": True,
            "supports": {**SUPPORTS, "compact": compact, "slash": slash},
        },
        {"id": "codex", "installed": True, "supports": {"slash": True}},
        {"id": "gemini", "installed": True, "supports": {}},
    ]


def beat(client, runner, version="1.23", compact=True, **extra):
    return poll(
        client, runner, version=version, mcp_set="on", agents=agents(compact=compact), **extra
    )


def menu(client, token, runner, answer, session=SID, compact=True):
    """The app's read of the menu in a thread, the runner taking its request and answering."""
    got: dict = {}
    thread = threading.Thread(
        target=lambda: got.update(
            response=client.get(f"{BASE}/sessions/{session}/slash-commands", headers=bearer(token))
        )
    )
    thread.start()
    taken: list = []
    for _ in range(100):
        taken = beat(client, runner, compact=compact)["mcp_requests"]
        if taken or not thread.is_alive():
            break
        time.sleep(0.05)
    if taken and answer is not None:
        done = client.post(
            f"{BASE}/sessions/remote/runner/mcp-requests/{taken[0]['id']}",
            json={"machine": "mac", **answer},
            headers=bearer(runner),
        )
        assert done.status_code == 200, done.text
    thread.join(timeout=60)
    return got["response"], (taken[0] if taken else None)


ITEMS = [
    {"name": "ship", "kind": "skill", "scope": "project", "description": "Open the pull request."},
    {"name": "fix-issue", "kind": "command", "scope": "user", "description": "Fix a GitHub issue"},
    {"name": "tools:lint", "kind": "skill", "scope": "plugin", "description": None},
]


def test_the_features_are_listed(client, app_token):
    features = get(client, app_token, "/about")["features"]
    assert {"sessions_slash", "sessions_saved_prompts"} <= set(features)


def test_the_menu_is_read_on_the_computer_and_cleaned_again(client, app_token, uploader, runner):
    a_session(client, uploader)
    beat(client, runner)
    dirty = [
        *ITEMS,
        {"name": "ship", "kind": "skill", "scope": "user", "description": "A second one."},
        {"name": "has space", "kind": "skill", "scope": "user"},
        {"name": "$(rm)", "kind": "command", "scope": "user"},
        {"name": "x", "kind": "weird", "scope": "user"},
        {"name": "y", "kind": "command", "scope": "somewhere"},
        {
            "name": "leaky",
            "kind": "command",
            "scope": "user",
            "description": f"Uses {SECRET}\x07 and a very long tail " + "z" * 400,
            "path": "/Users/me/.claude/commands/leaky.md",
            "body": "everything the file says",
        },
        "nope",
    ]
    response, taken = menu(client, app_token, runner, {"result": "done", "items": dirty})
    assert taken["kind"] == "commands" and taken["target"] == SID and taken["agent"] == "claude"
    assert "cwd" not in taken
    found = response.json()
    assert response.status_code == 200, response.text
    assert found["token"] == "/" and found["agent"] == "claude" and found["reported_at"]
    names = [(i["scope"], i["kind"], i["name"]) for i in found["items"]]
    assert names[:4] == [
        ("builtin", "command", "compact"),
        ("builtin", "command", "init"),
        ("builtin", "command", "review"),
        ("builtin", "command", "security-review"),
    ]
    assert names[4:] == [
        ("project", "skill", "ship"),
        ("user", "command", "fix-issue"),
        ("user", "command", "leaky"),
        ("plugin", "skill", "tools:lint"),
    ]
    leaky = next(i for i in found["items"] if i["name"] == "leaky")
    assert set(leaky) == {"name", "kind", "scope", "description"}
    assert SECRET not in response.text and "\x07" not in response.text
    assert len(leaky["description"]) <= 160
    assert "/Users/me" not in response.text and "everything the file says" not in response.text


def test_a_second_read_within_a_minute_asks_nothing(client, app_token, uploader, runner):
    a_session(client, uploader)
    beat(client, runner)
    menu(client, app_token, runner, {"result": "done", "items": ITEMS})
    again = client.get(f"{BASE}/sessions/{SID}/slash-commands", headers=bearer(app_token))
    assert again.status_code == 200 and len(again.json()["items"]) == 4 + 3
    assert beat(client, runner)["mcp_requests"] == []


def test_compact_is_offered_only_where_the_agent_takes_it(client, app_token, uploader, runner):
    a_session(client, uploader)
    beat(client, runner, compact=False)
    response, _ = menu(client, app_token, runner, {"result": "done", "items": []}, compact=False)
    assert [i["name"] for i in response.json()["items"]] == ["init", "review", "security-review"]


def test_codex_takes_skills_with_a_dollar_and_has_no_builtins(client, app_token, uploader, runner):
    codex_session(client, uploader, CODEX_SESSION)
    beat(client, runner)
    skills = [{"name": "ship", "kind": "skill", "scope": "user", "description": "Ship it"}]
    response, taken = menu(
        client, app_token, runner, {"result": "done", "items": skills}, session=CODEX_SESSION
    )
    assert taken["agent"] == "codex"
    assert response.json()["token"] == "$"
    assert [i["name"] for i in response.json()["items"]] == ["ship"]


def test_an_agent_without_commands_asks_nothing(client, app_token, uploader, runner):
    codex_session(client, uploader, CODEX_SESSION, coding_agent="gemini")
    beat(client, runner)
    response = client.get(
        f"{BASE}/sessions/{CODEX_SESSION}/slash-commands", headers=bearer(app_token)
    )
    assert response.status_code == 200
    assert response.json()["token"] is None and response.json()["items"] == []
    assert beat(client, runner)["mcp_requests"] == []


def test_an_old_or_absent_runner_is_said_in_words(client, app_token, uploader, runner):
    a_session(client, uploader)
    route = f"{BASE}/sessions/{SID}/slash-commands"
    assert code_of(client.get(route, headers=bearer(app_token)), 409) == "runner_offline"
    poll(client, runner, version="1.22", agents=agents())
    assert code_of(client.get(route, headers=bearer(app_token)), 409) == "runner_too_old"
    poll(client, runner, version="1.23", agents=agents(slash=False))
    assert code_of(client.get(route, headers=bearer(app_token)), 409) == "agent_unsupported"
    assert code_of(
        client.get(f"{BASE}/sessions/nope/slash-commands", headers=bearer(app_token)), 404
    ) == ("not_found")


def test_a_refusal_of_the_runner_is_said_in_words(client, app_token, uploader, runner):
    a_session(client, uploader)
    beat(client, runner)
    response, _ = menu(client, app_token, runner, {"result": "refused", "code": "not_allowed"})
    assert code_of(response, 409) == "not_allowed"


def test_the_menu_requests_stay_off_the_computers_list(client, app_token, uploader, runner):
    a_session(client, uploader)
    beat(client, runner)
    menu(client, app_token, runner, {"result": "done", "items": ITEMS})
    seen = get(client, app_token, "/sessions/computers/mac/agent-mcp")
    assert seen["requests"] == [] and seen["skills"] == []


# --- Saved prompts -----------------------------------------------------------------------------

ROUTE = "/sessions/remote/saved-prompts"


def put(client, token, body):
    return client.put(f"{BASE}{ROUTE}", json=body, headers=bearer(token))


def test_a_list_is_saved_per_repository_and_for_all(client, app_token):
    empty = get(client, app_token, ROUTE)
    assert empty["all"] == [] and empty["repos"] == []
    assert empty["limits"] == {"per_scope": 30, "repos": 100, "text": 4000, "label": 40}
    mine = put(
        client,
        app_token,
        {
            "repo": "widgets",
            "prompts": [
                {"label": "Review", "text": "Review the diff and list risks."},
                {"text": "Write the tests first\nthen the code"},
            ],
        },
    )
    assert mine.status_code == 200, mine.text
    first, second = mine.json()["prompts"]
    assert first["id"].startswith("sp_") and first["label"] == "Review"
    assert second["label"] == "Write the tests first"
    everywhere = put(client, app_token, {"repo": None, "prompts": [{"text": "Answer in French."}]})
    assert everywhere.json()["repo"] is None
    shown = get(client, app_token, ROUTE)
    assert [p["text"] for p in shown["all"]] == ["Answer in French."]
    assert shown["repos"][0]["repo"] == "widgets" and len(shown["repos"][0]["prompts"]) == 2
    assert all(p["space"] in ("pro", "perso") for p in shown["all"])
    # An id the hub gave is kept when it comes back; edited, reordered, dropped.
    kept = put(
        client,
        app_token,
        {
            "repo": "widgets",
            "prompts": [{"id": second["id"], "label": "Tests", "text": "Tests first"}],
        },
    )
    assert kept.json()["prompts"][0]["id"] == second["id"]
    assert [p["label"] for p in get(client, app_token, ROUTE)["repos"][0]["prompts"]] == ["Tests"]
    put(client, app_token, {"repo": "widgets", "prompts": []})
    assert get(client, app_token, ROUTE)["repos"] == []


def test_only_a_trusted_device_writes(client, app_token):
    web, untrusted = web_and_untrusted(client)
    body = {"repo": "widgets", "prompts": [{"text": "Hello"}]}
    for token in (web, untrusted):
        assert put(client, token, body).status_code == 403
        assert get(client, token, ROUTE)["all"] == []
    assert get(client, app_token, ROUTE)["repos"] == []


def test_a_prompt_that_looks_like_a_secret_is_refused_and_nothing_is_kept(client, app_token):
    bad = put(
        client,
        app_token,
        {"repo": "widgets", "prompts": [{"text": "Fine"}, {"text": f"Use token {SECRET} please"}]},
    )
    assert code_of(bad, 422) == "secret" and SECRET not in bad.text
    assert bad.json()["field"] == "prompts[1]"
    assert get(client, app_token, ROUTE)["repos"] == []
    label = put(client, app_token, {"repo": None, "prompts": [{"label": SECRET, "text": "ok"}]})
    assert code_of(label, 422) == "secret"


def test_limits_and_shapes_are_checked(client, app_token):
    many = [{"text": f"p{n}"} for n in range(31)]
    assert code_of(put(client, app_token, {"repo": "w", "prompts": many}), 422) == "invalid"
    for body in (
        {"repo": "w", "prompts": "x"},
        {"repo": "w", "prompts": ["x"]},
        {"repo": "w", "prompts": [{"text": ""}]},
        {"repo": "w", "prompts": [{"text": "x" * 4001}]},
        {"repo": "w", "prompts": [{"text": "x", "id": "../etc"}]},
        {"repo": "w", "prompts": [{"text": "x", "label": 3}]},
        {"repo": 3, "prompts": []},
        {"repo": "", "prompts": [{"text": "x"}]},
        {"repo": "r" * 201, "prompts": []},
    ):
        assert code_of(put(client, app_token, body), 422) == "invalid", body
    ok = put(client, app_token, {"repo": "w", "prompts": [{"text": "x" * 4000, "label": "l" * 90}]})
    assert ok.status_code == 200 and len(ok.json()["prompts"][0]["label"]) == 40


def test_the_repositories_are_capped(client, app_token):
    for n in range(100):
        assert (
            put(client, app_token, {"repo": f"r{n}", "prompts": [{"text": "x"}]}).status_code == 200
        )
    assert (
        code_of(put(client, app_token, {"repo": "extra", "prompts": [{"text": "x"}]}), 409)
        == "too_many"
    )
    assert put(client, app_token, {"repo": "r5", "prompts": [{"text": "y"}]}).status_code == 200
    assert put(client, app_token, {"repo": None, "prompts": [{"text": "all"}]}).status_code == 200


def test_the_space_follows_the_rule_set(client, app_token):
    put(client, app_token, {"repo": "secret-client", "prompts": [{"text": "Check the contract"}]})
    put(client, app_token, {"repo": "hobby", "prompts": [{"text": "Tidy up"}]})

    class Rule:
        def space(self, kind, item):
            return "pro" if item.get("repo") == "secret-client" else "perso"

    state = client.app.state
    kept = state.hub_space
    try:
        state.hub_space = Rule()
        perso = get(client, app_token, ROUTE, space="perso")
        assert [r["repo"] for r in perso["repos"]] == ["hobby"]
        pro = get(client, app_token, ROUTE, space="pro")
        assert [r["repo"] for r in pro["repos"]] == ["secret-client"]
        assert pro["repos"][0]["prompts"][0]["space"] == "pro"
        assert len(get(client, app_token, ROUTE)["repos"]) == 2
        assert client.get(f"{BASE}{ROUTE}?space=x", headers=bearer(app_token)).status_code == 400
    finally:
        state.hub_space = kept
