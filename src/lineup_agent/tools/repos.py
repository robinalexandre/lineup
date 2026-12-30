"""Read-only access to the user's GitHub repositories, their notes repository first.

What the token can see is what the agent can read: a fine-grained token limited to a
few repositories limits it to those. Nothing is ever written here."""

from __future__ import annotations

import asyncio
import base64
import re
from typing import Any
from urllib.parse import quote

import httpx

from lineup_agent.config_crypt import ConfigCrypt, CryptError
from lineup_agent.tools.base import Tool, ToolContext, ToolError
from lineup_agent.tools.github import API_URL

# Longer files come in parts (tools/long_results.py).
MAX_FILE_CHARS = 150_000
MAX_ENTRIES = 200
MAX_REPOS = 50
MAX_REACHABLE = 100
MAX_SEARCH_RESULTS = 10
# Pull requests listed for one repository. Each open one costs a request of its own.
MAX_OPEN_PULLS = 10
MAX_ENDED_PULLS = 20
# GitHub's mergeable_state in words; one it adds later is given as it is.
MERGE_STATES = {
    "clean": "ready to merge",
    "has_hooks": "ready to merge",
    "unstable": "can be merged, but a check failed or is still running",
    "blocked": "blocked: a required review or check is missing",
    "behind": "must be brought up to date with its base branch first",
    "dirty": "has conflicts",
    "draft": "a draft",
    "unknown": "not known yet: GitHub is working it out, ask again in a moment",
}
_REPO = re.compile(r"[\w.-]+/[\w.-]+")


class Repositories:
    def __init__(
        self,
        http: httpx.AsyncClient,
        token: str,
        default_repo: str | None = None,
        api_url: str = API_URL,
        crypt: ConfigCrypt | None = None,
    ) -> None:
        self._http = http
        self._token = token
        self.default_repo = default_repo
        self._api_url = api_url.rstrip("/")
        # The notes repository's encrypted folders (git-crypt), read with the user's key.
        self._crypt = crypt
        # The followed repositories (followed_repos), once the dev activity has them: the
        # list then says which ones check_dependencies takes.
        self.followed: Any = None

    def _text(self, data: bytes) -> str:
        if ConfigCrypt.is_encrypted(data):
            if self._crypt is None:
                raise ToolError("This file is encrypted (git-crypt) and the agent has no key.")
            try:
                data = self._crypt.decrypt(data)
            except CryptError as exc:
                raise ToolError(f"Encrypted file the agent cannot read: {exc}") from exc
        return data.decode("utf-8", errors="replace")

    async def _get(
        self, path: str, params: dict[str, Any] | None = None, accept: str | None = None
    ) -> Any:
        try:
            resp = await self._http.get(
                f"{self._api_url}{path}",
                params=params,
                headers={
                    "Authorization": f"Bearer {self._token}",
                    "Accept": accept or "application/vnd.github+json",
                    "X-GitHub-Api-Version": "2022-11-28",
                },
            )
            if resp.status_code == 404:
                raise ToolError("Not found: check the repository name and the path.")
            resp.raise_for_status()
        except httpx.HTTPError as exc:
            raise ToolError(f"GitHub unavailable: {exc}") from exc
        return resp.json()

    async def owned(self) -> list[dict[str, Any]]:
        repos = await self._get(
            "/user/repos", {"sort": "pushed", "per_page": MAX_REPOS, "affiliation": "owner"}
        )
        return [
            {
                "repo": r["full_name"],
                "description": r.get("description"),
                "private": r.get("private", False),
                "last_push": (r.get("pushed_at") or "")[:10],
            }
            for r in repos
        ]

    async def reachable(self) -> list[dict[str, Any]]:
        """The repos the user owns, collaborates on or reaches through an organisation, by
        last push, archived ones left out: where a handoff may work."""
        repos = await self._get(
            "/user/repos",
            {
                "sort": "pushed",
                "per_page": MAX_REACHABLE,
                "affiliation": "owner,collaborator,organization_member",
            },
        )
        return [
            {"repo": r["full_name"], "last_push": (r.get("pushed_at") or "")[:10]}
            for r in repos
            if not r.get("archived")
        ]

    async def contents(self, repo: str, path: str) -> dict[str, Any]:
        data = await self._get(f"/repos/{repo}/contents/{quote(path.strip('/'))}")
        if isinstance(data, list):
            entries = [
                {"name": e["name"], "type": e["type"]}
                for e in sorted(data, key=lambda e: (e["type"] != "dir", e["name"]))
            ]
            return {"repo": repo, "folder": path or "/", "entries": entries[:MAX_ENTRIES]}
        if data.get("type") != "file" or "content" not in data:
            raise ToolError(f"{path} is not a file or a folder that can be read.")
        text = self._text(base64.b64decode(data["content"]))
        return {
            "repo": repo,
            "file": data["path"],
            "content": text[:MAX_FILE_CHARS],
            "truncated": len(text) > MAX_FILE_CHARS,
        }

    async def open_pulls(self, repo: str) -> list[dict[str, str]]:
        """The repository's open pull requests: address, title, description, author and
        branch."""
        pulls = await self._get(f"/repos/{repo}/pulls", {"state": "open", "per_page": 100})
        return [
            {
                "url": p.get("html_url") or "",
                "title": p.get("title") or "",
                "body": p.get("body") or "",
                "author": (p.get("user") or {}).get("login") or "",
                "branch": (p.get("head") or {}).get("ref") or "",
            }
            for p in pulls
        ]

    async def pulls(self, repo: str) -> dict[str, Any]:
        """The repository's open pull requests, with whether each can be merged, and the last
        ones merged or closed."""
        path = f"/repos/{repo}/pulls"
        latest = {"sort": "updated", "direction": "desc"}
        opened, ended = await asyncio.gather(
            self._get(path, {"state": "open", "per_page": MAX_OPEN_PULLS + 1, **latest}),
            self._get(path, {"state": "closed", "per_page": MAX_ENDED_PULLS, **latest}),
        )
        # Only a pull request read by itself says whether it can be merged.
        whole = await asyncio.gather(
            *(self._get(f"{path}/{p['number']}") for p in opened[:MAX_OPEN_PULLS])
        )
        return {
            "repo": repo,
            "open": [
                {
                    **_pull(p),
                    "draft": bool(p.get("draft")),
                    "merge": _merge_state(p),
                }
                for p in whole
            ],
            "more_open": len(opened) > MAX_OPEN_PULLS,
            "last_ended": [
                {
                    **_pull(p),
                    "state": "merged" if p.get("merged_at") else "closed without a merge",
                    "ended_at": p.get("merged_at") or p.get("closed_at"),
                }
                for p in ended
            ],
        }

    async def tree(self, repo: str) -> list[str]:
        """Every file path of the default branch."""
        data = await self._get(f"/repos/{repo}/git/trees/HEAD", {"recursive": "1"})
        return [e["path"] for e in data.get("tree", []) if e.get("type") == "blob"]

    async def raw(self, repo: str, path: str, max_bytes: int) -> str:
        """A whole file, past the size the contents listing gives inline."""
        chunks, size = [], 0
        try:
            async with self._http.stream(
                "GET",
                f"{self._api_url}/repos/{repo}/contents/{quote(path.strip('/'))}",
                headers={
                    "Authorization": f"Bearer {self._token}",
                    "Accept": "application/vnd.github.raw+json",
                    "X-GitHub-Api-Version": "2022-11-28",
                },
                timeout=60,
            ) as resp:
                resp.raise_for_status()
                if int(resp.headers.get("content-length") or 0) > max_bytes:
                    raise ToolError(f"{path} is too big to read.")
                async for chunk in resp.aiter_bytes():
                    size += len(chunk)
                    if size > max_bytes:  # stops reading there, whatever was announced
                        raise ToolError(f"{path} is too big to read.")
                    chunks.append(chunk)
        except httpx.HTTPError as exc:
            raise ToolError(f"GitHub unavailable: {exc}") from exc
        return self._text(b"".join(chunks))

    async def search(self, query: str, repo: str) -> list[dict[str, Any]]:
        data = await self._get(
            "/search/code",
            {"q": f"{query} repo:{repo}", "per_page": MAX_SEARCH_RESULTS},
            accept="application/vnd.github.text-match+json",
        )
        return [
            {
                "path": item["path"],
                "matches": [m["fragment"] for m in item.get("text_matches", [])][:3],
            }
            for item in data.get("items", [])
        ]


def _pull(pull: dict[str, Any]) -> dict[str, Any]:
    return {
        "number": pull["number"],
        "title": pull.get("title") or "",
        "author": (pull.get("user") or {}).get("login"),
        "url": pull.get("html_url"),
    }


def _merge_state(pull: dict[str, Any]) -> str:
    if pull.get("mergeable") is False:
        return MERGE_STATES["dirty"]
    state = str(pull.get("mergeable_state") or "unknown")
    return MERGE_STATES.get(state, state)


def build_repository_tools(repos: Repositories | None) -> list[Tool]:
    if repos is None:
        return []

    def repo_of(args: dict[str, Any]) -> str:
        repo = str(args.get("repo") or repos.default_repo or "").strip()
        if not _REPO.fullmatch(repo):
            raise ToolError('repo must look like "owner/name", from list_repositories.')
        return repo

    async def list_repositories(_args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        owned = await repos.owned()
        if repos.followed is not None:
            for r in owned:
                r["security_watch"] = repos.followed.allows_github(r["repo"], "security")
        return {"notes_repo": repos.default_repo, "repositories": owned}

    async def browse_repository(args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        return await repos.contents(repo_of(args), args.get("path") or "")

    async def search_repository(args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        query = (args.get("query") or "").strip()
        if not query:
            raise ToolError("query is required.")
        repo = repo_of(args)
        return {"repo": repo, "results": await repos.search(query, repo)}

    async def list_repository_pull_requests(args: dict[str, Any], _: ToolContext) -> dict[str, Any]:
        repo = repo_of(args)
        if repos.followed is not None and not repos.followed.allows_github(repo, "prs"):
            raise ToolError(
                f"{repo} is not followed for its pull requests: the user chooses it in "
                "Lineup, Settings > Followed repositories."
            )
        return await repos.pulls(repo)

    default = (
        f"defaults to the user's notes repository {repos.default_repo}"
        if repos.default_repo
        else "from list_repositories"
    )
    repo_property = {"type": "string", "description": f'"owner/name"; {default}.'}
    notes = (
        f", by default their notes repository ({repos.default_repo}): reminders, handoff "
        "notes, notes on their projects and setup"
        if repos.default_repo
        else ""
    )
    return [
        Tool(
            name="list_repositories",
            description=(
                "The user's own GitHub repositories, most recently pushed first. "
                "security_watch false: the user doesn't follow it for its security, and "
                "check_dependencies refuses it."
            ),
            input_schema={"type": "object", "properties": {}},
            handler=list_repositories,
            taints=True,
        ),
        Tool(
            name="browse_repository",
            description=(
                "List a folder or read a text file in one of the user's GitHub repositories"
                f"{notes}."
            ),
            input_schema={
                "type": "object",
                "properties": {
                    "repo": repo_property,
                    "path": {
                        "type": "string",
                        "description": "Folder or file path; empty for the repository root.",
                    },
                },
            },
            handler=browse_repository,
            taints=True,
        ),
        Tool(
            name="search_repository",
            description=(
                "Search the files of one of the user's GitHub repositories for words. "
                "Returns paths and matching lines."
            ),
            input_schema={
                "type": "object",
                "properties": {"query": {"type": "string"}, "repo": repo_property},
                "required": ["query"] if repos.default_repo else ["query", "repo"],
            },
            handler=search_repository,
            taints=True,
        ),
        Tool(
            name="list_repository_pull_requests",
            description=(
                "One repository's pull requests as they are now: the open ones, with whether "
                "each can be merged or has conflicts, and the last ones merged or closed."
            ),
            input_schema={
                "type": "object",
                "properties": {"repo": repo_property},
                "required": [] if repos.default_repo else ["repo"],
            },
            handler=list_repository_pull_requests,
            taints=True,
        ),
    ]
