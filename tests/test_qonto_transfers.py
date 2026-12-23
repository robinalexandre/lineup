from __future__ import annotations

import json
from decimal import Decimal
from typing import Any

import httpx
import pytest
import respx
from test_qonto import FakeQonto, connector

from lineup_agent import main
from lineup_agent.conversations import Conversation
from lineup_agent.prompts import PromptConfig, build_system_prompt
from lineup_agent.tools import ToolContext, ToolError, ToolRegistry
from lineup_agent.tools.qonto_transfers import (
    DRAFT_SECONDS,
    TransferRules,
    build_transfer_tools,
    checked_amount,
    checked_iban,
)
from lineup_agent.tools.unlock_codes import MAX_WRONG_CODES, UnlockCodes, new_secret, totp

IBAN = "FR7630006000011234567890189"
OTHER_IBAN = "DE89370400440532013000"
ARGS = {
    "beneficiary": "Example Hosting",
    "iban": "FR76 3000 6000 0112 3456 7890 189",
    "amount": "120.50",
    "reference": "INV-42",
}
NOW = 1_795_800_000.0
SECRET = new_secret()


def paid(iban: str, amount: float = 80, at: str = "2026-09-01T08:00:00Z", **more: Any):
    return {
        "id": "t9",
        "clean_counterparty_name": "EXAMPLE hosting",
        "amount": amount,
        "reference": "INV-1",
        "emitted_at": at,
        "transfer": {"counterparty_account_number": iban},
    } | more


class Bench:
    """One conversation with an organisation's transfer tools, its clock and its codes."""

    def __init__(self, http, tmp_path, history: Any = (), **answers: Any) -> None:
        self.now = NOW
        self.server = FakeQonto(
            list_transactions={"transactions": list(history)},
            **{"list_requests": {"requests": []}, **answers},
        )
        self.codes = UnlockCodes(tmp_path / "codes.json", SECRET, clock=self.clock)
        self.rules = TransferRules(
            self.codes, tmp_path / "made.json", Decimal(1000), Decimal(1500), clock=self.clock
        )
        self.tools = ToolRegistry(build_transfer_tools([connector(http)], self.rules))
        self.conv = Conversation(id="chat", turn=1)
        self.reply = ""

    def clock(self) -> float:
        return self.now

    def ctx(self, **kw: Any) -> ToolContext:
        return ToolContext(self.conv, **kw)

    async def prepare(self, ctx: ToolContext | None = None, **changes: Any) -> dict[str, Any]:
        ctx = ctx or self.ctx(tainted=True)
        made = await self.tools.run("bank_prepare_transfer", ARGS | changes, ctx)
        self.reply = main.with_waiting("Check it.", ctx.actions, self.conv)
        return made

    def answer(self) -> str:
        self.conv.turn += 1
        self.now += 30
        return totp(SECRET, int(self.now // 30))

    def request(
        self, draft: str, code: str = "", ctx: ToolContext | None = None, said: str | None = None
    ):
        ctx = ctx or self.ctx()
        ctx.own_words = f"ok, {code}" if said is None else said
        return self.tools.run("bank_request_transfer", {"draft": draft, "code": code}, ctx)

    @property
    def created(self) -> list[dict[str, Any]]:
        return self.server.called("create_transfer_request")


@pytest.fixture
async def http():
    async with httpx.AsyncClient() as client:
        yield client


@pytest.mark.parametrize("bad", ["FR7630006000011234567890188", "hello", "", None])
def test_a_wrong_iban_is_refused(bad):
    with pytest.raises(ToolError):
        checked_iban(bad)


@pytest.mark.parametrize("bad", ["0", "0.00", "-5", "1,50", "1.505", "1e3", "NaN", "", None, "٣"])
def test_an_odd_amount_is_refused(bad):
    with pytest.raises(ToolError):
        checked_amount(bad)


@respx.mock
async def test_a_transfer_is_shown_whole_by_the_code_then_requested_on_the_proof(http, tmp_path):
    bench = Bench(http, tmp_path)
    made = await bench.prepare()
    assert "authenticator" in made["ask"] and not bench.created
    for shown in ("Example Hosting", "FR76 3000 6000 0112 3456 7890 189", "120.50 EUR", "INV-42"):
        assert shown in bench.reply
    assert "No earlier transfer to Example Hosting" in bench.reply

    done = await bench.request(made["draft"], bench.answer())
    assert done["requested"] and "No money was sent" in done["note"]
    assert bench.created == [
        {
            "amount": "120.50",
            "currency": "EUR",
            "credit_iban": IBAN,
            "credit_account_name": "Example Hosting",
            "credit_account_currency": "EUR",
            "debit_iban": "FR760000",
            "reference": "INV-42",
            "note": "INV-42",
        }
    ]
    kept = (tmp_path / "made.json").read_text()
    assert "INV-42" in kept and IBAN not in kept and IBAN[-4:] not in kept

    with pytest.raises(ToolError, match="already used"):
        await bench.request(made["draft"], bench.answer())
    assert len(bench.created) == 1


@respx.mock
async def test_without_a_right_answer_nothing_is_requested(http, tmp_path):
    bench = Bench(http, tmp_path)
    made = await bench.prepare()
    bench.conv.turn += 1
    assert (await bench.request(made["draft"]))["requested"] is False
    code = bench.answer()
    wrong = "000000" if code != "000000" else "111111"
    for _ in range(MAX_WRONG_CODES):
        with pytest.raises(ToolError):
            await bench.request(made["draft"], wrong)
    with pytest.raises(ToolError, match="blocked"):
        await bench.request(made["draft"], code)
    assert not bench.created


@respx.mock
async def test_an_answer_never_covers_another_or_a_changed_transfer(http, tmp_path):
    bench = Bench(http, tmp_path)
    first = await bench.prepare()
    code = bench.answer()
    # The message holding the answer: a transfer changed now was not seen by the user.
    changed = await bench.prepare(bench.ctx(), iban=OTHER_IBAN)
    with pytest.raises(ToolError, match="replaced"):
        await bench.request(first["draft"], code)
    with pytest.raises(ToolError, match="not seen"):
        await bench.request(changed["draft"], code)
    assert not bench.created


@respx.mock
async def test_a_draft_that_no_reply_listed_cannot_be_requested(http, tmp_path):
    bench = Bench(http, tmp_path)
    made = await bench.tools.run("bank_prepare_transfer", ARGS, bench.ctx())
    with pytest.raises(ToolError, match="not seen"):
        await bench.request(made["draft"], bench.answer())
    assert not bench.created


@respx.mock
async def test_a_draft_belongs_to_its_conversation_and_organisation_and_expires(http, tmp_path):
    bench = Bench(http, tmp_path)
    made = await bench.prepare()
    code = bench.answer()
    elsewhere = ToolContext(Conversation(id="other", turn=5))
    with pytest.raises(ToolError, match="expired"):
        await bench.request(made["draft"], code, elsewhere)
    other = ToolRegistry(build_transfer_tools([connector(http, "holding")], bench.rules))
    with pytest.raises(ToolError, match="expired"):
        await other.run(
            "holding_request_transfer", {"draft": made["draft"], "code": code}, bench.ctx()
        )
    bench.now += DRAFT_SECONDS
    with pytest.raises(ToolError, match="expired"):
        await bench.request(made["draft"], bench.answer())
    assert not bench.created


@respx.mock
async def test_an_answer_asked_for_the_door_sends_no_transfer(http, tmp_path):
    bench = Bench(http, tmp_path)
    made = await bench.prepare()
    bench.codes.ask()
    code = bench.answer()
    with pytest.raises(ToolError, match="something else"):
        await bench.request(made["draft"], code)
    # Asking again for the transfer does not turn the same message's code into its answer.
    await bench.request(made["draft"])
    with pytest.raises(ToolError, match="not seen"):
        await bench.request(made["draft"], code)
    assert not bench.created
    assert (await bench.request(made["draft"], bench.answer()))["requested"]


@respx.mock
async def test_a_code_the_user_did_not_just_write_is_refused(http, tmp_path):
    bench = Bench(http, tmp_path)
    made = await bench.prepare()
    code = bench.answer()
    with pytest.raises(ToolError, match="not in the user's message"):
        await bench.request(made["draft"], code, said="yes, go")
    spaced = f"{code[:3]} {code[3:]}"
    assert (await bench.request(made["draft"], code, said=f"yes: {spaced}"))["requested"]


@respx.mock
async def test_a_read_a_task_or_a_locked_device_never_requests(http, tmp_path):
    bench = Bench(http, tmp_path)
    made = await bench.prepare()
    code = bench.answer()
    locked = bench.ctx()
    locked.locked = True
    for ctx in (bench.ctx(tainted=True), bench.ctx(scheduled=True), locked):
        with pytest.raises(ToolError):
            await bench.request(made["draft"], code, ctx)
    locked = bench.ctx()
    locked.locked = True
    for ctx in (bench.ctx(scheduled=True), locked):
        with pytest.raises(ToolError):
            await bench.prepare(ctx)
    assert not bench.created and not bench.conv.proposals


@respx.mock
@pytest.mark.parametrize(
    ("history", "said"),
    [
        ([paid(IBAN)], "already paid"),
        ([paid(OTHER_IBAN)], "The IBAN changed"),
        # The latest one counts, whatever the order Qonto gives them in.
        ([paid(IBAN), paid(OTHER_IBAN, at="2026-10-01T08:00:00Z")], "The IBAN changed"),
        ([paid(IBAN, clean_counterparty_name="Someone Else")], "No earlier transfer"),
        (RuntimeError("down"), "could not be read"),
    ],
)
async def test_the_iban_is_compared_with_the_past_transfers(http, tmp_path, history, said):
    if isinstance(history, Exception):
        bench = Bench(http, tmp_path)
        bench.server.answers["list_transactions"] = history
    else:
        bench = Bench(http, tmp_path, history)
    await bench.prepare()
    assert said in bench.reply


@respx.mock
async def test_a_bill_paid_or_requested_twice_is_flagged(http, tmp_path):
    same_reference = Bench(http, tmp_path, [paid(IBAN, 120.5, reference="inv-42")])
    await same_reference.prepare()
    assert "is not the same bill" in same_reference.reply

    monthly = Bench(http, tmp_path, [paid(IBAN, 120.5)])
    await monthly.prepare()
    assert "same bill" not in monthly.reply

    request = {"creditor_name": "Example Hosting", "amount": "120.50", "created_at": "2026-11-27"}
    waiting = Bench(http, tmp_path, list_requests={"requests": [request]})
    await waiting.prepare()
    assert "is not the same bill" in waiting.reply


@respx.mock
async def test_only_an_active_account_of_the_organisation_pays(http, tmp_path):
    accounts = [
        {"id": "a1", "name": "Old", "iban": "FR01", "main": True, "status": "closed"},
        {"id": "a2", "name": "Elsewhere", "iban": "FR02", "is_external_account": True},
        {"id": "a3", "name": "Daily", "iban": "FR03", "status": "active"},
    ]
    bench = Bench(http, tmp_path, list_bank_accounts={"bank_accounts": accounts})
    await bench.prepare()
    assert "Daily (FR03)" in bench.reply
    for name in ("Old", "a2", "Unknown"):
        with pytest.raises(ToolError, match="No single account"):
            await bench.prepare(account=name)


@respx.mock
async def test_the_limits_hold_per_request_and_per_day(http, tmp_path):
    bench = Bench(http, tmp_path)
    with pytest.raises(ToolError, match="1000 EUR"):
        await bench.prepare(amount="1000.01")
    made = await bench.prepare(amount="1000")
    await bench.request(made["draft"], bench.answer())
    with pytest.raises(ToolError, match="1500 EUR"):
        await bench.prepare(amount="500.01")
    await bench.prepare(amount="500")
    bench.now += 86400
    await bench.prepare(amount="1000")


@respx.mock
async def test_a_refusal_leaves_the_day_free_and_a_lost_answer_does_not(http, tmp_path):
    refused = Bench(http, tmp_path, create_transfer_request=RuntimeError("IBAN refused"))
    made = await refused.prepare()
    with pytest.raises(ToolError, match="IBAN refused"):
        await refused.request(made["draft"], refused.answer())
    assert refused.rules.made() == []

    def lost(_: dict[str, Any]) -> None:
        raise httpx.ReadTimeout("late")

    bench = Bench(http, tmp_path / "lost", create_transfer_request=lost)
    made = await bench.prepare()
    with pytest.raises(ToolError, match="may or may not exist"):
        await bench.request(made["draft"], bench.answer())
    assert len(bench.created) == 1 and len(bench.rules.made()) == 1


@respx.mock
async def test_a_lost_answer_is_looked_up_among_the_pending_requests(http, tmp_path):
    def lost(_: dict[str, Any]) -> None:
        request = {"creditor_name": "Example Hosting", "amount": "120.50", "created_at": NOW_ISO}
        bench.server.answers["list_requests"] = {"requests": [request]}
        raise httpx.ReadTimeout("late")

    NOW_ISO = "2030-01-01T00:00:00Z"
    bench = Bench(http, tmp_path, create_transfer_request=lost)
    made = await bench.prepare()
    assert (await bench.request(made["draft"], bench.answer()))["requested"]
    assert len(bench.created) == 1


def test_the_tools_exist_only_for_the_organisations_named_and_with_unlock_codes(
    monkeypatch, tmp_path, caplog
):
    for name in ("ANTHROPIC_API_KEY", "LLM_PROVIDER", "UNLOCK_PHRASE", "UNLOCK_TOTP_SECRET"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AGENT_API_TOKEN", "secret-token")
    monkeypatch.setenv("LLM_API_KEY", "sk-test")
    monkeypatch.setenv("DATA_DIR", str(tmp_path))
    url = "https://mcp.qonto.com/mcp"
    servers = [{"name": n, "url": url, "token": "t"} for n in ("shop", "holding")]
    monkeypatch.setenv("MCP_SERVERS", json.dumps(servers))

    def names() -> set[str]:
        built = main.build_registry(main.Settings(_env_file=None), None, None, None).names()
        return {n for n in built if n.endswith("_transfer")}

    monkeypatch.setenv("UNLOCK_TOTP_SECRET", SECRET)
    assert names() == set()
    monkeypatch.setenv("QONTO_TRANSFERS", "shop")
    assert names() == {"shop_prepare_transfer", "shop_request_transfer"}
    monkeypatch.delenv("UNLOCK_TOTP_SECRET")
    assert names() == set() and "without unlock codes" in caplog.text


def test_the_prompt_speaks_of_transfers_only_where_they_exist():
    def prompt(*tools: str) -> str:
        cfg = PromptConfig(
            assistant_name="Nova",
            language="en",
            timezone="UTC",
            tools={"bank_read", "bank_invoice_pdf", "shop_invoice_pdf", *tools},
        )
        return " ".join(build_system_prompt(cfg).split())

    assert "_prepare_transfer" not in prompt()
    assert "asks for (bank): <name>_prepare_transfer" in prompt("bank_request_transfer")
