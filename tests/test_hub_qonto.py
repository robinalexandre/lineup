"""The Qonto screen (hub_qonto.py, docs/hub-api.md §42): every Qonto organisation with its
accounts, unpaid and draft client invoices, read through Qonto's MCP server (simulated)."""

from __future__ import annotations

import json
from datetime import date, timedelta
from pathlib import Path

import httpx
import pytest
import respx
from fastapi import FastAPI
from fastapi.testclient import TestClient
from test_hub_autonomy import _pair
from test_qonto import DOWNLOAD, INVOICE, URL, FakeQonto, connector

from lineup_agent import main
from lineup_agent.config import get_settings
from lineup_agent.hub import install
from lineup_agent.hub_qonto import QontoBoard, build_board, router
from lineup_agent.hub_store import HubStore
from lineup_agent.tools.connectors import Connector
from lineup_agent.tools.mcp_client import MCPClient, StaticToken
from tests import test_hub_features

BASE = "/hub/v1"
OTHER = "https://mcp.qonto.com/mcp-holding"
PAST = (date.today() - timedelta(days=3)).isoformat()
FUTURE = (date.today() + timedelta(days=10)).isoformat()

env = pytest.fixture(test_hub_features.env.__wrapped__, name="env")
app = pytest.fixture(test_hub_features.app.__wrapped__, name="app")

ACCOUNTS = {
    "bank_accounts": [
        {
            "id": "acc-1",
            "name": "Main",
            "iban": "FR76 3000 6000 0112 3456 7890 189",
            "balance": 1234.56,
            "currency": "EUR",
            "main": True,
        },
        {"id": "acc-2", "name": "Taxes", "iban": "FR7630006000019876", "balance": "300.10"},
    ]
}


def invoice(id_: str, status: str, due: str | None, number: str | None = None) -> dict:
    return {
        "id": id_,
        "number": number,
        "status": status,
        "client": {"name": "<b>Sam</b> Studio"},
        "total_amount": {"value": "6600.00", "currency": "EUR"},
        "issue_date": "2026-10-31",
        "due_date": due,
    }


INVOICES = {
    "client_invoices": [
        invoice("i1", "unpaid", PAST, "F-001"),
        invoice("i2", "unpaid", FUTURE, "F-002"),
        invoice("d1", "draft", None),
        invoice("p1", "paid", PAST, "F-000"),
    ]
}


@pytest.fixture
async def hub(tmp_path: Path):
    server = FastAPI()
    install(server)
    server.include_router(router)
    store = HubStore(tmp_path / "hub" / "hub.sqlite")
    server.state.hub = store
    token = _pair(store, "app", "ios", None)
    transport = httpx.ASGITransport(app=server)
    async with httpx.AsyncClient(transport=transport, base_url="http://hub") as http:
        http.headers["Authorization"] = f"Bearer {token}"
        yield http, server


def board(http: httpx.AsyncClient) -> QontoBoard:
    holding = connector(http, name="holding", label="Holding", url=OTHER)
    return QontoBoard([connector(http), holding])


@respx.mock
async def test_each_organisation_with_its_accounts_and_invoices(hub):
    http, server = hub
    company = FakeQonto(list_bank_accounts=ACCOUNTS, list_client_invoices=INVOICES)
    FakeQonto(OTHER, list_bank_accounts=ValueError("token tok-secret expired at Qonto"))
    async with httpx.AsyncClient() as mcp_http:
        server.state.qonto = board(mcp_http)
        answer = await http.get(f"{BASE}/qonto")
    assert answer.status_code == 200, answer.text
    body = answer.json()
    first, second = body["organisations"]
    assert (first["name"], first["label"], first["error"]) == ("bank", "Sam's company", None)
    assert first["accounts"] == [
        {"id": "acc-1", "name": "Main", "iban_tail": "0189", "balance": 1234.56, "currency": "EUR"},
        {"id": "acc-2", "name": "Taxes", "iban_tail": "9876", "balance": 300.1, "currency": "EUR"},
    ]
    assert [i["id"] for i in first["unpaid_invoices"]] == ["i1", "i2"]
    assert [i["overdue"] for i in first["unpaid_invoices"]] == [True, False]
    assert first["unpaid_invoices"][0] == {
        "id": "i1",
        "number": "F-001",
        "client": "<b>Sam</b> Studio",
        "amount": 6600.0,
        "currency": "EUR",
        "status": "unpaid",
        "issued_on": "2026-10-31",
        "due_on": PAST,
        "overdue": True,
    }
    draft = first["draft_invoices"]
    assert [(d["id"], d["number"], d["due_on"], d["overdue"]) for d in draft] == [
        ("d1", None, None, False)
    ]
    assert company.called("list_client_invoices") == [
        {"filter_status": ["unpaid", "draft"], "per_page": 100, "sort_by": "due_date:asc"}
    ]
    assert company.called("list_bank_accounts") == [{}]

    assert second["name"] == "holding" and second["accounts"] == []
    assert second["error"] == "Qonto could not be read just now."
    text = json.dumps(body)
    assert "tok-secret" not in text and "FR76" not in text and "3000 6000" not in text
    assert body["read_at"].endswith("+00:00")


@respx.mock
async def test_the_answer_is_kept_a_minute(hub):
    http, server = hub
    company = FakeQonto(list_bank_accounts=ACCOUNTS, list_client_invoices=INVOICES)
    clock = [1000.0]
    async with httpx.AsyncClient() as mcp_http:
        server.state.qonto = QontoBoard([connector(mcp_http)], clock=lambda: clock[0])
        await http.get(f"{BASE}/qonto")
        clock[0] += 30
        await http.get(f"{BASE}/qonto")
        assert len(company.called("list_bank_accounts")) == 1
        clock[0] += 31
        await http.get(f"{BASE}/qonto")
    assert len(company.called("list_bank_accounts")) == 2


def movement(id_: str, **fields) -> dict:
    return {
        "id": id_,
        "amount": 12.5,
        "currency": "EUR",
        "side": "debit",
        "status": "completed",
        "label": "SHOP*42",
        "clean_counterparty_name": None,
        "emitted_at": "2026-12-20T10:45:29.368Z",
    } | fields


@respx.mock
async def test_an_accounts_movements_every_page_in_the_banks_shape(hub):
    http, server = hub
    pages = {
        1: [movement("t1", status="pending", clean_counterparty_name="Shop")],
        2: [movement("t2", side="credit", amount="900.00")],
    }

    def answer(args):
        page = args["page"]
        return {"transactions": pages[page], "meta": {"next_page": 2 if page == 1 else None}}

    company = FakeQonto(list_transactions=answer)
    async with httpx.AsyncClient() as mcp_http:
        server.state.qonto = QontoBoard([connector(mcp_http)])
        path = f"{BASE}/qonto/bank/accounts/acc-1/transactions"
        found = await http.get(f"{path}?days=30")
        too_long = await http.get(f"{path}?days=91")
        unknown = await http.get(f"{BASE}/qonto/nope/accounts/acc-1/transactions")
    assert found.status_code == 200, found.text
    assert found.json()["transactions"] == [
        {
            "id": "t1",
            "date": "2026-12-20",
            "amount": 12.5,
            "currency": "EUR",
            "direction": "out",
            "status": "pending",
            "label": "SHOP*42",
            "counterparty": "Shop",
        },
        {
            "id": "t2",
            "date": "2026-12-20",
            "amount": 900.0,
            "currency": "EUR",
            "direction": "in",
            "status": "booked",
            "label": "SHOP*42",
            "counterparty": None,
        },
    ]
    first = company.called("list_transactions")[0]
    assert first["bank_account_id"] == "acc-1" and first["status"] == ["pending", "completed"]
    assert too_long.status_code == 422 and unknown.status_code == 404


@respx.mock
async def test_a_draft_without_a_pdf_opens_with_its_lines_and_no_full_iban(hub):
    http, server = hub
    draft = INVOICE["client_invoice"] | {
        "status": "draft",
        "number": None,
        "attachment_id": None,
        "vat_amount": {"value": "1100.00", "currency": "EUR"},
        "payment_methods": [{"iban": "FR76 3000 6000 0112 3456 7890 189"}],
    }
    FakeQonto(get_client_invoice=draft)
    async with httpx.AsyncClient() as mcp_http:
        server.state.qonto = QontoBoard([connector(mcp_http)])
        answer = await http.get(f"{BASE}/qonto/bank/invoices/i1")
        pdf = await http.get(f"{BASE}/qonto/bank/invoices/i1/pdf")
    assert answer.status_code == 200, answer.text
    shown = answer.json()["invoice"]
    assert (shown["pdf"], shown["status"], shown["number"]) == (False, "draft", None)
    assert (shown["amount"], shown["vat_amount"]) == (6600.0, 1100.0)
    assert shown["footer"] == "Thank you"
    assert shown["items"] == [
        {
            "title": "Dev",
            "description": None,
            "quantity": 10.0,
            "unit_price": 550.0,
            "vat_rate": 0.2,
            "subtotal": None,
        }
    ]
    assert "3000" not in answer.text
    assert pdf.status_code == 502 and pdf.json()["code"] == "upstream"


@respx.mock
@pytest.mark.parametrize("status", ["unpaid", "draft"])
async def test_an_invoice_or_a_draft_opens_its_pdf(hub, status):
    http, server = hub
    FakeQonto(get_client_invoice=INVOICE["client_invoice"] | {"status": status})
    file = respx.get(DOWNLOAD).respond(content=b"%PDF-1.7 invoice")
    async with httpx.AsyncClient() as mcp_http:
        server.state.qonto = QontoBoard([connector(mcp_http)])
        detail = await http.get(f"{BASE}/qonto/bank/invoices/i1")
        pdf = await http.get(f"{BASE}/qonto/bank/invoices/i1/pdf")
        file.respond(content=b"<html>expired link</html>")
        broken = await http.get(f"{BASE}/qonto/bank/invoices/i1/pdf")
    assert detail.json()["invoice"]["pdf"] is True
    assert pdf.status_code == 200 and pdf.content == b"%PDF-1.7 invoice"
    assert pdf.headers["content-type"] == "application/pdf"
    assert pdf.headers["cache-control"] == "no-store"
    assert broken.status_code == 502 and "html" not in broken.text


async def test_without_a_qonto_connector_the_route_is_not_found(hub):
    http, server = hub
    async with httpx.AsyncClient() as mcp_http:
        rentila = MCPClient(mcp_http, StaticToken("t"), "https://api2.rentila.com/mcp", "Rentals")
        assert build_board([Connector("rentals", rentila, service="rentila")]) is None
        assert build_board(None) is None
    server.state.qonto = None
    answer = await http.get(f"{BASE}/qonto")
    assert answer.status_code == 404 and answer.json()["code"] == "not_found"


def test_about_lists_qonto_only_with_a_connector(app, monkeypatch):
    assert "qonto" not in test_hub_features.about(app)
    monkeypatch.setenv("MCP_SERVERS", json.dumps([{"name": "bank", "url": URL, "token": "t1"}]))
    get_settings.cache_clear()
    with TestClient(main.app) as fresh:
        client = test_hub_features._app(fresh)
        assert fresh.app.state.qonto is not None
        assert "qonto" in test_hub_features.about(client)
