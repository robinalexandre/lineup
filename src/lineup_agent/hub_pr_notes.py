"""Review notes pinned on a GitHub pull request's diff (docs/hub-api.md §7.6, feature
``dev_pr_notes``): the user's own notes on lines or ranges of the files that
``GET /dev/prs/{id}/files`` shows (hub_pr_files.py), kept per PR in ``HUB_DIR/pr-notes.json``,
so every device sees them. The unresolved ones go to the PR's session as one message
(hub_session_drafts.py, topic ``notes``), only on the user's tap.

A note keeps the lines it was written on, as they were at the head commit the user read. At
a later head it is found again by those lines on the same side of the same file (renamed or
not), the place nearest its last one; lines no longer in the diff make it ``outdated``,
shown with the code it was written on.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import uuid
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

from fastapi import APIRouter, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import hub_dev, hub_pr_files, hub_prs
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    idempotent,
    invalid,
    no_content,
    not_found,
    read_json,
    respond,
)
from lineup_agent.hub_store import iso

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

NOTES_FILE = "pr-notes.json"
SIDES = ("RIGHT", "LEFT")
TEXT_CHARS = 2000
# A note covers at most this many lines, all kept to find them again after a push.
RANGE_LINES = 40
PER_PR = 100
MAX_PRS = 200
# A PR's notes untouched this long are dropped.
KEPT = timedelta(days=90)
MARKS = {"RIGHT": "+", "LEFT": "-"}


def _now() -> datetime:
    return datetime.now(UTC)


def side_lines(file: dict[str, Any], side: str) -> list[tuple[int, str]]:
    """The lines of one side of a file's diff, in order: each with its number on that side
    and its text with its mark (`` ``, ``+`` or ``-``)."""
    out: list[tuple[int, str]] = []
    for hunk in file.get("hunks") or []:
        old, new = hunk["old_start"], hunk["new_start"]
        for line in hunk["lines"]:
            mark = line[:1]
            if mark == "+":
                if side == "RIGHT":
                    out.append((new, line))
                new += 1
            elif mark == "-":
                if side == "LEFT":
                    out.append((old, line))
                old += 1
            elif mark == " ":
                out.append((new if side == "RIGHT" else old, line))
                old += 1
                new += 1
    return out


def lines_at(file: dict[str, Any], side: str, start: int, end: int) -> list[str] | None:
    """The lines ``start`` to ``end`` of one side, when the diff shows each of them in a row."""
    shown = side_lines(file, side)
    for i, (number, _) in enumerate(shown):
        if number != start:
            continue
        run = shown[i : i + end - start + 1]
        if len(run) == end - start + 1 and all(n == start + k for k, (n, _) in enumerate(run)):
            return [text for _, text in run]
        return None
    return None


def file_for(files: list[dict[str, Any]], path: str) -> dict[str, Any] | None:
    """The file at ``path``, or the one renamed from it."""
    found = next((f for f in files if f["path"] == path), None)
    return found or next((f for f in files if f.get("previous_path") == path), None)


def anchor(
    code: list[str], side: str, near: int, file: dict[str, Any] | None
) -> tuple[int, int] | None:
    """Where the lines ``code`` sit now on ``side`` of ``file``, nearest line ``near``; their
    text is compared without the mark, so a line added then and kept since still matches."""
    if file is None or not code:
        return None
    shown = side_lines(file, side)
    wanted = [line[1:] for line in code]
    best: tuple[int, int] | None = None
    for i in range(len(shown) - len(wanted) + 1):
        start = shown[i][0]
        run = shown[i : i + len(wanted)]
        if all(n == start + k and t[1:] == wanted[k] for k, (n, t) in enumerate(run)):
            if best is None or abs(start - near) < abs(best[0] - near):
                best = (start, start + len(wanted) - 1)
    return best


def shown(note: dict[str, Any]) -> dict[str, Any]:
    """A note as the apps read it."""
    place = note.get("anchor") or {}
    return {
        "id": note["id"],
        "path": place.get("path") or note["path"],
        "side": note["side"],
        "start_line": place.get("start_line", note["start_line"]),
        "end_line": place.get("end_line", note["end_line"]),
        "text": note["text"],
        "code": note["code"],
        "head": note["head"],
        "written_path": note["path"],
        "written_start_line": note["start_line"],
        "outdated": bool(place.get("outdated", False)),
        "resolved": note.get("resolved_at") is not None,
        "resolved_at": note.get("resolved_at"),
        "sent_at": note.get("sent_at"),
        "sent_count": note.get("sent_count", 0),
        "created_at": note["created_at"],
        "updated_at": note["updated_at"],
    }


@dataclass
class PrNotes:
    """Every PR's notes, in one file of the hub's folder, written whole each time."""

    path: Path

    def __post_init__(self) -> None:
        self.path = Path(self.path)
        self.lock = asyncio.Lock()

    def _read(self) -> dict[str, Any]:
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            return {}
        except (OSError, ValueError) as exc:
            log.warning("PR notes %s unreadable (%s): none shown", self.path, exc)
            return {}
        prs = data.get("prs") if isinstance(data, dict) else None
        return prs if isinstance(prs, dict) else {}

    def _write(self, prs: dict[str, Any]) -> None:
        cutoff = iso(_now() - KEPT)
        kept = {k: v for k, v in prs.items() if v.get("notes") and v["updated_at"] >= cutoff}
        while len(kept) > MAX_PRS:
            del kept[min(kept, key=lambda k: kept[k]["updated_at"])]
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps({"prs": kept}, ensure_ascii=False, indent=1), encoding="utf-8")
        os.chmod(tmp, 0o600)
        tmp.replace(self.path)

    def notes(self, pr_id: str) -> list[dict[str, Any]]:
        entry = self._read().get(pr_id) or {}
        return [n for n in entry.get("notes") or [] if isinstance(n, dict)]

    def _change(self, pr_id: str, change: Any) -> Any:
        prs = self._read()
        entry = prs.get(pr_id) or {"notes": []}
        notes = [n for n in entry.get("notes") or [] if isinstance(n, dict)]
        result = change(notes)
        prs[pr_id] = {"notes": notes, "updated_at": iso(_now())}
        self._write(prs)
        return result

    def add(self, pr_id: str, note: dict[str, Any]) -> dict[str, Any]:
        def add(notes: list[dict[str, Any]]) -> dict[str, Any]:
            if len(notes) >= PER_PR:
                raise invalid("notes", f"A pull request holds at most {PER_PR} notes.")
            notes.append(note)
            return note

        return self._change(pr_id, add)

    def update(self, pr_id: str, note_id: str, fields: dict[str, Any]) -> dict[str, Any] | None:
        def update(notes: list[dict[str, Any]]) -> dict[str, Any] | None:
            for note in notes:
                if note["id"] == note_id:
                    note.update(fields)
                    note["updated_at"] = iso(_now())
                    return note
            return None

        return self._change(pr_id, update)

    def delete(self, pr_id: str, note_id: str) -> bool:
        def delete(notes: list[dict[str, Any]]) -> bool:
            before = len(notes)
            notes[:] = [n for n in notes if n["id"] != note_id]
            return len(notes) < before

        return self._change(pr_id, delete)

    def sent(self, pr_id: str, ids: list[str]) -> list[dict[str, Any]]:
        def sent(notes: list[dict[str, Any]]) -> list[dict[str, Any]]:
            at = iso(_now())
            for note in notes:
                if note["id"] in ids and note.get("resolved_at") is None:
                    note["sent_at"] = at
                    note["sent_count"] = note.get("sent_count", 0) + 1
            return notes

        return self._change(pr_id, sent)

    def anchored(self, pr_id: str, files: hub_pr_files.Files) -> list[dict[str, Any]]:
        """The PR's notes placed on ``files``; the places that changed are kept."""

        def place(notes: list[dict[str, Any]]) -> list[dict[str, Any]]:
            for note in notes:
                last = note.get("anchor") or {}
                if note["head"] == files.head:
                    note["anchor"] = {"head": files.head, "path": note["path"]}
                    continue
                if last.get("head") == files.head:
                    continue
                file = file_for(files.files, last.get("path") or note["path"])
                file = file or file_for(files.files, note["path"])
                near = last.get("start_line", note["start_line"])
                found = anchor(note["code"], note["side"], near, file)
                if found is None:
                    note["anchor"] = {**last, "head": files.head, "outdated": True}
                else:
                    note["anchor"] = {
                        "head": files.head,
                        "path": file["path"] if file else note["path"],
                        "start_line": found[0],
                        "end_line": found[1],
                        "outdated": False,
                    }
            return notes

        if all((n.get("anchor") or {}).get("head") == files.head for n in self.notes(pr_id)):
            return self.notes(pr_id)
        return self._change(pr_id, place)


def store_of(request: Request) -> PrNotes:
    store: PrNotes | None = getattr(request.app.state, "hub_pr_notes", None)
    if store is None:
        raise not_found("This server keeps no notes on pull requests.")
    return store


async def placed(
    request: Request, pr: dict[str, Any], store: PrNotes, strict: bool
) -> tuple[list[dict[str, Any]], str | None]:
    """The PR's notes placed on its files now, and the head they were placed at. Files that
    cannot be read leave the notes where they last were (``None``), or raise with
    ``strict``."""
    if not store.notes(pr["id"]):
        return [], None
    try:
        files = await hub_pr_files.pr_files(request, pr)
    except HubError:
        if strict:
            raise
        return store.notes(pr["id"]), None
    async with store.lock:
        notes = await run_in_threadpool(store.anchored, pr["id"], files)
    return notes, files.head


def _listing(notes: list[dict[str, Any]], head: str | None) -> dict[str, Any]:
    views = [shown(n) for n in notes]
    return {
        "notes": views,
        "head": head,
        "unresolved": sum(1 for v in views if not v["resolved"]),
    }


def _text(body: dict[str, Any]) -> str:
    value = body.get("text")
    if not isinstance(value, str):
        raise invalid("text", f"text is the note, 1 to {TEXT_CHARS} characters.")
    text = hub_prs.plain_lines(value, TEXT_CHARS + 1).strip()
    if not text or len(text) > TEXT_CHARS:
        raise invalid("text", f"text is the note, 1 to {TEXT_CHARS} characters.")
    return text


def _line(body: dict[str, Any], key: str) -> int:
    value = body.get(key)
    if not isinstance(value, int) or isinstance(value, bool) or not 0 < value < 10_000_000:
        raise invalid(key, f"{key} is a line number of the file's diff.")
    return value


async def _pr(request: Request, pr_id: str) -> dict[str, Any]:
    ctx = hub_dev.context_of(request)
    view = await hub_dev.dev_view(request, ctx)
    return view.pr(pr_id, ctx)


@router.get("/dev/prs/{pr_id}/notes")
async def list_notes(pr_id: str, request: Request, me: AppDevice) -> Response:
    """The PR's notes, placed on its files at their head now (§7.6)."""
    store = store_of(request)
    pr = await _pr(request, pr_id)
    notes, head = await placed(request, pr, store, strict=False)
    return respond(request, _listing(notes, head))


@router.post("/dev/prs/{pr_id}/notes")
async def add_note(pr_id: str, request: Request, me: AppDevice) -> Response:
    """A note on lines of the files the app showed, at the head commit it read them at."""
    store = store_of(request)
    pr = await _pr(request, pr_id)
    body = await read_json(request)
    path = body.get("path")
    if not isinstance(path, str) or not path or len(path) > 1000:
        raise invalid("path", "path is a file's path, as GET /dev/prs/{id}/files gives it.")
    side = body.get("side", "RIGHT")
    if side not in SIDES:
        raise invalid("side", "side is RIGHT (the new lines) or LEFT (the removed ones).")
    start, end = _line(body, "start_line"), _line(body, "end_line")
    if end < start or end - start + 1 > RANGE_LINES:
        raise invalid("end_line", f"A note covers 1 to {RANGE_LINES} lines, start to end.")
    head = body.get("head")
    if not isinstance(head, str) or not hub_pr_files.HEAD.fullmatch(head):
        raise invalid("head", "head is the head commit the files were read at.")
    text = _text(body)

    async def create() -> tuple[int, Any]:
        files = await hub_pr_files.pr_files(request, pr)
        if files.head != head:
            raise HubError(
                409, "head_moved", "The PR's head moved since its files were read: read them again."
            )
        file = next((f for f in files.files if f["path"] == path), None)
        code = lines_at(file, side, start, end) if file is not None else None
        if code is None:
            raise not_found("No such lines in this PR's files: a note covers lines in a row.")
        at = iso(_now())
        note = {
            "id": "pn_" + uuid.uuid4().hex[:16],
            "path": path,
            "side": side,
            "start_line": start,
            "end_line": end,
            "head": head,
            "code": code,
            "text": text,
            "anchor": {"head": head, "path": path},
            "resolved_at": None,
            "sent_at": None,
            "sent_count": 0,
            "created_at": at,
            "updated_at": at,
        }
        async with store.lock:
            added = await run_in_threadpool(store.add, pr["id"], note)
        log.info("Hub: note on PR %s added from device %s", pr["id"], me.id)
        return 201, {"note": shown(added)}

    return await idempotent(request, me.id, create, body)


@router.put("/dev/prs/{pr_id}/notes/{note_id}")
async def update_note(pr_id: str, note_id: str, request: Request, me: AppDevice) -> Response:
    """A note's words, or whether it is resolved; what the body leaves out stays."""
    store = store_of(request)
    pr = await _pr(request, pr_id)
    body = await read_json(request)
    fields: dict[str, Any] = {}
    if "text" in body:
        fields["text"] = _text(body)
    if "resolved" in body:
        resolved = body["resolved"]
        if not isinstance(resolved, bool):
            raise invalid("resolved", "resolved is true or false.")
        fields["resolved_at"] = iso(_now()) if resolved else None
    if not fields:
        raise invalid("text", "Send text, resolved or both.")
    async with store.lock:
        current = next((n for n in store.notes(pr["id"]) if n["id"] == note_id), None)
        if current is not None and "resolved_at" in fields:
            # Resolving it again keeps the first time it was.
            if fields["resolved_at"] is not None and current.get("resolved_at") is not None:
                fields["resolved_at"] = current["resolved_at"]
        updated = (
            await run_in_threadpool(store.update, pr["id"], note_id, fields) if current else None
        )
    if updated is None:
        raise not_found("No such note on this PR.")
    return respond(request, {"note": shown(updated)})


@router.delete("/dev/prs/{pr_id}/notes/{note_id}")
async def delete_note(pr_id: str, note_id: str, request: Request, me: AppDevice) -> Response:
    store = store_of(request)
    pr = await _pr(request, pr_id)
    async with store.lock:
        removed = await run_in_threadpool(store.delete, pr["id"], note_id)
    if not removed:
        raise not_found("No such note on this PR.")
    return no_content()


@router.post("/dev/prs/{pr_id}/notes/sent")
async def mark_sent(pr_id: str, request: Request, me: AppDevice) -> Response:
    """The notes a message the user sent held (the draft's ``notes``): each unresolved one
    says when it last went. Nothing is sent from here."""
    store = store_of(request)
    pr = await _pr(request, pr_id)
    body = await read_json(request)
    ids = body.get("ids")
    if (
        not isinstance(ids, list)
        or not 0 < len(ids) <= PER_PR
        or not all(isinstance(i, str) and len(i) <= 40 for i in ids)
    ):
        raise invalid("ids", "ids lists the notes sent, as the draft gave them.")
    async with store.lock:
        notes = await run_in_threadpool(store.sent, pr["id"], ids)
    return respond(request, _listing(notes, None))
