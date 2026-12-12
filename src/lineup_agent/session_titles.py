"""Which title a coding session shows (docs/sessions.md, "The session's title").

Claude Code writes several names into a transcript: ``custom-title`` when the user runs
``/rename``, ``ai-title`` and ``agent-name`` when it names the session itself. The rule:
the user's rename when it is readable, then a readable AI title, then a readable agent
name, then the first prompt; when none of them is readable, the first that is not empty in
that order.

The uploader carries a byte-for-byte copy of the block below
(clients/session_upload/session_upload.py), so every computer and the hub pick the same
title: ``scripts/vendor_redaction.py`` copies it, ``tests/test_session_titles.py`` runs both
copies on the same transcripts and fails when they differ.
"""

from __future__ import annotations

import re

# --- shared session title: begin (scripts/vendor_redaction.py copies this block) ---
# The names a transcript gives a session, in the order they win, and the first prompt last.
TITLE_SOURCES = ("custom", "ai", "agent", "prompt")
TITLE_LIMIT = 120
# A terminal's colour, cursor or bracketed-paste sequence, and a title it set (OSC).
_TITLE_ESCAPE = re.compile(
    r"\x1b\[[0-9;?]{0,32}[ -/]{0,4}[@-~]|\x1b\][^\x07\x1b]{0,500}(?:\x07|\x1b\\)?"
)
# Controls, zero-width and direction marks: never part of a name.
_TITLE_HIDDEN = re.compile(r"[\x00-\x1f\x7f-\x9f​-‏ -‮⁠-⁤﻿]")
# The marks of a garbled name: a replacement character (bytes that were not UTF-8), a key
# typed as caret notation (`^[[A`) or a paste marker left without its escape (`[200~`), and
# UTF-8 read as Windows-1252 or Latin-1 (`Ã©` for `é`, `Ã‰` for `É`, `â€™` for `’`).
_TITLE_GARBLED = re.compile(r"�|\^\[|\[20[01]~|[ÃÂ][^\x00-\x7f]|â€")
_TITLE_MASKS = re.compile(r"\[(?:secret|redacted)\]")
_TITLE_UUID = re.compile(r"[0-9a-fA-F]{8}(?:-?[0-9a-fA-F]{4}){3}-?[0-9a-fA-F]{12}")
_TITLE_HEX = re.compile(r"(?=[a-fA-F]*[0-9])[0-9a-fA-F]{7,64}")


def title_text(value: object) -> str:
    """A name as one line: terminal sequences and invisible characters dropped, whitespace
    folded, cut at TITLE_LIMIT characters."""
    if not isinstance(value, str):
        return ""
    text = _TITLE_ESCAPE.sub("", value[: TITLE_LIMIT * 8])
    text = " ".join(_TITLE_HIDDEN.sub(" ", text).split())
    return text if len(text) <= TITLE_LIMIT else text[: TITLE_LIMIT - 1].rstrip() + "…"


def readable_title(text: str) -> bool:
    """Whether a name (as ``title_text`` gives it) reads as one. Readable means all four:

    1. at least two letters, of any script, once the redaction's masks are taken out;
    2. letters and digits make at least half of its characters, spaces aside (`^[[A^[[B`
       and `#!/$%` are not names);
    3. no mark of a garbled name (``_TITLE_GARBLED``);
    4. not a bare identifier: a UUID, or a run of hex digits with a digit in it (a commit,
       a session id).
    """
    if not text or _TITLE_GARBLED.search(text):
        return False
    core = "".join(_TITLE_MASKS.sub("", text).split())
    if _TITLE_UUID.fullmatch(core) or _TITLE_HEX.fullmatch(core):
        return False
    letters = sum(1 for ch in core if ch.isalpha())
    words = sum(1 for ch in core if ch.isalnum())
    return letters >= 2 and words * 2 >= len(core)


def pick_title(
    custom: object, ai: object, agent: object, first_prompt: object
) -> tuple[str | None, str | None]:
    """The session's title and where it comes from (one of TITLE_SOURCES): the first
    readable of the user's rename, the AI title, the agent name and the first prompt; else
    the first that is not empty; else (None, None)."""
    candidates = [
        ("custom", title_text(custom)),
        ("ai", title_text(ai)),
        ("agent", title_text(agent)),
        ("prompt", title_text(first_prompt)),
    ]
    for source, text in candidates:
        if readable_title(text):
            return text, source
    for source, text in candidates:
        if text:
            return text, source
    return None, None


# --- shared session title: end ---
