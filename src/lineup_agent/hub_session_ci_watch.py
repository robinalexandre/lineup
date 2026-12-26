"""A session's pull request, watched (docs/hub-api.md §8.14).

Two things, both from what the dev activity already holds (no new poll of the hosts):

- the news of every PR a session works on (a check failed or passed, a review, a conflict,
  the merge or the close), kept as lines the transcript shows;
- a per-session switch, off by default and turned on only from a trusted device, that sends
  the session each failed check by itself in the default (ask-before-acting) mode, as the
  facts-and-quoted-log message of §8.5. It counts an attempt per send and the hub enforces the
  cap; past it, or on a conflict, or when the message cannot be sent, it stops and pushes
  "needs you". It turns itself off when the PR merges or closes. Every automatic send and
  stop is listed on the session with its reason.

What a CI log or a review says is data: it is quoted in the message exactly as §8.5 quotes
it, and nothing here reads it as an instruction.
"""

from __future__ import annotations

import asyncio
import contextlib
import json
import logging
import sqlite3
import threading
from collections.abc import Callable, Iterable
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import TYPE_CHECKING, Any

from fastapi import APIRouter, FastAPI, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import hub_dev, hub_prs, hub_session_drafts, hub_session_prs
from lineup_agent.automations import TargetRefused
from lineup_agent.coding_agents import ACTS_UNASKED, agent_name
from lineup_agent.hub import ROUTE, AppDevice, HubError, invalid, not_found, read_json, respond
from lineup_agent.hub_passkeys import positions_refusal
from lineup_agent.hub_push import APPROVED_VOTES, CHANGES_VOTES, Event
from lineup_agent.hub_sessions import SessionStore, clean_line

if TYPE_CHECKING:
    from lineup_agent.hub_cache import Change

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

DB_FILE = "session_ci_watch.sqlite"
DEFAULT_ATTEMPTS = 2
MAX_ATTEMPTS = 5
# The mode of every automatic message: the agent asks before it edits or runs anything. Those
# that do not (ACTS_UNASKED) are sent none.
MODE = "default"
CHECK_SECONDS = 60.0
KEEP_DAYS = 30
EVENTS_SHOWN = 200
TEXT = 200
NO_REASON = None
# Why a switch turned itself off, as the apps name it.
STOPS = (
    "cap_reached",
    "conflict",
    "merged",
    "closed",
    "send_refused",
    "not_trusted",
    "no_pr",
    "session_gone",
)
# The stops that ask the user (a push); the PR's own end does not.
NEEDS_YOU = frozenset({"cap_reached", "conflict", "send_refused", "not_trusted"})

WORDS: dict[str, dict[str, str]] = {
    "en": {
        "auto": "Automatic message from the hub, fix attempt {n} of {max}. The user turned on "
        "fixing failed checks by itself for this session. Work on this failure only, and ask "
        "before you change anything.",
        "title": "{ref}: fixing CI by itself stopped",
        "cap_reached": "{n} fix attempts did not make the checks pass.",
        "conflict": "The pull request has a conflict with its base branch.",
        "send_refused": "The message could not reach the session.",
        "not_trusted": "The device that turned this on is no longer trusted.",
    },
    "fr": {
        "auto": "Message automatique du hub, tentative de correction {n} sur {max}. Tu as activé "
        "la correction automatique des checks en échec pour cette session. Travaille sur cet "
        "échec seulement, et demande avant de modifier quoi que ce soit.",
        "title": "{ref} : la correction automatique du CI s'est arrêtée",
        "cap_reached": "{n} tentatives de correction n'ont pas fait passer les checks.",
        "conflict": "La pull request est en conflit avec sa branche de base.",
        "send_refused": "Le message n'a pas pu arriver jusqu'à la session.",
        "not_trusted": "L'appareil qui a activé cette option n'est plus de confiance.",
    },
    "es": {
        "auto": "Mensaje automático del hub, intento de corrección {n} de {max}. El usuario "
        "activó la corrección automática de los checks fallidos en esta sesión. Trabaja solo "
        "en este fallo y pregunta antes de cambiar nada.",
        "title": "{ref}: la corrección automática del CI se detuvo",
        "cap_reached": "{n} intentos de corrección no hicieron pasar los checks.",
        "conflict": "La pull request tiene un conflicto con su rama base.",
        "send_refused": "El mensaje no pudo llegar a la sesión.",
        "not_trusted": "El dispositivo que lo activó ya no es de confianza.",
    },
    "zh": {
        "auto": "来自 hub 的自动消息，第 {n} 次修复尝试（最多 {max} 次）。"
        "用户为此会话开启了自动修复失败的检查。只处理这一次失败，修改任何内容之前先询问。",
        "title": "{ref}：CI 自动修复已停止",
        "cap_reached": "{n} 次修复尝试都没有让检查通过。",
        "conflict": "拉取请求与其基础分支有冲突。",
        "send_refused": "消息未能送达会话。",
        "not_trusted": "开启此功能的设备已不再受信任。",
    },
}


def words(language: str) -> dict[str, str]:
    return WORDS.get(language, WORDS["en"])


def _now() -> datetime:
    return datetime.now(UTC)


def _iso(moment: datetime) -> str:
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


_SCHEMA = """
CREATE TABLE watches (
    session_id TEXT PRIMARY KEY,
    enabled INTEGER NOT NULL,
    max_attempts INTEGER NOT NULL,
    attempts INTEGER NOT NULL,
    device_id TEXT NOT NULL,
    since TEXT NOT NULL,
    stopped TEXT,
    pr_ids TEXT NOT NULL DEFAULT '[]'
);
CREATE TABLE snapshots (pr_id TEXT PRIMARY KEY, data TEXT NOT NULL);
CREATE TABLE events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    pr_id TEXT,
    session_id TEXT,
    at TEXT NOT NULL,
    kind TEXT NOT NULL,
    data TEXT NOT NULL
);
CREATE INDEX events_pr ON events (pr_id);
CREATE INDEX events_session ON events (session_id);
"""


class WatchStore:
    """The switches, what each PR looked like last time, and the lines the transcripts show;
    its own file, so the sessions' schema is untouched."""

    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()
        self._db = sqlite3.connect(path, check_same_thread=False)
        self._db.row_factory = sqlite3.Row
        self._db.execute("PRAGMA journal_mode=WAL")
        if self._db.execute("PRAGMA user_version").fetchone()[0] < 1:
            self._db.executescript(f"BEGIN;\n{_SCHEMA}\nPRAGMA user_version = 1;\nCOMMIT;")

    def close(self) -> None:
        with self._lock:
            self._db.close()

    # --- The switch ---------------------------------------------------------------------

    def watch(self, session_id: str) -> dict[str, Any] | None:
        with self._lock:
            row = self._db.execute(
                "SELECT * FROM watches WHERE session_id = ?", (session_id,)
            ).fetchone()
        return dict(row) if row is not None else None

    def enabled(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._db.execute("SELECT * FROM watches WHERE enabled = 1").fetchall()
        return [dict(row) for row in rows]

    def turn_on(
        self,
        session_id: str,
        max_attempts: int,
        device_id: str,
        now: datetime,
        pr_ids: list[str],
    ) -> None:
        """On for these PRs only: what the trusted device agreed to is the PRs the session
        linked at that moment; one linked later needs a new opt-in."""
        since, ids = now.isoformat(), json.dumps(sorted(pr_ids))
        with self._lock, self._db:
            self._db.execute(
                "INSERT INTO watches (session_id, enabled, max_attempts, attempts, device_id, "
                "since, stopped, pr_ids) VALUES (?, 1, ?, 0, ?, ?, NULL, ?) "
                "ON CONFLICT (session_id) DO UPDATE SET enabled = 1, max_attempts = ?, "
                "attempts = 0, device_id = ?, since = ?, stopped = NULL, pr_ids = ?",
                (session_id, max_attempts, device_id, since, ids)
                + (max_attempts, device_id, since, ids),
            )

    def turn_off(self, session_id: str, reason: str | None) -> bool:
        """Off, with the reason it stopped by itself (None when the user turned it off).
        Answers whether it was on."""
        with self._lock, self._db:
            done = self._db.execute(
                "UPDATE watches SET enabled = 0, stopped = ? WHERE session_id = ? AND enabled = 1",
                (reason, session_id),
            )
        return done.rowcount > 0

    def reserve(self, session_id: str, since: str) -> tuple[str, int]:
        """Takes one attempt, atomically with the checks that it may be taken: the switch is
        still on, is the one that was read (``since``) and is under its cap. ``reserved``
        with the attempt's number; ``cap`` when the cap is reached; ``off`` when the switch
        was turned off or on again meanwhile, so nothing goes."""
        with self._lock, self._db:
            done = self._db.execute(
                "UPDATE watches SET attempts = attempts + 1 WHERE session_id = ? "
                "AND enabled = 1 AND since = ? AND attempts < max_attempts",
                (session_id, since),
            )
            row = self._db.execute(
                "SELECT attempts, enabled, since FROM watches WHERE session_id = ?", (session_id,)
            ).fetchone()
        if done.rowcount:
            return "reserved", int(row["attempts"])
        if row is not None and row["enabled"] and row["since"] == since:
            return "cap", int(row["attempts"])
        return "off", 0

    def release(self, session_id: str, since: str) -> None:
        """Gives back an attempt whose message never left."""
        with self._lock, self._db:
            self._db.execute(
                "UPDATE watches SET attempts = attempts - 1 "
                "WHERE session_id = ? AND since = ? AND attempts > 0",
                (session_id, since),
            )

    # --- What each PR looked like ----------------------------------------------------------

    def snapshot(self, pr_id: str) -> dict[str, Any] | None:
        with self._lock:
            row = self._db.execute(
                "SELECT data FROM snapshots WHERE pr_id = ?", (pr_id,)
            ).fetchone()
        return json.loads(row["data"]) if row is not None else None

    def set_snapshot(self, pr_id: str, data: dict[str, Any]) -> None:
        with self._lock, self._db:
            self._db.execute(
                "INSERT INTO snapshots (pr_id, data) VALUES (?, ?) "
                "ON CONFLICT (pr_id) DO UPDATE SET data = excluded.data",
                (pr_id, json.dumps(data, sort_keys=True)),
            )

    # --- The lines ------------------------------------------------------------------------

    def add_event(
        self,
        kind: str,
        data: dict[str, Any],
        now: datetime,
        pr_id: str | None = None,
        session_id: str | None = None,
    ) -> None:
        with self._lock, self._db:
            self._db.execute(
                "INSERT INTO events (pr_id, session_id, at, kind, data) VALUES (?, ?, ?, ?, ?)",
                (pr_id, session_id, _iso(now), kind, json.dumps(data, sort_keys=True)),
            )

    def events(self, session_id: str, pr_ids: Iterable[str]) -> list[dict[str, Any]]:
        """The PR news of the session's PRs and its own automatic sends and stops, oldest
        first, the latest ``EVENTS_SHOWN``."""
        ids = list(pr_ids)
        marks = ",".join("?" for _ in ids)
        where = "session_id = ?" + (
            f" OR (session_id IS NULL AND pr_id IN ({marks}))" if ids else ""
        )
        with self._lock:
            rows = self._db.execute(
                f"SELECT id, at, kind, pr_id, data FROM events WHERE {where} "  # noqa: S608
                "ORDER BY id DESC LIMIT ?",
                (session_id, *ids, EVENTS_SHOWN),
            ).fetchall()
        return [
            {"id": row["id"], "at": row["at"], "kind": row["kind"], **json.loads(row["data"])}
            for row in reversed(rows)
        ]

    def prune(self, before: datetime) -> None:
        with self._lock, self._db:
            self._db.execute("DELETE FROM events WHERE at < ?", (_iso(before),))


# --- What a PR looked like, and what changed -------------------------------------------------


def _snapshot(known: hub_session_prs.KnownPr, row: dict[str, Any] | None, comments: int) -> dict:
    """The PR as the news need it: its end, its failed checks, whether CI is green, its
    conflict, its reviewers' votes and how many comments it holds."""
    found: dict[str, Any] = {"status": known.status}
    if row is not None:
        found |= {
            "failed": sorted(
                check["name"] for check in row["checks"] if check["state"] in hub_prs.FAILED
            ),
            "green": row["ci_state"] == "green",
            "conflicts": bool(row["conflicts"]),
            "votes": {vote["reviewer"]: vote["vote"] for vote in row["votes"]},
            "comments": comments,
        }
    return found


def _ref(known: hub_session_prs.KnownPr) -> dict[str, Any]:
    return {"repo": known.repo, "number": known.number, "url": known.url}


def diff(before: dict[str, Any], after: dict[str, Any], known: hub_session_prs.KnownPr) -> list:
    """The news between two looks at one PR, as ``(kind, data)``."""
    news: list[tuple[str, dict[str, Any]]] = []
    ref = _ref(known)
    if before.get("status") == hub_session_prs.OPEN and after["status"] != hub_session_prs.OPEN:
        return [(after["status"], ref)]
    if "failed" not in before or "failed" not in after:
        return news
    for name in after["failed"]:
        if name not in before["failed"]:
            news.append(("check_failed", {**ref, "check": hub_prs.plain(name, TEXT)}))
    if after["green"] and not before["green"]:
        news.append(("checks_passed", ref))
    if after["conflicts"] and not before["conflicts"]:
        news.append(("conflict", ref))
    for reviewer, vote in after["votes"].items():
        if before["votes"].get(reviewer) == vote:
            continue
        verdict = (
            "changes_requested"
            if vote in CHANGES_VOTES
            else "approved"
            if vote in APPROVED_VOTES
            else None
        )
        if verdict is not None:
            news.append(
                ("review", {**ref, "author": hub_prs.plain(reviewer, 80), "verdict": verdict})
            )
    if after["comments"] > before["comments"]:
        news.append(
            (
                "review",
                {**ref, "verdict": "commented", "count": after["comments"] - before["comments"]},
            )
        )
    return news


# --- The watcher ----------------------------------------------------------------------------


def eligible(view: hub_dev.DevView, pr_id: str) -> bool:
    """A PR the hub may send about by itself: the user's own, from a branch of its own
    repository. A PR whose record does not say (another host, an older record) is not."""
    state = view.status["states"].get(pr_id)
    seen = state.seen if state is not None else {}
    author, me = seen.get("author"), view.watch.me
    return (
        seen.get("fork") is False
        and isinstance(author, str)
        and bool(me)
        and author.casefold() == me.casefold()
    )


@dataclass(frozen=True)
class Stop:
    reason: str
    pr_id: str | None = None


class CiWatcher:
    """Reads the dev activity every minute, and when a computer's check changed it, keeps the
    news and carries out the switches. One at a time: a tick starts after the last ended."""

    def __init__(
        self,
        app: FastAPI,
        store: WatchStore,
        sender: Any,
        trusted: Callable[[Request, Any], None],
        space: Callable[[Any, dict[str, Any]], str],
    ) -> None:
        # What of the sessions' queue it may use, given by main.py as the automations' runner
        # is (no module but main.py imports it): ``sender`` is an AutomationSessions,
        # ``trusted`` the gate's ``check_trusted`` and ``space`` the pushes' ``prompt_space``.
        self.app = app
        self.store = store
        self.sender = sender
        self.trusted = trusted
        self.space = space
        self._lock = asyncio.Lock()
        self._tasks: set[asyncio.Task[None]] = set()

    def _request(self) -> Request:
        scope = {
            "type": "http",
            "app": self.app,
            "method": "GET",
            "path": "/",
            "query_string": b"",
            "headers": [],
        }
        return Request(scope)

    async def on_changes(self, changes: list[Change], why: str) -> None:
        if any(change.path.startswith(hub_dev.FOLDER) for change in changes):
            task = asyncio.create_task(self.tick())
            self._tasks.add(task)
            task.add_done_callback(self._tasks.discard)

    async def run(self, every: float = CHECK_SECONDS) -> None:
        while True:
            await self.tick()
            await asyncio.sleep(every)

    async def tick(self) -> None:
        async with self._lock:
            try:
                await self._tick()
            except Exception:  # noqa: BLE001 (the watch never stops the server)
                log.exception("watching the sessions' pull requests failed")

    async def _tick(self) -> None:
        sessions: SessionStore | None = getattr(self.app.state, "hub_sessions", None)
        if sessions is None or getattr(self.app.state, "hub_pr_snapshot", None) is None:
            return
        request = self._request()
        ctx = hub_dev.context_of(request)
        view = hub_dev.dev_view_now(request, ctx)
        index = hub_session_prs.index_of(view.watch, view.status["states"])
        now = _now()
        await run_in_threadpool(self.store.prune, now - timedelta(days=KEEP_DAYS))
        on = await run_in_threadpool(self.store.enabled)
        mine = await run_in_threadpool(self._prs_of, sessions, [w["session_id"] for w in on], index)
        linked = await run_in_threadpool(hub_session_prs.sessions_by_pr, sessions, index)
        tracked = {pr_id for pr_id in linked if pr_id in index.by_id}
        tracked |= {pr["id"] for prs in mine.values() for pr in prs if pr["id"] in index.by_id}
        rows = {pr["id"]: pr for pr in view.prs}
        news = await run_in_threadpool(self._news, view, index, rows, tracked, now)
        for watch in on:
            await self._carry_out(request, view, ctx, index, watch, mine, news, now)

    @staticmethod
    def _prs_of(
        sessions: SessionStore, ids: list[str], index: hub_session_prs.PrIndex
    ) -> dict[str, list[dict[str, Any]]]:
        found = sessions.summaries_of(ids) if ids else {}
        hub_session_prs.enrich(sessions, found.values(), index)
        return {session_id: summary["prs"] for session_id, summary in found.items()}

    def _news(
        self,
        view: hub_dev.DevView,
        index: hub_session_prs.PrIndex,
        rows: dict[str, dict[str, Any]],
        tracked: set[str],
        now: datetime,
    ) -> dict[str, list[tuple[str, dict[str, Any]]]]:
        found: dict[str, list[tuple[str, dict[str, Any]]]] = {}
        for pr_id in sorted(tracked):
            known = index.by_id[pr_id]
            state = view.status["states"].get(pr_id)
            comments = state.seen.get("comments") if state is not None else None
            after = _snapshot(
                known, rows.get(pr_id), len(comments) if isinstance(comments, dict) else 0
            )
            before = self.store.snapshot(pr_id)
            self.store.set_snapshot(pr_id, after)
            # The first look is the baseline, not news.
            news = diff(before, after, known) if before is not None else []
            for kind, data in news:
                self.store.add_event(kind, data | {"pr": pr_id}, now, pr_id=pr_id)
            found[pr_id] = news
        return found

    async def _carry_out(
        self,
        request: Request,
        view: hub_dev.DevView,
        ctx: hub_dev.Context,
        index: hub_session_prs.PrIndex,
        watch: dict[str, Any],
        mine: dict[str, list[dict[str, Any]]],
        news: dict[str, list[tuple[str, dict[str, Any]]]],
        now: datetime,
    ) -> None:
        session_id = watch["session_id"]
        prs = [pr for pr in mine.get(session_id, []) if pr["id"] in index.by_id]
        stop = self._stop_for(request, watch, session_id in mine, prs, news, index)
        if stop is None:
            stop = await self._send_failures(request, view, ctx, watch, prs, news, now)
        if stop is not None:
            await self._stop(request, watch, stop, prs, index, now)

    def _stop_for(
        self,
        request: Request,
        watch: dict[str, Any],
        exists: bool,
        prs: list[dict[str, Any]],
        news: dict[str, list[tuple[str, dict[str, Any]]]],
        index: hub_session_prs.PrIndex,
    ) -> Stop | None:
        if not exists:
            return Stop("session_gone")
        if not prs:
            return Stop("no_pr")
        states = [index.by_id[pr["id"]].status for pr in prs]
        if all(state != hub_session_prs.OPEN for state in states):
            return Stop(hub_session_prs.MERGED if hub_session_prs.MERGED in states else "closed")
        for pr in prs:
            if any(kind == "conflict" for kind, _ in news.get(pr["id"], [])):
                return Stop("conflict", pr["id"])
        if not self._device_trusted(request, watch["device_id"]):
            return Stop("not_trusted")
        return None

    def _device_trusted(self, request: Request, device_id: str) -> bool:
        """The gate's own rule (``check_trusted``: ``positions_refusal``), asked again with no
        step-up token: a web device's passkey check does not last, so a watch stays on only
        for a trusted native app."""
        hub = getattr(self.app.state, "hub", None)
        found = next((d for d in hub.devices() if d.id == device_id), None) if hub else None
        return (
            found is not None
            and found.revoked_at is None
            and positions_refusal(request, found) is None
        )

    async def _send_failures(
        self,
        request: Request,
        view: hub_dev.DevView,
        ctx: hub_dev.Context,
        watch: dict[str, Any],
        prs: list[dict[str, Any]],
        news: dict[str, list[tuple[str, dict[str, Any]]]],
        now: datetime,
    ) -> Stop | None:
        session_id, since = watch["session_id"], watch["since"]
        language = getattr(getattr(self.app.state, "settings", None), "language", "en")
        agreed = set(json.loads(watch["pr_ids"]))
        for pr in prs:
            if pr["id"] not in agreed or not eligible(view, pr["id"]):
                continue
            for kind, data in news.get(pr["id"], []):
                if kind != "check_failed":
                    continue
                # The slow part first (it reads the log on the host): the switch and the
                # device are looked at after it, right before the send.
                try:
                    text = await hub_session_drafts.ci_message(
                        request, view, ctx, pr["id"], data["check"], language
                    )
                except (TargetRefused, HubError) as refused:
                    log.info("the automatic fix of %s was not written: %s", session_id, refused)
                    return Stop("send_refused", pr["id"])
                if await self.sender.session_agent(session_id) in ACTS_UNASKED:
                    return Stop("send_refused", pr["id"])
                taken, attempts = await run_in_threadpool(self.store.reserve, session_id, since)
                if taken == "off":
                    return None
                if taken == "cap":
                    return Stop("cap_reached", pr["id"])
                if not self._device_trusted(request, watch["device_id"]):
                    await run_in_threadpool(self.store.release, session_id, since)
                    return Stop("not_trusted", pr["id"])
                try:
                    lead = words(language)["auto"].format(n=attempts, max=watch["max_attempts"])
                    sent = await self.sender.send(
                        session_id, f"{lead}\n\n{text}", MODE, watch["device_id"]
                    )
                except (TargetRefused, HubError) as refused:
                    log.info("the automatic fix of %s was not sent: %s", session_id, refused)
                    await run_in_threadpool(self.store.release, session_id, since)
                    return Stop("send_refused", pr["id"])
                await run_in_threadpool(
                    self.store.add_event,
                    "auto_send",
                    {
                        "reason": "check_failed",
                        "check": data["check"],
                        "repo": data["repo"],
                        "number": data["number"],
                        "attempt": attempts,
                        "max_attempts": watch["max_attempts"],
                        "command_id": (sent or {}).get("id"),
                    },
                    now,
                    pr["id"],
                    session_id,
                )
        return None

    async def _stop(
        self,
        request: Request,
        watch: dict[str, Any],
        stop: Stop,
        prs: list[dict[str, Any]],
        index: hub_session_prs.PrIndex,
        now: datetime,
    ) -> None:
        session_id = watch["session_id"]
        if not await run_in_threadpool(self.store.turn_off, session_id, stop.reason):
            return
        known = index.by_id.get(stop.pr_id or "") or next(
            (index.by_id[pr["id"]] for pr in prs if pr["id"] in index.by_id), None
        )
        data: dict[str, Any] = {"reason": stop.reason, "attempts": watch["attempts"]}
        if known is not None:
            data |= {"repo": known.repo, "number": known.number}
        await run_in_threadpool(
            self.store.add_event, "auto_stop", data, now, stop.pr_id, session_id
        )
        if stop.reason in NEEDS_YOU:
            self._push(watch, stop, known)

    def _push(
        self, watch: dict[str, Any], stop: Stop, known: hub_session_prs.KnownPr | None
    ) -> None:
        center = getattr(self.app.state, "hub_push", None)
        if center is None or not getattr(center, "enabled", False):
            return
        language = getattr(getattr(self.app.state, "settings", None), "language", "en")
        said = words(language)
        ref = f"{known.repo} #{known.number}" if known is not None else ""
        body = said[stop.reason].format(n=watch["attempts"])
        sessions: SessionStore = self.app.state.hub_sessions
        summary = sessions.summaries_of([watch["session_id"]]).get(watch["session_id"], {})
        item = {k: v for k, v in summary.items() if isinstance(v, str)}
        machine = item.get("machine") or ""
        count = watch["attempts"]
        center.notify(
            Event(
                kind="session.prompt",
                item_id=f"ci-watch:{watch['session_id']}",
                space=self.space(self.app, {**item, "title": ref, "body": body}),
                title=clean_line(said["title"].format(ref=ref), 120),
                body=clean_line(body, 140),
                thread="sessions",
                url=f"hub://sessions/{watch['session_id']}",
                occurrence=f"ci-watch:{watch['since']}:{stop.reason}:{count}",
                repo=item.get("repo") or None,
                machine=machine or None,
                session_id=watch["session_id"],
            )
        )

    def stop_task(self) -> None:
        for task in list(self._tasks):
            task.cancel()


# --- The routes -----------------------------------------------------------------------------


def watcher_of(request: Request) -> CiWatcher:
    found: CiWatcher | None = getattr(request.app.state, "hub_ci_watch", None)
    if found is None:
        raise not_found("This server watches no session's pull requests.")
    return found


async def _linked_prs(
    request: Request, sessions: SessionStore, session_id: str
) -> list[dict[str, Any]] | None:
    found = await run_in_threadpool(sessions.summaries_of, [session_id])
    if session_id not in found:
        return None
    index = await run_in_threadpool(hub_dev.pr_index, request)
    await run_in_threadpool(hub_session_prs.enrich, sessions, [found[session_id]], index)
    return found[session_id]["prs"]


async def _state(
    request: Request, watcher: CiWatcher, session_id: str, prs: list[dict[str, Any]]
) -> dict[str, Any]:
    ids = [pr["id"] for pr in prs if pr["id"]]
    watch = await run_in_threadpool(watcher.store.watch, session_id)
    events = await run_in_threadpool(watcher.store.events, session_id, ids)
    return {
        "watch": {
            "enabled": bool(watch and watch["enabled"]),
            "max_attempts": watch["max_attempts"] if watch else DEFAULT_ATTEMPTS,
            "attempts": watch["attempts"] if watch else 0,
            "since": watch["since"] if watch else None,
            "stopped": watch["stopped"] if watch else None,
            "has_open_pr": any(pr.get("status") == hub_session_prs.OPEN for pr in prs),
        },
        "events": events,
    }


@router.get("/sessions/{session_id}/ci-watch")
async def read_ci_watch(session_id: str, request: Request, _: AppDevice) -> Response:
    watcher = watcher_of(request)
    sessions: SessionStore = request.app.state.hub_sessions
    prs = await _linked_prs(request, sessions, session_id)
    if prs is None:
        raise not_found("No such session.")
    return respond(request, await _state(request, watcher, session_id, prs))


@router.put("/sessions/{session_id}/ci-watch")
async def set_ci_watch(session_id: str, request: Request, device: AppDevice) -> Response:
    """Any paired app may turn it off; turning it on is a trusted device's, as it lets the
    hub send messages by itself."""
    watcher = watcher_of(request)
    body = await read_json(request)
    enabled = body.get("enabled")
    if not isinstance(enabled, bool):
        raise invalid("enabled", "enabled is true or false.")
    attempts = body.get("max_attempts", DEFAULT_ATTEMPTS)
    if (
        not isinstance(attempts, int)
        or isinstance(attempts, bool)
        or not 1 <= attempts <= MAX_ATTEMPTS
    ):
        raise invalid("max_attempts", f"max_attempts is 1 to {MAX_ATTEMPTS}.")
    sessions: SessionStore = request.app.state.hub_sessions
    prs = await _linked_prs(request, sessions, session_id)
    if prs is None:
        raise not_found("No such session.")
    if enabled:
        watcher.trusted(request, device)
        if device.client == "web":
            raise HubError(
                403,
                "native_app_only",
                "Fixing checks by itself is turned on from a trusted Apple app: a browser's "
                "passkey check does not last.",
            )
        agent = await watcher.sender.session_agent(session_id)
        if agent in ACTS_UNASKED:
            raise HubError(
                409,
                "acts_unasked",
                f"{agent_name(agent)} may act without asking: a check's log is never sent to it "
                "by itself.",
            )
        opened = [pr["id"] for pr in prs if pr.get("status") == hub_session_prs.OPEN and pr["id"]]
        if not opened:
            raise HubError(409, "no_open_pr", "The session links no open pull request to watch.")
        view = await run_in_threadpool(hub_dev.dev_view_now, request)
        agreed = [pr_id for pr_id in opened if eligible(view, pr_id)]
        if not agreed:
            raise HubError(
                409,
                "not_your_pr",
                "Only your own pull requests, from a branch of their repository, are fixed "
                "by itself.",
            )
        await run_in_threadpool(
            watcher.store.turn_on, session_id, attempts, device.id, _now(), agreed
        )
    else:
        await run_in_threadpool(watcher.store.turn_off, session_id, None)
    return respond(request, await _state(request, watcher, session_id, prs))


def serve(
    app: FastAPI,
    hub_dir: str,
    sender: Any,
    trusted: Callable[[Request, Any], None],
    space: Callable[[Any, dict[str, Any]], str],
) -> CiWatcher:
    """The watcher, with its own file; main.py starts it and subscribes it to the cache."""
    watcher = CiWatcher(app, WatchStore(Path(hub_dir) / DB_FILE), sender, trusted, space)
    app.state.hub_ci_watch = watcher
    return watcher


async def close(watcher: CiWatcher) -> None:
    watcher.stop_task()
    with contextlib.suppress(Exception):
        watcher.store.close()
