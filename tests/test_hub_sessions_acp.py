"""The models and modes of agents reached through ACP (hub_sessions_remote.py, docs/hub-api.md
§8.4 "ACP agents", §8.10, §8.16): what a runner reports, what a start, a message, a race and a
handoff may pick, and the guards of a mode that asks nothing: never what auto means, only an
explicit and confirmed choice for one message, on a computer that allows it."""

from __future__ import annotations

import pytest
from test_hub_sessions_remote import (  # noqa: F401 (the fixtures)
    BASE,
    SID,
    app_token,
    bearer,
    client,
    env,
    get,
    poll,
    runner,
    send,
    start,
    switch,
    uploader,
)

MODES = [
    {"id": "default", "name": "Default", "kind": "ask"},
    {"id": "autoEdit", "name": "Auto edit", "kind": "edits"},
    {"id": "yolo", "name": "YOLO", "kind": "skip", "allowed": True},
    {"id": "plan", "name": "Plan", "kind": "plan"},
]
GEMINI = {
    "id": "gemini",
    "installed": True,
    "supports": {"prompts": True, "live": True},
    "models": ["gemini-2.5-pro", "auto-gemini-3"],
    "modes": MODES,
}
CURSOR = {
    "id": "cursor",
    "installed": True,
    "supports": {"prompts": True, "live": True},
    "models": ["gpt-5.4[reasoning=medium,context=272k,fast=false]"],
}
CLAUDE = {"id": "claude", "installed": True, "supports": {"images": True}}


def ready(client, app_token, runner, agents=(GEMINI, CURSOR, CLAUDE)):
    switch(client, app_token)
    poll(client, runner, agents=list(agents))


def commands(client, runner, agents=(GEMINI, CURSOR, CLAUDE)):
    return poll(client, runner, agents=list(agents))["commands"]


def an_acp_session(client, uploader, agent="gemini"):
    body = {
        "machine": "mac",
        "session": {
            "id": SID,
            "stream": "main",
            "cwd": "/Users/x/dev/widgets",
            "repo": "widgets",
            "entrypoint": "cli",
            "coding_agent": agent,
        },
        "from_line": 0,
        "to_line": 1,
        "messages": [
            {
                "line": 1,
                "role": "user",
                "kind": "prompt",
                "text": "Fix the importer",
                "ts": "2026-11-26T14:00:00Z",
            }
        ],
    }
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code in (200, 201), answer.text


def test_a_computer_lists_the_models_and_the_modes_its_runner_reports(client, app_token, runner):
    ready(client, app_token, runner)
    (mac,) = get(client, app_token, "/sessions/remote")["machines"]
    agents = {a["id"]: a for a in mac["agents"]}
    assert agents["gemini"]["models"] == ["gemini-2.5-pro", "auto-gemini-3"]
    assert [m["id"] for m in agents["gemini"]["modes"]] == ["default", "autoEdit", "yolo", "plan"]
    assert agents["gemini"]["modes"][2] == {
        "id": "yolo",
        "name": "YOLO",
        "kind": "skip",
        "allowed": True,
    }
    assert agents["gemini"]["supports"]["auto"] is False
    assert agents["cursor"]["models"] == ["gpt-5.4[reasoning=medium,context=272k,fast=false]"]
    assert agents["cursor"]["modes"] == [] and agents["claude"]["modes"] == []


def test_a_mode_of_an_unknown_kind_or_shape_is_never_listed(client, app_token, runner):
    odd = [
        {"id": "yolo", "name": "YOLO", "kind": "everything"},
        {"id": "--rm -rf", "name": "x", "kind": "ask"},
        {"id": "default", "kind": "ask"},
        "plan",
    ]
    ready(client, app_token, runner, agents=({**GEMINI, "modes": odd},))
    (mac,) = get(client, app_token, "/sessions/remote")["machines"]
    assert mac["agents"][0]["modes"] == [
        {"id": "default", "name": "default", "kind": "ask", "allowed": True}
    ]


def test_a_start_picks_a_model_the_computer_offers_even_with_brackets(client, app_token, runner):
    ready(client, app_token, runner)
    odd = "gpt-5.4[reasoning=medium,context=272k,fast=false]"
    answer = start(client, app_token, agent="cursor", model=odd)
    assert answer.status_code == 201, answer.text
    (sent,) = [c for c in commands(client, runner) if c["agent"] == "cursor"]
    assert sent["model"] == odd
    assert start(client, app_token, agent="cursor", model="gpt-9").status_code == 422


def test_a_start_picks_a_mode_and_the_runner_gets_it(client, app_token, runner):
    ready(client, app_token, runner)
    answer = start(client, app_token, agent="gemini", agent_mode="plan")
    assert answer.status_code == 201, answer.text
    assert answer.json()["command"]["agent_mode"] == "plan"
    (sent,) = commands(client, runner)
    assert sent["agent_mode"] == "plan" and sent["agent"] == "gemini"


@pytest.mark.parametrize("mode", ["rm -rf", "--yolo", "x" * 200, "other", 3])
def test_a_mode_the_computer_does_not_report_is_refused(client, app_token, runner, mode):
    ready(client, app_token, runner)
    answer = start(client, app_token, agent="gemini", agent_mode=mode)
    assert answer.status_code == 422 and answer.json()["field"] == "agent_mode", answer.text


def test_an_agent_without_modes_takes_none(client, app_token, runner):
    ready(client, app_token, runner)
    for agent in ("cursor", "claude"):
        answer = start(client, app_token, agent=agent, agent_mode="plan")
        assert answer.status_code == 422 and answer.json()["field"] == "agent_mode"


def test_auto_never_selects_a_mode_that_asks_nothing(client, app_token, runner):
    """An older app or hub sends only ``auto`` (the app's default): for an agent with no
    reviewer it becomes ``default`` and no mode is named, so its approvals stay."""
    ready(client, app_token, runner)
    answer = start(client, app_token, agent="gemini", permission_mode="auto")
    assert answer.status_code == 201, answer.text
    command = answer.json()["command"]
    assert command["permission_mode"] == "default" and command["agent_mode"] is None
    (sent,) = [c for c in commands(client, runner) if c["agent"] == "gemini"]
    assert sent["permission_mode"] == "default"
    assert "agent_mode" not in sent and "skip_confirmed" not in sent
    # Even with the mode named, auto does not stand for the confirmation.
    refused = start(client, app_token, agent="gemini", agent_mode="yolo", permission_mode="auto")
    assert refused.status_code == 422 and refused.json()["code"] == "confirmation_needed"


def test_a_mode_that_asks_nothing_needs_an_explicit_confirmed_choice(client, app_token, runner):
    ready(client, app_token, runner)
    unconfirmed = start(client, app_token, agent="gemini", agent_mode="yolo")
    assert unconfirmed.status_code == 422
    assert unconfirmed.json()["code"] == "confirmation_needed"
    assert unconfirmed.json()["field"] == "confirm_skip_all"
    assert "nothing reviews it" in unconfirmed.json()["detail"]
    bad = start(client, app_token, agent="gemini", agent_mode="yolo", confirm_skip_all="yes")
    assert bad.status_code == 422 and bad.json()["field"] == "confirm_skip_all"
    done = start(client, app_token, agent="gemini", agent_mode="yolo", confirm_skip_all=True)
    assert done.status_code == 201, done.text
    assert done.json()["command"]["permission_mode"] == "default"
    (sent,) = [c for c in commands(client, runner) if c["agent"] == "gemini"]
    assert sent["agent_mode"] == "yolo" and sent["skip_confirmed"] is True


def test_a_mode_that_asks_nothing_is_refused_where_the_computer_does_not_allow_it(
    client, app_token, runner
):
    off = [{**m, "allowed": False} if m["kind"] == "skip" else m for m in MODES]
    ready(client, app_token, runner, agents=({**GEMINI, "modes": off},))
    answer = start(client, app_token, agent="gemini", agent_mode="yolo", confirm_skip_all=True)
    assert answer.status_code == 409 and answer.json()["code"] == "skip_mode_off"
    assert "skip-all allow" in answer.json()["detail"]
    # A runner that does not say whether it allows it allows none.
    silent = [{k: v for k, v in m.items() if k != "allowed"} for m in MODES]
    ready(client, app_token, runner, agents=({**GEMINI, "modes": silent},))
    again = start(client, app_token, agent="gemini", agent_mode="yolo", confirm_skip_all=True)
    assert again.status_code == 409 and again.json()["code"] == "skip_mode_off"


def test_a_mode_that_edits_unasked_comes_with_accept_edits_only(client, app_token, runner):
    ready(client, app_token, runner)
    for refused_with in ("default", "auto"):
        refused = start(
            client, app_token, agent="gemini", agent_mode="autoEdit", permission_mode=refused_with
        )
        assert refused.status_code == 422, refused_with
    ok = start(
        client, app_token, agent="gemini", agent_mode="autoEdit", permission_mode="acceptEdits"
    )
    assert ok.status_code == 201, ok.text


def test_a_mode_that_asks_nothing_is_never_kept_for_the_next_message(
    client, app_token, uploader, runner
):
    ready(client, app_token, runner)
    an_acp_session(client, uploader)
    assert send(client, app_token, agent_mode="yolo").status_code == 422
    first = send(client, app_token, agent_mode="yolo", confirm_skip_all=True).json()["command"]
    assert first["agent_mode"] == "yolo"
    kept = send(client, app_token, text="And again").json()["command"]
    assert kept["agent_mode"] is None
    planned = send(client, app_token, text="Plan", agent_mode="plan").json()["command"]
    assert planned["agent_mode"] == "plan"
    resumed = send(client, app_token, text="Later").json()["command"]
    assert resumed["agent_mode"] == "plan", "a mode that asks is kept, one that asks nothing is not"


def test_a_mode_that_asks_nothing_is_never_for_a_handoff_a_race_or_a_fork_head(
    client, app_token, uploader, runner
):
    ready(client, app_token, runner)
    an_acp_session(client, uploader, agent="claude")
    answer = client.post(
        f"{BASE}/sessions/{SID}/handoff",
        json={"agent": "gemini", "agent_mode": "yolo", "confirm_skip_all": True},
        headers=bearer(app_token),
    )
    assert answer.status_code == 422 and answer.json()["code"] == "confirmation_needed"
    body = {
        "machine": "mac",
        "repo": "widgets",
        "text": "Add a CSV export",
        "runs": [{"agent": "gemini", "agent_mode": "yolo"}, {"agent": "claude"}],
    }
    raced = client.post(f"{BASE}/sessions/remote/races", json=body, headers=bearer(app_token))
    assert raced.status_code == 201, raced.text
    (sent,) = [c for c in commands(client, runner) if c.get("agent") == "gemini"]
    assert "agent_mode" not in sent, "a race starts every run in its agent's own mode"


def test_an_acp_agent_has_no_plan_permission_mode_but_claude_keeps_it(client, app_token, runner):
    ready(client, app_token, runner)
    for agent in ("gemini", "cursor"):
        answer = start(client, app_token, agent=agent, permission_mode="plan")
        assert answer.status_code == 422 and answer.json()["field"] == "permission_mode"
    assert start(client, app_token, agent="claude", permission_mode="plan").status_code == 201


def test_a_message_picks_a_mode_and_the_next_one_keeps_it(client, app_token, uploader, runner):
    ready(client, app_token, runner)
    an_acp_session(client, uploader)
    first = send(client, app_token, agent_mode="plan").json()["command"]
    assert first["agent_mode"] == "plan"
    kept = send(client, app_token, text="And again").json()["command"]
    assert kept["agent_mode"] == "plan"
    cleared = send(client, app_token, text="Back", agent_mode=None).json()["command"]
    assert cleared["agent_mode"] is None


def test_a_message_that_changes_only_the_model_or_the_effort_keeps_the_mode(
    client, app_token, uploader, runner
):
    ready(client, app_token, runner)
    an_acp_session(client, uploader)
    assert send(client, app_token, agent_mode="plan").json()["command"]["agent_mode"] == "plan"
    for extra in ({"model": "auto-gemini-3"}, {"model": None}, {"effort": None}):
        sent = send(client, app_token, text="Again", **extra)
        assert sent.status_code in (201, 422), sent.text
        if sent.status_code == 201:
            assert sent.json()["command"]["agent_mode"] == "plan", extra
    # Only an explicit null puts the agent's own mode back, and an absent key never does.
    cleared = send(client, app_token, text="Back", agent_mode=None).json()["command"]
    assert cleared["agent_mode"] is None


def test_a_kept_restricting_mode_that_cannot_be_applied_refuses_the_message_in_words(
    client, app_token, uploader, runner
):
    ready(client, app_token, runner)
    an_acp_session(client, uploader)
    send(client, app_token, agent_mode="plan")
    poll(client, runner, agents=[{**GEMINI, "modes": [MODES[0]]}])
    refused = send(client, app_token, text="Next", model="auto-gemini-3")
    assert refused.status_code == 422 and refused.json()["code"] == "kept_mode_unavailable"
    assert refused.json()["field"] == "agent_mode" and "plan" in refused.json()["detail"]
    assert "null for the agent's own" in refused.json()["detail"]
    # Naming another mode, or null, goes on; so does a message that keeps nothing to apply.
    ok = send(client, app_token, text="Next", agent_mode="default").json()["command"]
    assert ok["agent_mode"] == "default"
    cleared = send(client, app_token, text="Again", agent_mode=None)
    assert cleared.status_code == 201 and cleared.json()["command"]["agent_mode"] is None


def test_a_kept_mode_that_edits_unasked_is_refused_when_the_permission_mode_changes(
    client, app_token, uploader, runner
):
    ready(client, app_token, runner)
    an_acp_session(client, uploader)
    kept = send(client, app_token, agent_mode="autoEdit", permission_mode="acceptEdits")
    assert kept.status_code == 201, kept.text
    again = send(client, app_token, text="Next")
    assert again.status_code == 422 and again.json()["code"] == "kept_mode_unavailable"


def test_a_skip_mode_is_never_kept_even_when_only_the_model_changes(
    client, app_token, uploader, runner
):
    ready(client, app_token, runner)
    an_acp_session(client, uploader)
    first = send(client, app_token, agent_mode="yolo", confirm_skip_all=True).json()["command"]
    assert first["agent_mode"] == "yolo"
    after = send(client, app_token, text="Next", model="auto-gemini-3").json()["command"]
    assert after["agent_mode"] is None


def test_a_race_takes_acp_agents_with_their_models_and_refuses_plan(client, app_token, runner):
    ready(client, app_token, runner)
    runs = [{"agent": "gemini", "model": "gemini-2.5-pro"}, {"agent": "claude"}]
    body = {"machine": "mac", "repo": "widgets", "text": "Add a CSV export", "runs": runs}
    answer = client.post(f"{BASE}/sessions/remote/races", json=body, headers=bearer(app_token))
    assert answer.status_code == 201, answer.text
    assert [r["agent"] for r in answer.json()["race"]["runs"]] == ["gemini", "claude"]
    planned = client.post(
        f"{BASE}/sessions/remote/races",
        json={**body, "permission_mode": "plan"},
        headers=bearer(app_token),
    )
    assert planned.status_code == 422 and planned.json()["field"] == "permission_mode"
    unknown = {**body, "runs": [{"agent": "gemini", "model": "nope"}, {"agent": "claude"}]}
    refused = client.post(f"{BASE}/sessions/remote/races", json=unknown, headers=bearer(app_token))
    assert refused.status_code == 422 and refused.json()["field"] == "runs[0].model"


def test_a_session_is_handed_over_to_an_acp_agent_with_a_model_and_a_mode(
    client, app_token, uploader, runner
):
    ready(client, app_token, runner)
    an_acp_session(client, uploader, agent="claude")
    answer = client.post(
        f"{BASE}/sessions/{SID}/handoff",
        json={"agent": "gemini", "model": "auto-gemini-3", "agent_mode": "default"},
        headers=bearer(app_token),
    )
    assert answer.status_code == 201, answer.text
    command = answer.json()["command"]
    assert command["agent"] == "gemini" and command["model"] == "auto-gemini-3"
    assert command["agent_mode"] == "default"
    gone = client.post(
        f"{BASE}/sessions/{SID}/handoff",
        json={"agent": "opencode"},
        headers=bearer(app_token),
    )
    assert gone.status_code == 409 and gone.json()["code"] == "agent_unavailable"


def test_an_old_runner_that_reports_no_modes_takes_none(client, app_token, runner):
    old = {k: v for k, v in GEMINI.items() if k != "modes"}
    ready(client, app_token, runner, agents=(old,))
    answer = start(client, app_token, agent="gemini", agent_mode="plan")
    assert answer.status_code == 422 and answer.json()["field"] == "agent_mode"
