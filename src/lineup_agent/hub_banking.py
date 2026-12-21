"""The Bank accounts screen of the Lineup app (docs/hub-api.md §41, over banking.py): the
banks of a country searched by name, a consent started and followed until the bank sends
the browser back, each connection with its accounts and when its consent ends, renewed or
removed from here.

No answer holds a session or a full IBAN. An app that finds no ``banking`` in ``GET
/about``'s features shows no such screen; with the feature off every route answers 404.

The step-by-step setup (``/features/banking/setup``) works with the feature off, as the Configure
sheet does: the server makes the private key and the storage key, gives the certificate and
the redirect URL to register at Enable Banking, and checks the application ID the user
pastes before keeping it. The private key itself is never served.
"""

from __future__ import annotations

import logging
import re
from typing import Any

import httpx
from fastapi import APIRouter, Request, Response

from lineup_agent import feature_settings, hub_feature_settings
from lineup_agent.banking import (
    CALLBACK_PATH,
    Banking,
    BankingError,
    EnableBanking,
    ProviderError,
    _iso,
    certificate_of,
    new_private_key,
    read_private_key,
)
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    invalid,
    no_content,
    not_found,
    read_json,
    respond,
)
from lineup_agent.hub_features import FeatureSwitches, switches

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

_CONNECTION_ID = re.compile(r"\Abank_[0-9a-f]{8}\Z")
_FLOW_ID = re.compile(r"\Abf_[0-9a-f]{12}\Z")
_ALERT_ID = re.compile(r"\Aba_[0-9a-f]{8}\Z")
_ACCOUNT_ID = re.compile(r"\A[A-Za-z0-9._:-]{1,128}\Z")
MAX_BANKS = 300
MAX_DAYS = 90


def _banking(request: Request) -> Banking:
    found: Banking | None = getattr(request.app.state, "banking", None)
    if found is None:
        raise not_found("No bank connector on this server (BANKING_PROVIDER).")
    return found


def _error(exc: BankingError) -> HubError:
    return HubError(exc.status, exc.code, exc.detail)


@router.get("/banking")
async def read_banking(request: Request, _me: AppDevice) -> Response:
    banking = _banking(request)
    return respond(
        request,
        {
            "provider": banking.provider.name,
            "consent_days": banking.consent_days,
            "callback_url": banking.callback_url,
            "connections": banking.connections_json(),
            "alerts": [banking.alert_json(a) for a in banking.alerts()],
            "last_sync": banking.store.last_sync,
        },
    )


@router.get("/banking/banks")
async def list_banks(request: Request, _me: AppDevice, country: str = "", q: str = "") -> Response:
    banking = _banking(request)
    try:
        banks = await banking.banks(country, q[:100])
    except BankingError as exc:
        raise _error(exc) from None
    return respond(
        request,
        {
            "banks": [
                {
                    "name": b.name,
                    "country": b.country,
                    "logo": b.logo,
                    "psu_types": b.psu_types,
                    "max_consent_days": b.max_consent_days,
                    "beta": b.beta,
                }
                for b in banks[:MAX_BANKS]
            ]
        },
    )


@router.post("/banking/connections")
async def connect_bank(request: Request, me: AppDevice) -> Response:
    banking = _banking(request)
    body = await read_json(request)
    try:
        flow = await banking.start(
            str(body.get("bank") or ""),
            str(body.get("country") or ""),
            str(body.get("psu_type") or "") or None,
            renews=str(body["renews"]) if body.get("renews") else None,
            return_to=str(body["return_to"]) if body.get("return_to") else None,
        )
    except BankingError as exc:
        raise _error(exc) from None
    log.info("Bank consent %s started by %s", flow.id, me.id)
    return respond(request, {"flow": banking.flow_json(flow)}, 201)


@router.get("/banking/flows/{flow_id}")
async def read_flow(flow_id: str, request: Request, _me: AppDevice) -> Response:
    banking = _banking(request)
    flow = banking.flow(flow_id) if _FLOW_ID.fullmatch(flow_id) else None
    if flow is None:
        raise not_found("No such bank sign-in.")
    return respond(request, {"flow": banking.flow_json(flow)})


@router.delete("/banking/flows/{flow_id}")
async def cancel_flow(flow_id: str, request: Request, _me: AppDevice) -> Response:
    banking = _banking(request)
    if _FLOW_ID.fullmatch(flow_id):
        banking.cancel(flow_id)
    return no_content()


@router.post("/banking/connections/{connection_id}/refresh")
async def refresh_connection(connection_id: str, request: Request, _me: AppDevice) -> Response:
    banking = _banking(request)
    if not _CONNECTION_ID.fullmatch(connection_id):
        raise not_found("No such bank connection.")
    try:
        connection = await banking.refresh(connection_id)
    except BankingError as exc:
        raise _error(exc) from None
    return respond(request, {"connection": banking.connection_json(connection)})


@router.delete("/banking/connections/{connection_id}")
async def remove_connection(connection_id: str, request: Request, me: AppDevice) -> Response:
    banking = _banking(request)
    if _CONNECTION_ID.fullmatch(connection_id):
        await banking.remove(connection_id)
        log.info("Bank connection %s removed by %s", connection_id, me.id)
    return no_content()


@router.get("/banking/accounts/{account_id}/transactions")
async def read_transactions(
    account_id: str, request: Request, _me: AppDevice, days: int = 30
) -> Response:
    """One account's recent movements, read at the bank now; labels are shown as plain text."""
    banking = _banking(request)
    if not 1 <= days <= MAX_DAYS:
        raise invalid("days", f"days is 1 to {MAX_DAYS}.")
    if not _ACCOUNT_ID.fullmatch(account_id):
        raise not_found("No such bank account.")
    try:
        transactions = await banking.account_transactions(account_id, days)
    except BankingError as exc:
        raise _error(exc) from None
    return respond(
        request,
        {
            "account_id": account_id,
            "transactions": transactions,
            "read_at": _iso(banking.clock()),
        },
    )


@router.delete("/banking/alerts/{alert_id}")
async def remove_alert(alert_id: str, request: Request, me: AppDevice) -> Response:
    """A standing alert removed from the app; they are set through the agent."""
    banking = _banking(request)
    if _ALERT_ID.fullmatch(alert_id) and banking.remove_alert(alert_id):
        log.info("Bank alert %s removed by %s", alert_id, me.id)
    return no_content()


# --- The step-by-step setup ----------------------------------------------------------------

CONSOLE_URL = "https://enablebanking.com/cp/applications"
_APP_ID = re.compile(
    r"\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\Z"
)
_REJECTED = {
    "en": "Enable Banking does not know this application with this server's certificate: "
    "check the ID, and that the certificate uploaded is the one shown here.",
    "fr": "Enable Banking ne connaît pas cette application avec le certificat de ce serveur : "
    "vérifie l'identifiant, et que le certificat envoyé est bien celui affiché ici.",
    "es": "Enable Banking no conoce esta aplicación con el certificado de este servidor: "
    "revisa el ID y que el certificado subido sea el que se muestra aquí.",
    "zh": "Enable Banking 不认识使用此服务器证书的该应用："
    "请检查 ID，并确认上传的证书就是这里显示的证书。",
}


def _held(request: Request) -> FeatureSwitches:
    held = switches(request.app)
    if held is None:
        raise not_found("The hub is off on this server (HUB_ENABLED).")
    return held


def _config() -> feature_settings.Config:
    config = feature_settings.config_of("banking")
    assert config is not None
    return config


def _private_key(held: FeatureSwitches) -> str | None:
    key = held.env.enable_banking_private_key
    return read_private_key(key.get_secret_value()) if key is not None else None


def _setup(request: Request, held: FeatureSwitches) -> dict[str, Any]:
    env = held.env
    pem = _private_key(held)
    certificate = None
    if pem:
        try:
            certificate = certificate_of(pem)
        except (ValueError, TypeError):
            # A key pasted by hand that is no RSA key: the sheet is where it is replaced.
            certificate = None
    public = (env.public_url or "").rstrip("/")
    return {
        "provider": "enable_banking",
        "available": _config().available(),
        "console_url": CONSOLE_URL,
        "redirect_url": public + CALLBACK_PATH if public else None,
        "key_set": pem is not None,
        "certificate": certificate,
        "store_key_set": env.banking_store_key is not None,
        "app_id": env.enable_banking_app_id or None,
        "running": getattr(request.app.state, "banking", None) is not None,
    }


async def _keep(request: Request, held: FeatureSwitches, values: dict[str, Any], by: str) -> None:
    if not values:
        return
    try:
        changes = await feature_settings.check(_config(), held.env, values, [])
    except feature_settings.SettingError as exc:
        raise hub_feature_settings._invalid(exc) from None
    hub_feature_settings.keep(request, held, "banking", changes, by)


def _available(held: FeatureSwitches) -> None:
    config = _config()
    if not config.available():
        from lineup_agent.hub_features import BY_NAME

        raise hub_feature_settings._not_available(BY_NAME["banking"], config)


@router.get("/features/banking/setup")
async def read_setup(request: Request, _me: AppDevice) -> Response:
    return respond(request, {"setup": _setup(request, _held(request))})


@router.post("/features/banking/setup/keys")
async def make_keys(request: Request, me: AppDevice) -> Response:
    """Makes what is missing of the private key and the storage key, and names the
    provider; a key already set (in ``.env`` or from the sheet) is kept as it is."""
    held = _held(request)
    _available(held)
    hub_feature_settings._limited(hub_feature_settings.WRITES, me.id)
    from cryptography.fernet import Fernet

    env = held.env
    values: dict[str, Any] = {}
    if env.enable_banking_private_key is None:
        # One line, as a secret of the sheet is kept; read_private_key restores the breaks.
        values["ENABLE_BANKING_PRIVATE_KEY"] = new_private_key().strip().replace("\n", "\\n")
    if env.banking_store_key is None:
        values["BANKING_STORE_KEY"] = Fernet.generate_key().decode()
    if not env.banking_provider:
        values["BANKING_PROVIDER"] = "enable_banking"
    await _keep(request, held, values, me.id)
    if values:
        log.info("Bank setup keys made by %s: %s", me.id, ", ".join(sorted(values)))
    return respond(request, {"setup": _setup(request, held)})


def _http(request: Request) -> httpx.AsyncClient:
    found: httpx.AsyncClient | None = getattr(request.app.state, "banking_setup_http", None)
    return found or request.app.state.http


@router.put("/features/banking/setup")
async def check_application(request: Request, me: AppDevice) -> Response:
    """Asks Enable Banking for the application the pasted ID names, signed with this
    server's key, and keeps the ID only when it answers: ``{setup, application}``, where
    ``application`` says whether it is active and whether its redirect URLs hold ours."""
    held = _held(request)
    _available(held)
    hub_feature_settings._limited(hub_feature_settings.TESTS, me.id)
    body = await read_json(request)
    app_id = str(body.get("app_id") or "").strip().lower()
    if not _APP_ID.fullmatch(app_id):
        raise invalid("app_id", "An application ID is a UUID, as Enable Banking shows it.")
    pem = _private_key(held)
    if pem is None:
        raise HubError(
            409, "no_key", "Make this server's keys first (POST /features/banking/setup/keys)."
        )
    try:
        provider = EnableBanking(_http(request), app_id, pem, held.env.enable_banking_url)
    except (ValueError, TypeError):
        raise HubError(409, "bad_key", "The private key set is not a PEM RSA key.") from None
    try:
        found = await provider.application()
    except ProviderError as exc:
        if 400 <= exc.status < 500:
            raise HubError(422, "app_rejected", _REJECTED["en"], words=_REJECTED) from None
        raise HubError(502, "upstream", str(exc)) from None
    values: dict[str, Any] = {}
    if held.env.enable_banking_app_id != app_id:
        values["ENABLE_BANKING_APP_ID"] = app_id
    if not held.env.banking_provider:
        values["BANKING_PROVIDER"] = "enable_banking"
    await _keep(request, held, values, me.id)
    setup = _setup(request, held)
    redirects = [str(u).rstrip("/") for u in found.get("redirect_urls") or []]
    application = {
        "name": str(found.get("name") or "") or None,
        "environment": str(found.get("environment") or "").lower() or None,
        "active": bool(found.get("active")),
        "redirect_ok": setup["redirect_url"] is not None and setup["redirect_url"] in redirects,
    }
    log.info(
        "Bank application checked by %s: %s, %s",
        me.id,
        application["environment"],
        "active" if application["active"] else "not active yet",
    )
    return respond(request, {"setup": setup, "application": application})
