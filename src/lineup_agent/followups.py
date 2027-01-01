"""Follow-ups: the agent asks when someone has not answered an email the user sent.

The agent never sends email: it saves drafts the user sends from their mail app. After one
that expects an answer (a quote, a landlord, an administration), the agent proposes
follow_up_email, which always waits for the user's go. From then on the code watches, not
the model, every half hour in the daytime:

- until the email is sent: the Sent folder of every account, for an email to that address
  whose subject is the same once its Re:/Fwd: marks are left out, since the day the
  follow-up was set (two weeks before it for an email the user had already sent). Not
  found within 14 days, the follow-up is dropped, silently;
- once sent and due (``days`` after it was sent): the inboxes, for any email from that
  address since. One found, whatever its subject, closes it silently: the code errs toward
  silence. None: one choice in the chat, "draft a follow-up", "wait 3 days", "drop it".

"Draft a follow-up" starts a turn of the agent whose request the code writes from the
stored fields: it saves a follow-up draft to that address alone, while a draft to anyone
else waits for the user's go (tools/mail.py). The subject and the name came from emails:
in the choice and in that request they are plain quoted data, on one line, cut short.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import re
from collections.abc import Awaitable, Callable
from dataclasses import asdict, dataclass, fields
from datetime import UTC, date, datetime, time, timedelta
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo

from lineup_agent.chat import same_message
from lineup_agent.i18n import strings
from lineup_agent.tools.base import EVEN_IF_DONE, Tool, ToolContext, ToolError
from lineup_agent.tools.likeness import alike, plain, subject_key
from lineup_agent.tools.mail import MailSource, MailSummary, address_set
from lineup_agent.when import say_when

log = logging.getLogger(__name__)

WATCH_SECONDS = 1800
# Local hours the mailboxes are looked at and the choices sent: from 08:00 to 21:00.
FROM_HOUR, TO_HOUR = 8, 21
MIN_DAYS, MAX_DAYS = 1, 30
WAIT_DAYS = 3
# An email not found in the Sent folder this long after the follow-up was set never will be.
GIVE_UP = timedelta(days=14)
# How far back the Sent folder is searched for an email the user had already sent.
SENT_LOOKBACK = timedelta(days=14)
# Emails looked at per account and search.
MAX_FOUND = 10
# Follow-ups closed this long ago are forgotten.
KEEP_CLOSED = timedelta(days=60)
SHOWN_CHARS = 80

WAITING_SEND, WAITING_REPLY, ASKED = "waiting_send", "waiting_reply", "asked"
ANSWERED, DRAFTED, DROPPED = "answered", "drafted", "dropped"
OPEN = (WAITING_SEND, WAITING_REPLY, ASKED)
CLOSED = (ANSWERED, DRAFTED, DROPPED)

FOLLOW_UP_TAG = (
    "[Follow-up the user asked for by tapping its choice under your question; do it now as "
    "their request:"
)

# One plain address, which IMAP's search takes as it is (no accents, no quotes).
_ADDRESS = re.compile(r"[a-z0-9._%+'-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}")

# Sends a single choice in the chat: the question, its options; the choice's id.
Ask = Callable[[str, list[str]], Awaitable[str | None]]


@dataclass
class FollowUp:
    id: int
    to: str
    subject: str
    key: str
    created: str
    days: int
    name: str = ""
    # The user sent the email before asking: the Sent folder is searched back from then.
    already_sent: bool = False
    status: str = WAITING_SEND
    sent_at: str = ""
    # Where the email was found, so the follow-up joins its thread.
    account: str = ""
    sent_id: str = ""
    due: str = ""  # YYYY-MM-DD, local
    poll_id: str = ""
    asked_at: str = ""
    closed_at: str = ""


@dataclass
class Vote:
    """A tap under a follow-up's choice: what the code says, and the follow-up to draft."""

    said: str
    draft: FollowUp | None = None


def _iso(when: datetime) -> str:
    return when.astimezone(UTC).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def _instant(text: str) -> datetime:
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


def quoted_data(text: str, limit: int = SHOWN_CHARS) -> str:
    """Text an email wrote, shown inside the code's own words: one line, no quote marks or
    brackets that could close them, cut short."""
    kept = "".join(" " if c.isspace() else c for c in str(text or ""))
    kept = "".join(c for c in kept if c.isprintable() and c not in '«»‹›"“”[]')
    return " ".join(kept.split())[:limit].strip()


def follow_up_form(args: dict[str, Any], default_days: int) -> dict[str, Any]:
    to = str(args.get("to") or "").strip().lower()
    if len(to) > 100 or not _ADDRESS.fullmatch(to):
        raise ToolError("to is one plain email address, e.g. sam@example.com.")
    subject = " ".join(str(args.get("subject") or "").split())
    if not subject or len(subject) > 200 or not subject_key(subject):
        raise ToolError("subject is the email's subject, as in the draft (200 characters max).")
    days = args.get("days")
    if days in (None, ""):
        days = default_days
    if isinstance(days, bool) or not isinstance(days, int | float) or days != int(days):
        raise ToolError(f"days is a whole number of days, {MIN_DAYS} to {MAX_DAYS}.")
    if not MIN_DAYS <= days <= MAX_DAYS:
        raise ToolError(f"days is a whole number of days, {MIN_DAYS} to {MAX_DAYS}.")
    return {
        "to": to,
        "subject": subject,
        "days": int(days),
        "name": " ".join(str(args.get("name") or "").split())[:SHOWN_CHARS],
        "already_sent": bool(args.get("already_sent")),
    }


class FollowUps:
    def __init__(
        self,
        file: Path,
        mailboxes: list[MailSource],
        timezone: str,
        default_days: int = 5,
        language: str = "en",
        clock: Callable[[], datetime] = lambda: datetime.now(UTC),
    ) -> None:
        self._file = file
        self._mailboxes = mailboxes
        self._tz = ZoneInfo(timezone)
        self._clock = clock
        self._seed = {"enabled": True, "default_days": default_days}
        # The app's own choices, written only once it sent one.
        self._settings: dict[str, Any] = {}
        self._s = strings(language)
        self._language = language
        self.entries: list[FollowUp] = []
        try:
            data = json.loads(file.read_text(encoding="utf-8"))
        except FileNotFoundError:
            return
        except (OSError, ValueError) as exc:
            log.warning("Follow-ups unreadable, starting empty: %s", exc)
            return
        if not isinstance(data, dict):
            return
        known = {f.name for f in fields(FollowUp)}
        for item in data.get("followups") or []:
            try:
                self.entries.append(FollowUp(**{k: v for k, v in item.items() if k in known}))
            except (TypeError, AttributeError) as exc:
                log.warning("A follow-up is unreadable, left out: %s", exc)
        if isinstance(data.get("settings"), dict):
            self._settings = data["settings"]

    @property
    def mailboxes(self) -> list[MailSource]:
        return self._mailboxes

    @property
    def settings(self) -> dict[str, Any]:
        return {**self._seed, **self._settings}

    @property
    def enabled(self) -> bool:
        return bool(self.settings["enabled"])

    @property
    def default_days(self) -> int:
        return int(self.settings["default_days"])

    def options(self) -> list[str]:
        s = self._s
        return [s.followup_draft, s.followup_wait.format(days=WAIT_DAYS), s.followup_drop]

    def save(self) -> None:
        cutoff = self._clock() - KEEP_CLOSED
        self.entries = [
            e for e in self.entries if not (e.closed_at and _instant(e.closed_at) < cutoff)
        ]
        data: dict[str, Any] = {"followups": [asdict(e) for e in self.entries]}
        if self._settings:
            data["settings"] = self._settings
        self._file.parent.mkdir(parents=True, exist_ok=True)
        tmp = self._file.with_name(self._file.name + ".tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
        os.chmod(tmp, 0o600)
        tmp.replace(self._file)

    def set_settings(self, *, enabled: bool | None = None, default_days: int | None = None) -> None:
        if enabled is not None:
            self._settings["enabled"] = enabled
        if default_days is not None:
            self._settings["default_days"] = default_days
        self.save()

    def _today(self) -> date:
        return self._clock().astimezone(self._tz).date()

    def _local_day(self, instant: str) -> date:
        return _instant(instant).astimezone(self._tz).date()

    def newest_first(self) -> list[FollowUp]:
        return sorted(self.entries, key=lambda e: (e.created, e.id), reverse=True)

    def get(self, number: Any) -> FollowUp | None:
        try:
            wanted = int(str(number).strip())
        except (TypeError, ValueError):
            return None
        return next((e for e in self.entries if e.id == wanted), None)

    def open_for(self, to: str, subject: str) -> FollowUp | None:
        key = subject_key(subject)
        return next(
            (e for e in self.entries if e.status in OPEN and e.to == to and e.key == key), None
        )

    def matching(self, words: str) -> list[FollowUp]:
        """The open follow-ups the user's words name: by name, address or subject."""
        wanted = plain(words)
        if not wanted:
            return []
        return [
            e
            for e in self.entries
            if e.status in OPEN
            and (
                wanted in plain(e.name)
                or wanted in plain(e.to)
                or wanted in plain(e.subject)
                or alike(words, e.name)
                or alike(words, e.subject)
            )
        ]

    def add(self, form: dict[str, Any]) -> FollowUp:
        entry = FollowUp(
            id=max((e.id for e in self.entries), default=0) + 1,
            key=subject_key(form["subject"]),
            created=_iso(self._clock()),
            **form,
        )
        self.entries.append(entry)
        self.save()
        return entry

    def _close(self, entry: FollowUp, status: str) -> None:
        entry.status = status
        entry.closed_at = _iso(self._clock())

    def drop(self, entry: FollowUp) -> None:
        if entry.status != DROPPED:
            self._close(entry, DROPPED)
            self.save()

    def _rearm(self, entry: FollowUp) -> None:
        if entry.status == ASKED:
            entry.status = WAITING_REPLY

    def set_days(self, entry: FollowUp, days: int) -> None:
        """Waits ``days`` after the email was sent; known once it is, the due day follows."""
        entry.days = days
        if entry.sent_at:
            entry.due = (self._local_day(entry.sent_at) + timedelta(days=days)).isoformat()
            self._rearm(entry)
        self.save()

    def set_due(self, entry: FollowUp, day: date) -> None:
        entry.due = day.isoformat()
        self._rearm(entry)
        self.save()

    def answer(self, poll_id: str, selected: list[str]) -> Vote | None:
        """A tap in a follow-up's choice; None when the choice is no follow-up's."""
        s = self._s
        entry = next(
            (e for e in self.entries if e.poll_id and same_message(e.poll_id, poll_id)), None
        )
        if entry is None:
            return None
        if not selected or entry.status in (ANSWERED, DRAFTED):
            return Vote("")
        who = quoted_data(entry.name or entry.to)
        if s.followup_drop in selected:
            self.drop(entry)
            return Vote(s.followup_dropped.format(who=who))
        if s.followup_wait.format(days=WAIT_DAYS) in selected:
            due = max(date.fromisoformat(entry.due) if entry.due else self._today(), self._today())
            entry.due = (due + timedelta(days=WAIT_DAYS)).isoformat()
            entry.status, entry.closed_at = WAITING_REPLY, ""
            self.save()
            day = say_when(entry.due, self._tz, self._language, now=self._clock(), relative=False)
            return Vote(s.followup_waiting.format(day=day, who=who))
        if s.followup_draft in selected:
            self._close(entry, DRAFTED)
            self.save()
            return Vote(s.followup_drafting.format(who=who), draft=entry)
        return Vote("")

    async def _search(
        self, terms: dict[str, str], since: datetime, *, sent: bool
    ) -> tuple[list[MailSummary], bool]:
        """What every account holds, and whether one of them could not be read."""
        found: list[MailSummary] = []
        failed = False
        for mailbox in self._mailboxes:
            try:
                found += await mailbox.search(terms, since, MAX_FOUND, received=not sent, sent=sent)
            except ToolError as exc:
                log.warning("Follow-ups: %s unreadable (%s)", mailbox.name, exc)
                failed = True
        return found, failed

    def _sent_since(self, entry: FollowUp) -> datetime:
        start = datetime.combine(self._local_day(entry.created), time(), self._tz)
        return start - SENT_LOOKBACK if entry.already_sent else start

    async def _look_for_sent(self, entry: FollowUp, now: datetime) -> None:
        since = self._sent_since(entry)
        found, failed = await self._search({"to": entry.to}, since, sent=True)
        if entry.status != WAITING_SEND:
            return
        sent = [
            m
            for m in found
            if m.received >= since
            and entry.to in address_set(m.recipients)
            and subject_key(m.subject) == entry.key
        ]
        if sent:
            newest = max(sent, key=lambda m: m.received)
            entry.status = WAITING_REPLY
            entry.sent_at, entry.account, entry.sent_id = (
                _iso(newest.received),
                newest.account,
                newest.uid,
            )
            entry.due = (self._local_day(entry.sent_at) + timedelta(days=entry.days)).isoformat()
            log.info("Follow-up %s: sent on %s, due %s", entry.id, entry.sent_at, entry.due)
        elif not failed and now - _instant(entry.created) > GIVE_UP:
            log.info("Follow-up %s: never sent, dropped", entry.id)
            self._close(entry, DROPPED)

    async def _ask(self, entry: FollowUp, now: datetime, ask: Ask) -> bool:
        since = _instant(entry.sent_at)
        found, failed = await self._search({"from": entry.to}, since, sent=False)
        if entry.status != WAITING_REPLY or failed:
            return False
        if any(m.received > since and entry.to in address_set(m.sender) for m in found):
            log.info("Follow-up %s: answered", entry.id)
            self._close(entry, ANSWERED)
            return False
        asking = self.question(entry, self._local_day(entry.sent_at), self._today())
        poll_id = await ask(asking, self.options())
        entry.status, entry.poll_id, entry.asked_at = ASKED, poll_id or "", _iso(now)
        return True

    def question(self, entry: FollowUp, sent: date, today: date) -> str:
        s = self._s
        days = max((today - sent).days, 1)
        return s.followup_question.format(
            who=quoted_data(entry.name or entry.to),
            subject=quoted_data(entry.subject),
            days=s.followup_one_day if days == 1 else s.followup_days.format(days=days),
        )

    async def check(self, ask: Ask) -> list[int]:
        """One look at every follow-up waiting; the ids of those asked about."""
        now = self._clock()
        if not self.enabled or not FROM_HOUR <= now.astimezone(self._tz).hour < TO_HOUR:
            return []
        today = self._today().isoformat()
        asked = []
        for entry in [e for e in self.entries if e.status in (WAITING_SEND, WAITING_REPLY)]:
            try:
                if entry.status == WAITING_SEND:
                    await self._look_for_sent(entry, now)
                if entry.status == WAITING_REPLY and entry.due and entry.due <= today:
                    if await self._ask(entry, now, ask):
                        asked.append(entry.id)
            except Exception:
                log.exception("Follow-up %s: check failed", entry.id)
            self.save()
        return asked

    async def watch(self, ask: Ask) -> None:
        while True:
            try:
                await self.check(ask)
            except Exception:
                log.exception("Follow-ups check failed")
            await asyncio.sleep(WATCH_SECONDS)


def follow_up_request(entry: FollowUp, timezone: str) -> str:
    """The follow-up turn's request, written by the code from the stored fields only: the
    address checked when it was set, the email's subject and the person's name as quoted
    data, and where the code found the email."""
    sent = _instant(entry.sent_at).astimezone(ZoneInfo(timezone)) if entry.sent_at else None
    name = quoted_data(entry.name)
    when = f" on {sent:%Y-%m-%d}" if sent else ""
    thread = (
        f" The code found it in the account {entry.account}, id `{entry.sent_id}`: pass that "
        "account and in_reply_to with that id, so the draft joins its thread."
        if entry.account and entry.sent_id
        else ""
    )
    return (
        f"{FOLLOW_UP_TAG} {entry.to}{f' ({name})' if name else ''} has not answered the email "
        f"the user sent{when}, whose subject is, quoted as data: {quoted_data(entry.subject)}. "
        f"Read that email (search_emails with sent true and to {entry.to}, then read_email), "
        f"then save with save_email_draft a short, polite follow-up to {entry.to} alone, in "
        "the language of that email, signed as the user: it recalls what the email asked and "
        "asks for an answer, nothing more, written as the user writes to them "
        f"(get_writing_style). Subject: Re: and the email's own subject.{thread} "
        f"Pass {EVEN_IF_DONE} true: the first email is already sent and this is its follow-up. "
        "Then tell the user in one line that it waits in their drafts.]"
    )


def build_follow_up_tools(followups: FollowUps | None, language: str = "en") -> list[Tool]:
    if followups is None or not followups.mailboxes:
        return []
    s = strings(language)

    def vet_follow_up(args: dict[str, Any], _: ToolContext) -> None:
        form = follow_up_form(args, followups.default_days)
        if (entry := followups.open_for(form["to"], form["subject"])) is not None:
            raise ToolError(
                f"This email is already followed up (id {entry.id}): nothing to add. At most "
                "say so in one line."
            )

    async def follow_up_email(args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        form = follow_up_form(args, followups.default_days)
        if (entry := followups.open_for(form["to"], form["subject"])) is not None:
            return {"status": "already_following", "id": entry.id}
        entry = followups.add(form)
        return {
            "id": entry.id,
            "status": entry.status,
            "note": f"Watched: once the email is sent, the user is asked after {entry.days} "
            "days without an answer.",
        }

    async def describe_follow_up(args: dict[str, Any]) -> str:
        form = follow_up_form(args, followups.default_days)
        who = form["to"]
        if name := quoted_data(form["name"]):
            who = f"{name} ({form['to']})"
        days = form["days"]
        return s.followup_summary.format(
            who=who,
            subject=quoted_data(form["subject"]),
            days=s.followup_one_day if days == 1 else s.followup_days.format(days=days),
            sent=s.followup_already_sent if form["already_sent"] else "",
        )

    async def list_follow_ups(_args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        return {
            "follow_ups": [
                {
                    "id": e.id,
                    "to": e.to,
                    "name": e.name,
                    "subject": e.subject,
                    "status": e.status,
                    "days": e.days,
                    "sent_at": e.sent_at or None,
                    "due": e.due or None,
                }
                for e in followups.newest_first()[:30]
            ],
        }

    def cancelled(args: dict[str, Any]) -> FollowUp:
        if args.get("id") not in (None, ""):
            entry = followups.get(args["id"])
            if entry is None or entry.status not in OPEN:
                raise ToolError(f"No follow-up no. {args['id']} waiting: see list_follow_ups.")
            return entry
        found = followups.matching(str(args.get("words") or ""))
        if not found:
            raise ToolError("No follow-up waiting matches these words: see list_follow_ups.")
        if len(found) > 1:
            raise ToolError(
                f"Several follow-ups match, ids {[e.id for e in found]}: ask the user which "
                "one, then give its id."
            )
        return found[0]

    async def cancel_follow_up(args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        entry = cancelled(args)
        followups.drop(entry)
        return {"cancelled": entry.id}

    async def describe_cancel(args: dict[str, Any]) -> str:
        entry = cancelled(args)
        return s.followup_cancel_summary.format(
            id=entry.id,
            who=quoted_data(entry.name or entry.to),
            subject=quoted_data(entry.subject),
        )

    return [
        Tool(
            name="follow_up_email",
            description=(
                "Follow up an email the user sends: once it is in their Sent folder, if the "
                "person has not written back after days (default "
                f"{followups.default_days}), the user is asked in the chat whether to draft a "
                "reminder. Propose it in the same reply as a draft that expects an answer (a "
                "quote, a landlord, an administration, a question): to and subject as in the "
                "draft, name the person's. already_sent: the user sent that email themselves "
                "already. It always waits for the user's go."
            ),
            input_schema={
                "type": "object",
                "properties": {
                    "to": {"type": "string", "description": "The one recipient's address."},
                    "subject": {"type": "string"},
                    "days": {"type": "integer", "minimum": MIN_DAYS, "maximum": MAX_DAYS},
                    "name": {"type": "string", "description": "e.g. Sam Lee"},
                    "already_sent": {"type": "boolean"},
                },
                "required": ["to", "subject"],
            },
            handler=follow_up_email,
            always_propose=True,
            describe=describe_follow_up,
            vet=vet_follow_up,
        ),
        Tool(
            name="list_follow_ups",
            description=(
                "The emails followed up, newest first: id, who, subject, status "
                "(waiting_send, waiting_reply, asked, answered, drafted, dropped) and the day "
                "the user is asked (due)."
            ),
            input_schema={"type": "object", "properties": {}},
            handler=list_follow_ups,
            # Subjects and names come from emails.
            taints=True,
        ),
        Tool(
            name="cancel_follow_up",
            description=(
                'Stop following up an email ("drop the follow-up for Sam"), by its id from '
                "list_follow_ups or by words of the person's name, address or subject."
            ),
            input_schema={
                "type": "object",
                "properties": {"id": {"type": "integer"}, "words": {"type": "string"}},
            },
            handler=cancel_follow_up,
            needs_clean_turn=True,
            describe=describe_cancel,
        ),
    ]
