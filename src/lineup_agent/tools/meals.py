"""The assistant's side of the food journal (lineup_agent.meals): it reads the
meals of a period, looks at their photos as kept files, notes a meal told in the chat and
adds its estimate of each one (docs/meals.md)."""

from __future__ import annotations

import base64
import hashlib
import unicodedata
from datetime import datetime
from typing import Any
from zoneinfo import ZoneInfo

from lineup_agent.conversations import Attachment
from lineup_agent.guides import GuideError
from lineup_agent.i18n import LANGUAGES, strings
from lineup_agent.lineup_web import lineup_link
from lineup_agent.meals import (
    MOMENTS,
    MealStore,
    check_date,
    moments,
    photo_jpeg,
    shift,
    totals,
    validate_estimate,
    validate_meal,
)
from lineup_agent.tools.base import Tool, ToolContext, ToolError

MAX_DAYS = 31
MAX_PHOTOS = 20
PHOTO_TYPES = frozenset({"image/jpeg", "image/png", "image/webp", "image/gif"})
# Two meals of the same moment this close are taken for the same one, noted twice.
SAME_MEAL_MINUTES = 120
# The argument that adds a meal even when one like it is already in the journal.
EVEN_IF_NOTED = "even_if_noted"


def _plain(text: str) -> str:
    """Lower case, without accents: "Dîner" is "diner"."""
    decomposed = unicodedata.normalize("NFKD", text.strip().casefold())
    return "".join(ch for ch in decomposed if not unicodedata.combining(ch))


def moment_key(value: Any) -> str:
    """The moment's key from its key, its name or a common word for it, in any of the
    languages the agent speaks, any case and accent."""
    text = _plain(str(value or ""))
    for words in LANGUAGES.values():
        for key in MOMENTS:
            names = [key, words.meal_moments.get(key, key), *words.meal_moment_words.get(key, ())]
            if text in {_plain(name) for name in names}:
                return key
    if text in {_plain(word) for words in LANGUAGES.values() for word in words.dessert_words}:
        raise ToolError(
            "Dessert is no moment of its own: put it in the text and the estimate of the "
            "lunch or dinner it ends (estimate_meal with add_text if that meal is noted)."
        )
    raise ToolError(f"moment must be one of {', '.join(MOMENTS)}.")


def _minutes(hhmm: str) -> int:
    hours, minutes = hhmm.split(":")
    return int(hours) * 60 + int(minutes)


def build_meal_tools(
    store: MealStore | None,
    public_url: str | None,
    timezone: str,
    language: str = "en",
    link_host: str | None = None,
) -> list[Tool]:
    if store is None:
        return []
    words = strings(language)
    names = moments(language)

    def link(day: str | None = None) -> str:
        return lineup_link(public_url, "meals", *([day] if day else []), link_host=link_host)

    def today() -> str:
        return datetime.now(ZoneInfo(timezone)).date().isoformat()

    async def get_meals(args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        try:
            end = check_date(args.get("to") or today(), "to")
            start = check_date(args.get("from") or end, "from")
        except GuideError as exc:
            raise ToolError(str(exc)) from exc
        if start > end:
            start, end = end, start
        if start < shift(end, -(MAX_DAYS - 1)):
            raise ToolError(f"Ask for {MAX_DAYS} days at most.")
        meals = store.between(start, end)
        kept = 0
        days: dict[str, list[dict[str, Any]]] = {}
        for meal in meals:
            entry = {
                "id": meal["id"],
                "time": meal["time"],
                "moment": meal["moment"],
                "text": meal["text"],
                "estimate": meal.get("estimate"),
            }
            path = store.photo(meal["photo"]) if meal.get("photo") else None
            if path is not None:
                if args.get("photos", True) and kept < MAX_PHOTOS:
                    name = words.meal_photo_name.format(
                        date=meal["date"],
                        time=meal["time"].replace(":", "h"),
                        moment=names.get(meal["moment"], meal["moment"]),
                    )
                    file = ctx.conversation.keep_file(
                        Attachment(f"{name}.jpg", "image/jpeg", path.read_bytes(), "user")
                    )
                    entry["photo_file"] = file.filename
                    kept += 1
                else:
                    entry["photo_file"] = "(not kept: ask for fewer days)"
            days.setdefault(meal["date"], []).append(entry)
        return {
            "days": [
                {
                    "date": d,
                    "meals": ms,
                    "totals": totals([store.get(m["id"]) for m in ms]),
                    "url": link(d),
                }
                for d, ms in days.items()
            ],
            "targets": store.targets_told(),
            "app_url": link(),
            **({} if meals else {"note": "Nothing noted in that period."}),
        }

    async def estimate_meal(args: dict[str, Any], _ctx: ToolContext) -> dict[str, Any]:
        try:
            meal = store.estimate(
                str(args.get("id") or ""),
                validate_estimate(args),
                str(args.get("add_text") or ""),
            )
        except GuideError as exc:
            raise ToolError(str(exc)) from exc
        return {
            "result": "saved",
            "day": meal["date"],
            "day_totals": store.day(meal["date"])["totals"],
            "targets": store.targets_told(),
        }

    def chat_photo(args: dict[str, Any], ctx: ToolContext) -> bytes | None:
        name = str(args.get("photo_file") or "").strip()
        if not name:
            return None
        file = ctx.conversation.files.get(name)
        if file is None or file.mimetype not in PHOTO_TYPES:
            photos = [n for n, f in ctx.conversation.files.items() if f.mimetype in PHOTO_TYPES]
            raise ToolError(f"No kept photo named {name!r}. Kept photos: {photos[-10:]}")
        if file.origin != "user":
            raise ToolError("Only a photo the user sent goes into their food journal.")
        return file.data

    def checked(args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        """The meal as the app would send it, from the tool's arguments."""
        photo = chat_photo(args, ctx)
        try:
            return validate_meal(
                {
                    "date": args.get("date") or today(),
                    "time": args.get("time"),
                    "moment": moment_key(args.get("moment")),
                    "text": args.get("text"),
                    "photo": photo and "data:image/jpeg;base64," + base64.b64encode(photo).decode(),
                }
            )
        except GuideError as exc:
            raise ToolError(str(exc)) from exc

    def already_noted(meal: dict[str, Any]) -> dict[str, Any] | None:
        photo = meal["photo_data"]
        try:
            kept = f"{hashlib.sha256(photo_jpeg(photo)).hexdigest()}.jpg" if photo else None
        except GuideError as exc:
            raise ToolError(str(exc)) from exc
        for other in store.between(meal["date"], meal["date"]):
            same_photo = kept is not None and other.get("photo") == kept
            close = abs(_minutes(other["time"]) - _minutes(meal["time"])) <= SAME_MEAL_MINUTES
            if same_photo or (other["moment"] == meal["moment"] and close):
                return {
                    "status": "already_in_journal",
                    "meal": {
                        "id": other["id"],
                        "date": other["date"],
                        "time": other["time"],
                        "moment": other["moment"],
                        "text": other["text"],
                        "photo": bool(other.get("photo")),
                        "estimate": other.get("estimate"),
                    },
                    "note": (
                        "This meal is already in the journal (the user noted it in the app, "
                        "or it was added before): nothing added. If it has no estimate, give "
                        "yours with estimate_meal on its id. Only if it really is another "
                        f"meal, call again with {EVEN_IF_NOTED}: true."
                    ),
                }
        return None

    async def add_meal(args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        meal = checked(args, ctx)
        if not args.get(EVEN_IF_NOTED) and (found := already_noted(meal)) is not None:
            return found
        has_estimate = args.get("protein_g") is not None or args.get("kcal") is not None
        try:
            estimate = validate_estimate(args) if has_estimate else None
            saved = store.add(meal)
            if estimate is not None:
                saved = store.estimate(saved["id"], estimate)
        except GuideError as exc:
            raise ToolError(str(exc)) from exc
        return {
            "result": "added",
            "id": saved["id"],
            "date": saved["date"],
            "moment": saved["moment"],
            "estimated": estimate is not None,
            "day_totals": store.day(saved["date"])["totals"],
            "targets": store.targets_told(),
            "url": link(saved["date"]),
        }

    return [
        Tool(
            name="add_meal",
            description=(
                "Note a meal the user described or photographed in the chat in their food "
                "journal (in Lineup): the day (YYYY-MM-DD, default today), the moment "
                f"({', '.join(MOMENTS)}), the time (HH:MM, when they ate it, or your best "
                "guess for the moment), their words as text, and photo_file, the kept name "
                "of the photo they sent (stored without its metadata). Give your estimate in "
                "the same call (protein_g and kcal, fat_g, carbs_g, a one-line comment), or "
                "later with estimate_meal. One call per meal: lunch and dinner are two; a "
                "dessert is part of the lunch or dinner it ends, in its text and estimate. A "
                "meal already in the journal (same day and moment within two hours, or the "
                "same photo) is not added again."
            ),
            input_schema={
                "type": "object",
                "properties": {
                    "date": {"type": "string", "description": "YYYY-MM-DD; default today."},
                    "moment": {"type": "string", "enum": list(MOMENTS)},
                    "time": {"type": "string", "description": "HH:MM, 24 h."},
                    "text": {"type": "string", "description": "What it was, their words."},
                    "photo_file": {"type": "string", "description": "A kept photo's name."},
                    "protein_g": {"type": "number"},
                    "kcal": {"type": "number"},
                    "fat_g": {"type": "number"},
                    "carbs_g": {"type": "number"},
                    "comment": {"type": "string"},
                    EVEN_IF_NOTED: {
                        "type": "boolean",
                        "description": "Only when the user, told it is already there, "
                        "still wants another meal added.",
                    },
                },
                "required": ["moment", "time"],
            },
            handler=add_meal,
            keeps=True,
        ),
        Tool(
            name="get_meals",
            description=(
                "The user's food journal: what they ate, by day, with the moment, the time, "
                "their own words and the photo, kept as a file to look at with "
                "read_saved_file (photo_file); each meal's id and the estimate if one was "
                "made (by: assistant or user), the day's totals of those estimates and their "
                "daily targets (protein in g, kcal). Dates as YYYY-MM-DD; both left out: "
                "today. Each day's url and app_url open it in Lineup."
            ),
            input_schema={
                "type": "object",
                "properties": {
                    "from": {"type": "string", "description": "First day, YYYY-MM-DD."},
                    "to": {"type": "string", "description": "Last day, YYYY-MM-DD."},
                    "photos": {
                        "type": "boolean",
                        "description": "Keep the photos to look at (default true).",
                    },
                },
            },
            handler=get_meals,
        ),
        Tool(
            name="estimate_meal",
            description=(
                "Write your estimate of one meal of the food journal, shown under it in the "
                "app and counted in the day's total: protein_g and kcal, and fat_g, carbs_g "
                "when you can, from the photo and the user's words (quantities they gave "
                "first), plus a short comment in the user's language (one line: what counts, "
                "what to add for their targets). Estimating again replaces it. Something "
                "eaten with it but told later (a dessert) goes in add_text, the estimate then "
                "covering the whole meal."
            ),
            input_schema={
                "type": "object",
                "properties": {
                    "id": {"type": "string", "description": "The meal's id from get_meals."},
                    "protein_g": {"type": "number"},
                    "kcal": {"type": "number"},
                    "fat_g": {"type": "number"},
                    "carbs_g": {"type": "number"},
                    "comment": {"type": "string"},
                    "add_text": {
                        "type": "string",
                        "description": "Added to the meal's text: what came with it later, "
                        "e.g. the dessert.",
                    },
                },
                "required": ["id", "protein_g", "kcal"],
            },
            handler=estimate_meal,
            keeps=True,
        ),
    ]
