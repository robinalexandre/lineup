"""Gemini CLI's and GitHub Copilot CLI's transcripts in the uploader
(clients/session_upload/session_upload.py, docs/sessions.md "Agents through the Agent Client
Protocol"). Neither program ran here: their files are written in the shapes their own source
documents (chatRecordingTypes.ts for Gemini, the Copilot SDK's session-events schema for
Copilot), in temporary folders, never in a real ~/.gemini or ~/.copilot."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import pytest
from test_session_upload import hub, paired, paths, su, write_lines  # noqa: F401 (fixtures)

SECRET = "ghp_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
GEMINI_ID = "5b1d0c2e-1111-4000-8000-0000000000a1"
COPILOT_ID = "9c3e1a7f-2222-4000-8000-0000000000b2"
HUB_ID = "7b1d0c2e-1111-4000-8000-000000000002"


@pytest.fixture
def homes(paired, tmp_path):
    """The uploader's paths with a Gemini and a Copilot folder of their own beside them."""
    paired.gemini = tmp_path / ".gemini"
    paired.copilot = tmp_path / ".copilot"
    paired.gemini.mkdir()
    paired.copilot.mkdir()
    return paired


# --- Gemini CLI ---------------------------------------------------------------------------------


def gemini_head(**extra: Any) -> dict[str, Any]:
    return {
        "sessionId": GEMINI_ID,
        "projectHash": "ab" * 32,
        "startTime": "2026-12-19T09:00:00.000Z",
        "lastUpdated": "2026-12-19T09:00:00.000Z",
        **extra,
    }


def gemini_message(kind: str, n: int, content: Any, **extra: Any) -> dict[str, Any]:
    return {
        "id": f"m{n}",
        "timestamp": f"2026-12-19T09:00:{n:02d}.000Z",
        "type": kind,
        "content": content,
        **extra,
    }


def gemini_session(homes, name="widgets", records=None, root="/Users/sam/dev/widgets") -> Path:
    project = homes.gemini / "tmp" / name
    (project / "chats").mkdir(parents=True, exist_ok=True)
    if root:
        (project / ".project_root").write_text(root + "\n")
    path = project / "chats" / "session-2026-12-19T09-00-5b1d0c2e.jsonl"
    records = records if records is not None else GEMINI_RECORDS
    write_lines(path, records)
    return path


CALL = {
    "id": "call_1",
    "name": "run_shell_command",
    "args": {"command": "npm test -- login"},
    "status": "executing",
    "timestamp": "2026-12-19T09:00:03.000Z",
    "description": "Executes a shell command and returns its output",
    "resultDisplay": "FAIL test/login SECRET OUTPUT",
}
GEMINI_RECORDS: list[Any] = [
    gemini_head(),
    gemini_message("user", 1, [{"text": f"Fix the login test. Key {SECRET}"}]),
    gemini_message("info", 2, "Update available"),
    gemini_message(
        "gemini",
        3,
        "I will run the tests.",
        thoughts=[{"subject": "Planning", "description": "PRIVATE THOUGHT"}],
        model="gemini-2.5-pro",
        toolCalls=[CALL],
    ),
    # The same message written again, whole, each time its tool call changes: one entry is
    # listed for each line, the text first, then the call, then its end.
    gemini_message("gemini", 3, "I will run the tests.", model="gemini-2.5-pro", toolCalls=[CALL]),
    gemini_message(
        "gemini",
        3,
        "I will run the tests.",
        model="gemini-2.5-pro",
        toolCalls=[{**CALL, "status": "success"}],
    ),
    {"$set": {"summary": "ignored"}},
    {"$patch": {"id": "m3", "content": "ignored"}},
    gemini_message("gemini", 4, [{"text": "The test passes now."}], model="gemini-2.5-pro"),
    "not json at all",
]


def read(path: Path, kind: str, cwd: str | None = None) -> tuple[list[dict], dict]:
    source = su.Source(path, f"{kind}/x", GEMINI_ID, "main", None, kind, None, cwd=cwd)
    record = su._fresh(source)
    messages = []
    for number, raw in enumerate(path.read_bytes().splitlines(keepends=True), 1):
        found = su.converter(source)(su.parse(raw), number, record["ctx"], record["meta"])
        if found:
            messages.append(found)
    return messages, record["meta"]


def test_a_gemini_transcript_reads_as_prompts_replies_and_tool_calls(homes):
    messages, meta = read(gemini_session(homes), "gemini", "/Users/sam/dev/widgets")
    assert [(m["role"], m["kind"]) for m in messages] == [
        ("user", "prompt"),
        ("assistant", "text"),
        ("assistant", "tool"),
        ("tool", "result"),
        ("assistant", "text"),
    ]
    assert SECRET not in json.dumps(messages) and messages[0]["origin"] == "human"
    tool = messages[2]["tool"]
    assert tool["name"] == "run_shell_command" and tool["label"] == "npm test -- login"
    assert messages[3]["tool_use_id"] == "call_1" and messages[3]["ok"] is True
    assert messages[4]["text"] == "The test passes now."
    sent = json.dumps(messages)
    for never in ("PRIVATE THOUGHT", "SECRET OUTPUT", "Update available", "ignored"):
        assert never not in sent, "thoughts, outputs, notices and patches never leave"
    assert meta["cwd"] == "/Users/sam/dev/widgets" and meta["model"] == "gemini-2.5-pro"
    assert meta["first_prompt"].startswith("Fix the login test")


def test_a_message_written_again_is_listed_once(homes):
    path = gemini_session(
        homes, records=[gemini_head(), *GEMINI_RECORDS[1:2]] * 1 + [GEMINI_RECORDS[1]] * 3
    )
    messages, _ = read(path, "gemini")
    assert [m["kind"] for m in messages] == ["prompt"]


def test_a_sub_agent_session_is_never_a_session_of_its_own(homes):
    path = gemini_session(homes, records=[gemini_head(kind="subagent"), *GEMINI_RECORDS[1:]])
    messages, _ = read(path, "gemini")
    assert messages == []
    assert su.discover_gemini(homes) == []


def test_gemini_sessions_are_found_with_their_folder_and_the_id_the_hub_knows(homes):
    gemini_session(homes)
    su.write_json(
        homes.home / "acp-sessions.json",
        {HUB_ID: {"acp": GEMINI_ID, "agent": "gemini", "cwd": "/x"}},
    )
    (found,) = su.discover_gemini(homes)
    assert found.kind == "gemini" and found.session_id == HUB_ID and found.native_id == GEMINI_ID
    assert found.cwd == "/Users/sam/dev/widgets" and found.key.startswith("gemini/widgets/chats/")
    payload = su.session_payload(found, su._fresh(found)["meta"])
    assert payload["coding_agent"] == "gemini" and payload["native_id"] == GEMINI_ID
    assert payload["cwd"] == "/Users/sam/dev/widgets"
    # Another agent's session with the same id is not this one's.
    su.write_json(
        homes.home / "acp-sessions.json", {HUB_ID: {"acp": GEMINI_ID, "agent": "copilot"}}
    )
    assert su.discover_gemini(homes)[0].session_id == GEMINI_ID


def test_only_gemini_s_session_files_are_ever_opened(homes):
    path = gemini_session(homes)
    gemini = homes.gemini
    (gemini / "settings.json").write_text('{"apiKey": "SETTINGS SECRET"}')
    (gemini / "oauth_creds.json").write_text('{"refresh_token": "OAUTH SECRET"}')
    (gemini / "tmp" / "widgets" / "chats" / "session-old.json").write_text(
        json.dumps({"sessionId": GEMINI_ID, "messages": []})
    )
    (gemini / "tmp" / "widgets" / "chats" / "notes.jsonl").write_text("{}\n")
    nested = gemini / "tmp" / "widgets" / "chats" / "parent"
    nested.mkdir()
    write_lines(nested / f"{GEMINI_ID}.jsonl", [gemini_head(kind="subagent")])
    assert [s.path for s in su.discover_gemini(homes)] == [path]


def test_a_link_out_of_gemini_s_folder_is_never_followed(homes, tmp_path):
    outside = tmp_path / "elsewhere.jsonl"
    write_lines(outside, [gemini_head(), gemini_message("user", 1, "from outside")])
    path = gemini_session(homes)
    path.unlink()
    path.symlink_to(outside)
    chats = homes.gemini / "tmp" / "widgets" / "chats"
    (chats / "session-linked.jsonl").symlink_to(outside)
    assert su.discover_gemini(homes) == []
    marker = homes.gemini / "tmp" / "widgets" / ".project_root"
    secret_folder = tmp_path / "secret"
    secret_folder.write_text("/etc")
    marker.unlink()
    marker.symlink_to(secret_folder)
    gemini_session(homes, root=None)
    path = chats / "session-2026-12-19T09-00-5b1d0c2e.jsonl"
    path.unlink()
    write_lines(path, [gemini_head(), gemini_message("user", 1, "hi")])
    (found,) = [s for s in su.discover_gemini(homes) if s.path == path]
    assert found.cwd is None, "a linked marker is not read"
    gemini_dir = homes.gemini / "tmp"
    link = gemini_dir / "linked"
    link.symlink_to(tmp_path)
    assert all("linked" not in s.key for s in su.discover_gemini(homes))


def test_without_a_gemini_folder_nothing_of_gemini_is_read(paired):
    assert paired.gemini is None and su.discover_gemini(paired) == []


# --- GitHub Copilot CLI -------------------------------------------------------------------------


def event(kind: str, n: int, **data: Any) -> dict[str, Any]:
    return {
        "id": f"00000000-0000-4000-8000-{n:012d}",
        "parentId": None if n == 1 else f"00000000-0000-4000-8000-{n - 1:012d}",
        "timestamp": f"2026-12-19T09:00:{n:02d}.000Z",
        "type": kind,
        "data": data,
    }


COPILOT_EVENTS: list[Any] = [
    event(
        "session.start",
        1,
        sessionId=COPILOT_ID,
        copilotVersion="1.0.90",
        producer="copilot-agent",
        startTime="2026-12-19T09:00:00Z",
        context={"cwd": "/Users/sam/dev/widgets", "branch": "feat/login"},
    ),
    event("session.title_changed", 2, title="Fix the login test"),
    event("user.message", 3, content=f"Fix the login test. Key {SECRET}"),
    event("assistant.turn_start", 4, turnId="0"),
    event(
        "assistant.message",
        5,
        messageId="a1",
        content="I will run the tests.",
        reasoningText="PRIVATE THOUGHT",
        model="gpt-5.4",
        toolRequests=[{"toolCallId": "t1", "name": "bash"}],
    ),
    event(
        "tool.execution_start",
        6,
        toolCallId="t1",
        toolName="bash",
        arguments={"command": "npm test -- login"},
    ),
    {
        **event("tool.execution_start", 7, toolCallId="t2", toolName="view", arguments={}),
        "agentId": "sub-1",
    },
    event(
        "tool.execution_complete",
        8,
        toolCallId="t1",
        success=False,
        result={"content": "FAIL SECRET OUTPUT"},
    ),
    event("assistant.message", 9, messageId="a2", content="One test still fails."),
    {**event("assistant.message_delta", 10, deltaContent="x"), "ephemeral": True},
    "{ truncated",
]


def copilot_session(homes, session=COPILOT_ID, events=None) -> Path:
    path = homes.copilot / "session-state" / session / "events.jsonl"
    write_lines(path, events if events is not None else COPILOT_EVENTS)
    return path


def test_a_copilot_transcript_reads_as_prompts_replies_and_tool_calls(homes):
    messages, meta = read(copilot_session(homes), "copilot")
    assert [(m["role"], m["kind"]) for m in messages] == [
        ("user", "prompt"),
        ("assistant", "text"),
        ("assistant", "tool"),
        ("tool", "result"),
        ("assistant", "text"),
    ]
    assert SECRET not in json.dumps(messages)
    assert messages[2]["tool"]["label"] == "npm test -- login" and messages[3]["ok"] is False
    sent = json.dumps(messages)
    for never in ("PRIVATE THOUGHT", "SECRET OUTPUT", "sub-1", '"x"'):
        assert never not in sent
    assert meta["cwd"] == "/Users/sam/dev/widgets" and meta["branch"] == "feat/login"
    assert meta["version"] == "1.0.90" and meta["ai_title"] == "Fix the login test"
    assert "t2" not in sent, "a sub-agent's tool calls are its parent's work"


def test_copilot_sessions_are_found_in_the_documented_folder_only(homes, tmp_path):
    path = copilot_session(homes)
    (homes.copilot / "config.json").write_text('{"token": "COPILOT TOKEN"}')
    (homes.copilot / "settings.json").write_text("{}")
    (homes.copilot / "session-state" / "not-a-uuid").mkdir()
    write_lines(homes.copilot / "session-state" / "not-a-uuid" / "events.jsonl", [{}])
    (homes.copilot / "session-state" / f"{HUB_ID}.jsonl").write_text("{}\n")
    outside = tmp_path / "outside.jsonl"
    write_lines(outside, [event("user.message", 1, content="outside")])
    linked = homes.copilot / "session-state" / "11111111-1111-4111-8111-111111111111"
    linked.mkdir()
    (linked / "events.jsonl").symlink_to(outside)
    (homes.copilot / "session-state" / "22222222-2222-4222-8222-222222222222").symlink_to(
        tmp_path, target_is_directory=True
    )
    su.write_json(
        homes.home / "acp-sessions.json", {HUB_ID: {"acp": COPILOT_ID, "agent": "copilot"}}
    )
    (found,) = su.discover_copilot(homes)
    assert found.path == path and found.session_id == HUB_ID and found.native_id == COPILOT_ID
    assert found.key == f"copilot/{COPILOT_ID}/events.jsonl"


def test_the_copilot_folder_follows_copilot_home(monkeypatch, tmp_path):
    monkeypatch.setenv("COPILOT_HOME", str(tmp_path / "elsewhere"))
    assert su.Paths.default().copilot == tmp_path / "elsewhere"
    monkeypatch.delenv("COPILOT_HOME")
    assert su.Paths.default().copilot == Path.home() / ".copilot"


# --- Uploading ----------------------------------------------------------------------------------


def test_both_agents_are_uploaded_a_line_at_a_time_and_only_what_is_new(homes, hub):
    gemini = gemini_session(homes)
    copilot = copilot_session(homes)
    su.write_json(homes.home / "acp-sessions.json", {HUB_ID: {"acp": GEMINI_ID, "agent": "gemini"}})
    summary = su.upload(homes, budget=10)
    assert summary["ok"] and summary["streams"] == 2
    sessions = {r["body"]["session"]["id"]: r["body"] for r in hub.ingests()}
    assert set(sessions) == {HUB_ID, COPILOT_ID}
    one, two = sessions[HUB_ID], sessions[COPILOT_ID]
    assert one["session"]["coding_agent"] == "gemini" and one["session"]["repo"] == "widgets"
    assert two["session"]["coding_agent"] == "copilot" and two["session"]["branch"] == "feat/login"
    assert [m["role"] for m in one["messages"]][:2] == ["user", "assistant"]
    raw = b"".join(r["raw"] for r in hub.ingests())
    for never in (SECRET, "PRIVATE THOUGHT", "SECRET OUTPUT", "OAUTH", "COPILOT TOKEN"):
        assert never.encode() not in raw
    before = len(hub.ingests())
    write_lines(gemini, [gemini_message("gemini", 9, "One more.")], mode="a")
    write_lines(
        copilot, [event("assistant.message", 20, messageId="a9", content="More.")], mode="a"
    )
    su.upload(homes, budget=10)
    fresh = hub.ingests()[before:]
    assert len(fresh) == 2
    assert {len(r["body"]["messages"]) for r in fresh} == {1}
    assert all(r["body"]["from_line"] > 0 for r in fresh)
    # A transcript the agent deletes is forgotten; the others are kept.
    gemini.unlink()
    su.upload(homes, budget=10)
    streams = su.read_json(homes.state, {})["streams"]
    assert not [k for k in streams if k.startswith("gemini/")]
    assert [k for k in streams if k.startswith("copilot/")]


def test_several_claude_and_codex_accounts_leave_the_acp_transcripts_as_they_were(
    homes, hub, tmp_path
):
    from test_session_upload import SESSION, conversation

    other_claude, other_codex = tmp_path / "claude-two", tmp_path / "codex-two"
    other_claude.mkdir()
    other_codex.mkdir()
    su.write_json(
        homes.accounts_file,
        {
            "accounts": {
                "claude": [{"id": "work", "home": str(other_claude), "label": "Work"}],
                "codex": [{"id": "work", "home": str(other_codex), "label": "Work"}],
            }
        },
    )
    write_lines(
        other_claude / "projects" / "-Users-x-dev-widgets" / f"{SESSION}.jsonl", conversation()
    )
    gemini_session(homes)
    copilot_session(homes)
    summary = su.upload(homes, budget=10)
    assert summary["ok"] and summary["streams"] == 3
    agents = {r["body"]["session"]["coding_agent"] for r in hub.ingests()}
    assert agents == {"claude", "gemini", "copilot"}
    streams = su.read_json(homes.state, {})["streams"]
    assert {k.split("/")[0] for k in streams if k.startswith(("gemini/", "copilot/"))} == {
        "gemini",
        "copilot",
    }


def test_a_missing_agent_folder_forgets_nothing(homes, hub, tmp_path):
    gemini_session(homes)
    su.upload(homes, budget=10)
    homes.gemini.rename(tmp_path / "moved")
    su.upload(homes, budget=10)
    streams = su.read_json(homes.state, {})["streams"]
    assert [k for k in streams if k.startswith("gemini/")], "an unmounted folder keeps its records"


def test_the_replay_of_a_stream_gives_the_same_listing(homes):
    path = gemini_session(homes)
    source = su.Source(path, "gemini/x", GEMINI_ID, "main", None, "gemini", None, cwd="/w")

    class Run:
        def expired(self) -> bool:
            return False

    record = su._rebuild(source, 5, Run())
    assert record["line"] == 5 and record["meta"]["cwd"] == "/w"
    assert any(key.startswith("t:") for key in record["ctx"]["seen"])
