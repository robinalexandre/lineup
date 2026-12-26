"""The live state of terminal sessions for the Hub (docs/hub-api.md §8.7): what each
computer's Claude Code hooks say a session is doing now (working, waiting for the user,
done, failed), kept per session with when it was seen.

The uploader's ``live`` hook sends a state and, for a wait, its reason and the tool's name:
never a prompt, a reply, a command or a path. The hub keeps the latest per session, lets a
"working" lapse when no hook spoke for a while, shows the state on the sessions' summaries,
lists the waits in Today's "Needs you" as rows the app cannot answer (they are answered in
the terminal), and pushes a wait that lasted, under the user's mutes.
"""

from __future__ import annotations

import asyncio
import logging
import re
from dataclasses import replace
from datetime import UTC, datetime
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import hub_needs_you
from lineup_agent.coding_agents import agent_name
from lineup_agent.config import get_settings
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    invalid,
    not_found,
    read_json,
    require_device,
    respond,
)
from lineup_agent.hub_overview import HANDOFF_WAITING, _item
from lineup_agent.hub_push import Event, PushCenter, SessionAlerts
from lineup_agent.hub_sessions import (
    _INGEST_SESSION_ID,
    EARLIEST_INSTANT,
    LATEST_AHEAD,
    SessionStore,
    clean_line,
    session_store,
    uploader_machine,
)
from lineup_agent.hub_store import Device, iso
from lineup_agent.i18n import strings

log = logging.getLogger(__name__)
router = APIRouter(prefix=ROUTE, include_in_schema=False)

UploaderDevice = Annotated[Device, Depends(require_device("uploader"))]

# What a hook may report; ``idle`` clears the session's state (the turn was interrupted,
# the session ended).
STATES = ("working", "needs_you", "done", "failed", "idle")
# Why a session waits for the user: the kinds of OSC 7501's "blocked" (permission,
# question, auth) and Claude Code's own (a plan to approve, an answer it asked for).
REASONS = ("permission", "question", "plan", "auth", "input")
MAX_EVENTS = 20
LIVE_BODY = 16 * 1024
TOOL_LIMIT = 100
REPO_LIMIT = 120
TITLE_CHARS = 140
_TOOL = re.compile(r"[A-Za-z0-9_.:@-]{1,100}")

_PUSHES: set[asyncio.Task] = set()


def _moment(value: Any, field: str, now: datetime) -> str:
    """The hook's time to the millisecond (two hooks of one second keep their order), UTC;
    one unreadable, or out of range, is the hub's own now."""
    if not isinstance(value, str):
        raise invalid(field, f"{field} is an ISO 8601 instant.")
    try:
        moment = datetime.fromisoformat(value)
    except ValueError:
        raise invalid(field, f"{field} is an ISO 8601 instant.") from None
    moment = (moment if moment.tzinfo else moment.replace(tzinfo=UTC)).astimezone(UTC)
    if not EARLIEST_INSTANT <= moment <= now + LATEST_AHEAD:
        moment = now
    return precise(moment)


def precise(moment: datetime) -> str:
    moment = moment.astimezone(UTC)
    return moment.strftime("%Y-%m-%dT%H:%M:%S.") + f"{moment.microsecond // 1000:03d}Z"


def parse_events(body: dict[str, Any], device: Device, now: datetime) -> tuple[str, list[dict]]:
    """``POST /sessions/live``: the computer and its events, each checked."""
    machine = uploader_machine(body, device)
    events = body.get("events")
    if not isinstance(events, list) or not 1 <= len(events) <= MAX_EVENTS:
        raise invalid("events", f"events lists 1 to {MAX_EVENTS} states.")
    parsed = []
    for index, event in enumerate(events):
        where = f"events[{index}]"
        if not isinstance(event, dict):
            raise invalid(where, "Each event is an object.")
        session_id = event.get("session_id")
        if not isinstance(session_id, str) or not _INGEST_SESSION_ID.fullmatch(session_id):
            raise invalid(f"{where}.session_id", "session_id is the session's UUID.")
        state = event.get("state")
        if state not in STATES:
            raise invalid(f"{where}.state", f"state is one of {', '.join(STATES)}.")
        reason = event.get("reason")
        if state != "needs_you":
            reason = None
        elif reason not in REASONS:
            # A newer hook's reason: still a wait.
            reason = "input"
        tool = event.get("tool")
        if tool is not None and (not isinstance(tool, str) or not _TOOL.fullmatch(tool)):
            raise invalid(f"{where}.tool", "tool is a tool's name.")
        repo = event.get("repo")
        if repo is not None and not isinstance(repo, str):
            raise invalid(f"{where}.repo", "repo is the folder's name.")
        parsed.append(
            {
                "session_id": session_id,
                "state": state,
                "reason": reason,
                "tool": (clean_line(tool, TOOL_LIMIT) or None) if tool and reason else None,
                "repo": (clean_line(repo, REPO_LIMIT) or None) if repo else None,
                "at": _moment(event.get("at"), f"{where}.at", now),
            }
        )
    return machine, parsed


def store_events(store: SessionStore, machine: str, events: list[dict]) -> list[dict]:
    """Keeps each session's latest state; answers the changes, each with the state before
    (``was``). A session another computer sent, or an event older than the one kept, is
    left out; a repeat of the state kept only moves its time (the hook's heartbeat)."""
    received = iso(store.now())
    changes = []
    with store.lock, store.db:
        for event in sorted(events, key=lambda e: e["at"]):
            sid = event["session_id"]
            owner = store.db.execute("SELECT machine FROM sessions WHERE id = ?", (sid,)).fetchone()
            if owner is not None and owner["machine"] != machine:
                continue
            kept = store.db.execute(
                "SELECT machine, state, reason, tool, repo, at, since FROM session_live "
                "WHERE session_id = ?",
                (sid,),
            ).fetchone()
            if kept is not None and (kept["machine"] != machine or kept["at"] > event["at"]):
                continue
            was = (kept["state"], kept["reason"]) if kept is not None else ("idle", None)
            now = (event["state"], event["reason"])
            if event["state"] == "idle":
                store.db.execute("DELETE FROM session_live WHERE session_id = ?", (sid,))
            elif kept is not None and was == now:
                store.db.execute(
                    "UPDATE session_live SET at = ?, received_at = ?, "
                    "tool = COALESCE(?, tool), repo = COALESCE(?, repo) WHERE session_id = ?",
                    (event["at"], received, event["tool"], event["repo"], sid),
                )
            else:
                store.db.execute(
                    "INSERT OR REPLACE INTO session_live (session_id, machine, state, reason, "
                    "tool, repo, at, since, received_at, pushed_at) "
                    "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)",
                    (
                        sid,
                        machine,
                        event["state"],
                        event["reason"],
                        event["tool"],
                        event["repo"] or (kept["repo"] if kept is not None else None),
                        event["at"],
                        event["at"],
                        received,
                    ),
                )
            if was != now:
                changes.append({**event, "was": was[0]})
    return changes


# --- Pushes --------------------------------------------------------------------------------


def _space(app: Any, item: dict[str, Any]) -> str:
    """The space of a session's wait from its own fields by the user's rule set; Pro when
    there is no rule or it fails, so confidential work never reaches a lock screen as Perso
    (the rule prompts of sessions driven from the app follow too)."""
    rule = getattr(app.state, "hub_space", None)
    if rule is None:
        return "pro"
    try:
        return "perso" if rule.space("session", item) == "perso" else "pro"
    except Exception:  # noqa: BLE001 (a rule that cannot judge keeps it off the lock screen)
        return "pro"


def _wait_facts(store: SessionStore, session_id: str, live: dict[str, Any]) -> dict[str, Any]:
    """What a wait's row and push say: the session's title, repository and computer."""
    summary = store.summaries_of([session_id]).get(session_id) or {}
    return {
        "title": summary.get("title") or "",
        "repo": summary.get("repo") or live.get("repo") or "",
        "branch": summary.get("branch") or "",
        "machine": live["machine"],
    }


def _agent_of(store: SessionStore, session_id: str) -> str:
    """The name of the session's coding agent."""
    with store.lock:
        row = store.db.execute("SELECT agent FROM sessions WHERE id = ?", (session_id,)).fetchone()
    return agent_name(row["agent"] if row else None)


def wait_event(app: Any, store: SessionStore, session_id: str, live: dict[str, Any]) -> Event:
    """The push of a terminal session's wait: who waits, on which computer, for what."""
    s = strings(get_settings().language or "en")
    facts = _wait_facts(store, session_id, live)
    agent = _agent_of(store, session_id)
    what = s.hub_push_session_waits.get(live["reason"] or "input", "")
    if live.get("tool") and live["reason"] == "permission":
        what = f"{what}: {live['tool']}"
    title = s.hub_push_session_terminal.format(agent=agent, machine=live["machine"])
    body = s.hub_push_session_terminal_body.format(what=what)
    return Event(
        kind="session.prompt",
        item_id=session_id,
        space=_space(app, {**facts, "title": title, "body": body}),
        title=title,
        body=clean_line(body, 140),
        thread="sessions",
        url=f"hub://sessions/{session_id}",
        occurrence=f"terminal:{live['since']}",
        repo=facts["repo"] or None,
        machine=live["machine"],
        session_id=session_id,
    )


def end_event(app: Any, store: SessionStore, session_id: str, live: dict[str, Any]) -> Event:
    """The push of a terminal session's turn that ended, finished or failed."""
    s = strings(get_settings().language or "en")
    facts = _wait_facts(store, session_id, live)
    failed = live["state"] == "failed"
    title = (s.hub_push_session_failed if failed else s.hub_push_session_done).format(
        agent=_agent_of(store, session_id), machine=live["machine"]
    )
    body = clean_line(facts["title"] or facts["repo"], 140)
    return Event(
        kind="session.failed" if failed else "session.done",
        item_id=session_id,
        space=_space(app, {**facts, "title": title, "body": body}),
        title=title,
        body=body,
        thread="sessions",
        url=f"hub://sessions/{session_id}",
        occurrence=f"terminal-end:{live['since']}",
        repo=facts["repo"] or None,
        machine=live["machine"],
        session_id=session_id,
    )


def _due(
    store: SessionStore, session_id: str, since: str, state: str = "needs_you"
) -> dict[str, Any] | None:
    """The state, when it still holds since ``since`` and was not pushed; marked pushed."""
    with store.lock, store.db:
        row = store.db.execute(
            "SELECT pushed_at FROM session_live WHERE session_id = ? AND state = ? AND since = ?",
            (session_id, state, since),
        ).fetchone()
        if row is None or row["pushed_at"]:
            return None
        store.db.execute(
            "UPDATE session_live SET pushed_at = ? WHERE session_id = ?",
            (iso(store.now()), session_id),
        )
    return store.live_of([session_id]).get(session_id)


def push_later(
    app: Any, store: SessionStore, session_id: str, since: str, state: str = "needs_you"
) -> None:
    """In HUB_SESSIONS_LIVE_PUSH_SECONDS, one push for this wait, or for this turn's end
    (``done``, ``failed``), if it still holds: a user at the keyboard answers, or types the
    next prompt, before. Nothing when pushes are off or the delay is 0; a restart of the
    server forgets the push (a wait's row stays in Today)."""
    center = getattr(app.state, "hub_push", None)
    delay = get_settings().hub_sessions_live_push_seconds
    if center is None or not getattr(center, "enabled", False) or delay <= 0:
        return

    async def later() -> None:
        await asyncio.sleep(delay)
        live = await run_in_threadpool(_due, store, session_id, since, state)
        if live is not None:
            build = wait_event if state == "needs_you" else end_event
            event = await run_in_threadpool(build, app, store, session_id, live)
            center.notify(event)

    task = asyncio.get_running_loop().create_task(later())
    _PUSHES.add(task)
    task.add_done_callback(_PUSHES.discard)


def _told(app: Any, store: SessionStore, changes: list[dict]) -> None:
    """Every device reads its sessions again (and Today when a wait came or went); a wait
    that ended takes its notification away everywhere."""
    for change in changes:
        if change["state"] in ("needs_you", "done", "failed"):
            push_later(app, store, change["session_id"], change["at"], change["state"])
    center = getattr(app.state, "hub_push", None)
    if center is None or not getattr(center, "enabled", False) or not changes:
        return
    waits = [c for c in changes if "needs_you" in (c["state"], c["was"])]
    ended = [("session", c["session_id"]) for c in changes if c["was"] == "needs_you"]
    cleared = center.store.clear_notifications(ended) if ended else []
    center.refresh_devices({"sessions", "overview"} if waits else {"sessions"}, cleared)


@router.post("/sessions/live")
async def post_live(request: Request, device: UploaderDevice) -> Response:
    store = session_store(request)
    body = await read_json(request, LIVE_BODY)
    machine, events = parse_events(body, device, store.now())
    changes = await run_in_threadpool(store_events, store, machine, events)
    center = getattr(request.app.state, "hub_push", None)
    if center is not None and getattr(center, "enabled", False):
        center.note_presence(machine, body.get("presence"))
    _told(request.app, store, changes)
    return respond(request, {"machine": machine, "stored": len(events), "changed": len(changes)})


# --- The delivery rules of each device (API §11.3) ------------------------------------------


def _alert_center(request: Request) -> PushCenter:
    center = getattr(request.app.state, "hub_push", None)
    if center is None or not getattr(center, "enabled", False):
        raise HubError(503, "disabled", "Push notifications are not set up on this server.")
    return center


def _alert_row(device: Device, alerts: SessionAlerts, me: str) -> dict[str, Any]:
    return {
        "id": device.id,
        "name": device.name,
        "platform": device.platform,
        "machine": device.machine,
        "is_me": device.id == me,
        **alerts.as_json(),
    }


@router.get("/sessions/alerts")
async def get_alerts(request: Request, me: AppDevice) -> Response:
    """The devices that registered for pushes, each with what it chose for the pushes of
    sessions: a switch for what needs the user, a run that finished, one that failed or
    stopped, "only when I'm away from the computer" and "not for the session I'm looking at"."""
    center = _alert_center(request)
    kept = center.session_alerts()
    rows = [
        _alert_row(device, kept.get(device.id, SessionAlerts()), me.id)
        for device in center.store.devices()
        if device.kind == "app" and device.revoked_at is None and device.push_environment
    ]
    return respond(request, {"devices": rows})


@router.put("/sessions/alerts/{device_id}")
async def put_alerts(device_id: str, request: Request, me: AppDevice) -> Response:
    """Changes what the body names of one device's rules, keeps the rest: any paired app
    sets any device's, as it changes what is sent to a phone, never what runs."""
    center = _alert_center(request)
    body = await read_json(request)
    device = next((d for d in center.store.devices() if d.id == device_id), None)
    if device is None or device.kind != "app" or device.revoked_at is not None:
        raise not_found("No such device.")
    changes: dict[str, bool] = {}
    for key, value in body.items():
        if key not in SessionAlerts.__dataclass_fields__:
            raise invalid(key, f"{key} is not a rule of session pushes.")
        if not isinstance(value, bool):
            raise invalid(key, f"{key} is true or false.")
        changes[key] = value
    alerts = replace(center.session_alerts().get(device_id, SessionAlerts()), **changes)
    center.set_session_alerts(device_id, alerts)
    log.info("Hub: session push rules of %s set by %s", device_id, me.id)
    return respond(request, {"device": _alert_row(device, alerts, me.id)})


# --- Today's "Needs you" ---------------------------------------------------------------------


def wants_live(request: Request) -> bool:
    """The app asked for "Needs you" and knows the terminal rows (``live=1``)."""
    return hub_needs_you.asked(request) and request.query_params.get("live") in ("1", "true")


def wait_item(app: Any, session_id: str, live: dict[str, Any], facts: dict[str, Any]) -> dict:
    """A terminal session waiting, as a row of "Needs you": for the user to see, answered
    in the terminal only, so it waits for no answer in the app (``informational``)."""
    repo = facts["repo"] or None
    title = clean_line(facts["title"] or live.get("tool") or repo or live["machine"], TITLE_CHARS)
    item = _item(
        "terminal",
        session_id,
        _space(app, facts),
        title,
        live["reason"] or "input",
        "pending",
        severity=HANDOFF_WAITING,
        ref=" · ".join(p for p in (repo, live["machine"]) if p),
        at=iso(datetime.fromisoformat(live["since"])),
        unread=True,
        repo=repo,
        machine=live["machine"],
        needs_answer=False,
    )
    item["informational"] = True
    item["answer_in"] = "terminal"
    item["session_id"] = session_id
    item["tool"] = live.get("tool")
    return item


def _wait_rows(app: Any, store: SessionStore) -> list[dict[str, Any]]:
    waits = {sid: live for sid, live in store.live_of().items() if live["state"] == "needs_you"}
    return [wait_item(app, sid, live, _wait_facts(store, sid, live)) for sid, live in waits.items()]


async def live_rows(request: Request, ctx: Any) -> dict[str, list[dict[str, Any]]]:
    """The terminal sessions waiting, for an app that asked: an overview extra (main.py)."""
    store = getattr(request.app.state, "hub_sessions", None)
    if store is None or not wants_live(request):
        return {}
    return {"attention": await run_in_threadpool(_wait_rows, request.app, store)}
