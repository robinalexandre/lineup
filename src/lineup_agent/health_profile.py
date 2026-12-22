"""The user's health profile (docs/health-profile.md): what they fill in themselves (weight,
height, year of birth, sex, usual activity, goal), the day's targets they chose, and whether
their weight may come up unasked. Kept in one file on this server.

A target comes from the profile, else from the server's settings (MEALS_KCAL_TARGET,
MEALS_PROTEIN_TARGET_G), else there is none: nobody is measured against a stranger's figures.
What the profile suggests is an estimate (Mifflin-St Jeor), never applied by itself.
"""

from __future__ import annotations

import json
import logging
import os
import threading
from collections.abc import Callable, Mapping
from dataclasses import dataclass, field
from datetime import UTC, date, datetime
from pathlib import Path
from typing import Any

log = logging.getLogger(__name__)

Band = tuple[int, int]

SEXES = ("female", "male")
# How many times the energy at rest a day of that kind takes.
ACTIVITY = {"sedentary": 1.2, "light": 1.375, "moderate": 1.55, "high": 1.725}
# goal -> (share of the maintenance energy, grams of protein per kg: low, high).
GOALS = {"lose": (0.85, 1.6, 2.0), "maintain": (1.0, 1.2, 1.6), "gain": (1.1, 1.6, 2.2)}
WORDS_LIMIT = 200
NUMBERS = {"weight_kg": (20.0, 400.0), "height_cm": (90.0, 250.0)}
TARGETS = {"kcal": (500, 10_000), "protein_g": (10, 500)}
ADULT = 18
UNDERWEIGHT_BMI = 18.5
# Above this BMI, protein is counted on the weight at this BMI.
PROTEIN_BMI = 27.0
# A suggestion never goes under this (kcal a day).
FLOOR = {"female": 1200, "male": 1500, None: 1500}
NEEDED = ("weight_kg", "height_cm", "birth_year", "activity")


class ProfileError(ValueError):
    def __init__(self, field_name: str, detail: str) -> None:
        super().__init__(detail)
        self.field = field_name


def _is_number(value: Any) -> bool:
    return isinstance(value, int | float) and not isinstance(value, bool)


def _between(name: str, value: Any, low: float, high: float) -> float:
    if not _is_number(value) or not low <= value <= high:
        raise ProfileError(name, f"{name} must be a number between {low:g} and {high:g}.")
    return float(value)


def _one_of(name: str, value: Any, allowed: tuple[str, ...]) -> str:
    if value not in allowed:
        raise ProfileError(name, f"{name} must be one of {', '.join(allowed)}.")
    return value


def _band(name: str, value: Any) -> list[int]:
    if not isinstance(value, list) or len(value) != 2:
        raise ProfileError(name, f"{name} must be two numbers, low then high.")
    low, high = (round(_between(name, v, *TARGETS[name])) for v in value)
    if low > high:
        raise ProfileError(name, f"{name} must be two numbers, low then high.")
    return [low, high]


def _checked(name: str, value: Any, today: date) -> Any:
    if name in NUMBERS:
        return round(_between(name, value, *NUMBERS[name]), 1)
    if name == "birth_year":
        return round(_between(name, value, today.year - 120, today.year))
    if name == "sex":
        return _one_of(name, value, SEXES)
    if name == "activity":
        return _one_of(name, value, tuple(ACTIVITY))
    if name == "goal":
        return _one_of(name, value, tuple(GOALS))
    if name == "goal_words":
        if not isinstance(value, str):
            raise ProfileError(name, "goal_words must be text.")
        words = " ".join(value.split())
        if len(words) > WORDS_LIMIT:
            raise ProfileError(name, f"goal_words holds {WORDS_LIMIT} characters at most.")
        return words or None
    if name == "weight_unasked":
        if not isinstance(value, bool):
            raise ProfileError(name, "weight_unasked must be true or false.")
        return value
    return _band(name, value)


FIELDS = (
    "weight_kg",
    "height_cm",
    "birth_year",
    "sex",
    "activity",
    "goal",
    "goal_words",
    "kcal",
    "protein_g",
    "weight_unasked",
)


def suggest(profile: Mapping[str, Any], weight: float | None, today: date) -> dict[str, Any]:
    """The day's energy and protein a standard formula gives for this profile, as bands, with
    what is ``missing`` for the energy, and ``held`` when it gives none or holds it back:
    ``minor`` (no figure under 18) or ``underweight`` (never less than what keeps the
    weight)."""
    known = {**profile, "weight_kg": weight}
    missing = [name for name in NEEDED if known.get(name) is None]
    out: dict[str, Any] = {"kcal": None, "protein_g": None, "missing": missing, "held": None}
    birth_year, height, sex = (profile.get(k) for k in ("birth_year", "height_cm", "sex"))
    age = today.year - birth_year if birth_year is not None else None
    if age is not None and age < ADULT:
        return {**out, "held": "minor"}
    if weight is None:
        return out
    goal = profile.get("goal") or "maintain"
    square = (height / 100) ** 2 if height else None
    if goal == "lose" and square and weight / square < UNDERWEIGHT_BMI:
        goal, out["held"] = "maintain", "underweight"
    share, low, high = GOALS[goal]
    counted = min(weight, PROTEIN_BMI * square) if square else weight
    out["protein_g"] = [_round(counted * low, 5), _round(counted * high, 5)]
    if missing:
        return out
    offset = {"male": 5, "female": -161}.get(sex, -78)
    at_rest = 10 * weight + 6.25 * height - 5 * age + offset
    middle = max(at_rest * ACTIVITY[profile["activity"]] * share, FLOOR[sex])
    out["kcal"] = [max(_round(middle * 0.95, 50), FLOOR[sex]), _round(middle * 1.05, 50)]
    return out


def _round(value: float, step: int) -> int:
    return int(round(value / step) * step)


@dataclass
class HealthProfileStore:
    path: Path
    # What the server's settings say, used until the user says otherwise in the app.
    server_targets: dict[str, Band] = field(default_factory=dict)
    server_goal: str = ""
    server_unasked: bool = True
    on_changed: list[Callable[[], None]] = field(default_factory=list)

    def __post_init__(self) -> None:
        self._lock = threading.Lock()

    def get(self) -> dict[str, Any]:
        """Every field, null where the user filled nothing in, and ``updated_at``. An
        unreadable file reads as empty; a field a newer server wrote is left out."""
        try:
            held = json.loads(self.path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            held = {}
        except (OSError, ValueError) as exc:
            log.warning("The health profile is unreadable (%s)", type(exc).__name__)
            held = {}
        held = held if isinstance(held, dict) else {}
        return {name: held.get(name) for name in (*FIELDS, "updated_at")}

    def update(self, raw: Any, today: date | None = None) -> dict[str, Any]:
        """Saves the fields sent; null empties one, and what is not sent stays."""
        if not isinstance(raw, dict):
            raise ProfileError("body", "A profile is an object.")
        today = today or datetime.now(UTC).date()
        sent = {
            name: None if raw[name] is None else _checked(name, raw[name], today)
            for name in FIELDS
            if name in raw
        }
        with self._lock:
            profile = {
                **self.get(),
                **sent,
                "updated_at": datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ"),
            }
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_suffix(".tmp")
            tmp.unlink(missing_ok=True)
            with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as out:
                json.dump(profile, out, ensure_ascii=False, indent=1)
            tmp.replace(self.path)
        for callback in self.on_changed:
            try:
                callback()
            except Exception:
                log.exception("a health profile listener failed")
        return profile

    def targets(self) -> dict[str, dict[str, Any]]:
        """Each target set, by name: its ``band`` and its ``source`` (profile or server)."""
        profile, found = self.get(), {}
        for name in TARGETS:
            if profile[name] is not None:
                found[name] = {"band": tuple(profile[name]), "source": "profile"}
            elif name in self.server_targets:
                found[name] = {"band": self.server_targets[name], "source": "server"}
        return found

    def goal(self) -> str:
        """The user's goal as the meals' estimates and advice read it."""
        profile = self.get()
        words = {"lose": "lose weight", "maintain": "keep my weight", "gain": "gain muscle"}
        own = [words.get(profile["goal"] or "", ""), profile["goal_words"] or ""]
        return ". ".join(part for part in own if part) or self.server_goal

    def unasked(self) -> bool:
        chosen = self.get()["weight_unasked"]
        return self.server_unasked if chosen is None else chosen

    def weight(self) -> float | None:
        """The weight typed in, for a user no scale or Apple Health gives one."""
        return self.get()["weight_kg"]
