"""Claude's plan in a session (src/lineup_agent/session_plan.py, docs/sessions.md): the pure
parser, the uploader and the runner that carry it, and the hub that keeps and serves it."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import pytest

from lineup_agent import session_plan
from lineup_agent.session_plan import (
    new_plan,
    plan_tool_result,
    plan_tool_use,
    plan_view,
    read_plan,
)
from scripts import vendor_redaction
from tests.test_hub_sessions_remote import (  # noqa: F401
    BASE,
    SID,
    a_session,
    activity,
    app_token,
    bearer,
    claim,
    client,
    code_of,
    env,
    event,
    get,
    pair,
    poll,
    ready,
    runner,
    send,
    uploader,
)
from tests.test_session_remote import sr

su = sr.su
ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "tests" / "fixtures" / "session_plan"


def keep(text: str, limit: int) -> str:
    return " ".join(text.split())[:limit]


def use(plan, name, tool_input, tool_id=None) -> bool:
    return plan_tool_use(plan, name, tool_input, tool_id, keep)


def steps(plan) -> list[tuple[str | None, str, str]]:
    view = plan_view(plan)
    assert view is not None
    return [(s.get("id"), s["text"], s["status"]) for s in view["steps"]]


# --- One parser, two copies --------------------------------------------------------------------


def test_the_uploader_carries_the_parser_byte_for_byte():
    begin, end = vendor_redaction.PLAN_BEGIN, vendor_redaction.PLAN_END
    source = Path(session_plan.__file__)
    block = vendor_redaction.shared(source.read_text(encoding="utf-8"), source, begin, end)
    assert "def plan_tool_use" in block
    copy = vendor_redaction.UPLOADER
    assert vendor_redaction.shared(copy.read_text(encoding="utf-8"), copy, begin, end) == block
    assert vendor_redaction.main(["--check"]) == 0


# --- The parser -----------------------------------------------------------------------------------


def test_no_plan_before_a_to_do_list_or_a_task():
    plan = new_plan()
    assert plan_view(plan) is None
    assert not use(plan, "Bash", {"command": "ls"})
    assert not use(plan, "TodoWrite", "not a dict")
    assert plan_view(None) is None and plan_view({"source": "other"}) is None


def test_a_to_do_list_is_replaced_whole_each_time():
    plan = new_plan()
    todos = [
        {"content": "Read  the\ncode", "status": "in_progress", "activeForm": "Reading the code"},
        {"content": "Fix it", "status": "pending", "activeForm": "Fixing it"},
        {"content": "", "status": "pending"},
        {"content": "Odd", "status": "blocked"},
        "not a todo",
    ]
    assert use(plan, "TodoWrite", {"todos": todos})
    assert steps(plan) == [
        (None, "Read the code", "in_progress"),
        (None, "Fix it", "pending"),
        (None, "Odd", "pending"),
    ]
    assert plan_view(plan)["steps"][0]["active"] == "Reading the code"
    use(plan, "TodoWrite", {"todos": [{"content": "Fix it", "status": "completed"}]})
    assert steps(plan) == [(None, "Fix it", "completed")]
    use(plan, "TodoWrite", {"todos": []})
    assert plan_view(plan) == {"source": "todo", "steps": []}


def test_tasks_are_created_updated_and_deleted():
    plan = new_plan()
    assert use(plan, "TaskCreate", {"subject": "Merge", "activeForm": "Merging"}, "t1")
    assert use(plan, "TaskCreate", {"subject": "Review"}, "t2")
    assert not use(plan, "TaskCreate", {"subject": "Review"}, "t2"), "the same call once"
    assert not use(plan, "TaskCreate", {"description": "no subject"}, "t3")
    assert use(plan, "TaskUpdate", {"taskId": "1", "status": "in_progress"})
    assert use(plan, "TaskUpdate", {"taskId": 2, "subject": "Review the PR", "status": "x"})
    assert not use(plan, "TaskUpdate", {"taskId": "9", "status": "completed"})
    assert steps(plan) == [("1", "Merge", "in_progress"), ("2", "Review the PR", "pending")]
    use(plan, "TaskUpdate", {"taskId": "1", "status": "completed"})
    use(plan, "TaskUpdate", {"taskId": "2", "status": "deleted"})
    assert steps(plan) == [("1", "Merge", "completed")]


def test_a_task_takes_the_number_claude_code_gave_it():
    plan = new_plan()
    use(plan, "TaskCreate", {"subject": "Carry on"}, "t1")
    # The session continues a task list that already holds three tasks.
    assert plan_tool_result(plan, "t1", "Task #4 created successfully: Carry on", False)
    assert not plan_tool_result(plan, "t1", "Task #4 created successfully: Carry on", False)
    use(plan, "TaskUpdate", {"taskId": "4", "status": "in_progress"})
    use(plan, "TaskCreate", {"subject": "Then this"}, "t2")
    assert steps(plan) == [("4", "Carry on", "in_progress"), ("5", "Then this", "pending")]


def test_a_task_whose_creation_failed_is_taken_back():
    plan = new_plan()
    use(plan, "TaskCreate", {"subject": "Doomed"}, "t1")
    assert plan_tool_result(plan, "t1", "Error: no task list", True)
    assert steps(plan) == []
    assert not plan_tool_result(plan, "unknown", "Task #1 created", False)


def test_the_latest_source_wins():
    plan = new_plan()
    use(plan, "TaskCreate", {"subject": "A task"}, "t1")
    use(plan, "TodoWrite", {"todos": [{"content": "A todo", "status": "pending"}]})
    assert plan_view(plan)["source"] == "todo"
    use(plan, "TaskUpdate", {"taskId": "1", "status": "completed"})
    assert plan_view(plan)["source"] == "tasks"


def test_a_plan_is_bounded():
    plan = new_plan()
    todos = [{"content": "x" * 500, "status": "pending"}] * 80
    use(plan, "TodoWrite", {"todos": todos})
    view = plan_view(plan)
    assert len(view["steps"]) == session_plan.MAX_PLAN_STEPS
    assert len(view["steps"][0]["text"]) == session_plan.PLAN_TEXT_LIMIT
    for n in range(60):
        use(plan, "TaskCreate", {"subject": f"t{n}"}, f"c{n}")
    assert len(plan["tasks"]) == session_plan.MAX_PLAN_STEPS


def test_the_hub_reads_only_a_sane_plan():
    good = {"source": "tasks", "steps": [{"id": "1", "text": "a", "status": "done"}], "line": 7}
    assert read_plan(good, keep) == {
        "source": "tasks",
        "steps": [{"text": "a", "active": None, "status": "pending", "id": "1"}],
        "line": 7,
    }
    for bad in (None, [], {"source": "x", "steps": []}, {"source": "todo", "steps": "x"}):
        assert read_plan(bad, keep) is None
    odd = {"source": "todo", "steps": [{"text": ""}, 5, {"text": "b", "id": "../x"}], "line": -1}
    assert read_plan(odd, keep) == {
        "source": "todo",
        "steps": [{"text": "b", "active": None, "status": "pending"}],
    }


# --- Real-shaped transcripts, through the uploader and the hub ------------------------------------

TODO_FINAL = [
    (None, "Read the reports page", "completed"),
    (None, "Write the CSV export", "completed"),
    (None, "Run the tests", "in_progress"),
]
TASKS_FINAL = [
    ("1", "Merge the export PR when green", "completed"),
    ("3", "Tidy the project board and the milestones", "in_progress"),
]


def uploaded(name: str, upto: int | None = None) -> dict[str, Any]:
    """The ingest body the uploader sends for a fixture's first ``upto`` lines."""
    path = FIXTURES / name
    lines = path.read_bytes().splitlines()[:upto]
    ctx: dict[str, Any] = su.new_context()
    meta: dict[str, Any] = {}
    messages = []
    for number, raw in enumerate(lines, 1):
        message = su.convert(su.parse(raw), number, ctx, meta)
        if message:
            messages.append(message)
    session_id = json.loads(lines[0])["sessionId"]
    source = su.Source(path, f"x/{name}", session_id, "main")
    return {
        "machine": "mac",
        "session": su.session_payload(source, meta),
        "from_line": 0,
        "to_line": len(lines),
        "messages": messages,
    }


def sent_steps(body: dict[str, Any]) -> list[tuple[str | None, str, str]]:
    return [(s.get("id"), s["text"], s["status"]) for s in body["session"]["plan"]["steps"]]


@pytest.mark.parametrize(
    ("name", "final"), [("todo-write.jsonl", TODO_FINAL), ("tasks.jsonl", TASKS_FINAL)]
)
def test_the_uploader_sends_the_plan_as_it_stands(name, final):
    assert sent_steps(uploaded(name)) == final
    assert "plan" not in uploaded(name, 1)["session"], "no plan before the first call"


def test_the_steps_tick_as_claude_works():
    early = uploaded("todo-write.jsonl", 3)["session"]["plan"]
    assert [s["status"] for s in early["steps"]] == ["in_progress", "pending", "pending"]
    assert early["line"] == 2
    tasks = uploaded("tasks.jsonl", 7)["session"]["plan"]
    assert [(s["id"], s["status"]) for s in tasks["steps"]] == [
        ("1", "in_progress"),
        ("2", "pending"),
        ("3", "pending"),
    ]


def test_a_sub_agent_s_plan_is_not_the_session_s():
    meta: dict[str, Any] = {}
    raw = (FIXTURES / "todo-write.jsonl").read_bytes().splitlines()[1]
    su.convert(su.parse(raw), 2, su.new_context(), meta, sidechain=True)
    assert "plan" not in meta


def test_a_resumed_session_s_plan_is_read_from_its_transcript(tmp_path):
    folder = tmp_path / "-Users-sam-dev-widgets"
    folder.mkdir()
    session_id = "7c1d2e3f-0102-4000-8000-00000000b002"
    (folder / f"{session_id}.jsonl").write_bytes((FIXTURES / "tasks.jsonl").read_bytes())
    assert steps(su.transcript_plan(tmp_path, session_id)) == TASKS_FINAL
    assert plan_view(su.transcript_plan(tmp_path, "not-a-session")) is None


def test_the_hub_keeps_the_latest_plan_and_shows_it(client, app_token, uploader):  # noqa: F811
    early = uploaded("tasks.jsonl", 7)
    answer = client.post(f"{BASE}/sessions/ingest", json=early, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text
    session_id = early["session"]["id"]
    plan = get(client, app_token, f"/sessions/{session_id}")["plan"]
    assert (plan["source"], plan["done"], plan["in_progress"], plan["total"]) == ("tasks", 0, 1, 3)
    assert plan["live"] is False
    whole = uploaded("tasks.jsonl")
    whole["from_line"] = 7
    whole["messages"] = [m for m in whole["messages"] if m["line"] > 7]
    client.post(f"{BASE}/sessions/ingest", json=whole, headers=bearer(uploader))
    plan = get(client, app_token, f"/sessions/{session_id}")["plan"]
    shown = [(s["id"], s["text"], s["status"]) for s in plan["steps"]]
    assert shown == TASKS_FINAL and (plan["done"], plan["total"]) == (1, 2)
    # A batch sent again after a gap carries the older plan: it does not replace the newer.
    early["from_line"] = 0
    client.post(f"{BASE}/sessions/ingest", json=early, headers=bearer(uploader))
    plan = get(client, app_token, f"/sessions/{session_id}")["plan"]
    assert [s["status"] for s in plan["steps"]] == ["completed", "in_progress"]


def test_a_session_without_a_plan_says_null_and_a_reset_drops_it(client, app_token, uploader):  # noqa: F811
    body = uploaded("todo-write.jsonl")
    session_id = body["session"]["id"]
    plain = uploaded("todo-write.jsonl", 1)
    client.post(f"{BASE}/sessions/ingest", json=plain, headers=bearer(uploader))
    assert get(client, app_token, f"/sessions/{session_id}")["plan"] is None
    body["from_line"] = 1
    body["messages"] = [m for m in body["messages"] if m["line"] > 1]
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text
    assert get(client, app_token, f"/sessions/{session_id}")["plan"]["total"] == 3
    plain["reset"] = True
    answer = client.post(f"{BASE}/sessions/ingest", json=plain, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text
    assert get(client, app_token, f"/sessions/{session_id}")["plan"] is None


def test_the_hub_lists_the_feature(client, app_token):  # noqa: F811
    assert "sessions_plan" in get(client, app_token, "/about")["features"]


# --- Live, from a run's activity ------------------------------------------------------------------


def plan_event(event_type: str, block: dict[str, Any]) -> dict[str, Any]:
    role = "assistant" if event_type == "assistant" else "user"
    return {"type": event_type, "message": {"id": "msg_1", "role": role, "content": [block]}}


def test_the_runner_sends_a_changed_plan_when_the_hub_takes_it():
    activity = sr.Activity(clock=lambda: 10.0)
    todo = {"content": "Run the tests", "status": "in_progress", "activeForm": "Running the tests"}
    call = {"type": "tool_use", "id": "t1", "name": "TodoWrite", "input": {"todos": [todo]}}
    activity.add("rc_1", plan_event("assistant", call))
    assert all(item["kind"] != "plan" for item in activity.take()["rc_1"]), "an older hub"
    activity.add("rc_1", plan_event("assistant", {**call, "id": "t2"}))
    items = activity.take(force=True, plans=True)["rc_1"]
    plans = [item for item in items if item["kind"] == "plan"]
    assert plans == [
        {
            "kind": "plan",
            "plan": {
                "source": "todo",
                "steps": [
                    {
                        "text": "Run the tests",
                        "active": "Running the tests",
                        "status": "in_progress",
                    }
                ],
            },
        }
    ]
    assert activity.take(force=True, plans=True) == {}, "an unchanged plan is not sent again"


def test_the_runner_numbers_tasks_from_their_results():
    activity = sr.Activity(clock=lambda: 10.0)
    create = {"type": "tool_use", "id": "t1", "name": "TaskCreate", "input": {"subject": "Ship"}}
    activity.add("rc_1", plan_event("assistant", create))
    result = {
        "type": "tool_result",
        "tool_use_id": "t1",
        "content": "Task #7 created successfully: Ship",
    }
    activity.add("rc_1", plan_event("user", result))
    update = {
        "type": "tool_use",
        "id": "t2",
        "name": "TaskUpdate",
        "input": {"taskId": "7", "status": "completed"},
    }
    activity.add("rc_1", plan_event("assistant", update))
    (item,) = [i for i in activity.take(force=True, plans=True)["rc_1"] if i["kind"] == "plan"]
    assert item["plan"]["steps"] == [
        {"id": "7", "text": "Ship", "active": None, "status": "completed"}
    ]


def test_the_hub_tells_runners_it_takes_plans(client, app_token, runner):  # noqa: F811
    assert "plan" in poll(client, runner)["activity_kinds"]


def test_a_run_s_plan_is_live_on_the_session(client, app_token, uploader, runner):  # noqa: F811
    a_session(client, uploader)
    ready(client, app_token, runner)
    command = send(client, app_token).json()["command"]
    claim(client, runner, command["id"])
    plan = {
        "source": "todo",
        "steps": [
            {"text": "Read the code", "active": "Reading", "status": "completed"},
            {"text": "Fix ghp_" + "a1B2" * 9, "active": None, "status": "in_progress"},
        ],
    }
    told = event(client, runner, command["id"], "activity", items=[{"kind": "plan", "plan": plan}])
    assert told.status_code == 200, told.text
    newer = {**plan, "steps": [{**s, "status": "completed"} for s in plan["steps"]]}
    event(client, runner, command["id"], "activity", items=[{"kind": "plan", "plan": newer}])
    items = activity(client, app_token).json()["items"]
    (item,) = [i for i in items if i["kind"] == "plan"]
    assert item["text"] is None and item["plan"]["done"] == 2, "the latest plan only"
    assert "ghp_" not in json.dumps(item), "redacted on the hub"
    shown = get(client, app_token, f"/sessions/{SID}")["plan"]
    assert (
        shown["live"] is True and shown["done"] == 2 and shown["steps"][1]["text"] == "Fix [secret]"
    )
    bad = event(client, runner, command["id"], "activity", items=[{"kind": "plan", "plan": {}}])
    assert code_of(bad, 422) == "invalid"
