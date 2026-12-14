"""The places the user keeps (``places.json`` in the hub's folder), the wind and surf spots
among them.

A place is a name, a centre and a radius. A spot is a place with a ``spot`` object: its kind
(``wind`` or ``surf``) and its sport settings, those of ``config.WindSpot`` and
``config.SurfSpot``. They are added, changed and removed in the Lineup app (hub_location.py);
the activity alerts and the wind and surf tools read them from here.

``WIND_SPOTS`` and ``SURF_SPOTS`` are deprecated: the spots they still hold are copied here
once (``migrate_spots``), then those settings are ignored.
"""

from __future__ import annotations

import json
import logging
import os
from collections.abc import Callable
from datetime import UTC, date, datetime
from pathlib import Path
from typing import Any

from pydantic import ValidationError

from lineup_agent.config import Settings, SurfSpot, WindSpot, in_season

log = logging.getLogger(__name__)

PLACES_FILE = "places.json"
SPOT_KINDS = ("wind", "surf")
# A spot's zone, when it has no radius of its own.
SPOT_RADIUS_M = 500
# Set once WIND_SPOTS and SURF_SPOTS were copied in: from then on they are ignored.
MIGRATED = "spots_migrated_at"

Spot = WindSpot | SurfSpot


def zone_id(name: str) -> str:
    slug = "".join(c if c.isalnum() else "-" for c in name.strip().lower())
    return "-".join(part for part in slug.split("-") if part) or "zone"


def free_id(name: str, taken: set[str]) -> str:
    base = zone_id(name)
    zid, n = base, 2
    while zid in taken:
        zid, n = f"{base}-{n}", n + 1
    return zid


def places_file(settings: Settings) -> Path:
    return Path(settings.hub_path) / PLACES_FILE


def spot_kind(place: dict[str, Any]) -> str | None:
    spot = place.get("spot")
    kind = spot.get("kind") if isinstance(spot, dict) else None
    return kind if kind in SPOT_KINDS else None


def spot_model(place: dict[str, Any]) -> Spot | None:
    """The spot a place is, as the forecasts read it; None for a plain place or one whose
    settings no longer read."""
    kind = spot_kind(place)
    if kind is None:
        return None
    settings = {k: v for k, v in place["spot"].items() if k != "kind"}
    model = WindSpot if kind == "wind" else SurfSpot
    try:
        return model(
            **settings,
            name=place.get("name"),
            latitude=place.get("latitude"),
            longitude=place.get("longitude"),
        )
    except (ValidationError, TypeError):
        log.warning("The spot %s does not read, left out", place.get("id"))
        return None


def spot_settings(spot: Spot) -> dict[str, Any]:
    """A spot's ``spot`` object: its kind and sport settings, without its place."""
    kind = "wind" if isinstance(spot, WindSpot) else "surf"
    data = spot.model_dump(mode="json", exclude={"name", "latitude", "longitude"})
    return {"kind": kind, **data}


def place_in_season(place: dict[str, Any], day: date) -> bool:
    """A plain place always is; a spot within its season."""
    if spot_kind(place) is None:
        return True
    spot = spot_model(place)
    return spot is not None and in_season(spot, day)


class PlaceStore:
    """The places, in the order they were added. Its listeners hear of every write."""

    def __init__(self, file: Path) -> None:
        self._file = file
        self._listeners: list[Callable[[], None]] = []

    def _data(self) -> dict[str, Any]:
        try:
            data = json.loads(self._file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return {}
        return data if isinstance(data, dict) else {}

    def read(self) -> list[dict[str, Any]]:
        places = self._data().get("places")
        return [p for p in places if isinstance(p, dict)] if isinstance(places, list) else []

    def write(self, places: list[dict[str, Any]], **marks: Any) -> None:
        data = {**self._data(), **marks, "places": places}
        self._file.parent.mkdir(parents=True, exist_ok=True)
        tmp = self._file.with_name(self._file.name + ".tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
        os.chmod(tmp, 0o600)
        tmp.replace(self._file)
        for listener in self._listeners:
            try:
                listener()
            except Exception:
                log.exception("A places listener failed")

    def observe(self, listener: Callable[[], None]) -> None:
        self._listeners.append(listener)

    def spots(self, kind: str | None = None) -> list[Spot]:
        """The spots, of one kind or both, as the forecasts read them."""
        found = []
        for place in self.read():
            if spot_kind(place) is None or (kind is not None and spot_kind(place) != kind):
                continue
            if (spot := spot_model(place)) is not None:
                found.append(spot)
        return found

    def migrate_spots(self, wind: list[WindSpot], surf: list[SurfSpot]) -> int:
        """Copies the spots of WIND_SPOTS and SURF_SPOTS in, once: after that the settings
        are ignored, a spot changed or removed in the app stays so. Back: how many."""
        data = self._data()
        if data.get(MIGRATED):
            if wind or surf:
                log.warning(
                    "WIND_SPOTS and SURF_SPOTS are ignored: the spots were copied to the places "
                    "on %s, change them in the Lineup app",
                    data[MIGRATED],
                )
            return 0
        if not (wind or surf):
            return 0
        kept = self.read()
        taken = {str(p.get("id")) for p in kept}
        added = []
        for spot in [*wind, *surf]:
            zid = free_id(spot.name, taken)
            taken.add(zid)
            added.append(
                {
                    "id": zid,
                    "name": spot.name,
                    "latitude": spot.latitude,
                    "longitude": spot.longitude,
                    "radius_m": SPOT_RADIUS_M,
                    "spot": spot_settings(spot),
                }
            )
        now = datetime.now(UTC).replace(microsecond=0).isoformat().replace("+00:00", "Z")
        self.write([*added, *kept], **{MIGRATED: now})
        log.info(
            "Copied %d spot(s) from WIND_SPOTS and SURF_SPOTS to the places (%s); those settings "
            "are ignored from now on",
            len(added),
            self._file,
        )
        return len(added)


_STORES: dict[Path, PlaceStore] = {}


def place_store(file: Path) -> PlaceStore:
    """One store per file, so the routes' writes reach the listeners of the tools."""
    key = file.resolve()
    if key not in _STORES:
        _STORES[key] = PlaceStore(file)
    return _STORES[key]
