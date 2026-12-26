"""Reads one PDF in a process of its own (pdf_reading.py starts it): the file on stdin, one
JSON object on stdout. Run by its path with ``python -I``, so it imports nothing of the agent.

    python -I pdf_child.py <max_pages> <max_chars> <max_scans> <side> <seconds>

The PDF may be written by anyone, and PDFium parses it in C++: this process holds no secret,
its memory and its time are bounded, and it is killed if it takes too long."""

from __future__ import annotations

import base64
import io
import json
import sys

# A page with less text than this is a scan: a page number or a stamp is not its text.
MIN_CHARS = 40
MAX_MEMORY = 1024 * 1024 * 1024
JPEG_QUALITY = 80


def limit(seconds: int) -> None:
    try:
        import resource
    except ImportError:
        return
    for what, most in ((resource.RLIMIT_AS, MAX_MEMORY), (resource.RLIMIT_CPU, seconds)):
        try:
            resource.setrlimit(what, (most, most))
        except (ValueError, OSError):
            pass  # macOS refuses RLIMIT_AS; the parent's own time limit still holds


def read(data: bytes, max_pages: int, max_chars: int, max_scans: int, side: int) -> dict:
    import pypdfium2 as pdfium

    pdf = pdfium.PdfDocument(data)
    total = len(pdf)
    pages: list[dict] = []
    left, scans, scans_left_out = max_chars, 0, 0
    for index in range(min(total, max_pages)):
        page = pdf[index]
        text = page.get_textpage().get_text_bounded().replace("\r\n", "\n").strip()
        entry: dict = {"page": index + 1, "text": text[: max(left, 0)]}
        left -= len(text)
        if len(text) < MIN_CHARS and max_scans:
            if scans < max_scans:
                scans += 1
                entry["image"] = render(page, side)
            else:
                scans_left_out += 1
        pages.append(entry)
        page.close()
        if left <= 0:
            break
    return {
        "total": total,
        "pages": pages,
        "text_cut": left < 0,
        "scans_left_out": scans_left_out,
    }


def render(page, side: int) -> str:
    width, height = page.get_size()
    # Of the longest side, whatever size the page declares.
    scale = side / max(width, height, 1)
    picture = page.render(scale=scale).to_pil().convert("RGB")
    out = io.BytesIO()
    picture.save(out, "JPEG", quality=JPEG_QUALITY)
    return base64.b64encode(out.getvalue()).decode()


def main(args: list[str]) -> int:
    max_pages, max_chars, max_scans, side, seconds = (int(a) for a in args)
    limit(seconds)
    data = sys.stdin.buffer.read()
    try:
        found = read(data, max_pages, max_chars, max_scans, side)
    except Exception as exc:
        # The kind only: a parser's message may repeat the file's own words.
        found = {"error": type(exc).__name__, "password": "password" in str(exc).lower()}
    sys.stdout.write(json.dumps(found))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
