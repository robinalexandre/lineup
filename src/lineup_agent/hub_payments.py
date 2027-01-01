"""Paying on a merchant's site, in the Lineup app (docs/hub-api.md §45, over payments.py):
the card the user saves and deletes. The approval of one purchase is the chat's own card
(§20.5), where the security code is typed.

The card's number comes in once, over this route, and never goes out again: every answer
holds its name, last four digits and expiry only. An app that finds no ``payments`` in
``GET /about`` (an older server, or the feature off) shows none of it.
"""

from __future__ import annotations

import logging

from fastapi import APIRouter, Request, Response

from lineup_agent.hub import ROUTE, AppDevice, invalid, no_content, not_found, read_json, respond
from lineup_agent.payments import APPROVAL_SECONDS, CardError, Payments

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

_FIELDS = {"number", "exp_month", "exp_year", "holder", "label"}


def _payments(request: Request) -> Payments:
    found: Payments | None = getattr(request.app.state, "payments", None)
    if found is None:
        raise not_found("Payments are not turned on on this server.")
    return found


def _shown(payments: Payments) -> dict[str, object]:
    return {
        "card": payments.vault.public(),
        "approval_seconds": APPROVAL_SECONDS,
        # A card saved by an earlier version was deleted with the key kept beside it.
        "reenter": payments.vault.reenter,
    }


@router.get("/payments")
async def get_payments(request: Request, _me: AppDevice) -> Response:
    return respond(request, _shown(_payments(request)))


@router.put("/payments/card")
async def save_card(request: Request, me: AppDevice) -> Response:
    payments = _payments(request)
    body = await read_json(request)
    if unknown := set(body) - _FIELDS:
        raise invalid(sorted(unknown)[0], "The body holds the card's fields only.")
    try:
        payments.vault.save(
            body.get("number"),
            body.get("exp_month"),
            body.get("exp_year"),
            body.get("holder", ""),
            body.get("label", ""),
        )
    except CardError as exc:
        raise invalid(exc.field, str(exc)) from None
    log.info("Payments: card saved by %s", me.id)
    return respond(request, _shown(payments))


@router.delete("/payments/card")
async def delete_card(request: Request, me: AppDevice) -> Response:
    if not _payments(request).vault.delete():
        raise not_found("No card is saved.")
    log.info("Payments: card deleted by %s", me.id)
    return no_content()
