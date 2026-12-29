"""The one short line a waiting write is shown by, made from its exact line.

``Tool.summary`` shows a write whole, so what the user approves is what runs: with a job's
request or a note's text in it, that line fills a phone's screen. Here the long texts in it
are cut to their first words, and nothing else: who it goes to, the amounts, the files and
the commands stay whole. A cut always ends with "…", and what commits the user in the part
left out (a deletion, an amount, an address, a file) is named after it. The apps show this
line and fold the exact one behind "See the details"; what runs never comes from here.
"""

from __future__ import annotations

import json
import re
from collections.abc import Iterator
from typing import Any

# A line this short is one to read at a glance: nothing in it is cut.
GLANCE_CHARS = 140
# How much of the first long text and of each other one stays, less and less until the line
# is short enough: at the least, the first still says what it is about.
KEPT_CHARS = ((60, 60), (30, 30), (30, 0))
# A text up to this long is never cut.
LONG_CHARS = KEPT_CHARS[0][0]
# What of a cut text's commitments is named; the others are counted.
MAX_COMMITMENTS = 3

# The words an argument's name is made of ("recipient_email", "filePath") that make it one
# to show whole however long it is: whom it reaches, how much, which file, what is run.
WHOLE_WORDS = frozenset(
    "to cc bcc recipient recipients email emails address phone iban beneficiary amount price "
    "total file files filename path paths folder attachment attachments url urls link channel "
    "repo repository branch command cmd script sql query code id ids name".split()
)
# With one of these it is a text again: "file_content", "email_body".
TEXT_WORDS = frozenset("body content contents description message note notes text".split())

_WORD = re.compile(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])")
_COMMITMENTS = tuple(
    re.compile(pattern, re.IGNORECASE)
    for pattern in (
        # A deletion, in the languages the assistant speaks.
        r"\b(?:delet|remov|eras|overwrit|wip(?:e|ing)|purg|supprim|effac|écras|élimin|elimin"
        r"|borr(?:a|o|e)|sobrescrib)\w{0,12}|删除|清空|移除|覆盖",
        r"(?:[€$£¥]\s?\d[\d.,]{0,15}|\b\d[\d\s.,]{0,15}(?:[€$£¥]|(?:EUR|USD|GBP|CHF|euros?)\b|元))",
        r"\b[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){3,7}(?:\s?[A-Z0-9]{1,3})?\b",
        r"[\w.+-]{1,64}@[\w-]{1,63}(?:\.[\w-]{1,63}){1,4}",
        r"[\w./~-]{1,120}\.(?:pdf|docx?|xlsx?|pptx?|odt|ods|csv|zip|tar|gz|7z|jpe?g|png|heic"
        r"|mp[34]|mov|sql|db|sqlite|env|key|pem|json|ya?ml|ics|vcf|eml)\b",
    )
)


def _texts(value: Any, whole: bool = False) -> Iterator[str]:
    """Every long text of the arguments that may be cut."""
    if isinstance(value, dict):
        for key, item in value.items():
            words = {w.lower() for w in _WORD.findall(str(key))}
            yield from _texts(item, bool(words & WHOLE_WORDS) and not words & TEXT_WORDS)
    elif isinstance(value, list):
        for item in value:
            yield from _texts(item, whole)
    elif isinstance(value, str) and not whole and len(value) > LONG_CHARS:
        yield value


def _json(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(", ", ": "))


def _span(line: str, text: str) -> tuple[int, int] | None:
    """Where the line shows ``text``: whole, or its start when the tool cut it itself."""
    best = None
    for form in (text, text.replace("\n", " ⏎ "), _json(text)[1:-1]):
        shown = " ".join(form.split())
        start = line.find(shown[:LONG_CHARS])
        if start < 0:
            continue
        run = LONG_CHARS
        while run < len(shown) and line[start + run : start + run + 1] == shown[run]:
            run += 1
        end = start + len(line[start : start + run].rstrip())
        if best is None or end - start > best[1] - best[0]:
            best = (start, end)
    return best


def _commitments(text: str, visible: str) -> str:
    """What the part left out commits the user to, unless the line already shows it."""
    seen = visible.casefold()
    found: dict[str, str] = {}
    for number, pattern in enumerate(_COMMITMENTS):
        for match in pattern.finditer(text):
            word = " ".join(match.group().split())
            if word.casefold() not in seen:
                found.setdefault(word.casefold(), word)
                if number == 0:
                    break
    if not found:
        return ""
    named = list(found.values())
    left = len(named) - MAX_COMMITMENTS
    return f" ({', '.join(named[:MAX_COMMITMENTS])}{f', +{left}' if left > 0 else ''})"


def _cut(text: str, kept: int) -> str:
    """The first words of ``text``, ``kept`` characters at most."""
    head = text[:kept]
    if kept and not text[kept : kept + 1].isspace() and " " in head:
        head = head.rsplit(" ", 1)[0]
    return head.rstrip(" ,;:.(⏎") + "…"


def short_line(summary: str, args: dict[str, Any]) -> str:
    """``summary``, a write's exact line, with the long texts of its ``args`` cut short; the
    line itself when it is short already or holds nothing to cut."""
    if len(summary) <= GLANCE_CHARS:
        return summary
    base = summary
    for value in args.values():
        # A connector's arguments: the same words without the braces.
        if isinstance(value, dict) and value:
            named = ", ".join(f"{key}: {_json(item)}" for key, item in value.items())
            base = base.replace(" ".join(_json(value).split()), " ".join(named.split()), 1)
    texts = sorted(set(_texts(args)), key=lambda text: (-len(text), text))
    marked, cuts = base, {}
    for text in texts:
        if (span := _span(marked, text)) is None:
            continue
        start, end = span
        # A mark holds the place, so a text is never looked for inside another's words.
        mark = f"\0{len(cuts)}\0"
        cuts[mark] = marked[start:end]
        rest = marked[end:]
        if rest.lstrip().startswith("…"):
            rest = rest.lstrip()[1:]
        marked = marked[:start] + mark + rest
    line = marked
    in_order = sorted(cuts, key=marked.index)
    for first, others in KEPT_CHARS:
        heads = {m: _cut(cuts[m], first if m == in_order[0] else others) for m in in_order}
        visible = " ".join([marked, *heads.values()])
        line = marked
        for mark, head in heads.items():
            line = line.replace(mark, head + _commitments(cuts[mark], visible), 1)
        if len(line) <= GLANCE_CHARS:
            break
    return line if len(line) < len(summary) else summary
