"""A chat channel that needs the user, in Lineup (docs/hub-api.md §5.1, §20.8).

When WhatsApp's session keeps failing after its restarts, or waits for its QR code, the
watchdog (whatsapp_watchdog.py) keeps a problem. Lineup shows it in two places: a row of
"Needs you" on Today (kind ``channel``, id ``whatsapp``, reason ``channel_stuck``,
``channel_relink`` or ``channel_failed``), only for an app that asks for the whole "Needs
you" (``needs_you=1``), and ``problem`` on the WhatsApp entry of ``GET /main-channels``. An
older app never asks for the first and skips the second.

A push (``channel.down``) says it once per incident; the row and the push clear by
themselves at the first read of the chat that works.
"""

from __future__ import annotations

import logging
from typing import Any

from fastapi import FastAPI, Request

from lineup_agent.hub_dev import Context
from lineup_agent.hub_overview import RUN_FAILED, _item
from lineup_agent.hub_push import Event
from lineup_agent.i18n import strings
from lineup_agent.whatsapp_watchdog import SessionWatchdog

log = logging.getLogger(__name__)

KIND = "channel"
FAMILY = "channel"
WHATSAPP = "whatsapp"
LABEL = "WhatsApp"


def problems(app: Any) -> dict[str, dict[str, Any]]:
    """The chats that need the user now, by channel id."""
    watchdog: SessionWatchdog | None = getattr(app.state, "whatsapp_watchdog", None)
    problem = watchdog.problem if watchdog is not None else None
    return {WHATSAPP: problem} if problem else {}


def problem_row(channel: str, problem: dict[str, Any], space: str) -> dict[str, Any]:
    row = _item(
        KIND,
        channel,
        space,
        LABEL,
        f"channel_{problem['state']}",
        "attention",
        severity=RUN_FAILED,
        at=problem["since"],
    )
    row["channel"] = channel
    row["restarts"] = problem.get("restarts", 0)
    return row


async def channel_rows(request: Request, ctx: Context) -> dict[str, list[dict[str, Any]]]:
    """The overview's chats that need the user, for an app that asked for "Needs you"."""
    if request.query_params.get("needs_you") not in ("1", "true"):
        return {}
    found = problems(request.app)
    if not found:
        return {}
    space = ctx.space("chat", {})
    return {"attention": [problem_row(c, p, space) for c, p in found.items()]}


def watch_whatsapp(app: FastAPI, watchdog: SessionWatchdog) -> None:
    """Pushes a new incident once (its ``since`` is its occurrence, so a restart of the
    server does not push it again) and clears it from every device when WhatsApp works."""
    settings = app.state.settings

    def told(problem: dict[str, Any] | None) -> None:
        center = getattr(app.state, "hub_push", None)
        store = getattr(app.state, "hub", None)
        if center is None or store is None or not center.enabled:
            return
        if problem is None:
            center.refresh_devices(
                {"overview", "main_channels"}, store.clear_notifications([(FAMILY, WHATSAPP)])
            )
            return
        s = strings(settings.language)
        center.notify(
            Event(
                kind="channel.down",
                item_id=WHATSAPP,
                space=center.space("chat", {}),
                title=s.hub_push_channel_down_title.format(channel=LABEL),
                body=s.hub_push_channel_down.get(problem["state"], ""),
                thread="channels",
                url="hub://today",
                occurrence=problem["since"],
            )
        )
        center.refresh_devices({"overview", "main_channels"}, [])

    watchdog.listeners.append(told)
