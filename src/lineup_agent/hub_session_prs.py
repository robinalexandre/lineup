"""Which pull requests a coding session works on, and which sessions work on a pull request
(docs/hub-api.md §7.1 and §8.3).

A session links to a PR when its transcript linked it (Claude Code's ``pr-link`` lines, which
the uploader sends as ``prs``), and when it was on that PR's source branch in a folder of
that repository (its own name, or a folder where a session linked a PR of that repository).
The default branches link nothing. The PRs and their states are the dev activity's (§7), so
without it a session keeps its own links with no state.

A session is named after its latest PR (``pr``) and is done with its PRs (``pr_state``
``done``) only once it links at least one and none of them is open: every one known to be
merged or closed.
"""

from __future__ import annotations

import logging
from collections.abc import Iterable
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any

from lineup_agent import hub_prs
from lineup_agent.hub import HubError

if TYPE_CHECKING:
    from fastapi import Request

    from lineup_agent.hub_sessions import SessionStore

log = logging.getLogger(__name__)

OPEN, MERGED, CLOSED = "open", "merged", "closed"
_MERGED = frozenset({"merged", "completed"})
_CLOSED = frozenset({"closed", "abandoned"})
# The sessions a PR row names, newest first.
SESSIONS_PER_PR = 5
TITLE = 300


def pr_status(raw: Any) -> str:
    """``open``, ``merged`` or ``closed`` from a host's status (Azure DevOps' ``active``,
    ``completed`` and ``abandoned`` included)."""
    status = str(raw or "").casefold()
    if status in _MERGED:
        return MERGED
    if status in _CLOSED:
        return CLOSED
    return OPEN


@dataclass(frozen=True, slots=True)
class KnownPr:
    """A PR the dev activity holds, open or ended."""

    id: str
    url: str
    owner_repo: str
    repo: str
    number: int
    source: str
    status: str
    title: str


def known_pr(pr_id: str, url: str, seen: dict[str, Any]) -> KnownPr | None:
    match = hub_prs.pr_match(url)
    if match is None:
        return None
    owner = match["owner"] if "owner" in match.groupdict() else match["project"]
    return KnownPr(
        id=pr_id,
        url=url,
        owner_repo=f"{owner}/{match['repo']}",
        repo=match["repo"],
        number=int(match["id"]),
        source=hub_prs.plain(seen.get("source") or "", 250),
        status=pr_status(seen.get("status")),
        title=hub_prs.plain(seen.get("title") or "", TITLE),
    )


@dataclass
class PrIndex:
    """The dev activity's PRs, looked up by link, by repository and number, and by branch."""

    by_id: dict[str, KnownPr] = field(default_factory=dict)
    by_url: dict[str, KnownPr] = field(default_factory=dict)
    by_ref: dict[tuple[str, int], KnownPr] = field(default_factory=dict)
    by_branch: dict[str, list[KnownPr]] = field(default_factory=dict)

    @classmethod
    def of(cls, prs: Iterable[KnownPr]) -> PrIndex:
        index = cls()
        for pr in prs:
            if pr.id in index.by_id:
                continue
            index.by_id[pr.id] = pr
            index.by_url.setdefault(hub_prs.same_pr(pr.url), pr)
            index.by_ref.setdefault((pr.owner_repo.casefold(), pr.number), pr)
            if pr.source and pr.source not in hub_prs.MAIN_BRANCHES:
                index.by_branch.setdefault(pr.source, []).append(pr)
        return index

    def find(self, link: dict[str, Any]) -> KnownPr | None:
        """The PR a session's own link names: by its URL, else by its repository and number."""
        url = link.get("url")
        if isinstance(url, str) and (found := self.by_url.get(hub_prs.same_pr(url))):
            return found
        repo, number = link.get("repo"), link.get("number")
        if isinstance(repo, str) and isinstance(number, int):
            return self.by_ref.get((repo.casefold(), number))
        return None

    @property
    def numbers(self) -> set[int]:
        return {pr.number for pr in self.by_id.values()}


def index_of(watch: hub_prs.Watch, states: dict[str, hub_prs.PrState]) -> PrIndex:
    """Every PR the dev activity holds: the followed ones as ``status`` shows them (the
    snapshot's newer state), then the ended ones of ``done/``."""
    prs = []
    for pr_id, entry in watch.records.items():
        state = states.get(pr_id)
        seen = state.row if state is not None else entry.get("seen") or {}
        if (found := known_pr(pr_id, entry["url"], seen)) is not None:
            prs.append(found)
    for pr_id, entry in watch.done.items():
        if (found := known_pr(pr_id, entry["url"], entry.get("seen") or {})) is not None:
            prs.append(found)
    return PrIndex.of(prs)


def _same_repo(folder: Any, pr: KnownPr, folders: dict[str, set[str]]) -> bool:
    if not isinstance(folder, str) or not folder:
        return False
    name = folder.casefold()
    return name == pr.repo.casefold() or name in folders.get(pr.owner_repo.casefold(), set())


def _entry(link: dict[str, Any] | None, pr: KnownPr | None) -> dict[str, Any]:
    return {
        "repo": link.get("repo") if link else pr.owner_repo if pr else None,
        "number": link.get("number") if link else pr.number if pr else None,
        "url": (link.get("url") if link else None) or (pr.url if pr else None),
        "id": pr.id if pr else None,
        "status": pr.status if pr else None,
        "title": (pr.title or None) if pr else None,
    }


def prs_of(
    session: dict[str, Any],
    branches: list[str],
    index: PrIndex | None,
    folders: dict[str, set[str]],
) -> list[dict[str, Any]]:
    """The PRs the session works on, oldest first: its own links, and the PRs of the
    branches it was on in a folder of their repository, in the order it was on them."""
    order = {name: place for place, name in enumerate(branches)}
    found: list[tuple[int, int, dict[str, Any]]] = []
    seen: set[str] = set()
    for link in session.get("prs") or []:
        if not isinstance(link, dict):
            continue
        pr = index.find(link) if index is not None else None
        if pr is not None:
            if pr.id in seen:
                continue
            seen.add(pr.id)
        place = order.get(pr.source, -1) if pr is not None else -1
        found.append((place, len(found), _entry(link, pr)))
    if index is not None:
        for name in branches:
            for pr in index.by_branch.get(name, []):
                if pr.id not in seen and _same_repo(session.get("repo"), pr, folders):
                    seen.add(pr.id)
                    found.append((order[name], len(found), _entry(None, pr)))
    return [entry for _, _, entry in sorted(found, key=lambda item: item[:2])]


def pr_state(prs: list[dict[str, Any]]) -> str | None:
    """``open`` while one of the session's PRs is open, ``done`` once it links some and
    every one is merged or closed, else None (no PR, or one whose state is not known)."""
    statuses = [pr.get("status") for pr in prs]
    if OPEN in statuses:
        return OPEN
    if statuses and all(status in (MERGED, CLOSED) for status in statuses):
        return "done"
    return None


def with_prs(session: dict[str, Any], prs: list[dict[str, Any]]) -> dict[str, Any]:
    session["prs"] = prs
    session["pr"] = prs[-1] if prs else None
    session["pr_state"] = pr_state(prs)
    return session


def enrich(store: SessionStore, sessions: Iterable[dict[str, Any]], index: PrIndex | None) -> None:
    """Each summary's ``prs`` (with their ids and states), ``pr`` and ``pr_state``."""
    sessions = list(sessions)
    branches = store.branches_of([s["id"] for s in sessions]) if index is not None else {}
    folders = store.pr_folders() if index is not None else {}
    for session in sessions:
        with_prs(session, prs_of(session, branches.get(session["id"], []), index, folders))


def worktree_prs(
    store: SessionStore,
    machine: str,
    worktrees: list[dict[str, Any]],
    index: PrIndex | None,
) -> dict[str, list[dict[str, Any]]]:
    """For each worktree a runner reported (``id``, ``repo``, ``branch``, ``sessions``),
    the PRs it works on: those of its sessions on that computer, and those of its branch
    in its folder's repository."""
    ids = sorted({session_id for worktree in worktrees for session_id in worktree["sessions"]})
    summaries = {
        session_id: summary
        for session_id, summary in store.summaries_of(ids).items()
        if summary["machine"] == machine
    }
    branches = store.branches_of(list(summaries)) if index is not None else {}
    folders = store.pr_folders() if index is not None else {}
    found: dict[str, list[dict[str, Any]]] = {}
    for worktree in worktrees:
        prs: dict[str, dict[str, Any]] = {}
        for session_id in worktree["sessions"]:
            summary = summaries.get(session_id)
            if summary is None:
                continue
            for pr in prs_of(summary, branches.get(session_id, []), index, folders):
                prs.setdefault(pr["id"] or f"{pr['repo']}#{pr['number']}", pr)
        if index is not None:
            for pr in index.by_branch.get(worktree["branch"], []):
                if _same_repo(worktree["repo"], pr, folders):
                    prs.setdefault(pr.id, _entry(None, pr))
        found[worktree["id"]] = list(prs.values())
    return found


def session_link(session: dict[str, Any]) -> dict[str, Any]:
    """What a PR row shows of a session working on it."""
    return {
        "id": session["id"],
        "machine": session["machine"],
        "title": session["title"],
        "branch": session["branch"],
        "kind": session["kind"],
        "last_at": session["last_at"],
        "open": session["open"],
        "state": session["state"],
    }


def sessions_by_pr(store: SessionStore, index: PrIndex) -> dict[str, list[dict[str, Any]]]:
    """For each PR id, the sessions working on it, newest first, at most SESSIONS_PER_PR."""
    if not index.by_id:
        return {}
    candidates = store.linking(index.numbers, index.by_branch)
    folders = store.pr_folders() if candidates else {}
    found: dict[str, list[dict[str, Any]]] = {}
    for session, branches in candidates:
        for pr in prs_of(session, branches, index, folders):
            listed = found.setdefault(pr["id"], []) if pr["id"] else None
            if listed is not None and len(listed) < SESSIONS_PER_PR:
                listed.append(session_link(session))
    return found


def pr_index(request: Request) -> PrIndex | None:
    """The dev activity's PRs, None on a server that follows none (hub_dev sets it), or
    when they cannot be read: the sessions are then shown with their own links alone."""
    build = getattr(request.app.state, "hub_pr_index", None)
    if build is None:
        return None
    try:
        return build(request)
    except HubError:
        return None
    except Exception:
        log.exception("the sessions' pull requests could not be read")
        return None
