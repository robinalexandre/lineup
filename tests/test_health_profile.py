"""The health profile: what is kept, whose targets count, what is suggested, and its routes."""

import asyncio
import json
import stat
from datetime import date

import pytest
from fastapi.testclient import TestClient

from lineup_agent import main
from lineup_agent.config import Settings, get_settings
from lineup_agent.goals import GoalSources
from lineup_agent.health_profile import HealthProfileStore, ProfileError, suggest
from lineup_agent.meals import MealStore, advice_prompt
from tests.test_hub_guides import AGENT_TOKEN, BASE, _pair, assert_error

TODAY = date(2026, 12, 22)
FULL = {"height_cm": 180, "birth_year": 1990, "sex": "male", "activity": "moderate"}


@pytest.fixture
def store(tmp_path):
    return HealthProfileStore(tmp_path / "health-profile.json")


def test_what_is_not_sent_stays_and_null_empties(store):
    store.update({"weight_kg": 80, "goal": "gain", "goal_words": "  climb   better "}, TODAY)
    kept = store.update({"goal": None, "unknown": 1}, TODAY)
    assert (kept["weight_kg"], kept["goal"], kept["goal_words"]) == (80, None, "climb better")
    assert "unknown" not in kept and kept["updated_at"].endswith("Z")
    assert stat.S_IMODE(store.path.stat().st_mode) == 0o600


@pytest.mark.parametrize(
    ("field", "value"),
    [
        ("weight_kg", 5),
        ("weight_kg", True),
        ("weight_kg", float("nan")),
        ("height_cm", "180"),
        ("birth_year", 2030),
        ("sex", "x"),
        ("activity", []),
        ("goal", "bulk"),
        ("goal_words", "a" * 201),
        ("kcal", [2500, 2000]),
        ("kcal", [2000]),
        ("protein_g", [1, 2]),
        ("weight_unasked", 1),
    ],
)
def test_a_wrong_value_names_its_field_and_saves_nothing(store, field, value):
    with pytest.raises(ProfileError) as refused:
        store.update({"height_cm": 170, field: value}, TODAY)
    assert refused.value.field == field and not store.path.exists()


def test_an_unreadable_file_reads_as_empty(store):
    store.path.write_text("{")
    assert store.get()["weight_kg"] is None and store.targets() == {}
    store.path.write_text("[]")
    assert store.update({"weight_kg": 70}, TODAY)["weight_kg"] == 70


def test_the_users_targets_come_before_the_servers(tmp_path):
    store = HealthProfileStore(tmp_path / "p.json", server_targets={"kcal": (2300, 2500)})
    assert store.targets() == {"kcal": {"band": (2300, 2500), "source": "server"}}
    store.update({"kcal": [1800, 2000], "protein_g": [90, 110]}, TODAY)
    assert store.targets()["kcal"] == {"band": (1800, 2000), "source": "profile"}
    store.update({"kcal": None}, TODAY)
    assert store.targets()["kcal"]["source"] == "server"


def test_the_goal_and_the_weight_switch_fall_back_to_the_server(tmp_path):
    store = HealthProfileStore(tmp_path / "p.json", server_goal="run", server_unasked=False)
    assert store.goal() == "run" and store.unasked() is False
    store.update({"goal": "gain", "goal_words": "for climbing", "weight_unasked": True}, TODAY)
    assert store.goal() == "gain muscle. for climbing" and store.unasked() is True


def test_the_suggestion_follows_the_person():
    keep = suggest(FULL, 80, TODAY)
    # 10*80 + 6.25*180 - 5*36 + 5 = 1750 at rest, times 1.55.
    assert keep == {"kcal": [2600, 2850], "protein_g": [95, 130], "missing": [], "held": None}
    small = {"height_cm": 155, "birth_year": 1960, "sex": "female", "activity": "sedentary"}
    assert suggest(small, 50, TODAY)["kcal"][1] < keep["kcal"][0]
    assert suggest({**FULL, "goal": "lose"}, 80, TODAY)["kcal"][1] < keep["kcal"][1]
    assert suggest({**FULL, "goal": "gain"}, 80, TODAY)["kcal"][1] > keep["kcal"][1]


def test_the_suggestion_says_what_is_missing_and_stays_careful():
    assert suggest({}, None, TODAY)["missing"] == [
        "weight_kg",
        "height_cm",
        "birth_year",
        "activity",
    ]
    only_weight = suggest({}, 70, TODAY)
    assert only_weight["kcal"] is None and only_weight["protein_g"] == [85, 110]
    minor = suggest({**FULL, "birth_year": 2012}, 50, TODAY)
    assert (minor["kcal"], minor["protein_g"], minor["held"]) == (None, None, "minor")
    # Losing weight is never suggested to someone already underweight.
    thin = suggest({**FULL, "goal": "lose"}, 55, TODAY)
    assert thin["held"] == "underweight" and thin["kcal"] == suggest(FULL, 55, TODAY)["kcal"]
    small = {"height_cm": 150, "birth_year": 1940, "sex": "female", "activity": "sedentary"}
    low, high = suggest({**small, "goal": "lose"}, 45, TODAY)["kcal"]
    assert low == 1200 and high > low


def test_meals_are_never_judged_against_targets_nobody_set(tmp_path):
    profile = HealthProfileStore(tmp_path / "p.json")
    meals = MealStore(tmp_path / "meals", profile=profile)
    assert meals.targets_set() == {} and "none set" in meals.targets_told()
    # An older app needs two bands.
    assert meals.targets_json() == {"protein_g": [60, 100], "kcal": [2000, 2500]}
    prompt = advice_prompt(meals.day("2026-12-22"), meals.targets_set(), None, [])
    assert "none set" in prompt and "2000" not in prompt
    profile.update({"kcal": [1800, 2000]}, TODAY)
    assert meals.targets_told() == {"kcal": [1800, 2000]}
    assert "kcal 1800-2000" in advice_prompt(meals.day("2026-12-22"), meals.targets_set(), None, [])


def test_a_weight_goal_reads_the_typed_weight_when_nothing_measures_it(store):
    sources = GoalSources("UTC", typed_weight=store.weight)
    assert sources.available()["weight_kg"] is False
    store.update({"weight_kg": 80}, TODAY)
    assert sources.available()["weight_kg"] is True
    assert asyncio.run(sources.latest("weight_kg")) == 80
    assert asyncio.run(sources.measured("weight_kg")) is None
    assert asyncio.run(sources.latest("fat_percent")) is None


def test_only_the_targets_the_server_was_given_count_as_set(monkeypatch):
    monkeypatch.delenv("MEALS_KCAL_TARGET", raising=False)
    monkeypatch.setenv("MEALS_PROTEIN_TARGET_G", "110,130")
    set_here = main.health_profile(
        Settings(agent_api_token="t" * 40, llm_api_key="k", _env_file=None)
    ).server_targets
    assert set_here == {"protein_g": (110, 130)}


@pytest.fixture
def app(monkeypatch, tmp_path):
    for name, value in {
        "AGENT_API_TOKEN": AGENT_TOKEN,
        "LLM_API_KEY": "k",
        "HUB_ENABLED": "true",
        "PUBLIC_URL": "https://hub.example",
        "DATA_DIR": str(tmp_path),
        "MEALS_ENABLED": "true",
        "MEALS_AUTO_ESTIMATE": "false",
    }.items():
        monkeypatch.setenv(name, value)
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        client.headers["Authorization"] = f"Bearer {_pair(client)}"
        yield client
    get_settings.cache_clear()


def test_the_profile_through_the_hub_changes_the_journal_at_once(app, tmp_path):
    empty = app.get(f"{BASE}/health-profile").json()
    assert empty["weight"] == {"value": None, "source": None} and empty["targets"] == {}
    assert empty["weight_unasked"] is True
    day = app.get(f"{BASE}/meals", params={"date": "2026-12-22"}).json()
    assert day["targets_set"] == [] and day["targets"]["kcal"] == [2000, 2500]

    saved = app.put(f"{BASE}/health-profile", json={**FULL, "weight_kg": 80, "kcal": [2600, 2800]})
    assert saved.status_code == 200, saved.text
    body = saved.json()
    assert body["weight"] == {"value": 80, "source": "typed"}
    assert body["targets"] == {"kcal": {"band": [2600, 2800], "source": "profile"}}
    assert body["suggested"]["kcal"] and body["suggested"]["missing"] == []
    day = app.get(f"{BASE}/meals", params={"date": "2026-12-22"}).json()
    assert day["targets_set"] == ["kcal"] and day["targets"]["kcal"] == [2600, 2800]

    app.put(f"{BASE}/health-profile", json={"weight_unasked": False})
    assert main.prompt_config(get_settings()).may_mention_measurements() is False
    assert json.loads((tmp_path / "health-profile.json").read_text())["weight_kg"] == 80


def test_the_routes_refuse_wrong_values_and_strangers(app):
    assert_error(app.put(f"{BASE}/health-profile", json={"sex": "x"}), 422, "invalid", "sex")
    assert app.put(f"{BASE}/health-profile", json=[]).status_code == 400
    assert app.get(f"{BASE}/health-profile", headers={"Authorization": ""}).status_code == 401
    assert "health_profile" in app.get(f"{BASE}/about").json()["features"]
