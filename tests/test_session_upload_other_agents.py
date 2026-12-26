"""The coding agents that call no hook of ours, in the uploader (clients/session_upload,
docs/sessions.md "Other coding agents"): Cursor's and OpenCode's sessions, Gemini CLI's and
Copilot CLI's tokens, what each transcript says a session does, and the background look that
sends what changed. The shapes are those the real programs wrote with a stand-in model
(OpenCode 1.19.6, Gemini CLI, Copilot CLI 1.0.129, Codex 0.180.0) and a real Cursor
transcript's keys; every text here is invented."""

from __future__ import annotations

import json
import os
import sqlite3
import time
from pathlib import Path
from typing import Any

import pytest
from test_session_upload import hub, paired, paths, su, write_lines  # noqa: F401 (fixtures)

SECRET = "ghp_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
HUB_ID = "7b1d0c2e-1111-4000-8000-000000000002"
CURSOR_ID = "3c1d0c2e-3333-4000-8000-0000000000c3"
NATIVE = "ses_made0up0one"
THREAD = "0199a1b2-c3d4-4e5f-8a9b-0c1d2e3f4a5b"


@pytest.fixture
def homes(paired, tmp_path, monkeypatch):
    monkeypatch.delenv("LINEUP_RUNNER", raising=False)
    monkeypatch.setattr(su, "_CURSOR_FOLDERS", {})
    for name in ("codex", "gemini", "copilot", "cursor", "opencode"):
        folder = tmp_path / f"home-{name}"
        folder.mkdir()
        setattr(paired, name, folder)
    return paired


def read(source) -> tuple[list[dict], list[dict], dict]:
    ctx, meta = su.new_context(), dict(source.facts)
    messages, usage = [], []
    for number, raw in enumerate(source.open(), 1):
        entry = su.parse(raw)
        message = su.converter(source)(entry, number, ctx, meta)
        if message:
            messages.append(message)
        usage += su._counts(source, entry, number, meta)[0]
    return messages, usage, meta


def drove(homes, agent: str, native: str, cwd: str = "/w") -> None:
    su.write_json(
        homes.home / "acp-sessions.json", {HUB_ID: {"acp": native, "agent": agent, "cwd": cwd}}
    )


# --- Cursor -------------------------------------------------------------------------------------


def said(role: str, *blocks: Any) -> dict[str, Any]:
    return {"role": role, "message": {"content": list(blocks)}}


def text(value: str) -> dict[str, str]:
    return {"type": "text", "text": value}


def tool(name: str, given: Any) -> dict[str, Any]:
    return {"type": "tool_use", "name": name, "input": given}


CURSOR = [
    said("user", text(f"<user_query>\nFix the login. Key {SECRET}\n</user_query>")),
    said(
        "assistant",
        text("I will look."),
        tool("Read", {"path": "/w/login.py"}),
        tool("Shell", {"command": "pytest -q", "description": "Run the tests"}),
    ),
    said("assistant", tool("ApplyPatch", "*** Begin Patch\n*** Update File: login.py\nPRIVATE")),
    said("assistant", text("Fixed.")),
]


def cursor_session(homes, project="made-up", native=CURSOR_ID, lines=None, mode="w") -> Path:
    path = homes.cursor / "projects" / project / "agent-transcripts" / native / f"{native}.jsonl"
    write_lines(path, CURSOR if lines is None else lines, mode=mode)
    return path


def test_a_cursor_transcript_lists_every_block_of_a_line(homes):
    cursor_session(homes)
    (source,) = su.discover_cursor(homes)
    messages, usage, _ = read(source)
    assert [(m["kind"], m.get("text") or (m.get("tool") or {}).get("label")) for m in messages] == [
        ("prompt", "Fix the login. Key [secret]"),
        ("text", "I will look."),
        ("tool", "/w/login.py"),
        ("tool", "pytest -q"),
        ("tool", "login.py"),
        ("text", "Fixed."),
    ]
    assert usage == [] and "PRIVATE" not in json.dumps(messages)
    assert all(m["ts"] for m in messages), "its lines carry no time: the file's is used"
    assert source.session_id == CURSOR_ID and source.native_id is None


def test_a_cursor_project_s_name_is_read_back_as_its_folder(homes, tmp_path):
    folder = tmp_path / "dev" / "my-app.web"
    folder.mkdir(parents=True)
    cursor_session(homes, su._dashed(str(folder)))
    cursor_session(homes, "nowhere-at-all", HUB_ID)
    found = {s.session_id: s.cwd for s in su.discover_cursor(homes)}
    assert Path(found[CURSOR_ID]).samefile(folder) and found[HUB_ID] is None


def test_cursor_s_sub_agents_and_links_are_left_out(homes, tmp_path):
    path = cursor_session(homes)
    write_lines(path.parent / "subagents" / "x.jsonl", CURSOR)
    write_lines(path.parent / f"{HUB_ID}.jsonl", CURSOR)
    outside = tmp_path / "outside.jsonl"
    write_lines(outside, CURSOR)
    (path.parent.parent / f"{HUB_ID}.jsonl").symlink_to(outside)
    assert [s.path for s in su.discover_cursor(homes)] == [path]


# --- OpenCode -----------------------------------------------------------------------------------

TOKENS = {"input": 200, "output": 40, "reasoning": 8, "cache": {"read": 1000, "write": 0}}
T0 = 1_798_244_286_000


def answer(at: int, finish: str | None = "stop", **extra: Any) -> dict[str, Any]:
    ended = {"completed": at + 500} if finish else {}
    return {
        "role": "assistant",
        "modelID": "made-up-1",
        "tokens": TOKENS if finish else {},
        "time": {"created": at, **ended},
        **({"finish": finish} if finish else {}),
        **extra,
    }


CONVERSATION: list[tuple[str, dict[str, Any], list[dict[str, Any]]]] = [
    (
        "msg_1",
        {"role": "user", "time": {"created": T0}},
        [
            {"type": "text", "text": f"Fix the login. Key {SECRET}"},
            {"type": "text", "text": "FILE CONTENT", "synthetic": True},
        ],
    ),
    (
        "msg_2",
        answer(T0 + 1000, "tool-calls"),
        [
            {"type": "reasoning", "text": "PRIVATE THOUGHT"},
            {
                "type": "tool",
                "tool": "bash",
                "callID": "call_1",
                "state": {
                    "status": "completed",
                    "input": {"command": "pytest -q"},
                    "output": "SECRET OUTPUT",
                },
            },
        ],
    ),
    ("msg_3", answer(T0 + 2000), [{"type": "text", "text": "Fixed."}]),
]


def opencode_db(homes, conversation=None, native=NATIVE, parent=None, title="Fix it") -> Path:
    path = homes.opencode / "opencode.db"
    db = sqlite3.connect(path)
    db.executescript(
        "CREATE TABLE IF NOT EXISTS session (id text PRIMARY KEY, parent_id text, directory text,"
        " title text, version text);"
        "CREATE TABLE IF NOT EXISTS message (id text PRIMARY KEY, session_id text,"
        " time_created integer, time_updated integer, data text);"
        "CREATE TABLE IF NOT EXISTS part (id text PRIMARY KEY, message_id text, session_id text,"
        " data text);"
    )
    db.execute("DELETE FROM message WHERE session_id = ?", (native,))
    db.execute("DELETE FROM part WHERE session_id = ?", (native,))
    db.execute(
        "INSERT OR REPLACE INTO session VALUES (?, ?, ?, ?, ?)",
        (native, parent, "/w/widgets", title, "1.19.6"),
    )
    for message_id, message, parts in CONVERSATION if conversation is None else conversation:
        times = message["time"]
        changed = times.get("completed") or times["created"]
        db.execute(
            "INSERT INTO message VALUES (?, ?, ?, ?, ?)",
            (f"{native}{message_id}", native, times["created"], changed, json.dumps(message)),
        )
        for n, part in enumerate(parts):
            db.execute(
                "INSERT INTO part VALUES (?, ?, ?, ?)",
                (f"{native}{message_id}{n}", f"{native}{message_id}", native, json.dumps(part)),
            )
    db.commit()
    db.close()
    return path


def opencode_tree(homes) -> None:
    storage = homes.opencode / "storage"
    facts = {"id": NATIVE, "directory": "/w/widgets", "title": "Fix it", "version": "0.9"}
    su.write_json(storage / "session" / "project" / f"{NATIVE}.json", facts)
    su.write_json(storage / "session" / "project" / "ses_child.json", {**facts, "parentID": NATIVE})
    for message_id, message, parts in CONVERSATION:
        su.write_json(storage / "message" / NATIVE / f"{message_id}.json", message)
        for n, part in enumerate(parts):
            su.write_json(storage / "part" / message_id / f"prt_{n}.json", part)


@pytest.mark.parametrize("store", [opencode_db, opencode_tree])
def test_an_opencode_session_reads_from_its_database_or_its_older_files(homes, store):
    store(homes)
    (source,) = su.discover_opencode(homes)
    messages, usage, meta = read(source)
    assert [m["kind"] for m in messages] == ["prompt", "tool", "result", "text"]
    assert messages[0]["text"] == "Fix the login. Key [secret]"
    assert messages[1]["tool"]["label"] == "pytest -q" and messages[2]["ok"] is True
    assert messages[0]["ts"].startswith("2026-12-26T")
    for never in ("PRIVATE THOUGHT", "SECRET OUTPUT", "FILE CONTENT"):
        assert never not in json.dumps(messages)
    assert [(u["input"], u["output"], u["cache_read"], u["model"]) for u in usage] == [
        (200, 48, 1000, "made-up-1")
    ] * 2
    assert meta["cwd"] == "/w/widgets" and meta["ai_title"] == "Fix it"
    assert su.turn_of(source)[0] == "done"


def test_an_opencode_session_keeps_one_uuid_and_a_sub_agent_s_has_none(homes):
    opencode_db(homes)
    opencode_db(homes, native="ses_child", parent=NATIVE)
    (source,) = su.discover_opencode(homes)
    assert su.SESSION_ID.fullmatch(source.session_id)
    assert source.session_id == su.discover_opencode(homes)[0].session_id
    # The hub takes only a UUID as an agent's own id.
    assert source.native_id is None
    drove(homes, "opencode", NATIVE)
    assert su.discover_opencode(homes)[0].session_id == HUB_ID


def test_opencode_s_database_is_never_written(homes):
    path = opencode_db(homes)
    db = sqlite3.connect(path)
    db.execute("PRAGMA journal_mode=WAL")
    db.close()
    before = (path.read_bytes(), sorted(os.listdir(path.parent)))
    os.chmod(path.parent, 0o500)
    try:
        assert read(su.discover_opencode(homes)[0])[0]
    finally:
        os.chmod(path.parent, 0o700)
    assert (path.read_bytes(), sorted(os.listdir(path.parent))) == before


def test_a_database_that_does_not_read_leaves_the_others_alone(homes, hub):
    (homes.opencode / "opencode.db").write_bytes(b"not a database at all, made up" * 40)
    cursor_session(homes)
    assert su.upload(homes, budget=10)["streams"] == 1
    assert "opencode: its sessions were not read" in homes.log.read_text()


def test_only_finished_answers_are_sent_and_never_twice(homes, hub):
    writing = [*CONVERSATION[:2], ("msg_3", answer(T0 + 2000, None), [])]
    opencode_db(homes, writing)
    su.upload(homes, budget=10)
    (first,) = hub.ingests()
    assert [m["kind"] for m in first["body"]["messages"]] == ["prompt", "tool", "result"]
    assert first["body"]["session"]["coding_agent"] == "opencode"
    assert first["body"]["session"]["repo"] == "widgets"
    su.upload(homes, budget=10)
    assert len(hub.ingests()) == 1, "nothing changed: nothing is sent"
    opencode_db(homes)
    su.upload(homes, budget=10)
    (_, second) = hub.ingests()
    assert [m["text"] for m in second["body"]["messages"]] == ["Fixed."]
    assert "reset" not in second["body"]


def test_a_session_taken_back_to_an_earlier_message_is_sent_again(homes, hub):
    opencode_db(homes)
    su.upload(homes, budget=10)
    other = ("msg_9", answer(T0 + 9000), [{"type": "text", "text": "Another way, longer."}])
    opencode_db(homes, [CONVERSATION[0], other])
    su.upload(homes, budget=10)
    last = hub.ingests()[-1]["body"]
    assert last["reset"] is True and last["from_line"] == 0
    assert [m["text"] for m in last["messages"]][-1] == "Another way, longer."


# --- What the runner wrote itself --------------------------------------------------------------


def own_transcript(homes, prompt="Fix the login.", ago=60.0) -> Path:
    path = homes.home / su.OWN_TRANSCRIPTS / f"{HUB_ID}.jsonl"
    stamp = su._iso_ms(time.time() - ago)
    write_lines(
        path,
        [
            {"k": "prompt", "text": prompt, "ts": stamp},
            {"k": "tool", "id": "c1", "name": "Bash", "command": "pytest -q", "ts": stamp},
            {"k": "result", "id": "c1", "ok": False, "ts": stamp},
            {"k": "text", "text": "Done.", "ts": stamp},
        ],
    )
    return path


def ids(homes) -> list[tuple[str, str]]:
    sources, _ = su.discover_acp_agents(homes, su.load_state(homes)["streams"])
    return sorted((s.key.split("/")[0], s.session_id) for s in sources)


def test_a_session_without_a_transcript_is_sent_from_what_the_runner_saw(homes, hub):
    drove(homes, "cursor", "chat-1")
    own_transcript(homes)
    su.upload(homes, budget=10)
    (sent,) = hub.ingests()
    assert sent["body"]["session"]["id"] == HUB_ID
    assert sent["body"]["session"]["coding_agent"] == "cursor"
    assert [m["kind"] for m in sent["body"]["messages"]] == ["prompt", "tool", "result", "text"]


def test_a_driven_session_is_listed_once(homes, hub):
    own_transcript(homes)
    drove(homes, "cursor", CURSOR_ID)
    cursor_session(homes)
    # The agent's own transcript, named by the id it gave: it wins.
    assert ids(homes) == [("cursor", HUB_ID)]


def test_a_cursor_transcript_under_another_id_is_the_same_session(homes, hub, tmp_path):
    folder = tmp_path / "dev" / "app"
    folder.mkdir(parents=True)
    own_transcript(homes, prompt="Fix the login. Key made-up")
    drove(homes, "cursor", "another-id", str(folder.resolve()))
    lines = [said("user", text("<user_query>Fix the login. Key made-up</user_query>"))]
    project = su._dashed(str(folder.resolve()))
    cursor_session(homes, project, lines=lines)
    assert ids(homes) == [("acp", HUB_ID)]
    # The same words in another folder, or typed long before, are another session.
    other = cursor_session(homes, "elsewhere", native=THREAD, lines=lines)
    assert ids(homes) == [("acp", HUB_ID), ("cursor", THREAD)]
    other.unlink()
    old = time.time() - 86400
    os.utime(cursor_session(homes, project, lines=lines), (old, old))
    assert ids(homes) == [("acp", HUB_ID), ("cursor", CURSOR_ID)]


def test_the_source_first_sent_stays_the_session_s(homes, hub):
    drove(homes, "cursor", CURSOR_ID)
    own_transcript(homes)
    su.upload(homes, budget=10)
    cursor_session(homes)
    assert ids(homes) == [("acp", HUB_ID)]


# --- Tokens ------------------------------------------------------------------------------------


def source_of(tmp_path, kind: str, lines: list[Any]):
    path = tmp_path / f"{kind}.jsonl"
    write_lines(path, lines)
    return su.Source(path, f"{kind}/x", HUB_ID, "main", None, kind)


def test_gemini_s_tokens_count_once_per_reply(tmp_path):
    reply = {
        "id": "m1",
        "timestamp": "2026-12-26T00:18:57.682Z",
        "type": "gemini",
        "content": "",
        "model": "gemini-2.5-flash",
        "tokens": {"input": 1200, "output": 40, "cached": 1000, "thoughts": 8, "tool": 0},
    }
    _, usage, _ = read(source_of(tmp_path, "gemini", [reply, {**reply, "content": "Hi"}]))
    assert {u["id"] for u in usage} == {"gemini-m1"}, "the hub keeps one count per id"
    assert (usage[0]["input"], usage[0]["cache_read"], usage[0]["output"]) == (200, 1000, 48)


def copilot(kind: str, **data: Any) -> dict[str, Any]:
    return {"type": kind, "timestamp": "2026-12-26T00:18:45.285Z", "data": data}


COPILOT_USE = {
    "inputTokens": 1200,
    "outputTokens": 40,
    "cacheReadTokens": 1000,
    "cacheWriteTokens": 0,
}


def test_copilot_s_requests_count_and_its_totals_only_without_them(tmp_path):
    record = copilot("session.usage_record", usage={"model": "gpt-5.4", **COPILOT_USE})
    totals = {"gpt-5.4": {"usage": COPILOT_USE}, "claude-haiku-4.5": {"usage": COPILOT_USE}}
    end = copilot("session.shutdown", modelMetrics=totals)
    _, usage, _ = read(source_of(tmp_path, "copilot", [record, record, end]))
    assert [(u["model"], u["input"], u["cache_read"]) for u in usage] == [
        ("gpt-5.4", 200, 1000)
    ] * 2
    assert len({u["id"] for u in usage}) == 2
    # An older release writes totals only, and the session's again when it is taken up.
    _, usage, _ = read(source_of(tmp_path, "copilot", [end, end]))
    assert {u["id"] for u in usage} == {"copilot-total-gpt-5.4", "copilot-total-claude-haiku-4.5"}


def test_what_gemini_adds_before_the_first_prompt_is_not_one(tmp_path):
    def user(n: int, value: Any) -> dict[str, Any]:
        stamp = "2026-12-26T00:18:57.682Z"
        return {"id": f"u{n}", "timestamp": stamp, "type": "user", "content": value}

    context = user(1, [{"text": "<session_context>\nThis is the Gemini CLI.\n</session_context>"}])
    answered = user(3, [{"functionResponse": {"name": "x", "response": {"output": "PRIVATE"}}}])
    source = source_of(tmp_path, "gemini", [context, user(2, [{"text": "Fix it"}]), answered])
    messages, _, meta = read(source)
    assert [m["text"] for m in messages] == ["Fix it"] and meta["first_prompt"] == "Fix it"
    assert su.gemini_turn([context]) == (None, None), "a session opened and left says nothing"


# --- What a transcript says the session does ---------------------------------------------------


def codex_event(kind: str, line: str = "event_msg", second: int = 0) -> dict[str, Any]:
    stamp = f"2026-12-26T00:18:{second:02d}.000Z"
    return {"timestamp": stamp, "type": line, "payload": {"type": kind}}


@pytest.mark.parametrize(
    ("read_turn", "entries", "state"),
    [
        (su.codex_turn, [codex_event("task_started")], "working"),
        (su.codex_turn, [codex_event("function_call", "response_item")], "working"),
        (su.codex_turn, [codex_event("task_started"), codex_event("task_complete")], "done"),
        (su.codex_turn, [codex_event("task_complete"), codex_event("token_count")], "done"),
        (su.codex_turn, [codex_event("task_started"), codex_event("turn_aborted")], "idle"),
        (su.codex_turn, [codex_event("task_complete"), codex_event("task_started")], "working"),
        (su.gemini_turn, [{"type": "user", "content": "x"}], "working"),
        (su.gemini_turn, [{"type": "gemini", "content": "x", "toolCalls": [{}]}], "working"),
        (su.gemini_turn, [{"type": "gemini", "content": "x"}, {"$set": {}}], "done"),
        (su.gemini_turn, [{"type": "user", "content": "x"}, {"type": "error"}], "failed"),
        (su.copilot_turn, [copilot("user.message")], "working"),
        (
            su.copilot_turn,
            [copilot("assistant.message", toolRequests=[{}]), copilot("assistant.turn_end")],
            "working",
        ),
        (
            su.copilot_turn,
            [
                copilot("assistant.message", toolRequests=[]),
                copilot("assistant.turn_end"),
                copilot("session.shutdown"),
            ],
            "done",
        ),
        (su.copilot_turn, [copilot("user.message"), copilot("abort")], "idle"),
    ],
)
def test_the_end_of_a_transcript_says_what_the_session_does(read_turn, entries, state):
    assert read_turn(entries)[0] == state


def test_cursor_and_opencode_say_it_too(homes):
    path = cursor_session(homes)
    assert su.cursor_turn(path) == ("done", path.stat().st_mtime)
    write_lines(path, [CURSOR[1]], mode="a")
    assert su.cursor_turn(path)[0] == "working"
    assert su.opencode_turn(answer(T0, None), 1.0)[0] == "working"
    assert su.opencode_turn(answer(T0, "tool-calls"), 1.0)[0] == "working"
    stopped = {"name": "MessageAbortedError"}
    assert su.opencode_turn(answer(T0, None, error=stopped), 1.0)[0] == "idle"
    assert su.opencode_turn(answer(T0, None, error={"name": "APIError"}), 1.0)[0] == "failed"


# --- The background look ------------------------------------------------------------------------


def rollout(homes, *events: str, source: str = "cli", mode: str = "w", thread=THREAD) -> Path:
    path = homes.codex / "sessions/2026/12/26" / f"rollout-2026-12-26T00-18-00-{thread}.jsonl"
    stamp = su._iso_ms(time.time())
    lines = [
        {
            "timestamp": stamp,
            "type": "session_meta",
            "payload": {"id": thread, "cwd": "/w/widgets", "source": source},
        }
    ]
    lines = lines if mode == "w" else []
    lines += [{"timestamp": stamp, "type": "event_msg", "payload": {"type": e}} for e in events]
    write_lines(path, lines, mode=mode)
    return path


def watcher(homes, driven=lambda session, at: False):
    sends: list[int] = []

    def send() -> None:
        sends.append(1)
        su.upload(homes, budget=10)

    return su.AgentWatch(homes, send, driven), sends


def states(hub) -> list[tuple[str, str]]:
    return [(e["session_id"], e["state"]) for sent in hub.live for e in sent["events"]]


def test_a_codex_terminal_session_is_followed_without_any_hook(homes, hub):
    watch, sends = watcher(homes)
    watch.look()
    assert states(hub) == [] and len(sends) == 1
    rollout(homes, "task_started", "user_message")
    now = time.time()
    watch.look(now + 1)
    assert states(hub) == [(THREAD, "working")] and hub.live[0]["events"][0]["repo"] == "widgets"
    watch.look(now + 2)
    assert len(states(hub)) == 1, "nothing changed: nothing is read or sent"
    rollout(homes, "task_complete", mode="a")
    before = len(sends)
    watch.look(now + 3)
    assert states(hub)[-1] == (THREAD, "done")
    assert len(sends) == before + 1, "the end of a turn is sent at once"


def test_a_growing_transcript_is_sent_now_and_then_not_at_each_look(homes, hub):
    watch, sends = watcher(homes)
    now = time.time()
    watch.look(now)
    for step in range(1, 7):
        rollout(homes, "task_started", *["token_count"] * step)
        watch.look(now + step * su.WATCH_EVERY)
    assert len(sends) == 3


def test_what_the_hub_did_not_take_is_sent_later(homes, hub):
    path = rollout(homes, "task_started")
    typed = {"type": "user_message", "message": "Fix it"}
    write_lines(path, [{"type": "event_msg", "payload": typed}], mode="a")
    watch, sends = watcher(homes)
    hub.failures = [(503, {"code": "down"})] * 20
    now = time.time()
    watch.look(now)
    assert watch.waiting
    watch.look(now + 5)
    assert len(sends) == 1
    watch.look(now + su.WATCH_RETRY + 1)
    assert len(sends) == 2


@pytest.mark.parametrize("source", ["exec", {"subagent": {"x": 1}}])
def test_a_scripted_run_or_a_sub_agent_is_no_news(homes, hub, source):
    rollout(homes, "task_started", source=source)
    watch, _ = watcher(homes)
    watch.look()
    assert states(hub) == []


def test_an_old_session_is_no_news_and_a_driven_one_is_the_runner_s(homes, hub):
    path = rollout(homes, "task_started", "task_complete")
    old = time.time() - 3600
    os.utime(path, (old, old))
    watch, _ = watcher(homes)
    watch.look()
    assert states(hub) == []
    rollout(homes, "task_started")
    watch, _ = watcher(homes, lambda session, at: session == THREAD)
    watch.look()
    assert states(hub) == []


def test_a_wait_holds_until_the_transcript_goes_on(homes, hub):
    rollout(homes, "task_started")
    watch, _ = watcher(homes)
    watch.look()
    hook = {"hook_event_name": "PermissionRequest", "session_id": THREAD, "tool_name": "Bash"}
    assert su.send_live(homes, hook, 5)["ok"]
    path = next(homes.codex.glob("sessions/*/*/*/*.jsonl"))
    os.utime(path, (time.time() + 1, time.time() + 1))
    watch.look()
    assert states(hub)[-1] == (THREAD, "needs_you")
    time.sleep(0.01)
    rollout(homes, "exec_command_end", mode="a")
    watch.look()
    assert states(hub)[-1] == (THREAD, "working")


def test_a_thread_just_started_waits_for_the_id_the_hub_gave_it(homes):
    fresh = f"{int(time.time() * 1000):012x}"
    thread = f"{fresh[:8]}-{fresh[8:]}-7e5f-8a9b-0c1d2e3f4a5b"
    rollout(homes, "task_started", source="exec", thread=thread)
    assert su.discover_codex(homes) == []
    su.remember_codex_id(homes, HUB_ID, thread)
    assert [s.session_id for s in su.discover_codex(homes)] == [HUB_ID]


def test_not_paired_the_look_reads_nothing(paths, monkeypatch):
    monkeypatch.setattr(su, "discover_codex", lambda paths: pytest.fail("read"))
    su.AgentWatch(paths, lambda: pytest.fail("sent")).look()
