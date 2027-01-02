"""Paying on a merchant's site with a card the user saved (docs/payments.md).

Off by default (``PAYMENTS_ENABLED``). The user types the card in the Lineup app, never in a
chat; it is kept encrypted in ``DATA_DIR/payment-card.json`` and the model never sees its
number: the code alone types it in the merchant's form (tools/payments.py), once the user
approved that very purchase on its card in the app, where they type the security code. That
code is held in memory for the one run it approves, never written anywhere.

What lives here: the card's vault, the security codes waiting for their run, the amounts read
on a checkout page, the digest an approval is bound to, and what keeps a card number out of
every text a tool hands to the model.
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import re
import secrets
import time
from collections import Counter
from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, datetime
from decimal import Decimal, InvalidOperation
from pathlib import Path
from typing import Any

log = logging.getLogger(__name__)

CARD_FILE = "payment-card.json"
# The key file earlier versions made beside the card when PAYMENTS_KEY was unset. No version
# makes one any more: a card sealed with it is deleted at the start (drop_local_key).
KEY_FILE = "payment-card.key"
# Left when such a card was deleted, until a card is saved again: the app asks to type it again.
REENTER_FILE = "payment-card.reenter"
# How long the approval card waits for the user, and how long a security code typed on it
# waits for the run it approved.
APPROVAL_SECONDS = 300
CODE_SECONDS = 120
# How long a code that was typed in a shop's form stays hidden from what the model reads, in
# case the shop's next pages repeat it. Memory only, like the code itself.
CODE_HIDDEN_SECONDS = 900
DIGEST_VERSION = "lineup-payment-v1"
# The approval card's kind (``Proposal.proof["kind"]``).
KIND = "payment"
LABEL_LIMIT = 40
HOLDER_LIMIT = 80

_CVC = re.compile(r"\A\d{3,4}\Z")
_AMOUNT = re.compile(r"\A\d{1,7}(?:\.\d{1,2})?\Z")
_SEPARATORS = " \u00a0\u202f-"
# A run of 12 to 19 digits, grouped or not: what a card number looks like in a text.
_PAN_LIKE = re.compile(rf"(?<!\d)\d(?:[{_SEPARATORS}]?\d){{11,18}}(?!\d)")
MASKED = "[card number hidden]"
MASKED_CODE = "[hidden]"


class CardError(ValueError):
    """What is wrong with a card as typed: ``field`` names it for the app's form."""

    def __init__(self, field: str, message: str) -> None:
        super().__init__(message)
        self.field = field


def luhn(digits: str) -> bool:
    total = 0
    for index, char in enumerate(reversed(digits)):
        value = int(char)
        if index % 2:
            value = value * 2 - 9 if value > 4 else value * 2
        total += value
    return total % 10 == 0


@dataclass(frozen=True, repr=False)
class Card:
    """The card in clear, for the one run that types it. Never logged, never returned."""

    number: str
    month: int
    year: int
    holder: str

    def __repr__(self) -> str:
        return "Card(•••)"


class CardVault:
    """One card, encrypted at rest (Fernet), in a file of mode 600 written through a
    temporary one. The key is ``PAYMENTS_KEY`` and nothing else, from ``.env`` or made by the
    app's setup (hub_payments_setup.py), which keeps it in ``server-secrets.json``. Neither
    the card nor that file is in the hub's backup. Without a key there is no vault."""

    def __init__(self, folder: Path, key: str, clock: Callable[[], float] = time.time) -> None:
        if problem := key_problem(key):
            raise ValueError(problem)
        self._path = folder / CARD_FILE
        self._old_key_path = folder / KEY_FILE
        self._reenter_path = folder / REENTER_FILE
        self._key = key.strip()
        self._clock = clock
        # The security codes typed lately, and until when each is hidden from tool results.
        self._codes: dict[str, float] = {}

    def _fernet(self) -> Any:
        from cryptography.fernet import Fernet

        return Fernet(self._key.encode())

    @property
    def reenter(self) -> bool:
        """A card saved by an earlier version was deleted with its local key, and none was
        saved since."""
        return self._reenter_path.exists() and self._stored() is None

    def _stored(self) -> dict[str, Any] | None:
        try:
            found = json.loads(self._path.read_text())
        except (OSError, ValueError):
            return None
        return found if isinstance(found, dict) and found.get("sealed") else None

    def save(self, number: Any, month: Any, year: Any, holder: Any = "", label: Any = "") -> dict:
        """Checks the card as typed and keeps it; raises CardError naming the field."""
        digits = re.sub(rf"[{_SEPARATORS}]", "", number) if isinstance(number, str) else ""
        if not digits.isdigit() or not 12 <= len(digits) <= 19 or not luhn(digits):
            raise CardError("number", "This is not a valid card number.")
        if isinstance(month, bool) or not isinstance(month, int) or not 1 <= month <= 12:
            raise CardError("exp_month", "exp_month is the month, 1 to 12.")
        if isinstance(year, bool) or not isinstance(year, int):
            raise CardError("exp_year", "exp_year is the year, as 2030 or 30.")
        year = year + 2000 if 0 <= year < 100 else year
        now = datetime.fromtimestamp(self._clock(), UTC)
        if not (now.year, now.month) <= (year, month) <= (now.year + 25, 12):
            raise CardError("exp_year", "This card has expired, or its date is wrong.")
        if not isinstance(holder, str) or len(holder) > HOLDER_LIMIT or "\n" in holder:
            raise CardError("holder", "holder is the name on the card.")
        if not isinstance(label, str) or len(label) > LABEL_LIMIT or "\n" in label:
            raise CardError("label", f"label is a short name, {LABEL_LIMIT} characters at most.")
        secret = json.dumps({"number": digits, "month": month, "year": year, "holder": holder})
        previous = self._stored()
        kept = {
            "id": secrets.token_hex(6),
            "version": int((previous or {}).get("version", 0)) + 1,
            "label": label.strip(),
            "last4": digits[-4:],
            "expires": f"{month:02d}/{year % 100:02d}",
            "added_at": now.strftime("%Y-%m-%dT%H:%M:%SZ"),
            "sealed": self._fernet().encrypt(secret.encode()).decode(),
        }
        _write(self._path, json.dumps(kept).encode())
        self._reenter_path.unlink(missing_ok=True)
        log.info("Payments: a card ending in %s was saved", kept["last4"])
        return self.public() or {}

    def public(self) -> dict[str, Any] | None:
        """What may be shown of the card: its name, last four digits and expiry."""
        stored = self._stored()
        if stored is None:
            return None
        return {
            k: stored.get(k) for k in ("id", "version", "label", "last4", "expires", "added_at")
        }

    def card(self) -> Card | None:
        stored = self._stored()
        if stored is None:
            return None
        try:
            clear = json.loads(self._fernet().decrypt(stored["sealed"].encode()))
        except Exception:  # noqa: BLE001 - a wrong or missing key: no card to pay with
            log.warning("Payments: the saved card can't be read with this key")
            return None
        return Card(clear["number"], int(clear["month"]), int(clear["year"]), clear["holder"])

    def delete(self) -> bool:
        had = self._path.exists()
        for path in (self._path, self._old_key_path, self._reenter_path):
            path.unlink(missing_ok=True)
        if had:
            log.info("Payments: the saved card was deleted")
        return had

    def name(self) -> str:
        """The card as the approval names it: "Travel •••• 4242"."""
        shown = self.public() or {}
        return f"{shown.get('label') or ''} •••• {shown.get('last4') or ''}".strip()

    # --- Kept out of what the model reads ------------------------------------------------

    def hide_code(self, code: str) -> None:
        """Hides a security code from every tool result for the next minutes."""
        self._codes[code] = self._clock() + CODE_HIDDEN_SECONDS

    def scrub(self, text: str) -> str:
        """``text`` without the saved card's number (however a page groups its digits) and
        without a security code typed in a shop's form in the last minutes."""
        now = self._clock()
        self._codes = {code: until for code, until in self._codes.items() if until > now}
        for code in self._codes:
            text = re.sub(rf"(?<!\d){code}(?!\d)", MASKED_CODE, text)
        last4 = (self.public() or {}).get("last4")
        if not last4:
            return text

        def hidden(match: re.Match[str]) -> str:
            digits = re.sub(r"\D", "", match.group())
            return MASKED if digits.endswith(last4) and luhn(digits) else match.group()

        return _PAN_LIKE.sub(hidden, text)


def _write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(f".{path.name}.{secrets.token_hex(4)}")
    handle = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        with os.fdopen(handle, "wb") as out:
            out.write(data)
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def checked_code(value: Any) -> str:
    """The security code as typed on the approval card: three or four digits."""
    if not isinstance(value, str) or not _CVC.fullmatch(value):
        raise ValueError("The security code is the three or four digits on the card.")
    return value


class Approvals:
    """The security codes typed on approval cards, each waiting for the one run it approved:
    given once by the app's tap, taken once by that run, dropped after two minutes. Memory
    only: nothing of it is ever written."""

    def __init__(self, clock: Callable[[], float] = time.monotonic) -> None:
        self._clock = clock
        self._held: dict[int, tuple[Any, str, float]] = {}

    def give(self, proposal: Any, code: str) -> None:
        self._sweep()
        self._held[id(proposal)] = (proposal, code, self._clock() + CODE_SECONDS)

    def take(self, proposal: Any) -> str | None:
        self._sweep()
        held = self._held.pop(id(proposal), None)
        return held[1] if held is not None and held[0] is proposal else None

    def _sweep(self) -> None:
        now = self._clock()
        self._held = {k: v for k, v in self._held.items() if v[2] > now}


class Payments:
    """What the tool and the app's routes share: the vault and the codes waiting."""

    def __init__(self, folder: Path, key: str) -> None:
        self.vault = CardVault(folder, key)
        self.approvals = Approvals()


def key_problem(key: str | None) -> str | None:
    """Why ``PAYMENTS_KEY`` can't seal a card, in words for the server's log; None when it can."""
    if not key or not key.strip():
        return "PAYMENTS_KEY is not set"
    try:
        from cryptography.fernet import Fernet

        Fernet(key.strip().encode())
    except ImportError:
        return "the cryptography package is not installed"
    except (ValueError, TypeError):
        return "PAYMENTS_KEY is not a Fernet key"
    return None


def _opens(folder: Path, key: str | None) -> bool:
    if key is None or key_problem(key) is not None:
        return False
    return CardVault(folder, key.strip()).card() is not None


def drop_local_key(folder: Path, key: str | None = None) -> bool:
    """Deletes the key file an earlier version kept beside the card, and the card it sealed:
    a copy of the folder gave both. Leaves a mark so that the app asks for the card again.
    A card that ``key``, the settings' own, opens was sealed again since and is kept.
    True when there was a key file."""
    old_key = folder / KEY_FILE
    if not old_key.exists():
        return False
    card = folder / CARD_FILE
    had_card = card.exists() and not _opens(folder, key)
    if had_card:
        card.unlink(missing_ok=True)
        _write(folder / REENTER_FILE, b"")
    old_key.unlink(missing_ok=True)
    log.warning(
        "Payments: the key file kept beside the saved card was deleted%s. The card is now "
        "sealed with PAYMENTS_KEY only: save it again in the app.",
        ", with the card it sealed" if had_card else "",
    )
    return True


# --- Amounts on a checkout page ------------------------------------------------------------

_SYMBOLS = {
    "€": ("EUR",),
    "£": ("GBP",),
    "$": ("USD", "CAD", "AUD", "NZD", "SGD", "HKD", "MXN"),
    "¥": ("JPY", "CNY"),
    "₹": ("INR",),
    "₩": ("KRW",),
    "₺": ("TRY",),
    "₪": ("ILS",),
    "zł": ("PLN",),
    "kr": ("SEK", "NOK", "DKK"),
    "Fr.": ("CHF",),
}
_CODES = (
    "EUR USD GBP CHF CAD AUD NZD JPY CNY SEK NOK DKK PLN CZK HUF RON BGN TRY ILS INR KRW SGD "
    "HKD MXN BRL ZAR AED SAR MAD TND THB"
).split()
_MARK = "|".join(
    [*(re.escape(s) for s in _SYMBOLS if not s.isalpha()), *(rf"\b{c}\b" for c in _CODES)]
    + [r"\bzł", r"\bkr\b"]
)
_NUMBER = r"\d{1,3}(?:[ \u00a0\u202f.,']\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?"
_PRICE = re.compile(
    rf"(?P<before>{_MARK})[ \u00a0]?(?P<n1>{_NUMBER})(?!\d)|"
    rf"(?<![\d.,])(?P<n2>{_NUMBER})[ \u00a0\u202f]?(?P<after>{_MARK})"
)


def _value(number: str) -> str | None:
    bare = re.sub(r"[ \u00a0\u202f']", "", number)
    decimals = ""
    if (cut := re.search(r"[.,](\d{1,2})\Z", bare)) is not None:
        bare, decimals = bare[: cut.start()], cut.group(1)
    try:
        value = Decimal(f"{re.sub(r'[.,]', '', bare)}.{decimals or '0'}")
    except InvalidOperation:
        return None
    return f"{value:.2f}"


def amounts_in(text: str) -> list[tuple[str, str]]:
    """Every amount written with a currency symbol or code in a page's visible text, as
    (value with two decimals, the mark as written)."""
    found = []
    for match in _PRICE.finditer(text):
        value = _value(match.group("n1") or match.group("n2"))
        if value is not None:
            found.append((value, match.group("before") or match.group("after")))
    return found


def in_currency(mark: str, currency: str) -> bool:
    """Whether an amount marked so on a page may be one in ``currency``."""
    return mark == currency or currency in _SYMBOLS.get(mark, ())


def checked_amount(value: Any) -> str:
    text = str(value if value is not None else "").strip()
    if not _AMOUNT.fullmatch(text) or Decimal(text) <= 0:
        raise ValueError('amount is the total as the page shows it, like "49.90".')
    return f"{Decimal(text):.2f}"


def checked_currency(value: Any) -> str:
    text = str(value or "").strip().upper()
    if text not in _CODES:
        raise ValueError('currency is the total\'s three-letter code, like "EUR".')
    return text


@dataclass(frozen=True)
class Checkout:
    """A checkout page as the code read it: what an approval is bound to."""

    url: str
    amounts: tuple[tuple[str, str], ...]
    # Each card field and the origin of the document it sits in (the page or a frame).
    fields: tuple[tuple[str, str], ...]
    submit: tuple[str, str]  # the button's number in the snapshot, and its text

    def digest(self, amount: str, currency: str, card: dict[str, Any]) -> str:
        bound = {
            "v": DIGEST_VERSION,
            "url": self.url.split("#")[0],
            "amounts": sorted(Counter(self.amounts).items()),
            "fields": sorted(self.fields),
            "submit": self.submit,
            "amount": amount,
            "currency": currency,
            "card": [card.get("id"), card.get("version")],
        }
        return hashlib.sha256(json.dumps(bound, sort_keys=True).encode()).hexdigest()

    def highest(self, currency: str) -> str:
        """The highest amount the page shows in that currency."""
        shown = [Decimal(v) for v, mark in self.amounts if in_currency(mark, currency)]
        return f"{max(shown):.2f}" if shown else ""
