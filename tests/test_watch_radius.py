"""A watch's radius in metres (docs/hub-api.md §26, "The radius"): 100 m to 1,000 km,
``radius_m`` the truth, ``radius_km`` kept as whole kilometres for older apps. No network."""

import pytest

from lineup_agent.watch_sites import SiteResult, WatchQuery, _criteria_words, radius_words
from lineup_agent.watches import (
    build_watch_tools,
    criteria_json,
    detail_json,
    merge,
    query_of,
    spec_from,
)
from tests.test_watch_places import HOME, PLACES, hub, make, offer_at  # noqa: F401
from tests.test_watches import NOW

# About 330 m and 780 m north of home.
CLOSE = (HOME[0] + 0.003, HOME[1])
FURTHER = (HOME[0] + 0.007, HOME[1])


def test_metres_win_and_older_apps_get_whole_kilometres_rounded_up():
    spec = spec_from({"query": "box", "criteria": {"place": "Home", "radius_m": 500}})
    assert (spec.criteria["radius_m"], spec.criteria["radius_km"]) == (500, 1)
    both = spec_from({"query": "box", "criteria": {"radius_m": 2500, "radius_km": 9}})
    assert (both.criteria["radius_m"], both.criteria["radius_km"]) == (2500, 3)
    # The chat or an older app: kilometres only.
    older = spec_from({"query": "box", "criteria": {"radius_km": 7}})
    assert (older.criteria["radius_m"], older.criteria["radius_km"]) == (7000, 7)
    assert spec_from({"query": "box"}).criteria["radius_m"] is None
    for wrong in ({"radius_m": 50}, {"radius_m": 1_000_001}, {"radius_km": 0}):
        with pytest.raises(ValueError, match=next(iter(wrong))):
            spec_from({"query": "box", "criteria": wrong})


def test_an_older_app_sending_back_the_kilometres_it_was_shown_keeps_the_metres():
    spec = spec_from({"query": "box", "criteria": {"place": "Home", "radius_m": 500}})
    kept = spec_from({"criteria": {"place": "Home", "radius_km": 1}}, spec)
    assert kept.criteria["radius_m"] == 500
    changed = spec_from({"criteria": {"place": "Home", "radius_km": 2}}, spec)
    assert (changed.criteria["radius_m"], changed.criteria["radius_km"]) == (2000, 2)
    # A newer app's edit without criteria keeps them all.
    assert spec_from({"name": "Garage"}, spec).criteria["radius_m"] == 500


def test_a_watch_saved_before_metres_reads_as_its_kilometres():
    assert criteria_json({"place": "Lyon", "radius_km": 4})["radius_m"] == 4000
    assert criteria_json({"place": "Lyon", "radius_km": None})["radius_m"] is None


def test_offers_are_judged_by_the_metres(make):  # noqa: F811
    store, _ = make()
    criteria = {"place": "near home", "radius_m": 500}
    watch = store.add(spec_from({"query": "box", "criteria": criteria}, None, PLACES))
    merge(watch, {"any": SiteResult([
        offer_at("Box close", "https://a.example.com/1", 90, CLOSE),
        offer_at("Box further", "https://a.example.com/2", 80, FURTHER),
    ])}, NOW)  # fmt: skip
    matching = {o["title"]: o["match"] for o in watch["offers"]}
    assert matching == {"Box close": True, "Box further": False}
    detail = detail_json(watch)["criteria"]
    assert (detail["radius_m"], detail["radius_km"]) == (500, 1)


def test_the_searches_read_the_radius_in_metres_or_kilometres():
    assert [radius_words(m) for m in (500, 2000, 2500)] == ["500 m", "2 km", "2.5 km"]
    assert "(within 500 m)" in _criteria_words(WatchQuery("box", place="Paris", radius_m=500))
    assert "(within 3 km)" in _criteria_words(WatchQuery("box", place="Paris", radius_km=3))
    watch = {"query": "box", "kind": "other", "criteria": {"place": "Paris", "radius_m": 500}}
    assert query_of(watch).radius_m == 500


async def test_the_chat_takes_metres(make, ctx):  # noqa: F811
    from lineup_agent.tools import ToolRegistry

    store, runner = make()
    tools = build_watch_tools(store, runner, language="en")
    schema = next(t for t in tools if t.name == "create_watch").input_schema
    assert "radius_m" in schema["properties"]
    made = await ToolRegistry(tools).run(
        "create_watch", {"query": "box", "place": "near home", "radius_m": 500}, ctx
    )
    assert store.watches[0]["criteria"]["radius_m"] == 500
    assert "within 500 m" in made["place"]


def test_the_hub_lists_the_feature_and_keeps_the_metres(hub):  # noqa: F811
    base = "/hub/v1"
    assert "watches_radius_m" in hub.get(f"{base}/about").json()["features"]
    made = hub.post(
        f"{base}/watches", json={"query": "box", "criteria": {"place": "Home", "radius_m": 500}}
    ).json()["watch"]
    assert (made["criteria"]["radius_m"], made["criteria"]["radius_km"]) == (500, 1)
    # An older app's edit with the kilometres it decoded.
    kept = hub.patch(
        f"{base}/watches/{made['id']}", json={"criteria": {"place": "Home", "radius_km": 1}}
    ).json()["watch"]["criteria"]
    assert kept["radius_m"] == 500
    wrong = hub.post(f"{base}/watches", json={"query": "x", "criteria": {"radius_m": 50}})
    assert wrong.status_code == 422 and wrong.json()["field"] == "criteria.radius_m"
