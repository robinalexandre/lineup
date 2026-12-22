#!/usr/bin/env python3
"""Checks the App Store texts of apple/AppStore against Apple's limits.

    python3 apple/AppStore/check_metadata.py            # limits, words, French spacing
    python3 apple/AppStore/check_metadata.py --release  # and no {{PLACEHOLDER}} left
    python3 apple/AppStore/check_metadata.py --fix      # puts the French narrow spaces in
    python3 apple/AppStore/check_metadata.py --root path/to/metadata
    python3 apple/AppStore/check_metadata.py --write-docs  # copies the texts into the docs

The layout is fastlane deliver's (metadata/<locale>/<field>.txt), so the same files can be
uploaded by a tool later. Every locale folder found is checked, whatever the languages: a
folder is a locale when its name looks like one (`fr-FR`, `en-US`, `de-DE`, `ja`). Limits are
in characters, as App Store Connect counts them. French typography is checked for the `fr`
locales. With --release, the pages next to the metadata (privacy-policy.md, support.md) must
have no placeholder left either.

Words that must never reach the store (a person's name, a brand that is not yours) are read
from `forbidden_words.txt` next to this script, one regular expression per line, and from
`forbidden_words.local.txt` (gitignored) for the ones you would rather not commit.

docs/app-store.md and its French twin show the texts ready to paste: each block that follows
a `<!-- metadata: <locale>/<field>.txt -->` line is a copy of that file. The check fails when
a copy differs; --write-docs brings them in line.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
LIMITS = {
    "name.txt": 30,
    "subtitle.txt": 30,
    "promotional_text.txt": 170,
    "description.txt": 4000,
    "keywords.txt": 100,
    "release_notes.txt": 4000,
    "support_url.txt": 255,
    "privacy_url.txt": 255,
    "marketing_url.txt": 255,
}
# The fields App Store Connect asks for in every localization.
REQUIRED = ("name.txt", "subtitle.txt", "description.txt", "keywords.txt", "support_url.txt")
REVIEW_NOTES_LIMIT = 4000
PAGES = ("privacy-policy.md", "support.md")
LOCALE = re.compile(r"^[a-z]{2,3}(-[A-Za-z]{2,4})*$")
# A name option may leave room for a name chosen later: "Lineup for {{AGENT_NAME}}".
AGENT_NAME = "{{AGENT_NAME}}"
PLACEHOLDER = re.compile(r"\{\{[A-Z_]+\}\}")
NARROW = " "
# French typography: a narrow no-break space before : ; ? ! and inside « », except in a
# clock time (12:40) or a URL.
FRENCH_BEFORE = re.compile(r"[   ]?([:;?!»])")
FRENCH_AFTER = re.compile(r"(«)[   ]?")
# Words in a name that its subtitle may repeat.
NAME_GLUE = {"lineup", "for", "pour", "-", "–"}
DOCS = (HERE.parents[1] / "docs" / "app-store.md", HERE.parents[1] / "docs" / "fr" / "app-store.md")
DOC_BLOCK = re.compile(r"(<!-- metadata: (?P<path>\S+) -->\n```text\n)(?P<body>.*?)(\n```)", re.S)


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8").rstrip("\n")


def locales(root: Path) -> list[Path]:
    return sorted(p for p in root.iterdir() if p.is_dir() and LOCALE.match(p.name))


def forbidden_words(folder: Path = HERE) -> re.Pattern[str] | None:
    words = []
    for name in ("forbidden_words.txt", "forbidden_words.local.txt"):
        path = folder / name
        if path.exists():
            words += [
                line.strip()
                for line in path.read_text(encoding="utf-8").splitlines()
                if line.strip() and not line.lstrip().startswith("#")
            ]
    if not words:
        return None
    return re.compile(r"\b(" + "|".join(words) + r")\b", re.IGNORECASE)


def description_marks(folder: Path = HERE) -> frozenset[str]:
    """Third-party names the description may say to tell what the app works with, and only
    there: never in the name, subtitle, keywords or promotional text (guideline 2.3.7)."""
    path = folder / "description_marks.txt"
    if not path.exists():
        return frozenset()
    return frozenset(
        line.strip().lower()
        for line in path.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    )


def name_options(path: Path) -> list[tuple[str, str]]:
    options = []
    for line in read(path).splitlines():
        if line.strip() and not line.startswith("#"):
            name, _, subtitle = (part.strip() for part in line.partition("|"))
            options.append((name, subtitle))
    return options


def french_spacing_issues(text: str) -> list[str]:
    issues = []
    for match in FRENCH_BEFORE.finditer(text):
        mark, start = match.group(1), match.start(1)
        after = text[start + 1 : start + 2]
        if mark == ":" and (after.isdigit() or after == "/"):
            continue
        if text[start - 1 : start] != NARROW:
            context = text[max(0, start - 20) : start + 2]
            issues.append(f"no narrow no-break space before {mark!r}: …{context}…")
    for match in FRENCH_AFTER.finditer(text):
        end = match.end(1)
        if text[end : end + 1] != NARROW:
            issues.append(f"no narrow no-break space after «: …{text[end - 1 : end + 20]}…")
    return issues


def fix_french_spacing(text: str) -> str:
    def before(match: re.Match[str]) -> str:
        mark = match.group(1)
        after = match.string[match.end(1) : match.end(1) + 1]
        if mark == ":" and (after.isdigit() or after == "/"):
            return match.group(0)
        return NARROW + mark

    return FRENCH_AFTER.sub("«" + NARROW, FRENCH_BEFORE.sub(before, text))


def is_french(locale: str) -> bool:
    return locale.split("-")[0] == "fr"


def check(
    root: Path,
    release: bool,
    forbidden: re.Pattern[str] | None = None,
    marks: frozenset[str] | None = None,
) -> list[str]:
    errors = []
    marks = description_marks() if marks is None else marks

    def limit(label: str, text: str, most: int) -> None:
        if len(text) > most:
            errors.append(f"{label}: {len(text)} characters, at most {most}")

    def words(label: str, text: str, allowed: frozenset[str] = frozenset()) -> None:
        found = forbidden and next(
            (m for m in forbidden.finditer(text) if m.group(0).lower() not in allowed), None
        )
        if found:
            errors.append(f"{label}: {found.group(0)!r} must not appear in the store texts")
        if release and (left := PLACEHOLDER.search(text)):
            errors.append(f"{label}: {left.group(0)} is still a placeholder")

    found = locales(root)
    if not found:
        errors.append(f"{root}: no locale folder (fr-FR, en-US…)")
    for folder in found:
        locale = folder.name
        for field in REQUIRED:
            if not (folder / field).exists():
                errors.append(f"{locale}/{field}: missing")
        for path in sorted(folder.glob("*.txt")):
            field = path.name
            text = read(path)
            label = f"{locale}/{field}"
            if field == "name_options.txt":
                continue
            if not text.strip():
                errors.append(f"{label}: empty")
            if field in LIMITS:
                limit(label, text, LIMITS[field])
            words(label, text, marks if field == "description.txt" else frozenset())
            if is_french(locale) and not field.endswith("_url.txt"):
                errors += [f"{label}: {issue}" for issue in french_spacing_issues(text)]

        keywords_path = folder / "keywords.txt"
        name_path = folder / "name.txt"
        if keywords_path.exists():
            keywords = read(keywords_path).split(",")
            if any(word != word.strip() for word in keywords):
                errors.append(f"{locale}/keywords.txt: no space around the commas, it counts")
            if len({word.strip().lower() for word in keywords}) != len(keywords):
                errors.append(f"{locale}/keywords.txt: a keyword is repeated")
            if name_path.exists():
                name = read(name_path).lower().split()
                for word in keywords:
                    if word.strip().lower() in name:
                        errors.append(f"{locale}/keywords.txt: {word!r} is already in the name")

        options_path = folder / "name_options.txt"
        if options_path.exists():
            options = name_options(options_path)
            if not options:
                errors.append(f"{locale}/name_options.txt: no name")
            if options and name_path.exists() and options[0][0] != read(name_path):
                errors.append(f"{locale}/name_options.txt: the first option is not name.txt")
            for name, subtitle in options:
                fixed = name.replace(AGENT_NAME, "")
                limit(f"{locale} name option {name!r}", fixed, 30)
                limit(f"{locale} subtitle {subtitle!r}", subtitle, 30)
                words(f"{locale} name option {name!r}", fixed + " " + subtitle)
                if not subtitle:
                    errors.append(f"{locale} name option {name!r}: no subtitle")
                subtitle_words = set(re.findall(r"\w+", subtitle.lower()))
                for word in re.findall(r"\w+", fixed.lower()):
                    if word not in NAME_GLUE and word in subtitle_words:
                        errors.append(
                            f"{locale} name option {name!r}: the subtitle repeats {word!r}"
                        )
                if is_french(locale):
                    errors += [
                        f"{locale} name option {name!r}: {issue}"
                        for issue in french_spacing_issues(name + " " + subtitle)
                    ]

    for path in sorted(root.glob("*.txt")):
        words(path.name, read(path))
    for notes in sorted((root / "review_information").glob("notes*.txt")):
        text = read(notes)
        limit(f"review_information/{notes.name}", text, REVIEW_NOTES_LIMIT)
        words(f"review_information/{notes.name}", text)
    for page in PAGES:
        path = root.parent / page
        if path.exists():
            words(page, read(path))
    return errors


def docs_copies(root: Path, doc: Path) -> tuple[str, list[str]]:
    """The doc with every metadata block set from its file, and what differed or is missing."""
    errors = []

    def fill(match: re.Match[str]) -> str:
        source = root / match.group("path")
        if not source.is_file():
            errors.append(f"{doc.name}: {match.group('path')} is not a metadata file")
            return match.group(0)
        text = read(source)
        if text != match.group("body"):
            errors.append(f"{doc.name}: the copy of {match.group('path')} differs from the file")
        return match.group(1) + text + match.group(4)

    return DOC_BLOCK.sub(fill, doc.read_text(encoding="utf-8")), errors


def check_docs(root: Path, docs: tuple[Path, ...] = DOCS) -> list[str]:
    errors = []
    for doc in docs:
        if doc.exists():
            found = docs_copies(root, doc)[1]
            errors += [f"{error} (run check_metadata.py --write-docs)" for error in found]
    return errors


def write_docs(root: Path, docs: tuple[Path, ...] = DOCS) -> None:
    for doc in docs:
        if doc.exists():
            text, changed = docs_copies(root, doc)
            if changed:
                doc.write_text(text, encoding="utf-8")
                print(f"updated {doc.name}")


def report_agent_name_room(root: Path) -> None:
    for folder in locales(root):
        path = folder / "name_options.txt"
        if not path.exists():
            continue
        for name, _ in name_options(path):
            if AGENT_NAME in name:
                room = 30 - len(name.replace(AGENT_NAME, ""))
                print(f"{folder.name}: {name!r} leaves {room} characters for the name")


def fix(root: Path) -> None:
    for folder in locales(root):
        if not is_french(folder.name):
            continue
        for path in sorted(folder.glob("*.txt")):
            if path.name.endswith("_url.txt"):
                continue
            text = path.read_text(encoding="utf-8")
            lines = text.splitlines(keepends=True)
            fixed = "".join(
                line if line.startswith("#") else fix_french_spacing(line) for line in lines
            )
            if fixed != text:
                path.write_text(fixed, encoding="utf-8")
                print(f"fixed {path.relative_to(root)}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--release", action="store_true", help="fail on any {{PLACEHOLDER}} left")
    parser.add_argument("--fix", action="store_true", help="put the French narrow spaces in")
    parser.add_argument("--root", type=Path, default=HERE / "metadata", help="the metadata folder")
    parser.add_argument(
        "--write-docs", action="store_true", help="copy the texts into docs/app-store.md"
    )
    args = parser.parse_args(argv)
    if args.fix:
        fix(args.root)
    ours = args.root.resolve() == (HERE / "metadata").resolve()
    if args.write_docs and ours:
        write_docs(args.root)
    errors = check(args.root, args.release, forbidden_words())
    if ours:
        errors += check_docs(args.root)
    for error in errors:
        print(f"error: {error}", file=sys.stderr)
    if not errors:
        print("App Store metadata: every text fits its limit.")
        report_agent_name_room(args.root)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
