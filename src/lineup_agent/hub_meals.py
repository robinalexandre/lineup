"""The Hub's food journal (docs/hub-api.md §9.2, §9.4): the meals' store (``MealStore``)
under device auth, with ``space``, every instant in the contract's Z form, idempotent
creation, a meal made of a recipe's portions, asking for a meal's estimate or the day's
advice again, correcting an estimate by hand, and the meal photos behind the bearer token.

The store's own checks are lenient (the chat's tools write through it too); the Hub checks
types and ranges first, so a wrong value from the app answers ``422`` with its ``field``.
"""

from __future__ import annotations

import asyncio
import re
from collections.abc import Callable
from datetime import date, datetime
from typing import Any
from zoneinfo import ZoneInfo

from fastapi import APIRouter, Query, Request, Response

from lineup_agent.guides import GuideError, GuideStore, check_date
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    idempotent,
    invalid,
    no_content,
    not_found,
    read_json,
    respond,
)
from lineup_agent.hub_guides import (
    GUIDE_ID,
    LOCAL_TIME,
    image_response,
    instant_out,
    invalid_from,
    multi_line,
    number,
    one_line,
    personal,
    string,
    zone_name,
)
from lineup_agent.i18n import strings
from lineup_agent.meals import (
    ADVICE_DAYS_BACK,
    MAX_BODY_BYTES,
    NUTRIENTS,
    USER,
    MealStore,
    moments,
    validate_estimate,
    validate_meal,
)

MEAL_BODY_LIMIT = MAX_BODY_BYTES
MEAL_TEXT_LIMIT = 1000
ESTIMATE_COMMENT_LIMIT = 300
# Decoding a photo takes tens of MB for a moment: a few at once, not a whole outbox.
PHOTO_DECODES = 2
_photo_slots = asyncio.Semaphore(PHOTO_DECODES)
# The portions of a recipe one meal may count.
PORTIONS = (0.25, 50)

router = APIRouter(prefix=ROUTE, include_in_schema=False)


def _meals(request: Request) -> MealStore:
    store: MealStore | None = getattr(request.app.state, "meals", None)
    if store is None:
        raise not_found("The food journal is off on this server (MEALS_ENABLED).")
    return store


def _language(request: Request) -> str:
    settings = getattr(request.app.state, "settings", None)
    return getattr(settings, "language", "en")


# --- A meal made of a recipe's portions --------------------------------------------------


def recipe_in(body: dict[str, Any], guides: GuideStore | None) -> dict[str, Any] | None:
    """The recipe a meal is portions of (``{"id", "portions"}``), kept with the meal as it
    is now: its title, servings and ingredients, so the estimate counts the share eaten,
    and the meal still reads whole once the recipe changes or goes."""
    raw = body.get("recipe")
    if raw is None:
        return None
    if not isinstance(raw, dict):
        raise invalid("recipe", 'recipe must be an object: {"id", "portions"}.')
    guide_id = raw.get("id")
    if not isinstance(guide_id, str) or not GUIDE_ID.fullmatch(guide_id):
        raise invalid("recipe.id", "recipe.id must be a recipe's id.")
    portions = raw.get("portions")
    number(portions, "recipe.portions", *PORTIONS, whole=False)
    guide = guides.get(guide_id) if guides is not None else None
    if guide is None or guide.get("kind") != "recipe":
        raise invalid("recipe.id", "No such recipe.")
    return {
        "id": guide["id"],
        "title": guide["title"],
        "servings": guide.get("servings", ""),
        "portions": round(float(1 if portions is None else portions), 2),
        "ingredients": [
            {k: item.get(k, "") for k in ("name", "quantity", "group")}
            for item in guide.get("ingredients", [])
        ],
    }


_AMOUNT = re.compile(r"^\s*(\d+/\d+|\d+(?:[.,]\d+)?)(.*)$", re.S)


def _amount(text: str) -> float | None:
    match = _AMOUNT.match(text)
    if not match:
        return None
    figure = match.group(1).replace(",", ".")
    if "/" in figure:
        top, bottom = figure.split("/")
        return float(top) / float(bottom) if float(bottom) else None
    return float(figure)


def _written(value: float, language: str) -> str:
    rounded = round(value) if value >= 10 else round(value, 1)
    return f"{rounded:g}".replace(".", strings(language).decimal_separator)


def scaled_quantity(quantity: str, share: float | None, language: str = "en") -> str:
    """``quantity`` for ``share`` of the dish: its leading number scaled ("800 g" at 0.25 →
    "200 g"); a quantity without one ("a pinch") is kept as written."""
    amount = _amount(quantity)
    if share is None or amount is None:
        return quantity.strip()
    rest = _AMOUNT.match(quantity).group(2)  # type: ignore[union-attr]
    return f"{_written(amount * share, language)}{rest}".strip()


def recipe_text(recipe: dict[str, Any], header: str, language: str = "en") -> str:
    """The meal's text for portions of a recipe: ``header``, then the ingredients for the
    share eaten, so the journal (and the assistant reading it) shows what was eaten, not a
    title."""
    words = strings(language)
    servings = _amount(str(recipe.get("servings") or ""))
    portions = float(recipe.get("portions") or 1)
    share = portions / servings if servings else None
    count = (words.meal_portions if portions > 1 else words.meal_portion).format(
        count=_written(portions, language)
    )
    if share is not None:
        intro = words.meal_recipe_share.format(
            portions=count, servings=_written(servings or 0, language)
        )
    else:
        intro = words.meal_recipe_whole.format(portions=count)
    lines = [f"{header} ({intro})"]
    for item in recipe.get("ingredients") or []:
        name = str(item.get("name") or "").strip()
        if not name:
            continue
        quantity = scaled_quantity(str(item.get("quantity") or ""), share, language)
        lines.append(f"- {quantity} {name}" if quantity else f"- {name}")
    text = lines[0]
    for line in lines[1:]:
        if len(text) + 1 + len(line) > MEAL_TEXT_LIMIT:
            break
        text += "\n" + line
    return text


def meal_in(
    body: dict[str, Any],
    *,
    keeps_photo: bool = False,
    guides: GuideStore | None = None,
    language: str = "en",
) -> dict[str, Any]:
    """A meal body as ``validate_meal`` checks it, with its zone when the phone sent one.
    guides: a new meal may be portions of one of their recipes (``recipe_in``)."""
    for key in ("text", "photo", "date", "time", "moment"):
        string(body.get(key), key)
    if body.get("time") is not None and not LOCAL_TIME.fullmatch(body["time"]):
        raise invalid("time", "time must be HH:MM.")
    recipe = recipe_in(body, guides)
    text = multi_line(body.get("text"), "text", MEAL_TEXT_LIMIT)
    if recipe is not None and (not text or text.strip().casefold() == recipe["title"].casefold()):
        text = recipe_text(recipe, recipe["title"], language)
    try:
        meal = validate_meal({**body, "text": text}, has_photo=keeps_photo)
    except GuideError as exc:
        raise invalid_from(exc) from exc
    if body.get("tz") is not None:
        meal["tz"] = zone_name(body["tz"])
    if recipe is not None:
        meal["recipe"] = recipe
    return meal


# --- Meals (API §9.2) --------------------------------------------------------------------


async def _keeping[T](meal: dict[str, Any], keep: Callable[[], T]) -> T:
    """Runs a store's write of a meal off the event loop: re-encoding a photo takes a
    moment, and only ``PHOTO_DECODES`` at once."""
    if meal.get("photo_data") is None:
        return await asyncio.to_thread(keep)
    async with _photo_slots:
        return await asyncio.to_thread(keep)


def _day(value: str) -> str:
    try:
        return check_date(value)
    except GuideError as exc:
        raise invalid_from(exc) from exc


@router.get("/meals")
async def meals_of_day(
    request: Request, me: AppDevice, day: str = Query("", alias="date")
) -> Response:
    store = _meals(request)
    day = _day(day)
    shown = store.day(day)
    estimating = store.estimating()
    advice = store.advice(day)
    if (advice is None or not advice["fresh"]) and _recent_day(day, store.timezone):
        # A day noted before the advice was on, or changed by the chat, gets it now.
        store.advise_soon(day)
    content = {
        **shown,
        "meals": [personal(meal) for meal in shown["meals"]],
        "estimating": [m["id"] for m in shown["meals"] if m["id"] in estimating],
        "advice": _advice_out(advice),
        "advising": store.advising(day),
        "targets": store.targets_json(),
        "targets_set": sorted(store.targets_set()),
        "moments": moments(_language(request)),
        "days": store.recent_days(day),
    }
    return respond(request, content)


def _advice_out(advice: dict[str, Any] | None) -> dict[str, Any] | None:
    """The advice with its instant in the Z form, as every instant the Hub gives."""
    return {**advice, "at": instant_out(advice["at"])} if advice else None


def _recent_day(day: str, timezone: str) -> bool:
    today = datetime.now(ZoneInfo(timezone)).date()
    return 0 <= (today - date.fromisoformat(day)).days <= ADVICE_DAYS_BACK


@router.post("/meals/advice")
async def advise_day_again(
    request: Request, me: AppDevice, day: str = Query("", alias="date")
) -> Response:
    """Asks for a new advice on the day; the one it has stays until it is written."""
    store = _meals(request)
    day = _day(day)
    if store.adviser is None:
        raise HubError(503, "disabled", "The day's advice is off (MEALS_AUTO_ESTIMATE).")
    if not store.between(day, day):
        raise HubError(409, "no_meals", "No meal is noted on that day.")
    started = store.advise_soon(day, again=True)
    advice = _advice_out(store.advice(day))
    return respond(request, {"advice": advice, "advising": started}, 202)


@router.post("/meals")
async def add_meal(request: Request, me: AppDevice) -> Response:
    store = _meals(request)
    body = await read_json(request, MEAL_BODY_LIMIT)
    guides = getattr(request.app.state, "guides", None)

    async def create() -> tuple[int, Any]:
        meal = meal_in(body, guides=guides, language=_language(request))
        try:
            kept = await _keeping(meal, lambda: store.add(meal))
        except GuideError as exc:
            raise invalid_from(exc) from exc
        store.estimate_soon(kept["id"])
        return 201, {"meal": personal(kept)}

    return await idempotent(request, me.id, create, body)


@router.put("/meals/{meal_id}")
async def update_meal(meal_id: str, request: Request, me: AppDevice) -> Response:
    """Without a ``photo`` field the photo stays; ``null`` (or ``""``) takes it off. New
    words or a new photo drop the estimate and ask for a new one."""
    store = _meals(request)
    body = await read_json(request, MEAL_BODY_LIMIT)
    keeps_photo = "photo" not in body
    if (before := store.get(meal_id)) is None:
        raise not_found("No such meal.")
    old_day = before["date"]
    meal = meal_in(body, keeps_photo=keeps_photo, language=_language(request))
    try:
        updated = await _keeping(meal, lambda: store.update(meal_id, meal, keep_photo=keeps_photo))
    except GuideError as exc:
        raise invalid_from(exc) from exc
    if updated is None:
        raise not_found("No such meal.")
    if updated["estimate"] is None:
        store.estimate_soon(meal_id)
    else:
        store.advise_soon(updated["date"])
    if old_day != updated["date"]:
        store.advise_soon(old_day)
    return respond(request, {"meal": personal(updated)})


@router.post("/meals/{meal_id}/estimate")
async def estimate_meal_again(meal_id: str, request: Request, me: AppDevice) -> Response:
    """Asks for a new estimate. The meal keeps the one it has until the new one is
    written; should that one fail, the old one stays, marked ``failed``."""
    store = _meals(request)
    meal = store.get(meal_id)
    if meal is None:
        raise not_found("No such meal.")
    if not store.estimate_soon(meal_id, again=True):
        raise HubError(503, "disabled", "Automatic estimates are off (MEALS_AUTO_ESTIMATE).")
    return respond(request, {"meal": personal(meal), "estimating": True}, 202)


def estimate_in(body: dict[str, Any]) -> dict[str, Any]:
    """The user's correction of an estimate, checked as one of the assistant's, without
    the leniency a model's answer gets ("" for a figure left out)."""
    for name, high in NUTRIENTS.items():
        number(body.get(name), name, 0, high, whole=False)
    string(body.get("comment"), "comment")
    comment = body.get("comment") or ""
    if len(comment) > 4 * ESTIMATE_COMMENT_LIMIT:
        raise invalid(
            "comment", f"comment is too long (at most {ESTIMATE_COMMENT_LIMIT} characters)."
        )
    try:
        return validate_estimate({**body, "comment": one_line(comment)})
    except GuideError as exc:
        raise invalid_from(exc) from exc


@router.put("/meals/{meal_id}/estimate")
async def correct_estimate(meal_id: str, request: Request, me: AppDevice) -> Response:
    """The user's own figures replace the estimate; one still under way is dropped."""
    store = _meals(request)
    body = await read_json(request)
    if store.get(meal_id) is None:
        raise not_found("No such meal.")
    estimate = estimate_in(body)
    try:
        meal = store.estimate(meal_id, estimate, by=USER)
    except GuideError as exc:
        raise not_found("No such meal.") from exc
    store.advise_soon(meal["date"])
    return respond(request, {"meal": personal(meal)})


@router.delete("/meals/{meal_id}")
async def delete_meal(meal_id: str, request: Request, me: AppDevice) -> Response:
    store = _meals(request)
    meal = store.get(meal_id)
    if meal is None or not store.delete(meal_id):
        raise not_found("No such meal.")
    store.advise_soon(meal["date"])
    return no_content()


# --- Photos (API §9.4) -------------------------------------------------------------------


@router.get("/meal-photos/{name}")
async def meal_photo(name: str, request: Request, me: AppDevice) -> Response:
    return image_response(request, _meals(request).photo(name), "image/jpeg")
