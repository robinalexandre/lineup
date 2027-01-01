"""The user's proof, given on the card of the action itself (docs/hub-api.md §2.12, §20.5).

What opens the home or asks a bank for a transfer runs only once the user proved it is them.
In the other chats the assistant asks for a code and the user types it there. The Lineup apps
show a card instead (``base.park_for_proof``) and send the proof with its approval, so
neither the model nor the history ever holds it. A proof is one of:

- **a code**: their authenticator's, or letters of their secret phrase, with the rules and
  the lockout of every chat (tools/unlock_codes.py). The question is asked for one card, and
  its answer counts for that card only;
- **a signature** by a key the device keeps in its Secure Enclave and that only Face ID or
  Touch ID unlocks. The server holds the public half and checks it over a challenge of its
  own, used once, and the exact card: an app that only says "Face ID passed" proves nothing.

Enrolling a key takes a right code, so an unlocked phone in someone else's hands can't enroll
itself, and is only for a native app paired with a trusted code. Unpairing deletes it.
Challenges live in memory: a restart only asks again.
"""

from __future__ import annotations

import base64
import binascii
import logging
from collections.abc import Awaitable
from contextlib import suppress
from datetime import UTC, datetime
from typing import Any

from fastapi import APIRouter, Request, Response

from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    hub_store,
    invalid,
    no_content,
    not_found,
    read_json,
    respond,
)
from lineup_agent.hub_passkeys import ceremonies
from lineup_agent.hub_store import Device, iso
from lineup_agent.tools.base import ToolError, payment_cards, proof_cards
from lineup_agent.tools.unlock_codes import APP_PURPOSE, Blocked, UnlockCodes

try:
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import ec
except ImportError:  # the "hub" extra is not installed: codes only
    ec = None  # type: ignore[assignment]

log = logging.getLogger(__name__)

# What an app that draws proof cards sends with its message (``"cards": ["proof"]``).
PROOF_CARD = "proof"
# What an app that also draws a payment's approval card adds (``"payment"``, hub_payments.py).
PAYMENT_CARD = "payment"
CODE_LIMIT = 64
SIGNATURE_LIMIT = 200
# An uncompressed P-256 point, as SecKeyCopyExternalRepresentation gives it.
PUBLIC_KEY_BYTES = 65
CARD_VERSION = "lineup-proof-v1"
ENROLL_VERSION = "lineup-proof-enroll-v1"

router = APIRouter(prefix=ROUTE, include_in_schema=False)


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


def unb64url(text: Any, field: str, limit: int) -> bytes:
    if isinstance(text, str) and 0 < len(text) <= limit:
        with suppress(binascii.Error, ValueError):
            return base64.b64decode(text + "=" * (-len(text) % 4), altchars=b"-_", validate=True)
    raise invalid(field, f"{field} is base64url, without padding.")


def card_message(challenge: str, device_id: str, thread: str, number: int, rev: str) -> str:
    """What a device signs to approve one card."""
    return "\n".join([CARD_VERSION, challenge, device_id, thread, str(number), rev])


def enroll_message(challenge: str, device_id: str) -> str:
    """What a device signs to show it holds the key it enrolls."""
    return "\n".join([ENROLL_VERSION, challenge, device_id])


def draws_cards(body: dict[str, Any]) -> frozenset[str]:
    """The cards the app that sent this body draws (its ``cards``), of those known here:
    empty when it draws no proof card."""
    cards = body.get("cards", [])
    if not isinstance(cards, list) or any(not isinstance(c, str) or len(c) > 40 for c in cards):
        raise invalid("cards", "cards names the cards this app can show.")
    return frozenset(cards) & {PROOF_CARD, PAYMENT_CARD}


async def with_cards[T](on: bool | frozenset[str], work: Awaitable[T]) -> T:
    """Runs a turn whose app draws proof cards, or not (``ToolContext.proof_cards``), and a
    payment's approval card (``ToolContext.payment_cards``)."""
    drawn = frozenset({PROOF_CARD}) if on is True else (on or frozenset())
    token = proof_cards.set(PROOF_CARD in drawn)
    paying = payment_cards.set(PAYMENT_CARD in drawn)
    try:
        return await work
    finally:
        payment_cards.reset(paying)
        proof_cards.reset(token)


# --- Codes -----------------------------------------------------------------------------------


def _codes(request: Request) -> UnlockCodes:
    codes = getattr(request.app.state, "unlock_codes", None)
    if codes is None:
        raise not_found("No unlock code is set up on this server.")
    return codes


def _blocked(error: Blocked) -> HubError:
    return HubError(
        429,
        "proof_blocked",
        "Too many wrong answers: try again later.",
        headers={"Retry-After": str(int(error.seconds) + 1)},
    )


def _refused() -> HubError:
    return HubError(403, "proof_refused", "This proof is wrong, expired or already used.")


def question(request: Request, purpose: str) -> dict[str, Any]:
    """The question asked for ``purpose``, as the apps show it."""
    try:
        asked = _codes(request).question(purpose)
    except Blocked as error:
        raise _blocked(error) from None
    expires = iso(datetime.fromtimestamp(asked.expires, UTC)) if asked.letters else None
    return {
        "authenticator": asked.authenticator,
        "letters": list(asked.letters),
        "expires_at": expires,
    }


def _check_code(request: Request, code: Any, purpose: str) -> None:
    if not isinstance(code, str) or not code.strip() or len(code) > CODE_LIMIT:
        raise invalid("code", "code is what the user typed.")
    try:
        _codes(request).check(code, purpose)
    except Blocked as error:
        raise _blocked(error) from None
    except ToolError:
        raise _refused() from None


# --- Signatures ------------------------------------------------------------------------------


def _signed(public_key: bytes, signature: bytes, message: str) -> bool:
    try:
        key = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), public_key)
        key.verify(signature, message.encode(), ec.ECDSA(hashes.SHA256()))
    except (InvalidSignature, ValueError):
        return False
    return True


def _challenge(request: Request, me: Device, purpose: str) -> dict[str, str]:
    issued = ceremonies(request).issue(me.id, purpose, "", "")
    return {
        "challenge": b64url(issued.challenge),
        "expires_at": iso(datetime.fromtimestamp(issued.expires, UTC)),
    }


def _taken(request: Request, me: Device, purpose: str) -> str:
    challenge = ceremonies(request).take(me.id, purpose)
    if challenge is None:
        raise _refused()
    return b64url(challenge.challenge)


def _may_enroll(me: Device) -> bool:
    return ec is not None and me.client == "native" and me.trusted


def _enrollable(me: Device) -> None:
    if not _may_enroll(me):
        raise HubError(403, "forbidden", "Face ID and Touch ID are for a trusted Apple app only.")


# --- One card (hub_chat.py) --------------------------------------------------------------------


def _card_purpose(thread: str, number: int, rev: str) -> str:
    return f"{APP_PURPOSE}card:{thread}:{number}:{rev}"


def card_options(
    request: Request, me: Device, way: Any, thread: str, number: int, rev: str
) -> dict[str, Any]:
    """What to ask the user for this card: a code, or a signature by this device's key."""
    purpose = _card_purpose(thread, number, rev)
    if way == "code":
        return {"question": question(request, purpose)}
    if way != "device":
        raise invalid("way", "way is code or device.")
    if not _may_enroll(me) or hub_store(request).proof_key(me.id) is None:
        raise HubError(409, "no_proof_key", "Face ID or Touch ID is not turned on for this device.")
    return {"device": _challenge(request, me, purpose)}


def check_card(
    request: Request, me: Device, proof: dict[str, str], thread: str, number: int, rev: str
) -> None:
    """Returns when ``proof`` was given for this very card; raises otherwise."""
    purpose = _card_purpose(thread, number, rev)
    if "code" in proof:
        _check_code(request, proof["code"], purpose)
        return
    signature = unb64url(proof["signature"], "signature", SIGNATURE_LIMIT)
    message = card_message(_taken(request, me, purpose), me.id, thread, number, rev)
    store = hub_store(request)
    key = store.proof_key(me.id) if _may_enroll(me) else None
    if key is None or not _signed(key[0], signature, message):
        log.warning("Hub proof: a signature of %s was refused", me.id)
        raise _refused()
    store.used_proof_key(me.id)


# --- Routes (API §2.12) ------------------------------------------------------------------------


@router.get("/proof")
async def get_proof(request: Request, me: AppDevice) -> Response:
    _codes(request)
    key = hub_store(request).proof_key(me.id)
    content = {
        "device": {
            "available": _may_enroll(me),
            "enrolled": key is not None,
            "created_at": key[1] if key else None,
            "last_used_at": key[2] if key else None,
        }
    }
    return respond(request, content)


@router.post("/proof/device/options")
async def enroll_options(request: Request, me: AppDevice) -> Response:
    _enrollable(me)
    purpose = f"{APP_PURPOSE}enroll:{me.id}"
    return respond(
        request,
        {"question": question(request, purpose), "device": _challenge(request, me, purpose)},
    )


@router.put("/proof/device")
async def enroll(request: Request, me: AppDevice) -> Response:
    """The device's key, from a right code and a signature that shows it holds the key."""
    _enrollable(me)
    body = await read_json(request)
    purpose = f"{APP_PURPOSE}enroll:{me.id}"
    public_key = unb64url(body.get("public_key"), "public_key", 100)
    signature = unb64url(body.get("signature"), "signature", SIGNATURE_LIMIT)
    if len(public_key) != PUBLIC_KEY_BYTES:
        raise invalid("public_key", "public_key is an uncompressed P-256 point.")
    if not _signed(public_key, signature, enroll_message(_taken(request, me, purpose), me.id)):
        raise _refused()
    _check_code(request, body.get("code"), purpose)
    if not hub_store(request).set_proof_key(me.id, public_key):
        raise _refused()
    log.info("Hub proof: %s enrolled its key", me.id)
    return await get_proof(request, me)


@router.delete("/proof/device")
async def forget(request: Request, me: AppDevice) -> Response:
    hub_store(request).delete_proof_key(me.id)
    log.info("Hub proof: %s deleted its key", me.id)
    return no_content()
