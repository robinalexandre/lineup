"""The forecasts where the user is, away from home (tools/whereabouts.py)."""

from datetime import UTC, datetime, timedelta

import httpx
import pytest
import respx

from lineup_agent.config import WindSpot
from lineup_agent.hub_location import HubLocation, LocationStore
from lineup_agent.prompts import PromptConfig, build_system_prompt
from lineup_agent.tools.place_names import NOMINATIM_SEARCH, PlaceNamer
from lineup_agent.tools.weather import (
    FORECAST_URL,
    GEOCODING_URL,
    OpenMeteo,
    build_weather_tools,
    build_wind_tools,
)
from lineup_agent.tools.whereabouts import build_where_away

DAY = "2026-10-14"
HOME = (10.0, 20.0)
# About 111 km north of home.
THERE = (11.00123, 20.00456)
LAKE = WindSpot(name="Lake", latitude=10.1, longitude=20.0, min_knots=13)
REVERSE = NOMINATIM_SEARCH.rsplit("/", 1)[0] + "/reverse"


def weather_json(high=19):
    return {
        "current": {"temperature_2m": 12},
        "hourly": {"time": []},
        "daily": {
            "time": [DAY],
            "weather_code": [3],
            "temperature_2m_max": [high],
            "temperature_2m_min": [10],
            "precipitation_probability_max": [0],
            "precipitation_sum": [0],
            "wind_speed_10m_max": [20],
            "wind_gusts_10m_max": [45],
            "sunrise": [f"{DAY}T08:10"],
            "sunset": [f"{DAY}T19:05"],
        },
    }


def wind_json(knots=15):
    return {
        "hourly": {
            "time": [f"{DAY}T{h:02d}:00" for h in range(24)],
            "wind_speed_10m": [knots] * 24,
            "wind_gusts_10m": [knots + 5] * 24,
            "wind_direction_10m": [225] * 24,
        },
        "daily": {"sunrise": [f"{DAY}T08:10"], "sunset": [f"{DAY}T19:05"]},
    }


@pytest.fixture
async def http():
    async with httpx.AsyncClient() as client:
        yield client


@pytest.fixture
def meteo(http, monkeypatch):
    client = OpenMeteo(http, "Europe/Paris")
    monkeypatch.setattr(client, "now_hour", lambda: f"{DAY}T00:00")
    return client


@pytest.fixture
def whereabouts(tmp_path):
    def at(position=THERE, *, hours_ago=8, namer=None):
        location = HubLocation(LocationStore(tmp_path / "location.json"), zones=lambda: [])
        recorded = datetime.now(UTC) - timedelta(hours=hours_ago)
        location.store.record(
            {
                "latitude": position[0],
                "longitude": position[1],
                "accuracy_m": 14,
                "recorded_at": recorded.isoformat(),
                "device": "phone",
            }
        )
        return build_where_away(location, lambda: HOME, namer)

    return at


@respx.mock
async def test_the_weather_at_home_comes_with_the_place_the_user_is_in(
    http, meteo, whereabouts, ctx
):
    route = respx.get(FORECAST_URL).respond(json=weather_json())
    reverse = respx.get(REVERSE).respond(json={"address": {"town": "Port Town", "road": "Quay"}})
    away = whereabouts(namer=PlaceNamer(http))
    (tool,) = build_weather_tools(meteo, home=HOME, language="en", away=away)

    result = await tool.handler({"days": 1}, ctx)

    assert result["place"]["name"] == "home"
    there = result["where_the_user_is"]
    assert there["place"] == {"name": "Port Town", "km_from_home": 111}
    assert there["days"][0]["max_c"] == 19
    # Neither service gets more than about 1 km of precision.
    asked = {c.request.url.params["latitude"] for c in route.calls}
    assert asked == {"10.0", "11.0"}
    assert reverse.calls.last.request.url.params["lat"] == "11.000000"
    assert "Quay" not in str(result) and "11.0" not in str(there)


@respx.mock
async def test_the_request_then_counts_as_one_that_read_the_position(meteo, whereabouts, ctx):
    respx.get(FORECAST_URL).respond(json=weather_json())
    (tool,) = build_weather_tools(meteo, home=HOME, language="en", away=whereabouts())

    result = await tool.handler({}, ctx)

    assert result["where_the_user_is"]["place"]["name"] == "about 111 km from home"
    assert ctx.account_read and ctx.position_words


@pytest.mark.parametrize(
    "case", [{"position": (10.1, 20.0)}, {"hours_ago": 25}], ids=["near home", "old position"]
)
@respx.mock
async def test_nothing_is_added_near_home_or_from_an_old_position(meteo, whereabouts, ctx, case):
    respx.get(FORECAST_URL).respond(json=weather_json())
    (tool,) = build_weather_tools(meteo, home=HOME, language="en", away=whereabouts(**case))

    assert "where_the_user_is" not in await tool.handler({}, ctx)
    assert not ctx.account_read and not ctx.position_words


@respx.mock
async def test_a_device_whose_positions_are_locked_learns_nothing(meteo, whereabouts, ctx):
    ctx.positions_locked = True
    respx.get(FORECAST_URL).respond(json=weather_json())
    (tool,) = build_weather_tools(meteo, home=HOME, language="en", away=whereabouts())

    assert "where_the_user_is" not in await tool.handler({}, ctx)


@pytest.mark.parametrize(("latitude", "added"), [(10.02, True), (45.75, False)])
@respx.mock
async def test_the_home_town_by_name_counts_as_home_and_another_city_does_not(
    meteo, whereabouts, ctx, latitude, added
):
    respx.get(GEOCODING_URL).respond(
        json={"results": [{"name": "Town", "latitude": latitude, "longitude": 20.0}]}
    )
    respx.get(FORECAST_URL).respond(json=weather_json())
    (tool,) = build_weather_tools(meteo, home=HOME, language="en", away=whereabouts())

    assert ("where_the_user_is" in await tool.handler({"place": "Town"}, ctx)) is added


@respx.mock
async def test_home_still_answers_when_the_other_forecast_fails(meteo, whereabouts, ctx):
    respx.get(FORECAST_URL, params={"latitude": "11.0"}).respond(503)
    respx.get(FORECAST_URL, params={"latitude": "10.0"}).respond(json=weather_json())
    (tool,) = build_weather_tools(meteo, home=HOME, language="en", away=whereabouts())

    result = await tool.handler({"days": 1}, ctx)

    assert result["days"][0]["max_c"] == 19
    assert "error" in result["where_the_user_is"]


@respx.mock
async def test_the_wind_covers_a_place_without_a_saved_spot(meteo, whereabouts, ctx):
    respx.get(FORECAST_URL, params={"latitude": "11.0"}).respond(json=wind_json(18))
    respx.get(FORECAST_URL, params={"latitude": "10.1"}).respond(json=wind_json(8))
    (tool,) = build_wind_tools(meteo, [LAKE], model="meteofrance_seamless", away=whereabouts())

    result = await tool.handler({"days": 1}, ctx)

    assert [s["name"] for s in result["spots"]] == ["Lake"]
    there = result["where_the_user_is"]
    assert there["min_knots"] == 13 and there["source"]["model"] == "best_match"
    assert there["days"][0]["rideable_windows"][0]["avg_knots"] == 18


@respx.mock
async def test_a_saved_spot_nearby_stands_for_the_place_even_out_of_season(meteo, whereabouts, ctx):
    beach = WindSpot(name="Beach", latitude=11.05, longitude=20.0, active_until="2026-08-31")
    route = respx.get(FORECAST_URL).respond(json=[wind_json(), wind_json()])
    (tool,) = build_wind_tools(meteo, [LAKE, beach], model="best_match", away=whereabouts())

    result = await tool.handler({"days": 1}, ctx)

    assert [s["name"] for s in result["spots"]] == ["Lake", "Beach"]
    assert result["where_the_user_is"]["saved_spots_there"] == ["Beach"]
    assert route.call_count == 1


@respx.mock
async def test_a_named_spot_is_answered_alone(meteo, whereabouts, ctx):
    respx.get(FORECAST_URL).respond(json=wind_json())
    (tool,) = build_wind_tools(meteo, [LAKE], model="best_match", away=whereabouts())

    assert "where_the_user_is" not in await tool.handler({"spot": "Lake"}, ctx)


def test_the_prompt_asks_for_a_line_where_the_user_is_only_with_the_location():
    tools = {"get_weather", "get_wind_forecast"}
    without = build_system_prompt(PromptConfig("Nova", "en", "UTC", tools=tools))
    with_it = build_system_prompt(
        PromptConfig("Nova", "en", "UTC", tools=tools | {"get_my_location"})
    )
    assert "where_the_user_is" not in without
    assert "get_weather or get_wind_forecast answers with where_the_user_is" in with_it
