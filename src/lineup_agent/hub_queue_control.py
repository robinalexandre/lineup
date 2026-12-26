"""Control of a session's queue from the apps (docs/hub-api.md §8.17, feature ``sessions_queue``):
messages waiting for their computer edited, reordered and merged before the runner claims them,
a failed message that pauses its session's queue until Retry or Discard, how a reply was cut
off (for "Continue"), and a request to stop one sub-agent or background task of a running
session (runner 1.16).

This module holds the rules and works on a ``RemoteQueue`` it is handed; the routes are in
hub_queue_routes.py. Nothing here queues a message to run: every write is on a message the user
already sent from a trusted app, and the routes check the same trust and switches as sending.
"""

from __future__ import annotations

import json
import re
import uuid
from datetime import UTC, datetime, timedelta
from typing import Any

from fastapi import Request

from lineup_agent.hub_store import iso

# How long a failed message waits, text and images kept, for Retry or Discard.
PAUSE_KEPT = timedelta(days=7)
# Messages merged into one at most, and the images the result may carry.
MAX_MERGE = 10
MAX_MERGED_IMAGES = 4
CUT_OFFS = ("max_tokens", "max_turns", "interrupted")

# How long the app's request waits for the runner's answer, and how long the runner has to give it.
STOP_WAIT = timedelta(seconds=10)
STOP_ANSWER = timedelta(seconds=45)
STOP_KEPT = timedelta(minutes=10)
STOP_RESULTS = ("stopped", "refused", "failed")
STOP_CODES = ("not_running", "not_found", "unsupported", "refused", "error")
TASK_ID = re.compile(r"[A-Za-z0-9_-]{1,100}")
_STOP_ID = re.compile(r"ts_[0-9a-f]{16}")


class ControlRefused(Exception):
    def __init__(self, status: int, code: str, detail: str, field: str | None = None):
        super().__init__(detail)
        self.status, self.code, self.detail, self.field = status, code, detail, field


def cut_off_of(row: Any) -> str | None:
    """How the reply a command produced was cut short, when it was: the runner says so for a
    reply that hit its output or turn limit, and a turn the user stopped is one too."""
    if row["state"] == "done" and row["cut_off"] in CUT_OFFS:
        return str(row["cut_off"])
    if row["state"] == "canceled" and row["stop_requested"] and row["kind"] in ("send", "start"):
        return "interrupted"
    return None


def fields(db: Any, row: Any) -> dict[str, Any]:
    """What a command's JSON adds for the apps: whether it can still be edited, reordered or
    merged (queued, unclaimed) and its place among those, whether it paused its queue, and how
    its reply ended."""
    kept = row["text"] is not None
    editable = row["state"] == "queued" and row["kind"] == "send" and not row["attempts"] and kept
    paused = bool(row["paused"]) and row["state"] == "failed"
    place = None
    if editable:
        ids = [
            r["id"]
            for r in db.execute(
                "SELECT id FROM remote_commands WHERE session_id = ? AND kind = 'send' "
                "AND state = 'queued' AND attempts = 0 "
                "ORDER BY rank IS NULL, rank, created_at, rowid",
                (row["session_id"],),
            ).fetchall()
        ]
        place = ids.index(row["id"]) + 1 if row["id"] in ids else None
    return {
        "editable": editable,
        "position": place,
        "paused": paused,
        "retryable": paused and kept,
        "cut_off": cut_off_of(row),
        "take_over": row["take_over"],
    }


def forget_paused(db: Any, cutoff: str) -> None:
    """A failed message nobody retried or discarded is scrubbed, its text and images with it."""
    ids = [
        r["id"]
        for r in db.execute(
            "SELECT id FROM remote_commands WHERE paused = 1 AND finished_at < ?", (cutoff,)
        ).fetchall()
    ]
    for command_id in ids:
        _scrub(db, command_id)


def _scrub(db: Any, command_id: str) -> None:
    db.execute("UPDATE remote_commands SET text = NULL, paused = 0 WHERE id = ?", (command_id,))
    db.execute("DELETE FROM remote_attachments WHERE command_id = ?", (command_id,))


def _row(queue: Any, command_id: str) -> Any:
    row = queue._command(command_id)
    if row is None:
        raise ControlRefused(404, "not_found", "No such command.")
    return row


def _editable(row: Any) -> None:
    if row["kind"] != "send":
        raise ControlRefused(409, "not_a_message", "Only a message to a session can change.")
    if row["state"] != "queued":
        raise ControlRefused(409, "not_queued", f"This message is {row['state']}.")
    if row["attempts"]:
        raise ControlRefused(
            409, "claimed", "Its computer already took it: the agent may have it, it can't change."
        )


def edit(queue: Any, command_id: str, text: str) -> dict[str, Any]:
    row = _row(queue, command_id)
    _editable(row)
    # A message of the hub's own stays so once edited; one the user typed is checked again.
    typed = int(bool(row["typed"]) and queue.reads_as_typed(text))
    queue.store.db.execute(
        "UPDATE remote_commands SET text = ?, typed = ? WHERE id = ?", (text, typed, command_id)
    )
    return queue._command_json(queue._command(command_id))


def _waiting(queue: Any, session_id: str) -> list[Any]:
    """The session's messages that can still change, in the order its computer takes them."""
    return queue.store.db.execute(
        "SELECT * FROM remote_commands WHERE session_id = ? AND kind = 'send' "
        "AND state = 'queued' AND attempts = 0 ORDER BY rank IS NULL, rank, created_at, rowid",
        (session_id,),
    ).fetchall()


def reorder(queue: Any, session_id: str, ids: list[str]) -> list[dict[str, Any]]:
    waiting = _waiting(queue, session_id)
    if sorted(r["id"] for r in waiting) != sorted(ids) or len(set(ids)) != len(ids):
        raise ControlRefused(
            409, "changed", "The queue changed meanwhile: read it again and reorder."
        )
    for place, command_id in enumerate(ids, start=1):
        queue.store.db.execute(
            "UPDATE remote_commands SET rank = ? WHERE id = ?", (place, command_id)
        )
    return [queue._command_json(queue._command(i)) for i in ids]


def send_now(queue: Any, command_id: str) -> dict[str, Any]:
    """A waiting message goes first and no longer waits for its session's turn: the session is
    closed in the terminal it is open in, at once. The user confirmed it in the app."""
    row = _row(queue, command_id)
    _editable(row)
    db = queue.store.db
    front = db.execute(
        "SELECT MIN(rank) AS r FROM remote_commands WHERE session_id = ? AND state = 'queued'",
        (row["session_id"],),
    ).fetchone()["r"]
    db.execute(
        "UPDATE remote_commands SET send_now = 1, take_over = 'now', rank = ? WHERE id = ?",
        ((front or 0) - 1, command_id),
    )
    return queue._command_json(queue._command(command_id))


def merge(queue: Any, ids: list[str], limit: int) -> dict[str, Any]:
    """Two or more waiting messages of one session as one, at the place of the first: their
    texts one after another, their images together. Only messages that run the same way."""
    if len(set(ids)) != len(ids) or not 2 <= len(ids) <= MAX_MERGE:
        raise ControlRefused(422, "invalid", f"ids is 2 to {MAX_MERGE} different messages.", "ids")
    rows = {i: _row(queue, i) for i in ids}
    for row in rows.values():
        _editable(row)
    first = next(iter(rows.values()))
    same = ("session_id", "machine", "permission_mode", "model", "effort", "agent", "agent_mode")
    if any(row[k] != first[k] for row in rows.values() for k in same):
        raise ControlRefused(
            409, "mixed", "These messages differ in session, mode, model or effort: not merged."
        )
    ordered = [r for r in _waiting(queue, first["session_id"]) if r["id"] in rows]
    target = ordered[0]
    text = "\n\n".join(str(r["text"]) for r in ordered)
    if len(text) > limit:
        raise ControlRefused(422, "too_long", f"The merged message is over {limit} characters.")
    db = queue.store.db
    kept = db.execute(
        "SELECT COUNT(*) AS n FROM remote_attachments WHERE command_id = ?", (target["id"],)
    ).fetchone()["n"]
    images = import_json_list(target["attachments"])
    moved: list[tuple[str, int, int]] = []
    for row in ordered[1:]:
        count = db.execute(
            "SELECT COUNT(*) AS n FROM remote_attachments WHERE command_id = ?", (row["id"],)
        ).fetchone()["n"]
        moved.append((row["id"], kept, count))
        images += import_json_list(row["attachments"])
        kept += count
    if kept > MAX_MERGED_IMAGES:
        raise ControlRefused(422, "too_many_images", f"At most {MAX_MERGED_IMAGES} images.")
    stamp = iso(queue.now)
    for other, offset, count in moved:
        if count:
            db.execute(
                "UPDATE remote_attachments SET command_id = ?, idx = idx + ? WHERE command_id = ?",
                (target["id"], offset, other),
            )
    db.execute(
        "UPDATE remote_commands SET typed = ?, text = ?, attachments = ?, send_now = ?, "
        "take_over = ? WHERE id = ?",
        (
            int(all(r["typed"] for r in ordered)),
            text,
            json.dumps(images),
            int(any(r["send_now"] for r in ordered)),
            # The merged message closes a terminal only as far as each of them was let to.
            None
            if any(r["take_over"] is None for r in ordered)
            else "now"
            if any(r["take_over"] == "now" for r in ordered)
            else "turn_end",
            target["id"],
        ),
    )
    for row in ordered[1:]:
        queue._finish(row["id"], "canceled", f"Merged into {target['id']}.", stamp)
    return queue._command_json(queue._command(target["id"]))


def import_json_list(raw: Any) -> list[Any]:
    try:
        value = json.loads(raw or "[]")
    except ValueError:
        return []
    return value if isinstance(value, list) else []


def retry(queue: Any, command_id: str, hours: int) -> dict[str, Any]:
    """The failed message that paused its queue goes back to the front, under a new message
    uuid: the user chose to send it again."""
    row = _row(queue, command_id)
    if not row["paused"] or row["state"] != "failed" or row["text"] is None:
        raise ControlRefused(409, "not_paused", "This message is not waiting for Retry.")
    db = queue.store.db
    front = db.execute(
        "SELECT MIN(rank) AS r FROM remote_commands WHERE session_id = ? AND state = 'queued'",
        (row["session_id"],),
    ).fetchone()["r"]
    db.execute(
        "UPDATE remote_commands SET state = 'queued', paused = 0, run_id = NULL, held = NULL, "
        "started_at = NULL, finished_at = NULL, seen_at = NULL, stop_requested = 0, attempts = 0, "
        "detail = NULL, cut_off = NULL, message_uuid = ?, expires_at = ?, rank = ? WHERE id = ?",
        (
            str(uuid.uuid4()),
            iso(queue.now + timedelta(hours=hours)),
            (front or 0) - 1,
            command_id,
        ),
    )
    return queue._command_json(queue._command(command_id))


def discard(queue: Any, command_id: str) -> dict[str, Any]:
    row = _row(queue, command_id)
    if not row["paused"] or row["state"] != "failed":
        raise ControlRefused(409, "not_paused", "This message is not waiting for Retry.")
    _scrub(queue.store.db, command_id)
    return queue._command_json(queue._command(command_id))


def note_cut_off(queue: Any, command_id: str, value: Any) -> None:
    if value not in CUT_OFFS or value == "interrupted":
        return

    def work() -> None:
        queue.store.db.execute(
            "UPDATE remote_commands SET cut_off = ? WHERE id = ? AND state = 'done'",
            (value, command_id),
        )

    queue._locked(work)


# --- Stopping one sub-agent or task ------------------------------------------------------------


def _now() -> datetime:
    return datetime.now(UTC)


class TaskStops:
    """The apps' requests to stop one task of a session, until the runner answers. In memory:
    an answer is read within a minute, and after a restart the app asks again."""

    def __init__(self) -> None:
        self.requests: dict[str, dict[str, Any]] = {}

    def expire(self) -> None:
        now = _now()
        for item in self.requests.values():
            if item["state"] in ("queued", "sent") and item["created"] < now - STOP_ANSWER:
                item.update(state="failed", code="error", detail="Its runner did not answer.")
        for key in [k for k, i in self.requests.items() if i["created"] < now - STOP_KEPT]:
            del self.requests[key]

    def add(self, machine: str, session_id: str, task_id: str) -> dict[str, Any]:
        self.expire()
        for item in self.requests.values():
            same = (item["machine"], item["session_id"], item["task_id"]) == (
                machine,
                session_id,
                task_id,
            )
            if same and item["state"] in ("queued", "sent"):
                return item
        request_id = "ts_" + uuid.uuid4().hex[:16]
        self.requests[request_id] = {
            "id": request_id,
            "machine": machine,
            "session_id": session_id,
            "task_id": task_id,
            "state": "queued",
            "code": None,
            "detail": None,
            "created": _now(),
        }
        return self.requests[request_id]

    def for_runner(self, machine: str) -> list[dict[str, str]]:
        self.expire()
        taken = []
        for item in self.requests.values():
            if item["machine"] == machine and item["state"] == "queued":
                item["state"] = "sent"
                taken.append(
                    {
                        "id": item["id"],
                        "session_id": item["session_id"],
                        "task_id": item["task_id"],
                    }
                )
        return taken

    def answered(self, machine: str, request_id: str, result: str, code: Any, detail: Any) -> None:
        item = self.requests.get(request_id)
        if item is None or item["machine"] != machine or item["state"] not in ("queued", "sent"):
            return
        text = "".join(c for c in detail if c.isprintable()).strip()[:200] if detail else None
        item.update(state=result, code=code if code in STOP_CODES else None, detail=text or None)


def stop_json(item: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": item["id"],
        "session_id": item["session_id"],
        "task_id": item["task_id"],
        "state": item["state"],
        "code": item["code"],
        "detail": item["detail"],
    }


def stops_of(request: Request) -> TaskStops:
    found: TaskStops | None = getattr(request.app.state, "hub_task_stops", None)
    if found is None:
        found = TaskStops()
        request.app.state.hub_task_stops = found
    return found


def valid_stop_id(value: str) -> bool:
    return bool(_STOP_ID.fullmatch(value))
