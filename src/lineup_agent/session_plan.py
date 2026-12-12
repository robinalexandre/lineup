"""Claude's plan in a coding session (docs/sessions.md, "Claude's plan"): its to-do list
(``TodoWrite``) or its tasks (``TaskCreate``, ``TaskUpdate``), read from the tool calls of a
transcript or of a run's stream-json output, as steps that are pending, in progress or done.

The parser is pure: it folds one tool call or one tool result at a time into a plain dict
that can be saved as JSON, and ``plan_view`` gives what is sent. The uploader carries a
byte-for-byte copy of the block below (clients/session_upload/session_upload.py), which the
runner (session_remote.py) uses too; ``scripts/vendor_redaction.py`` copies it and
``tests/test_session_plan.py`` checks both. ``read_plan`` is the hub's check of what a
computer sends.
"""

from __future__ import annotations

import re
from collections.abc import Callable
from typing import Any

# --- shared session plan: begin (scripts/vendor_redaction.py copies this block) ---
PLAN_STATUSES = ("pending", "in_progress", "completed")
PLAN_SOURCES = ("todo", "tasks")
PLAN_TOOLS = ("TodoWrite", "TaskCreate", "TaskUpdate")
MAX_PLAN_STEPS = 50
PLAN_TEXT_LIMIT = 200
# The TaskCreate calls whose result may still give the task's number, at most this many.
_PLAN_CALLS = 200
_PLAN_CREATED = re.compile(r"Task #([A-Za-z0-9_-]{1,40}) created")
_PLAN_ID = re.compile(r"[A-Za-z0-9_-]{1,40}")


def new_plan() -> dict[str, Any]:
    """An empty plan: no source yet, no to-do list, no task."""
    return {"source": None, "todos": [], "tasks": [], "made": 0, "calls": {}}


def _plan_status(value: Any) -> str:
    return value if value in PLAN_STATUSES else "pending"


def _plan_words(value: Any, clean: Callable[[str, int], str]) -> str | None:
    if not isinstance(value, str) or not value.strip():
        return None
    return clean(value, PLAN_TEXT_LIMIT) or None


def plan_tool_use(
    plan: dict[str, Any],
    name: Any,
    tool_input: Any,
    tool_id: Any,
    clean: Callable[[str, int], str],
) -> bool:
    """Folds one tool call into the plan; whether it changed. ``clean`` folds a text to one
    line and redacts it (the caller's own ``clean_line``)."""
    if name not in PLAN_TOOLS or not isinstance(tool_input, dict):
        return False
    calls = plan.setdefault("calls", {})
    if isinstance(tool_id, str) and tool_id in calls:
        return False
    if name == "TodoWrite":
        todos = tool_input.get("todos")
        if not isinstance(todos, list):
            return False
        steps = []
        for todo in todos[:MAX_PLAN_STEPS]:
            text = _plan_words(todo.get("content"), clean) if isinstance(todo, dict) else None
            if text:
                active = _plan_words(todo.get("activeForm"), clean)
                status = _plan_status(todo.get("status"))
                steps.append({"text": text, "active": active, "status": status})
        plan["todos"] = steps
        plan["source"] = "todo"
        return True
    tasks = plan.setdefault("tasks", [])
    if name == "TaskCreate":
        text = _plan_words(tool_input.get("subject"), clean)
        if not text or len(tasks) >= MAX_PLAN_STEPS:
            return False
        plan["made"] = int(plan.get("made") or 0) + 1
        task_id = str(plan["made"])
        active = _plan_words(tool_input.get("activeForm"), clean)
        tasks.append({"id": task_id, "text": text, "active": active, "status": "pending"})
        if isinstance(tool_id, str) and tool_id:
            calls[tool_id] = task_id
            for old in list(calls)[:-_PLAN_CALLS]:
                del calls[old]
        plan["source"] = "tasks"
        return True
    task_id = tool_input.get("taskId")
    task_id = str(task_id) if isinstance(task_id, (str, int)) else ""
    task = next((t for t in tasks if t.get("id") == task_id), None)
    if task is None:
        return False
    status = tool_input.get("status")
    if status == "deleted":
        tasks.remove(task)
    else:
        if status in PLAN_STATUSES:
            task["status"] = status
        text = _plan_words(tool_input.get("subject"), clean)
        if text:
            task["text"] = text
        active = _plan_words(tool_input.get("activeForm"), clean)
        if active:
            task["active"] = active
    plan["source"] = "tasks"
    return True


def plan_tool_result(plan: dict[str, Any], tool_use_id: Any, text: Any, failed: bool) -> bool:
    """Folds a TaskCreate's result: the number Claude Code gave the task ("Task #4 created
    successfully: …"), or the task taken back when the call failed; whether it changed."""
    calls = plan.get("calls")
    if not isinstance(calls, dict) or not isinstance(tool_use_id, str):
        return False
    task_id = calls.pop(tool_use_id, None)
    tasks = plan.get("tasks")
    task = next((t for t in tasks or [] if t.get("id") == task_id), None)
    if task is None:
        return False
    if failed:
        tasks.remove(task)
        return True
    found = _PLAN_CREATED.search(text) if isinstance(text, str) else None
    if found is None or found.group(1) == task_id:
        return False
    task["id"] = found.group(1)
    if found.group(1).isdigit():
        plan["made"] = max(int(plan.get("made") or 0), int(found.group(1)))
    return True


def plan_view(plan: Any) -> dict[str, Any] | None:
    """What is sent of the plan: its source and steps (text, what Claude says while on it,
    status), at most MAX_PLAN_STEPS; None before any to-do list or task."""
    if not isinstance(plan, dict) or plan.get("source") not in PLAN_SOURCES:
        return None
    rows = plan.get("todos") if plan["source"] == "todo" else plan.get("tasks")
    steps = []
    for row in rows if isinstance(rows, list) else []:
        if isinstance(row, dict) and isinstance(row.get("text"), str):
            status = _plan_status(row.get("status"))
            step = {"text": row["text"], "active": row.get("active"), "status": status}
            if isinstance(row.get("id"), str) and _PLAN_ID.fullmatch(row["id"]):
                step["id"] = row["id"]
            steps.append(step)
    return {"source": plan["source"], "steps": steps[:MAX_PLAN_STEPS]}


# --- shared session plan: end ---


def read_plan(
    value: Any, clean: Callable[[str, int], str], line_limit: int = 10**9
) -> dict[str, Any] | None:
    """A plan as a computer sent it (API §8.2 ``plan``, §8.4 activity), checked: a known
    source, at most MAX_PLAN_STEPS steps each with a text, an optional id and a known
    status (else pending), every text cleaned again; ``line`` kept when sane.
    None for anything else, never an error: a plan never stalls an upload."""
    if not isinstance(value, dict) or value.get("source") not in PLAN_SOURCES:
        return None
    steps = value.get("steps")
    if not isinstance(steps, list):
        return None
    found = []
    for step in steps[:MAX_PLAN_STEPS]:
        text = _plan_words(step.get("text"), clean) if isinstance(step, dict) else None
        if not text:
            continue
        shown: dict[str, Any] = {
            "text": text,
            "active": _plan_words(step.get("active"), clean),
            "status": _plan_status(step.get("status")),
        }
        if isinstance(step.get("id"), str) and _PLAN_ID.fullmatch(step["id"]):
            shown["id"] = step["id"]
        found.append(shown)
    plan: dict[str, Any] = {"source": value["source"], "steps": found}
    line = value.get("line")
    if isinstance(line, int) and not isinstance(line, bool) and 0 < line <= line_limit:
        plan["line"] = line
    return plan


def plan_counts(plan: dict[str, Any] | None) -> dict[str, int] | None:
    """How many steps are done, in progress and in all."""
    if plan is None:
        return None
    steps = plan.get("steps") or []
    return {
        "done": sum(1 for s in steps if s.get("status") == "completed"),
        "in_progress": sum(1 for s in steps if s.get("status") == "in_progress"),
        "total": len(steps),
    }
