"""What opens the home asks for proof only the user has, either of:

- the 6 digits their authenticator app shows (TOTP, RFC 6238), from a secret only the server
  and their phone hold;
- a few letters of their secret phrase at positions the code draws at random (as some banks
  do), for when the phone's app is not at hand. Each answer shows a few letters in the chat
  history, so the phrase is long and changed now and then.

The model can't make either up and a page can't supply one, so an injected "open the door"
goes nowhere. A TOTP code works once, whatever it opened; a challenge is drawn by the code,
expires after CHALLENGE_SECONDS and is spent by any answer, right or wrong; MAX_WRONG_CODES
wrong answers in a row block opening for LOCKOUT_SECONDS. An answer counts only for what it
was asked for: one asked for a transfer (tools/qonto_transfers.py) opens nothing. In the
Lineup app it is typed on the action's own card and never reaches the chat (hub_proof.py).
Set up with scripts/unlock_codes_setup.py.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import secrets
import struct
import time
import unicodedata
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any
from urllib.parse import quote, urlencode

from lineup_agent.tools.base import ToolError

STEP_SECONDS = 30
DIGITS = 6
MAX_WRONG_CODES = 5
LOCKOUT_SECONDS = 15 * 60
CHALLENGE_LETTERS = 3
CHALLENGE_SECONDS = 5 * 60
# Challenges drawn within LOCKOUT_SECONDS without a right answer, before no more are.
MAX_DRAWS = 8
PURPOSE_SECONDS = 15 * 60
MIN_PHRASE_LETTERS = 12
# How long the card of a door or the car waits for the user's proof (base.park_for_proof).
UNLOCK_CARD_SECONDS = 5 * 60
# Starts the purpose of an answer typed in the app, on what it is for: it comes with the card
# it proves and never passes by the model, so asking for one spends no authenticator code.
APP_PURPOSE = "app:"
CODE_SCHEMA = {
    "type": "string",
    "description": "The user's answer, as they wrote it in their message: the 6 digits their "
    "authenticator app shows now, or the letters of their secret phrase the last challenge "
    "asked for. Leave it out to get the question to ask them. Never guessed, reused or kept.",
}


def new_secret() -> str:
    return base64.b32encode(secrets.token_bytes(20)).decode().rstrip("=")


def otpauth_uri(secret: str, account: str, issuer: str) -> str:
    query = urlencode({"secret": secret, "issuer": issuer, "digits": DIGITS})
    return f"otpauth://totp/{quote(issuer)}:{quote(account)}?{query}"


def totp(secret: str, step: int) -> str:
    key = base64.b32decode(secret.upper().replace(" ", "") + "=" * (-len(secret) % 8))
    digest = hmac.new(key, struct.pack(">Q", step), hashlib.sha1).digest()
    offset = digest[-1] & 0x0F
    value = struct.unpack(">I", digest[offset : offset + 4])[0] & 0x7FFFFFFF
    return str(value % 10**DIGITS).zfill(DIGITS)


def letters(text: str) -> str:
    """Letters and digits only, lower case, accents dropped: what positions count in."""
    decomposed = unicodedata.normalize("NFKD", text.casefold())
    return "".join(ch for ch in decomposed if ch.isalnum() and not unicodedata.combining(ch))


def write_private(path: Path, data: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data))
    os.chmod(tmp, 0o600)
    tmp.replace(path)


class Blocked(ToolError):
    """No answer is taken for a while, ``seconds`` from now."""

    def __init__(self, message: str, seconds: float) -> None:
        super().__init__(message)
        self.seconds = seconds


@dataclass(frozen=True)
class Question:
    """What proves it is the user: their authenticator's code, or these letters of their
    secret phrase (positions from 1, none when it is not asked) until ``expires``."""

    authenticator: bool
    letters: tuple[int, ...] = ()
    expires: float = 0.0


class UnlockCodes:
    def __init__(
        self,
        store: Path,
        totp_secret: str | None = None,
        phrase: str | None = None,
        clock: Callable[[], float] = time.time,
        draw: Callable[[int, int], list[int]] | None = None,
    ) -> None:
        self._store = store
        self._totp = totp_secret or None
        self._phrase = letters(phrase or "")
        if self._phrase and len(self._phrase) < MIN_PHRASE_LETTERS:
            raise ValueError(f"The secret phrase needs at least {MIN_PHRASE_LETTERS} letters.")
        if not (self._totp or self._phrase):
            raise ValueError("Unlock codes need a TOTP secret or a secret phrase.")
        self._clock = clock
        self._draw = draw or (lambda n, k: secrets.SystemRandom().sample(range(1, n + 1), k))

    def ask(self, purpose: str = "") -> str:
        """The question for the user, as the model asks it."""
        question = self.question(purpose)
        ways = []
        if question.authenticator:
            ways.append("the 6-digit code their authenticator app shows now")
        if positions := question.letters:
            minutes = max(1, round((question.expires - self._clock()) / 60))
            listed = ", ".join(map(str, positions[:-1])) + f" and {positions[-1]}"
            ways.append(
                f"letters {listed} of their secret phrase (counting letters only, no spaces "
                f"or accents; this question expires in {minutes} min)"
            )
        return "Ask the user for " + ", or ".join(ways) + ", then call again with `code`."

    def question(self, purpose: str = "") -> Question:
        """What to ask the user. With a phrase, the pending challenge is asked again until
        it is answered or expires: drawing anew on each ask would let someone re-roll until
        the positions fall on letters already seen in the chat history. ``purpose`` names the
        one thing the answer is for (a transfer's draft; "" what opens the home): another one
        drops the pending challenge, and MAX_DRAWS keeps that from being a re-roll."""
        state = self._load()
        self._blocked(state)
        now = self._clock()
        if (earlier := self._asked_for(state)) != purpose:
            state.pop("challenge", None)
            if earlier and not purpose.startswith(APP_PURPOSE):
                # The code just given for a transfer is spent too: asking for the door in the
                # same breath must not make it the door's answer.
                step = int(now // STEP_SECONDS)
                state["last_step"] = max(step, state.get("last_step", -1))
        state |= {"asked_for": purpose, "asked_until": now + PURPOSE_SECONDS}
        challenge = state.get("challenge")
        if self._phrase and (not challenge or now >= challenge["expires"]):
            challenge = None
            draws = [at for at in state.get("draws", []) if at > now - LOCKOUT_SECONDS]
            if len(draws) < MAX_DRAWS:
                challenge = {
                    "positions": sorted(self._draw(len(self._phrase), CHALLENGE_LETTERS)),
                    "expires": now + CHALLENGE_SECONDS,
                }
                state |= {"challenge": challenge, "draws": [*draws, now]}
        self._save(state)
        if not self._totp and not challenge:
            raise Blocked(
                "Too many questions asked: tell the user to try again in "
                f"{LOCKOUT_SECONDS // 60} min.",
                LOCKOUT_SECONDS,
            )
        if not self._phrase or not challenge:
            return Question(bool(self._totp))
        return Question(bool(self._totp), tuple(challenge["positions"]), challenge["expires"])

    def check(self, answer: str, purpose: str = "") -> None:
        """Return when the answer is right and unspent; otherwise raise, saying why. An answer
        to a question asked for something else is refused, and stays unspent."""
        state = self._load()
        self._blocked(state)
        if self._asked_for(state) != purpose:
            if not purpose.startswith(APP_PURPOSE):
                raise ToolError(
                    "The last question was for something else: call without `code` for a new "
                    "one, and ask the user again."
                )
            # The letters asked for something else; the authenticator's code needs none.
            state.pop("challenge", None)
        now = self._clock()
        challenge = state.pop("challenge", None)
        digits = "".join(ch for ch in answer if ch.isdigit())
        if self._totp and len(digits) == DIGITS and digits == "".join(answer.split()):
            step = int(now // STEP_SECONDS)
            for candidate in (step - 1, step, step + 1):
                if candidate > state.get("last_step", -1) and hmac.compare_digest(
                    digits, totp(self._totp, candidate)
                ):
                    self._save({"last_step": candidate})
                    return
        elif self._phrase:
            if not challenge or now >= challenge["expires"]:
                self._save(state)
                raise ToolError(
                    "No question is pending or it expired: call without `code` for a new one."
                )
            wanted = "".join(self._phrase[p - 1] for p in challenge["positions"])
            if hmac.compare_digest(letters(answer), wanted):
                self._save({k: v for k, v in state.items() if k == "last_step"})
                return
        state["wrong"] = state.get("wrong", 0) + 1
        if state["wrong"] >= MAX_WRONG_CODES:
            state.update(wrong=0, locked_until=now + LOCKOUT_SECONDS)
            self._save(state)
            raise Blocked(
                f"Wrong answer, {MAX_WRONG_CODES} in a row: opening is blocked for "
                f"{LOCKOUT_SECONDS // 60} min.",
                LOCKOUT_SECONDS,
            )
        self._save(state)
        raise ToolError(
            "Wrong, expired or already used answer: call without `code` for a new question, "
            "and ask the user again."
        )

    def _asked_for(self, state: dict[str, Any]) -> str:
        """What the last question was for, "" once it is old: a transfer left there must not
        refuse a code given for the door hours later."""
        return state.get("asked_for", "") if self._clock() < state.get("asked_until", 0) else ""

    def _blocked(self, state: dict[str, Any]) -> None:
        now = self._clock()
        if now < state.get("locked_until", 0):
            left = state["locked_until"] - now
            raise Blocked(
                f"Too many wrong answers: opening is blocked for {int(left // 60) + 1} more min.",
                left,
            )

    def _load(self) -> dict[str, Any]:
        return json.loads(self._store.read_text()) if self._store.exists() else {}

    def _save(self, state: dict[str, Any]) -> None:
        write_private(self._store, state)
