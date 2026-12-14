"""The places store and the spots among them (places.py)."""

import json
import logging
from pathlib import Path

from lineup_agent.config import SurfSpot, WindSpot
from lineup_agent.places import MIGRATED, PlaceStore, place_store, spot_model

BEACH = WindSpot(
    name="North Beach",
    latitude=0.0,
    longitude=0.0,
    directions=["W", "SW"],
    min_knots=14,
    ridexp_id="123",
)
BAY = SurfSpot(name="South Bay", latitude=1.0, longitude=1.0, facing="W", active_until="2030-01-01")


def test_the_spots_of_the_settings_are_copied_in_once(tmp_path: Path, caplog):
    store = PlaceStore(tmp_path / "places.json")
    cove = {"id": "cove", "name": "Cove", "latitude": 0.5, "longitude": 0.5, "radius_m": 200}
    store.write([cove])
    with caplog.at_level(logging.INFO):
        assert store.migrate_spots([BEACH], [BAY]) == 2
    assert "Copied 2 spot(s)" in caplog.text
    places = store.read()
    assert [p["id"] for p in places] == ["north-beach", "south-bay", "cove"]
    assert places[0]["radius_m"] == 500
    assert places[0]["spot"] == {
        "kind": "wind",
        "directions": ["W", "SW"],
        "min_knots": 14.0,
        "max_knots": None,
        "active_from": None,
        "active_until": None,
        "ridexp_id": "123",
    }
    assert places[1]["spot"]["kind"] == "surf" and places[1]["spot"]["facing"] == "W"
    assert store.spots("wind") == [BEACH] and store.spots("surf") == [BAY]
    assert json.loads((tmp_path / "places.json").read_text())[MIGRATED]


def test_after_the_copy_the_settings_never_overwrite_nor_add(tmp_path: Path, caplog):
    store = PlaceStore(tmp_path / "places.json")
    store.migrate_spots([BEACH], [BAY])
    beach, bay = store.read()
    moved = {**beach, "latitude": 0.3, "spot": {**beach["spot"], "min_knots": 18}}
    store.write([moved])  # moved and changed in the app; the bay removed

    later = WindSpot(name="Lake", latitude=2.0, longitude=2.0)
    with caplog.at_level(logging.WARNING):
        assert store.migrate_spots([BEACH, later], [BAY]) == 0
    assert "ignored" in caplog.text
    assert store.read() == [moved]
    [spot] = store.spots()
    assert (spot.latitude, spot.min_knots) == (0.3, 18)


def test_nothing_to_copy_writes_nothing(tmp_path: Path):
    store = PlaceStore(tmp_path / "places.json")
    assert store.migrate_spots([], []) == 0
    assert not (tmp_path / "places.json").exists()


def test_a_spot_that_no_longer_reads_is_left_out(tmp_path: Path):
    store = PlaceStore(tmp_path / "places.json")
    broken = {"id": "x", "name": "X", "latitude": 0, "longitude": 0, "radius_m": 500}
    store.write([{**broken, "spot": {"kind": "surf"}}, {**broken, "spot": {"kind": "kite"}}])
    assert store.spots() == []
    assert spot_model(broken) is None


def test_writes_keep_the_mark_and_reach_the_listeners(tmp_path: Path):
    file = tmp_path / "places.json"
    store = place_store(file)
    assert place_store(file) is store
    heard = []
    store.observe(lambda: heard.append(len(store.read())))
    store.migrate_spots([BEACH], [])
    store.write([])
    assert heard == [1, 0]
    assert json.loads(file.read_text())[MIGRATED]
