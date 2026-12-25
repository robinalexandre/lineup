"""Where the user is when it is not home, for the forecasts (docs/location.md).

get_weather and get_wind_forecast add that place to what they say of home and of the saved
spots. Only the town goes in their answer, and only a position rounded to about 1 km goes
to the services asked. A request that got it is treated as one that read the position:
nothing at all on a device whose positions are locked, no new site of the agent's own
choosing afterwards, and no trace in the journal.
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

from lineup_agent.config import HomeNow
from lineup_agent.hub_location import HubLocation
from lineup_agent.hub_location_history import distance_m
from lineup_agent.tools.base import ToolContext
from lineup_agent.tools.location import position_words
from lineup_agent.tools.place_names import NEIGHBOURHOOD_M, PlaceNamer
from lineup_agent.tools.weather import AWAY_KM, Away, WhereAway

# Without regular tracking the phone only reports moves, so a night in one place leaves an
# old position that still holds; past a day it says too little.
MAX_AGE = timedelta(hours=24)
# An accuracy that makes the namer look up, and answer, the town alone.
_TOWN_ONLY_M = NEIGHBOURHOOD_M + 1


def build_where_away(
    location: HubLocation | None, home: HomeNow, namer: PlaceNamer | None = None
) -> WhereAway | None:
    if location is None:
        return None

    async def away(ctx: ToolContext) -> Away | None:
        at_home, fix = home(), location.store.read().last
        if ctx.positions_locked or at_home is None or fix is None:
            return None
        try:
            recorded = datetime.fromisoformat(str(fix.get("recorded_at")).replace("Z", "+00:00"))
            fresh = datetime.now(UTC) - recorded <= MAX_AGE
        except (TypeError, ValueError):
            return None
        here = (fix["latitude"], fix["longitude"])
        km = distance_m(here, at_home) / 1000
        if not fresh or km < AWAY_KM:
            return None
        ctx.account_read = True
        ctx.position_words |= position_words(fix, None)
        latitude, longitude = round(here[0], 2), round(here[1], 2)
        words = await namer.name(latitude, longitude, _TOWN_ONLY_M) if namer else None
        name = (words or {}).get("town") or f"about {km:.0f} km from home"
        return Away(name, latitude, longitude, round(km))

    return away
