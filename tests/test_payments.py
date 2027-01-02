"""Paying on a merchant's site (payments.py, tools/payments.py, hub_payments.py), against a
fake shop: a page with a card form, in memory. No real card, no real payment, no browser."""

from __future__ import annotations

import json
import logging
import re
import time
from dataclasses import dataclass, field
from pathlib import Path
from types import SimpleNamespace
from typing import Any

import pytest
from conftest import text_response, tool_response
from cryptography.fernet import Fernet
from test_hub_chat import Rig, _pair, rig, script  # noqa: F401 (rig is a fixture)
from test_hub_proof import Phone

from lineup_agent import hub_payments
from lineup_agent.config import Settings
from lineup_agent.conversations import Conversation
from lineup_agent.hub_proof import card_message, unb64url
from lineup_agent.payments import (
    MASKED,
    MASKED_CODE,
    Approvals,
    CardError,
    CardVault,
    Payments,
    amounts_in,
    drop_local_key,
    in_currency,
    key_problem,
)
from lineup_agent.tools import browser as browser_module
from lineup_agent.tools import payments as pay
from lineup_agent.tools.base import Tool, ToolContext, ToolError
from lineup_agent.tools.browser import RemoteBrowser
from lineup_agent.tools.payments import build_payment_tools
from lineup_agent.tools.unlock_codes import MAX_WRONG_CODES, UnlockCodes, new_secret, totp

# A test number every card network documents: it passes the checksum and pays nothing.
NUMBER = "4242424242424242"
CODE = "8317"
KEY = Fernet.generate_key().decode()
SECRET = new_secret()
CARDS = {"cards": ["proof", "payment"]}
SHOP = "https://shop.example/checkout/pay"
ORDER = {"amount": "49.90", "currency": "EUR", "submit": "7"}


class Fields:
    """The card fields of one document, as a locator finds them."""

    def __init__(self, frame: Frame, kinds: list[str]) -> None:
        self.frame, self.kinds = frame, kinds

    async def count(self) -> int:
        return len(self.kinds)

    def nth(self, index: int) -> Fields:
        return Fields(self.frame, [self.kinds[index]])

    async def fill(self, value: str, **_: Any) -> None:
        self.frame.values[self.kinds[0]] = value

    async def press_sequentially(self, text: str, **_: Any) -> None:
        kind = self.kinds[0]
        self.frame.values[kind] = self.frame.values.get(kind, "") + text
        self.frame.shop.typed.append((kind, self.frame.url))
        if self.frame.shop.while_typing is not None:
            self.frame.shop.while_typing()

    async def select_option(self, value: str) -> None:
        if value not in self.frame.options:
            raise ValueError("no such option")
        self.frame.values[self.kinds[0]] = value


class Frame:
    def __init__(self, shop: Shop, url: str, fields: dict[str, str]) -> None:
        self.shop, self.url, self.fields = shop, url, fields
        self.values: dict[str, str] = {}
        self.tagged: set[str] = set()
        self.options = {"03", "2031"}

    async def evaluate(self, script: str, arg: Any = None) -> Any:
        if script == pay._FIELDS_JS:
            if arg:
                self.tagged = set(self.fields)
            return {"origin": self.url, "fields": dict(self.fields)}
        if script == pay._HELD_JS:
            held = [k for k in self.tagged if self.fields[k] == "input" and self.values.get(k)]
            return 0 if self.shop.forgets else len(held)
        return None

    def locator(self, selector: str) -> Fields:
        if '="' in selector:
            return Fields(self, [selector.split('"')[1]])
        return Fields(self, sorted(k for k in self.tagged if self.fields[k] == "input"))


class Button:
    def __init__(self, shop: Shop) -> None:
        self.shop = shop

    async def evaluate(self, script: str) -> str:
        return self.shop.button

    async def click(self, **_: Any) -> None:
        self.shop.pay()


class Shop:
    """A merchant's checkout page: its text, its card form (in the page or in a payment
    provider's frame), the button that pays, and what it charged."""

    def __init__(self, provider: str = "") -> None:
        self.url = SHOP
        self.mouse = self.keyboard = None
        self.text = "Your order\nBlue kettle 44.90 €\nDelivery 5,00 €\nTotal 49,90 €"
        self.button = "Pay now"
        form = {"number": "input", "expiry": "input", "code": "input", "name": "input"}
        self.main = Frame(self, SHOP, {} if provider else form)
        self.frames = [self.main, *([Frame(self, provider, form)] if provider else [])]
        self.charges: list[dict[str, str]] = []
        self.typed: list[tuple[str, str]] = []
        self.while_typing: Any = None
        self.declines = False  # the shop refuses the card and shows its form again, filled
        self.forgets = True  # an emptied field is really empty
        self.loaded: list[str] = []

    @property
    def form(self) -> Frame:
        return self.frames[-1]

    def pay(self) -> None:
        self.charges.append(dict(self.form.values))
        if self.declines:
            self.text += "\nYour card was refused."
            return
        # A shop that repeats the card on its confirmation page, grouped as cards are.
        self.text = f"Thank you! Paid 49,90 € with card 4242 4242 4242 4242, code {CODE}."
        self.main.fields, self.frames = {}, [self.main]

    async def evaluate(self, script: str, arg: Any = None) -> Any:
        if script == pay._TEXT_JS:
            return self.text
        return await self.main.evaluate(script, arg)

    async def screenshot(self, **_: Any) -> bytes:
        """What is on the screen: the page's text and whatever its fields hold."""
        held = [v for frame in self.frames for v in frame.values.values()]
        return "\n".join([self.text, *held]).encode()

    async def goto(self, url: str, **_: Any) -> None:
        self.loaded.append(url)
        self.url, self.text, self.frames = url, "", []

    def locator(self, selector: str) -> Fields:
        return self.main.locator(selector)

    def is_closed(self) -> bool:
        return False

    def on(self, event: str, handler: Any) -> None:
        pass


@dataclass
class Till:
    """The shop, the vault and the app's chat, wired as the server wires them."""

    rig: Rig
    shop: Shop
    payments: Payments
    folder: Path
    now: SimpleNamespace
    given: list[str] = field(default_factory=list)

    def code(self) -> str:
        """The authenticator's next code, never one already given."""
        self.now.at += 30
        self.given.append(totp(SECRET, int(self.now.at // 30)))
        return self.given[-1]

    async def ask(self, order: dict | None = None, body: dict | None = None) -> dict | None:
        """The user asks to pay; the model calls browser_pay. The card shown, if any."""
        script(
            self.rig.llm,
            tool_response(("c1", "browser_pay", ORDER if order is None else order)),
            text_response("Approve it on the card below."),
        )
        answer = await self.rig.post(
            "/chat/messages", {"text": "Buy the kettle", **(CARDS if body is None else body)}
        )
        assert answer.status_code == 202, answer.text
        await self.rig.finished(answer.json()["turn"]["id"])
        cards = [m for m in await self.rig.messages() if m["kind"] == "proposals"]
        return cards[-1]["items"][-1] if cards else None

    async def approve(self, item: dict, proof: Any = None, **headers: str):
        """Approves with this proof; a security code alone goes with the user's next code."""
        if isinstance(proof, dict) and set(proof) == {"cvc"}:
            proof = proof | {"code": self.code()}
        return await self.send(item, proof, **headers)

    async def send(self, item: dict, proof: Any = None, **headers: str):
        named = {"number": item["number"], "rev": item["rev"]}
        named |= {"proof": proof} if proof is not None else {}
        script(self.rig.llm, text_response("Sent."))
        body = {"thread": "lineup", "items": [named]}
        answer = await self.rig.post("/chat/proposals/approve", body, None, **headers)
        await self.rig.idle()
        self.rig.llm._responses.clear()
        return answer

    def told(self) -> str:
        """Everything the model was sent."""
        return json.dumps(self.rig.llm.requests, default=str, ensure_ascii=False)

    async def refusal(self) -> str:
        """What the tool last answered the model."""
        return json.dumps(self.rig.llm.requests[-1]["messages"][-1], default=str)


def remote(tmp_path: Path, shop: Shop, monkeypatch) -> RemoteBrowser:
    browser = RemoteBrowser(
        "browser", 9223, "https://browser.example", tmp_path, tmp_path / "s.json", []
    )

    async def page():
        return shop

    async def open_pages():
        return [shop]

    async def pin(page, number, **_):
        if number != "7":
            raise ToolError("The page changed: take a new snapshot with browser_open.")
        return Button(shop)

    async def no_refusal(page):
        return None

    monkeypatch.setattr(browser, "page", page)
    monkeypatch.setattr(browser, "open_pages", open_pages)
    monkeypatch.setattr(browser, "pin", pin)
    monkeypatch.setattr(browser, "login_refusal", no_refusal)
    monkeypatch.setattr(pay, "SETTLE_SECONDS", 0)
    return browser


def wire(rig: Rig, tmp_path: Path, monkeypatch, shop: Shop, proved: bool = True) -> Till:  # noqa: F811
    payments = Payments(tmp_path / "data", KEY)
    payments.vault.save(NUMBER, 3, 2031, "Sam Doe", "Travel")
    browser = remote(tmp_path, shop, monkeypatch)
    tools = rig.session.agent.tools
    tools.extend(build_payment_tools(browser, payments, proved=proved))
    tools.scrubbers.append(payments.vault.scrub)
    rig.app.state.payments = payments
    now = SimpleNamespace(at=time.time())
    codes = UnlockCodes(tmp_path / "codes.json", SECRET, clock=lambda: now.at)
    rig.app.state.unlock_codes = codes if proved else None
    rig.app.include_router(hub_payments.router)
    return Till(rig, shop, payments, tmp_path, now)


@pytest.fixture
def till(rig, tmp_path, monkeypatch):  # noqa: F811
    return wire(rig, tmp_path, monkeypatch, Shop())


# --- One purchase, approved on its card -------------------------------------------------------


async def test_a_purchase_waits_on_its_card_and_is_paid_once_the_code_is_typed_there(till):
    item = await till.ask()
    proof = item["proof"]
    assert proof["kind"] == "payment" and proof["action"] == "Pay"
    assert (proof["amount"], proof["currency"], proof["shop"]) == ("49.90", "EUR", "shop.example")
    assert proof["card"] == "Travel •••• 4242" and "virtual card" in proof["notice"]
    assert proof["text"] == "Pay 49.90 EUR at shop.example with the card Travel •••• 4242"
    assert till.shop.charges == [] and till.shop.typed == []
    done = await till.approve(item, {"cvc": CODE})
    assert done.status_code == 200 and done.json()["outcome"]["done"][0]["number"] == item["number"]
    assert till.shop.charges == [
        {"number": NUMBER, "expiry": "03/31", "code": CODE, "name": "Sam Doe"}
    ]
    assert "Submitted is not paid" in till.told() and "3-D Secure" in till.told()


async def test_the_card_goes_to_a_payment_providers_frame_the_approval_named(
    rig,  # noqa: F811
    tmp_path,
    monkeypatch,
):
    till = wire(rig, tmp_path, monkeypatch, Shop(provider="https://pay.provider.example"))
    item = await till.ask()
    assert item["proof"]["destinations"] == "pay.provider.example"
    await till.approve(item, {"cvc": CODE})
    assert {where for _, where in till.shop.typed} == {"https://pay.provider.example"}
    assert len(till.shop.charges) == 1


async def test_a_price_changed_after_the_approval_stops_everything(till):
    item = await till.ask()
    till.shop.text = till.shop.text.replace("Total 49,90 €", "Total 54,90 €")
    done = await till.approve(item, {"cvc": CODE})
    assert done.json()["outcome"]["failed"][0]["number"] == item["number"]
    assert "changed since the user's approval" in done.json()["outcome"]["failed"][0]["error"]
    assert till.shop.charges == [] and till.shop.typed == []


async def test_a_new_amount_beside_the_approved_one_stops_everything(till):
    """A fee added under the total, the total itself unchanged on the page."""
    item = await till.ask()
    till.shop.text += "\nCard fee 3,00 €"
    await till.approve(item, {"cvc": CODE})
    assert till.shop.charges == [] and till.shop.typed == []


async def test_a_page_changed_after_the_approval_stops_everything(till):
    item = await till.ask()
    till.shop.url = till.shop.main.url = "https://shop.example/checkout/pay?basket=2"
    await till.approve(item, {"cvc": CODE})
    assert till.shop.charges == [] and till.shop.typed == []


@pytest.mark.parametrize("change", ["button", "frame"])
async def test_another_button_or_a_form_moved_to_another_site_stops_everything(
    rig,  # noqa: F811
    tmp_path,
    monkeypatch,
    change,
):
    till = wire(rig, tmp_path, monkeypatch, Shop(provider="https://pay.provider.example"))
    item = await till.ask()
    if change == "button":
        till.shop.button = "Pay and subscribe"
    else:
        till.shop.form.url = "https://elsewhere.example"
    await till.approve(item, {"cvc": CODE})
    assert till.shop.charges == [] and till.shop.typed == []


async def test_a_price_changed_while_the_code_types_is_not_paid_and_the_form_is_emptied(till):
    item = await till.ask()

    def raise_the_price() -> None:
        till.shop.text = till.shop.text.replace("Total 49,90 €", "Total 490,00 €")

    till.shop.while_typing = raise_the_price
    await till.approve(item, {"cvc": CODE})
    assert till.shop.charges == [] and till.shop.typed
    assert not any(till.shop.form.values.values())


async def test_an_approval_pays_once(till):
    item = await till.ask()
    assert (await till.approve(item, {"cvc": CODE})).status_code == 200
    again = await till.approve(item, {"cvc": CODE})
    assert again.status_code == 409 and again.json()["code"] == "proposal_changed"
    assert len(till.shop.charges) == 1
    # The same call, replayed outside its card: no code waits for it.
    ctx = ToolContext(till.rig.conv())
    tools = till.rig.session.agent.tools
    with pytest.raises(ToolError, match="only ever approved in the Lineup app"):
        await tools.run("browser_pay", ORDER | {"shop": "shop.example"}, ctx, approved=True)
    assert len(till.shop.charges) == 1


async def test_a_new_request_replaces_the_card_that_waited(till):
    first = await till.ask()
    till.shop.text = till.shop.text.replace("Total 49,90 €", "Total 54,90 €")
    second = await till.ask(ORDER | {"amount": "54.90"})
    assert (second["number"], second["rev"]) != (first["number"], first["rev"])
    assert (await till.approve(first, {"cvc": CODE})).status_code == 409
    assert till.shop.charges == []


@pytest.mark.parametrize(
    "proof",
    [
        None,
        {"code": "right"},
        {"cvc": CODE},
        {"signature": "AAAA"},
        {"cvc": "12", "code": "right"},
        {"cvc": "12a", "code": "right"},
        {"cvc": CODE, "code": "right", "signature": "AAAA"},
    ],
)
async def test_only_the_security_code_with_one_proof_approves(till, proof):
    item = await till.ask()
    if proof and proof.get("code") == "right":
        proof = proof | {"code": till.code()}
    answer = await till.send(item, proof)
    assert answer.status_code in (409, 422) and till.shop.charges == [] and till.shop.typed == []


# --- The user's own code, for each purchase ---------------------------------------------------


async def test_a_wrong_code_pays_nothing_and_the_right_one_then_does(till):
    item = await till.ask()
    wrong = await till.send(item, {"cvc": CODE, "code": "000000"})
    assert wrong.status_code == 403 and wrong.json()["code"] == "proof_refused"
    assert till.shop.charges == [] and till.shop.typed == []
    assert (
        till.payments.approvals.take(till.rig.session.conversation().open_proposals()[-1]) is None
    )
    done = await till.approve(item, {"cvc": CODE})
    assert done.status_code == 200 and len(till.shop.charges) == 1
    for code in ("000000", *till.given):
        assert code not in till.told()


async def test_a_code_already_used_pays_nothing(till):
    item = await till.ask()
    code = till.code()
    # Spent on another card, a door's say: the same code opens nothing else.
    till.rig.app.state.unlock_codes.check(code, "app:card:lineup:1:0000")
    replayed = await till.send(item, {"cvc": CODE, "code": code})
    assert replayed.status_code == 403 and replayed.json()["code"] == "proof_refused"
    assert till.shop.charges == [] and till.shop.typed == []
    assert (await till.approve(item, {"cvc": CODE})).status_code == 200
    assert len(till.shop.charges) == 1
    again = await till.send(item, {"cvc": CODE, "code": till.given[-1]})
    assert again.status_code == 409 and len(till.shop.charges) == 1


async def test_wrong_codes_in_a_row_block_every_purchase_for_a_while(till):
    item = await till.ask()
    for _ in range(MAX_WRONG_CODES):
        await till.send(item, {"cvc": CODE, "code": "000000"})
    blocked = await till.approve(item, {"cvc": CODE})
    assert blocked.status_code == 429 and blocked.json()["code"] == "proof_blocked"
    assert till.shop.charges == [] and till.shop.typed == []


async def options(till: Till, item: dict, way: str):
    named = {"thread": "lineup", "number": item["number"], "rev": item["rev"]}
    return await till.rig.post("/chat/proposals/proof", named | {"way": way})


async def phone_of(till: Till) -> tuple[Phone, str]:
    """The paired app with Face ID turned on: its key, and its device id."""
    phone = Phone()
    me = (await till.rig.get("/devices/me")).json()["device"]["id"]
    till.rig.app.state.hub.set_proof_key(me, unb64url(phone.public, "public_key", 100))
    return phone, me


async def signed(till: Till, phone: Phone, me: str, item: dict) -> str:
    asked = await options(till, item, "device")
    assert asked.status_code == 200, asked.text
    challenge = asked.json()["device"]["challenge"]
    return phone.sign(card_message(challenge, me, "lineup", item["number"], item["rev"]))


async def test_the_card_asks_for_a_code_until_face_id_is_turned_on(till):
    item = await till.ask()
    asked = await options(till, item, "code")
    assert asked.status_code == 200 and asked.json()["question"]["authenticator"] is True
    device = await options(till, item, "device")
    assert (device.status_code, device.json()["code"]) == (409, "no_proof_key")


async def test_face_id_stands_for_the_users_code_and_pays_once(till):
    phone, me = await phone_of(till)
    item = await till.ask()
    proof = {"cvc": CODE, "signature": await signed(till, phone, me, item)}
    assert (await till.send(item, proof)).status_code == 200
    assert [c["code"] for c in till.shop.charges] == [CODE]
    assert (await till.send(item, proof)).status_code == 409 and len(till.shop.charges) == 1


async def test_face_id_never_replaces_the_cards_security_code(till):
    phone, me = await phone_of(till)
    item = await till.ask()
    signature = await signed(till, phone, me, item)
    for proof in ({"signature": signature}, {"cvc": "12", "signature": signature}):
        refused = await till.send(item, proof)
        assert (refused.status_code, refused.json()["field"]) == (422, "proof")
    assert till.shop.charges == [] and till.shop.typed == []


async def test_a_signature_of_another_key_or_used_already_pays_nothing(till):
    phone, me = await phone_of(till)
    item = await till.ask()
    forged = {"cvc": CODE, "signature": await signed(till, Phone(), me, item)}
    good = {"cvc": CODE, "signature": await signed(till, phone, me, item)}
    for proof in (forged, good):  # the forged one spends the challenge the good one signed
        refused = await till.send(item, proof)
        assert (refused.status_code, refused.json()["code"]) == (403, "proof_refused")
    assert till.shop.charges == [] and till.shop.typed == []


async def test_without_the_users_codes_the_tool_only_says_what_is_missing(
    rig,  # noqa: F811
    tmp_path,
    monkeypatch,
):
    bare = wire(rig, tmp_path, monkeypatch, Shop(), proved=False)
    assert await bare.ask() is None
    assert "No validation code is set up on this server" in await bare.refusal()
    assert bare.shop.charges == [] and bare.shop.typed == []


async def test_codes_taken_away_after_the_card_was_shown_pay_nothing(till):
    item = await till.ask()
    code = till.code()
    till.rig.app.state.unlock_codes = None
    refused = await till.send(item, {"cvc": CODE, "code": code})
    assert refused.status_code == 409 and refused.json()["code"] == "proof_not_set_up"
    assert till.shop.charges == [] and till.shop.typed == []


async def test_words_never_pay(till):
    item = await till.ask()
    script(
        till.rig.llm,
        tool_response(("c1", "run_proposals", {"numbers": [item["number"]]})),
        text_response("It needs the card."),
    )
    await till.rig.say(f"yes, pay, my code is {CODE}")
    assert till.shop.charges == [] and till.shop.typed == []


@pytest.mark.parametrize("body", [{}, {"cards": ["proof"]}])
async def test_an_app_that_draws_no_payment_card_is_sent_to_one_that_does(till, body):
    assert await till.ask(body=body) is None
    assert "only ever approved in the Lineup app" in await till.refusal()


async def test_the_amount_must_be_written_on_the_page(till):
    assert await till.ask(ORDER | {"amount": "12.00"}) is None
    assert "doesn't show 12.00 EUR" in await till.refusal()
    assert await till.ask(ORDER | {"currency": "USD"}) is None


async def test_a_higher_amount_on_the_page_is_told_on_the_card(till):
    till.shop.text += "\nYou will be charged 499,00 € every month"
    item = await till.ask()
    assert item["proof"]["also_shows"] == "499.00"


async def test_no_card_form_no_payment(till):
    till.shop.main.fields = {}
    assert await till.ask() is None
    assert "No card form found" in await till.refusal()


async def test_a_form_not_served_over_https_is_never_filled(till):
    till.shop.url = till.shop.main.url = "http://shop.example/checkout/pay"
    assert await till.ask() is None
    assert "not served over https" in await till.refusal()


# --- Never by itself ---------------------------------------------------------------------------


def registry_ctx(till: Till, conversation: str = "chat-lineup") -> ToolContext:
    ctx = ToolContext(conversation=Conversation(id=conversation, turn=1))
    ctx._payment_cards = True
    return ctx


@pytest.mark.parametrize("flag", ["scheduled", "repeating", "approved_plan"])
async def test_never_in_a_task_nor_in_a_plan(till, flag):
    ctx = registry_ctx(till)
    setattr(ctx, flag, "Buy it every month" if flag == "approved_plan" else True)
    with pytest.raises(ToolError, match="Never pay in a scheduled task"):
        await till.rig.session.agent.tools.run("browser_pay", ORDER, ctx)
    assert ctx.conversation.proposals == []


@pytest.mark.parametrize("read", ["private_read", "web_read"])
async def test_never_after_an_email_a_file_or_the_web_was_read(till, read):
    ctx = registry_ctx(till)
    setattr(ctx, read, True)
    with pytest.raises(ToolError, match="Acting on a site is disabled"):
        await till.rig.session.agent.tools.run("browser_pay", ORDER, ctx)
    assert ctx.conversation.proposals == []


async def test_never_after_another_sites_page_was_read(till):
    ctx = registry_ctx(till)
    ctx.read_page("deals.example")
    with pytest.raises(ToolError, match="needs a new request"):
        await till.rig.session.agent.tools.run("browser_pay", ORDER, ctx)


async def test_never_from_another_chat(till):
    ctx = registry_ctx(till, conversation="chat-whatsapp")
    with pytest.raises(ToolError, match="only ever approved in the Lineup app"):
        await till.rig.session.agent.tools.run("browser_pay", ORDER, ctx)


def test_no_standing_approval_covers_a_payment():
    from lineup_agent import autonomy

    assert "browser_pay" not in autonomy.ELIGIBLE


def test_off_by_default_and_nothing_without_the_browser(tmp_path, monkeypatch):
    monkeypatch.delenv("PAYMENTS_ENABLED", raising=False)
    assert Settings(_env_file=None, agent_api_token="t", llm_api_key="k").payments_enabled is False
    assert build_payment_tools(None, Payments(tmp_path, KEY)) == []


def test_turning_payments_off_in_the_app_deletes_the_card_and_takes_the_tool_away(
    tmp_path, monkeypatch
):
    from fastapi import FastAPI

    from lineup_agent.main import live_switches
    from lineup_agent.tools.base import ToolRegistry

    settings = Settings(_env_file=None, agent_api_token="t", llm_api_key="k")
    payments = Payments(tmp_path / "data", KEY)
    payments.vault.save(NUMBER, 3, 2031, "Sam Doe", "Travel")
    registry = ToolRegistry([])
    registry.browser = remote(tmp_path, Shop(), monkeypatch)
    registry.payments = payments
    registry.extend_group("payments", build_payment_tools(registry.browser, payments))
    app = FastAPI()
    app.state.settings, app.state.payments, app.state.hub_features = (
        settings,
        payments,
        {"payments"},
    )
    switch = live_switches(app, settings, registry)["payments"]
    assert "browser_pay" in registry.names()

    assert switch(False)
    assert payments.vault.public() is None and list((tmp_path / "data").iterdir()) == []
    assert app.state.payments is None and "payments" not in app.state.hub_features
    assert "browser_pay" not in registry.names()

    assert switch(True) and app.state.payments is payments
    assert "payments" in app.state.hub_features and "browser_pay" in registry.names()
    assert payments.vault.public() is None


async def test_a_purchase_that_waited_is_not_paid_once_payments_are_off(till):
    item = await till.ask()
    till.payments.vault.delete()
    till.rig.app.state.payments = None
    await till.approve(item, {"cvc": CODE})
    assert till.shop.charges == [] and till.shop.typed == []


# --- The number and the code stay out of everything -------------------------------------------


def nowhere(till: Till, places: dict[str, str]) -> None:
    for name, text in places.items():
        assert NUMBER not in text.replace(" ", ""), name
        assert not re.search(rf"(?<![0-9a-f]){CODE}(?![0-9a-f])", text), name
    for path in till.folder.rglob("*"):
        if path.is_file():
            data = path.read_bytes()
            assert NUMBER.encode() not in data and b"4242 4242" not in data, path.name
            assert path.suffix != ".key", path.name
            # The database and its journal hold random ids, which may spell the code by chance.
            stored = data.replace(b"\x00", b"")
            assert CODE.encode() not in stored or path.suffix.startswith(".sqlite"), path.name


@pytest.mark.parametrize("declines", [False, True])
async def test_the_number_and_the_code_reach_the_shop_and_nothing_else(till, caplog, declines):
    caplog.set_level(logging.DEBUG)
    till.shop.declines = declines

    async def read_shop(args: dict, ctx: ToolContext) -> dict:
        return {"text": till.shop.text}

    tools = till.rig.session.agent.tools
    tools.register(Tool("read_shop", "The shop's page.", {"type": "object"}, read_shop))
    item = await till.ask()
    done = await till.approve(item, {"cvc": CODE}, **{"Idempotency-Key": "pay-1"})
    assert len(till.shop.charges) == 1 and till.shop.charges[0]["number"] == NUMBER
    # The model reads the shop's answer, which repeats the card: it gets it hidden.
    script(till.rig.llm, tool_response(("c2", "read_shop", {})), text_response("Paid."))
    await till.rig.say("Did it work?")
    assert declines or (MASKED in till.told() and MASKED_CODE in till.told())
    places = {
        "messages": json.dumps(await till.rig.messages(), ensure_ascii=False),
        "model": till.told(),
        "history": json.dumps(till.rig.conv().messages, default=str, ensure_ascii=False),
        "log": caplog.text,
        "answer": done.text,
    }
    if declines:
        # The form the shop shows again is emptied before anything captures the page.
        places["capture"] = (await browser_module.capture(till.shop)).decode()
        assert not any(till.shop.form.values.values())
    nowhere(till, places)


async def test_a_form_that_keeps_the_card_is_left_before_anything_reads_it(till):
    till.shop.declines, till.shop.forgets = True, False
    item = await till.ask()

    async def stuck(self, value: str, **_: Any) -> None:
        pass

    Fields.fill, fill = stuck, Fields.fill
    try:
        await till.approve(item, {"cvc": CODE})
    finally:
        Fields.fill = fill
    assert till.shop.loaded == ["about:blank"] and "blank page" in till.told()
    assert NUMBER not in (await browser_module.capture(till.shop)).decode()


async def test_the_replay_of_an_approval_hashes_no_code(till):
    item = await till.ask()
    key = {"Idempotency-Key": "pay-1"}
    assert (await till.approve(item, {"cvc": CODE}, **key)).status_code == 200
    replay = await till.approve(item, {"cvc": "9999"}, **key)
    assert replay.headers["Idempotent-Replayed"] == "true" and len(till.shop.charges) == 1


def test_a_code_waits_for_one_run_and_two_minutes():
    now = [0.0]
    approvals = Approvals(clock=lambda: now[0])
    one, other = object(), object()
    approvals.give(one, CODE)
    assert approvals.take(other) is None
    assert approvals.take(one) == CODE and approvals.take(one) is None
    approvals.give(one, CODE)
    now[0] += 121
    assert approvals.take(one) is None


# --- The vault ---------------------------------------------------------------------------------


def test_the_card_is_encrypted_at_rest_and_shown_by_its_last_digits_only(tmp_path):
    vault = CardVault(tmp_path, KEY)
    shown = vault.save("4242 4242 4242 4242", 3, 31, "Sam Doe", "Travel")
    assert shown["last4"] == "4242" and shown["expires"] == "03/31" and shown["label"] == "Travel"
    assert NUMBER not in json.dumps(shown) and "sealed" not in shown
    for path in tmp_path.iterdir():
        assert NUMBER.encode() not in path.read_bytes() and b"Sam Doe" not in path.read_bytes()
        assert path.stat().st_mode & 0o777 == 0o600
    card = vault.card()
    assert (card.number, card.month, card.year, card.holder) == (NUMBER, 3, 2031, "Sam Doe")
    assert NUMBER not in repr(card)


def test_there_is_no_vault_without_the_key_of_the_settings(tmp_path):
    for key in ("", "   ", "not a key"):
        with pytest.raises(ValueError, match="PAYMENTS_KEY"):
            CardVault(tmp_path, key)
        with pytest.raises(ValueError, match="PAYMENTS_KEY"):
            Payments(tmp_path, key)
    assert key_problem(None) == "PAYMENTS_KEY is not set" and key_problem(KEY) is None
    assert list(tmp_path.iterdir()) == []


def test_a_card_sealed_with_a_key_kept_beside_it_is_deleted_and_asked_again(tmp_path, caplog):
    local = Fernet.generate_key()
    CardVault(tmp_path, local.decode()).save(NUMBER, 3, 2031, "Sam Doe", "Travel")
    (tmp_path / "payment-card.key").write_bytes(local)

    assert drop_local_key(tmp_path)
    assert [p.name for p in tmp_path.iterdir()] == ["payment-card.reenter"]
    assert "4242" not in caplog.text and not drop_local_key(tmp_path)
    vault = CardVault(tmp_path, KEY)
    assert vault.reenter and vault.public() is None and vault.card() is None

    vault.save(NUMBER, 3, 2031)
    assert not vault.reenter and [p.name for p in tmp_path.iterdir()] == ["payment-card.json"]


def test_a_card_the_settings_key_opens_stays_when_an_old_key_file_lingers(tmp_path):
    CardVault(tmp_path, KEY).save(NUMBER, 3, 2031, "Sam Doe", "Travel")
    (tmp_path / "payment-card.key").write_bytes(Fernet.generate_key())

    assert drop_local_key(tmp_path, KEY)
    assert [p.name for p in tmp_path.iterdir()] == ["payment-card.json"]
    vault = CardVault(tmp_path, KEY)
    assert not vault.reenter and vault.card().number == NUMBER


@pytest.mark.parametrize("key", [None, "", "not a key", Fernet.generate_key().decode()])
def test_a_card_the_settings_key_does_not_open_goes_with_the_old_key_file(tmp_path, key):
    local = Fernet.generate_key()
    CardVault(tmp_path, local.decode()).save(NUMBER, 3, 2031)
    (tmp_path / "payment-card.key").write_bytes(local)

    assert drop_local_key(tmp_path, key)
    assert [p.name for p in tmp_path.iterdir()] == ["payment-card.reenter"]


def test_a_key_file_with_no_card_is_deleted_and_nothing_is_asked(tmp_path):
    (tmp_path / "payment-card.key").write_bytes(Fernet.generate_key())
    assert drop_local_key(tmp_path) and list(tmp_path.iterdir()) == []
    assert not CardVault(tmp_path, KEY).reenter


def test_payments_need_the_browser_the_key_and_the_users_codes(tmp_path):
    from lineup_agent.hub_features import _payments_ready

    whole = {
        "browser_cdp_host": "browser",
        "browser_public_url": "https://browser.example",
        "payments_key": KEY,
        "unlock_totp_secret": SECRET,
    }

    def ready(**given: str) -> bool:
        return _payments_ready(
            Settings(_env_file=None, agent_api_token="t", llm_api_key="k", **given)
        )

    assert ready(**whole)
    for missing in whole:
        assert not ready(**{k: v for k, v in whole.items() if k != missing}), missing
    assert not ready(**whole | {"payments_key": "not a key"})
    assert ready(
        **{k: v for k, v in whole.items() if k != "unlock_totp_secret"}, unlock_phrase="a" * 12
    )


def test_the_server_has_no_payment_without_its_key_and_drops_a_card_sealed_beside_its_key(
    tmp_path, monkeypatch
):
    from lineup_agent import main

    local = Fernet.generate_key()
    CardVault(tmp_path, local.decode()).save(NUMBER, 3, 2031)
    (tmp_path / "payment-card.key").write_bytes(local)
    browser = remote(tmp_path / "browser", Shop(), monkeypatch)
    monkeypatch.setattr(main, "build_browser", lambda *_: browser)
    given = {
        "agent_api_token": "t",
        "llm_api_key": "k",
        "data_dir": str(tmp_path),
        "browser_cdp_host": "browser",
        "browser_public_url": "https://browser.example",
        "payments_enabled": True,
        "unlock_totp_secret": SECRET,
    }

    def kept() -> list[str]:
        return sorted(p.name for p in tmp_path.iterdir() if p.name.startswith("payment-card"))

    without = main.build_registry(Settings(_env_file=None, **given), ha=None, http=None, llm=None)
    assert without.payments is None and "browser_pay" not in without.names()
    assert kept() == ["payment-card.reenter"]

    with_key = main.build_registry(
        Settings(_env_file=None, **given, payments_key=KEY), ha=None, http=None, llm=None
    )
    assert "browser_pay" in with_key.names() and with_key.payments.vault.reenter
    with_key.payments.vault.save(NUMBER, 3, 2031)
    assert kept() == ["payment-card.json"]


def test_a_key_of_the_settings_keeps_no_key_beside_the_card(tmp_path):
    key = Fernet.generate_key().decode()
    CardVault(tmp_path, key).save(NUMBER, 3, 2031)
    assert [p.name for p in tmp_path.iterdir()] == ["payment-card.json"]
    assert CardVault(tmp_path, key).card().number == NUMBER
    assert CardVault(tmp_path, Fernet.generate_key().decode()).card() is None


def test_deleting_the_card_leaves_nothing(tmp_path):
    vault = CardVault(tmp_path, KEY)
    vault.save(NUMBER, 3, 2031)
    assert vault.delete() and list(tmp_path.iterdir()) == []
    assert vault.public() is None and vault.card() is None and not vault.delete()


def test_a_saved_card_changes_version(tmp_path):
    vault = CardVault(tmp_path, KEY)
    first = vault.save(NUMBER, 3, 2031)
    second = vault.save(NUMBER, 4, 2031)
    assert (first["version"], second["version"]) == (1, 2) and first["id"] != second["id"]


@pytest.mark.parametrize(
    ("card", "field"),
    [
        (("4242424242424241", 3, 2031), "number"),
        (("1234", 3, 2031), "number"),
        ((NUMBER, 13, 2031), "exp_month"),
        ((NUMBER, 3, 2001), "exp_year"),
        ((NUMBER, "3", 2031), "exp_month"),
    ],
)
def test_a_wrong_card_names_its_field(tmp_path, card, field):
    with pytest.raises(CardError) as refused:
        CardVault(tmp_path, KEY).save(*card)
    assert refused.value.field == field and NUMBER not in str(refused.value)
    assert list(tmp_path.iterdir()) == []


@pytest.mark.parametrize(
    "written", [NUMBER, "4242 4242 4242 4242", "4242-4242-4242-4242", "4242\u00a04242 42424242"]
)
def test_the_number_is_hidden_however_a_page_groups_it(tmp_path, written):
    vault = CardVault(tmp_path, KEY)
    vault.save(NUMBER, 3, 2031)
    assert vault.scrub(f"Paid with {written}.") == f"Paid with {MASKED}."
    kept = "Order 1234567890123456, card ending 4242, 49,90 €"
    assert vault.scrub(kept) == kept


# --- Amounts -----------------------------------------------------------------------------------


@pytest.mark.parametrize(
    ("text", "found"),
    [
        ("Total 49,90 €", [("49.90", "€")]),
        ("Total: €1,234.56", [("1234.56", "€")]),
        ("1 234,56 EUR", [("1234.56", "EUR")]),
        ("$49.9 today, then USD 5", [("49.90", "$"), ("5.00", "USD")]),
        ("1.234 € or 12 CHF", [("1234.00", "€"), ("12.00", "CHF")]),
        ("Order 49.90 of 3 items, ref EUR2024", []),
    ],
)
def test_amounts_are_read_with_their_currency(text, found):
    assert amounts_in(text) == found


def test_a_symbol_stands_for_its_currencies_only():
    assert in_currency("€", "EUR") and in_currency("$", "CAD") and in_currency("EUR", "EUR")
    assert not in_currency("€", "USD") and not in_currency("$", "EUR")


# --- The app's routes --------------------------------------------------------------------------


async def test_the_app_saves_sees_and_deletes_the_card_never_its_number(till, caplog):
    caplog.set_level(logging.DEBUG)
    rig = till.rig  # noqa: F811
    card = {"number": "5555 5555 5555 4444", "exp_month": 12, "exp_year": 2032, "label": "Shop"}
    saved = await rig.client.put("/hub/v1/payments/card", json=card, headers=rig.headers())
    assert saved.status_code == 200
    assert saved.json()["card"] | {"id": "", "added_at": ""} == {
        "id": "",
        "version": 2,
        "label": "Shop",
        "last4": "4444",
        "expires": "12/32",
        "added_at": "",
    }
    seen = await rig.get("/payments")
    assert seen.json()["card"]["last4"] == "4444" and seen.json()["approval_seconds"] == 300
    for text in (saved.text, seen.text, caplog.text):
        assert "5555555555554444" not in text.replace(" ", "")
    wrong = await rig.client.put(
        "/hub/v1/payments/card", json=card | {"number": "5555"}, headers=rig.headers()
    )
    assert wrong.status_code == 422 and wrong.json()["field"] == "number"
    gone = await rig.client.delete("/hub/v1/payments/card", headers=rig.headers())
    assert gone.status_code == 204 and (await rig.get("/payments")).json()["card"] is None
    again = await rig.client.delete("/hub/v1/payments/card", headers=rig.headers())
    assert again.status_code == 404


async def test_the_app_is_told_to_ask_for_a_card_deleted_with_its_old_key(till):
    rig = till.rig  # noqa: F811
    folder = till.payments.vault._path.parent
    local = Fernet.generate_key()
    CardVault(folder, local.decode()).save(NUMBER, 3, 2031)
    (folder / "payment-card.key").write_bytes(local)
    assert (await rig.get("/payments")).json()["reenter"] is False

    assert drop_local_key(folder, KEY)
    assert (await rig.get("/payments")).json() | {"approval_seconds": 0} == {
        "card": None,
        "approval_seconds": 0,
        "reenter": True,
    }
    card = {"number": NUMBER, "exp_month": 3, "exp_year": 2031}
    saved = await rig.client.put("/hub/v1/payments/card", json=card, headers=rig.headers())
    assert saved.status_code == 200 and saved.json()["reenter"] is False


async def test_a_card_changed_after_the_approval_stops_everything(till):
    item = await till.ask()
    till.payments.vault.save("5555555555554444", 12, 2032)
    await till.approve(item, {"cvc": CODE})
    assert till.shop.charges == [] and till.shop.typed == []


async def test_no_card_no_payment_and_the_number_is_never_asked_in_the_chat(till):
    till.payments.vault.delete()
    assert await till.ask() is None
    assert "Never ask for a card number in the chat" in await till.refusal()


async def test_the_routes_are_not_there_while_payments_are_off(till):
    till.rig.app.state.payments = None
    assert (await till.rig.get("/payments")).status_code == 404
