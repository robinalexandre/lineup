"""Stacked pull requests (docs/hub-api.md §7.4, feature ``dev_pr_stacks``): a PR whose base
branch is another PR's branch. ``GET /dev/prs/{id}/stack`` shows the stack a PR is in, read
on GitHub now, and ``POST /dev/prs/{id}/stack`` opens a PR on top of an open one.

The stack is found from the branches alone: the PR above is the one whose head branch is this
PR's base, the PRs below are the open ones whose base is this PR's head branch. A merged or
closed PR above ends the walk up (its own base is history) and says the base is gone. A branch
met twice is a cycle, which stops the walk; two PRs on the same base are a fork, which lists
both. The walk is capped, and says so.
"""

from __future__ import annotations

import logging
import re
from typing import Any
from urllib.parse import quote

from fastapi import APIRouter, Request, Response

from lineup_agent import hub_prs
from lineup_agent.hub import ROUTE, AppDevice, HubError, invalid, read_json, respond
from lineup_agent.hub_github import (
    DONE,
    WATCH,
    HostDown,
    HostRefused,
    HubGitHub,
    PullRef,
    pull_ref,
    record_name,
)
from lineup_agent.hub_pr_actions import (
    REF_CHARS,
    TITLE_CHARS,
    Target,
    _head,
    _host_error,
    _now,
    _resolve,
    checked_description,
    checked_title,
)

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

ABOVE = 10
BELOW_DEPTH = 5
MEMBERS = 30
LISTINGS = 12
PER_LISTING = 30
_BRANCH = re.compile(r"[A-Za-z0-9._/-]{1,200}")


def _state(pull: dict[str, Any]) -> str:
    return (
        "merged" if pull.get("merged_at") else "closed" if pull.get("state") == "closed" else "open"
    )


def _repo_of(side: Any) -> str:
    repo = side.get("repo") if isinstance(side, dict) else None
    name = repo.get("full_name") if isinstance(repo, dict) else None
    return name.lower() if isinstance(name, str) else ""


def _ref_of(side: Any) -> str:
    ref = side.get("ref") if isinstance(side, dict) else None
    return hub_prs.plain(ref, REF_CHARS) if isinstance(ref, str) else ""


def _member(github: HubGitHub, pull: dict[str, Any], **extra: Any) -> dict[str, Any] | None:
    number = pull.get("number")
    url = pull.get("html_url")
    if not isinstance(number, int) or isinstance(number, bool) or not isinstance(url, str):
        return None
    if pull_ref(url) is None:
        return None
    name = record_name(url)
    tracked = github.cache.file(f"{WATCH}/{name}") or github.cache.file(f"{DONE}/{name}")
    return {
        "number": number,
        "title": hub_prs.plain(pull.get("title"), TITLE_CHARS) or "",
        "state": _state(pull),
        "draft": pull.get("draft") is True,
        "url": url,
        "head": _ref_of(pull.get("head")),
        "base": _ref_of(pull.get("base")),
        "id": name.removesuffix(".json") if tracked is not None else None,
        **extra,
    }


class _Listings:
    """The PR listings a walk may ask for: a few, so a long stack cannot flood GitHub."""

    def __init__(self, github: HubGitHub, ref: PullRef) -> None:
        self.github = github
        self.ref = ref
        self.left = LISTINGS
        self.cut = False

    async def pulls(self, query: str) -> list[dict[str, Any]]:
        if self.left <= 0:
            self.cut = True
            return []
        self.left -= 1
        found = await self.github.host.call(
            "GET", f"repos/{self.ref.owner}/{self.ref.repo}/pulls?{query}&per_page={PER_LISTING}"
        )
        if not isinstance(found, list):
            raise HostDown("GitHub answered oddly.")
        return [p for p in found if isinstance(p, dict)]


async def _parent(listings: _Listings, base: str) -> dict[str, Any] | None:
    """The PR whose head branch, in this repository, is ``base``: an open one first, then a
    merged one, then a closed one; the newest of those."""
    ref = listings.ref
    found = await listings.pulls(f"state=all&head={quote(f'{ref.owner}:{base}', safe='/:')}")
    repo = f"{ref.owner}/{ref.repo}".lower()
    same = [
        p
        for p in found
        if _ref_of(p.get("head")) == base
        and _repo_of(p.get("head")) == repo
        and isinstance(p.get("number"), int)
    ]
    opened = [p for p in same if _state(p) == "open"]
    if opened:
        return max(opened, key=lambda p: p["number"])
    # Several finished PRs from one branch mean a long-lived branch, not a stack base.
    return same[0] if len(same) == 1 else None


async def _children(listings: _Listings, head: str) -> list[dict[str, Any]]:
    found = await listings.pulls(f"state=open&base={quote(head, safe='/')}")
    return sorted(
        (p for p in found if _ref_of(p.get("base")) == head and isinstance(p.get("number"), int)),
        key=lambda p: p["number"],
    )


async def read_stack(github: HubGitHub, ref: PullRef, pull: dict[str, Any]) -> dict[str, Any]:
    """The stack ``pull`` (a PR as GitHub's REST API gives it) is in, root first, then the PRs
    stacked on it, each after the one it is stacked on."""
    me = _member(github, pull, current=True)
    if me is None:
        raise HostDown("GitHub answered oddly.")
    listings = _Listings(github, ref)
    seen = {me["number"]}
    above: list[dict[str, Any]] = []
    cycle = False
    base = me["base"]
    trunk = (pull.get("base") or {}).get("repo") or {}
    default = trunk.get("default_branch") if isinstance(trunk, dict) else None
    while base and base != default and len(above) < ABOVE:
        parent = await _parent(listings, base)
        if parent is None:
            break
        if parent["number"] in seen:
            cycle = True
            break
        seen.add(parent["number"])
        member = _member(github, parent, current=False)
        if member is None:
            break
        above.append(member)
        if member["state"] != "open":
            break
        base = member["base"]
    if len(above) >= ABOVE:
        listings.cut = True
    above.reverse()
    for depth, member in enumerate(above):
        member["depth"] = depth
        member["parent"] = above[depth - 1]["number"] if depth else None
    me["depth"] = len(above)
    me["parent"] = above[-1]["number"] if above else None

    below: list[dict[str, Any]] = []
    forks = False

    async def descend(member: dict[str, Any]) -> None:
        nonlocal cycle, forks
        if member["depth"] - me["depth"] >= BELOW_DEPTH:
            listings.cut = True
            return
        kids = await _children(listings, member["head"]) if member["head"] else []
        if len(kids) > 1:
            forks = True
        for kid in kids:
            if kid["number"] in seen:
                cycle = True
                continue
            if len(above) + len(below) + 1 >= MEMBERS:
                listings.cut = True
                return
            seen.add(kid["number"])
            child = _member(github, kid, current=False)
            if child is None:
                continue
            child |= {"parent": member["number"], "depth": member["depth"] + 1}
            below.append(child)
            await descend(child)

    await descend(me)
    return {
        "stack": [*above, me, *below],
        "forks": forks,
        "cycle": cycle,
        "truncated": listings.cut,
        "base_gone": bool(above) and above[-1]["state"] != "open",
    }


def _branch(body: dict[str, Any]) -> str:
    branch = body.get("branch")
    if (
        not isinstance(branch, str)
        or not _BRANCH.fullmatch(branch)
        or ".." in branch
        or branch.startswith(("/", "-"))
        or branch.endswith(("/", ".lock", "."))
        or "//" in branch
    ):
        raise invalid("branch", "branch is the name of a branch of this repository.")
    return branch


async def _pull(github: HubGitHub, target: Target) -> dict[str, Any]:
    pull = await github.host.call("GET", target.ref.path)
    if not isinstance(pull, dict):
        raise HostDown("GitHub answered oddly.")
    return pull


@router.get("/dev/prs/{pr_id}/stack")
async def get_stack(pr_id: str, request: Request, me: AppDevice) -> Response:
    """The stack of PRs this one is in, read on GitHub now."""
    github, target = await _resolve(request, pr_id, acting=False)
    try:
        found = await read_stack(github, target.ref, await _pull(github, target))
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    return respond(request, found)


@router.post("/dev/prs/{pr_id}/stack")
async def open_on_top(pr_id: str, request: Request, me: AppDevice) -> Response:
    """Open a PR from ``branch`` onto this PR's branch: the new PR's base is this PR's head
    branch, so it shows what comes after this one. The head commit is the one the app showed."""
    body = await read_json(request, 256 * 1024)
    github, target = await _resolve(request, pr_id, acting=True)
    head = _head(body)
    branch = _branch(body)
    title = checked_title(body.get("title"))
    description = checked_description(body.get("description", ""))
    draft = body.get("draft", False)
    if not isinstance(draft, bool):
        raise invalid("draft", "draft is true or false.")
    ref = target.ref
    try:
        found = await _now(github, request, target, head)
        if found.state != "open":
            raise HostRefused(
                409, f"The PR is {found.state}: nothing can be stacked on a PR that is not open."
            )
        pull = await _pull(github, target)
        below = _ref_of(pull.get("head"))
        if _repo_of(pull.get("head")) != f"{ref.owner}/{ref.repo}".lower() or not below:
            raise HostRefused(
                409, "The PR's branch is in another repository: a PR cannot be stacked on it."
            )
        stack = await read_stack(github, ref, pull)
        taken = {below, _ref_of(pull.get("base"))} | {m["head"] for m in stack["stack"]}
        taken.add(stack["stack"][0]["base"])
        if branch in taken:
            raise HostRefused(
                409, "That branch is already in this stack: a PR on it would close a loop."
            )
        made = await github.host.call(
            "POST",
            f"repos/{ref.owner}/{ref.repo}/pulls",
            {"title": title, "head": branch, "base": below, "body": description, "draft": draft},
        )
    except (HostDown, HostRefused) as exc:
        raise _host_error(exc) from exc
    shown = _member(github, made, current=False) if isinstance(made, dict) else None
    if shown is None:
        raise HubError(502, "upstream", "GitHub answered oddly.")
    log.info("Hub: PR %s opened on top of %s from device %s", shown["url"], ref.label, me.id)
    return respond(request, {"pull": shown}, 201)
