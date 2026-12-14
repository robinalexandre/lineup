"""GitHub's webhook (docs/hub-api.md §10.2): a push to the notes repository's default branch
refreshes, a few seconds later, only the files the push names, so the Hub's copy follows
every computer's sync within seconds instead of the 10-minute poll; a delivery about a PR, a
review, a comment, a check or a run on any repo goes to the GitHub sync, which reads what it
names (``hub_github_sync.GitHubSync.kick``).

The refresh goes through ``HubCache.refresh_paths``, whose change listeners (the push
center) diff the old copy against the new one into notification events. The answer to
GitHub never waits for any of it.
"""

from __future__ import annotations

import asyncio
import contextlib
import hashlib
import hmac
import json
import logging
import math
import re
import time
from collections import deque
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

from fastapi import APIRouter, Request, Response

from lineup_agent.hub import (
    ROUTE,
    HubError,
    RateLimiter,
    _budget_key,
    _client,
    bad_request,
    no_content,
    not_found,
    respond,
    too_large,
)
from lineup_agent.hub_cache import HubCache
from lineup_agent.hub_features import gate
from lineup_agent.hub_github_sync import WEBHOOK_EVENTS

# The deliveries an automation may be waiting for, besides what the GitHub sync reads.
AUTOMATION_EVENTS = frozenset(
    {"issues", "pull_request", "pull_request_review", "issue_comment", "deployment_status"}
)

log = logging.getLogger(__name__)

BODY_LIMIT = 5 * 1024 * 1024
DEBOUNCE_SECONDS = 3.0
REMEMBERED_DELIVERIES = 500
# GitHub lists at most this many commits in a push, and this many files in a commit; past
# either, files may be missing.
MAX_LISTED_COMMITS = 2048
MAX_LISTED_FILES = 3000
# Bad signatures an address may send in a window before it is turned away unread.
BAD_SIGNATURES = 10
BAD_SIGNATURE_WINDOW_SECONDS = 600.0
_SHA = re.compile(r"[0-9a-f]{40}")
_NO_COMMIT = "0" * 40
_DELIVERY = re.compile(r"[A-Za-z0-9-]{1,100}")
_HEX_DIGEST = re.compile(r"[0-9A-Fa-f]{64}")


@dataclass(frozen=True)
class PushedFiles:
    """What one push asks the copy to read again; ``full`` when its file lists cannot be
    trusted to be whole (a force push, more commits than GitHub lists, none listed)."""

    paths: frozenset[str]
    commit: str | None
    full: bool


def signature_digest(header: str) -> str | None:
    """The hex digest of an ``X-Hub-Signature-256`` header, None when it is no
    ``sha256=<64 hex>``."""
    scheme, _, given = header.strip().partition("=")
    given = given.strip()
    return given.lower() if scheme == "sha256" and _HEX_DIGEST.fullmatch(given) else None


def signed(raw: bytes, header: str, secret: str) -> bool:
    """GitHub's ``X-Hub-Signature-256`` over the raw body, compared in constant time."""
    given = signature_digest(header)
    if given is None:
        return False
    expected = hmac.new(secret.encode(), raw, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected.encode(), given.encode())


def _paths(commits: list[Any]) -> set[str]:
    paths: set[str] = set()
    for commit in commits:
        if not isinstance(commit, dict):
            continue
        for key in ("added", "modified", "removed"):
            listed = commit.get(key)
            if isinstance(listed, list):
                paths.update(p for p in listed if isinstance(p, str))
    return paths


def pushed_files(payload: dict[str, Any], repo: str | None) -> PushedFiles | None:
    """The files a push event names, when it is a push to the default branch of ``repo``;
    None for anything to ignore."""
    repository = payload.get("repository")
    if not repo or not isinstance(repository, dict):
        return None
    name, branch = repository.get("full_name"), repository.get("default_branch")
    if not isinstance(name, str) or name.casefold() != repo.strip().casefold():
        return None
    if not isinstance(branch, str) or payload.get("ref") != f"refs/heads/{branch}":
        return None
    if payload.get("deleted") is True:
        return None
    after = payload.get("after")
    commit = after if isinstance(after, str) and _SHA.fullmatch(after) else None
    if commit == _NO_COMMIT:
        return None
    commits = payload.get("commits")
    commits = commits if isinstance(commits, list) else []
    full = (
        payload.get("forced") is True
        or len(commits) >= MAX_LISTED_COMMITS
        or any(_listed(c) >= MAX_LISTED_FILES for c in commits)
        or (not commits and payload.get("before") != after)
    )
    return PushedFiles(frozenset(_paths(commits)), commit, full)


def _listed(commit: Any) -> int:
    if not isinstance(commit, dict):
        return 0
    lists = (commit.get(key) for key in ("added", "modified", "removed"))
    return sum(len(listed) for listed in lists if isinstance(listed, list))


class HubWebhook:
    """Remembers the last deliveries and coalesces pushes: the first one waits
    ``delay`` seconds for the others, then one refresh reads every path they named."""

    def __init__(self, cache: HubCache, delay: float = DEBOUNCE_SECONDS) -> None:
        self.cache = cache
        self.delay = delay
        self._seen: deque[str] = deque(maxlen=REMEMBERED_DELIVERIES)
        self._paths: set[str] = set()
        self._commit: str | None = None
        self._full = False
        self._deliveries: list[str] = []
        self._task: asyncio.Task[None] | None = None

    def repeated(self, delivery: str | None) -> bool:
        """True for a delivery id among the last 500 handled."""
        return delivery is not None and delivery in self._seen

    def remember(self, delivery: str | None) -> None:
        """A delivery queued or deliberately ignored: a repeat of it is ignored too."""
        if delivery is not None and delivery not in self._seen:
            self._seen.append(delivery)

    def forget(self, deliveries: list[str]) -> None:
        """Deliveries whose refresh failed: GitHub's redelivery of them is processed."""
        for delivery in deliveries:
            with contextlib.suppress(ValueError):
                self._seen.remove(delivery)

    def queue(self, pushed: PushedFiles, delivery: str | None = None) -> bool:
        """Adds a push to the next refresh; False when it touches nothing cached."""
        wanted = {p for p in pushed.paths if self.cache.covers(p)}
        if not wanted and not pushed.full:
            return False
        self._paths |= wanted
        self._full = self._full or pushed.full
        self._commit = pushed.commit or self._commit
        if delivery is not None:
            self._deliveries.append(delivery)
        if self._task is None or self._task.done():
            self._task = asyncio.create_task(self._drain())
        return True

    @property
    def pending(self) -> bool:
        return bool(self._paths) or self._full

    async def _drain(self) -> None:
        while self.pending:
            await asyncio.sleep(self.delay)
            paths, commit, full = self._paths, self._commit, self._full
            deliveries, self._deliveries = self._deliveries, []
            self._paths, self._commit, self._full = set(), None, False
            try:
                if full:
                    await self.cache.refresh("webhook")
                else:
                    await self.cache.refresh_paths(paths, "webhook", commit)
            except Exception:
                self.forget(deliveries)
                log.exception("the hub's webhook refresh failed")
            else:
                # GitHub's errors do not raise: the cache keeps them for its freshness.
                if self.cache.failed(None if full else paths):
                    self.forget(deliveries)

    async def aclose(self) -> None:
        if self._task is not None and not self._task.done():
            self._task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self._task


class BadSignatures:
    """The bad signatures each address sent, counted with the pairing's ``RateLimiter``:
    past ``limit`` in ``window`` seconds, the address's unsigned deliveries are turned
    away, until the oldest of them is out of the window."""

    def __init__(
        self,
        limit: int = BAD_SIGNATURES,
        window: float = BAD_SIGNATURE_WINDOW_SECONDS,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self._limiter = RateLimiter(limit, window, clock)
        self._clock = clock
        self._blocked: dict[str, float] = {}

    def wait(self, address: str) -> int:
        """The seconds the address must wait, 0 when it may send."""
        now = self._clock()
        self._blocked = {k: until for k, until in self._blocked.items() if until > now}
        until = self._blocked.get(address)
        return max(1, math.ceil(until - now)) if until is not None else 0

    def failed(self, address: str) -> None:
        if wait := self._limiter.wait(address):
            self._blocked[address] = self._clock() + wait


async def _raw_body(request: Request) -> bytes:
    declared = request.headers.get("content-length", "")
    if declared.isdigit() and int(declared) > BODY_LIMIT:
        raise too_large(BODY_LIMIT)
    raw = bytearray()
    async for chunk in request.stream():
        raw += chunk
        if len(raw) > BODY_LIMIT:
            raise too_large(BODY_LIMIT)
    return bytes(raw)


router = APIRouter(prefix=ROUTE, include_in_schema=False)


def _bad_signatures(request: Request) -> BadSignatures:
    state = request.app.state
    counted: BadSignatures | None = getattr(state, "hub_webhook_bad_signatures", None)
    if counted is None:
        counted = state.hub_webhook_bad_signatures = BadSignatures()
    return counted


def _refused(counted: BadSignatures, address: str) -> HubError:
    counted.failed(address)
    log.warning("Hub webhook refused: bad signature from %s", address)
    return HubError(401, "unauthorized", "The signature does not match the body.")


def _limited(wait: int) -> HubError:
    return HubError(
        429,
        "rate_limited",
        "Too many bad signatures: try again later.",
        headers={"Retry-After": str(wait)},
    )


@router.post("/github/webhook")
async def github_webhook(request: Request) -> Response:
    settings = request.app.state.settings
    secret = settings.hub_webhook_secret.get_secret_value() if settings.hub_webhook_secret else ""
    if not secret:
        raise not_found("No webhook is set up for the hub.")
    counted, address = _bad_signatures(request), _budget_key(_client(request))
    # GitHub's senders are shared by every GitHub user, so a blocked address still gets
    # its signed deliveries through: only the unsigned ones are turned away.
    blocked = counted.wait(address)
    header = request.headers.get("x-hub-signature-256", "")
    if signature_digest(header) is None:
        raise _limited(blocked) if blocked else _refused(counted, address)
    raw = await _raw_body(request)
    if not signed(raw, header, secret):
        if blocked:
            counted.failed(address)
            raise _limited(blocked)
        raise _refused(counted, address)
    # No device token here, so the app's switch (hub_features.py) is checked by hand, and
    # only once the delivery is known to be GitHub's.
    gate(request, "/github/webhook")
    hook: HubWebhook | None = getattr(request.app.state, "hub_webhook", None)
    if hook is None:
        raise not_found("No notes repository is set up for the hub.")
    given = request.headers.get("x-github-delivery", "").strip()
    delivery = given if _DELIVERY.fullmatch(given) else None
    if hook.repeated(delivery):
        return no_content()
    event = request.headers.get("x-github-event", "").strip()
    sync = getattr(request.app.state, "hub_github_sync", None)
    automations = getattr(request.app.state, "hub_automations", None)
    labeled = event in AUTOMATION_EVENTS and automations is not None
    if event != "push" and not labeled and (sync is None or event not in WEBHOOK_EVENTS):
        hook.remember(delivery)
        return no_content()
    try:
        payload = json.loads(raw)
    except (ValueError, RecursionError) as exc:
        raise bad_request("The body is not valid JSON.") from exc
    if not isinstance(payload, dict):
        raise bad_request("The body must be a JSON object.")
    if labeled:
        # An issue, a pull request, a review, a comment or a deployment on a followed
        # repository: the automations waiting for it get its facts only
        # (automations.github_events), never its text.
        automations.on_github(event, payload)
        if sync is None or (event not in WEBHOOK_EVENTS and event != "issues"):
            hook.remember(delivery)
            return respond(request, {"queued": True}, 202)
    if event != "push":
        # A PR, review, comment, check or run on any repo: the GitHub sync reads what it
        # names a few seconds later (hub_github_sync).
        sync.kick(event, payload)
        hook.remember(delivery)
        log.info("Hub webhook %s: %s %s", delivery or event, event, payload.get("action") or "")
        return respond(request, {"queued": True}, 202)
    pushed = pushed_files(payload, settings.notes_repo)
    if pushed is None:
        hook.remember(delivery)
        return no_content()
    queued = hook.queue(pushed, delivery)
    hook.remember(delivery)
    log.info(
        "Hub webhook %s: %d paths%s%s",
        delivery or "push",
        len(pushed.paths),
        ", full read" if pushed.full else "",
        "" if queued else ", nothing cached",
    )
    return respond(request, {"queued": True}, 202)
