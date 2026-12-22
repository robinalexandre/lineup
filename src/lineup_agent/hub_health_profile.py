"""The Hub's health profile (docs/hub-api.md §43): what the user fills in about themselves,
the targets in force and what the profile suggests (health_profile.py)."""

from __future__ import annotations

from datetime import UTC, date, datetime
from typing import Any

from fastapi import APIRouter, Request, Response

from lineup_agent.goals import GoalSources
from lineup_agent.health_profile import (
    ACTIVITY,
    GOALS,
    SEXES,
    HealthProfileStore,
    ProfileError,
    suggest,
)
from lineup_agent.hub import ROUTE, AppDevice, invalid, not_found, read_json, respond

router = APIRouter(prefix=ROUTE, include_in_schema=False)


def _store(request: Request) -> HealthProfileStore:
    store: HealthProfileStore | None = getattr(request.app.state, "health_profile", None)
    if store is None:
        raise not_found("The health profile is not served here.")
    return store


async def _shown(request: Request, store: HealthProfileStore) -> dict[str, Any]:
    profile = store.get()
    sources: GoalSources | None = getattr(request.app.state, "goal_sources", None)
    measured = await sources.measured("weight_kg") if sources is not None else None
    weight = measured if measured is not None else profile["weight_kg"]
    source = "measured" if measured is not None else "typed" if weight is not None else None
    return {
        "profile": profile,
        "weight": {"value": weight, "source": source},
        "targets": {
            name: {"band": list(found["band"]), "source": found["source"]}
            for name, found in store.targets().items()
        },
        "suggested": suggest(profile, weight, _today(sources)),
        "weight_unasked": store.unasked(),
        "choices": {"sex": list(SEXES), "activity": list(ACTIVITY), "goal": list(GOALS)},
    }


def _today(sources: GoalSources | None) -> date:
    return sources.today() if sources is not None else datetime.now(UTC).date()


@router.get("/health-profile")
async def read_profile(request: Request, me: AppDevice) -> Response:
    return respond(request, await _shown(request, _store(request)))


@router.put("/health-profile")
async def save_profile(request: Request, me: AppDevice) -> Response:
    store = _store(request)
    body = await read_json(request)
    try:
        store.update(body)
    except ProfileError as exc:
        raise invalid(exc.field, str(exc)) from exc
    return respond(request, await _shown(request, store))
