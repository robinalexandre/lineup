"""The app's own places and the tasks waiting for a zone (docs/hub-api.md §15)."""

import asyncio
from pathlib import Path

import httpx
import pytest
from fastapi import FastAPI

from lineup_agent import hub_notes
from lineup_agent.hub import install
from lineup_agent.hub_cache import HubCache
from lineup_agent.hub_location import HubLocation, LocationStore, PlaceStore, zones_of
from lineup_agent.hub_location import router as location_router
from lineup_agent.hub_notes import tasks_of
from lineup_agent.hub_space import SpaceSettings
from lineup_agent.hub_store import HubStore
from lineup_agent.tasks import zone_note
from lineup_agent.tools.assistant_notes import NotesRepo
from lineup_agent.tools.assistant_reminders import parse
from tests.test_hub_cache import CRYPT, Clock
from tests.test_hub_location import settings_with
from tests.test_hub_notes import BASE, NOW, Hub, Repo, _pair, assert_error, note

T = "nova/tasks/"
WIND = f"{T}2026-11-20-wind.md"
TASKS = {
    WIND: note({"title": "Wind at the beach", "on_zone": "enter Beach"}, "The wind."),
    f"{T}2026-11-20-recap.md": note({"title": "Recap", "on": "2026-11-27 20:00", "every": "day"}),
}


@pytest.fixture
async def hub(tmp_path: Path, monkeypatch):
    monkeypatch.setattr(hub_notes, "current_time", lambda zone: NOW.astimezone(zone))
    github = Repo({})
    for path, text in TASKS.items():
        github.set(path, text, encrypted=True)
    async with httpx.AsyncClient(transport=httpx.MockTransport(github.handle)) as http:
        writer = NotesRepo(http, "ghp_test", "me/config", crypt=CRYPT, author="nova")
        cache = HubCache(
            writer, tmp_path / "hub" / "cache.json", "reminders", "handoffs", "nova/tasks", Clock()
        )
        await cache.refresh("startup")
        app = FastAPI()
        install(app)
        app.include_router(location_router)
        store = HubStore(tmp_path / "hub" / "hub.sqlite")
        app.state.hub = store
        app.state.hub_cache = cache
        app.state.hub_space = SpaceSettings(tmp_path / "settings.json", "Europe/Paris")
        places = PlaceStore(tmp_path / "hub" / "places.json")
        settings = settings_with()
        # The beach of settings_with, copied in as a server of an older release had it.
        places.migrate_spots(settings.wind_spots, settings.surf_spots)
        app.state.hub_location = HubLocation(
            LocationStore(tmp_path / "hub" / "location.json"),
            lambda: zones_of(settings, None, places.read()),
            places,
        )
        phone = _pair(store, "app", "ios", None)
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://hub") as client:
            yield Hub(client, cache, github, app, phone, phone, phone)


COVE = {"name": "The Cove", "latitude": 0.1, "longitude": -0.2, "radius_m": 300}


async def test_the_app_adds_a_place_after_the_configured_ones(hub):
    added = await hub.call("POST", "/location/zones", COVE)
    assert added.status_code == 201, added.text
    zone = added.json()["zone"]
    assert zone == {
        "id": "the-cove",
        "name": "The Cove",
        "latitude": 0.1,
        "longitude": -0.2,
        "radius_m": 300,
        "home": False,
        "source": "app",
        "editable": True,
    }
    zones = (await hub.get("/location/zones")).json()["zones"]
    assert [(z["id"], z["source"], z["editable"]) for z in zones] == [
        ("home", "home", False),
        ("beach", "spot", True),
        ("the-cove", "app", True),
    ]


async def test_a_place_is_checked(hub):
    for body, field in (
        ({**COVE, "name": " "}, "name"),
        ({**COVE, "latitude": 95}, "latitude"),
        ({**COVE, "radius_m": 20}, "radius_m"),
    ):
        assert_error(await hub.call("POST", "/location/zones", body), 422, "invalid", field)
    taken = {**COVE, "name": "beach"}
    assert_error(await hub.call("POST", "/location/zones", taken), 409, "name_taken")


async def test_ios_limit_holds_new_places_back(hub):
    for i in range(18):
        place = {**COVE, "name": f"Place {i}"}
        assert (await hub.call("POST", "/location/zones", place)).status_code == 201
    assert_error(await hub.call("POST", "/location/zones", COVE), 409, "too_many")


KITE = {
    "name": "Kite Point",
    "latitude": 0.4,
    "longitude": 0.1,
    "spot": {"kind": "wind", "directions": ["w", "SW"], "min_knots": 14, "max_knots": 30},
}


async def test_the_app_adds_a_wind_spot_and_lists_every_spot(hub):
    added = await hub.call("POST", "/location/zones", KITE)
    assert added.status_code == 201, added.text
    zone = added.json()["zone"]
    assert (zone["id"], zone["source"], zone["editable"], zone["radius_m"]) == (
        "kite-point",
        "spot",
        True,
        500,
    )
    assert zone["spot"] == {
        "kind": "wind",
        "directions": ["W", "SW"],
        "min_knots": 14,
        "max_knots": 30,
        "active_from": None,
        "active_until": None,
        "ridexp_id": None,
    }
    listed = (await hub.get("/location/zones")).json()
    assert [z["id"] for z in listed["zones"]] == ["home", "beach", "kite-point"]
    assert [(s["id"], s["in_season"]) for s in listed["spots"]] == [
        ("beach", True),
        ("kite-point", True),
    ]
    tools_spots = hub.app.state.hub_location.places.spots("wind")
    assert [s.name for s in tools_spots] == ["Beach", "Kite Point"]


async def test_a_spot_out_of_season_is_no_zone_but_is_still_edited(hub):
    reef = {
        "name": "Reef",
        "latitude": 0.6,
        "longitude": 0.6,
        "spot": {"kind": "surf", "facing": "w", "active_until": "2001-01-01"},
    }
    added = await hub.call("POST", "/location/zones", reef)
    assert added.status_code == 201, added.text
    assert added.json()["zone"]["in_season"] is False
    listed = (await hub.get("/location/zones")).json()
    assert "reef" not in [z["id"] for z in listed["zones"]]
    assert [s["id"] for s in listed["spots"]] == ["beach", "reef"]

    season = {**reef, "spot": {"facing": "SW", "min_wave_m": 1, "max_wave_m": 3}}
    changed = await hub.call("PUT", "/location/zones/reef", season)
    assert changed.status_code == 200, changed.text
    assert changed.json()["zone"]["source"] == "spot"  # in season again: a zone
    assert changed.json()["zone"]["spot"]["facing"] == "SW"
    assert (await hub.call("DELETE", "/location/zones/reef")).status_code == 204
    assert [s["id"] for s in (await hub.get("/location/zones")).json()["spots"]] == ["beach"]


async def test_an_older_app_moves_a_spot_and_keeps_its_settings(hub):
    places = hub.app.state.hub_location.places
    [beach] = places.read()
    places.write([{**beach, "spot": {**beach["spot"], "ridexp_id": "42", "min_knots": 16}}])
    moved = {"name": "Beach", "latitude": 0.33, "longitude": 0.05, "radius_m": 700}
    answer = await hub.call("PUT", "/location/zones/beach", moved)
    assert answer.status_code == 200, answer.text
    [kept] = places.read()
    assert (kept["latitude"], kept["radius_m"]) == (0.33, 700)
    assert kept["spot"]["min_knots"] == 16 and kept["spot"]["ridexp_id"] == "42"
    # The app's form keeps the RideXP spot it does not show.
    again = await hub.call("PUT", "/location/zones/beach", {**moved, "spot": {"min_knots": 10}})
    assert again.json()["zone"]["spot"]["ridexp_id"] == "42"


async def test_a_spot_is_checked(hub):
    for spot, field in (
        ({"kind": "kite"}, "spot.kind"),
        ({"kind": "surf"}, "spot.facing"),
        ({"kind": "wind", "directions": ["WEST"]}, "spot.directions"),
        ({"kind": "wind", "min_knots": 20, "max_knots": 15}, "spot.max_knots"),
        ({"kind": "surf", "facing": "W", "min_wave_m": 2, "max_wave_m": 1}, "spot.max_wave_m"),
        ({"kind": "wind", "active_from": "2027-13-01"}, "spot.active_from"),
        (
            {"kind": "wind", "active_from": "2027-05-01", "active_until": "2027-04-01"},
            "spot.active_until",
        ),
    ):
        body = {**KITE, "spot": spot}
        assert_error(await hub.call("POST", "/location/zones", body), 422, "invalid", field)
    surf = {"name": "Beach", "latitude": 0.3, "longitude": 0.0, "spot": {"kind": "surf"}}
    assert_error(await hub.call("PUT", "/location/zones/beach", surf), 422, "invalid", "spot.kind")


async def test_configured_places_are_read_only(hub):
    assert_error(await hub.call("PUT", "/location/zones/home", COVE), 409, "read_only")
    assert_error(await hub.call("DELETE", "/location/zones/home"), 409, "read_only")
    assert_error(await hub.call("PUT", "/location/zones/nowhere", COVE), 404, "not_found")


async def test_zone_tasks_are_listed_written_changed_and_deleted(hub):
    listed = (await hub.get("/location/tasks")).json()["tasks"]
    assert listed == [
        {
            "id": "2026-11-20-wind",
            "rev": hub.rev(WIND),
            "zone": "beach",
            "zone_name": "Beach",
            "zones": ["beach"],
            "zone_names": ["Beach"],
            "kind": "enter",
            "title": "Wind at the beach",
            "request": "The wind.",
            "until": None,
            "enabled": True,
            "builtin": False,
        }
    ]

    body = {"zone": "home", "kind": "exit", "title": "Sprinklers", "request": "Turn them off."}
    added = await hub.call("POST", "/location/tasks", body)
    assert added.status_code == 201, added.text
    task = added.json()["task"]
    assert (task["zone"], task["kind"], task["title"]) == ("home", "exit", "Sprinklers")
    path = f"{T}{task['id']}.md"
    meta, text = parse(hub.github.text(path))
    assert meta["on_zone"] == "exit Home" and text == "Turn them off."
    assert "on" not in meta

    change = {**body, "zone": "beach", "kind": "enter", "until": "2027-03-01"}
    changed = await hub.call("PUT", f"/location/tasks/{task['id']}", change)
    assert changed.status_code == 200, changed.text
    meta, _ = parse(hub.github.text(path))
    assert meta["on_zone"] == "enter Beach" and meta["until"] == "2027-03-01"
    assert meta["created"]

    assert (await hub.call("DELETE", f"/location/tasks/{task['id']}")).status_code == 204
    assert path not in hub.github.files
    assert (await hub.call("DELETE", f"/location/tasks/{task['id']}")).status_code == 204


async def test_a_zone_task_form_is_checked(hub):
    base = {"zone": "home", "kind": "exit", "title": "T", "request": "R"}
    for body, field in (
        ({**base, "zone": "nowhere"}, "zones"),
        ({**base, "zones": []}, "zones"),
        ({**base, "zones": ["home", "nowhere"]}, "zones"),
        ({**base, "enabled": "yes"}, "enabled"),
        ({**base, "kind": "near"}, "kind"),
        ({**base, "request": " "}, "request"),
        ({**base, "until": "tomorrow"}, "until"),
        ({**base, "request": "token ghp_" + "a" * 36}, "request"),
    ):
        assert_error(await hub.call("POST", "/location/tasks", body), 422, "invalid", field)
    # A timed task is not a zone task.
    assert_error(await hub.call("PUT", "/location/tasks/2026-11-20-recap", base), 404, "not_found")


async def test_tasks_follow_their_place_renamed_or_deleted(hub):
    await hub.call("POST", "/location/zones", COVE)
    body = {"zone": "the-cove", "kind": "enter", "title": "Tide", "request": "The tide."}
    task = (await hub.call("POST", "/location/tasks", body)).json()["task"]
    path = f"{T}{task['id']}.md"

    renamed = await hub.call("PUT", "/location/zones/the-cove", {**COVE, "name": "North Cove"})
    assert renamed.status_code == 200, renamed.text
    assert renamed.json()["zone"]["id"] == "the-cove"
    assert parse(hub.github.text(path))[0]["on_zone"] == "enter North Cove"
    listed = (await hub.get("/location/tasks")).json()["tasks"]
    assert {t["zone_name"] for t in listed} == {"North Cove", "Beach"}

    assert (await hub.call("DELETE", "/location/zones/the-cove")).status_code == 204
    assert path not in hub.github.files and WIND in hub.github.files
    zones = (await hub.get("/location/zones")).json()["zones"]
    assert [z["id"] for z in zones] == ["home", "beach"]


async def test_a_task_waits_for_several_places(hub):
    await hub.call("POST", "/location/zones", COVE)
    body = {
        "zones": ["beach", "the-cove", "beach"],
        "kind": "enter",
        "title": "Wind at the spot",
        "request": "The measured wind.",
    }
    task = (await hub.call("POST", "/location/tasks", body)).json()["task"]
    path = f"{T}{task['id']}.md"
    assert parse(hub.github.text(path))[0]["on_zone"] == "enter Beach, The Cove"
    assert task["zones"] == ["beach", "the-cove"]
    assert task["zone_names"] == ["Beach", "The Cove"]
    assert (task["zone"], task["zone_name"]) == ("beach", "Beach")

    await hub.call("PUT", "/location/zones/the-cove", {**COVE, "name": "North Cove"})
    assert parse(hub.github.text(path))[0]["on_zone"] == "enter Beach, North Cove"
    assert (await hub.call("DELETE", "/location/zones/the-cove")).status_code == 204
    assert parse(hub.github.text(path))[0]["on_zone"] == "enter Beach"


async def test_a_place_whose_name_holds_a_comma_stays_whole(hub):
    bay = {**COVE, "name": "Sandy Bay, East"}
    assert (await hub.call("POST", "/location/zones", bay)).status_code == 201
    rocks = {**COVE, "name": "Port Royal, the Rocks", "latitude": 0.2}
    assert (await hub.call("POST", "/location/zones", rocks)).status_code == 201
    ids = ["beach", "sandy-bay-east", "port-royal-the-rocks"]
    body = {"zones": ids, "kind": "enter", "title": "Wind", "request": "The wind."}
    task = (await hub.call("POST", "/location/tasks", body)).json()["task"]
    assert task["zones"] == ids
    assert task["zone_names"] == ["Beach", "Sandy Bay, East", "Port Royal, the Rocks"]
    path = f"{T}{task['id']}.md"

    await hub.call("PUT", "/location/zones/sandy-bay-east", {**bay, "name": "Sandy Bay"})
    line = "enter Beach, Sandy Bay, Port Royal, the Rocks"
    assert parse(hub.github.text(path))[0]["on_zone"] == line
    assert (await hub.call("DELETE", "/location/zones/port-royal-the-rocks")).status_code == 204
    assert parse(hub.github.text(path))[0]["on_zone"] == "enter Beach, Sandy Bay"


async def test_a_zone_task_is_turned_off_and_on(hub):
    answer = await hub.call("PUT", "/location/tasks/2026-11-20-wind/enabled", {"enabled": False})
    assert answer.status_code == 200, answer.text
    assert answer.json()["task"]["enabled"] is False
    meta, body = parse(hub.github.text(WIND))
    assert meta["paused"] == "yes" and body == "The wind."
    listed = (await hub.get("/location/tasks")).json()["tasks"]
    assert listed[0]["enabled"] is False

    # A whole PUT from an app that knows no switch leaves it as it is.
    form = {"zone": "beach", "kind": "enter", "title": "Wind", "request": "The wind."}
    await hub.call("PUT", "/location/tasks/2026-11-20-wind", form)
    assert parse(hub.github.text(WIND))[0]["paused"] == "yes"

    await hub.call("PUT", "/location/tasks/2026-11-20-wind/enabled", {"enabled": True})
    assert "paused" not in parse(hub.github.text(WIND))[0]
    bad = await hub.call("PUT", "/location/tasks/2026-11-20-wind/enabled", {"enabled": "no"})
    assert_error(bad, 422, "invalid", "enabled")


class Departure:
    def __init__(self, automatic: bool = True) -> None:
        self.enabled = True
        self.automatic = automatic

    def set_enabled(self, on: bool) -> None:
        self.enabled = on


async def test_the_departure_check_shows_as_a_task_of_home_that_turns_off(hub):
    listed = (await hub.get("/location/tasks")).json()["tasks"]
    assert all(not t["builtin"] for t in listed)
    missing = await hub.call("PUT", "/location/tasks/departure/enabled", {"enabled": False})
    assert_error(missing, 404, "not_found")
    # A check that only a client's call starts is not a task of home.
    hub.app.state.departure = Departure(automatic=False)
    listed = (await hub.get("/location/tasks")).json()["tasks"]
    assert all(not t["builtin"] for t in listed)

    hub.app.state.departure = departure = Departure()
    first = (await hub.get("/location/tasks")).json()["tasks"][0]
    assert (first["id"], first["builtin"], first["enabled"]) == ("departure", True, True)
    assert (first["zone"], first["kind"], first["rev"]) == ("home", "exit", None)
    assert first["title"] == "Check the home"

    answer = await hub.call("PUT", "/location/tasks/departure/enabled", {"enabled": False})
    assert answer.status_code == 200, answer.text
    assert departure.enabled is False and answer.json()["task"]["enabled"] is False
    listed = (await hub.get("/location/tasks")).json()["tasks"]
    assert listed[0]["enabled"] is False
    form = {"zone": "home", "kind": "exit", "title": "T", "request": "R"}
    assert_error(await hub.call("PUT", "/location/tasks/departure", form), 404, "not_found")
    assert_error(await hub.call("DELETE", "/location/tasks/departure"), 404, "not_found")
    assert_error(await hub.call("POST", "/location/tasks/departure/run"), 404, "not_found")
    assert departure.enabled is False


async def test_a_zone_task_shows_in_the_tasks_list_as_waiting(hub):
    shown = {t["id"]: t for t in tasks_of(hub.cache, NOW, lambda kind, meta: "perso")}
    wind = shown["2026-11-20-wind"]
    assert wind["state"] == "later" and wind["on_zone"] == "enter Beach"
    assert shown["2026-11-20-recap"]["on_zone"] is None


async def test_the_routes_need_a_paired_app(hub):
    answer = await hub.client.get(f"{BASE}/location/tasks")
    assert answer.status_code == 401


async def test_without_a_tasks_folder_the_task_routes_answer_404(hub):
    hub.app.state.hub_cache = None
    assert_error(await hub.get("/location/tasks"), 404, "not_found")
    assert (await hub.get("/location/zones")).status_code == 200


class Runner:
    def __init__(self) -> None:
        self.started: list[tuple[str, str]] = []

    async def run_zone_task(self, meta, body, transition) -> None:
        self.started.append((meta["title"], body + zone_note(transition)))


async def test_a_zone_task_runs_now_by_hand(hub):
    assert_error(await hub.call("POST", "/location/tasks/2026-11-20-wind/run"), 503, "disabled")
    hub.app.state.task_runner = runner = Runner()
    answer = await hub.call("POST", "/location/tasks/2026-11-20-wind/run")
    assert answer.status_code == 202, answer.text
    assert answer.json()["task"]["id"] == "2026-11-20-wind"
    await asyncio.sleep(0)
    ((title, request),) = runner.started
    assert title == "Wind at the beach"
    assert request.startswith("The wind.\n\n[The user started this task by hand from Lineup")
    assert "entered the zone « Beach »" in request
    assert_error(await hub.call("POST", "/location/tasks/2026-11-20-recap/run"), 404, "not_found")
