"""The topics the user never wants brought up unasked (``DREAMS_LEAVE_OUT``): one sentence
for every model call that writes for the user without being asked about them (the system
prompt, the meals' estimates and advice), beside the dreams' and foresight's own rules
(``dreams.framing``). Where no model writes (what another tool reads through mcp_server.py),
``named`` finds them in the text itself."""

from __future__ import annotations

import re
import unicodedata
from collections.abc import Iterable


def topics(leave_out: Iterable[str]) -> list[str]:
    return [" ".join(topic.split()) for topic in leave_out if topic.strip()]


def _words(text: str) -> str:
    """The text's words on one line, case and accents aside."""
    bare = unicodedata.normalize("NFKD", text.casefold())
    bare = "".join(ch for ch in bare if not unicodedata.combining(ch))
    return " ".join(re.findall(r"\w+", bare))


def named(leave_out: Iterable[str], texts: Iterable[str]) -> bool:
    """Whether a text names one of the topics: as words of it, the last one possibly going on
    (``weight`` in ``weights``), or anywhere for a script written without spaces."""
    wanted = [words for topic in topics(leave_out) if (words := _words(topic))]
    if not wanted:
        return False
    for text in texts:
        found = f" {_words(text)}"
        if any((words if ord(words[0]) > 0x2E7F else f" {words}") in found for words in wanted):
            return True
    return False


def rule(leave_out: Iterable[str]) -> str:
    """The sentence, or "" when the user named no topic."""
    named = topics(leave_out)
    if not named:
        return ""
    return (
        f"Never bring up {', '.join(named)} unless the user asks about it first: not in a "
        "suggestion, a summary, a briefing or a remark."
    )
