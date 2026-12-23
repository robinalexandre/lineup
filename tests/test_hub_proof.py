"""The user's proof on the card of the action itself (hub_proof.py, docs/hub-api.md §2.12 and
§20.5): what runs, on which proof, and that a code reaches nothing but the check."""

from __future__ import annotations

import json
import logging
import time
from dataclasses import dataclass, field
from decimal import Decimal
from pathlib import Path
from types import SimpleNamespace
from typing import Any

import httpx
import pytest
import respx
from conftest import text_response, tool_response
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi import FastAPI
from test_hub_chat import Rig, _pair, rig, script  # noqa: F401 (rig is a fixture)
from test_nuki import API_URL, LOCKS, TOKEN, no_wait
from test_qonto import FakeQonto, connector
from test_qonto_transfers import ARGS, IBAN

from lineup_agent import hub_features, hub_messages, hub_proof, main
from lineup_agent.conversations import (
    TAPS_ONLY_CONVERSATION,
    Conversation,
    ConversationStore,
    Proposal,
)
from lineup_agent.i18n import strings
from lineup_agent.tools.base import ToolContext, ToolError, ToolRegistry, proof_cards
from lineup_agent.tools.car import SUCCEEDED, Car, build_car_tools
from lineup_agent.tools.nuki import Nuki, build_nuki_tools
from lineup_agent.tools.proposals import build_proposal_tools
from lineup_agent.tools.qonto_transfers import TransferRules, build_transfer_tools
from lineup_agent.tools.unlock_codes import MAX_WRONG_CODES, UnlockCodes, new_secret, totp

SECRET = new_secret()
PHRASE = "correct horse battery"
S = strings("en")
CARDS = {"cards": ["proof"]}


class Phone:
    """An iPhone's key: the private half never leaves this class."""

    def __init__(self) -> None:
        self.key = ec.generate_private_key(ec.SECP256R1())

    @property
    def public(self) -> str:
        point = self.key.public_key().public_bytes(
            serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint
        )
        return hub_proof.b64url(point)

    def sign(self, message: str) -> str:
        return hub_proof.b64url(self.key.sign(message.encode(), ec.ECDSA(hashes.SHA256())))


@dataclass
class Bench:
    rig: Rig
    codes: UnlockCodes
    door: respx.Route
    qonto: FakeQonto
    folder: Path
    now: SimpleNamespace
    given: list[str] = field(default_factory=list)

    def code(self) -> str:
        """The authenticator's next code, never one already given."""
        self.now.at += 30
        self.given.append(totp(SECRET, int(self.now.at // 30)))
        return self.given[-1]

    async def ask(self, *calls: tuple[str, dict], body: dict | None = None) -> dict | None:
        """A message whose request makes these calls; the last card shown, if any."""
        named = [(f"c{i}", name, args) for i, (name, args) in enumerate(calls)]
        script(self.rig.llm, tool_response(*named), text_response("Here you go."))
        body = {"text": "Please do it", **(CARDS if body is None else body)}
        answer = await self.rig.post("/chat/messages", body)
        assert answer.status_code == 202, answer.text
        await self.rig.finished(answer.json()["turn"]["id"])
        cards = [m for m in await self.rig.messages() if m["kind"] == "proposals"]
        return cards[-1] if cards else None

    async def ask_door(self) -> dict:
        card = await self.ask(("unlock_door", {"lock": "Front door"}))
        return card["items"][-1]

    async def ask_transfer(self, **changes: Any) -> dict:
        card = await self.ask(("bank_prepare_transfer", ARGS | changes))
        return card["items"][-1]

    async def options(self, item: dict, way: str = "code", token: str | None = None):
        body = {"thread": "lineup", "number": item["number"], "rev": item["rev"], "way": way}
        return await self.rig.post("/chat/proposals/proof", body, token)

    async def approve(self, item: dict, proof: Any = None, token: str | None = None, **headers):
        named = {"number": item["number"], "rev": item["rev"]}
        named |= {"proof": proof} if proof is not None else {}
        script(self.rig.llm, text_response("Done."))
        body = {"thread": "lineup", "items": [named]}
        answer = await self.rig.post("/chat/proposals/approve", body, token, **headers)
        await self.rig.idle()
        if answer.status_code != 200 or answer.headers.get("Idempotent-Replayed"):
            self.rig.llm._responses.clear()
        return answer

    async def status(self, item: dict) -> str:
        for message in await self.rig.messages():
            for shown in message.get("items") or []:
                if (shown["number"], shown["rev"]) == (item["number"], item["rev"]):
                    return shown["status"]
        raise AssertionError("no such card")

    async def me(self, token: str | None = None) -> str:
        return (await self.rig.get("/devices/me", token)).json()["device"]["id"]

    async def enroll(self, phone: Phone, token: str | None = None) -> httpx.Response:
        asked = await self.rig.post("/proof/device/options", {}, token)
        assert asked.status_code == 200, asked.text
        challenge = asked.json()["device"]["challenge"]
        signature = phone.sign(f"lineup-proof-enroll-v1\n{challenge}\n{await self.me(token)}")
        return await self.put_key(phone.public, signature, self.code(), token)

    async def put_key(self, public: str, signature: str, code: str, token: str | None = None):
        return await self.rig.client.put(
            "/hub/v1/proof/device",
            json={"public_key": public, "signature": signature, "code": code},
            headers=self.rig.headers(token),
        )

    async def signed(self, phone: Phone, item: dict, **changes: Any) -> dict[str, str]:
        """A proof by the device's key for a card, its message built as an app would."""
        asked = await self.options(item, "device")
        assert asked.status_code == 200, asked.text
        fields = {
            "challenge": asked.json()["device"]["challenge"],
            "device": await self.me(),
            "thread": "lineup",
            "number": item["number"],
            "rev": item["rev"],
        } | changes
        return {"signature": phone.sign("\n".join(["lineup-proof-v1", *map(str, fields.values())]))}


@pytest.fixture
async def bench(rig, tmp_path):  # noqa: F811
    now = SimpleNamespace(at=time.time())
    codes = UnlockCodes(
        tmp_path / "codes.json",
        SECRET,
        PHRASE,
        clock=lambda: now.at,
        draw=lambda n, k: [1, 2, 9],
    )
    rules = TransferRules(codes, tmp_path / "made.json", Decimal(1000), Decimal(1500))
    rig.app.state.unlock_codes = codes
    rig.app.include_router(hub_proof.router)
    with respx.mock(assert_all_called=False) as mock:
        mock.get(f"{API_URL}/smartlock").respond(json=LOCKS)
        door = mock.post(f"{API_URL}/smartlock/101/action").respond(204)
        async with httpx.AsyncClient() as http:
            tools = rig.session.agent.tools
            tools.extend(build_nuki_tools(Nuki(http, TOKEN), None, codes, wait=no_wait))
            tools.extend(build_transfer_tools([connector(http)], rules))
            qonto = FakeQonto(
                list_transactions={"transactions": []}, list_requests={"requests": []}
            )
            # FakeQonto registers its route on respx's own router; the bench has another.
            mock.post(url__regex=r"https://.*mcp.*").mock(side_effect=qonto._handle)
            yield Bench(rig, codes, door, qonto, tmp_path, now)
    respx.mock.clear()


# --- The card, and a code typed on it ---------------------------------------------------------


async def test_the_door_waits_on_its_card_and_opens_on_a_right_code_only(bench):
    item = await bench.ask_door()
    assert item["proof"]["kind"] == "door" and item["proof"]["action"] == S.proof_unlock
    assert "Front door" in item["proof"]["text"]
    assert item["proof"]["expires_at"].endswith("Z")
    said = [m for m in await bench.rig.messages() if m["role"] == "assistant"][0]["text"]
    assert said.endswith(S.waiting_for_proof)
    assert not bench.door.called

    asked = (await bench.options(item)).json()["question"]
    assert asked["authenticator"] is True and asked["letters"] == [1, 2, 9]
    assert asked["expires_at"].endswith("Z")

    refused = await bench.approve(item)
    assert (refused.status_code, refused.json()["code"]) == (409, "proof_required")
    wrong = await bench.approve(item, {"code": "abc"})
    assert (wrong.status_code, wrong.json()["code"]) == (403, "proof_refused")
    assert not bench.door.called and await bench.status(item) == "pending"

    done = await bench.approve(item, {"code": bench.code()})
    assert done.status_code == 200, done.text
    assert [d["number"] for d in done.json()["outcome"]["done"]] == [item["number"]]
    assert bench.door.call_count == 1 and await bench.status(item) == "done"

    again = await bench.approve(item, {"code": bench.code()})
    assert again.json()["code"] == "proposal_changed" and bench.door.call_count == 1


async def test_the_letters_asked_for_a_card_open_it(bench):
    item = await bench.ask_door()
    await bench.options(item)
    done = await bench.approve(item, {"code": "coh"})
    assert done.status_code == 403
    await bench.options(item)
    letters = "".join("correcthorsebattery"[p - 1] for p in (1, 2, 9))
    assert (await bench.approve(item, {"code": letters})).status_code == 200
    assert bench.door.call_count == 1


async def test_a_transfer_shows_whole_on_its_card_and_is_requested_on_the_proof(bench):
    item = await bench.ask_transfer()
    proof = item["proof"]
    assert proof["kind"] == "transfer" and proof["action"] == S.proof_transfer
    for shown in ("Example Hosting", "FR76 3000 6000 0112 3456 7890 189", "120.50 EUR", "INV-42"):
        assert shown in proof["text"]
    assert "\n" in proof["text"] and "\n" not in item["summary"]
    assert not bench.qonto.called("create_transfer_request")

    done = await bench.approve(item, {"code": bench.code()})
    assert done.status_code == 200, done.text
    note = done.json()["outcome"]["done"][0]["note"]
    assert note == S.qonto_transfer_requested.format(link="https://app.qonto.com")
    assert [c["credit_iban"] for c in bench.qonto.called("create_transfer_request")] == [IBAN]


async def test_a_code_typed_on_a_card_is_kept_nowhere(bench, caplog):
    caplog.set_level(logging.DEBUG)
    item = await bench.ask_transfer()
    wrong = "000000"
    assert (await bench.approve(item, {"code": wrong})).status_code == 403
    done = await bench.approve(item, {"code": bench.code()}, **{"Idempotency-Key": "go-1"})
    assert done.status_code == 200
    code = bench.given[-1]
    places = {
        "messages": json.dumps(await bench.rig.messages()),
        "model": json.dumps(bench.rig.llm.requests, default=str),
        "history": json.dumps(bench.rig.conv().messages, default=str),
        "log": caplog.text,
        "answer": done.text,
    }
    for name, text in places.items():
        assert code not in text and wrong not in text, name
    for path in bench.folder.rglob("*"):
        if path.is_file():
            assert code.encode() not in path.read_bytes(), path.name


async def test_the_replay_of_an_approval_hashes_no_code(bench):
    """The hash of a body holding a six-digit code would give the code back."""
    item = await bench.ask_door()
    key = {"Idempotency-Key": "go-1"}
    assert (await bench.approve(item, {"code": bench.code()}, **key)).status_code == 200
    replay = await bench.approve(item, {"code": "999999"}, **key)
    assert replay.headers["Idempotent-Replayed"] == "true" and bench.door.call_count == 1


async def test_wrong_codes_lock_every_way_to_type_one(bench):
    item = await bench.ask_door()
    for _ in range(MAX_WRONG_CODES - 1):
        await bench.options(item)
        assert (await bench.approve(item, {"code": "abc"})).status_code == 403
    await bench.options(item)
    last = await bench.approve(item, {"code": "abc"})
    assert (last.status_code, last.json()["code"]) == (429, "proof_blocked")
    assert int(last.headers["Retry-After"]) > 60
    assert (await bench.options(item)).status_code == 429
    assert (await bench.approve(item, {"code": bench.code()})).status_code == 429
    # The chat's lockout is the same one.
    with pytest.raises(ToolError, match="blocked"):
        bench.codes.check(bench.code())
    assert not bench.door.called


async def test_opening_another_card_spends_no_code(bench):
    transfer = await bench.ask_transfer()
    door = await bench.ask_door()
    await bench.options(transfer)
    await bench.options(door)
    current = totp(SECRET, int(bench.now.at // 30))
    assert (await bench.approve(door, {"code": current})).status_code == 200
    # Used once, whatever it opened.
    assert (await bench.approve(transfer, {"code": current})).status_code == 403
    assert not bench.qonto.called("create_transfer_request")


# --- One card, and no other -------------------------------------------------------------------


async def test_a_new_card_replaces_the_last_of_its_kind(bench):
    first = await bench.ask_transfer()
    second = await bench.ask_transfer(amount="999.00")
    assert await bench.status(first) == "replaced" and await bench.status(second) == "pending"
    gone = await bench.approve(first, {"code": bench.code()})
    assert (gone.status_code, gone.json()["code"]) == (409, "proposal_changed")
    mixed = {"number": second["number"], "rev": first["rev"]}
    assert (await bench.approve(mixed, {"code": bench.code()})).status_code == 409
    assert not bench.qonto.called("create_transfer_request")


async def test_a_transfer_prepared_from_an_older_app_drops_the_waiting_card(bench):
    item = await bench.ask_transfer()
    await bench.ask(("bank_prepare_transfer", ARGS | {"amount": "999.00"}), body={})
    assert await bench.status(item) == "expired"
    gone = await bench.approve(item, {"code": bench.code()})
    assert gone.json()["code"] == "proposal_changed"
    assert not bench.qonto.called("create_transfer_request")


async def test_two_cards_of_a_kind_in_one_request_leave_the_last(bench):
    card = await bench.ask(
        ("unlock_door", {"lock": "Front door"}), ("unlock_door", {"lock": "Garage"})
    )
    assert [("Garage" in i["summary"]) for i in card["items"]] == [True]


async def test_a_card_expires_within_minutes(bench):
    item = await bench.ask_door()
    (proposal,) = bench.rig.conv().proposals
    assert 290 <= proposal.expires_at - time.time() <= 300
    proposal.ends_at = time.time() - 1
    late = await bench.approve(item, {"code": bench.code()})
    assert late.json()["code"] == "proposal_changed" and not bench.door.called
    assert await bench.status(item) == "expired"


async def test_a_proven_action_is_approved_alone(bench):
    transfer, door = await bench.ask_transfer(), await bench.ask_door()
    items = [
        {"number": i["number"], "rev": i["rev"], "proof": {"code": bench.code()}}
        for i in (transfer, door)
    ]
    both = await bench.rig.post("/chat/proposals/approve", {"thread": "lineup", "items": items})
    assert both.status_code == 422
    del items[0]["proof"], items[1]["proof"]
    bare = await bench.rig.post("/chat/proposals/approve", {"thread": "lineup", "items": items})
    assert bare.json()["code"] == "proof_required" and not bench.door.called


@pytest.mark.parametrize(
    "proof", ["123456", {}, {"code": 123456}, {"code": "1", "signature": "x"}, {"face_id": True}]
)
async def test_a_proof_is_a_code_or_a_signature(bench, proof):
    item = await bench.ask_door()
    assert (await bench.approve(item, proof)).status_code == 422
    assert not bench.door.called


async def test_words_never_run_a_card(bench):
    await bench.ask_door()
    await bench.ask(("run_proposals", {"numbers": [1]}))
    await bench.ask(("unlock_door", {"lock": "Front door", "code": bench.code()}))
    assert not bench.door.called
    ctx = ToolContext(bench.rig.conv())
    ctx.tapped = True
    ctx.conversation.turn += 1
    (waiting,) = ctx.conversation.proposals
    result = await bench.rig.session.agent.tools.run(
        "run_proposals", {"numbers": [waiting.number]}, ctx
    )
    assert result["done"] == [] and "proves" in result["failed"][0]["error"]
    assert ctx.conversation.proposals == [waiting] and not bench.door.called


async def test_a_code_in_words_never_requests_a_transfer_where_cards_show(bench):
    await bench.ask_transfer()
    draft = bench.rig.conv().proposals[0].args["draft"]
    await bench.ask(("bank_request_transfer", {"draft": draft, "code": bench.code()}))
    refused = bench.rig.llm.requests[-1]["messages"][-1]["content"][0]
    assert refused["is_error"] and "card" in refused["content"]
    assert not bench.qonto.called("create_transfer_request")


# --- Face ID and Touch ID -----------------------------------------------------------------------


async def test_a_signature_by_the_devices_key_runs_its_card_once(bench):
    phone = Phone()
    assert (await bench.rig.get("/proof")).json()["device"]["enrolled"] is False
    enrolled = await bench.enroll(phone)
    assert enrolled.status_code == 200 and enrolled.json()["device"]["enrolled"] is True

    item = await bench.ask_door()
    proof = await bench.signed(phone, item)
    assert (await bench.approve(item, proof)).status_code == 200
    assert bench.door.call_count == 1
    assert (await bench.rig.get("/proof")).json()["device"]["last_used_at"]

    other = await bench.ask_door()
    assert (await bench.approve(other, proof)).status_code == 403
    assert bench.door.call_count == 1


async def test_a_signature_covers_one_exact_card_and_challenge(bench):
    phone = Phone()
    await bench.enroll(phone)
    item = await bench.ask_door()
    for changed in (
        {"rev": "0" * 16},
        {"number": item["number"] + 1},
        {"thread": "whatsapp"},
        {"device": "d_other"},
        {"challenge": "A" * 43},
    ):
        proof = await bench.signed(phone, item, **changed)
        assert (await bench.approve(item, proof)).json()["code"] == "proof_refused", changed
    # Someone else's key, then a right signature spent by a refusal before it.
    assert (await bench.approve(item, await bench.signed(Phone(), item))).status_code == 403
    good = await bench.signed(phone, item)
    assert (await bench.approve(item, {"signature": "AAAA"})).status_code == 403
    assert (await bench.approve(item, good)).status_code == 403
    assert not bench.door.called
    assert (await bench.approve(item, await bench.signed(phone, item))).status_code == 200


async def test_enrolling_takes_a_right_code_and_the_key_itself(bench):
    phone = Phone()

    async def attempt(signer: Phone, code: str) -> httpx.Response:
        asked = await bench.rig.post("/proof/device/options", {})
        challenge = asked.json()["device"]["challenge"]
        message = f"lineup-proof-enroll-v1\n{challenge}\n{await bench.me()}"
        return await bench.put_key(phone.public, signer.sign(message), code)

    assert (await attempt(phone, "abc")).status_code == 403
    assert (await attempt(Phone(), bench.code())).status_code == 403
    assert (await bench.put_key(phone.public, "AAAA", bench.code())).status_code == 403
    assert (await bench.put_key("AAAA", "AAAA", bench.code())).status_code == 422
    assert (await bench.rig.get("/proof")).json()["device"]["enrolled"] is False
    item = await bench.ask_door()
    refused = await bench.options(item, "device")
    assert (refused.status_code, refused.json()["code"]) == (409, "no_proof_key")


async def test_only_a_trusted_apple_app_enrolls(bench):
    hub = bench.rig.app.state.hub
    minted = hub.mint_code("app", None, "agent")
    browser = hub.pair(minted.code, None, "macos", None, None, "Browser", client="web")[1]
    minted = hub.mint_code("app", None, "agent", trusted=False)
    guest = hub.pair(minted.code, None, "ios", None, None, "Guest")[1]
    for token in (browser, guest):
        assert (await bench.rig.get("/proof", token)).json()["device"]["available"] is False
        assert (await bench.rig.post("/proof/device/options", {}, token)).status_code == 403
        assert (await bench.put_key("AAAA", "AAAA", "1", token)).status_code == 403
    # A browser still proves with a code.
    item = await bench.ask_door()
    done = await bench.approve(item, {"code": bench.code()}, browser)
    assert done.status_code == 200 and bench.door.call_count == 1


async def test_turning_it_off_or_unpairing_deletes_the_key(bench):
    phone, hub = Phone(), bench.rig.app.state.hub
    await bench.enroll(phone)
    me = await bench.me()
    item = await bench.ask_door()
    proof = await bench.signed(phone, item)
    gone = await bench.rig.client.delete("/hub/v1/proof/device", headers=bench.rig.headers())
    assert gone.status_code == 204 and hub.proof_key(me) is None
    assert (await bench.approve(item, proof)).status_code == 403 and not bench.door.called
    await bench.enroll(phone)
    assert hub.proof_key(me) is not None
    hub.revoke(me)
    assert hub.proof_key(me) is None and hub.set_proof_key(me, b"x") is False
    assert hub._db.execute("SELECT COUNT(*) FROM proof_keys").fetchone()[0] == 0


# --- Everywhere else, as before -----------------------------------------------------------------


@pytest.mark.parametrize("body", [{}, {"cards": []}, {"cards": ["another"]}])
async def test_an_app_that_draws_no_card_is_asked_in_the_chat(bench, body):
    assert await bench.ask(("unlock_door", {"lock": "Front door"}), body=body) is None
    asked = bench.rig.llm.requests[-1]["messages"][-1]["content"][0]["content"]
    assert "6-digit code" in asked and not bench.door.called
    await bench.ask(("unlock_door", {"lock": "Front door", "code": bench.code()}), body=body)
    assert bench.door.call_count == 1


async def test_a_message_from_a_locked_device_gets_no_card(bench):
    assert (
        await bench.ask(
            ("unlock_door", {"lock": "Front door"}), body={"cards": ["proof"], "locked": True}
        )
        is None
    )
    refused = bench.rig.llm.requests[-1]["messages"][-1]["content"][0]
    assert refused["is_error"] and "locked device" in refused["content"]
    assert not bench.door.called


@pytest.mark.parametrize("secret", [SECRET, ""])
async def test_apps_find_proof_cards_by_name_where_codes_are_set(monkeypatch, tmp_path, secret):
    monkeypatch.setattr(main, "open_chat", lambda *args, **kw: None)
    settings = main.Settings(
        _env_file=None,
        agent_api_token="t",
        llm_api_key="k",
        hub_enabled=True,
        data_dir=str(tmp_path),
        unlock_totp_secret=secret or None,
        unlock_phrase=None,
    )
    app = FastAPI()
    app.state.hub, app.state.hub_features = object(), set()
    async with httpx.AsyncClient() as http:
        main.start_app_chat(app, settings, http)
    assert ("proof_cards" in hub_features.listed(app)) is bool(secret)
    assert (app.state.unlock_codes is not None) is bool(secret)


async def test_cards_is_a_list_of_names(bench):
    answer = await bench.rig.post("/chat/messages", {"text": "Hi", "cards": "proof"})
    assert answer.status_code == 422


@pytest.mark.parametrize(
    ("conversation", "scheduled", "shows"),
    [
        (TAPS_ONLY_CONVERSATION, False, True),
        (TAPS_ONLY_CONVERSATION, True, False),
        ("chat-whatsapp", False, False),
        ("chat-telegram", False, False),
        ("voice", False, False),
    ],
)
def test_cards_show_in_the_apps_own_thread_only(conversation, scheduled, shows):
    token = proof_cards.set(True)
    try:
        ctx = ToolContext(Conversation(id=conversation), scheduled=scheduled)
    finally:
        proof_cards.reset(token)
    assert ctx.proof_cards is shows
    assert ToolContext(Conversation(id=TAPS_ONLY_CONVERSATION)).proof_cards is False


async def test_the_car_unlocks_on_its_card(tmp_path):
    class SamsCar(Car):
        unlocked = 0

        def can(self, capability):
            return True

        async def unlock(self):
            self.unlocked += 1
            return SUCCEEDED

    car, codes = SamsCar(), UnlockCodes(tmp_path / "codes.json", SECRET)
    tools = ToolRegistry(build_car_tools(car, name="the Audi", unlock_codes=codes))
    tools.extend(build_proposal_tools(tools))
    conv = Conversation(id=TAPS_ONLY_CONVERSATION, turn=1)
    token = proof_cards.set(True)
    try:
        ctx = ToolContext(conv)
    finally:
        proof_cards.reset(token)
    waiting = await tools.run("unlock_car", {"code": "123456"}, ctx)
    assert waiting["status"] == "waiting_for_the_users_proof" and car.unlocked == 0
    (proposal,) = conv.proposals
    assert proposal.proof == {"kind": "car", "action": "Unlock", "text": "Unlock the Audi"}
    assert proposal.args == {}
    # What read others' content still opens nothing, card or not.
    ctx.tainted = True
    with pytest.raises(ToolError, match="disabled"):
        await tools.run("unlock_car", {}, ctx)
    proposal.proved = True
    conv.mark_shown([proposal.number])
    conv.turn += 1
    go = ToolContext(conv)
    go.tapped = True
    await tools.run("run_proposals", {"numbers": [proposal.number]}, go)
    assert car.unlocked == 1


def test_a_card_is_never_saved_and_an_older_release_reads_the_rest(tmp_path):
    store = ConversationStore(3600)
    conv = store.get(TAPS_ONLY_CONVERSATION)
    conv.messages = [{"role": "user", "content": "Hi"}]
    conv.propose("send_email", {"to": "sam@example.com"}, "Send an email")
    conv.propose("unlock_door", {"lock": "101"}, "Unlock")
    conv.mark_shown([p.number for p in conv.proposals])
    conv.proposals[1].proof = {"kind": "door", "action": "Unlock", "text": "Unlock"}
    store.save(conv, tmp_path / "conversation.json")
    (kept,) = json.loads((tmp_path / "conversation.json").read_text())["proposals"]
    assert kept["tool"] == "send_email" and not {"proof", "ends_at", "proved"} & set(kept)
    assert Proposal(**kept).proof is None


@pytest.mark.parametrize("language", ["fr", "es", "zh"])
def test_a_refusal_speaks_the_users_language(language):
    english = hub_proof._refused().detail
    assert hub_messages.localize(english, language) != english
