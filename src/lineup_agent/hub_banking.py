"""The Bank accounts screen of the Lineup app (docs/hub-api.md §41, over banking.py): the
banks of a country searched by name, a consent started and followed until the bank sends
the browser back, each connection with its accounts and when its consent ends, renewed or
removed from here.

No answer holds a session or a full IBAN. An app that finds no ``banking`` in ``GET
/about``'s features shows no such screen; with the feature off every route answers 404.
"""

from __future__ import annotations

import logging
import re

from fastapi import APIRouter, Request, Response

from lineup_agent.banking import Banking, BankingError
from lineup_agent.hub import ROUTE, AppDevice, HubError, no_content, not_found, read_json, respond

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

_CONNECTION_ID = re.compile(r"\Abank_[0-9a-f]{8}\Z")
_FLOW_ID = re.compile(r"\Abf_[0-9a-f]{12}\Z")
_ALERT_ID = re.compile(r"\Aba_[0-9a-f]{8}\Z")
MAX_BANKS = 300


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


@router.delete("/banking/alerts/{alert_id}")
async def remove_alert(alert_id: str, request: Request, me: AppDevice) -> Response:
    """A standing alert removed from the app; they are set through the agent."""
    banking = _banking(request)
    if _ALERT_ID.fullmatch(alert_id) and banking.remove_alert(alert_id):
        log.info("Bank alert %s removed by %s", alert_id, me.id)
    return no_content()
