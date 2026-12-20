"""A GitHub pull request's conversation, and the actions the app takes in it
(docs/hub-api.md §7.4): reply in a review thread, add a conversation or a line comment, add
a reaction, mark it ready for review or draft, close and reopen it, ask or stop asking for
reviewers, edit its title and description.

The same rules as the host actions of §7.3 (hub_github.py): ``HUB_GITHUB_ACTIONS``, an
explicit tap in the app, a confirmation where it matters, GitHub's refusal said in its own
words. Each action carries the head commit the app showed (``head``); the PR is read again
first and a push in between answers ``409 head_moved``, so nothing is done on a PR the user
did not see. Azure DevOps and GitLab are not reached for actions: ``409 host_unreachable``.
"""

from __future__ import annotations

import asyncio
import logging
import re
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Any

from fastapi import APIRouter, Request, Response

from lineup_agent import hub_dev, hub_prs, redaction
from lineup_agent.hub import ROUTE, AppDevice, HubError, invalid, not_found, read_json, respond
from lineup_agent.hub_cache import CachedFile
from lineup_agent.hub_github import (
    ADO_UNREACHABLE,
    DONE,
    ENDED_BY_USER,
    WATCH,
    HostDown,
    HostRefused,
    HubGitHub,
    PullRef,
    _after_action,
    _present_pr,
    _with,
    github_of,
    host_stamp,
    instant,
    pull_ref,
    record_name,
)
from lineup_agent.hub_store import iso
from lineup_agent.tools.assistant_notes import REDACTED

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

PAGE = 100
TEXT_CHARS = 4000
WRITE_CHARS = 10_000
NAME_CHARS = 80
PATH_CHARS = 300
KEPT = timedelta(seconds=10)
KEPT_PRS = 32
REACTIONS = ("+1", "-1", "laugh", "confused", "heart", "hooray", "rocket", "eyes")
SIDES = ("LEFT", "RIGHT")
STATES = ("closed", "open")
HEAD = re.compile(r"[0-9a-f]{7,64}")
LOGIN = re.compile(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})")
REVIEWERS_AT_ONCE = 15
TITLE_CHARS = 256
DESCRIPTION_CHARS = 60_000
REF_CHARS = 250
PATHS_AT_ONCE = 100
VIEWED_PAGES = 3
_COMMENT_ID = re.compile(r"(issue|review)/([0-9]{1,20})")
_LINK = re.compile(r"https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+#[a-z_]+[0-9]+")
_READY = (
    "mutation($id: ID!) { markPullRequestReadyForReview(input: {pullRequestId: $id})"
    " { pullRequest { isDraft } } }"
)
_DRAFT = (
    "mutation($id: ID!) { convertPullRequestToDraft(input: {pullRequestId: $id})"
    " { pullRequest { isDraft } } }"
)
_AUTO_ON = (
    "mutation($id: ID!, $method: PullRequestMergeMethod!) {"
    " enablePullRequestAutoMerge(input: {pullRequestId: $id, mergeMethod: $method})"
    " { pullRequest { autoMergeRequest { enabledAt } } } }"
)
_AUTO_OFF = (
    "mutation($id: ID!) { disablePullRequestAutoMerge(input: {pullRequestId: $id})"
    " { pullRequest { id } } }"
)
_VIEWED_READ = (
    "query($id: ID!, $after: String) { node(id: $id) { ... on PullRequest {"
    " files(first: 100, after: $after) { nodes { path viewerViewedState }"
    " pageInfo { hasNextPage endCursor } } } } }"
)
_VIEWED_ON = (
    "mutation($id: ID!, $path: String!) {"
    " markFileAsViewed(input: {pullRequestId: $id, path: $path}) { clientMutationId } }"
)
_VIEWED_OFF = (
    "mutation($id: ID!, $path: String!) {"
    " unmarkFileAsViewed(input: {pullRequestId: $id, path: $path}) { clientMutationId } }"
)
_QUEUE = (
    "query($id: ID!, $owner: String!, $name: String!, $branch: String!) {"
    " repository(owner: $owner, name: $name) { mergeQueue(branch: $branch) { id } }"
    " node(id: $id) { ... on PullRequest { mergeQueueEntry { id position state } } } }"
)
_ENQUEUE = (
    "mutation($id: ID!, $head: GitObjectID!) {"
    " enqueuePullRequest(input: {pullRequestId: $id, expectedHeadOid: $head})"
    " { mergeQueueEntry { id } } }"
)
_DEQUEUE = "mutation($id: ID!) { dequeuePullRequest(input: {id: $id}) { mergeQueueEntry { id } } }"


@dataclass(frozen=True)
class Conversation:
    """A PR as GitHub shows it now, for the app's conversation and actions."""

    head: str
    state: str
    draft: bool
    author: str
    node: str
    comments: list[dict[str, Any]]
    truncated: bool
    fetched: str
    auto_merge: bool = False
    title: str = ""
    description: str | None = ""
    reviewers: tuple[str, ...] = ()
    base: str = ""


def head_moved() -> HubError:
    return HubError(
        409,
        "head_moved",
        "The PR got new commits since the app showed it: nothing was done. Look again.",
    )


def _int(value: Any) -> int | None:
    return value if isinstance(value, int) and not isinstance(value, bool) else None


def _login(user: Any) -> str:
    login = user.get("login") if isinstance(user, dict) else None
    return hub_prs.plain(login, NAME_CHARS) if isinstance(login, str) else "ghost"


def _reactions(found: Any) -> dict[str, int]:
    if not isinstance(found, dict):
        return {}
    return {name: n for name in REACTIONS if (n := _int(found.get(name))) and n > 0}


def comment_of(kind: str, item: Any, bots: set[str]) -> dict[str, Any] | None:
    """A comment as the app shows it: someone else's words, plain lines, redacted whole."""
    if not isinstance(item, dict) or _int(item.get("id")) is None:
        return None
    author = _login(item.get("user"))
    user = item.get("user") if isinstance(item.get("user"), dict) else {}
    body = hub_prs.plain_lines(item.get("body"), TEXT_CHARS)
    link = item.get("html_url")
    reply = _int(item.get("in_reply_to_id")) if kind == "review" else None
    line = _int(item.get("line")) if kind == "review" else None
    start = _int(item.get("start_line")) if kind == "review" else None
    side = item.get("side") if kind == "review" and item.get("side") in SIDES else None
    path = item.get("path") if kind == "review" else None
    return {
        "id": f"{kind}/{item['id']}",
        "kind": kind,
        "author": author,
        "bot": user.get("type") == "Bot" or author in bots,
        "text": redaction.redact(body, REDACTED),
        "at": instant(host_stamp(item.get("created_at"))),
        "url": link if isinstance(link, str) and _LINK.fullmatch(link) else None,
        "file": hub_prs.plain(path, PATH_CHARS) if isinstance(path, str) else None,
        "line": line,
        "start_line": start if start is not None and line is not None and start < line else None,
        "side": side,
        "reply_to": f"review/{reply}" if reply is not None else None,
        "outdated": kind == "review" and line is None,
        "reactions": _reactions(item.get("reactions")),
    }


def _description(body: Any) -> str | None:
    """The PR's description as GitHub holds it, to be edited and sent back whole: ``None`` when
    it is too long to be edited here or looks like it holds a key (it is never sent redacted,
    for the edit would write the redaction over it)."""
    if body is None:
        return ""
    if not isinstance(body, str) or len(body) > DESCRIPTION_CHARS or redaction.holds_secret(body):
        return None
    return body


def _reviewers(users: Any) -> tuple[str, ...]:
    """The logins asked to review, as GitHub spells them."""
    if not isinstance(users, list):
        return ()
    return tuple(
        login
        for user in users
        if isinstance(user, dict) and isinstance(login := user.get("login"), str) and login
    )


def _base_ref(base: Any) -> str:
    ref = base.get("ref") if isinstance(base, dict) else None
    return hub_prs.plain(ref, REF_CHARS) if isinstance(ref, str) else ""


class Reader:
    """Each PR's conversation read lately, kept ``KEPT``: a screen opened twice asks once."""

    def __init__(self, clock: Any) -> None:
        self._clock = clock
        self._kept: dict[tuple[str, str, int], tuple[datetime, Conversation]] = {}
        self._lock = asyncio.Lock()

    def forget(self, ref: PullRef) -> None:
        self._kept.pop((ref.owner.lower(), ref.repo.lower(), ref.number), None)

    async def read(
        self, github: HubGitHub, ref: PullRef, bots: set[str], fresh: bool
    ) -> Conversation:
        key = (ref.owner.lower(), ref.repo.lower(), ref.number)
        now = self._clock()
        async with self._lock:
            kept = self._kept.get(key)
            if kept is not None and now < kept[0] and not fresh:
                return kept[1]
        base = f"repos/{ref.owner}/{ref.repo}"
        pull, issue, review = await asyncio.gather(
            github.host.call("GET", ref.path),
            github.host.call("GET", f"{base}/issues/{ref.number}/comments?per_page={PAGE}"),
            github.host.call("GET", f"{ref.path}/comments?per_page={PAGE}"),
        )
        try:
            head = pull["head"]["sha"]
            state = "merged" if pull.get("merged_at") else pull["state"]
        except (KeyError, TypeError) as exc:
            raise HostDown("GitHub answered oddly.") from exc
        if (
            not isinstance(head, str)
            or not HEAD.fullmatch(head)
            or state not in (*STATES, "merged")
        ):
            raise HostDown("GitHub answered oddly.")
        comments = [
            shown
            for kind, items in (("issue", issue), ("review", review))
            for item in (items if isinstance(items, list) else [])
            if (shown := comment_of(kind, item, bots)) is not None
        ]
        comments.sort(key=lambda c: (c["at"] or "", c["id"]))
        found = Conversation(
            head=head,
            state=state,
            draft=pull.get("draft") is True,
            author=_login(pull.get("user")),
            node=pull["node_id"] if isinstance(pull.get("node_id"), str) else "",
            comments=comments,
            truncated=any(
                isinstance(items, list) and len(items) >= PAGE for items in (issue, review)
            ),
            fetched=iso(now),
            auto_merge=isinstance(pull.get("auto_merge"), dict),
            title=hub_prs.plain(pull.get("title"), TITLE_CHARS) or "",
            description=_description(pull.get("body")),
            reviewers=_reviewers(pull.get("requested_reviewers")),
            base=_base_ref(pull.get("base")),
        )
        async with self._lock:
            self._kept[key] = (now + KEPT, found)
            for stale in [k for k, (until, _) in self._kept.items() if until <= now]:
                del self._kept[stale]
            while len(self._kept) > KEPT_PRS:
                del self._kept[min(self._kept, key=lambda k: self._kept[k][0])]
        return found


def reader_of(request: Request, github: HubGitHub) -> Reader:
    state = request.app.state
    reader = getattr(state, "hub_pr_conversations", None)
    if not isinstance(reader, Reader):
        reader = Reader(github.now)
        state.hub_pr_conversations = reader
    return reader


@dataclass(frozen=True)
class Target:
    """The PR an action is about: its link, its record and the GitHub place it is at."""

    pr: dict[str, Any]
    ref: PullRef
    path: str
    cached: CachedFile | None


def _target(request: Request, view: hub_dev.DevView, ctx: hub_dev.Context, pr_id: str) -> Target:
    pr = view.pr(pr_id, ctx)
    if pr["host"] != "github":
        raise HubError(
            409,
            "host_unreachable",
            ADO_UNREACHABLE
            if pr["host"] == "ado"
            else ("The server does not act on this host: act on its own site."),
        )
    ref = pull_ref(pr["url"])
    if ref is None:
        raise HubError(409, "host_unreachable", "Not a GitHub pull request the hub can reach.")
    github = github_of(request)
    name = record_name(pr["url"])
    path, cached = f"{WATCH}/{name}", github.cache.file(f"{WATCH}/{name}")
    if cached is None and (done := github.cache.file(f"{DONE}/{name}")) is not None:
        path, cached = done.path, done
    return Target(pr, ref, path, cached)


async def _resolve(request: Request, pr_id: str, acting: bool) -> tuple[HubGitHub, Target]:
    """The order of §7.3: the PR (404), its host (409), then the actions' switch (503)."""
    github = github_of(request)
    ctx = hub_dev.context_of(request)
    target = _target(request, await hub_dev.dev_view(request, ctx), ctx, pr_id)
    if acting and not github.actions:
        raise HubError(503, "disabled", "Host actions are off (HUB_GITHUB_ACTIONS).")
    return github, target


def _host_error(exc: HostDown | HostRefused) -> HubError:
    if isinstance(exc, HostDown):
        return HubError(502, "upstream", str(exc))
    return HubError(409, "host_refused", str(exc))


async def _bots(github: HubGitHub) -> set[str]:
    return (await github.ignored())[1]


def _head(body: dict[str, Any]) -> str:
    head = body.get("head")
    if not isinstance(head, str) or not HEAD.fullmatch(head):
        raise invalid("head", "head is the PR's head commit the app showed.")
    return head


def _text(body: dict[str, Any]) -> str:
    text = body.get("text")
    if not isinstance(text, str) or not text.strip() or len(text) > WRITE_CHARS:
        raise invalid("text", f"text is the comment, 1 to {WRITE_CHARS} characters.")
    if redaction.holds_secret(text):
        raise invalid("text", "This looks like a key or a token: nothing was posted.")
    return text.strip()


async def _now(github: HubGitHub, request: Request, target: Target, head: str) -> Conversation:
    """The PR as GitHub shows it this moment, refused when its head is not ``head``."""
    found = await reader_of(request, github).read(github, target.ref, await _bots(github), True)
    if found.head != head:
        raise head_moved()
    return found


async def graphql_data(github: HubGitHub, text: str, variables: dict[str, Any]) -> dict[str, Any]:
    """A GraphQL call's ``data``; GitHub's refusal, said in its own words, is a ``HostRefused``."""
    answer = await github.host.call("POST", "graphql", {"query": text, "variables": variables})
    errors = answer.get("errors") if isinstance(answer, dict) else None
    if errors:
        first = errors[0] if isinstance(errors, list) and errors else {}
        said = first.get("message") if isinstance(first, dict) else None
        raise HostRefused(422, f"GitHub: {hub_prs.plain(said, 200) or 'refused'}")
    data = answer.get("data") if isinstance(answer, dict) else None
    return data if isinstance(data, dict) else {}


async def _graphql(github: HubGitHub, text: str, variables: dict[str, Any]) -> None:
    """A mutation, whose answer is not read."""
    await graphql_data(github, text, variables)


async def _merge_method(github: HubGitHub, ref: PullRef) -> str:
    """The way the repository allows, as ``HubGitHub.merge`` picks it: squash, else a merge
    commit, else a rebase; GraphQL's name for it."""
    repo = await github.host.call("GET", f"repos/{ref.owner}/{ref.repo}")
    if not isinstance(repo, dict) or repo.get("allow_squash_merge", True):
        return "SQUASH"
    return "MERGE" if repo.get("allow_merge_commit", True) else "REBASE"


def _fallback(target: Target, **seen: Any) -> CachedFile:
    if target.cached is not None and isinstance(target.cached.data, dict):
        known = target.cached.data.get("seen") if isinstance(target.cached.data, dict) else None
        return _with(target.cached, seen={**(known or {}), **seen})
    raise not_found("This PR is no longer tracked.")


# --- Routes ------------------------------------------------------------------------------


@router.get("/dev/prs/{pr_id}/conversation")
async def get_conversation(pr_id: str, request: Request, me: AppDevice) -> Response:
    """A GitHub PR's comments, its head commit, draft and state, as GitHub shows them now."""
    github, target = await _resolve(request, pr_id, acting=False)
    try:
        found = await reader_of(request, github).read(
            github, target.ref, await _bots(github), False
        )
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    content = {
        "head": found.head,
        "state": found.state,
        "draft": found.draft,
        "auto_merge": found.auto_merge,
        "title": found.title,
        "description": found.description,
        "reviewers": list(found.reviewers),
        "author": found.author,
        "me": github.host.login or None,
        "can_act": github.actions,
        "comments": found.comments,
        "truncated": found.truncated,
        "fetched": found.fetched,
    }
    return respond(request, content)


@router.post("/dev/prs/{pr_id}/comments")
async def post_comment(pr_id: str, request: Request, me: AppDevice) -> Response:
    """A comment: in the conversation, a reply in a review thread, or on a line of the diff."""
    body = await read_json(request, 64 * 1024)
    github, target = await _resolve(request, pr_id, acting=True)
    head, text = _head(body), _text(body)
    reply_to, path = body.get("reply_to"), body.get("path")
    if reply_to is not None and path is not None:
        raise invalid("reply_to", "A reply follows its thread's place: give reply_to or path.")
    ref = target.ref
    try:
        found = await _now(github, request, target, head)
        if reply_to is not None:
            match = _COMMENT_ID.fullmatch(reply_to) if isinstance(reply_to, str) else None
            if match is None or match[1] != "review":
                raise invalid("reply_to", "reply_to is a review comment's id (review/<n>).")
            if not any(c["id"] == reply_to for c in found.comments):
                raise not_found("No such review comment on this PR.")
            posted = await github.host.call(
                "POST", f"{ref.path}/comments/{match[2]}/replies", {"body": text}
            )
            kind = "review"
        elif path is not None:
            payload = _line_comment(body, text, head)
            posted = await github.host.call("POST", f"{ref.path}/comments", payload)
            kind = "review"
        else:
            posted = await github.host.call(
                "POST", f"repos/{ref.owner}/{ref.repo}/issues/{ref.number}/comments", {"body": text}
            )
            kind = "issue"
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    reader_of(request, github).forget(ref)
    where = "a reply" if reply_to else "a line comment" if path else "a comment"
    log.info("Hub: %s posted on %s from device %s", where, ref.label, me.id)
    shown = comment_of(kind, posted, set())
    return respond(request, {"comment": shown}, 201)


def _line_comment(body: dict[str, Any], text: str, head: str) -> dict[str, Any]:
    path, line, side = body.get("path"), body.get("line"), body.get("side", "RIGHT")
    if not isinstance(path, str) or not path or len(path) > 1000:
        raise invalid("path", "path is the file's path, as the PR's files give it.")
    if _int(line) is None or not 0 < line < 10_000_000:
        raise invalid("line", "line is the line's number on its side of the diff.")
    if side not in SIDES:
        raise invalid("side", "side is RIGHT (the new lines) or LEFT (the old ones).")
    payload = {"body": text, "commit_id": head, "path": path, "line": line, "side": side}
    start = body.get("start_line")
    if start is not None:
        if _int(start) is None or not 0 < start < line:
            raise invalid("start_line", "start_line is a line before line, on the same side.")
        payload |= {"start_line": start, "start_side": side}
    return payload


@router.post("/dev/prs/{pr_id}/reactions")
async def post_reaction(pr_id: str, request: Request, me: AppDevice) -> Response:
    """A reaction on the PR itself or on one of its comments."""
    body = await read_json(request)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    on, content = body.get("on"), body.get("content")
    if content not in REACTIONS:
        raise invalid("content", f"content is one of: {', '.join(REACTIONS)}.")
    match = _COMMENT_ID.fullmatch(on) if isinstance(on, str) else None
    if on != "pr" and match is None:
        raise invalid("on", "on is pr, or a comment's id (issue/<n>, review/<n>).")
    ref = target.ref
    base = f"repos/{ref.owner}/{ref.repo}"
    try:
        found = await _now(github, request, target, head)
        if match is None:
            place = f"{base}/issues/{ref.number}/reactions"
        elif not any(c["id"] == on for c in found.comments):
            raise not_found("No such comment on this PR.")
        elif match[1] == "issue":
            place = f"{base}/issues/comments/{match[2]}/reactions"
        else:
            place = f"{base}/pulls/comments/{match[2]}/reactions"
        await github.host.call("POST", place, {"content": content})
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    reader_of(request, github).forget(ref)
    log.info("Hub: reaction %s on %s of %s from device %s", content, on, ref.label, me.id)
    return respond(request, {"reaction": {"on": on, "content": content}}, 201)


@router.post("/dev/prs/{pr_id}/ready")
async def post_ready(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Ready for review (``draft: false``) or back to draft (``draft: true``)."""
    body = await read_json(request)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    draft = body.get("draft")
    if not isinstance(draft, bool):
        raise invalid("draft", "draft is true (back to draft) or false (ready for review).")
    ref = target.ref
    try:
        found = await _now(github, request, target, head)
        if found.state != "open":
            raise HostRefused(409, f"The PR is {found.state}: only an open one changes.")
        if found.draft != draft:
            if not found.node:
                raise HostDown("GitHub answered oddly.")
            await _graphql(github, _DRAFT if draft else _READY, {"id": found.node})
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    reader_of(request, github).forget(ref)
    log.info("Hub: %s marked %s from device %s", ref.label, "draft" if draft else "ready", me.id)
    path = await _after_action(github, target.path, ref)
    pr = _present_pr(request, github, path, _fallback(target))
    return respond(request, {"pr": pr, "draft": draft})


@router.post("/dev/prs/{pr_id}/auto-merge")
async def post_auto_merge(pr_id: str, request: Request, me: AppDevice) -> Response:
    """GitHub's auto-merge on an open PR: ``enabled: true`` merges it once its required checks
    and reviews pass, ``false`` takes that back. The head commit is the one the app showed."""
    body = await read_json(request)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    enabled = body.get("enabled")
    if not isinstance(enabled, bool):
        raise invalid("enabled", "enabled is true (merge when ready) or false (stop doing so).")
    ref = target.ref
    try:
        found = await _now(github, request, target, head)
        if found.state != "open":
            raise HostRefused(409, f"The PR is {found.state}: only an open one changes.")
        if found.auto_merge != enabled:
            if not found.node:
                raise HostDown("GitHub answered oddly.")
            if enabled:
                method = await _merge_method(github, ref)
                await _graphql(github, _AUTO_ON, {"id": found.node, "method": method})
            else:
                await _graphql(github, _AUTO_OFF, {"id": found.node})
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    reader_of(request, github).forget(ref)
    log.info("Hub: %s auto-merge %s from device %s", ref.label, "on" if enabled else "off", me.id)
    path = await _after_action(github, target.path, ref)
    pr = _present_pr(request, github, path, _fallback(target))
    return respond(request, {"pr": pr, "auto_merge": enabled})


@router.post("/dev/prs/{pr_id}/state")
async def post_state(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Close an open PR, or reopen a closed one (never a merged one)."""
    body = await read_json(request)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    wanted = body.get("state")
    if wanted not in STATES:
        raise invalid("state", "state is closed or open.")
    ref = target.ref
    try:
        found = await _now(github, request, target, head)
        if found.state == "merged":
            raise HostRefused(409, "The PR is merged: it can be neither closed nor reopened.")
        if found.state != wanted:
            await github.host.call("PATCH", ref.path, {"state": wanted})
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    reader_of(request, github).forget(ref)
    log.info("Hub: %s %s on GitHub from device %s", ref.label, wanted, me.id)
    if wanted == "closed":
        # The user's own close is no news (no push, nothing unread).
        path = await _after_action(github, target.path, ref, extra={ENDED_BY_USER: True})
    else:
        path = await _reopened(github, target, ref)
    pr = _present_pr(request, github, path, _fallback(target, status=wanted))
    return respond(request, {"pr": pr})


async def _reopened(github: HubGitHub, target: Target, ref: PullRef) -> str:
    """A reopened PR followed again: its record back from ``done/``, as an open one."""
    name = target.path.rpartition("/")[2]
    entry = target.cached.data if target.cached is not None else {}
    create = {
        key: entry[key]
        for key in ("url", "note", "added", "auto")
        if isinstance(entry, dict) and key in entry
    } or {"url": target.pr["url"], "note": ""}
    path = await _after_action(github, f"{WATCH}/{name}", ref, create=create)
    if target.path.startswith(f"{DONE}/") and path == f"{WATCH}/{name}":
        try:
            async with github.write_lock:
                found = await github.writer.version(target.path)
                if found is not None:
                    await github.writer.delete(target.path, over=found)
        except Exception as exc:
            log.warning("Hub: %s reopened, its ended record kept: %r", ref.label, exc)
    return path


def _logins(body: dict[str, Any], field: str) -> list[str]:
    found = body.get(field, [])
    if (
        not isinstance(found, list)
        or len(found) > REVIEWERS_AT_ONCE
        or not all(isinstance(login, str) and LOGIN.fullmatch(login) for login in found)
    ):
        raise invalid(
            field, f"{field} is up to {REVIEWERS_AT_ONCE} GitHub logins (people, not teams)."
        )
    unique: dict[str, str] = {}
    for login in found:
        unique.setdefault(login.lower(), login)
    return list(unique.values())


@router.post("/dev/prs/{pr_id}/reviewers")
async def post_reviewers(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Ask people to review an open PR (``add``) and stop asking others (``remove``)."""
    body = await read_json(request)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    add, remove = _logins(body, "add"), _logins(body, "remove")
    if not add and not remove:
        raise invalid("add", "add or remove names at least one GitHub login.")
    if {a.lower() for a in add} & {r.lower() for r in remove}:
        raise invalid("remove", "A login is either asked or taken off, not both.")
    ref = target.ref
    try:
        found = await _now(github, request, target, head)
        if found.state != "open":
            raise HostRefused(409, f"The PR is {found.state}: only an open one changes.")
        if any(login.lower() == found.author.lower() for login in add):
            raise HostRefused(409, "The author of a PR cannot be asked to review it.")
        # Only what changes goes to GitHub: who is asked already, or not asked, is left alone.
        asked = {login.lower(): login for login in found.reviewers}
        add = [login for login in add if login.lower() not in asked]
        remove = [asked[login.lower()] for login in remove if login.lower() in asked]
        listed: Any = None
        if remove:
            listed = await github.host.call(
                "DELETE", f"{ref.path}/requested_reviewers", {"reviewers": remove}
            )
        if add:
            listed = await github.host.call(
                "POST", f"{ref.path}/requested_reviewers", {"reviewers": add}
            )
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    reader_of(request, github).forget(ref)
    log.info("Hub: reviewers of %s changed from device %s", ref.label, me.id)
    reviewers = (
        list(_reviewers(listed.get("requested_reviewers"))) if isinstance(listed, dict) else None
    )
    if reviewers is None:
        reviewers = list(found.reviewers)
    path = await _after_action(github, target.path, ref)
    pr = _present_pr(request, github, path, _fallback(target))
    return respond(request, {"pr": pr, "reviewers": reviewers})


def checked_title(title: Any) -> str:
    if not isinstance(title, str) or not title.strip() or len(title) > TITLE_CHARS:
        raise invalid("title", f"title is one line, 1 to {TITLE_CHARS} characters.")
    if "\n" in title or "\r" in title:
        raise invalid("title", "title is one line.")
    if redaction.holds_secret(title):
        raise invalid("title", "This looks like a key or a token: nothing was changed.")
    return title.strip()


def checked_description(description: Any) -> str:
    if not isinstance(description, str) or len(description) > DESCRIPTION_CHARS:
        raise invalid("description", f"description is at most {DESCRIPTION_CHARS} characters.")
    if redaction.holds_secret(description):
        raise invalid("description", "This looks like a key or a token: nothing was changed.")
    return description


@router.post("/dev/prs/{pr_id}/edit")
async def post_edit(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Change an open PR's title and description (each only when given)."""
    body = await read_json(request, 256 * 1024)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    title, description = body.get("title"), body.get("description")
    if title is None and description is None:
        raise invalid("title", "title or description is what to change.")
    changes: dict[str, str] = {}
    if title is not None:
        changes["title"] = checked_title(title)
    if description is not None:
        changes["body"] = checked_description(description)
    ref = target.ref
    try:
        found = await _now(github, request, target, head)
        if found.state != "open":
            raise HostRefused(409, f"The PR is {found.state}: only an open one changes.")
        if "body" in changes and found.description is None:
            raise HostRefused(
                409, "The description is too long, or holds a key: edit it on GitHub."
            )
        sent = {
            key: value
            for key, value in changes.items()
            if value != (found.title if key == "title" else found.description)
        }
        if sent:
            await github.host.call("PATCH", ref.path, sent)
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    reader_of(request, github).forget(ref)
    log.info("Hub: %s edited on GitHub from device %s", ref.label, me.id)
    path = await _after_action(github, target.path, ref)
    pr = _present_pr(request, github, path, _fallback(target))
    return respond(
        request,
        {
            "pr": pr,
            "title": changes.get("title", found.title),
            "description": changes.get("body", found.description),
        },
    )


# --- Files viewed, synced with GitHub -------------------------------------------------------


@dataclass(frozen=True)
class ViewedFiles:
    """The PR's files and whether the token's user marked each viewed on GitHub."""

    states: dict[str, str]
    truncated: bool

    def viewed(self) -> list[str]:
        return [hub_prs.plain(p, PATH_CHARS) for p, s in self.states.items() if s == "VIEWED"]


async def _viewed_files(github: HubGitHub, node: str) -> ViewedFiles:
    """``viewerViewedState`` of each file: VIEWED, DISMISSED (viewed, then changed by a push)
    or UNVIEWED. Only VIEWED counts as viewed, as on GitHub's own page."""
    states: dict[str, str] = {}
    after: str | None = None
    more = False
    for _ in range(VIEWED_PAGES):
        data = await graphql_data(github, _VIEWED_READ, {"id": node, "after": after})
        listing = (
            (data.get("node") or {}).get("files") if isinstance(data.get("node"), dict) else None
        )
        nodes = listing.get("nodes") if isinstance(listing, dict) else None
        info = listing.get("pageInfo") if isinstance(listing, dict) else None
        if not isinstance(nodes, list) or not isinstance(info, dict):
            raise HostDown("GitHub answered oddly.")
        for item in nodes:
            if isinstance(item, dict) and isinstance(item.get("path"), str):
                state = item.get("viewerViewedState")
                states[item["path"]] = state if isinstance(state, str) else "UNVIEWED"
        cursor = info.get("endCursor")
        more = info.get("hasNextPage") is True
        if not more or not isinstance(cursor, str):
            break
        after = cursor
    return ViewedFiles(states, more)


@router.get("/dev/prs/{pr_id}/viewed")
async def get_viewed(pr_id: str, request: Request, me: AppDevice) -> Response:
    """The files of a GitHub PR the user marked viewed there, with the head they are read at."""
    github, target = await _resolve(request, pr_id, acting=False)
    try:
        found = await reader_of(request, github).read(
            github, target.ref, await _bots(github), False
        )
        if not found.node:
            raise HostDown("GitHub answered oddly.")
        files = await _viewed_files(github, found.node)
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    return respond(
        request,
        {"head": found.head, "viewed": files.viewed(), "truncated": files.truncated},
    )


@router.post("/dev/prs/{pr_id}/viewed")
async def post_viewed(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Mark files viewed (``viewed: true``) or not (``false``) on GitHub, in the user's name."""
    body = await read_json(request)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    paths, viewed = body.get("paths"), body.get("viewed")
    if (
        not isinstance(paths, list)
        or not 0 < len(paths) <= PATHS_AT_ONCE
        or not all(isinstance(p, str) and 0 < len(p) <= 1000 for p in paths)
    ):
        raise invalid("paths", f"paths is 1 to {PATHS_AT_ONCE} file paths, as the PR's files give.")
    if not isinstance(viewed, bool):
        raise invalid("viewed", "viewed is true (mark viewed) or false (mark not viewed).")
    ref = target.ref
    try:
        found = await _now(github, request, target, head)
        if not found.node:
            raise HostDown("GitHub answered oddly.")
        files = await _viewed_files(github, found.node)
        for path in paths:
            if path not in files.states:
                raise not_found("No such file in this PR.")
        changed = 0
        for path in dict.fromkeys(paths):
            if (files.states[path] == "VIEWED") != viewed:
                await _graphql(
                    github, _VIEWED_ON if viewed else _VIEWED_OFF, {"id": found.node, "path": path}
                )
                files.states[path] = "VIEWED" if viewed else "UNVIEWED"
                changed += 1
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    log.info(
        "Hub: %d files of %s marked viewed=%s from device %s", changed, ref.label, viewed, me.id
    )
    return respond(request, {"head": head, "viewed": files.viewed(), "changed": changed})


# --- The merge queue ------------------------------------------------------------------------


async def _queue_state(github: HubGitHub, ref: PullRef, found: Conversation) -> dict[str, Any]:
    """Whether the PR's base branch has a merge queue, and where the PR is in it."""
    if not found.node or not found.base:
        raise HostDown("GitHub answered oddly.")
    data = await graphql_data(
        github,
        _QUEUE,
        {"id": found.node, "owner": ref.owner, "name": ref.repo, "branch": found.base},
    )
    repository = data.get("repository") if isinstance(data.get("repository"), dict) else {}
    pull = data.get("node") if isinstance(data.get("node"), dict) else {}
    entry = pull.get("mergeQueueEntry") if isinstance(pull.get("mergeQueueEntry"), dict) else None
    position, state = (_int(entry.get("position")), entry.get("state")) if entry else (None, None)
    return {
        "available": isinstance(repository.get("mergeQueue"), dict),
        "in_queue": entry is not None,
        "position": position,
        "state": state if isinstance(state, str) and state.isupper() else None,
        "entry": entry.get("id") if entry and isinstance(entry.get("id"), str) else None,
    }


def _queue_view(state: dict[str, Any], found: Conversation) -> dict[str, Any]:
    return {
        "base": found.base,
        **{key: state[key] for key in ("available", "in_queue", "position", "state")},
    }


@router.get("/dev/prs/{pr_id}/merge-queue")
async def get_merge_queue(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Whether the repository uses a merge queue for the PR's base branch, and the PR's place."""
    github, target = await _resolve(request, pr_id, acting=False)
    try:
        found = await reader_of(request, github).read(
            github, target.ref, await _bots(github), False
        )
        state = await _queue_state(github, target.ref, found)
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    return respond(request, {"head": found.head, **_queue_view(state, found)})


@router.post("/dev/prs/{pr_id}/merge-queue")
async def post_merge_queue(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Add an open PR to its base branch's merge queue (``enqueued: true``) or take it out."""
    body = await read_json(request)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    wanted = body.get("enqueued")
    if not isinstance(wanted, bool):
        raise invalid("enqueued", "enqueued is true (add to the merge queue) or false (take out).")
    ref = target.ref
    try:
        found = await _now(github, request, target, head)
        state = await _queue_state(github, ref, found)
        if wanted and not state["in_queue"]:
            if found.state != "open":
                raise HostRefused(409, f"The PR is {found.state}: only an open one is queued.")
            if found.draft:
                raise HostRefused(409, "A draft cannot be queued: mark it ready for review first.")
            if not state["available"]:
                raise HostRefused(409, f"{found.base} has no merge queue on this repository.")
            try:
                await _graphql(github, _ENQUEUE, {"id": found.node, "head": head})
            except HostRefused:
                # Told apart by the commit, not by GitHub's wording.
                await _now(github, request, target, head)
                raise
        elif not wanted and state["in_queue"]:
            if not state["entry"]:
                raise HostDown("GitHub answered oddly.")
            await _graphql(github, _DEQUEUE, {"id": state["entry"]})
        else:
            return respond(
                request,
                {"pr": _present_pr(request, github, target.path, _fallback(target))}
                | {"merge_queue": _queue_view(state, found)},
            )
        state = await _queue_state(github, ref, found)
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    reader_of(request, github).forget(ref)
    log.info(
        "Hub: %s %s the merge queue from device %s",
        ref.label,
        "joined" if wanted else "left",
        me.id,
    )
    path = await _after_action(github, target.path, ref)
    pr = _present_pr(request, github, path, _fallback(target))
    return respond(request, {"pr": pr, "merge_queue": _queue_view(state, found)})
