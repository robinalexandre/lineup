"""The read-only bank connector: a simulated provider, the consent flow, the encrypted
store, the reads and their filters, the alert rules and the sync, the Enable Banking
client against recorded answers. No network."""

from __future__ import annotations

import base64
import json
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from types import SimpleNamespace

import httpx
import pytest
import respx
from cryptography.fernet import Fernet
from pydantic import SecretStr

from lineup_agent.banking import (
    Balance,
    Bank,
    BankAccount,
    Banking,
    BankingError,
    BankStore,
    Consent,
    EnableBanking,
    ProviderError,
    Transaction,
    read_private_key,
)
from lineup_agent.conversations import Conversation
from lineup_agent.main import build_banking
from lineup_agent.tools.banking import build_banking_tools, filter_transactions
from lineup_agent.tools.base import ToolContext, ToolError, ToolRegistry

TODAY = datetime.now(UTC).date()


class FakeProvider:
    """A provider that answers from memory: the interface every real one implements."""

    name = "fake"

    def __init__(self) -> None:
        self.sessions: dict[str, Consent] = {}
        self.revoked: list[str] = []
        self.transactions_by_account: dict[str, list[Transaction]] = {}
        self.balances_by_account: dict[str, float] = {}
        self.fail_banks = False
        self.reads = 0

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

    async def balances(self, account_uid: str) -> list[Balance]:
        self.reads += 1
        amount = self.balances_by_account.get(account_uid, 1234.56)
        return [Balance(amount + 10, "EUR", "available"), Balance(amount, "EUR", "booked")]

    async def transactions(self, account_uid: str, since: date, until: date):
        self.reads += 1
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
    key = Fernet.generate_key().decode()
    store = BankStore(tmp_path / "banking.json", key)
    runtime = Banking(provider, store, "https://lineup.example.com", consent_days=90, tell=tell)
    runtime.told = told  # type: ignore[attr-defined]
    runtime.key = key  # type: ignore[attr-defined]
    return runtime


async def connect(banking: Banking, bank="Crédit Agricole Normandie", code="ok") -> str:
    flow = await banking.start(bank, "fr")
    state = flow.authorize_url.split("state=")[1]
    done = await banking.callback(state, code, "")
    assert done is not None and done.status == "done"
    return done.connection_id


def ctx() -> ToolContext:
    return ToolContext(Conversation(id="c"))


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
    assert connection["bank"] == "Crédit Agricole Normandie"
    assert connection["status"] == "authorized"
    assert [a["iban_tail"] for a in connection["accounts"]] == ["0123", "0987"]
    assert "session_id" not in json.dumps(shown) and "FR76" not in json.dumps(shown)
    # Used once: the same state does nothing more.
    assert await banking.callback(state, "ok", "") is None

    path = tmp_path / "banking.json"
    raw = path.read_bytes()
    assert b"sess-ok" not in raw and b"FR76" not in raw
    assert oct(path.stat().st_mode)[-3:] == "600"
    # The same key reads it back; another key reads nothing and does not crash.
    same = BankStore(path, banking_key(banking))
    assert [c["id"] for c in same.connections] == [connection["id"]]
    assert BankStore(path, Fernet.generate_key().decode()).connections == []
    with pytest.raises(ValueError):
        BankStore(path, "short")


def banking_key(banking: Banking) -> str:
    return banking.key  # type: ignore[attr-defined]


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
    assert shown["accounts"][0]["balance"]["amount"] == 1234.56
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
    _title, text = banking.told[0]
    assert "Crédit Agricole Normandie" in text and "sess-ok" not in text


# --- The reads ---------------------------------------------------------------------------------


def test_transactions_are_filtered_by_direction_amount_and_words():
    moves = [
        tx("1", -42.5, TODAY, "CARTE CARREFOUR", counterparty="Carrefour"),
        tx("2", 2500, TODAY, "VIREMENT SALAIRE ACME"),
        tx("3", -900, TODAY, "LOYER", category="Housing"),
        tx("4", 40, TODAY, "CPAM REMBOURSEMENT"),
    ]
    assert [t.id for t in filter_transactions(moves, {"direction": "in"})] == ["2", "4"]
    assert [t.id for t in filter_transactions(moves, {"direction": "out", "min_amount": 100})] == [
        "3"
    ]
    assert [t.id for t in filter_transactions(moves, {"max_amount": 50})] == ["1", "4"]
    assert [t.id for t in filter_transactions(moves, {"query": "carrefour carte"})] == ["1"]
    assert [t.id for t in filter_transactions(moves, {"query": "housing"})] == ["3"]
    with pytest.raises(ToolError):
        filter_transactions(moves, {"direction": "sideways"})
    with pytest.raises(ToolError):
        filter_transactions(moves, {"min_amount": "lots"})


async def test_tools_read_accounts_and_transactions_and_taint(banking: Banking):
    assert build_banking_tools(None, "UTC") == []
    tools = build_banking_tools(banking, "Europe/Paris", "fr")
    by_name = {t.name: t for t in tools}
    assert set(by_name) == {
        "list_bank_accounts",
        "get_bank_transactions",
        "set_bank_alert",
        "list_bank_alerts",
        "remove_bank_alert",
    }
    registry = ToolRegistry(tools)
    assert registry.taints("list_bank_accounts") and registry.taints("get_bank_transactions")
    assert not by_name["list_bank_accounts"].needs_clean_turn
    assert (
        by_name["set_bank_alert"].needs_clean_turn
        and by_name["remove_bank_alert"].needs_user_request
    )

    empty = await by_name["list_bank_accounts"].handler({}, ctx())
    assert empty["accounts"] == [] and "connects one" in empty["note"]
    with pytest.raises(ToolError):
        await by_name["get_bank_transactions"].handler({}, ctx())

    await connect(banking)
    banking.provider.transactions_by_account["acc-1"] = [
        tx("1", -42.5, TODAY - timedelta(days=2), "CARREFOUR", counterparty="Carrefour"),
        tx("2", 1000, TODAY - timedelta(days=3), "SALAIRE", category="Income"),
    ]
    accounts = await by_name["list_bank_accounts"].handler({}, ctx())
    assert accounts["banks"][0]["status"] == "authorized"
    assert accounts["accounts"][0]["balances"][1] == {
        "amount": 1234.56,
        "currency": "EUR",
        "kind": "booked",
        "at": None,
    }
    assert "FR76" not in json.dumps(accounts)

    listed = await by_name["get_bank_transactions"].handler({"days": 7}, ctx())
    assert listed["count"] == 2 and listed["credits"] == 1000 and listed["debits"] == 42.5
    assert listed["transactions"][1]["counterparty"] == "Carrefour"
    only = await by_name["get_bank_transactions"].handler({"account_id": "acc-2"}, ctx())
    assert only["count"] == 0
    one = await by_name["get_bank_transactions"].handler({"days": 7, "limit": 1}, ctx())
    assert [t["id"] for t in one["transactions"]] == ["1"] and "Only the last 1" in one["note"]
    with pytest.raises(ToolError):
        await by_name["get_bank_transactions"].handler({"account_id": "acc-9"}, ctx())
    with pytest.raises(ToolError):
        await by_name["get_bank_transactions"].handler({"date_from": "yesterday"}, ctx())
    with pytest.raises(ToolError):
        await by_name["get_bank_transactions"].handler(
            {"date_from": "2026-12-01", "date_to": "2026-01-01"}, ctx()
        )


# --- The alert rules and the sync --------------------------------------------------------------


async def test_alert_rules_are_set_listed_and_removed_through_the_tools(banking: Banking):
    await connect(banking)
    tools = {t.name: t for t in build_banking_tools(banking, "UTC")}
    set_alert, remove = tools["set_bank_alert"], tools["remove_bank_alert"]
    made = await set_alert.handler(
        {"kind": "balance_below", "amount": 500, "account_id": "acc-1"}, ctx()
    )
    assert made["alert"]["kind"] == "balance_below" and made["alert"]["account"] == "Compte courant"
    made2 = await set_alert.handler({"kind": "incoming_transfer", "match": "ACME"}, ctx())
    assert made2["alert"]["amount"] is None and made2["alert"]["match"] == "ACME"
    listed = await tools["list_bank_alerts"].handler({}, ctx())
    assert [a["id"] for a in listed["alerts"]] == [made["alert"]["id"], made2["alert"]["id"]]
    assert await set_alert.describe({"kind": "expense_above", "amount": 100}) is not None

    for bad in (
        {"kind": "teleport", "amount": 1},
        {"kind": "expense_above"},
        {"kind": "expense_above", "amount": 0},
        {"kind": "incoming_transfer", "amount": -3},
        {"kind": "balance_above"},
        {"kind": "balance_below", "amount": 10, "account_id": "acc-9"},
        {"kind": "balance_below", "amount": 10, "match": "words"},
    ):
        with pytest.raises(ToolError):
            set_alert.vet(bad, ctx()) if bad[
                "kind"
            ] != "balance_below" or "match" not in bad else None
            await set_alert.handler(bad, ctx())

    with pytest.raises(ToolError):
        remove.vet({"alert_id": "ba_nothing"}, ctx())
    assert await remove.handler({"alert_id": made2["alert"]["id"]}, ctx()) == {
        "removed": made2["alert"]["id"]
    }
    with pytest.raises(ToolError):
        await remove.handler({"alert_id": made2["alert"]["id"]}, ctx())
    assert len(banking.alerts()) == 1


async def test_a_write_waits_for_the_user_after_a_read(banking: Banking):
    await connect(banking)
    registry = ToolRegistry(build_banking_tools(banking, "UTC"))
    context = ctx()
    context.tainted = True
    answer = await registry.run("set_bank_alert", {"kind": "balance_below", "amount": 100}, context)
    assert answer["status"] == "waiting_for_the_user"
    assert banking.alerts() == [] and len(context.conversation.proposals) == 1


async def test_the_sync_tells_each_catch_once(banking: Banking):
    await connect(banking)
    provider = banking.provider
    provider.balances_by_account["acc-1"] = 800
    provider.transactions_by_account["acc-1"] = [
        tx("old", -20, TODAY - timedelta(days=1), "OLD CARD"),
    ]
    banking.add_alert("balance_below", 500, "acc-1")
    banking.add_alert("incoming_transfer", 1000, None, "acme")
    banking.add_alert("incoming_transfer", None, None, "cpam")
    banking.add_alert("expense_above", 300)
    events: list[dict] = []

    async def heard(event: dict) -> None:
        events.append(event)

    banking.listeners.append(heard)

    # The first sync learns what is there and tells nothing of it, and keeps each balance.
    assert await banking.sync() == [] and banking.told == [] and banking.store.last_sync
    shown = banking.connections_json()[0]["accounts"][0]["balance"]
    assert shown["amount"] == 800 and shown["kind"] == "booked"
    provider.transactions_by_account["acc-1"] += [
        tx("pay", 2500, TODAY, "VIREMENT SALAIRE ACME", counterparty="ACME SA"),
        tx("small", 200, TODAY, "VIREMENT ACME"),
        tx("refund", 35.2, TODAY, "CPAM REMBOURSEMENT"),
        tx("tv", -699, TODAY, "CARTE DARTY", counterparty="Darty"),
        tx("pending", -900, TODAY, "CARTE", status="pending"),
    ]
    provider.balances_by_account["acc-1"] = 420
    told = await banking.sync()
    assert [e["kind"] for e in told] == [
        "balance_below",
        "incoming_transfer",
        "incoming_transfer",
        "expense_above",
    ]
    texts = [text for _title, text in banking.told]
    assert "420.00 EUR" in texts[0] and "500.00 EUR" in texts[0]
    assert "2,500.00 EUR" in texts[1] and "ACME SA" in texts[1]
    assert "35.20 EUR" in texts[2] and "699.00 EUR" in texts[3] and "Darty" in texts[3]
    assert len(events) == 4 and events[0]["account"] == "Compte courant"
    # Nothing twice: the same movements and the same low balance stay quiet.
    assert await banking.sync() == []
    # The balance back over the amount re-arms the rule; under again, it is told again.
    provider.balances_by_account["acc-1"] = 600
    assert await banking.sync() == []
    provider.balances_by_account["acc-1"] = 100
    assert [e["kind"] for e in await banking.sync()] == ["balance_below"]
    rule = banking.alerts()[0]
    assert rule.fired == 2 and rule.last_fired
    # A muted rule stays quiet; a failing account does not stop the others.
    banking.mute_alert(rule.id, True)
    provider.balances_by_account["acc-1"] = 50
    provider.transactions_by_account["acc-1"].append(tx("tv2", -800, TODAY, "CARTE FNAC"))
    assert [e["kind"] for e in await banking.sync()] == ["expense_above"]
    assert "FR76" not in json.dumps(banking.told) and "sess-ok" not in json.dumps(banking.told)


@pytest.mark.parametrize(
    ("kind", "amount", "quiet", "caught"),
    [
        ("balance_below", 50, 50.01, 50),
        ("balance_below", 0, 0.01, 0),
        ("balance_below", -200, -199.99, -200),
        ("balance_above", 1000, 999.99, 1000),
    ],
)
async def test_a_balance_alert_includes_its_amount(
    banking: Banking, kind: str, amount: float, quiet: float, caught: float
):
    await connect(banking)
    tools = {t.name: t for t in build_banking_tools(banking, "UTC")}
    alert = {"kind": kind, "amount": amount, "account_id": "acc-1"}
    tools["set_bank_alert"].vet(alert, ctx())
    await tools["set_bank_alert"].handler(alert, ctx())
    banking.provider.balances_by_account["acc-1"] = quiet
    assert await banking.sync() == []
    banking.provider.balances_by_account["acc-1"] = caught
    assert [e["kind"] for e in await banking.sync()] == [kind]


async def test_what_the_sync_saw_survives_a_restart(banking: Banking, tmp_path: Path):
    await connect(banking)
    banking.provider.transactions_by_account["acc-1"] = [tx("a", 10, TODAY, "A")]
    banking.add_alert("incoming_transfer", None)
    await banking.sync()
    again = BankStore(tmp_path / "banking.json", banking_key(banking))
    assert again.seen["acc-1"] == ["a"] and len(again.alerts) == 1 and again.last_sync
    await banking.remove(banking.store.connections[0]["id"])
    assert "acc-1" not in banking.store.seen


async def test_a_renewal_keeps_what_was_kept_under_the_old_account_ids(banking: Banking):
    provider = banking.provider
    flow = await banking.start("Crédit Agricole Normandie", "FR", "business")
    await banking.callback(flow.authorize_url.split("state=")[1], "ok", "")
    connection_id = flow.connection_id
    provider.transactions_by_account["acc-1"] = [tx("a", 10, TODAY, "A")]
    provider.balances_by_account["acc-1"] = 100
    bound = banking.add_alert("balance_below", 500, "acc-1")
    banking.add_alert("incoming_transfer", None)
    assert [e["kind"] for e in await banking.sync()] == ["balance_below"]

    async def finish(code: str) -> Consent:
        return Consent(
            f"sess-{code}",
            datetime.now(UTC) + timedelta(days=90),
            "authorized",
            [BankAccount("new-1", "Compte courant", "FR7612345678901234567890123", "EUR")],
        )

    provider.finish = finish
    provider.transactions_by_account["new-1"] = [
        tx("a", 10, TODAY, "A"),
        tx("b", 20, TODAY, "B"),
    ]
    provider.balances_by_account["new-1"] = 100
    flow = await banking.start("Crédit Agricole Normandie", "FR", renews=connection_id)
    assert provider.started[2] == "business"
    await banking.callback(flow.authorize_url.split("state=")[1], "two", "")

    assert banking.alerts()[0].account_id == "new-1"
    assert banking.connections_json()[0]["accounts"][0]["balance"]["amount"] == 100
    # Only the movement that arrived meanwhile: neither "a" nor the low balance again.
    assert [e["amount"] for e in await banking.sync()] == [20]

    shown = banking.alert_json(banking.alerts()[0])
    assert shown["account"] == "Compte courant" and shown["currency"] == "EUR"
    await banking.remove(connection_id)
    assert bound.id not in [a.id for a in banking.alerts()] and len(banking.alerts()) == 1


async def test_a_consent_never_asks_for_more_than_the_bank_allows(banking: Banking):
    banking.consent_days = 180

    async def days(bank: str) -> float:
        await banking.start(bank, "FR")
        return (banking.provider.started[3] - datetime.now(UTC)) / timedelta(days=1)

    assert 89.9 < await days("Crédit Agricole Normandie") < 90
    assert 179.9 < await days("Crédit Agricole Alpes Provence") < 180
    banking.provider.fail_banks = True
    assert 179.9 < await days("Crédit Agricole Normandie") <= 180


async def test_an_alert_that_cannot_be_told_does_not_stop_the_sync(banking: Banking):
    await connect(banking)
    await banking.sync()
    banking.add_alert("incoming_transfer", None)
    banking.provider.transactions_by_account["acc-1"] = [tx("a", 10, TODAY, "A")]

    async def broken(title: str, text: str) -> None:
        raise RuntimeError("no chat")

    banking.tell = broken
    assert len(await banking.sync()) == 1 and banking.store.seen["acc-1"] == ["a"]


def test_a_store_its_key_cannot_read_is_kept_aside(tmp_path: Path):
    path = tmp_path / "banking.json"
    BankStore(path, Fernet.generate_key().decode()).save()
    kept = path.read_bytes()
    BankStore(path, Fernet.generate_key().decode()).save()
    assert (tmp_path / "banking.unreadable").read_bytes() == kept


def test_a_wrong_key_turns_the_connector_off_instead_of_stopping_the_server(tmp_path: Path):
    def build(pem: str, store_key: str) -> Banking | None:
        settings = SimpleNamespace(
            banking_provider="enable_banking",
            banking_store_key=SecretStr(store_key),
            public_url="https://lineup.example.com",
            enable_banking_app_id="app-1",
            enable_banking_private_key=SecretStr(pem),
            enable_banking_url="https://api.example.com",
            data_dir=str(tmp_path),
            banking_consent_days=90,
            banking_sync_minutes=360,
            language="en",
            timezone="UTC",
        )
        return build_banking(settings, None)

    good = Fernet.generate_key().decode()
    assert build("not a key", good) is None
    assert build(PEM, "short") is None
    assert build(PEM, good) is not None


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


def _b64json(part: str) -> dict:
    return json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)))


@respx.mock
async def test_enable_banking_signs_requests_and_maps_answers():
    async with httpx.AsyncClient() as http:
        eb = EnableBanking(http, "app-1", PEM, "https://api.example.com")
        header, claims, _signature = eb.token(1_700_000_000).split(".")
        assert _b64json(header) == {"typ": "JWT", "alg": "RS256", "kid": "app-1"}
        body = _b64json(claims)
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
                            "identification_hash": "hash-1",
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
        assert consent.accounts[0].name == "Compte courant"
        assert consent.accounts[0].identification_hash == "hash-1"

        respx.get("https://api.example.com/sessions/s1").mock(
            return_value=httpx.Response(
                200, json={"status": "EXPIRED", "access": {"valid_until": "2026-01-01T00:00:00Z"}}
            )
        )
        assert (await eb.consent("s1")).status == "expired"
        respx.get("https://api.example.com/sessions/s2").mock(
            return_value=httpx.Response(
                200,
                json={
                    "status": "CLOSED",
                    "access": {"valid_until": "2027-01-01T00:00:00Z"},
                    "accounts": ["u1"],
                    "accounts_data": [{"uid": "u1", "identification_hash": "hash-1"}],
                },
            )
        )
        closed = await eb.consent("s2")
        assert closed.status == "revoked" and closed.accounts == []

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

        assert page.calls[1].request.url.params["date_from"] == "2026-11-01"

        # No entry_reference: transaction_id changes at each read, the id kept must not.
        def unreferenced(read: str) -> httpx.Response:
            coffee = {
                "transaction_amount": {"currency": "EUR", "amount": "2.50"},
                "credit_debit_indicator": "DBIT",
                "status": "BOOK",
                "booking_date": "2026-12-03",
                "remittance_information": ["COFFEE"],
            }
            return httpx.Response(
                200,
                json={
                    "transactions": [
                        {**coffee, "transaction_id": f"{read}-1"},
                        {**coffee, "transaction_id": f"{read}-2"},
                        {**coffee, "status": "RJCT"},
                        {**coffee, "status": "SCHD"},
                    ]
                },
            )

        page.side_effect = [unreferenced("first"), unreferenced("second")]
        first = await eb.transactions("u1", date(2026, 12, 1), date(2026, 12, 21))
        second = await eb.transactions("u1", date(2026, 12, 1), date(2026, 12, 21))
        assert [t.status for t in first] == ["booked", "booked", "pending"]
        assert [t.id for t in first] == [t.id for t in second]
        assert len({t.id for t in first}) == 3

        respx.delete("https://api.example.com/sessions/s1").mock(
            return_value=httpx.Response(
                401, json={"error": "EXPIRED_SESSION", "message": "Session expired"}
            )
        )
        with pytest.raises(ProviderError) as exc:
            await eb.revoke("s1")
        assert exc.value.status == 401 and "Session expired" in str(exc.value)
