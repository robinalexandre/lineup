"""The read-only bank connector: a simulated provider, the consent flow, the encrypted
store, the burn rate, the tools' taint and the app's routes. No network."""

from __future__ import annotations

import json
from datetime import UTC, date, datetime, timedelta
from pathlib import Path

import httpx
import pytest
import respx
from cryptography.fernet import Fernet

from lineup_agent.banking import (
    Bank,
    BankAccount,
    Banking,
    BankingError,
    BankStore,
    Consent,
    EnableBanking,
    ProviderError,
    Transaction,
    burn_rate,
    internal_transfers,
    read_private_key,
)
from lineup_agent.conversations import Conversation
from lineup_agent.tools.banking import build_banking_tools
from lineup_agent.tools.base import ToolContext, ToolError, ToolRegistry

TODAY = date(2026, 12, 21)


class FakeProvider:
    """A provider that answers from memory: the interface every real one implements."""

    name = "fake"

    def __init__(self) -> None:
        self.sessions: dict[str, Consent] = {}
        self.revoked: list[str] = []
        self.transactions_by_account: dict[str, list[Transaction]] = {}
        self.fail_banks = False

    async def banks(self, country: str) -> list[Bank]:
        if self.fail_banks:
            raise ProviderError("down")
        return [
            Bank("Crédit Agricole Alpes Provence", country, max_consent_days=180),
            Bank("Crédit Agricole Normandie", country),
            Bank("Boursorama", country, beta=True),
        ]

    async def start(self, bank, country, psu_type, valid_until, state, redirect) -> str:
        self.started = (bank, country, psu_type, valid_until, redirect)
        return f"https://auth.example.com/start?state={state}"

    async def finish(self, code: str) -> Consent:
        if code == "bad":
            raise ProviderError("WRONG_AUTHORIZATION_CODE", 400)
        consent = Consent(
            session_id=f"sess-{code}",
            valid_until=datetime.now(UTC) + timedelta(days=90),
            status="authorized",
            accounts=[
                BankAccount("acc-1", "Compte courant", "FR7612345678901234567890123", "EUR"),
                BankAccount("acc-2", "Livret", "FR7698765432109876543210987", "EUR", kind="SVGS"),
            ],
        )
        self.sessions[consent.session_id] = consent
        return consent

    async def consent(self, session_id: str) -> Consent:
        if session_id not in self.sessions:
            raise ProviderError("SESSION_DOES_NOT_EXIST", 404)
        return self.sessions[session_id]

    async def revoke(self, session_id: str) -> None:
        self.revoked.append(session_id)

    async def balances(self, account_uid: str):
        from lineup_agent.banking import Balance

        return [Balance(1234.56, "EUR", "booked", "2026-12-21")]

    async def transactions(self, account_uid: str, since: date, until: date):
        return [
            t
            for t in self.transactions_by_account.get(account_uid, [])
            if t.booked and since <= t.booked <= until
        ]


def tx(id_, amount, day, label, account="acc-1", **kw) -> Transaction:
    return Transaction(id_, amount, "EUR", day, label, account_uid=account, **kw)


@pytest.fixture
def banking(tmp_path: Path):
    told: list[tuple[str, str]] = []

    async def tell(title: str, text: str) -> None:
        told.append((title, text))

    provider = FakeProvider()
    store = BankStore(tmp_path / "banking.json", Fernet.generate_key().decode())
    runtime = Banking(provider, store, "https://lineup.example.com", consent_days=90, tell=tell)
    runtime.told = told  # type: ignore[attr-defined]
    return runtime


async def connect(banking: Banking, bank="Crédit Agricole Normandie") -> str:
    flow = await banking.start(bank, "fr")
    state = flow.authorize_url.split("state=")[1]
    done = await banking.callback(state, "ok", "")
    assert done is not None and done.status == "done"
    return done.connection_id


# --- The consent -------------------------------------------------------------------------------


async def test_banks_are_searched_by_country_and_name(banking: Banking):
    found = await banking.banks("FR", "credit agricole")
    assert [b.name for b in found] == [
        "Crédit Agricole Alpes Provence",
        "Crédit Agricole Normandie",
    ]
    with pytest.raises(BankingError) as exc:
        await banking.banks("France")
    assert exc.value.status == 400
    banking.provider.fail_banks = True
    with pytest.raises(BankingError) as exc:
        await banking.banks("FR")
    assert exc.value.status == 502


async def test_a_consent_is_started_finished_and_kept_encrypted(banking: Banking, tmp_path: Path):
    flow = await banking.start("Crédit Agricole Normandie", "FR")
    assert flow.status == "waiting" and flow.authorize_url.startswith("https://auth.example.com/")
    bank, country, psu_type, valid_until, redirect = banking.provider.started
    assert (bank, country, psu_type) == ("Crédit Agricole Normandie", "FR", "personal")
    assert redirect == "https://lineup.example.com/v1/banking/callback"
    assert 89 <= (valid_until - datetime.now(UTC)).days <= 90
    assert banking.flow_json(flow)["authorize_url"] == flow.authorize_url

    assert await banking.callback("another-state", "ok", "") is None
    state = flow.authorize_url.split("state=")[1]
    done = await banking.callback(state, "ok", "")
    assert done is flow and flow.status == "done"
    shown = banking.flow_json(flow)
    assert shown["authorize_url"] is None
    connection = shown["connection"]
    assert (
        connection["bank"] == "Crédit Agricole Normandie" and connection["status"] == "authorized"
    )
    assert [a["iban_tail"] for a in connection["accounts"]] == ["0123", "0987"]
    assert "session_id" not in json.dumps(shown) and "FR76" not in json.dumps(shown)
    # Used once: the same state does nothing more.
    assert await banking.callback(state, "ok", "") is None

    raw = (tmp_path / "banking.json").read_bytes()
    assert b"sess-ok" not in raw and b"FR76" not in raw
    assert oct((tmp_path / "banking.json").stat().st_mode)[-3:] == "600"
    again = BankStore(tmp_path / "banking.json", Fernet.generate_key().decode())
    assert again.connections == []  # another key reads nothing, and does not crash


async def test_a_declined_or_failed_consent_is_told(banking: Banking):
    flow = await banking.start("Boursorama", "FR")
    state = flow.authorize_url.split("state=")[1]
    assert (await banking.callback(state, "", "access_denied")).status == "declined"
    flow = await banking.start("Boursorama", "FR")
    state = flow.authorize_url.split("state=")[1]
    failed = await banking.callback(state, "bad", "")
    assert failed.status == "failed" and "WRONG_AUTHORIZATION_CODE" in failed.error
    assert banking.connections_json() == []
    with pytest.raises(BankingError):
        await banking.start("", "FR")
    with pytest.raises(BankingError):
        await banking.start("Boursorama", "FR", psu_type="robot")


async def test_a_flow_expires_and_can_be_given_up(banking: Banking):
    now = [1000.0]
    banking.clock = lambda: now[0]
    flow = await banking.start("Boursorama", "FR")
    banking.cancel(flow.id)
    assert banking.flow(flow.id).status == "declined"
    flow = await banking.start("Boursorama", "FR")
    now[0] += 1000
    assert banking.flow(flow.id).status == "expired"
    now[0] += 4000
    assert banking.flow(flow.id) is None


async def test_renewing_replaces_the_session_and_removing_revokes_it(banking: Banking):
    connection_id = await connect(banking)
    flow = await banking.start("Crédit Agricole Normandie", "FR", renews=connection_id)
    state = flow.authorize_url.split("state=")[1]
    banking.provider.finish_code = "two"
    done = await banking.callback(state, "two", "")
    assert done.connection_id == connection_id and len(banking.store.connections) == 1
    assert banking.store.get(connection_id)["session_id"] == "sess-two"
    assert banking.provider.revoked == ["sess-ok"]
    with pytest.raises(BankingError):
        await banking.start("Boursorama", "FR", renews="bank_00000000")

    await banking.remove(connection_id)
    assert banking.connections_json() == [] and banking.provider.revoked[-1] == "sess-two"
    await banking.remove(connection_id)  # gone already: nothing happens


async def test_refresh_reads_the_consent_and_marks_a_lost_one(banking: Banking):
    connection_id = await connect(banking)
    consent = banking.provider.sessions["sess-ok"]
    consent.valid_until = datetime.now(UTC) + timedelta(days=5)
    shown = banking.connection_json(await banking.refresh(connection_id))
    assert shown["expiring_soon"] and shown["days_left"] in (4, 5)
    del banking.provider.sessions["sess-ok"]
    assert banking.connection_json(await banking.refresh(connection_id))["status"] == "revoked"
    with pytest.raises(BankingError):
        await banking.refresh("bank_ffffffff")


async def test_the_user_is_told_once_before_a_consent_ends(banking: Banking):
    connection_id = await connect(banking)
    assert await banking.check_consents() == []
    banking.store.get(connection_id)["valid_until"] = (
        datetime.now(UTC) + timedelta(days=3)
    ).isoformat()
    assert await banking.check_consents() == [connection_id]
    assert await banking.check_consents() == []
    title, text = banking.told[0]
    assert "Crédit Agricole Normandie" in text and "sess-ok" not in text


# --- The burn rate ---------------------------------------------------------------------------


def month_tx(months_ago: int, day: int, amount: float, label: str, id_: str, **kw) -> Transaction:
    first = TODAY.replace(day=1)
    for _ in range(months_ago):
        first = (first - timedelta(days=1)).replace(day=1)
    return tx(id_, amount, first.replace(day=day), label, **kw)


def test_internal_transfers_are_matched_by_iban_or_by_pair():
    own = {"FR7698765432109876543210987"}
    moves = [
        tx(
            "a",
            -500,
            date(2026, 11, 3),
            "VIR LIVRET",
            counterparty_iban="FR76 9876 5432 1098 7654 3210 987",
        ),
        tx("b", 500, date(2026, 11, 3), "VIR", account="acc-2"),
        tx("c", -200, date(2026, 11, 10), "VIREMENT"),
        tx("d", 200, date(2026, 11, 12), "VIREMENT", account="acc-2"),
        tx("e", -200, date(2026, 11, 20), "CARREFOUR"),
        tx("f", 200, date(2026, 11, 29), "REMBOURSEMENT", account="acc-2"),
    ]
    assert internal_transfers(moves, own) == {"a", "b", "c", "d"}


def test_burn_rate_averages_complete_months_and_sorts_income():
    moves = []
    for m in range(1, 7):
        moves += [
            month_tx(m, 2, 2500, "VIREMENT SALAIRE ACME", f"s{m}"),
            month_tx(m, 5, -900, "LOYER", f"r{m}", category="Housing"),
            month_tx(m, 8, -300 if m <= 3 else -200, "CARREFOUR", f"c{m}", category="Groceries"),
            month_tx(m, 9, 40, "CPAM REMBOURSEMENT", f"h{m}"),
        ]
    moves.append(month_tx(1, 15, -50, "PENDING", "p", status="pending"))
    moves.append(month_tx(0, 2, -100, "THIS MONTH", "now"))
    moves.append(month_tx(1, 20, -1000, "VIR LIVRET", "t1"))
    moves.append(month_tx(1, 21, 1000, "VIR", "t2", account="acc-2"))
    result = burn_rate(moves, set(), 6, TODAY)
    assert result["months"] == 6 and result["period"] == {"from": "2026-06", "to": "2026-11"}
    assert result["average_monthly_income"] == 2540.0
    assert result["average_monthly_expenses"] == 1150.0
    assert result["average_monthly_net"] == 1390.0
    assert result["income_by_kind"] == {"salary": 2500.0, "refund": 40.0}
    assert result["top_expense_categories"][0] == {"category": "Housing", "monthly_average": 900.0}
    assert result["trend"]["3_months"]["average_expenses"] == 1100.0
    assert "12_months" not in result["trend"]
    assert result["recent_vs_earlier"]["direction"] == "down"
    assert result["internal_transfers_excluded"] == {"count": 2, "total": 1000.0}
    assert result["pending_left_out"] == 1
    assert result["month_to_date"]["expenses"] == 100.0
    assert len(result["by_month"]) == 6 and result["by_month"][-1]["month"] == "2026-11"


# --- The tools -------------------------------------------------------------------------------


def ctx() -> ToolContext:
    return ToolContext(Conversation(id="c"))


async def test_tools_read_accounts_transactions_and_burn_rate_and_taint(banking: Banking):
    assert build_banking_tools(None, "UTC") == []
    tools = build_banking_tools(banking, "Europe/Paris")
    by_name = {t.name: t for t in tools}
    assert set(by_name) == {"list_bank_accounts", "get_bank_transactions", "get_burn_rate"}
    assert all(t.taints and not t.needs_clean_turn for t in tools)

    empty = await by_name["list_bank_accounts"].handler({}, ctx())
    assert empty["accounts"] == [] and "connects one" in empty["note"]
    with pytest.raises(ToolError):
        await by_name["get_burn_rate"].handler({"months": 6}, ctx())

    await connect(banking)
    banking.provider.transactions_by_account["acc-1"] = [
        tx("1", -42.5, date.today() - timedelta(days=2), "CARREFOUR", counterparty="Carrefour"),
        tx("2", 1000, date.today() - timedelta(days=3), "SALAIRE", category="Income"),
    ]
    accounts = await by_name["list_bank_accounts"].handler({}, ctx())
    assert accounts["banks"][0]["status"] == "authorized"
    assert accounts["accounts"][0]["balances"][0]["amount"] == 1234.56
    assert "FR76" not in json.dumps(accounts)

    listed = await by_name["get_bank_transactions"].handler({"days": 7}, ctx())
    assert listed["count"] == 2 and listed["credits"] == 1000 and listed["debits"] == 42.5
    assert listed["transactions"][0]["counterparty"] == "Carrefour"
    only = await by_name["get_bank_transactions"].handler({"account_id": "acc-2"}, ctx())
    assert only["count"] == 0
    with pytest.raises(ToolError):
        await by_name["get_bank_transactions"].handler({"date_from": "yesterday"}, ctx())
    with pytest.raises(ToolError):
        await by_name["get_bank_transactions"].handler(
            {"date_from": "2026-12-01", "date_to": "2026-01-01"}, ctx()
        )
    with pytest.raises(ToolError):
        await by_name["get_burn_rate"].handler({"months": 4}, ctx())
    rate = await by_name["get_burn_rate"].handler({"months": 3}, ctx())
    assert rate["months"] == 3 and "note" in rate

    registry = ToolRegistry(tools)
    context = ctx()
    await registry.run("list_bank_accounts", {}, context)
    assert context.tainted


# --- Enable Banking --------------------------------------------------------------------------


PEM = """-----BEGIN RSA PRIVATE KEY-----
MIIBOgIBAAJBAKj34GkxFhD90vcNLYLInFEX6Ppy1tPf9Cnzj4p4WGeKLs1Pt8Qu
KUpRKfFLfRYC9AIKjbJTWit+CqvjWYzvQwECAwEAAQJAIJLixBy2qpFoS4DSmoEm
o3qGy0t6z09AIJtH+5OeRV1be+N4cDYJKffGzDa88vQENZiRm0GRq6a+HPGQMd2k
TQIhAKMSvzIBnni7ot/OSie2TmJLY4SwTQAevXysE2RbFDYdAiEBCUEaRQnMnbp7
9mxDXDf6AU0cN/RPBjb9qSHDcWZHGzUCIG2Es59z8ugGrDY+pxLQnwfotadxd+Uy
v/Ow5T0q5gIJAiEAyS4RaI9YG8EWx/2w0T67ZUVAw8eOMB6BIUg0Xcu+3okCIBOs
/5OiPgoTdSy7bcF9IGpSE8ZgGKzgYQVZeN97YE00
-----END RSA PRIVATE KEY-----"""


def test_the_private_key_is_read_from_a_value_or_a_file(tmp_path: Path):
    assert read_private_key(PEM.replace("\n", "\\n")) == PEM
    path = tmp_path / "key.pem"
    path.write_text(PEM)
    assert read_private_key(str(path)) == PEM


@respx.mock
async def test_enable_banking_signs_requests_and_maps_answers():
    async with httpx.AsyncClient() as http:
        eb = EnableBanking(http, "app-1", PEM, "https://api.example.com")
        token = eb.token(1_700_000_000)
        header, claims, signature = token.split(".")
        import base64

        pad = lambda s: s + "=" * (-len(s) % 4)  # noqa: E731
        assert json.loads(base64.urlsafe_b64decode(pad(header))) == {
            "typ": "JWT",
            "alg": "RS256",
            "kid": "app-1",
        }
        body = json.loads(base64.urlsafe_b64decode(pad(claims)))
        assert body["iss"] == "enablebanking.com" and body["exp"] - body["iat"] == 3600

        aspsps = respx.get("https://api.example.com/aspsps").mock(
            return_value=httpx.Response(
                200,
                json={
                    "aspsps": [
                        {
                            "name": "Crédit Agricole Alpes Provence",
                            "country": "FR",
                            "logo": "https://img.example.com/ca",
                            "psu_types": ["personal"],
                            "maximum_consent_validity": 15552000,
                            "beta": False,
                        }
                    ]
                },
            )
        )
        banks = await eb.banks("fr")
        assert aspsps.calls[0].request.headers["Authorization"].startswith("Bearer ey")
        assert aspsps.calls[0].request.url.params["country"] == "FR"
        assert banks[0].max_consent_days == 180

        auth = respx.post("https://api.example.com/auth").mock(
            return_value=httpx.Response(
                200, json={"url": "https://auth.example.com/x", "authorization_id": "a"}
            )
        )
        url = await eb.start(
            "Bank", "FR", "personal", datetime(2027, 3, 1, tzinfo=UTC), "st", "https://me/cb"
        )
        assert url == "https://auth.example.com/x"
        sent = json.loads(auth.calls[0].request.content)
        assert sent["aspsp"] == {"name": "Bank", "country": "FR"} and sent["state"] == "st"
        assert sent["access"]["valid_until"] == "2027-03-01T00:00:00Z"

        respx.post("https://api.example.com/sessions").mock(
            return_value=httpx.Response(
                200,
                json={
                    "session_id": "s1",
                    "access": {"valid_until": "2027-03-01T00:00:00.000000+00:00"},
                    "accounts": [
                        {
                            "uid": "u1",
                            "account_id": {"iban": "FR7612345678901234567890123"},
                            "name": "Sam",
                            "product": "Compte courant",
                            "currency": "EUR",
                            "cash_account_type": "CACC",
                        }
                    ],
                },
            )
        )
        consent = await eb.finish("code")
        assert consent.session_id == "s1" and consent.accounts[0].iban_tail == "0123"

        respx.get("https://api.example.com/sessions/s1").mock(
            return_value=httpx.Response(
                200, json={"status": "EXPIRED", "access": {"valid_until": "2026-01-01T00:00:00Z"}}
            )
        )
        assert (await eb.consent("s1")).status == "expired"

        respx.get("https://api.example.com/accounts/u1/balances").mock(
            return_value=httpx.Response(
                200,
                json={
                    "balances": [
                        {
                            "name": "x",
                            "balance_amount": {"currency": "EUR", "amount": "10.50"},
                            "balance_type": "CLBD",
                        }
                    ]
                },
            )
        )
        balances = await eb.balances("u1")
        assert balances[0].amount == 10.5 and balances[0].kind == "booked"

        page = respx.get("https://api.example.com/accounts/u1/transactions")
        page.side_effect = [
            httpx.Response(
                200,
                json={
                    "transactions": [
                        {
                            "entry_reference": "t1",
                            "transaction_amount": {"currency": "EUR", "amount": "12.30"},
                            "credit_debit_indicator": "DBIT",
                            "status": "BOOK",
                            "booking_date": "2026-12-01",
                            "remittance_information": ["CARTE", "CARREFOUR"],
                            "creditor": {"name": "Carrefour"},
                            "bank_transaction_code": {"description": "Groceries"},
                        }
                    ],
                    "continuation_key": "k2",
                },
            ),
            httpx.Response(
                200,
                json={
                    "transactions": [
                        {
                            "entry_reference": "t2",
                            "transaction_amount": {"currency": "EUR", "amount": "100"},
                            "credit_debit_indicator": "CRDT",
                            "status": "PDNG",
                            "value_date": "2026-12-02",
                            "debtor_account": {"iban": "FR76000"},
                        }
                    ],
                    "continuation_key": None,
                },
            ),
        ]
        found = await eb.transactions("u1", date(2026, 11, 1), date(2026, 12, 21))
        assert [t.amount for t in found] == [-12.3, 100.0]
        assert found[0].label == "CARTE CARREFOUR" and found[0].category == "Groceries"
        assert found[1].status == "pending" and found[1].counterparty_iban == "FR76000"
        assert page.calls[1].request.url.params["continuation_key"] == "k2"

        respx.delete("https://api.example.com/sessions/s1").mock(
            return_value=httpx.Response(
                401, json={"error": "EXPIRED_SESSION", "message": "Session expired"}
            )
        )
        with pytest.raises(ProviderError) as exc:
            await eb.revoke("s1")
        assert exc.value.status == 401 and "Session expired" in str(exc.value)
