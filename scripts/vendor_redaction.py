"""Copies the code the session uploader shares with the server into it: the redaction rules
(src/lineup_agent/redaction.py), the session title rule (src/lineup_agent/session_titles.py)
and the plan parser (src/lineup_agent/session_plan.py). The uploader
(clients/session_upload/session_upload.py) runs alone on each computer and cannot import
them. Run it after changing one; ``--check`` only says whether the copies differ (exit 1 when
they do), as tests/test_redaction.py, test_session_titles.py and test_session_plan.py do.

    python3 scripts/vendor_redaction.py [--check]
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "src" / "lineup_agent" / "redaction.py"
UPLOADER = ROOT / "clients" / "session_upload" / "session_upload.py"
BEGIN = "# --- shared redaction: begin"
END = "# --- shared redaction: end ---"
TITLES = ROOT / "src" / "lineup_agent" / "session_titles.py"
TITLES_BEGIN = "# --- shared session title: begin"
TITLES_END = "# --- shared session title: end ---"
PLAN = ROOT / "src" / "lineup_agent" / "session_plan.py"
PLAN_BEGIN = "# --- shared session plan: begin"
PLAN_END = "# --- shared session plan: end ---"
# Each shared block: the file it comes from and the lines that open and close it.
BLOCKS = (
    (SOURCE, BEGIN, END),
    (TITLES, TITLES_BEGIN, TITLES_END),
    (PLAN, PLAN_BEGIN, PLAN_END),
)


def block(text: str, where: Path, begin: str = BEGIN, end: str = END) -> tuple[int, int]:
    """Where the shared block starts and ends in ``text``: its begin line to the end of its
    end line."""
    start = text.find(begin)
    stop = text.find(end, start + 1)
    if start < 0 or stop < 0 or text.count(begin) != 1 or text.count(end) != 1:
        raise SystemExit(f"{where}: needs exactly one block opened by {begin!r}")
    return start, stop + len(end)


def shared(text: str, where: Path, begin: str = BEGIN, end: str = END) -> str:
    start, stop = block(text, where, begin, end)
    return text[start:stop]


def vendored(source: str, uploader: str, begin: str = BEGIN, end: str = END) -> str:
    """The uploader's text with the source's block in place of its own."""
    start, stop = block(uploader, UPLOADER, begin, end)
    return uploader[:start] + shared(source, SOURCE, begin, end) + uploader[stop:]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--check", action="store_true", help="only compare the copies")
    args = parser.parse_args(argv)
    uploader = UPLOADER.read_text(encoding="utf-8")
    updated = uploader
    for source, begin, end in BLOCKS:
        updated = vendored(source.read_text(encoding="utf-8"), updated, begin, end)
    if updated == uploader:
        print("The uploader's shared code is the server's.")
        return 0
    if args.check:
        print(f"{UPLOADER.relative_to(ROOT)} differs from the server's shared code.")
        return 1
    UPLOADER.write_text(updated, encoding="utf-8", newline="\n")
    print(f"Copied the shared code into {UPLOADER.relative_to(ROOT)}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
