"""The routes of a session's queue control (docs/hub-api.md §8.17): edit, reorder, merge, Retry
and Discard of messages waiting for their computer, and Stop of one sub-agent or task.

Every write but Discard (which only drops what the user sent) takes the bar sending takes: a
trusted app, the hub's switch for the computer on, its runner paired, its own switch on.
Editing never relaxes it.
"""

from __future__ import annotations

import asyncio
from typing import Any

from fastapi import APIRouter, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import hub_queue_control as control
from lineup_agent.hub import ROUTE, HubError, invalid, not_found, read_json, respond
from lineup_agent.hub_sessions_remote import (
    _COMMAND_ID,
    _SESSION,
    MAX_TEXT,
    QUEUE_HOURS,
    AppDevice,
    Refused,
    RunnerDevice,
    _hours,
    _runner_machine,
    _runners,
    _text,
    agents_of,
    check_trusted,
    remote_queue,
)

router = APIRouter(prefix=ROUTE, include_in_schema=False)


async def _run(request: Request, work: Any) -> Any:
    """``work(queue)`` under the queue's lock, its refusals as the app's errors."""
    queue = remote_queue(request)
    try:
        return await run_in_threadpool(queue._locked, lambda: work(queue))
    except (Refused, control.ControlRefused) as refused:
        raise HubError(refused.status, refused.code, refused.detail, field=refused.field) from None


def _ready(queue: Any, request: Request, machine: str) -> None:
    queue._ready(machine, _runners(request))


def _command_id(value: str) -> str:
    if not _COMMAND_ID.fullmatch(value):
        raise not_found("No such command.")
    return value


def _ids(body: dict[str, Any]) -> list[str]:
    value = body.get("ids")
    if not isinstance(value, list) or not all(
        isinstance(i, str) and _COMMAND_ID.fullmatch(i) for i in value
    ):
        raise invalid("ids", "ids is a list of messages' ids.")
    return value


@router.post("/sessions/remote/commands/{command_id}/edit")
async def edit_message(command_id: str, request: Request, device: AppDevice) -> Response:
    """The text of a message its computer has not taken yet."""
    check_trusted(request, device)
    _command_id(command_id)
    text = _text(await read_json(request))

    def work(queue: Any) -> dict[str, Any]:
        row = control._row(queue, command_id)
        _ready(queue, request, row["machine"])
        return control.edit(queue, command_id, text)

    return respond(request, {"command": await _run(request, work)})


@router.post("/sessions/remote/commands/{command_id}/send-now")
async def send_message_now(command_id: str, request: Request, device: AppDevice) -> Response:
    """A waiting message sent now, its session closed in the terminal it is open in."""
    check_trusted(request, device)
    _command_id(command_id)
    if (await read_json(request)).get("confirmed") is not True:
        raise invalid("confirmed", "confirmed is true: the session closes in its terminal.")

    def work(queue: Any) -> dict[str, Any]:
        row = control._row(queue, command_id)
        if not _supports(_ready_row(queue, request, row["machine"]), row["agent"], "take_over"):
            raise Refused(
                409, "unsupported", "This computer's runner cannot close a session in a terminal."
            )
        return control.send_now(queue, command_id)

    return respond(request, {"command": await _run(request, work)})


@router.post("/sessions/remote/reorder")
async def reorder_messages(request: Request, device: AppDevice) -> Response:
    """The order its computer takes a session's waiting messages in: all of them, first first."""
    check_trusted(request, device)
    body = await read_json(request)
    session_id = body.get("session_id")
    if not isinstance(session_id, str) or not _SESSION.fullmatch(session_id):
        raise invalid("session_id", "session_id is the session's id, a UUID.")
    ids = _ids(body)

    def work(queue: Any) -> list[dict[str, Any]]:
        waiting = control._waiting(queue, session_id)
        if waiting:
            _ready(queue, request, waiting[0]["machine"])
        return control.reorder(queue, session_id, ids)

    return respond(request, {"commands": await _run(request, work)})


@router.post("/sessions/remote/merge")
async def merge_messages(request: Request, device: AppDevice) -> Response:
    """Several waiting messages of one session as one, at the place of the first."""
    check_trusted(request, device)
    ids = _ids(await read_json(request))

    def work(queue: Any) -> dict[str, Any]:
        row = control._row(queue, ids[0]) if ids else None
        if row is not None:
            _ready(queue, request, row["machine"])
        return control.merge(queue, ids, MAX_TEXT)

    return respond(request, {"command": await _run(request, work)})


@router.post("/sessions/remote/commands/{command_id}/retry")
async def retry_message(command_id: str, request: Request, device: AppDevice) -> Response:
    """The failed message that paused its session's queue, sent again from the front."""
    check_trusted(request, device)
    _command_id(command_id)
    body = await read_json(request)
    hours = _hours(body) if body else QUEUE_HOURS

    def work(queue: Any) -> dict[str, Any]:
        row = control._row(queue, command_id)
        _ready(queue, request, row["machine"])
        return control.retry(queue, command_id, hours)

    return respond(request, {"command": await _run(request, work)})


@router.post("/sessions/remote/commands/{command_id}/discard")
async def discard_message(command_id: str, request: Request, device: AppDevice) -> Response:
    """The failed message dropped, which lets the queue behind it go on: it resumes the
    queue, so it takes the trust Retry takes."""
    check_trusted(request, device)
    _command_id(command_id)
    found = await _run(request, lambda queue: control.discard(queue, command_id))
    return respond(request, {"command": found})


# --- Stopping one sub-agent or task ------------------------------------------------------------


@router.post("/sessions/remote/stop-task")
async def stop_task(request: Request, device: AppDevice) -> Response:
    """Asks the runner to stop one sub-agent or background task of a running session, through
    its agent's own control protocol. Answers when the runner did, or ``202`` still waiting."""
    check_trusted(request, device)
    body = await read_json(request)
    session_id, task_id = body.get("session_id"), body.get("task_id")
    if not isinstance(session_id, str) or not _SESSION.fullmatch(session_id):
        raise invalid("session_id", "session_id is the session's id, a UUID.")
    if not isinstance(task_id, str) or not control.TASK_ID.fullmatch(task_id):
        raise invalid("task_id", "task_id is the sub-agent's or task's id.")

    def work(queue: Any) -> str:
        db = queue.store.db
        session = db.execute(
            "SELECT machine, agent FROM sessions WHERE id = ?", (session_id,)
        ).fetchone()
        if session is None:
            raise Refused(404, "not_found", "No such session.")
        machine = session["machine"]
        row = _ready_row(queue, request, machine)
        if not _supports(row, session["agent"], "stop_task"):
            raise Refused(
                409, "unsupported", "This computer's runner or agent cannot stop a single task."
            )
        running = db.execute(
            "SELECT 1 FROM remote_commands WHERE session_id = ? AND state = 'running' "
            "AND kind IN ('send', 'start') LIMIT 1",
            (session_id,),
        ).fetchone()
        if running is None:
            raise Refused(409, "not_running", "Nothing runs in this session: nothing to stop.")
        return str(machine)

    machine = await _run(request, work)
    stops = control.stops_of(request)
    item = stops.add(machine, session_id, task_id)
    for _ in range(int(control.STOP_WAIT.total_seconds() * 4)):
        if item["state"] not in ("queued", "sent"):
            break
        stops.expire()
        await asyncio.sleep(0.25)
        if await request.is_disconnected():
            break
    done = item["state"] not in ("queued", "sent")
    return respond(request, {"stop": control.stop_json(item)}, 200 if done else 202)


def _ready_row(queue: Any, request: Request, machine: str) -> Any:
    return queue._ready(machine, _runners(request))


def _supports(machine_row: Any, agent: str | None, what: str) -> bool:
    found = next((a for a in agents_of(machine_row) if a.get("id") == (agent or "claude")), {})
    return bool((found.get("supports") or {}).get(what))


@router.get("/sessions/remote/stop-task/{request_id}")
async def get_stop(request_id: str, request: Request, _: AppDevice) -> Response:
    item = control.stops_of(request).requests.get(request_id)
    if item is None or not control.valid_stop_id(request_id):
        raise not_found("No such request.")
    return respond(request, {"stop": control.stop_json(item)})


@router.post("/sessions/remote/runner/task-stops/{request_id}")
async def runner_stop_answer(request_id: str, request: Request, device: RunnerDevice) -> Response:
    """The runner's answer: ``stopped``, ``refused`` (its agent said no) or ``failed``."""
    body = await read_json(request)
    machine = _runner_machine(body, device)
    if not control.valid_stop_id(request_id):
        raise not_found("No such request.")
    result = body.get("result")
    if result not in control.STOP_RESULTS:
        raise invalid("result", f"result is one of {control.STOP_RESULTS}.")
    control.stops_of(request).answered(
        machine, request_id, result, body.get("code"), body.get("detail")
    )
    return respond(request, {"kept": True})
