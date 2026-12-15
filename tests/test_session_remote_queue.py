"""What the runner adds for a session's queue control (clients/session_upload/session_remote.py,
docs/hub-api.md §8.15): a reply cut off told with its end, and one sub-agent or task stopped
through the agent's own control request."""

from __future__ import annotations

import json
import threading
import time

import test_session_remote as base
from test_session_remote import runner, sr

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo


class Stdin:
    def __init__(self) -> None:
        self.lines: list[dict] = []

    def write(self, data: bytes) -> None:
        self.lines.append(json.loads(data))

    def flush(self) -> None:
        pass


class Process:
    def __init__(self) -> None:
        self.stdin = Stdin()

    def poll(self):
        return None


def live_with_process():
    live = sr.Live.__new__(sr.Live)
    live.lock = threading.Lock()
    live.process = Process()
    live.closing = False
    live.stop_seq = 0
    live.stop_waits = {}
    return live


def answer_when_asked(live, event):
    """Claude Code's answer, sent once the request is on its stdin."""
    for _ in range(100):
        if live.process.stdin.lines:
            request_id = live.process.stdin.lines[-1]["request_id"]
            live.on_event(event(request_id))
            return
        time.sleep(0.02)


def test_the_request_is_the_agents_own_stop_task():
    line = json.loads(sr.stop_task_line("lineup-stop-1", "a1b2c3"))
    assert line == {
        "type": "control_request",
        "request_id": "lineup-stop-1",
        "request": {"subtype": "stop_task", "task_id": "a1b2c3"},
    }


def test_only_the_answers_to_its_own_requests_count():
    ok = {
        "type": "control_response",
        "response": {"subtype": "success", "request_id": "lineup-stop-2"},
    }
    assert sr.stop_task_answer(ok) == ("lineup-stop-2", True, None)
    refused = {
        "type": "control_response",
        "response": {"subtype": "error", "request_id": "lineup-stop-3", "error": "Task not found"},
    }
    assert sr.stop_task_answer(refused) == ("lineup-stop-3", False, "Task not found")
    other = {"type": "control_response", "response": {"subtype": "success", "request_id": "x"}}
    assert sr.stop_task_answer(other) is None
    assert sr.stop_task_answer({"type": "assistant"}) is None
    assert sr.stop_task_outcome(False, "Task not found")["code"] == "not_found"
    assert sr.stop_task_outcome(False, "nope")["code"] == "refused"
    assert sr.stop_task_outcome(True, None) == {"result": "stopped"}


def test_a_task_is_stopped_once_claude_code_says_so():
    live = live_with_process()
    ok = lambda request_id: {  # noqa: E731
        "type": "control_response",
        "response": {"subtype": "success", "request_id": request_id},
    }
    helper = threading.Thread(target=answer_when_asked, args=(live, ok))
    helper.start()
    assert live.stop_task("a1b2c3") == {"result": "stopped"}
    helper.join()
    assert live.stop_waits == {}
    assert live.process.stdin.lines[0]["request"] == {"subtype": "stop_task", "task_id": "a1b2c3"}


def test_a_task_claude_code_refuses_is_told_with_its_reason():
    live = live_with_process()
    no = lambda request_id: {  # noqa: E731
        "type": "control_response",
        "response": {"subtype": "error", "request_id": request_id, "error": "Task not found"},
    }
    helper = threading.Thread(target=answer_when_asked, args=(live, no))
    helper.start()
    found = live.stop_task("zzz")
    helper.join()
    assert found["result"] == "refused" and found["code"] == "not_found"


def test_no_answer_in_time_is_a_failure_not_a_hang(monkeypatch):
    monkeypatch.setattr(sr, "STOP_TASK_SECONDS", 0.05)
    found = live_with_process().stop_task("a1")
    assert found["result"] == "failed"


def test_a_closed_process_stops_nothing():
    live = live_with_process()
    live.closing = True
    assert live.stop_task("a1") == {"result": "refused", "code": "not_running"}


def test_a_session_this_runner_does_not_run_is_refused(paired):
    found = runner(paired)
    request = {"id": "ts_0123456789abcdef", "session_id": "nope", "task_id": "a1"}
    assert sr.answer_task_stop(found, request) == {"result": "refused", "code": "not_running"}
    bad = {"id": "ts_0123456789abcdef", "session_id": "nope", "task_id": "a1; rm -rf /"}
    assert sr.answer_task_stop(found, bad)["result"] == "failed"


def test_the_runner_says_it_can_stop_a_task(paired):
    agents = {a["id"]: a for a in runner(paired).agents()}
    assert agents["claude"]["supports"]["stop_task"] is True
    assert agents["codex"]["supports"]["stop_task"] is False


def message(reason):
    return {"type": "assistant", "message": {"role": "assistant", "stop_reason": reason}}


def test_a_reply_that_hit_the_output_limit_is_cut_off():
    assert sr.cut_off_after(message("max_tokens"), None) == "max_tokens"
    assert sr.cut_off_after(message("end_turn"), None) is None
    assert sr.cut_off_after({"type": "result", "subtype": "error_max_turns"}, None) == "max_turns"
    assert sr.cut_off_after({"type": "result", "subtype": "success"}, None) is None


def test_claude_going_on_by_itself_clears_the_cut():
    cut = sr.cut_off_after(message("max_tokens"), None)
    assert sr.cut_off_after(message("end_turn"), cut) is None
    assert sr.cut_off_after(message("tool_use"), cut) is None
    assert sr.cut_off_after({"type": "user"}, cut) == "max_tokens"


def test_the_version_is_the_one_the_hub_expects():
    from lineup_agent.hub_computers import EXPECTED_RUNNER

    assert sr.VERSION == EXPECTED_RUNNER
