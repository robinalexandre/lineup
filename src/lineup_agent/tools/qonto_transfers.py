"""Transfer requests at Qonto, behind the proof that opens the door (docs/qonto.md).

Two tools per organisation named in ``QONTO_TRANSFERS``:

- ``<name>_prepare_transfer`` freezes one transfer on this server and sends nothing. The
  code writes it whole under the reply, warnings included, never the model.
- ``<name>_request_transfer`` takes that draft's id and the user's proof
  (tools/unlock_codes.py), never an amount or an IBAN, and creates a request in Qonto. The
  user approves it there with their own strong authentication: no money moves from here.

A proof counts for one draft: it is asked for that draft by name, only the conversation's
latest draft can be sent, only once it was shown, and only in a later message. So neither a
changed transfer nor one prepared in the same breath as the answer can use it. In the Lineup
app the draft waits on a card of its own, where the proof is given (hub_proof.py): the model
never sees the answer.
"""

from __future__ import annotations

import json
import logging
import re
import secrets
import time
from collections.abc import Callable
from dataclasses import dataclass, field, replace
from datetime import UTC, datetime
from decimal import Decimal, InvalidOperation
from pathlib import Path
from typing import Any

from lineup_agent.autonomy import counterparty_key
from lineup_agent.i18n import strings
from lineup_agent.tools.base import Tool, ToolContext, ToolError, park_for_proof
from lineup_agent.tools.connectors import Connector
from lineup_agent.tools.mcp_client import Unavailable, Unreachable
from lineup_agent.tools.qonto import Qonto, _day, _find
from lineup_agent.tools.unlock_codes import CODE_SCHEMA, UnlockCodes, write_private

log = logging.getLogger(__name__)

TRANSFER_ACTION = "transfer_draft"
APPROVE_AT = "https://app.qonto.com"
DRAFT_SECONDS = 15 * 60
DAY_SECONDS = 86400
KEEP_DAYS = 60
# The same amount to the same beneficiary within this many days may be one bill paid twice;
# shorter than a month, so a rent does not warn each time.
REPEAT_DAYS = 25
HISTORY = 100
MAX_TEXT = 140
_AMOUNT = re.compile(r"[0-9]{1,9}(\.[0-9]{1,2})?")
_IBAN = re.compile(r"[A-Z]{2}[0-9]{2}[A-Z0-9]{11,30}")


def bare_iban(value: Any) -> str:
    return re.sub(r"\s", "", str(value or "")).upper()


def checked_iban(value: Any) -> str:
    iban = bare_iban(value)
    if not _IBAN.fullmatch(iban):
        raise ToolError("This is not an IBAN. Read it again from the invoice, or ask the user.")
    digits = "".join(str(int(c, 36)) for c in iban[4:] + iban[:4])
    if int(digits) % 97 != 1:
        raise ToolError(
            "This IBAN's check digits are wrong: a character was misread or changed. Never "
            "correct it yourself: read it again from the invoice, or ask the user."
        )
    return iban


def checked_amount(value: Any) -> Decimal:
    text = str(value if value is not None else "").strip()
    if not _AMOUNT.fullmatch(text) or not Decimal(text):
        raise ToolError('amount is in euros with a dot, e.g. "1234.50", and above zero.')
    return Decimal(text).quantize(Decimal("0.01"))


def checked_text(value: Any, what: str) -> str:
    text = " ".join(str(value or "").split())
    if not text or len(text) > MAX_TEXT or not text.isprintable():
        raise ToolError(f"{what} is required: {MAX_TEXT} plain characters at most.")
    return text


def grouped(iban: str) -> str:
    return " ".join(iban[i : i + 4] for i in range(0, len(iban), 4))


def _moment(value: Any) -> float:
    try:
        moment = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError:
        return 0.0
    return (moment if moment.tzinfo else moment.replace(tzinfo=UTC)).timestamp()


def _same_amount(value: Any, amount: Decimal) -> bool:
    try:
        return Decimal(str(value)) == amount
    except InvalidOperation:
        return False


@dataclass(frozen=True)
class Draft:
    id: str
    organisation: str
    account: str
    debit_iban: str
    beneficiary: str
    iban: str
    amount: Decimal
    reference: str
    turn: int
    expires: float

    @property
    def purpose(self) -> str:
        """What the proof is asked for (UnlockCodes.ask)."""
        return f"transfer:{self.id}"


@dataclass(frozen=True)
class Payment:
    """A transfer already made or requested, as the warnings compare it."""

    name: str
    iban: str
    amount: Any
    reference: str
    at: float


@dataclass
class TransferRules:
    """What every organisation's transfers share: the proof, the limits, each
    conversation's draft (memory only) and the requests made, kept without their IBAN."""

    codes: UnlockCodes
    store: Path
    max_amount: Decimal
    daily_max: Decimal
    clock: Callable[[], float] = time.time
    drafts: dict[str, Draft] = field(default_factory=dict)

    def made(self) -> list[dict[str, Any]]:
        kept = json.loads(self.store.read_text())["requests"] if self.store.exists() else []
        return [r for r in kept if r["at"] > self.clock() - KEEP_DAYS * DAY_SECONDS]

    def check_limits(self, amount: Decimal) -> None:
        if amount > self.max_amount:
            raise ToolError(
                f"{amount} EUR is over the {self.max_amount} EUR the user allows per transfer "
                "request (QONTO_TRANSFER_MAX, on the server). Never split it: tell them to "
                "make this one in Qonto."
            )
        since = self.clock() - DAY_SECONDS
        today = sum((Decimal(r["amount"]) for r in self.made() if r["at"] > since), Decimal(0))
        if today + amount > self.daily_max:
            raise ToolError(
                f"With {today} EUR already requested in the last 24 hours, {amount} EUR goes "
                f"over the {self.daily_max} EUR the user allows a day "
                "(QONTO_TRANSFER_DAILY_MAX, on the server). Tell them."
            )

    def record(self, draft: Draft) -> None:
        entry = {
            "id": draft.id,
            "at": self.clock(),
            "organisation": draft.organisation,
            "beneficiary": counterparty_key(draft.beneficiary),
            "amount": str(draft.amount),
            "reference": draft.reference,
        }
        write_private(self.store, {"requests": [*self.made(), entry]})

    def forget(self, draft: Draft) -> None:
        write_private(self.store, {"requests": [r for r in self.made() if r["id"] != draft.id]})

    def keep(self, conversation: str, draft: Draft) -> None:
        now = self.clock()
        self.drafts = {k: d for k, d in self.drafts.items() if d.expires > now}
        self.drafts[conversation] = draft

    def shown(self, ctx: ToolContext, organisation: str, draft_id: str) -> Draft:
        """The conversation's draft, when it is the one named, still valid, and was shown to
        the user before the message this request answers, or proved on its card."""
        draft = self.drafts.get(ctx.conversation.id)
        if (
            draft is None
            or draft.id != draft_id
            or draft.organisation != organisation
            or draft.expires <= self.clock()
        ):
            raise ToolError(
                "This draft expired, was already used or was replaced: nothing was requested. "
                "Prepare the transfer again and let the user check it."
            )
        if ctx.proved:
            return draft
        if draft.id not in ctx.conversation.shown_transfers or ctx.conversation.turn <= draft.turn:
            raise ToolError(
                "The user has not seen this draft and its question yet: end your reply now, "
                "they check it and answer in their next message."
            )
        return draft


class Transfers:
    """One organisation's transfer requests."""

    # What a card in the app runs on the user's proof (build_transfer_tools).
    request_tool: Tool

    def __init__(self, qonto: Qonto, rules: TransferRules, language: str) -> None:
        self.q, self.rules = qonto, rules
        self._s = strings(language)

    async def _account(self, wanted: str) -> dict[str, Any]:
        # Qonto lists closed accounts and those linked from other banks too: neither can pay.
        accounts = [
            a
            for a in await self.q.bank_accounts()
            if a.get("iban")
            and a.get("status", "active") == "active"
            and not a.get("is_external_account")
        ]
        if wanted:
            accounts = [
                a
                for a in accounts
                if wanted == a["id"] or wanted.casefold() == str(a.get("name") or "").casefold()
            ]
            if len(accounts) != 1:
                raise ToolError("No single account by this name: give its id (list_bank_accounts).")
        if not accounts:
            raise ToolError(f"{self.q.label} has no account to pay from.")
        return next((a for a in accounts if a.get("main")), accounts[0])

    async def _paid(self) -> list[Payment]:
        """The latest transfers out of every account, pending ones included."""
        found = []
        for account in await self.q.bank_accounts():
            data = await self.q.call_json(
                "list_transactions",
                {
                    "bank_account_id": account["id"],
                    "side": "debit",
                    "operation_type": ["transfer"],
                    "status": ["pending", "completed"],
                    "sort_by": "emitted_at:desc",
                    "per_page": HISTORY,
                },
            )
            for t in _find(data, "transactions") or []:
                transfer = t.get("transfer") or {}
                found.append(
                    Payment(
                        counterparty_key(str(t.get("clean_counterparty_name") or t.get("label"))),
                        bare_iban(transfer.get("counterparty_account_number")),
                        t.get("amount"),
                        str(t.get("reference") or ""),
                        _moment(t.get("emitted_at") or t.get("settled_at")),
                    )
                )
        return sorted(found, key=lambda p: p.at, reverse=True)

    async def _waiting(self) -> list[Payment]:
        """The transfer requests waiting for an approval in Qonto."""
        data = await self.q.call_json(
            "list_requests",
            {
                "request_type": ["transfer"],
                "status": ["pending"],
                "sort_by": "created_at:desc",
                "per_page": HISTORY,
            },
        )
        return [
            Payment(
                counterparty_key(str(r.get("creditor_name") or "")),
                "",
                r.get("amount"),
                str(r.get("reference") or ""),
                _moment(r.get("created_at")),
            )
            for r in _find(data, "requests") or []
        ]

    def _date(self, at: float) -> str:
        return _day(datetime.fromtimestamp(at, UTC).date().isoformat(), self._s)

    def _iban_line(self, draft: Draft, paid: list[Payment] | None) -> str:
        s = self._s
        if paid is None:
            return s.qonto_transfer_unchecked
        same_name = [p for p in paid if p.iban and p.name == counterparty_key(draft.beneficiary)]
        if same_name and same_name[0].iban != draft.iban:
            return s.qonto_transfer_iban_changed.format(
                beneficiary=draft.beneficiary, end=same_name[0].iban[-4:]
            )
        if same_name:
            return s.qonto_transfer_iban_known.format(date=self._date(same_name[0].at))
        return s.qonto_transfer_iban_new.format(beneficiary=draft.beneficiary)

    def _repeat_line(self, draft: Draft, known: list[Payment]) -> str:
        name, recent = counterparty_key(draft.beneficiary), self.rules.clock() - REPEAT_DAYS * 86400
        for p in known:
            if not _same_amount(p.amount, draft.amount) or not (
                p.name == name or p.iban == draft.iban
            ):
                continue
            if p.at > recent or p.reference.casefold() == draft.reference.casefold():
                return self._s.qonto_transfer_repeat.format(
                    amount=draft.amount, beneficiary=draft.beneficiary, date=self._date(p.at)
                )
        return ""

    async def _shown(self, draft: Draft) -> str:
        paid: list[Payment] | None
        try:
            paid = await self._paid()
        except ToolError as exc:
            log.warning("Qonto %s: past transfers not read (%s)", self.q.name, type(exc).__name__)
            paid = None
        try:
            waiting = await self._waiting()
        except ToolError:
            # Listing requests needs a plan that has them; this server's own list remains.
            waiting = []
        own = [
            Payment(r["beneficiary"], "", r["amount"], r["reference"], r["at"])
            for r in self.rules.made()
            if r["organisation"] == self.q.name
        ]
        text = self._s.qonto_transfer_draft.format(
            label=self.q.label,
            account=f"{draft.account} ({draft.debit_iban[-4:]})",
            beneficiary=draft.beneficiary,
            iban=grouped(draft.iban),
            amount=draft.amount,
            reference=draft.reference,
        )
        lines = [
            text,
            self._iban_line(draft, paid),
            self._repeat_line(draft, [*own, *waiting, *(paid or [])]),
        ]
        return "\n".join(line for line in lines if line)

    async def prepare(self, args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        amount, iban = checked_amount(args.get("amount")), checked_iban(args.get("iban"))
        beneficiary = checked_text(args.get("beneficiary"), "beneficiary")
        reference = checked_text(args.get("reference"), "reference")
        self.rules.check_limits(amount)
        account = await self._account(str(args.get("account") or "").strip())
        draft = Draft(
            id=secrets.token_hex(4),
            organisation=self.q.name,
            account=str(account.get("name") or "?"),
            debit_iban=bare_iban(account["iban"]),
            beneficiary=beneficiary,
            iban=iban,
            amount=amount,
            reference=reference,
            turn=ctx.conversation.turn,
            expires=self.rules.clock() + DRAFT_SECONDS,
        )
        shown = await self._shown(draft)
        if ctx.proof_cards:
            self.rules.keep(ctx.conversation.id, draft)
            return await park_for_proof(
                self.request_tool,
                {"draft": draft.id},
                ctx,
                kind="transfer",
                action=self._s.proof_transfer,
                seconds=DRAFT_SECONDS,
                text=shown,
            )
        ask = self.rules.codes.ask(draft.purpose)
        self.rules.keep(ctx.conversation.id, draft)
        # A card of an earlier draft, from a newer app in the same thread, can't run any more.
        cards = [p for p in ctx.conversation.proposals if (p.proof or {}).get("kind") == "transfer"]
        ctx.conversation.decline(cards)
        # One draft at a time: an earlier one of this reply is neither shown nor usable.
        ctx.actions[:] = [a for a in ctx.actions if a.get("type") != TRANSFER_ACTION]
        ctx.actions.append({"type": TRANSFER_ACTION, "id": draft.id, "summary": shown})
        return {
            "draft": draft.id,
            "requested": False,
            "expires_in_minutes": DRAFT_SECONDS // 60,
            "ask": ask,
            "note": "Nothing was sent. The code writes the whole transfer and its warnings "
            "under your reply: don't repeat them, ask the user to check them, ask for the "
            "proof and stop.",
        }

    async def describe_request(self, args: dict[str, Any]) -> str:
        draft = next((d for d in self.rules.drafts.values() if d.id == args.get("draft")), None)
        if draft is None:
            raise ToolError("This draft expired or was replaced: prepare the transfer again.")
        return self._s.qonto_transfer_summary.format(
            label=self.q.label,
            amount=draft.amount,
            beneficiary=draft.beneficiary,
            iban=grouped(draft.iban),
        )

    async def request(self, args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        rules = self.rules
        if ctx.proof_cards and not ctx.proved:
            raise ToolError(
                "In this chat the user proves it is them on the transfer's card, never in "
                "words: point them to it, or prepare the transfer again if it expired."
            )
        draft = rules.shown(ctx, self.q.name, str(args.get("draft") or "").strip())
        rules.check_limits(draft.amount)
        if not ctx.proved:
            code = str(args.get("code") or "").strip()
            if not code:
                ask = rules.codes.ask(draft.purpose)
                # Answered from the next message only: this one may hold a code given for the
                # door.
                rules.keep(ctx.conversation.id, replace(draft, turn=ctx.conversation.turn))
                return {"requested": False, "ask": ask, "note": "Ask, then end your reply."}
            digits = "".join(code.split())
            if digits.isdigit() and digits not in "".join(filter(str.isalnum, ctx.own_words)):
                raise ToolError(
                    "This code is not in the user's message: ask them for the current one."
                )
            rules.codes.check(code, draft.purpose)
        # Used once, whatever happens next, and counted before it leaves: an answer lost on
        # the way must not make room for a second request.
        del rules.drafts[ctx.conversation.id]
        rules.record(draft)
        started = rules.clock()
        try:
            await self.q.call(
                "create_transfer_request",
                {
                    "amount": str(draft.amount),
                    "currency": "EUR",
                    "credit_iban": draft.iban,
                    "credit_account_name": draft.beneficiary,
                    "credit_account_currency": "EUR",
                    "debit_iban": draft.debit_iban,
                    "reference": draft.reference,
                    "note": draft.reference,
                },
            )
        except ToolError as exc:
            if not isinstance(exc, Unavailable) or isinstance(exc, Unreachable):
                rules.forget(draft)
                raise
            if not await self._arrived(draft, started):
                raise ToolError(
                    "Qonto's answer was lost: the request may or may not exist. Never try "
                    f"again by yourself: ask the user to look at their requests on {APPROVE_AT}."
                ) from exc
        log.info("Qonto %s: transfer request %s created", self.q.name, draft.id)
        return {
            "requested": True,
            "approve_at": APPROVE_AT,
            "card_note": self._s.qonto_transfer_requested.format(link=APPROVE_AT),
            "note": "No money was sent: the request waits for the user's approval in Qonto. "
            "Say so, with the link.",
        }

    async def _arrived(self, draft: Draft, started: float) -> bool:
        try:
            waiting = await self._waiting()
        except ToolError:
            return False
        name = counterparty_key(draft.beneficiary)
        return any(
            p.name == name and _same_amount(p.amount, draft.amount) and p.at > started - 60
            for p in waiting
        )


def build_transfer_tools(connectors: list[Connector], rules: TransferRules) -> list[Tool]:
    """The two tools of each Qonto connector given."""
    tools: list[Tool] = []
    for connector in connectors:
        transfers = Transfers(Qonto(connector), rules, connector.language)
        p, who = connector.name, f"{connector.label}, a Qonto business account"
        transfers.request_tool = Tool(
            name=f"{p}_request_transfer",
            description=(
                f"{who}: create in Qonto the request for the transfer the user just "
                "checked, once they prove it is them. Takes the draft's id and, as `code`, "
                "their answer. It sends no money: they approve the request in Qonto."
            ),
            input_schema={
                "type": "object",
                "properties": {"draft": {"type": "string"}, "code": CODE_SCHEMA},
                "required": ["draft"],
            },
            handler=transfers.request,
            describe=transfers.describe_request,
            needs_clean_turn=True,
            needs_user_request=True,
            never_park=True,
        )
        tools += [
            Tool(
                name=f"{p}_prepare_transfer",
                description=(
                    f"{who}: prepare one SEPA transfer in euros for the user to check. Sends "
                    "nothing: the server freezes it and shows it to them with its warnings, "
                    f"and returns the proof to ask for, then {p}_request_transfer. Only for a "
                    "payment the user asked for; copy the IBAN, amount and reference exactly "
                    "from the invoice or the user's words. Any change needs a new draft, "
                    "which replaces the last one."
                ),
                input_schema={
                    "type": "object",
                    "properties": {
                        "beneficiary": {"type": "string", "description": "Who is paid."},
                        "iban": {"type": "string"},
                        "amount": {"type": "string", "description": 'Euros, e.g. "1234.50".'},
                        "reference": {
                            "type": "string",
                            "description": "What the beneficiary sees: the invoice number.",
                        },
                        "account": {
                            "type": "string",
                            "description": "Account to pay from, its id or name; main if left out.",
                        },
                    },
                    "required": ["beneficiary", "iban", "amount", "reference"],
                },
                handler=transfers.prepare,
                needs_user_request=True,
                never_park=True,
                secret_args=frozenset({"iban"}),
            ),
            transfers.request_tool,
        ]
    return tools
