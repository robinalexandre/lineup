"""The common bot protections, told apart from a site's own refusal by what they answer.

Shared by the plain page reader (tools/web_pages.py) and the remote browser
(tools/browser.py): a wall hands the reader's page over to the browser, and a DataDome block
sends the browser to its next exit at once (docs/browser.md, "When a site is blocked").
Only the answer's status, headers and first bytes are looked at, by the code: nothing of it
reaches the model. A plain ``403`` with none of these signs is not a wall.
"""

from __future__ import annotations

import re
from collections.abc import Mapping
from dataclasses import dataclass

DATADOME = "DataDome"
CLOUDFLARE = "Cloudflare"
PERIMETERX = "PerimeterX"
AKAMAI = "Akamai"
# The answers a wall turns a visitor away with.
REFUSALS = frozenset({403, 429, 503})
# How much of a body is looked at: the challenge pages are small, their markers early.
BODY_CHARS = 200_000

_DATADOME_PAGE = re.compile(r"captcha-delivery\.com", re.IGNORECASE)
# DataDome's device check, which a real browser passes by itself after a few seconds.
_DATADOME_CHECK = re.compile(r"captcha-delivery\.com/interstitial", re.IGNORECASE)
_DATADOME_COOKIE = re.compile(r"(?:^|[\s,;])datadome=", re.IGNORECASE)
# Only a challenge page defines _cf_chl_opt; Turnstile's frame also sits in ordinary forms,
# so it counts on a refusal only.
_CF_CHALLENGE = re.compile(r"_cf_chl_opt", re.IGNORECASE)
_CF_REFUSAL = re.compile(r"challenges\.cloudflare\.com|cf-error-details|cf-chl-", re.IGNORECASE)
# HUMAN's (PerimeterX's) "press and hold" sits in a px-captcha element; its sensor scripts
# and cookies are on ordinary pages too, so they count on a refusal only.
_PX_CHALLENGE = re.compile(r"px-captcha", re.IGNORECASE)
_PX_REFUSAL = re.compile(r"_pxAppId|px-cdn\.net|px-cloud\.net|perimeterx", re.IGNORECASE)
_PX_COOKIE = re.compile(r"(?:^|[\s,;])_px(?:hd|3|vid)?=", re.IGNORECASE)
_AKAMAI_REFUSAL = re.compile(r"errors\.edgesuite\.net", re.IGNORECASE)
_AKAMAI_COOKIE = re.compile(r"(?:^|[\s,;])(?:_abck|bm_sz|ak_bmsc)=", re.IGNORECASE)


@dataclass(frozen=True)
class Wall:
    """A bot protection that answered in the site's place. ``passes`` is DataDome's device
    check, which a real browser passes by itself: no block, so the exit is not burnt."""

    name: str
    passes: bool = False

    @property
    def burns_exit(self) -> bool:
        """DataDome decided against this exit's address: each new try there makes it worse,
        so the next exit is tried at once, never this one again."""
        return self.name == DATADOME and not self.passes


def detect(status: int | None, headers: Mapping[str, str], body: str = "") -> Wall | None:
    """The wall that answered, or None for the site's own answer (a plain 403 included)."""
    head = {str(k).lower(): str(v) for k, v in headers.items()}
    cookies = head.get("set-cookie", "")
    body = body[:BODY_CHARS]
    refused = status in REFUSALS
    if _DATADOME_PAGE.search(body):
        return Wall(DATADOME, passes=bool(_DATADOME_CHECK.search(body)))
    if refused and ("x-datadome" in head or "x-dd-b" in head or _DATADOME_COOKIE.search(cookies)):
        return Wall(DATADOME)
    if head.get("cf-mitigated", "").lower() == "challenge" or _CF_CHALLENGE.search(body):
        return Wall(CLOUDFLARE)
    if refused and "cloudflare" in head.get("server", "").lower() and _CF_REFUSAL.search(body):
        return Wall(CLOUDFLARE)
    if _PX_CHALLENGE.search(body):
        return Wall(PERIMETERX)
    if refused and (_PX_REFUSAL.search(body) or _PX_COOKIE.search(cookies)):
        return Wall(PERIMETERX)
    if status == 403 and (
        "akamaighost" in head.get("server", "").lower()
        or _AKAMAI_REFUSAL.search(body)
        or _AKAMAI_COOKIE.search(cookies)
    ):
        return Wall(AKAMAI)
    return None
