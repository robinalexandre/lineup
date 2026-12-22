"""The Qonto screen of the Lineup app (docs/hub-api.md §42): each Qonto organisation the
server reaches through its MCP connector (tools/qonto.py, docs/qonto.md), with its bank
accounts, its unpaid client invoices and its drafts; an account's recent movements, one
invoice in full and its PDF are read when opened. Read-only: nothing here changes anything
at Qonto.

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
import re
import time
from collections.abc import Awaitable, Callable
from datetime import UTC, date, datetime, timedelta
from typing import Any

from fastapi import APIRouter, Request, Response

from lineup_agent.hub import ROUTE, AppDevice, HubError, invalid, not_found, respond
from lineup_agent.tools.base import ToolError
from lineup_agent.tools.connectors import Connector
from lineup_agent.tools.qonto import Qonto, _find

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

CACHE_SECONDS = 60
READ_TIMEOUT = 30
MAX_INVOICES = 100
MAX_DAYS = 90
PAGE_SIZE = 100
MAX_PAGES = 5
MAX_PDF_BYTES = 20 * 1024 * 1024
_TEXT = 200
_LONG_TEXT = 4000
_ID = re.compile(r"[A-Za-z0-9_-]{1,64}")


def _text(value: Any, limit: int = _TEXT) -> str | None:
    return str(value)[:limit] if isinstance(value, str | int) and str(value) else None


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


def invoice_detail_json(invoice: dict[str, Any], today: date) -> dict[str, Any]:
    """The invoice as its page shows it, a draft included: `pdf` is whether Qonto has one."""
    items = [i for i in invoice.get("items") or [] if isinstance(i, dict)]
    return invoice_json(invoice, today) | {
        "pdf": bool(invoice.get("attachment_id")),
        "vat_amount": _number(invoice.get("vat_amount")),
        "header": _text(invoice.get("header"), _LONG_TEXT),
        "footer": _text(invoice.get("footer"), _LONG_TEXT),
        "terms": _text(invoice.get("terms_and_conditions"), _LONG_TEXT),
        "items": [
            {
                "title": _text(item.get("title")) or "",
                "description": _text(item.get("description"), _LONG_TEXT),
                "quantity": _number(item.get("quantity")),
                "unit_price": _number(item.get("unit_price")),
                "vat_rate": _number(item.get("vat_rate")),
                "subtotal": _number(item.get("subtotal")),
            }
            for item in items
        ],
    }


def _local_day(value: Any) -> str | None:
    """The day of a Qonto time (UTC) where the server lives."""
    try:
        moment = datetime.fromisoformat(str(value))
    except ValueError:
        return None
    return moment.astimezone().date().isoformat()


def transaction_json(transaction: dict[str, Any]) -> dict[str, Any]:
    """A movement in the shape of the other banks' (docs/hub-api.md §41)."""
    pending = transaction.get("status") == "pending"
    return {
        "id": str(transaction.get("id")),
        "date": _local_day(transaction.get("emitted_at") or transaction.get("settled_at")),
        "amount": abs(_number(transaction.get("amount")) or 0.0),
        "currency": _currency(transaction.get("currency")),
        "direction": "in" if transaction.get("side") == "credit" else "out",
        "status": "pending" if pending else "booked",
        "label": _text(transaction.get("label")) or "",
        "counterparty": _text(transaction.get("clean_counterparty_name")),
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

    def organisation(self, name: str) -> Qonto:
        for q in self.organisations:
            if q.name == name:
                return q
        raise not_found("No such Qonto organisation.")

    async def transactions(self, q: Qonto, account_id: str, days: int) -> dict[str, Any]:
        since = datetime.now(UTC) - timedelta(days=days)
        found: list[dict[str, Any]] = []
        for page in range(1, MAX_PAGES + 1):
            data = await q.call_json(
                "list_transactions",
                {
                    "bank_account_id": account_id,
                    "status": ["pending", "completed"],
                    "emitted_at_from": since.strftime("%Y-%m-%dT%H:%M:%SZ"),
                    "sort_by": "emitted_at:desc",
                    "page": page,
                    "per_page": PAGE_SIZE,
                },
            )
            rows = _find(data, "transactions") or []
            found += [transaction_json(t) for t in rows if isinstance(t, dict) and t.get("id")]
            if not _find(data, "next_page"):
                break
        return {
            "account_id": account_id,
            "transactions": found,
            "read_at": datetime.now(UTC).isoformat(timespec="seconds"),
        }

    async def invoice(self, q: Qonto, invoice_id: str) -> dict[str, Any]:
        data = await q.call_json("get_client_invoice", {"id": invoice_id})
        record = data if data.get("id") else _find(data, "client_invoice")
        if not isinstance(record, dict) or not record.get("id"):
            raise not_found("No such invoice.")
        return invoice_detail_json(record, date.today())

    async def invoice_pdf(self, q: Qonto, invoice_id: str) -> bytes:
        data = (await q.invoice_pdf(invoice_id)).data
        if not data.startswith(b"%PDF-") or len(data) > MAX_PDF_BYTES:
            raise ToolError("Qonto gave no readable PDF for this invoice.")
        return data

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


def _board(request: Request) -> QontoBoard:
    board: QontoBoard | None = getattr(request.app.state, "qonto", None)
    if board is None:
        raise not_found("No Qonto connector on this server (MCP_SERVERS, docs/qonto.md).")
    return board


def _checked_id(value: str, what: str) -> str:
    if not _ID.fullmatch(value):
        raise not_found(f"No such {what}.")
    return value


async def _asked[T](q: Qonto, reading: Awaitable[T]) -> T:
    """What Qonto answers, its refusals said as the page says them."""
    try:
        return await asyncio.wait_for(reading, READ_TIMEOUT)
    except HubError:
        raise
    except Exception as exc:
        log.warning("Qonto %s could not be read: %s", q.name, type(exc).__name__)
        raise HubError(502, "upstream", _error(exc)) from None


@router.get("/qonto")
async def read_qonto(request: Request, _me: AppDevice) -> Response:
    return respond(request, await _board(request).read())


@router.get("/qonto/{name}/accounts/{account_id}/transactions")
async def read_transactions(
    request: Request, _me: AppDevice, name: str, account_id: str, days: int = 30
) -> Response:
    board = _board(request)
    if not 1 <= days <= MAX_DAYS:
        raise invalid("days", f"days is 1 to {MAX_DAYS}.")
    q, account = board.organisation(name), _checked_id(account_id, "account")
    return respond(request, await _asked(q, board.transactions(q, account, days)))


@router.get("/qonto/{name}/invoices/{invoice_id}")
async def read_invoice(request: Request, _me: AppDevice, name: str, invoice_id: str) -> Response:
    board = _board(request)
    q, invoice = board.organisation(name), _checked_id(invoice_id, "invoice")
    return respond(request, {"invoice": await _asked(q, board.invoice(q, invoice))})


@router.get("/qonto/{name}/invoices/{invoice_id}/pdf")
async def read_invoice_pdf(
    request: Request, _me: AppDevice, name: str, invoice_id: str
) -> Response:
    board = _board(request)
    q, invoice = board.organisation(name), _checked_id(invoice_id, "invoice")
    data = await _asked(q, board.invoice_pdf(q, invoice))
    return Response(
        data,
        media_type="application/pdf",
        headers={"Cache-Control": "no-store", "Content-Disposition": "inline"},
    )
