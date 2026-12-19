"""Today's "Needs you" (docs/hub-api.md §5.1): one inbox on the overview, synced.

The overview's ``attention`` already holds what waits for the user (PRs, review requests,
failed runs, handoffs, due reminders). With ``needs_you=1`` an app that knows the feature
also gets the prompts and questions of the sessions driven from the app (§8.4) and the
deployments waiting for the user's review (§7.5): ``hub_sessions_remote.waiting_rows`` and
``needs_you_items``, plugged in as overview extras (main.py). An older app never sends the
parameter and sees the overview as before.

What the user opened is kept on the hub, so a row read on the Mac is read on the phone
(``POST /overview/seen``); the mutes and sounds every device shares are ``PushRules``
(``GET``/``PUT /needs-you/settings``).
"""

from __future__ import annotations

import json
import logging
import re
from datetime import timedelta
from typing import Any

from fastapi import APIRouter, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.hub import ROUTE, AppDevice, invalid, read_json, respond
from lineup_agent.hub_dev import Context
from lineup_agent.hub_overview import (
    HANDOFF_WAITING,
    RUN_FAILED,
    _item,
    seen_key,
)
from lineup_agent.hub_push import (
    CATEGORIES,
    MUTED_CHARS,
    MUTED_LIMIT,
    PUSH_RULES,
    SOUNDS,
    PushRules,
)
from lineup_agent.hub_sessions import clean_line

log = logging.getLogger(__name__)
router = APIRouter(prefix=ROUTE, include_in_schema=False)

# The kinds a row of "Needs you" may be, and the push family whose notification opening
# it clears on every device.
FAMILIES = {
    "pr": "pr",
    "review": "review",
    "build": "run",
    "issue": "issue",
    "reminder": "reminder",
    "handoff": "handoff",
    "task": "task",
    "prompt": "session",
    # A terminal session waiting (hub_session_live.py): its push is the session's.
    "terminal": "session",
    "deployment": "deploy",
    # A chat channel that needs the user (hub_channels.py).
    "channel": "channel",
    # What a connected tool asks to send (hub_mcp.py).
    "tool": "tool",
}
SEEN_ITEMS = 100
_ID = re.compile(r"[A-Za-z0-9_.:@-]{1,200}")
# A deployment listing older than this is not shown: the background read lapsed.
DEPLOYMENTS_SHOWN = timedelta(minutes=30)
TITLE_CHARS = 140
# The words of a prompt's row by its kind (the apps translate the reason).
PROMPT_REASONS = {"permission": "prompt", "question": "question", "plan": "plan"}


def asked(request: Request) -> bool:
    """The app asked for the whole "Needs you" (``?needs_you=1``)."""
    return request.query_params.get("needs_you") in ("1", "true")


def _prompt_title(prompt: dict[str, Any]) -> str:
    if prompt["kind"] == "question":
        questions = prompt.get("questions") or [{}]
        text = str(questions[0].get("question") or "") if isinstance(questions[0], dict) else ""
    else:
        text = ": ".join(p for p in (prompt.get("tool"), prompt.get("summary")) if p)
    return clean_line(text, TITLE_CHARS) or prompt["machine"]


def prompt_item(prompt: dict[str, Any], space: str) -> dict[str, Any]:
    """A prompt or question of a session as a row, in ``space`` (the session's, by
    hub_sessions_remote's rule): it waits for an answer, so it cannot be dismissed, and
    opening it opens its session (``session_id``)."""
    session = prompt.get("session") or {}
    repo = session.get("repo") or None
    item = _item(
        "prompt",
        prompt["id"],
        space,
        _prompt_title(prompt),
        PROMPT_REASONS.get(prompt["kind"], "prompt"),
        "attention",
        severity=HANDOFF_WAITING,
        ref=" · ".join(p for p in (repo, prompt["machine"]) if p),
        at=prompt["created_at"],
        unread=True,
        repo=repo,
        machine=prompt["machine"],
        needs_answer=True,
    )
    item["session_id"] = prompt["session_id"]
    item["expires_at"] = prompt["expires_at"]
    item["risk"] = (prompt.get("risk") or {}).get("level") or "normal"
    return item


def deployment_item(item: dict[str, Any], ctx: Context) -> dict[str, Any]:
    """A deployment the user may review, waiting: a review answers it."""
    names = ", ".join(env["name"] for env in item["environments"] if env.get("can_approve"))
    row = _item(
        "deployment",
        item["id"],
        ctx.space("build", {"url": item["url"], "repo": item["repo"]}),
        item["workflow"],
        "deploy_waiting",
        "attention",
        severity=RUN_FAILED,
        ref=" · ".join(p for p in (item["repo"], names) if p),
        host="github",
        at=item["created"],
        repo=item["repo"],
        needs_answer=True,
    )
    row["url"] = item["url"]
    return row


async def needs_you_items(request: Request, ctx: Context) -> dict[str, list[dict[str, Any]]]:
    """The overview's deployments waiting, for an app that asked for "Needs you" (the
    sessions' prompts come from hub_sessions_remote.waiting_rows, the queue's own module)."""
    if not asked(request):
        return {}
    attention: list[dict[str, Any]] = []
    deployments = getattr(request.app.state, "hub_deployments", None)
    listing = deployments.last(DEPLOYMENTS_SHOWN) if deployments is not None else None
    if listing is not None:
        attention += [deployment_item(d, ctx) for d in listing.deployments if d.get("can_approve")]
    return {"attention": attention}


# --- Routes ------------------------------------------------------------------------------


def _seen_body(body: dict[str, Any]) -> tuple[dict[str, str], dict[str, str]]:
    """The versions opened, and among them those marked handled (``handled: true``)."""
    items = body.get("items")
    if not isinstance(items, list) or not items or len(items) > SEEN_ITEMS:
        raise invalid("items", f"items lists 1 to {SEEN_ITEMS} rows of Today.")
    versions: dict[str, str] = {}
    handled: dict[str, str] = {}
    for index, item in enumerate(items):
        if not isinstance(item, dict):
            raise invalid(f"items[{index}]", "Each item is {kind, id, version}.")
        kind, item_id, version = item.get("kind"), item.get("id"), item.get("version")
        if kind not in FAMILIES:
            raise invalid(f"items[{index}].kind", f"kind is one of {', '.join(FAMILIES)}.")
        if not isinstance(item_id, str) or not _ID.fullmatch(item_id):
            raise invalid(f"items[{index}].id", "id is the row's id.")
        if not isinstance(version, str) or len(version) > 200:
            raise invalid(f"items[{index}].version", "version is the row's version.")
        key = seen_key(kind, item_id)
        versions[key] = version
        flag = item.get("handled", False)
        if not isinstance(flag, bool):
            raise invalid(f"items[{index}].handled", "handled is true or false.")
        if flag:
            handled[key] = version
    return versions, handled


@router.post("/overview/seen")
async def mark_seen(request: Request, me: AppDevice) -> Response:
    """Rows of Today the user opened (or, with ``handled``, marked handled): read on every
    device at once, and their notifications cleared there."""
    body = await read_json(request)
    versions, handled = _seen_body(body)
    store = request.app.state.hub
    await run_in_threadpool(store.mark_seen, versions, handled)
    center = getattr(request.app.state, "hub_push", None)
    if center is not None and center.enabled:
        pairs = [
            (FAMILIES[kind], item_id)
            for kind, _, item_id in (key.partition(":") for key in versions)
        ]
        center.refresh_devices({"overview"}, store.clear_notifications(pairs))
    return respond(request, {"seen": sorted(versions)})


def _names(body: dict[str, Any], key: str) -> list[str] | None:
    if key not in body:
        return None
    value = body[key]
    if (
        not isinstance(value, list)
        or len(value) > MUTED_LIMIT
        or not all(isinstance(v, str) and 0 < len(v.strip()) <= MUTED_CHARS for v in value)
    ):
        raise invalid(key, f"{key} is a list of names (at most {MUTED_LIMIT}).")
    return value


def _sounds(body: dict[str, Any], current: dict[str, str]) -> dict[str, str]:
    if "sounds" not in body:
        return current
    value = body["sounds"]
    if not isinstance(value, dict):
        raise invalid("sounds", "sounds maps a category to a sound.")
    merged = dict(current)
    for key, sound in value.items():
        if key not in CATEGORIES:
            raise invalid("sounds", f"{key} is not a push category.")
        if sound not in SOUNDS:
            raise invalid(f"sounds.{key}", f"A sound is one of {', '.join(SOUNDS)}.")
        merged[key] = sound
    return merged


def _settings(rules: PushRules) -> dict[str, Any]:
    return {**rules.as_json(), "sound_choices": list(SOUNDS)}


@router.get("/needs-you/settings")
async def get_settings(request: Request, me: AppDevice) -> Response:
    rules = PushRules.of(request.app.state.hub.state(PUSH_RULES))
    return respond(request, _settings(rules))


@router.put("/needs-you/settings")
async def put_settings(request: Request, me: AppDevice) -> Response:
    """Replaces what the body names, keeps the rest: a device that mutes a repository never
    undoes another device's sound."""
    body = await read_json(request)
    store = request.app.state.hub
    current = PushRules.of(store.state(PUSH_RULES))
    repos = _names(body, "muted_repos")
    machines = _names(body, "muted_machines")
    rules = PushRules.parse(
        {
            "muted_repos": list(current.muted_repos) if repos is None else repos,
            "muted_machines": list(current.muted_machines) if machines is None else machines,
            "sounds": _sounds(body, current.sounds),
        }
    )
    store.set_state(PUSH_RULES, json.dumps(rules.as_json()))
    log.info(
        "Hub: needs-you settings set by %s (%d repositories, %d computers muted)",
        me.id,
        len(rules.muted_repos),
        len(rules.muted_machines),
    )
    center = getattr(request.app.state, "hub_push", None)
    if center is not None and center.enabled:
        center.refresh_devices({"overview"}, [])
    return respond(request, _settings(rules))
