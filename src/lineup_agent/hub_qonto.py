"""The Qonto screen of the Lineup app (docs/hub-api.md §42): each Qonto organisation the
server reaches through its MCP connector (tools/qonto.py, docs/qonto.md), with its bank
accounts, its unpaid client invoices and its drafts. Read-only: list_bank_accounts and
list_client_invoices, nothing else.

Organisations are read side by side; one that fails says so in its ``error`` and the
others still answer. The answer is kept a minute, so a screen refreshed often does not
ask Qonto each time. No answer holds a full IBAN or a token; client names and labels are
others' text, served as plain strings. Without a Qonto connector ``qonto`` is not in
``GET /about`` and the route answers 404.
"""

from __future__ import annotations

import asyncio
import logging
import math
import time
from collections.abc import Callable
from datetime import UTC, date, datetime
from typing import Any

from fastapi import APIRouter, Request, Response

from lineup_agent.hub import ROUTE, AppDevice, not_found, respond
from lineup_agent.tools.connectors import Connector
from lineup_agent.tools.qonto import Qonto, _find

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

CACHE_SECONDS = 60
READ_TIMEOUT = 30
MAX_INVOICES = 100
_TEXT = 200


def _text(value: Any) -> str | None:
    return str(value)[:_TEXT] if isinstance(value, str | int) and str(value) else None


def _number(value: Any) -> float | None:
    if isinstance(value, dict):
        value = value.get("value")
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number if math.isfinite(number) else None


def _day(value: Any) -> str | None:
    try:
        return date.fromisoformat(str(value)[:10]).isoformat()
    except ValueError:
        return None


def _currency(*values: Any) -> str:
    for value in values:
        if isinstance(value, dict):
            value = value.get("currency")
        if isinstance(value, str) and len(value.strip()) == 3 and value.strip().isalpha():
            return value.strip().upper()
    return "EUR"


def account_json(account: dict[str, Any]) -> dict[str, Any]:
    iban = "".join(str(account.get("iban") or "").split())
    balance = account.get("balance")
    if balance is None and account.get("balance_cents") is not None:
        cents = _number(account["balance_cents"])
        balance = cents / 100 if cents is not None else None
    return {
        "id": str(account.get("id")),
        "name": _text(account.get("name")) or "",
        "iban_tail": iban[-4:] if len(iban) >= 4 else None,
        "balance": _number(balance),
        "currency": _currency(account.get("currency"), balance),
    }


def invoice_json(invoice: dict[str, Any], today: date) -> dict[str, Any]:
    status = str(invoice.get("status") or "")
    total = invoice.get("total_amount")
    due = _day(invoice.get("due_date"))
    client = invoice.get("client")
    return {
        "id": str(invoice.get("id")),
        "number": _text(invoice.get("number")),
        "client": _text(client.get("name")) if isinstance(client, dict) else None,
        "amount": _number(total),
        "currency": _currency(total, invoice.get("currency")),
        "status": status,
        "issued_on": _day(invoice.get("issue_date")),
        "due_on": due,
        "overdue": status == "unpaid" and due is not None and due < today.isoformat(),
    }


def _error(exc: BaseException) -> str:
    """Short and safe: never the server's own text, which could hold anything."""
    if isinstance(exc, TimeoutError):
        return "Qonto did not answer in time."
    text = str(exc).lower()
    if "401" in text or "403" in text or "oauth" in text or "unauthor" in text:
        return "Qonto refused the sign-in: connect this organisation again."
    return "Qonto could not be read just now."


class QontoBoard:
    """What the screen shows of every Qonto organisation, kept a minute."""

    def __init__(
        self, connectors: list[Connector], clock: Callable[[], float] = time.monotonic
    ) -> None:
        self.organisations = [Qonto(c) for c in connectors]
        self._clock = clock
        self._kept: tuple[float, dict[str, Any]] | None = None
        self._lock = asyncio.Lock()

    async def _organisation(self, q: Qonto, today: date) -> dict[str, Any]:
        out: dict[str, Any] = {
            "name": q.name,
            "label": q.label,
            "error": None,
            "accounts": [],
            "unpaid_invoices": [],
            "draft_invoices": [],
        }
        try:
            accounts, invoices = await asyncio.wait_for(
                asyncio.gather(
                    q.call_json("list_bank_accounts", {}),
                    q.call_json(
                        "list_client_invoices",
                        {
                            "filter_status": ["unpaid", "draft"],
                            "per_page": MAX_INVOICES,
                            "sort_by": "due_date:asc",
                        },
                    ),
                ),
                READ_TIMEOUT,
            )
        except Exception as exc:
            log.warning("Qonto %s could not be read: %s", q.name, type(exc).__name__)
            out["error"] = _error(exc)
            return out
        out["accounts"] = [
            account_json(a)
            for a in _find(accounts, "bank_accounts") or []
            if isinstance(a, dict) and a.get("id")
        ]
        found = [
            invoice_json(i, today)
            for i in _find(invoices, "client_invoices") or []
            if isinstance(i, dict) and i.get("id")
        ]
        out["unpaid_invoices"] = [i for i in found if i["status"] == "unpaid"]
        out["draft_invoices"] = [i for i in found if i["status"] == "draft"]
        return out

    async def read(self) -> dict[str, Any]:
        async with self._lock:
            if self._kept and self._clock() - self._kept[0] < CACHE_SECONDS:
                return self._kept[1]
            today = date.today()
            organisations = await asyncio.gather(
                *(self._organisation(q, today) for q in self.organisations)
            )
            answer = {
                "organisations": list(organisations),
                "read_at": datetime.now(UTC).isoformat(timespec="seconds"),
            }
            self._kept = (self._clock(), answer)
            return answer


def build_board(connectors: list[Connector] | None) -> QontoBoard | None:
    qonto = [c for c in connectors or [] if c.service == "qonto"]
    return QontoBoard(qonto) if qonto else None


@router.get("/qonto")
async def read_qonto(request: Request, _me: AppDevice) -> Response:
    board: QontoBoard | None = getattr(request.app.state, "qonto", None)
    if board is None:
        raise not_found("No Qonto connector on this server (MCP_SERVERS, docs/qonto.md).")
    return respond(request, await board.read())
