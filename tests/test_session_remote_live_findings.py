"""What a live run with a real Claude Code showed (clients/session_upload/session_remote.py):
places kept by idle processes, turns that end on an error, and other sessions' worktrees."""

from __future__ import annotations

import threading
import time
from pathlib import Path
from types import SimpleNamespace

import pytest
import test_session_remote as base
import test_session_remote_rewind as rewind
from test_session_remote import SESSION, command, known_session, runner, sr

files, hub, paired, repo = base.files, base.hub, base.paired, base.repo
fake_claude, work = base.fake_claude, rewind.work

MESSAGE = "5d2b0e7c-3f0a-4d63-9a54-0a1b2c3d4e5f"


def kept(last_event=1.0, **state):
    """A Claude Code process kept for a follow-up, its message done."""
    live = sr.Live.__new__(sr.Live)
    live.lock = threading.Lock()
    live.deliveries, live.process = [], None
    live.closing = live.turn_open = live.background = False
    live.last_event = last_event
    live.thread = SimpleNamespace(is_alive=lambda: True)
    live.session_id, live.cwd = "kept", None
    for key, value in state.items():
        setattr(live, key, value)
    return live


def test_the_process_idle_for_longest_makes_room_one_at_a_time(paired):
    found = runner(paired)
    older, newer = kept(1.0), kept(2.0)
    found.lives = {"a": newer, "b": older}
    found._make_room()
    assert older.closing and not newer.closing
    found._make_room()
    assert not newer.closing, "the first one is still ending"


@pytest.mark.parametrize("state", [{"turn_open": True}, {"background": True}])
def test_a_process_at_work_never_makes_room(paired, state):
    found = runner(paired)
    live = kept(**state)
    found.lives = {"a": live}
    found._make_room()
    assert not live.closing


def test_a_message_that_waits_for_a_place_asks_for_one(paired, hub, repo):
    known_session(paired, repo)
    hub.offer(command("send"))
    found = runner(paired)
    found.max_runs = 1
    live = kept()
    found.lives = {"other": live}
    found.step(0)
    assert list(found.held.values()) == ["busy"] and live.closing


def test_a_session_open_in_a_terminal_says_so_even_with_no_place_left(
    paired, hub, repo, monkeypatch
):
    known_session(paired, repo)
    monkeypatch.setattr(sr, "open_in_a_terminal", lambda paths, session, own: session == SESSION)
    hub.offer(command("send"))
    found = runner(paired)
    found.max_runs = 1
    live = kept()
    found.lives = {"other": live}
    found.step(0)
    assert list(found.held.values()) == ["open_in_terminal"]
    assert not live.closing, "nothing ends for a message that waits anyway"


def on_stream():
    delivery = sr.Delivery(command("send", message_uuid=MESSAGE), "run-1234-abcd")
    delivery.written_at = time.monotonic()
    live = kept(deliveries=[delivery], lifecycle=False, activity=sr.Activity(), mode="default")
    live.mode_told, live.turn_error, live.resume_at = False, None, None
    live._save_state = lambda: None
    live._report = lambda: None
    return live, delivery


def lifecycle(state):
    return {"type": "command_lifecycle", "command_uuid": MESSAGE, "state": state}


def test_a_turn_that_ends_on_an_error_failed_in_claudes_words():
    live, delivery = on_stream()
    live.on_event(lifecycle("started"))
    live.on_event(
        {
            "type": "result",
            "subtype": "success",
            "is_error": True,
            "terminal_reason": "api_error",
            "result": "Not logged in · Please run /login",
        }
    )
    live.on_event(lifecycle("cancelled"))
    assert delivery.outcome == ("failed", "Claude Code: Not logged in · Please run /login")


def test_a_turn_cut_by_a_newer_message_is_still_done():
    live, delivery = on_stream()
    live.on_event(lifecycle("started"))
    live.on_event(
        {
            "type": "result",
            "subtype": "error_during_execution",
            "is_error": True,
            "terminal_reason": "aborted_tools",
        }
    )
    live.on_event(lifecycle("cancelled"))
    assert delivery.outcome == ("done", "Interrupted by a newer message.")


def test_claude_codes_own_list_says_whether_a_background_task_runs():
    live, _ = on_stream()
    changed = {"type": "system", "subtype": "background_tasks_changed"}
    live.on_event({**changed, "tasks": [{"task_id": "b1"}]})
    assert live.background
    live.on_event({**changed, "tasks": []})
    assert not live.background


def test_another_sessions_worktree_is_neither_listed_nor_touched(paired, work):
    found = rewind.switched(paired, "allow", "--files", "allow")
    assert sr.take_checkpoint(str(work), SESSION, rewind.U2)
    other = Path(work, ".claude/worktrees/lineup-other")
    rewind.git(work, "worktree", "add", "-q", "-b", "other", str(other))
    Path(other, "theirs.txt").write_text("kept\n")
    Path(work, "made.txt").write_text("made since\n")
    data = rewind.ask(found, "preview", message_uuid=rewind.U2)["data"]
    assert [(c["path"], c["action"]) for c in data["changes"]] == [("made.txt", "delete")]
    # The other session commits after the list was shown: this one's list still holds.
    rewind.git(other, "add", "-A")
    rewind.git(
        other, "-c", "user.name=A", "-c", "user.email=a@example.com", "commit", "-q", "-m", "theirs"
    )
    done = rewind.ask(
        found, "rewind", message_uuid=rewind.U2, restore_files=True, digest=data["digest"]
    )
    assert done["result"] == "done" and done["data"]["restored"] == 1
    assert Path(other, "theirs.txt").exists() and not Path(work, "made.txt").exists()
