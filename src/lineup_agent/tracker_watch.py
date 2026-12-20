"""A push when a followed Linear or Jira issue changes (docs/hub-api.md §37.1).

Every ``POLL_SECONDS`` the open issues of each followed team or project are read and compared
with what was seen last time, kept in ``tracker-seen.json`` in ``HUB_DIR``. A status that moved
or an assignee that changed is one ``issue.updated`` event, sent through the push center like
any other: the user's category, mutes and the confidential-work rule apply to it.

What is never news:

- the first read of a followed team or project (and of one followed again, or of an account
  resumed after a pause): it is the baseline;
- a change the user made from the app: ``own`` records the issue as the tracker answered the
  change, and a read that began before it is not compared;
- anything already seen after a restart: what was seen is on disk, and an event also carries
  an occurrence the push center remembers for a week.

An issue that leaves the open list was closed or moved: it is read once to say which, closed
ones are news. A tracker answering a full page may hide issues past it, so nothing is said
of the ones missing then.
"""

from __future__ import annotations

import asyncio
import json
import logging
from collections.abc import Callable
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import httpx

from lineup_agent import trackers
from lineup_agent.hub_cache import write_atomically
from lineup_agent.hub_push import Event, PushCenter
from lineup_agent.i18n import Strings
from lineup_agent.trackers import Issue, TrackerDown, TrackerRefused, TrackerStore

log = logging.getLogger(__name__)

STATE_FILE = "tracker-seen.json"
VERSION = 1
POLL_SECONDS = 300
MAX_EVENTS = 5
LOOKUPS = 10
SEEN_KEPT = 500
# The issue trackers' screen; an app that does not know the kind ignores the link.
LINK = "hub://trackers"


def utcnow() -> datetime:
    return datetime.now(UTC)


def _snapshot(issue: Issue) -> dict[str, str]:
    return {"status": issue.status, "assignee": issue.assignee}


class TrackerWatch:
    def __init__(
        self,
        store: TrackerStore,
        http: httpx.AsyncClient,
        push: Callable[[], PushCenter | None],
        strings: Strings,
        is_off: Callable[[], bool] = lambda: False,
        clock: Callable[[], datetime] = utcnow,
    ) -> None:
        self.store = store
        self.http = http
        self._push = push
        self.strings = strings
        self._is_off = is_off
        self._clock = clock
        self._file = Path(store.folder) / STATE_FILE
        # account id -> scope id -> issue ref -> what was seen
        self.seen: dict[str, dict[str, dict[str, dict[str, str]]]] = {}
        # (account id, ref) -> when the user changed it from the app, and to what
        self._own: dict[tuple[str, str], tuple[datetime, dict[str, str]]] = {}
        self._lock = asyncio.Lock()
        self._written = ""

    def load(self) -> None:
        try:
            found = json.loads(self._file.read_text())
        except FileNotFoundError:
            return
        except (OSError, ValueError) as exc:
            log.warning("the hub's %s is unreadable (%s): starting empty", STATE_FILE, exc)
            return
        accounts = found.get("accounts") if isinstance(found, dict) else None
        if (
            isinstance(found, dict)
            and found.get("version") == VERSION
            and isinstance(accounts, dict)
        ):
            self.seen = {
                a: scopes
                for a, scopes in accounts.items()
                if isinstance(a, str) and isinstance(scopes, dict)
            }
            self._written = json.dumps(self.seen, sort_keys=True)

    def _save(self) -> None:
        text = json.dumps(self.seen, sort_keys=True)
        if text != self._written:
            write_atomically(self._file, {"version": VERSION, "accounts": self.seen})
            self._written = text

    def own(self, account: str, issue: Issue | None) -> None:
        """The user changed this issue from the app: what the tracker answered is its state,
        not news. Nothing is recorded for an account not baselined yet."""
        if issue is None:
            return
        scopes = self.seen.get(account)
        if scopes is None:
            return
        snap = _snapshot(issue)
        self._own[(account, issue.ref)] = (self._clock(), snap)
        for refs in scopes.values():
            if issue.ref in refs:
                refs[issue.ref] = snap
        self._save()

    # --- A pass ----------------------------------------------------------------------------

    async def run_forever(self, interval: float = POLL_SECONDS) -> None:
        while True:
            await asyncio.sleep(interval)
            try:
                await self.check()
            except Exception:
                log.exception("Hub: the tracker watch failed")

    async def check(self) -> int:
        """One pass; answers how many events were sent."""
        async with self._lock:
            push = self._push()
            if push is None or not push.enabled or self._is_off():
                if self.seen:
                    self.seen = {}
                    self._own.clear()
                    self._save()
                return 0
            live = {
                a["id"]: a
                for a in self.store.accounts
                if not a.get("paused") and a.get("scopes") and self.store.has_token(a["id"])
            }
            for gone in [a for a in self.seen if a not in live]:
                del self.seen[gone]
            sent = 0
            for account in live.values():
                try:
                    sent += await self._account(push, account)
                except (TrackerDown, TrackerRefused) as exc:
                    if isinstance(exc, TrackerRefused) and exc.status in (401, 403):
                        self.store.update_account(account["id"], error="token_refused")
                    log.info("Hub: the tracker watch could not read %s: %s", account["id"], exc)
            self._save()
            return sent

    async def _account(self, push: PushCenter, account: dict[str, Any]) -> int:
        ident = account["id"]
        started = self._clock()
        scopes = {s["id"]: s for s in account["scopes"]}
        tracker = trackers.tracker(
            account["provider"],
            self.http,
            account["host"],
            self.store.token(ident),
            account.get("email") or "",
        )
        found = await tracker.issues(list(scopes))
        if account.get("error"):
            self.store.update_account(ident, error="")
        mine = self.seen.setdefault(ident, {})
        for stale in [s for s in mine if s not in scopes]:
            del mine[stale]
        by_scope: dict[str, list[Issue]] = {s: [] for s in scopes}
        for issue in found:
            if issue.scope in by_scope:
                by_scope[issue.scope].append(issue)
        # A full page may hide issues past it: an issue missing from it is not known to be gone.
        truncated = len(found) >= trackers.PAGE
        news: list[tuple[Issue, str, str]] = []
        lookups = LOOKUPS
        for scope_id, issues in by_scope.items():
            before = mine.get(scope_id)
            kept = {i.ref: _snapshot(i) for i in issues}
            if before is None:
                mine[scope_id] = dict(list(kept.items())[:SEEN_KEPT])
                continue
            for issue in issues:
                own = self._own_state(ident, issue, started)
                if own is not None:
                    kept[issue.ref] = own
                elif (old := before.get(issue.ref)) is not None:
                    if line := self._line(old, kept[issue.ref]):
                        news.append((issue, scopes[scope_id]["name"], line))
            for ref, old in before.items():
                if ref in kept:
                    continue
                if truncated or lookups == 0:
                    kept[ref] = old
                    continue
                lookups -= 1
                try:
                    issue, _ = await tracker.read(ref, text=False)
                except TrackerRefused:
                    continue
                except TrackerDown:
                    kept[ref] = old
                    continue
                if issue.category == "done" and self._own_state(ident, issue, started) is None:
                    if line := self._line(old, _snapshot(issue)):
                        news.append((issue, scopes[scope_id]["name"], line))
            # A change made from the app while this pass was waiting on the tracker.
            for (who, ref), (at, snap) in self._own.items():
                if who == ident and at >= started and ref in kept:
                    kept[ref] = snap
            mine[scope_id] = dict(list(kept.items())[:SEEN_KEPT])
        self._own = {k: v for k, v in self._own.items() if v[0] >= started}
        return self._send(push, account, news)

    def _own_state(self, account: str, issue: Issue, started: datetime) -> dict[str, str] | None:
        """What the user's own change left the issue as, while a read may still predate it
        or show just that."""
        found = self._own.get((account, issue.ref))
        if found is None:
            return None
        at, snap = found
        return snap if at >= started or _snapshot(issue) == snap else None

    def _line(self, old: dict[str, str], new: dict[str, str]) -> str:
        s = self.strings
        parts = []
        if new["status"] != old.get("status"):
            parts.append(s.hub_push_tracker_status.format(status=new["status"]))
        if new["assignee"] != old.get("assignee"):
            parts.append(
                s.hub_push_tracker_assigned.format(who=new["assignee"])
                if new["assignee"]
                else s.hub_push_tracker_unassigned
            )
        return " · ".join(parts)

    def _send(
        self, push: PushCenter, account: dict[str, Any], news: list[tuple[Issue, str, str]]
    ) -> int:
        sent = 0
        for issue, scope, line in news[:MAX_EVENTS]:
            space = push.space(
                "issue",
                {
                    "url": issue.url,
                    "key": issue.key,
                    "title": issue.title,
                    "scope": scope,
                    "host": account["host"],
                },
            )
            event = Event(
                kind="issue.updated",
                item_id=f"{account['id']}/{issue.ref}",
                space=space,
                title=issue.key,
                subtitle=issue.title,
                body=line,
                thread=f"tracker:{account['id']}",
                url=LINK,
                occurrence=f"{issue.status}|{issue.assignee}|{issue.updated}",
            )
            sent += push.notify(event) is not None
        if len(news) > MAX_EVENTS:
            more = len(news) - MAX_EVENTS
            push.notify(
                Event(
                    kind="issue.updated",
                    item_id=f"{account['id']}/more",
                    space=push.space("issue", {"host": account["host"]}),
                    title=account["label"],
                    body=self.strings.hub_push_tracker_more.format(n=more),
                    thread=f"tracker:{account['id']}",
                    url=LINK,
                    occurrence=news[MAX_EVENTS][0].updated + f"|{more}",
                )
            )
        return sent
