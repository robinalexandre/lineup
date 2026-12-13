"""What the Lineup apps send of their own use (docs/hub-api.md §35, docs/usage-analytics.md):
screens opened, actions used, slow loads, notifications opened. Names, counts and durations
only (usage_analytics.py), kept on this server, under device auth.
"""

from __future__ import annotations

import asyncio
from datetime import UTC, datetime

from fastapi import APIRouter, Query, Request, Response

from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    invalid,
    no_content,
    not_found,
    read_json,
    respond,
)
from lineup_agent.usage_analytics import (
    KINDS,
    MAX_BATCH,
    RETENTION_OPTIONS,
    SLOW_MS,
    SUMMARY_DAYS,
    UsageError,
    UsageStore,
    validate_batch,
)

BODY_LIMIT = 64_000

router = APIRouter(prefix=ROUTE, include_in_schema=False)


def _usage(request: Request) -> UsageStore:
    store: UsageStore | None = getattr(request.app.state, "usage", None)
    if store is None:
        raise not_found("Usage analytics is off on this server (USAGE_ANALYTICS_ENABLED).")
    return store


def _instant(stamp: int | None) -> str | None:
    if stamp is None:
        return None
    return datetime.fromtimestamp(stamp, tz=UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


@router.get("/usage/settings")
async def usage_settings(request: Request, me: AppDevice) -> Response:
    store = _usage(request)
    held = await asyncio.to_thread(store.status)
    return respond(
        request,
        {
            "retention_days": store.retention_days,
            "retention_options": list(RETENTION_OPTIONS),
            "kinds": list(KINDS),
            "max_batch": MAX_BATCH,
            "slow_ms": SLOW_MS,
            "events": held["events"],
            "since": _instant(held["since"]),
        },
    )


@router.put("/usage/settings")
async def set_usage_settings(request: Request, me: AppDevice) -> Response:
    store = _usage(request)
    body = await read_json(request)
    days = body.get("retention_days")
    if isinstance(days, bool) or not isinstance(days, int) or days not in RETENTION_OPTIONS:
        options = ", ".join(str(option) for option in RETENTION_OPTIONS)
        raise invalid("retention_days", f"retention_days must be one of {options}.")
    await asyncio.to_thread(store.set_retention, days)
    return await usage_settings(request, me)


@router.post("/usage/events")
async def add_events(request: Request, me: AppDevice) -> Response:
    """Keeps a batch of events; ``200`` whether they were new or sent before."""
    store = _usage(request)
    body = await read_json(request, BODY_LIMIT)
    try:
        events = validate_batch(body)
    except UsageError as exc:
        raise invalid(exc.field, str(exc)) from exc
    stored = await asyncio.to_thread(store.add, me.id, events)
    return respond(request, {"stored": stored})


@router.get("/usage/summary")
async def usage_summary(
    request: Request,
    me: AppDevice,
    days: int = Query(30, description=f"one of {', '.join(map(str, SUMMARY_DAYS))}"),
) -> Response:
    store = _usage(request)
    if days not in SUMMARY_DAYS:
        raise invalid("days", f"days must be one of {', '.join(map(str, SUMMARY_DAYS))}.")
    summary = await asyncio.to_thread(store.summary, days)
    summary["first_event_at"] = _instant(summary["first_event_at"])
    return respond(request, summary)


@router.delete("/usage")
async def forget(request: Request, me: AppDevice) -> Response:
    """Forgets every event; the data is gone for good."""
    store = _usage(request)
    await asyncio.to_thread(store.clear)
    return no_content()
