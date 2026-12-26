"""What the models sign in with, as it ages (docs/models.md, "When a sign-in ends").

``ClaudeTokens``: the tokens of ``claude setup-token`` last a year and say nothing of their
end. Each one's date is kept (the day it was made here, else the day it was first seen), and
so is the token that took its place. A renewal never writes in the server's settings: the new
token stands for the one it replaced, wherever that one is set, until the user sets another.

``Refusals``: the keys, tokens and sign-ins a provider turned down, until one works again.
Both know a secret by its fingerprint; only the renewed tokens themselves are kept, in a file
readable by the agent's user only.
"""

from __future__ import annotations

import hashlib
import json
import logging
from collections.abc import Callable
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

log = logging.getLogger(__name__)

FILE = "claude-tokens.json"
YEAR = timedelta(days=365)
CHATGPT = "chatgpt"
COPILOT = "github-copilot"
# A provider may refuse once by mistake.
REFUSALS = 2


def fingerprint(secret: str) -> str:
    return hashlib.sha256(secret.encode()).hexdigest()[:16]


class ClaudeTokens:
    def __init__(self, clock: Callable[[], datetime] = lambda: datetime.now(UTC)) -> None:
        self._clock = clock
        self._file: Path | None = None
        # Fingerprint of a token of the settings -> the token that took its place.
        self._renewed: dict[str, str] = {}
        # Fingerprint of a token in use -> {"since": ISO time, "made": made here}.
        self._dates: dict[str, dict[str, Any]] = {}

    def open(self, file: Path) -> None:
        self._file, self._renewed, self._dates = file, {}, {}
        try:
            data = json.loads(file.read_text(encoding="utf-8"))
            self._renewed = {str(k): str(v) for k, v in data["renewed"].items()}
            self._dates = {
                str(k): {
                    "since": datetime.fromisoformat(v["since"]).isoformat(),
                    "made": v["made"] is True,
                }
                for k, v in data["dates"].items()
            }
        except FileNotFoundError:
            return
        except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
            log.warning("%s unreadable (%s): the settings' tokens only", file, type(exc).__name__)

    def current(self, configured: str) -> str:
        return self._renewed.get(fingerprint(configured), configured)

    def ends(self, configured: str) -> tuple[datetime, bool]:
        """When the token in use ends at the latest, and whether that is its real date."""
        token = fingerprint(self.current(configured))
        if token not in self._dates:
            self._dates[token] = {"since": self._clock().isoformat(), "made": False}
            self._save()
        date = self._dates[token]
        return datetime.fromisoformat(date["since"]) + YEAR, date["made"]

    def renew(self, configured: str, token: str) -> None:
        self._dates.pop(fingerprint(self.current(configured)), None)
        self._renewed[fingerprint(configured)] = token
        self._dates[fingerprint(token)] = {"since": self._clock().isoformat(), "made": True}
        self._save()

    def _save(self) -> None:
        if self._file is None:
            return
        # Imported on use: hub_cache imports the tools, which import the engines.
        from lineup_agent.hub_cache import write_atomically

        write_atomically(self._file, {"renewed": self._renewed, "dates": self._dates})


class Refusals:
    def __init__(self) -> None:
        self._counts: dict[str, int] = {}

    def refused(self, name: str) -> None:
        self._counts[name] = self._counts.get(name, 0) + 1

    def worked(self, name: str) -> None:
        self._counts.pop(name, None)

    def lasting(self, name: str) -> bool:
        return self._counts.get(name, 0) >= REFUSALS

    def any(self, name: str) -> bool:
        return name in self._counts


TOKENS = ClaudeTokens()
REFUSED = Refusals()
# Gives a link that renews a Claude token (claude_login.TokenLogin), once the agent can.
RENEWAL_LINKS: list[Callable[[str], str]] = []


def renewal_link(configured: str) -> str | None:
    return RENEWAL_LINKS[-1](configured) if RENEWAL_LINKS else None
