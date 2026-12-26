"""A PDF for a model that takes none: its text, and its scanned pages as pictures.

Only Anthropic's API reads a PDF as a document (llm.DOCUMENT_PROVIDERS). For every other
provider, and for a plan's engine, the ``document`` blocks of a request become text blocks
holding the pages' text and, for the pages without any (a scan), image blocks of those pages.
What the model gets stays what it was: a file someone wrote, data between ``<file>`` tags.

The file is read by PDFium in a process of its own (pdf_child.py) with no environment, a size,
a page count, a memory and a time it can't go past.
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import json
import logging
import re
import subprocess
import sys
import time
from collections import OrderedDict
from dataclasses import dataclass, field
from html import escape
from pathlib import Path
from typing import Any

log = logging.getLogger(__name__)

PDF = "application/pdf"
CHILD = Path(__file__).with_name("pdf_child.py")
MAX_BYTES = 30 * 1024 * 1024
MAX_PAGES = 300
MAX_CHARS = 200_000
# Pages of a scan shown in one request; a provider that takes fewer pictures says so
# (llm.Endpoint.max_images).
MAX_SCANS = 20
# The longest side of a page shown, in pixels: small print stays readable, and providers
# scale down past about this.
SIDE = 1568
SECONDS = 60
# Rendering is work for the server's processor: one file at a time.
_ONE_AT_A_TIME = asyncio.Semaphore(1)
# A turn sends the same file again at each round of tools: the last ones read are kept, a
# few minutes and a few dozen MB of them.
_KEPT = 4
_KEPT_BYTES = 48 * 1024 * 1024
_KEPT_SECONDS = 300.0
# A failure is kept too: a file that takes a minute to fail would take it at every round.
_read: OrderedDict[tuple[str, int], _Kept] = OrderedDict()
# What could close the tags a file is given between, or open others like them: the end of a
# ``file`` element, whatever is slipped before its name, or its start with a name. Any other
# markup is left as it is.
_FENCE = re.compile(r"<(?=[^\w<>/]*/[^\w<>]*file\b|[^\w<>]*file\b[^<>]*\bname\s*=)", re.IGNORECASE)


class Unreadable(Exception):
    """Why the PDF can't be read, in words for the model."""


@dataclass
class Pages:
    total: int
    # (page number, its text, the page as a JPEG when it has no text)
    pages: list[tuple[int, str, bytes | None]] = field(default_factory=list)
    text_cut: bool = False
    scans_left_out: int = 0

    @property
    def size(self) -> int:
        return sum(len(words) + len(image or b"") for _, words, image in self.pages)


@dataclass
class _Kept:
    found: Pages | Unreadable
    until: float

    @property
    def size(self) -> int:
        return self.found.size if isinstance(self.found, Pages) else 0


def _forget() -> None:
    """Drops what is too old or too much, the oldest first."""
    now = time.monotonic()
    for key in [k for k, kept in _read.items() if kept.until <= now]:
        del _read[key]
    while len(_read) > _KEPT or sum(kept.size for kept in _read.values()) > _KEPT_BYTES:
        _read.popitem(last=False)


def _run(data: bytes, max_scans: int) -> Pages:
    limits = (MAX_PAGES, MAX_CHARS, max_scans, SIDE, SECONDS)
    try:
        done = subprocess.run(  # noqa: S603 (our own script, by this Python)
            [sys.executable, "-I", str(CHILD), *(str(n) for n in limits)],
            input=data,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=SECONDS,
            env={},
            check=False,
        )
    except subprocess.TimeoutExpired:
        raise Unreadable("it took too long to read") from None
    try:
        found = json.loads(done.stdout)
    except ValueError:
        raise Unreadable("it could not be read") from None
    if "error" in found:
        log.info("A PDF could not be read: %s", found["error"])
        raise Unreadable(
            "it is protected by a password" if found.get("password") else "it could not be read"
        )
    return Pages(
        found["total"],
        [
            (p["page"], p["text"], base64.b64decode(p["image"]) if "image" in p else None)
            for p in found["pages"]
        ],
        found["text_cut"],
        found["scans_left_out"],
    )


async def read_pdf(data: bytes, max_scans: int = MAX_SCANS) -> Pages:
    """The PDF's pages; raises Unreadable."""
    if len(data) > MAX_BYTES:
        raise Unreadable(f"it is larger than {MAX_BYTES // 1024**2} MB")
    key = (hashlib.sha256(data).hexdigest(), max_scans)
    async with _ONE_AT_A_TIME:
        _forget()
        if kept := _read.pop(key, None):
            found = kept.found
        else:
            try:
                found = await asyncio.to_thread(_run, data, max_scans)
            except Unreadable as exc:
                found = exc
        _read[key] = _Kept(found, time.monotonic() + _KEPT_SECONDS)
        _forget()
    # No later file may come: the memory is given back all the same.
    asyncio.get_running_loop().call_later(_KEPT_SECONDS + 1, _forget)
    if isinstance(found, Unreadable):
        raise Unreadable(str(found))
    return found


def unfenced(text: str) -> str:
    """A file's text unable to close, or open, the ``<file>`` tags it is given between."""
    return _FENCE.sub("&lt;", text)


def page_image(data: bytes) -> dict[str, Any]:
    source = {"type": "base64", "media_type": "image/jpeg", "data": base64.b64encode(data).decode()}
    return {"type": "image", "source": source}


def pages_as_blocks(name: str, pages: Pages) -> list[dict[str, Any]]:
    text = "\n".join(f"## Page {n}\n{unfenced(words)}" for n, words, _ in pages.pages if words)
    shown = [(n, image) for n, _, image in pages.pages if image is not None]
    notes = []
    if shown:
        numbers = ", ".join(str(n) for n, _ in shown)
        notes.append(f"shown as pictures below, having no text (a scan): page {numbers}")
    if pages.scans_left_out:
        notes.append(f"{pages.scans_left_out} more scanned pages are not shown")
    if pages.text_cut or len(pages.pages) < pages.total:
        notes.append("the file is longer than what is given here")
    head = f'<file name="{escape(name)}" pages="{pages.total}">'
    about = f"\n[{'; '.join(notes)}]" if notes else ""
    blocks: list[dict[str, Any]] = [
        {"type": "text", "text": f"{head}\n{text or '(no text)'}\n</file>{about}"}
    ]
    for number, image in shown:
        blocks += [{"type": "text", "text": f"[{escape(name)}, page {number}:]"}, page_image(image)]
    return blocks


def pdf_of(block: Any) -> bytes | None:
    """The PDF a ``document`` block carries, or None."""
    if not isinstance(block, dict) or block.get("type") != "document":
        return None
    source = block.get("source")
    if not isinstance(source, dict) or source.get("type") != "base64" or not source.get("data"):
        return None
    if source.get("media_type") not in (None, PDF):
        return None
    try:
        return base64.b64decode(source["data"], validate=True)
    except ValueError:
        return None


async def as_blocks(name: str, data: bytes, max_scans: int = MAX_SCANS) -> list[dict[str, Any]]:
    try:
        return pages_as_blocks(name, await read_pdf(data, max_scans))
    except Unreadable as exc:
        note = (
            f"[{escape(name)}: a PDF whose content can't be shown here: {exc}. It can still be "
            "attached or passed to a tool by its name.]"
        )
        return [{"type": "text", "text": note}]


async def _blocks_read(blocks: list[Any], max_scans: int) -> list[Any]:
    out: list[Any] = []
    for block in blocks:
        if (data := pdf_of(block)) is not None:
            out += await as_blocks(str(block.get("title") or "document.pdf"), data, max_scans)
        elif isinstance(block, dict) and isinstance(block.get("content"), list):
            out.append({**block, "content": await _blocks_read(block["content"], max_scans)})
        else:
            out.append(block)
    return out


async def without_pdfs(content: Any, max_scans: int = MAX_SCANS) -> Any:
    """A message's or a tool result's content with its PDFs as text and pictures; what was
    given is never changed."""
    if not isinstance(content, list):
        return content
    return await _blocks_read(content, max_scans)


async def messages_without_pdfs(
    messages: list[dict[str, Any]], max_scans: int = MAX_SCANS
) -> list[dict[str, Any]]:
    return [{**m, "content": await without_pdfs(m["content"], max_scans)} for m in messages]
