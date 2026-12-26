"""Racing agents (hub_sessions_remote.py, docs/hub-api.md §8.10): one prompt to several runs,
each a start with every check of one, compared by their diffs, tests and costs, one kept."""

import json

import pytest
import test_hub_sessions_remote as base
from test_hub_sessions_remote import (
    BASE,
    bearer,
    claim,
    code_of,
    event,
    get,
    pair,
    poll,
    switch,
    web_and_untrusted,
)

env, client, app_token, uploader, runner = (
    base.env,
    base.client,
    base.app_token,
    base.uploader,
    base.runner,
)

SECRET = "ghp_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
AGENTS = [
    {
        "id": "claude",
        "installed": True,
        "supports": {"images": True, "send_now": True},
        "models": ["opus", "sonnet", "haiku", "--bad"],
    },
    {"id": "codex", "installed": False, "supports": {}, "models": []},
]


def ready(client, app_token, runner, agents=AGENTS):
    switch(client, app_token)
    poll(client, runner, agents=agents, version="1.6")


def race(client, token, runs=None, **extra):
    body = {
        "machine": "mac",
        "repo": "widgets",
        "text": "Add a CSV export\nwith headers",
        "permission_mode": "acceptEdits",
        "runs": runs or [{"agent": "claude", "model": "sonnet"}, {"agent": "claude"}],
        **extra,
    }
    return client.post(f"{BASE}/sessions/remote/races", json=body, headers=bearer(token))


def started(client, app_token, runner, **extra):
    ready(client, app_token, runner)
    answer = race(client, app_token, **extra)
    assert answer.status_code == 201, answer.text
    return answer.json()["race"]


def test_the_about_route_lists_sessions_race(client, app_token):
    assert "sessions_race" in get(client, app_token, "/about")["features"]


def test_the_computer_lists_the_models_its_runner_offers(client, app_token, runner):
    ready(client, app_token, runner)
    (mac,) = get(client, app_token, "/sessions/remote")["machines"]
    (claude,) = mac["agents"]
    assert claude["models"] == ["opus", "sonnet", "haiku"]


def test_a_race_queues_one_start_per_run_each_on_its_own_branch(client, app_token, runner):
    found = started(client, app_token, runner)
    assert found["id"].startswith("race_") and found["title"] == "Add a CSV export with headers"
    assert found["kept"] is None and len(found["runs"]) == 2
    one, two = found["runs"]
    assert (one["index"], one["model"], two["model"]) == (1, "sonnet", None)
    prefix = f"race/{found['id'][5:11]}"
    assert (one["branch"], two["branch"]) == (f"{prefix}-1", f"{prefix}-2")
    assert one["session_id"] != two["session_id"]
    assert one["state"] == "queued" and one["command"]["kind"] == "start"
    assert one["command"]["model"] == "sonnet" and one["session"]["agent"] == "claude"
    commands = sorted(poll(client, runner, agents=AGENTS)["commands"], key=lambda c: c["branch"])
    assert [c["branch"] for c in commands] == [one["branch"], two["branch"]]
    assert all(c["diff"] is True and c["permission_mode"] == "acceptEdits" for c in commands)
    assert commands[0]["model"] == "sonnet" and "model" not in commands[1]
    listed = get(client, app_token, "/sessions/remote/races")["races"]
    assert [r["id"] for r in listed] == [found["id"]]


def test_a_branch_given_is_the_runs_prefix(client, app_token, runner):
    found = started(client, app_token, runner, branch="feat/csv")
    assert [r["branch"] for r in found["runs"]] == ["feat/csv-1", "feat/csv-2"]


@pytest.mark.parametrize(
    ("runs", "field"),
    [
        ([{"agent": "claude"}], "runs"),
        ([{"agent": "claude"}] * 5, "runs"),
        ([{"agent": "claude"}, {"agent": "aider"}], "runs[1].agent"),
        ([{"agent": "claude"}, {"agent": "claude", "model": "--yolo"}], "runs[1].model"),
        ([{"agent": "claude"}, {"agent": "claude", "model": "gpt-5"}], "runs[1].model"),
    ],
)
def test_a_race_is_refused_whole(client, app_token, runner, runs, field):
    ready(client, app_token, runner)
    answer = race(client, app_token, runs=runs)
    assert code_of(answer, 422) == "invalid" and answer.json()["field"] == field
    assert poll(client, runner, agents=AGENTS)["commands"] == []
    assert get(client, app_token, "/sessions/remote/races")["races"] == []


def test_an_agent_the_computer_lacks_refuses_the_race(client, app_token, runner):
    ready(client, app_token, runner)
    answer = race(client, app_token, runs=[{"agent": "claude"}, {"agent": "codex"}])
    assert code_of(answer, 409) == "agent_unavailable"
    assert poll(client, runner, agents=AGENTS)["commands"] == []


def test_a_race_needs_what_a_start_needs(client, app_token, runner):
    assert code_of(race(client, app_token), 409) == "remote_off"
    ready(client, app_token, runner)
    web, untrusted = web_and_untrusted(client)
    assert code_of(race(client, web), 403) == "no_passkey"
    assert code_of(race(client, untrusted), 403) == "untrusted_pairing"
    assert code_of(race(client, runner), 403) == "forbidden"


def diff_of(base_commit="3f9c" * 10):
    return {
        "base": base_commit,
        "truncated": False,
        "files": [
            {
                "path": "src/export.py",
                "status": "added",
                "additions": 2,
                "deletions": 0,
                "patch": f"@@ -0,0 +1,2 @@\n+KEY = '{SECRET}'\n+print(KEY)",
            },
            {"path": "logo.png", "status": "modified", "additions": 0, "deletions": 0},
        ],
    }


def test_a_runs_diff_comes_with_its_last_event_redacted(client, app_token, runner):
    found = started(client, app_token, runner)
    one = found["runs"][0]
    claim(client, runner, one["command"]["id"])
    early = event(client, runner, one["command"]["id"], "progress", diff=diff_of())
    assert code_of(early, 422) == "invalid"
    assert event(client, runner, one["command"]["id"], "done", diff=diff_of()).status_code == 200
    shown = get(client, app_token, f"/sessions/remote/races/{found['id']}")["race"]
    diff = shown["runs"][0]["diff"]
    assert (diff["additions"], diff["deletions"], diff["changed_files"]) == (2, 0, 2)
    code, picture = diff["files"]
    assert code["status"] == "added" and code["hunks"][0]["lines"][1] == "+print(KEY)"
    assert picture["no_patch"] is True
    assert SECRET not in json.dumps(shown)
    assert shown["runs"][0]["state"] == "done" and shown["runs"][1]["diff"] is None
    # The list carries the counts, not the lines.
    listed = get(client, app_token, "/sessions/remote/races")["races"][0]
    assert listed["runs"][0]["diff"]["files"] is None
    assert listed["runs"][0]["diff"]["additions"] == 2


def test_the_tests_result_is_read_from_the_transcript(client, app_token, runner, uploader):
    found = started(client, app_token, runner)
    session_id = found["runs"][1]["session_id"]
    messages = [
        {"line": 1, "role": "user", "kind": "prompt", "text": "Add a CSV export"},
        {
            "line": 2,
            "role": "assistant",
            "kind": "tool",
            "message_id": "msg_1",
            "block": 0,
            "tool": {"id": "toolu_1", "name": "Bash", "label": "npm test"},
        },
        {"line": 3, "role": "tool", "kind": "result", "tool_use_id": "toolu_1", "ok": False},
        {
            "line": 4,
            "role": "assistant",
            "kind": "tool",
            "message_id": "msg_2",
            "block": 0,
            "tool": {"id": "toolu_2", "name": "Bash", "label": "git status"},
        },
        {"line": 5, "role": "tool", "kind": "result", "tool_use_id": "toolu_2", "ok": True},
    ]
    for item in messages:
        item["ts"] = f"2026-12-13T10:00:0{item['line']}Z"
    body = {
        "machine": "mac",
        "session": {"id": session_id, "stream": "main", "repo": "widgets", "entrypoint": "sdk-cli"},
        "from_line": 0,
        "to_line": 5,
        "messages": messages,
    }
    ingested = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert ingested.status_code == 200, ingested.text
    shown = get(client, app_token, f"/sessions/remote/races/{found['id']}")["race"]
    assert shown["runs"][1]["tests"] == {
        "label": "npm test",
        "ok": False,
        "at": "2026-12-13T10:00:02Z",
    }
    assert shown["runs"][0]["tests"] is None
    # A command of a Codex script: no id, no result line, its own `ok`.
    again = {**messages[1], "line": 6, "ts": "2026-12-13T10:00:06Z", "ok": True}
    again["tool"] = {"id": None, "name": "Bash", "label": "npm test"}
    body |= {"from_line": 5, "to_line": 6, "messages": [again]}
    assert client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader)).is_success
    shown = get(client, app_token, f"/sessions/remote/races/{found['id']}")["race"]
    assert shown["runs"][1]["tests"]["ok"] is True


def test_keeping_one_stops_the_others_and_merges_nothing(client, app_token, runner):
    found = started(
        client,
        app_token,
        runner,
        runs=[{"agent": "claude"}, {"agent": "claude"}, {"agent": "claude", "model": "opus"}],
    )
    one, two, three = found["runs"]
    claim(client, runner, two["command"]["id"])
    keep = client.post(
        f"{BASE}/sessions/remote/races/{found['id']}/keep",
        json={"session_id": one["session_id"]},
        headers=bearer(app_token),
    )
    assert keep.status_code == 200, keep.text
    kept = keep.json()["race"]
    assert kept["kept"] == one["session_id"] and kept["kept_at"]
    assert [r["outcome"] for r in kept["runs"]] == ["kept", "discarded", "discarded"]
    # The running one is asked to stop, the waiting one canceled; the kept one runs on.
    assert kept["runs"][1]["command"]["stop_requested"] is True
    assert kept["runs"][2]["state"] == "canceled"
    assert kept["runs"][0]["state"] == "queued"
    assert two["command"]["id"] in poll(client, runner, agents=AGENTS)["stop"]
    again = client.post(
        f"{BASE}/sessions/remote/races/{found['id']}/keep",
        json={"session_id": one["session_id"]},
        headers=bearer(app_token),
    )
    assert again.status_code == 200
    other = client.post(
        f"{BASE}/sessions/remote/races/{found['id']}/keep",
        json={"session_id": two["session_id"]},
        headers=bearer(app_token),
    )
    assert code_of(other, 409) == "kept"


def test_keeping_needs_a_trusted_app_and_a_run_of_the_race(client, app_token, runner):
    found = started(client, app_token, runner)
    web, _ = web_and_untrusted(client)
    path = f"{BASE}/sessions/remote/races/{found['id']}/keep"
    one = {"session_id": found["runs"][0]["session_id"]}
    assert code_of(client.post(path, json=one, headers=bearer(web)), 403) == "no_passkey"
    stranger = {"session_id": "3f2a9c1e-0000-4000-8000-0000000000ff"}
    assert code_of(client.post(path, json=stranger, headers=bearer(app_token)), 422) == "invalid"
    missing = f"{BASE}/sessions/remote/races/race_0000000000000000/keep"
    assert code_of(client.post(missing, json=one, headers=bearer(app_token)), 404) == "not_found"


def report(client, runner, worktrees):
    answer = client.post(
        f"{BASE}/sessions/remote/runner/worktrees",
        json={"machine": "mac", "worktrees": worktrees},
        headers=bearer(runner),
    )
    assert answer.status_code == 200, answer.text
    return {w["id"]: w for w in answer.json()["worktrees"]}


def test_a_discarded_runs_clean_worktree_goes_without_a_pr(client, app_token, runner):
    found = started(client, app_token, runner)
    one, two = found["runs"]
    for run in (one, two):
        claim(client, runner, run["command"]["id"])
        event(client, runner, run["command"]["id"], "done")
    client.post(
        f"{BASE}/sessions/remote/races/{found['id']}/keep",
        json={"session_id": one["session_id"]},
        headers=bearer(app_token),
    )
    worktrees = [
        {
            "id": f"wt_{n:016x}",
            "repo": "widgets",
            "branch": run["branch"],
            "sessions": [run["session_id"]],
            "local": local,
        }
        for n, run, local in ((1, one, "clean"), (2, two, "clean"), (3, two, "uncommitted"))
    ]
    verdicts = report(client, runner, worktrees)
    assert verdicts["wt_0000000000000001"]["kept"] == "no_pr", "the kept run is a session like any"
    assert verdicts["wt_0000000000000002"] == {
        "id": "wt_0000000000000002",
        "remove": True,
        "kept": None,
    }
    assert verdicts["wt_0000000000000003"]["kept"] == "uncommitted", "nothing is lost"


def test_a_message_to_a_run_keeps_its_model(client, app_token, runner):
    found = started(client, app_token, runner)
    one = found["runs"][0]
    claim(client, runner, one["command"]["id"])
    event(client, runner, one["command"]["id"], "done")
    sent = client.post(
        f"{BASE}/sessions/remote/send",
        json={"session_id": one["session_id"], "text": "Now the tests"},
        headers=bearer(app_token),
    )
    assert sent.status_code == 201, sent.text
    assert sent.json()["command"]["model"] == "sonnet"
    commands = poll(client, runner, agents=AGENTS)["commands"]
    (queued,) = [c for c in commands if c["session_id"] == one["session_id"]]
    assert queued["kind"] == "send" and queued["model"] == "sonnet" and queued["diff"] is True


def test_a_plain_start_may_name_a_model_too(client, app_token, runner):
    ready(client, app_token, runner)
    body = {"machine": "mac", "repo": "widgets", "text": "Hi", "model": "haiku"}
    answer = client.post(f"{BASE}/sessions/remote/start", json=body, headers=bearer(app_token))
    assert answer.status_code == 201 and answer.json()["command"]["model"] == "haiku"
    (queued,) = poll(client, runner, agents=AGENTS)["commands"]
    assert queued["model"] == "haiku" and "diff" not in queued
    assert pair(client, "app")
