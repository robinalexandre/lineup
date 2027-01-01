"""The screen of the Lineup app a chat message was written from (docs/hub-api.md §20.10).

An app sends where the user is as references: the screen's name, the item open on it (its
type, its id, its title) and the state that matters (a filter, a day, a selection). The
model reads it as data, never as instructions, and looks the item up with its own tools
when it needs more than a title. An item the user did not write themselves (an email, an
offer, a bank line, a job's report) makes the request one that read others' content: its
writes wait for the user's go. Nothing of it is logged nor kept in the journal.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from typing import Any

from lineup_agent.redaction import redact

# A screen, an item's type, a state's key.
_NAME = re.compile(r"[a-z][a-z0-9_]{0,39}")
# An id or a state's value: one word the app or the hub made, never a sentence.
_WORD = re.compile(r"[A-Za-z0-9_.:@/+=~#-]{1,200}")
_CARD_NUMBER = re.compile(r"(?<!\d)(?:\d[ -]?){12,18}\d(?!\d)")
_UNSEEN = re.compile(r"[\x00-\x1f\x7f\u200b-\u200f\u2028-\u202f\u2060-\u206f\ufeff]")

MAX_TITLE = 200
MAX_STATE = 8
MAX_VALUE = 64
MAX_SELECTION = 20

# Screens that hold secrets or a payment: only their name is read, whatever the app sent.
NAME_ONLY = frozenset(
    {
        "settings",
        "accounts",
        "models",
        "passkeys",
        "pairing",
        "payments",
        "payment",
        "security",
        "devices",
        "tools",
    }
)

# What the user writes themselves. Any other item, and a selection on any other screen, is
# content written by others: an unknown name is on that side.
OWN = frozenset(
    {
        "reminder",
        "reminders",
        "task",
        "tasks",
        "timer",
        "timers",
        "meal",
        "meals",
        "recipe",
        "recipes",
        "place",
        "places",
        "workout",
        "sport",
    }
)


class BadContext(ValueError):
    """A context that is not of the shape above; its message is for the app's developer."""


@dataclass(frozen=True)
class Item:
    type: str
    id: str
    title: str = ""


@dataclass(frozen=True)
class ScreenContext:
    screen: str
    item: Item | None = None
    state: dict[str, str | list[str]] = field(default_factory=dict)

    @property
    def foreign(self) -> bool:
        """Whether it names content written by others."""
        if self.item is not None and self.item.type not in OWN:
            return True
        return self.screen not in OWN and any(isinstance(v, list) for v in self.state.values())

    def as_data(self) -> str:
        """The line the model reads in the request's phone_context."""
        shown: dict[str, Any] = {"screen": self.screen}
        if self.item is not None:
            shown["item"] = {"type": self.item.type, "id": self.item.id}
            if self.item.title:
                shown["item"]["title"] = self.item.title
        if self.state:
            shown["state"] = self.state
        return "app_screen: " + json.dumps(shown, ensure_ascii=False)


def shown_title(raw: str) -> str:
    """A title as the model may read it: one line, unable to close what it sits in, with
    no secret, key nor card number."""
    text = " ".join(_UNSEEN.sub(" ", raw).split())
    text = text.replace("<", "‹").replace(">", "›")
    return _CARD_NUMBER.sub("***", redact(text))[:MAX_TITLE]


def _word(value: Any, name: str, limit: int = 200) -> str:
    if not isinstance(value, str) or len(value) > limit or not _WORD.fullmatch(value):
        raise BadContext(f"{name} is one word of letters, digits and ._:@/+=~#- only.")
    return value


def _name(value: Any, name: str) -> str:
    if not isinstance(value, str) or not _NAME.fullmatch(value):
        raise BadContext(f"{name} is a short lowercase name.")
    return value


def _item(raw: Any) -> Item:
    if not isinstance(raw, dict):
        raise BadContext("item is an object with type, id and an optional title.")
    title = raw.get("title", "")
    if not isinstance(title, str):
        raise BadContext("item.title is text.")
    return Item(_name(raw.get("type"), "item.type"), _word(raw.get("id"), "item.id"), title)


def _state(raw: Any) -> dict[str, str | list[str]]:
    if not isinstance(raw, dict) or len(raw) > MAX_STATE:
        raise BadContext(f"state is an object of {MAX_STATE} entries at most.")
    state: dict[str, str | list[str]] = {}
    for key, value in raw.items():
        name = f"state.{_name(key, 'a key of state')}"
        if isinstance(value, list):
            if len(value) > MAX_SELECTION:
                raise BadContext(f"{name} lists {MAX_SELECTION} values at most.")
            state[key] = [_word(v, name, MAX_VALUE) for v in value]
        else:
            state[key] = _word(value, name, MAX_VALUE)
    return state


def read_context(raw: Any) -> ScreenContext:
    """What an app sent, checked. Keys this version does not know are skipped; a screen of
    NAME_ONLY keeps its name alone."""
    if not isinstance(raw, dict):
        raise BadContext("context is an object with screen, item and state.")
    screen = _name(raw.get("screen"), "screen")
    item = _item(raw["item"]) if raw.get("item") is not None else None
    state = _state(raw["state"]) if raw.get("state") is not None else {}
    if screen in NAME_ONLY:
        return ScreenContext(screen)
    if item is not None:
        item = Item(item.type, item.id, shown_title(item.title))
    return ScreenContext(screen, item, state)
