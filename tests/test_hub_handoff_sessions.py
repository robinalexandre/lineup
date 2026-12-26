"""A handoff started as a coding session on a computer, with any agent it has
(hub_handoff_sessions.py, docs/hub-api.md §6.2)."""

import pytest

from lineup_agent import hub_handoff_sessions
from lineup_agent.automations import TargetRefused
from lineup_agent.coding_agents import ACTS_UNASKED
from lineup_agent.hub import HubError
from lineup_agent.hub_handoff_sessions import SENTENCES, pick_branch, router, serve
from lineup_agent.tools.assistant_reminders import parse
from tests.test_hub_notes import (  # noqa: F401 (fixtures)
    H,
    assert_error,
    env,
    github,
    hub,
)

PLAIN = f"{H}2026-11-26-plain.md"
ROUTE = "/handoffs/2026-11-26-plain/session"


class Sessions:
    def __init__(self, agents=("codex",), repos=("shop", "Widgets")) -> None:
        self.agents = [a if isinstance(a, dict) else {"id": a, "modes": []} for a in agents]
        self.repos = [{"id": repo} for repo in repos]
        self.started: list[dict] = []
        self.refuse: str | None = None

    async def computers(self):
        return [{"machine": "mac", "agents": self.agents, "repos": self.repos}]

    async def start(self, machine, repo, branch, text, mode, by, **more):
        if self.refuse:
            raise TargetRefused(self.refuse, "Turn on sessions from the app for mac.")
        self.started.append(
            {"machine": machine, "repo": repo, "branch": branch, "text": text, "mode": mode, **more}
        )
        return {"id": "rc_1", "session_id": more["session_id"]}


@pytest.fixture
def sessions(hub):  # noqa: F811
    hub.app.include_router(router)
    found = Sessions()
    serve(hub.app, found, lambda request, device: None)
    return found


async def begin(hub, body=None, **extra):  # noqa: F811
    headers = {"If-Match": f'"{hub.rev(PLAIN)}"', **extra}
    return await hub.call("POST", ROUTE, {"for": "mac", **(body or {})}, **headers)


async def test_a_note_starts_a_session_with_the_agent_the_computer_has(hub, sessions):  # noqa: F811
    answer = await begin(hub)
    assert answer.status_code == 201, answer.text
    (started,) = sessions.started
    # Read only unless the user picks more, whatever the note says (none is edit there).
    assert (started["agent"], started["mode"], started["agent_mode"]) == ("codex", "plan", None)
    assert started["repo"] == "Widgets" and started["branch"] == "feat/import/csv"
    assert started["text"].startswith(SENTENCES["read"])
    assert "## Goal\n\nFinish it." in started["text"]
    body = answer.json()
    assert body["started"] is True and body["session_id"] == started["session_id"]
    assert body["handoff"]["coding_session"] == started["session_id"]
    assert body["handoff"]["for"] == "mac" and body["handoff"]["launchable"] is False
    text = hub.github.text(PLAIN)
    assert parse(text)[0]["coding_session"] == started["session_id"]
    assert f"Started with Codex on mac: session {started['session_id']}" in text
    # Sent again, it answers the session it has.
    again = await begin(hub)
    assert again.status_code == 200 and again.json()["started"] is False
    assert again.json()["session_id"] == started["session_id"]
    assert len(sessions.started) == 1


@pytest.mark.parametrize(
    ("agent", "scope", "mode", "agent_mode"),
    [
        ("claude", "read", "plan", None),
        ("claude", "edit", "default", None),
        ("claude", "push", "default", None),
        ("codex", "read", "plan", None),
        # Its default is a read-only sandbox: this one writes in the folder, and asks to push.
        ("codex", "edit", "acceptEdits", None),
        ("codex", "push", "acceptEdits", None),
        ("gemini", "read", "default", "plan"),
        ("gemini", "edit", "default", None),
    ],
)
async def test_the_scope_never_gives_a_mode_that_acts_unasked(
    hub,  # noqa: F811
    sessions,
    agent,
    scope,
    mode,
    agent_mode,
):
    modes = [
        {"id": "yolo", "kind": "skip"},
        {"id": "autoEdit", "kind": "edits"},
        {"id": "plan", "kind": "plan"},
    ]
    sessions.agents = [
        {"id": "claude", "modes": []},
        {"id": "codex", "modes": []},
        {"id": "gemini", "modes": modes},
    ]
    answer = await begin(hub, {"agent": agent, "scope": scope})
    assert answer.status_code == 201, answer.text
    (started,) = sessions.started
    assert (started["agent"], started["mode"], started["agent_mode"]) == (agent, mode, agent_mode)
    assert started["text"].startswith(SENTENCES[scope])


@pytest.mark.parametrize("agent", ACTS_UNASKED)
async def test_an_agent_that_acts_unasked_never_reads_only_and_edits_once_accepted(
    hub,  # noqa: F811
    sessions,
    agent,
):
    sessions.agents = [{"id": agent, "modes": []}]
    # Whatever is accepted, nothing holds it to reading.
    for body in ({}, {"scope": "read", "confirm_unasked": True}):
        assert_error(await begin(hub, body), 422, "agent_unsupported", "agent")
    for scope in ("edit", "push"):
        for more in ({}, {"confirm_unasked": False}, {"confirm_unasked": "yes"}):
            refused = await begin(hub, {"scope": scope, **more})
            assert_error(refused, 422, "confirmation_needed", "confirm_unasked")
    assert sessions.started == []
    accepted = await begin(hub, {"scope": "edit", "confirm_unasked": True})
    assert accepted.status_code == 201, accepted.text
    (started,) = sessions.started
    assert (started["agent"], started["mode"], started["agent_mode"]) == (agent, "default", None)


async def test_an_agent_without_a_reported_read_only_mode_is_refused(hub, sessions):  # noqa: F811
    sessions.agents = [{"id": "copilot", "modes": [{"id": "agent", "kind": "ask"}]}]
    assert_error(await begin(hub), 422, "agent_unsupported", "agent")
    assert_error(await begin(hub, {"agent": "gemini"}), 409, "agent_unavailable", "agent")
    assert sessions.started == []


def test_work_that_writes_gets_a_branch_of_its_own():
    assert pick_branch(None, "2026-11-26-plain", "read") is None
    assert pick_branch(None, "2026-11-26-plain", "edit") == "handoff/2026-11-26-plain"
    assert pick_branch("feat/x", "2026-11-26-plain", "read") == "feat/x"
    assert pick_branch("--force", "2026-11-26-plain", "push") == "handoff/2026-11-26-plain"


async def test_what_is_refused_starts_nothing(hub, sessions):  # noqa: F811
    assert_error(await begin(hub, {"scope": "ops"}), 409, "ops_scope")
    assert_error(await begin(hub, {"scope": "review"}), 422, "invalid", "scope")
    assert_error(await begin(hub, {"agent": "aider"}), 422, "invalid", "agent")
    assert_error(await begin(hub, {"for": "windows"}), 409, "no_runner")
    assert_error(await begin(hub, {"folder": "secrets"}), 422, "invalid", "folder")
    assert_error(await hub.call("POST", ROUTE, {"for": "mac"}), 428, "precondition_required")
    assert (await begin(hub, **{"If-Match": '"old"'})).status_code == 412
    run = await hub.call(
        "POST",
        "/handoffs/2026-11-25-run/session",
        {"for": "mac"},
        **{"If-Match": f'"{hub.rev(f"{H}2026-11-25-run.md")}"'},
    )
    assert_error(run, 409, "runs_by_itself")
    sessions.refuse = "remote_off"
    assert_error(await begin(hub), 409, "remote_off")
    assert sessions.started == [] and "coding_session" not in hub.github.text(PLAIN)


async def test_a_repo_the_computer_does_not_name_asks_for_the_folder(hub, sessions):  # noqa: F811
    sessions.repos = [{"id": "shop"}]
    assert_error(await begin(hub), 409, "folder_needed", "folder")
    assert (await begin(hub, {"folder": "shop"})).status_code == 201
    assert sessions.started[0]["repo"] == "shop"


async def test_an_untrusted_device_starts_nothing(hub, sessions):  # noqa: F811
    def untrusted(request, device):
        raise HubError(403, "untrusted_pairing", "Use the iPhone or Mac app.")

    hub.app.state.hub_handoff_sessions.trusted = untrusted
    assert_error(await begin(hub), 403, "untrusted_pairing")
    assert sessions.started == []


async def test_a_record_that_failed_is_written_by_the_retry(hub, sessions, monkeypatch):  # noqa: F811
    real = hub_handoff_sessions.write_note

    async def down(*args, **kwargs):
        raise HubError(502, "upstream", "GitHub is down.")

    monkeypatch.setattr(hub_handoff_sessions, "write_note", down)
    assert_error(await begin(hub), 502, "upstream")
    monkeypatch.setattr(hub_handoff_sessions, "write_note", real)
    answer = await begin(hub)
    assert answer.status_code == 201, answer.text
    assert len(sessions.started) == 1
    assert answer.json()["session_id"] == sessions.started[0]["session_id"]
