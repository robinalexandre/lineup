"""Pairs the coder's session uploader and runner with the hub by itself (docs/sessions.md).

The agent mints the two pairing codes in process, as itself, and hands them to the coder
over the internal network with the coder's token (``POST /pairing``): the coder never holds
a secret of the agent's. It asks the coder what is paired first and mints only what is
missing, so a pairing that exists (or that the user revoked from the app: the coder keeps
its token file) is never redone. Until both are paired it tries every few minutes, the
coder may start after the agent; then, once an hour, it tells the coder again so the
repositories cloned since are allowed.
"""

from __future__ import annotations

import asyncio
import logging
from collections.abc import Callable
from urllib.parse import urlsplit

import httpx

log = logging.getLogger(__name__)

RETRY_SECONDS = 180
KEEP_SECONDS = 3600
KINDS = {"uploader": "coder uploader", "runner": "coder runner"}

# (kind, name) -> the code
Mint = Callable[[str, str], str]


class CoderPairing:
    def __init__(
        self,
        http: httpx.AsyncClient,
        coder_url: str,
        coder_token: str,
        hub_url: str,
        mint: Mint,
        retry_seconds: float = RETRY_SECONDS,
        keep_seconds: float = KEEP_SECONDS,
    ) -> None:
        self._http = http
        self._url = coder_url.rstrip("/")
        self._headers = {"Authorization": f"Bearer {coder_token}"}
        self._hub_url = hub_url
        self._mint = mint
        self._retry = retry_seconds
        self._keep = keep_seconds
        self._warned = False

    async def once(self) -> bool:
        """One pass. True once the coder has both paired, False while it has not or cannot
        be asked."""
        try:
            resp = await self._http.get(f"{self._url}/pairing", headers=self._headers, timeout=20)
            resp.raise_for_status()
            paired = resp.json()
            body: dict[str, str] = {"hub_url": self._hub_url}
            for kind, name in KINDS.items():
                if not paired.get(kind):
                    body[f"{kind}_code"] = self._mint(kind, name)
            resp = await self._http.post(
                f"{self._url}/pairing", json=body, headers=self._headers, timeout=60
            )
            resp.raise_for_status()
            result = resp.json()
        except (httpx.HTTPError, ValueError) as error:
            if not self._warned:
                self._warned = True
                log.info("coder pairing: the coder did not answer yet (%s)", error)
            return False
        self._warned = False
        for kind, message in (result.get("errors") or {}).items():
            log.warning("coder pairing: the %s was refused: %s", kind, message)
        return all(result.get(kind) for kind in KINDS)

    async def run(self) -> None:
        while True:
            try:
                done = await self.once()
            except Exception:  # noqa: BLE001 (the loop outlives a bad pass)
                log.exception("coder pairing failed")
                done = False
            await asyncio.sleep(self._keep if done else self._retry)


def hub_address(public_url: str | None, prefix: str) -> str | None:
    """The hub's base URL as a device pairs with it: https only, which the clients demand."""
    if not public_url:
        return None
    parts = urlsplit(public_url)
    if parts.scheme != "https" or not parts.hostname:
        return None
    return f"{public_url.rstrip('/')}{prefix}"
