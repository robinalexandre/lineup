"""What a pull request, a pipeline run and an issue are related to (docs/hub-api.md §7.1,
``related``): built from what ``GET /dev`` already holds and from the links the syncs kept
(the PRs a GitHub run names, the PRs a GitHub issue's timeline names), never by asking a
host when the app opens a page.

- A PR: the issues its description closes or mentions (``Closes #12``, ``acme/api#3``, an
  issue's link; on Azure DevOps ``#12`` is a work item), the issues whose timeline names it,
  its runs (same repository and branch), and the deployment waiting for a review on its
  branch.
- A run: its PR (named by the host, by a ``refs/pull/N`` or ``refs/merge-requests/N`` ref,
  or a PR of the same repository and branch); with none, its branch or tag.
- An issue: the PRs that close or mention it, from their descriptions and its timeline.

Each item says whether the hub lists it (``id``, opened in the app) and links the host.
Open PRs come first. Pure functions: ``hub_dev`` calls ``attach``.
"""

from __future__ import annotations

import re
import urllib.parse
from dataclasses import dataclass, field
from typing import Any

from lineup_agent import hub_prs

LIMIT = 12
RUNS_PER_PR = 3
TITLE = 300
NAME = 80

_GITHUB_PLACE = re.compile(r"https://github\.com/(?P<owner>[^/?#]+)/(?P<repo>[^/?#]+)")
_ADO_PLACE = re.compile(
    r"https://(?:dev\.azure\.com/(?P<org>[^/?#]+)|(?P<org2>[^./]+)\.visualstudio\.com)"
    r"/(?P<project>[^/?#]+)/(?:_git/(?P<repo>[^/?#]+))?"
)
# ``#12``, ``acme/api#12`` or ``group/sub/project#12``, not inside a word, a link or ``AB#12``.
_REF = re.compile(r"(?<![\w/#!&.-])(?:(?P<path>[\w.-]+(?:/[\w.-]+)+))?#(?P<number>\d{1,7})\b")
_URL = re.compile(r"https://[^\s<>()\[\]\"'`]+")
_CLOSING = re.compile(
    r"(?:\bclose[sd]?|\bfix(?:e[sd])?|\bresolve[sd]?|\bimplement(?:s|ed)?)\s*:?\s*$", re.I
)
_SAFE_LINK = re.compile(r"https://[\w.-]+(?::\d+)?/[\w./%-]+")
_PULL_REF = re.compile(r"refs/(?:pull|merge-requests)/(?P<number>\d+)/(?:head|merge)")
_PR_STATES = {
    "open": "open",
    "active": "open",
    "merged": "merged",
    "completed": "merged",
    "closed": "closed",
    "abandoned": "closed",
}
_ORDER = {"open": 0, "waiting": 0, "merged": 1, "closed": 2}


def place_of(url: str, repo: str = "") -> str:
    """One spelling of the repository an item lives in, ``host:path`` in lower case; ``repo``
    names an Azure DevOps run's repository, which its link does not. "" when unknown."""
    host = hub_prs.host_of(url)
    if host == "github" and (match := _GITHUB_PLACE.match(url)):
        return f"github:{match['owner']}/{match['repo']}".lower()
    if host == "gitlab":
        parts = urllib.parse.urlsplit(url)
        path = urllib.parse.unquote(parts.path.strip("/").split("/-/")[0])
        return f"gitlab:{parts.hostname}/{path}".lower() if path else ""
    if host == "ado" and (match := _ADO_PLACE.match(url)):
        name = match["repo"] or repo
        if not name:
            return ""
        org = match["org"] or match["org2"]
        parts = (org, match["project"], name)
        return "ado:" + "/".join(urllib.parse.unquote(p) for p in parts).lower()
    return ""


def _base(url: str) -> str:
    """The repository's own link, as its items' links start."""
    host = hub_prs.host_of(url)
    if host == "github" and (match := _GITHUB_PLACE.match(url)):
        return f"https://github.com/{match['owner']}/{match['repo']}"
    if host == "gitlab":
        return url.split("/-/")[0]
    return ""


def _ado_project(url: str) -> str:
    match = _ADO_PLACE.match(url)
    if match is None:
        return ""
    if match["org"]:
        return f"https://dev.azure.com/{match['org']}/{match['project']}"
    return f"https://{match['org2']}.visualstudio.com/{match['project']}"


def _pr_link(url: str, repo: str, number: int) -> str | None:
    """The link of PR ``number`` of the repository ``url`` (an item of it) lives in."""
    host = hub_prs.host_of(url)
    if host == "github" and (base := _base(url)):
        return f"{base}/pull/{number}"
    if host == "gitlab" and (base := _base(url)):
        return f"{base}/-/merge_requests/{number}"
    if host == "ado" and (project := _ado_project(url)):
        name = (_ADO_PLACE.match(url) or {"repo": None})["repo"] or urllib.parse.quote(repo)
        return f"{project}/_git/{name}/pullrequest/{number}" if name else None
    return None


def _branch_link(url: str, repo: str, branch: str) -> str | None:
    host = hub_prs.host_of(url)
    name = urllib.parse.quote(branch, safe="/")
    if host == "github" and (base := _base(url)):
        return f"{base}/tree/{name}"
    if host == "gitlab" and (base := _base(url)):
        return f"{base}/-/tree/{name}"
    if host == "ado" and (project := _ado_project(url)) and repo:
        return f"{project}/_git/{urllib.parse.quote(repo)}?version=GB{urllib.parse.quote(branch)}"
    return None


def _item(
    kind: str,
    host: str,
    url: str | None,
    *,
    item_id: str | None = None,
    repo: str = "",
    number: int | None = None,
    title: str | None = None,
    state: str | None = None,
    relation: str | None = None,
) -> dict[str, Any]:
    return {
        "kind": kind,
        "id": item_id,
        "host": host,
        "repo": hub_prs.plain(repo, NAME),
        "number": number,
        "title": hub_prs.plain(title, TITLE) if title else None,
        "state": state,
        "url": url,
        "relation": relation,
    }


def _number(value: Any) -> int | None:
    if isinstance(value, int) and not isinstance(value, bool) and value > 0:
        return value
    if isinstance(value, str) and value.isdigit() and int(value) > 0:
        return int(value)
    return None


@dataclass
class Known:
    """What ``GET /dev`` holds, as it shows it, and what the syncs kept beside it."""

    prs: list[dict[str, Any]]
    recent: list[dict[str, Any]]
    reviews: list[dict[str, Any]]
    builds: list[dict[str, Any]]
    issues: list[dict[str, Any]]
    # A PR's description and source branch by its id (a recent one's too).
    texts: dict[str, tuple[str, str]] = field(default_factory=dict)
    # The PR numbers a run's host named, by the run's id.
    run_prs: dict[str, list[int]] = field(default_factory=dict)
    # The PRs an issue's timeline named, by the issue's id: {url, number, title, state}.
    issue_links: dict[str, list[dict[str, Any]]] = field(default_factory=dict)
    # The deployments waiting for a review, as hub_deployments lists them.
    deployments: list[dict[str, Any]] = field(default_factory=list)


@dataclass
class _Index:
    by_number: dict[tuple[str, str, int], dict[str, Any]] = field(default_factory=dict)
    by_url: dict[str, dict[str, Any]] = field(default_factory=dict)
    by_branch: dict[tuple[str, str], list[dict[str, Any]]] = field(default_factory=dict)
    runs: dict[tuple[str, str], list[dict[str, Any]]] = field(default_factory=dict)


def _space(host: str, kind: str) -> str:
    """GitHub numbers PRs and issues in one series; GitLab and Azure DevOps apart."""
    return "n" if host == "github" else ("issue" if kind == "issue" else "pr")


def _pr_item(pr: dict[str, Any], kind: str = "pr", relation: str | None = None) -> dict[str, Any]:
    state = _PR_STATES.get(str(pr.get("status") or "open"), "open")
    return _item(
        kind,
        pr["host"],
        pr["url"],
        item_id=pr["id"],
        repo=pr["repo"],
        number=pr["number"] or None,
        title=pr["title"],
        state=state,
        relation=relation,
    )


def _issue_item(issue: dict[str, Any], relation: str | None = None) -> dict[str, Any]:
    return _item(
        "issue",
        hub_prs.host_of(issue["url"]),
        issue["url"],
        item_id=issue["id"],
        repo=issue["repo"],
        number=issue["number"] or None,
        title=issue["title"],
        state="open" if issue["state"] == "open" else "closed",
        relation=relation,
    )


def _index(known: Known) -> _Index:
    index = _Index()
    listed = [
        *(("issue", issue, _issue_item(issue)) for issue in known.issues),
        *(("pr", pr, _pr_item(pr, "review")) for pr in known.reviews),
        *(("pr", pr, _pr_item(pr)) for pr in known.recent),
        *(("pr", pr, _pr_item(pr)) for pr in known.prs),
    ]
    for kind, row, item in listed:
        place = place_of(row["url"])
        if place and item["number"]:
            index.by_number[(place, _space(item["host"], kind), item["number"])] = item
        index.by_url[hub_prs.same_pr(row["url"])] = item
    for pr in (*known.prs, *known.recent):
        source = known.texts.get(pr["id"], ("", ""))[1]
        if (place := place_of(pr["url"])) and source:
            index.by_branch.setdefault((place, source.lower()), []).append(
                index.by_url[hub_prs.same_pr(pr["url"])]
            )
    for run in known.builds:
        place = place_of(run["url"], run["repo"])
        if place and run["branch"]:
            index.runs.setdefault((place, run["branch"].lower()), []).append(run)
    return index


def _refs(text: str, url: str) -> list[tuple[str, str, int, str | None, str]]:
    """``(place, space, number, link, relation)`` of what a PR's description names."""
    host = hub_prs.host_of(url)
    here = place_of(url)
    found: list[tuple[str, str, int, str | None, str]] = []

    def relation(start: int) -> str:
        return "closes" if _CLOSING.search(text[max(0, start - 30) : start]) else "mentions"

    for match in _URL.finditer(text):
        link = match.group(0).rstrip(".,;:!?")
        if hub_prs.link_host(link) != hub_prs.link_host(url):
            continue
        target = hub_prs.GITHUB_ISSUE_URL.match(link) or hub_prs.GITLAB_ISSUE_URL.match(link)
        pull = hub_prs.pr_match(link)
        hit = target or pull
        if hit is None or not _SAFE_LINK.fullmatch(hit.group(0)) or not (place := place_of(link)):
            continue
        kind = "issue" if target is not None else "pr"
        space = _space(hub_prs.host_of(link), kind)
        found.append((place, space, int(hit["id"]), hit.group(0), relation(match.start())))
    for match in _REF.finditer(_URL.sub(" ", text)):
        number = int(match["number"])
        path = match["path"]
        rel = relation(match.start())
        if host == "github":
            owner_repo = path or here.removeprefix("github:")
            if path and path.count("/") != 1:
                continue
            link = f"https://github.com/{owner_repo}/issues/{number}"
            found.append((f"github:{owner_repo}".lower(), "n", number, link, rel))
        elif host == "gitlab":
            base = _base(url)
            if path:
                parts = urllib.parse.urlsplit(url)
                base = f"https://{parts.netloc}/{path}"
            found.append(
                (place_of(base + "/-/issues/1"), "issue", number, f"{base}/-/issues/{number}", rel)
            )
        elif host == "ado" and not path and (project := _ado_project(url)):
            found.append(("", "workitem", number, f"{project}/_workitems/edit/{number}", rel))
    return found


def _ordered(items: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """One per link (a "closes" wins over a "mentions", a listed one over a link alone),
    open ones first, then by kind, newest number first."""
    kept: dict[str, dict[str, Any]] = {}
    for item in items:
        key = hub_prs.same_pr(item["url"]) if item["url"] else f"{item['kind']}:{item['title']}"
        was = kept.get(key)
        if was is None:
            kept[key] = item
            continue
        better = dict(was)
        if was["id"] is None and item["id"] is not None:
            better = {**item, "relation": was["relation"] or item["relation"]}
        if item["relation"] == "closes":
            better["relation"] = "closes"
        kept[key] = better
    rank = {"issue": 0, "pr": 1, "review": 1, "run": 2, "deployment": 3, "branch": 4}
    return sorted(
        kept.values(),
        key=lambda item: (
            rank.get(item["kind"], len(rank)),
            _ORDER.get(item["state"] or "", 1) if item["kind"] in ("pr", "review", "issue") else 0,
            -(item["number"] or 0),
        ),
    )[:LIMIT]


def _run_item(run: dict[str, Any]) -> dict[str, Any]:
    return _item(
        "run",
        run["host"],
        run["url"],
        item_id=run["id"],
        repo=run["repo"],
        number=_number(run["number"]),
        title=run["pipeline"],
        state=run["status"],
    )


def attach(known: Known) -> None:
    """Sets ``related`` on every PR, recent PR, run and issue of ``known``."""
    index = _index(known)
    for_issue: dict[str, list[dict[str, Any]]] = {issue["id"]: [] for issue in known.issues}
    issue_by_id = {issue["id"]: issue for issue in known.issues}
    pr_by_url = {hub_prs.same_pr(pr["url"]): pr for pr in (*known.prs, *known.recent)}
    for_pr: dict[str, list[dict[str, Any]]] = {pr["id"]: [] for pr in (*known.prs, *known.recent)}

    for issue_id, links in known.issue_links.items():
        issue = issue_by_id.get(issue_id)
        if issue is None:
            continue
        for link in links:
            url = link.get("url")
            if not isinstance(url, str) or hub_prs.pr_match(url) is None:
                continue
            listed = index.by_url.get(hub_prs.same_pr(url))
            if listed is not None:
                for_issue[issue_id].append({**listed, "relation": "mentions"})
            else:
                state = link.get("state")
                for_issue[issue_id].append(
                    _item(
                        "pr",
                        hub_prs.host_of(url),
                        url,
                        repo=hub_prs.pr_match(url)["repo"],  # type: ignore[index]
                        number=_number(link.get("number")),
                        title=link.get("title") if isinstance(link.get("title"), str) else None,
                        state=state if state in ("open", "merged", "closed") else None,
                        relation="mentions",
                    )
                )
            if (pr := pr_by_url.get(hub_prs.same_pr(url))) is not None:
                for_pr[pr["id"]].append(_issue_item(issue, "mentions"))

    for pr in (*known.prs, *known.recent):
        description, source = known.texts.get(pr["id"], ("", ""))
        found = for_pr[pr["id"]]
        mine = index.by_url[hub_prs.same_pr(pr["url"])]
        for place, space, number, link, relation in _refs(description, pr["url"]):
            listed = index.by_number.get((place, space, number)) if place else None
            if (
                listed is not None
                and listed["url"]
                and hub_prs.same_pr(listed["url"]) == hub_prs.same_pr(pr["url"])
            ):
                continue
            if listed is not None:
                found.append({**listed, "relation": relation})
                if listed["kind"] == "issue" and listed["id"] in for_issue:
                    for_issue[listed["id"]].append({**mine, "relation": relation})
            elif link is not None:
                is_pr = space == "pr" or "/pull/" in link or "/merge_requests/" in link
                found.append(
                    _item(
                        "pr" if is_pr else "issue",
                        hub_prs.host_of(pr["url"]),
                        link,
                        repo=place.rpartition("/")[2] if place else pr["repo"],
                        number=number,
                        relation=relation,
                    )
                )
        place = place_of(pr["url"])
        if source and place and _PR_STATES.get(pr.get("status", "open"), "open") == "open":
            runs = index.runs.get((place, source.lower()), [])
            named = [
                run
                for run in known.builds
                if pr["number"] in known.run_prs.get(run["id"], [])
                and place_of(run["url"], run["repo"]) == place
            ]
            seen: set[str] = set()
            for run in [*named, *runs]:
                if run["id"] not in seen and len(seen) < RUNS_PER_PR:
                    seen.add(run["id"])
                    found.append(_run_item(run))
            for deployment in known.deployments:
                where = f"github:{deployment.get('owner', '')}/{deployment.get('repo', '')}".lower()
                if where == place and str(deployment.get("branch") or "").lower() == source.lower():
                    found.append(
                        _item(
                            "deployment",
                            "github",
                            deployment.get("url"),
                            item_id=deployment.get("id"),
                            repo=str(deployment.get("repo") or ""),
                            number=_number(deployment.get("number")),
                            title=str(deployment.get("workflow") or ""),
                            state="waiting",
                        )
                    )

    for run in known.builds:
        place = place_of(run["url"], run["repo"])
        found: list[dict[str, Any]] = []
        numbers = list(known.run_prs.get(run["id"], []))
        if match := _PULL_REF.search(run["branch"]):
            numbers.append(int(match["number"]))
        for number in numbers:
            listed = (
                index.by_number.get((place, _space(run["host"], "pr"), number)) if place else None
            )
            if listed is not None and listed["kind"] in ("pr", "review"):
                found.append({**listed, "relation": None})
            elif (link := _pr_link(run["url"], run["repo"], number)) is not None:
                found.append(_item("pr", run["host"], link, repo=run["repo"], number=number))
        if place and run["branch"]:
            found += [
                {**item, "relation": None}
                for item in index.by_branch.get((place, run["branch"].lower()), [])
            ]
        if not found and run["branch"] and not _PULL_REF.search(run["branch"]):
            found.append(
                _item(
                    "branch",
                    run["host"],
                    _branch_link(run["url"], run["repo"], run["branch"]),
                    repo=run["repo"],
                    title=run["branch"],
                )
            )
        run["related"] = _ordered(found)

    for pr in (*known.prs, *known.recent):
        pr["related"] = _ordered(for_pr[pr["id"]])
    for issue in known.issues:
        issue["related"] = _ordered(for_issue[issue["id"]])
