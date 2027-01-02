"""Payments set up step by step from the Lineup app (docs/hub-api.md §45.1), with the feature
off, as the Configure sheet does: whether the remote browser is there, the key that encrypts
the card, made here in one call, and the user's validation code, an authenticator secret kept
only once a first code proved the user's app holds it.

The same code opens the door and the car and backs a transfer, so this never touches one that
is set, whether in ``.env`` or from here: a stolen phone must not make itself a new one. It is
changed on the server (scripts/unlock_codes_setup.py). The first one is for a trusted device
only (``_first_code``), since whoever sets it holds every later proof. The secret leaves the
server once, in the answer that starts the setup, and waits for its first code in memory.
"""

from __future__ import annotations

import logging
import time
from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Any

from fastapi import APIRouter, Request, Response
from pydantic import SecretStr

from lineup_agent import feature_settings, hub_feature_settings
from lineup_agent.config import Settings
from lineup_agent.home_devices import unlock_codes
from lineup_agent.hub import ROUTE, AppDevice, HubError, invalid, read_json, respond
from lineup_agent.hub_features import BY_NAME, FeatureSwitches, restart_available
from lineup_agent.hub_passkeys import positions_refusal
from lineup_agent.hub_proof import CODE_LIMIT, _blocked, _refused
from lineup_agent.hub_store import Device, iso
from lineup_agent.payments import key_problem
from lineup_agent.qr import qr_matrix
from lineup_agent.tools.base import ToolError
from lineup_agent.tools.unlock_codes import APP_PURPOSE, Blocked, new_secret, otpauth_uri

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

NAME = "payments"
ISSUER = "Lineup"
# How long a secret shown waits for its first code.
ENROLL_SECONDS = 10 * 60


@dataclass(frozen=True, repr=False)
class _Enrollment:
    secret: str
    expires: float


def _waiting(request: Request) -> dict[str, _Enrollment]:
    """The secrets shown and not confirmed yet, one per device."""
    found: dict[str, _Enrollment] | None = getattr(request.app.state, "code_enrollments", None)
    if found is None:
        found = request.app.state.code_enrollments = {}
    now = time.time()
    for device in [d for d, entry in found.items() if entry.expires <= now]:
        del found[device]
    return found


def _key_set(env: Settings) -> bool:
    return key_problem(env.payments_key.get_secret_value() if env.payments_key else "") is None


def _code_set(env: Settings) -> bool:
    return bool(env.unlock_totp_secret or env.unlock_phrase)


def _setup(request: Request, held: FeatureSwitches) -> dict[str, Any]:
    config = feature_settings.config_of(NAME)
    assert config is not None
    env = held.env
    return {
        "available": config.available(),
        "browser_set": bool(env.browser_cdp_host and env.browser_public_url),
        "key_set": _key_set(env),
        "code_set": _code_set(env),
        "running": getattr(request.app.state, "payments", None) is not None
        and getattr(request.app.state, "unlock_codes", None) is not None,
        "restart_available": restart_available(request.app),
    }


def _ready(request: Request, device: str) -> FeatureSwitches:
    held = hub_feature_settings._held(request)
    config = feature_settings.config_of(NAME)
    assert config is not None
    if not config.available():
        raise hub_feature_settings._not_available(BY_NAME[NAME], config)
    hub_feature_settings._limited(hub_feature_settings.WRITES, device)
    return held


_UNTRUSTED = {
    "passkey_required": "A first validation code needs a passkey check on this browser.",
    "no_passkey": "This browser has no passkey: set up the validation code from the Apple app.",
    "untrusted_pairing": (
        "This device was paired with a code from a browser: it never sets up a validation code."
    ),
}


def _first_code(request: Request, held: FeatureSwitches, device: Device) -> None:
    """Only the first code is set up from here, and only by a trusted device: a native app
    paired with a trusted code, or a browser with a live passkey check."""
    if _code_set(held.env):
        raise HubError(
            409, "already_set", "A validation code is set up already: it is changed on the server."
        )
    refusal = positions_refusal(request, device)
    if refusal is not None:
        raise HubError(403, refusal.code, _UNTRUSTED.get(refusal.code, refusal.detail))


@router.get("/features/payments/setup")
async def read_setup(request: Request, _me: AppDevice) -> Response:
    return respond(request, {"setup": _setup(request, hub_feature_settings._held(request))})


@router.post("/features/payments/setup/key")
async def make_key(request: Request, me: AppDevice) -> Response:
    """Makes the card's key when none is set; a valid one is kept, from ``.env`` or from here."""
    held = _ready(request, me.id)
    if not _key_set(held.env):
        from cryptography.fernet import Fernet

        key = Fernet.generate_key().decode()
        hub_feature_settings.keep(request, held, NAME, {"payments_key": key}, me.id)
    return respond(request, {"setup": _setup(request, held)})


@router.post("/features/payments/setup/code")
async def show_code(request: Request, me: AppDevice) -> Response:
    """A new authenticator secret to scan or to open on this device, kept by nobody until
    ``PUT`` brings its first code. Asked again, it is another one."""
    held = _ready(request, me.id)
    _first_code(request, held, me)
    entry = _Enrollment(new_secret(), time.time() + ENROLL_SECONDS)
    _waiting(request)[me.id] = entry
    uri = otpauth_uri(entry.secret, held.env.assistant_name, ISSUER)
    enrollment = {
        "uri": uri,
        "secret": entry.secret,
        "qr": ["".join("1" if dark else "0" for dark in row) for row in qr_matrix(uri)],
        "expires_at": iso(datetime.fromtimestamp(entry.expires, UTC)),
    }
    return respond(request, {"enrollment": enrollment})


@router.put("/features/payments/setup/code")
async def confirm_code(request: Request, me: AppDevice) -> Response:
    """Keeps the secret once the user's app gave its code, which is spent by it: the tries
    count as any proof's do (tools/unlock_codes.py)."""
    held = _ready(request, me.id)
    body = await read_json(request)
    code = body.get("code")
    if not isinstance(code, str) or not code.strip() or len(code) > CODE_LIMIT:
        raise invalid("code", "code is what the user typed.")
    _first_code(request, held, me)
    entry = _waiting(request).get(me.id)
    if entry is None:
        raise HubError(409, "expired", "This code to scan expired: ask for a new one.")
    codes = unlock_codes(
        held.env.model_copy(update={"unlock_totp_secret": SecretStr(entry.secret)})
    )
    assert codes is not None
    try:
        codes.check(code, f"{APP_PURPOSE}setup:{me.id}")
    except Blocked as error:
        raise _blocked(error) from None
    except ToolError:
        raise _refused() from None
    hub_feature_settings.keep(request, held, NAME, {"unlock_totp_secret": entry.secret}, me.id)
    request.app.state.code_enrollments = {}
    log.warning("A first validation code was set up from the app by %s", me.id)
    return respond(request, {"setup": _setup(request, held)})
