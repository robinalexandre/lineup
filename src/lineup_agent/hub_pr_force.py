"""Merging a GitHub pull request whose branch rules are not met, when GitHub says the user may
(docs/hub-api.md §7.4, feature ``dev_force_merge``).

The plain merge (hub_github.py, §7.3) still refuses a PR that does not wait for the merge,
whatever the token could bypass. This one is another tap, for the user alone: a trusted device
only (a paired app, or a browser with a passkey check), at the head commit the app showed, with
what is skipped named in the confirmation and sent back, so a check that fails or a review that
asks for changes in between makes the server refuse. No tool of the assistant, no automation and
no batch reaches it.

Who may is GitHub's answer, never a guess: a PR its rules let through (``unstable``: only checks
that are not required failed) needs write access; one they block needs a bypass, which each
ruleset (``current_user_can_bypass``) or, for classic branch protection, the PR itself
(``viewerCanMergeAsAdmin``) says. A draft and a PR with conflicts are never merged.
"""

from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass, field
from typing import Any
from urllib.parse import quote

from fastapi import APIRouter, Request, Response

from lineup_agent import hub_prs
from lineup_agent.hub import ROUTE, AppDevice, HubError, invalid, read_json, respond
from lineup_agent.hub_github import (
    ENDED_BY_USER,
    FAILED,
    FINAL,
    METHODS,
    HostDown,
    HostRefused,
    HubGitHub,
    PullRef,
    _after_action,
    _present_pr,
    waiting_code,
    waiting_for,
)
from lineup_agent.hub_passkeys import positions_refusal
from lineup_agent.hub_pr_actions import (
    HEAD,
    _fallback,
    _head,
    _host_error,
    _resolve,
    graphql_data,
    head_moved,
    reader_of,
)
from lineup_agent.hub_store import Device

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

NAMES = 8
NAME_CHARS = 80
RULESETS = 20
# GitHub's words for a PR nothing blocks (``unstable``: a check that is not required failed).
UNBLOCKED = frozenset({"clean", "unstable", "has_hooks"})
MAY_BYPASS = frozenset({"always", "pull_requests_only", "exempt"})
# What a forced merge skips, as the app names it.
UNMET = (
    "checks_failed",
    "checks_running",
    "changes_requested",
    "review_missing",
    "behind",
    "base_first",
    "rules",
)
_ADMIN = (
    "query($id: ID!) { node(id: $id) { ... on PullRequest {"
    " viewerCanMergeAsAdmin reviewDecision } } }"
)
_REASONS = {
    "ended": "The PR is no longer open.",
    "draft": "A draft cannot be merged: mark it ready for review first.",
    "conflicts": "The PR has conflicts: no right merges it before they are resolved.",
    "ready": "Nothing holds this PR back: merge it as usual.",
    "no_right": "GitHub does not let you merge this PR before its branch rules are met.",
}
_UNTRUSTED = {
    "no_passkey": "This browser has no passkey: merge without the rules from the Apple app, "
    "or add a passkey to this browser.",
    "passkey_required": "Merging without the rules needs a passkey check on this browser.",
    "untrusted_pairing": "This device was paired with a code from a browser: it never merges "
    "without the rules. Use the iPhone or Mac app.",
}


@dataclass(frozen=True)
class Force:
    """Whether the PR may be merged now although it is not ready, and what that skips."""

    head: str
    status: str
    base: str
    # Why it is not offered (``_REASONS``), None when it is.
    reason: str | None
    # A branch rule is bypassed; False when GitHub's own rules let the PR through.
    bypass: bool = False
    unmet: list[dict[str, Any]] = field(default_factory=list)

    def view(self) -> dict[str, Any]:
        return {
            "head": self.head,
            "base": self.base,
            "available": self.reason is None,
            "reason": self.reason,
            "bypass": self.bypass,
            "unmet": self.unmet,
        }


def check_trusted(request: Request, device: Device) -> None:
    refusal = positions_refusal(request, device)
    if refusal is not None:
        raise HubError(403, refusal.code, _UNTRUSTED.get(refusal.code, refusal.detail))


def _names(items: list[str]) -> list[str]:
    return [hub_prs.plain(name, NAME_CHARS) for name in items[:NAMES]]


async def _rules(github: HubGitHub, ref: PullRef, base: str) -> list[dict[str, Any]]:
    """The rules active on the base branch; none when GitHub does not list them (a plan
    without rulesets, a token that may not read them)."""
    try:
        found = await github.host.call(
            "GET",
            f"repos/{ref.owner}/{ref.repo}/rules/branches/{quote(base, safe='')}?per_page=100",
        )
    except HostRefused:
        return []
    return [rule for rule in found if isinstance(rule, dict)] if isinstance(found, list) else []


async def _ruleset_bypass(
    github: HubGitHub, ref: PullRef, rules: list[dict[str, Any]]
) -> bool | None:
    """Whether the user may bypass every ruleset of the branch; None when they do not say."""
    ids = {
        r["ruleset_id"]
        for r in rules
        if isinstance(r.get("ruleset_id"), int) and not isinstance(r["ruleset_id"], bool)
    }
    if not ids or len(ids) > RULESETS:
        return None

    async def said(ruleset: int) -> Any:
        try:
            found = await github.host.call(
                "GET", f"repos/{ref.owner}/{ref.repo}/rulesets/{ruleset}"
            )
        except HostRefused:
            return None
        return found.get("current_user_can_bypass") if isinstance(found, dict) else None

    answers = await asyncio.gather(*(said(i) for i in sorted(ids)))
    if "never" in answers:
        return False
    return True if all(a in MAY_BYPASS for a in answers) else None


async def _admin(github: HubGitHub, node: Any) -> tuple[bool, bool]:
    """GitHub's own "merge without waiting" for this PR, and whether a review is missing."""
    if not isinstance(node, str) or not node:
        return False, False
    try:
        data = await graphql_data(github, _ADMIN, {"id": node})
    except HostRefused:
        return False, False
    found = data.get("node") if isinstance(data.get("node"), dict) else {}
    return (
        found.get("viewerCanMergeAsAdmin") is True,
        found.get("reviewDecision") == "REVIEW_REQUIRED",
    )


def _reviews_asked(rules: list[dict[str, Any]]) -> int:
    counts = [
        r["parameters"].get("required_approving_review_count")
        for r in rules
        if r.get("type") == "pull_request" and isinstance(r.get("parameters"), dict)
    ]
    return max((c for c in counts if isinstance(c, int) and not isinstance(c, bool)), default=0)


def unmet_of(seen: dict[str, Any], state: Any, asked: int, missing: bool) -> list[dict[str, Any]]:
    """What the PR still waits for, each with the checks or the people concerned."""
    checks, votes = seen.get("checks") or {}, seen.get("votes") or {}
    failed = [name for name, check in checks.items() if check.get("state") in FAILED]
    running = [
        name
        for name, check in checks.items()
        if check.get("state") not in FAILED and check.get("state") not in ("passed", "skipped")
    ]
    against = [who for who, vote in votes.items() if vote == "changes requested"]
    approvals = sum(1 for vote in votes.values() if vote == "approved")
    found: list[tuple[str, list[str]]] = []
    if failed:
        found.append(("checks_failed", failed))
    if running:
        found.append(("checks_running", running))
    if against:
        found.append(("changes_requested", against))
    if approvals < asked or missing:
        found.append(("review_missing", []))
    if state == "behind":
        found.append(("behind", []))
    waits = waiting_code(waiting_for(seen))
    if waits == "merge_first":
        found.append(("base_first", [seen.get("target") or ""]))
    # Never a merge "without waiting" that says nothing of what it waits for.
    if not found:
        found.append(("review_missing" if waits == "review" else "rules", []))
    return [{"code": code, "names": _names(names), "count": len(names)} for code, names in found]


async def force_of(github: HubGitHub, ref: PullRef) -> Force:
    """The PR as GitHub shows it now, and whether this user may merge it all the same."""
    pr = await github.host.call("GET", ref.path)
    seen, head = await github.host.look(ref)
    try:
        base, moved = pr["base"]["ref"], pr["head"]["sha"] != head
    except (KeyError, TypeError) as exc:
        raise HostDown("GitHub answered oddly.") from exc
    if not isinstance(base, str) or not HEAD.fullmatch(head):
        raise HostDown("GitHub answered oddly.")
    if moved:
        raise head_moved()
    state, status = pr.get("mergeable_state"), seen["status"]
    named = hub_prs.plain(base, 250)
    if status in FINAL:
        return Force(head, status, named, "ended")
    if pr.get("draft") is True:
        return Force(head, status, named, "draft")
    if seen.get("conflicts"):
        return Force(head, status, named, "conflicts")
    if waiting_code(waiting_for(seen)) == "merge":
        return Force(head, status, named, "ready")
    if state in UNBLOCKED:
        repo = await github.host.call("GET", f"repos/{ref.owner}/{ref.repo}")
        rights = repo.get("permissions") if isinstance(repo, dict) else None
        may = isinstance(rights, dict) and rights.get("push") is True
        unmet = unmet_of(seen, state, 0, False)
        return Force(head, status, named, None if may else "no_right", False, unmet)
    rules = await _rules(github, ref, base)
    rulesets, (admin, missing) = await asyncio.gather(
        _ruleset_bypass(github, ref, rules), _admin(github, pr.get("node_id"))
    )
    may = admin if rulesets is None else rulesets
    unmet = unmet_of(seen, state, _reviews_asked(rules), missing)
    return Force(head, status, named, None if may else "no_right", True, unmet)


def _confirmed(body: dict[str, Any]) -> set[str]:
    codes = body.get("unmet")
    if not isinstance(codes, list) or any(code not in UNMET for code in codes):
        raise invalid("unmet", "unmet is the list of codes the confirmation showed.")
    if body.get("confirmed") is not True:
        raise invalid("confirmed", "confirmed is true once the user confirmed the merge.")
    return set(codes)


@router.get("/dev/prs/{pr_id}/force-merge")
async def get_force_merge(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Whether the user may merge the PR before its branch rules are met, and what is not."""
    github, target = await _resolve(request, pr_id, acting=False)
    try:
        found = await force_of(github, target.ref)
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    return respond(request, found.view())


@router.post("/dev/prs/{pr_id}/force-merge")
async def post_force_merge(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Merge the PR at the head commit shown, skipping what the user confirmed and no more."""
    body = await read_json(request)
    github, target = await _resolve(request, pr_id, acting=True)
    head, agreed = _head(body), _confirmed(body)
    method = body.get("method")
    if method is not None and method not in METHODS:
        raise invalid("method", f"method must be one of: {', '.join(METHODS)}.")
    check_trusted(request, me)
    ref = target.ref
    try:
        found = await force_of(github, ref)
        if found.status == "merged":
            path = await _after_action(github, target.path, ref)
            pr = _present_pr(request, github, path, _fallback(target, status="merged"))
            return respond(request, {"pr": pr})
        if found.head != head:
            raise head_moved()
        if found.reason is not None:
            raise HostRefused(409, _REASONS[found.reason])
        now = {item["code"] for item in found.unmet}
        if now - agreed:
            raise HubError(
                409,
                "head_moved",
                "The PR changed since the app showed it: nothing was merged. Look again.",
            )
        used = await github.host.merge(ref, method, head)
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    reader_of(request, github).forget(ref)
    log.info(
        "Hub: %s merged (%s) without waiting for %s from device %s",
        ref.label,
        used,
        ", ".join(sorted(now)) or "anything",
        me.id,
    )
    # The user's own merge is no news (no push, nothing unread).
    path = await _after_action(github, target.path, ref, extra={ENDED_BY_USER: True})
    pr = _present_pr(request, github, path, _fallback(target, status="merged"))
    return respond(request, {"pr": pr})
