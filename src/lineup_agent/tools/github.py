"""Pull requests waiting for the user on GitHub, across every repository they can see."""

from __future__ import annotations

import asyncio
import re
from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Any

import httpx

from lineup_agent.github_limits import CORE, SEARCH, GitHubLimits, reached
from lineup_agent.tools.base import Tool, ToolContext, ToolError

API_URL = "https://api.github.com"
MAX_PER_GROUP = 10
_PULL = re.compile(r"https://github\.com/([\w.-]+)/([\w.-]+)/pull/(\d+)")

QUERIES = {
    "review_requested": "is:pr is:open archived:false review-requested:@me",
    "changes_requested_on_mine": "is:pr is:open archived:false author:@me review:changes_requested",
    "approved_mine": "is:pr is:open archived:false author:@me review:approved",
}


@dataclass(frozen=True)
class PullState:
    # "open", "merged", or "closed" without a merge.
    state: str
    created_at: str
    # When it was merged or closed, "" while it is open.
    closed_at: str = ""


class GitHub:
    def __init__(
        self,
        http: httpx.AsyncClient,
        token: str,
        api_url: str = API_URL,
        limits: GitHubLimits | None = None,
    ) -> None:
        self._http = http
        self._token = token
        self._api_url = api_url.rstrip("/")
        self.limits = limits if limits is not None else GitHubLimits()
        # The followed repositories (followed_repos), once the dev activity has them: a
        # repository not followed for its PRs is left out, the briefing's included.
        self.followed: Any = None

    async def search_pull_requests(self, query: str) -> dict[str, Any]:
        """One search, through the gate the process's searches share (one at a time), and
        none while GitHub's search limit holds."""
        if (until := self.limits.blocked(SEARCH)) is not None:
            raise ToolError(reached(SEARCH, until))
        try:
            async with self.limits.search() as held:
                if held is not None:
                    raise ToolError(reached(SEARCH, held))
                resp = await self._http.get(
                    f"{self._api_url}/search/issues",
                    params={
                        "q": query,
                        "sort": "updated",
                        "order": "desc",
                        "per_page": MAX_PER_GROUP,
                    },
                    headers={
                        "Authorization": f"Bearer {self._token}",
                        "Accept": "application/vnd.github+json",
                        "X-GitHub-Api-Version": "2022-11-28",
                    },
                )
            verdict = self.limits.note(resp, "search/issues")
            if verdict.refused and verdict.until is not None:
                raise ToolError(reached(verdict.resource, verdict.until))
            resp.raise_for_status()
        except httpx.HTTPError as exc:
            raise ToolError(f"GitHub unavailable: {exc}") from exc
        return resp.json()

    async def pull_state(self, url: str) -> PullState | None:
        """Where the pull request at ``url`` stands; None when the token sees none there
        or may not read it."""
        match = _PULL.fullmatch(url)
        # No "." or ".." segment: the API's address stays the repository's.
        if match is None or not all(part.strip(".") for part in match.groups()):
            return None
        if (until := self.limits.blocked(CORE)) is not None:
            raise ToolError(reached(CORE, until))
        owner, repo, number = match.groups()
        path = f"repos/{owner}/{repo}/pulls/{number}"
        try:
            resp = await self._http.get(
                f"{self._api_url}/{path}",
                headers={
                    "Authorization": f"Bearer {self._token}",
                    "Accept": "application/vnd.github+json",
                    "X-GitHub-Api-Version": "2022-11-28",
                },
                follow_redirects=True,  # a renamed repository
            )
            limited = self.limits.note(resp, path).refused
            if resp.status_code in (403, 404, 410, 451) and not limited:
                return None
            resp.raise_for_status()
            pull = resp.json()
        except (httpx.HTTPError, ValueError) as exc:
            raise ToolError(f"GitHub unavailable: {exc}") from exc
        state = "merged" if pull.get("merged_at") else str(pull.get("state") or "open")
        return PullState(state, str(pull.get("created_at") or ""), str(pull.get("closed_at") or ""))


def _summary(item: dict[str, Any], now: datetime) -> dict[str, Any]:
    created = datetime.fromisoformat(item["created_at"].replace("Z", "+00:00"))
    return {
        "repo": item["repository_url"].split("/repos/", 1)[-1],
        "title": item["title"],
        "author": (item.get("user") or {}).get("login"),
        "draft": item.get("draft", False),
        "open_for_days": (now - created).days,
    }


def build_github_tools(github: GitHub | None) -> list[Tool]:
    if github is None:
        return []

    async def get_github_pull_requests(_args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        results = await asyncio.gather(*(github.search_pull_requests(q) for q in QUERIES.values()))
        now = datetime.now(UTC)

        def followed(data: dict[str, Any]) -> list[dict[str, Any]]:
            items = data.get("items", [])
            if github.followed is None:
                return items
            return [i for i in items if github.followed.allows(str(i.get("html_url", "")), "prs")]

        return {
            group: {
                "count": data.get("total_count", 0) if github.followed is None else len(kept),
                "pull_requests": [_summary(item, now) for item in kept],
            }
            for group, data in zip(QUERIES, results, strict=True)
            for kept in [followed(data)]
        }

    return [
        Tool(
            name="get_github_pull_requests",
            description=(
                "Open GitHub pull requests waiting for the user, in all their repositories: "
                "reviews requested from them, their own PRs with changes requested, and their "
                "own approved PRs ready to merge."
            ),
            input_schema={"type": "object", "properties": {}},
            handler=get_github_pull_requests,
            taints=True,
        )
    ]
