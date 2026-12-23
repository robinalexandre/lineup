"""Lineup's web app (``web/lineup``), served at ``/lineup/`` from its build folder.

The app calls the Hub API on the same origin, so it needs no CORS. Hashed assets are cached
for a year; ``index.html``, the service worker and the manifest are revalidated on every
load, so a deploy reaches the installed app at its next start. A path that is not a file of
the build is one of the app's own routes (``/lineup/pr/<id>``, the twin of ``hub://pr/<id>``)
and gets ``index.html``. Without a build (a dev run of the Python tests), every path is 404.
"""

from __future__ import annotations

from pathlib import Path
from urllib.parse import quote

from fastapi import APIRouter, Response
from fastapi.responses import FileResponse, RedirectResponse

from lineup_agent.config import get_settings
from lineup_agent.link_host import on_link_host

ROUTE = "/lineup"

CSP = (
    "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data: blob:; "
    "media-src 'self' blob:; font-src 'self'; connect-src 'self'; manifest-src 'self'; "
    "worker-src 'self'; object-src 'none'; frame-src blob:; frame-ancestors 'none'; "
    "base-uri 'none'; form-action 'none'"
)
HEADERS = {
    "Content-Security-Policy": CSP,
    "Referrer-Policy": "no-referrer",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "X-Robots-Tag": "noindex, nofollow, noarchive",
    "Cross-Origin-Opener-Policy": "same-origin",
    "Permissions-Policy": "geolocation=(), microphone=(), payment=(), usb=()",
}
IMMUTABLE = "public, max-age=31536000, immutable"
REVALIDATE = "no-cache"
DAY = "public, max-age=86400"
# Fetched again on every start: they name the hashed files of the current deploy.
ALWAYS_FRESH = {"index.html", "sw.js", "manifest.webmanifest"}
STATIC_FOLDERS = ("assets/", "icons/")
MEDIA_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".json": "application/json",
    ".webmanifest": "application/manifest+json",
    ".png": "image/png",
    ".svg": "image/svg+xml",
    ".ico": "image/x-icon",
    ".woff2": "font/woff2",
    ".txt": "text/plain; charset=utf-8",
}

router = APIRouter(include_in_schema=False)


def build_dir() -> Path:
    return Path(get_settings().lineup_web_dir)


def lineup_link(public_url: str | None, *segments: str, link_host: str | None = None) -> str:
    """A link into Lineup: ``lineup_link(url, "guide", id)`` is the twin of
    ``hub://guide/<id>``, which opens the native app where its universal links are set up
    and this web app anywhere else. Without segments, Lineup's home. With a shared
    ``link_host`` (``LINEUP_LINK_HOST``), the same link through that host."""
    path = "".join(f"/{quote(segment, safe='')}" for segment in segments)
    return on_link_host(f"{(public_url or '').rstrip('/')}{ROUTE}{path or '/'}", link_host)


def _not_found() -> Response:
    return Response("Not Found", status_code=404, media_type="text/plain", headers=HEADERS)


def _file(path: Path, cache: str) -> Response:
    media_type = MEDIA_TYPES.get(path.suffix.lower(), "application/octet-stream")
    return FileResponse(path, media_type=media_type, headers={**HEADERS, "Cache-Control": cache})


def _inside(root: Path, relative: str) -> Path | None:
    """The file ``relative`` names in the build, or None (missing, a folder, or outside)."""
    if not relative or "\\" in relative or "\x00" in relative:
        return None
    candidate = (root / relative).resolve()
    if not candidate.is_relative_to(root) or not candidate.is_file():
        return None
    return candidate


@router.api_route(ROUTE, methods=["GET", "HEAD"])
async def lineup_root() -> Response:
    return RedirectResponse(f"{ROUTE}/", status_code=308, headers=HEADERS)


@router.api_route(ROUTE + "/{path:path}", methods=["GET", "HEAD"])
async def lineup_file(path: str) -> Response:
    root = build_dir().resolve()
    index = root / "index.html"
    if not index.is_file():
        return _not_found()
    found = _inside(root, path)
    if found is not None:
        relative = found.relative_to(root).as_posix()
        if relative in ALWAYS_FRESH:
            return _file(found, REVALIDATE)
        if relative.startswith("assets/"):
            return _file(found, IMMUTABLE)
        return _file(found, DAY)
    # A missing file of the build stays missing (an old hashed script after a deploy must
    # not come back as HTML); anything else is a route of the app, whose ids may hold dots.
    if path.startswith(STATIC_FOLDERS) or ("/" not in path and "." in path):
        return _not_found()
    return _file(index, REVALIDATE)
