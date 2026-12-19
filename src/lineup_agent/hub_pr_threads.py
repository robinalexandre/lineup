"""Review threads resolved once the session's next push lands (docs/hub-api.md §7.4, feature
``dev_thread_resolve``).

After the user sent review comments of a PR to its session, the app may ask the server to
resolve those threads on GitHub when a new head commit follows. Nothing is resolved unless the
user opted in for that very thread (``POST /dev/prs/{id}/threads/resolve-after-push``); each
choice is kept in ``HUB_DIR/pr-thread-resolves.json`` with the head commit the PR had when the
comments were sent, so it survives a restart. A sweep reads each such PR on GitHub: once its
head is another commit, the thread is resolved, then forgotten: once, never again. A thread
someone else answered meanwhile, one already resolved, or one GitHub refuses is left as it is
and the choice dropped.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import re
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

from fastapi import APIRouter, FastAPI, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.hub import ROUTE, AppDevice, HubError, invalid, not_found, read_json, respond
from lineup_agent.hub_github import HostDown, HostRefused, HubGitHub, PullRef, pull_ref
from lineup_agent.hub_pr_actions import (
    _bots,
    _head,
    _host_error,
    _now,
    _resolve,
    graphql_data,
    reader_of,
)
from lineup_agent.hub_store import iso

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

FILE = "pr-thread-resolves.json"
AT_ONCE = 30
MAX_CHOICES = 200
KEPT = timedelta(days=30)
ATTEMPTS = 3
THREAD_PAGES = 3
THREAD_COMMENTS = 50
_REVIEW = re.compile(r"review/([0-9]{1,20})")
_THREADS = (
    "query($owner: String!, $name: String!, $number: Int!, $after: String) {"
    " repository(owner: $owner, name: $name) { pullRequest(number: $number) {"
    " reviewThreads(first: 100, after: $after) {"
    " nodes { id isResolved comments(first: 50) { totalCount nodes { databaseId"
    " author { login } } } } pageInfo { hasNextPage endCursor } } } } }"
)
_RESOLVE = (
    "mutation($id: ID!) { resolveReviewThread(input: {threadId: $id}) { thread { isResolved } } }"
)


def _now_utc() -> datetime:
    return datetime.now(UTC)


@dataclass(frozen=True)
class Thread:
    """A review thread as GitHub holds it: its first comment's id stands for it in the app."""

    node: str
    comment: str
    resolved: bool
    known: tuple[int, ...]
    others: tuple[tuple[int, str], ...]
    complete: bool


async def read_threads(github: HubGitHub, ref: PullRef) -> dict[str, Thread]:
    """The PR's review threads, by their first comment's id (``review/<n>``)."""
    found: dict[str, Thread] = {}
    after: str | None = None
    for _ in range(THREAD_PAGES):
        data = await graphql_data(
            github,
            _THREADS,
            {"owner": ref.owner, "name": ref.repo, "number": ref.number, "after": after},
        )
        repository = data.get("repository") if isinstance(data.get("repository"), dict) else {}
        pull = repository.get("pullRequest") if isinstance(repository, dict) else None
        listing = pull.get("reviewThreads") if isinstance(pull, dict) else None
        nodes = listing.get("nodes") if isinstance(listing, dict) else None
        info = listing.get("pageInfo") if isinstance(listing, dict) else None
        if not isinstance(nodes, list) or not isinstance(info, dict):
            raise HostDown("GitHub answered oddly.")
        for item in nodes:
            thread = _thread(item)
            if thread is not None:
                found[thread.comment] = thread
        cursor = info.get("endCursor")
        if info.get("hasNextPage") is not True or not isinstance(cursor, str):
            break
        after = cursor
    return found


def _thread(item: Any) -> Thread | None:
    if not isinstance(item, dict) or not isinstance(item.get("id"), str):
        return None
    comments = item.get("comments") if isinstance(item.get("comments"), dict) else {}
    nodes = [n for n in comments.get("nodes") or [] if isinstance(n, dict)]
    ids = [n["databaseId"] for n in nodes if isinstance(n.get("databaseId"), int)]
    if not ids:
        return None
    total = comments.get("totalCount")
    authors = tuple(
        (n["databaseId"], (n.get("author") or {}).get("login") or "")
        for n in nodes
        if isinstance(n.get("databaseId"), int)
    )
    return Thread(
        node=item["id"],
        comment=f"review/{ids[0]}",
        resolved=item.get("isResolved") is True,
        known=tuple(ids),
        others=authors,
        complete=isinstance(total, int) and total <= len(ids) <= THREAD_COMMENTS,
    )


class ThreadResolves:
    """The threads to resolve after a push, in one file of the hub's folder."""

    def __init__(self, path: Path) -> None:
        self.path = Path(path)
        self.lock = asyncio.Lock()

    def _read(self) -> list[dict[str, Any]]:
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            return []
        except (OSError, ValueError) as exc:
            log.warning("Thread resolves %s unreadable (%s): none kept", self.path, exc)
            return []
        items = data.get("choices") if isinstance(data, dict) else None
        return [c for c in items or [] if isinstance(c, dict) and isinstance(c.get("thread"), str)]

    def _write(self, choices: list[dict[str, Any]]) -> None:
        cutoff = iso(_now_utc() - KEPT)
        kept = [c for c in choices if str(c.get("added", "")) >= cutoff][-MAX_CHOICES:]
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(
            json.dumps({"choices": kept}, ensure_ascii=False, indent=1), encoding="utf-8"
        )
        os.chmod(tmp, 0o600)
        tmp.replace(self.path)

    def choices(self, url: str | None = None) -> list[dict[str, Any]]:
        return [c for c in self._read() if url is None or c.get("pr") == url]

    def add(self, entries: list[dict[str, Any]]) -> None:
        current = self._read()
        have = {c["thread"] for c in current}
        self._write(current + [e for e in entries if e["thread"] not in have])

    def drop(self, threads: set[str]) -> None:
        self._write([c for c in self._read() if c["thread"] not in threads])

    def tried(self, thread: str) -> int:
        """One more failed attempt for a choice; the number so far."""
        choices = self._read()
        count = 0
        for choice in choices:
            if choice["thread"] == thread:
                choice["attempts"] = count = int(choice.get("attempts") or 0) + 1
        self._write(choices)
        return count


def store_of(request: Request) -> ThreadResolves:
    store: ThreadResolves | None = getattr(request.app.state, "hub_thread_resolves", None)
    if store is None:
        raise not_found("This server resolves no review threads.")
    return store


def _shown(choice: dict[str, Any]) -> dict[str, Any]:
    return {"comment": choice["comment"], "head": choice["head"], "added": choice["added"]}


def _comments(body: dict[str, Any]) -> list[str]:
    found = body.get("comments")
    if (
        not isinstance(found, list)
        or not 0 < len(found) <= AT_ONCE
        or not all(isinstance(c, str) and _REVIEW.fullmatch(c) for c in found)
    ):
        raise invalid(
            "comments", f"comments is 1 to {AT_ONCE} review comments' ids (review/<n>) of threads."
        )
    return list(dict.fromkeys(found))


@router.get("/dev/prs/{pr_id}/threads")
async def get_threads(pr_id: str, request: Request, me: AppDevice) -> Response:
    """The PR's review threads: resolved or not, and the ones set to resolve after a push."""
    store = store_of(request)
    github, target = await _resolve(request, pr_id, acting=False)
    try:
        found = await reader_of(request, github).read(
            github, target.ref, await _bots(github), False
        )
        threads = await read_threads(github, target.ref)
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    waiting = {c["comment"] for c in store.choices(target.pr["url"])}
    return respond(
        request,
        {
            "head": found.head,
            "threads": [
                {"comment": t.comment, "resolved": t.resolved, "after_push": t.comment in waiting}
                for t in threads.values()
            ],
        },
    )


@router.post("/dev/prs/{pr_id}/threads/resolve-after-push")
async def resolve_after_push(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Opt threads in (``enabled: true``) to be resolved on GitHub once the PR's head is another
    commit than ``head``, or out again (``false``). Only the threads named are touched."""
    body = await read_json(request)
    store = store_of(request)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    comments = _comments(body)
    enabled = body.get("enabled", True)
    if not isinstance(enabled, bool):
        raise invalid("enabled", "enabled is true (resolve after the next push) or false.")
    url = target.pr["url"]
    try:
        found = await _now(github, request, target, head)
        threads = await read_threads(github, target.ref)
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    async with store.lock:
        if enabled:
            if found.state != "open":
                raise HubError(
                    409, "host_refused", f"The PR is {found.state}: only an open one is followed."
                )
            wanted = []
            for comment in comments:
                thread = threads.get(comment)
                if thread is None:
                    raise not_found("No review thread starts with that comment on this PR.")
                if thread.resolved:
                    continue
                wanted.append(
                    {
                        "thread": thread.node,
                        "pr": url,
                        "comment": comment,
                        "head": head,
                        "known": list(thread.known),
                        "added": iso(_now_utc()),
                        "attempts": 0,
                    }
                )
            await run_in_threadpool(store.add, wanted)
        else:
            nodes = {threads[c].node for c in comments if c in threads}
            mine = {c["thread"] for c in store.choices(url)}
            await run_in_threadpool(store.drop, nodes & mine)
        pending = [_shown(c) for c in store.choices(url)]
    log.info("Hub: threads of %s set (%s) from device %s", target.ref.label, enabled, me.id)
    return respond(request, {"pending": pending})


async def _sweep_pr(
    github: HubGitHub, store: ThreadResolves, url: str, choices: list[dict[str, Any]]
) -> int:
    """Resolve what is due on one PR; the number of threads resolved."""
    ref = pull_ref(url)
    if ref is None:
        store.drop({c["thread"] for c in choices})
        return 0
    try:
        pull = await github.host.call("GET", ref.path)
    except HostRefused as exc:
        if exc.status == 404:
            store.drop({c["thread"] for c in choices})
        return 0
    head = (
        pull["head"]["sha"]
        if isinstance(pull, dict) and isinstance(pull.get("head"), dict)
        else None
    )
    if not isinstance(head, str):
        return 0
    due = [c for c in choices if c.get("head") != head]
    if not due:
        return 0
    threads = {t.node: t for t in (await read_threads(github, ref)).values()}
    me = await github.host.me()
    done = 0
    for choice in due:
        thread = threads.get(choice["thread"])
        known = set(choice.get("known") or [])
        if thread is None or thread.resolved:
            store.drop({choice["thread"]})
            continue
        answered = not thread.complete or any(
            cid not in known and author != me for cid, author in thread.others
        )
        if answered:
            log.info(
                "Hub: thread %s of %s was answered meanwhile, left open",
                choice["comment"],
                ref.label,
            )
            store.drop({choice["thread"]})
            continue
        try:
            await graphql_data(github, _RESOLVE, {"id": choice["thread"]})
        except HostRefused as exc:
            log.info("Hub: thread %s of %s not resolved: %s", choice["comment"], ref.label, exc)
            if store.tried(choice["thread"]) >= ATTEMPTS:
                store.drop({choice["thread"]})
            continue
        store.drop({choice["thread"]})
        done += 1
        log.info("Hub: thread %s of %s resolved after its push", choice["comment"], ref.label)
    return done


async def sweep(github: HubGitHub, store: ThreadResolves) -> int:
    """Resolve every opted-in thread whose PR got a new head commit; the number resolved. Off
    while the actions switch is off: the choices wait."""
    if not github.actions:
        return 0
    async with store.lock:
        by_pr: dict[str, list[dict[str, Any]]] = {}
        for choice in await run_in_threadpool(store.choices):
            by_pr.setdefault(str(choice.get("pr")), []).append(choice)
        done = 0
        for url, choices in by_pr.items():
            try:
                done += await _sweep_pr(github, store, url, choices)
            except (HostDown, HostRefused) as exc:
                log.info("Hub: threads of %s not read: %s", url, exc)
    return done


def open_thread_resolves(app: FastAPI, folder: str | Path) -> ThreadResolves:
    store = ThreadResolves(Path(folder) / FILE)
    app.state.hub_thread_resolves = store
    return store


async def run_forever(github: HubGitHub, store: ThreadResolves, interval: float) -> None:
    while True:
        await asyncio.sleep(interval)
        try:
            await sweep(github, store)
        except Exception:
            log.exception("Hub: resolving review threads failed")
