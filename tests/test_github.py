import asyncio
from datetime import UTC, datetime, timedelta

import httpx
import pytest
import respx

from lineup_agent.github_limits import GitHubLimits
from lineup_agent.tools import GitHub, ToolError, build_github_tools
from lineup_agent.tools.github import API_URL, QUERIES, PullState


def item(repo, title, days_open):
    created = datetime.now(UTC) - timedelta(days=days_open, hours=1)
    return {
        "repository_url": f"{API_URL}/repos/{repo}",
        "title": title,
        "user": {"login": "sam"},
        "draft": False,
        "created_at": created.strftime("%Y-%m-%dT%H:%M:%SZ"),
    }


def search_response(request):
    if "review-requested:@me" in request.url.params["q"]:
        items = [item("acme/api", "Add invoices", 3), item("me/site", "Fix menu", 0)]
        return httpx.Response(200, json={"total_count": 12, "items": items})
    return httpx.Response(200, json={"total_count": 0, "items": []})


@respx.mock
async def test_groups_pull_requests_waiting_for_the_user(ctx):
    route = respx.get(f"{API_URL}/search/issues").mock(side_effect=search_response)
    async with httpx.AsyncClient() as http:
        clock = Clock()
        github = GitHub(http, "ghp_test", limits=GitHubLimits(clock, clock.nap))
        (tool,) = build_github_tools(github)
        result = await tool.handler({}, ctx)

    assert result["review_requested"]["count"] == 12
    assert result["review_requested"]["pull_requests"][0] == {
        "repo": "acme/api",
        "title": "Add invoices",
        "author": "sam",
        "draft": False,
        "open_for_days": 3,
    }
    assert result["approved_mine"] == {"count": 0, "pull_requests": []}
    assert route.call_count == len(QUERIES)
    assert route.calls[0].request.headers["authorization"] == "Bearer ghp_test"
    assert tool.taints


def test_no_token_means_no_tool():
    assert build_github_tools(None) == []


class Clock:
    def __init__(self) -> None:
        self.now = datetime(2026, 11, 26, 14, 0, tzinfo=UTC)

    def __call__(self) -> datetime:
        return self.now

    async def nap(self, seconds: float) -> None:
        self.now += timedelta(seconds=seconds)


@respx.mock
async def test_the_searches_go_one_at_a_time(ctx):
    clock = Clock()
    running, most = 0, 0

    async def one_by_one(request):
        nonlocal running, most
        running += 1
        most = max(most, running)
        await asyncio.sleep(0)
        running -= 1
        return search_response(request)

    route = respx.get(f"{API_URL}/search/issues").mock(side_effect=one_by_one)
    async with httpx.AsyncClient() as http:
        github = GitHub(http, "ghp_test", limits=GitHubLimits(clock, clock.nap))
        (tool,) = build_github_tools(github)
        await tool.handler({}, ctx)
    assert route.call_count == len(QUERIES)
    assert most == 1
    assert clock.now == datetime(2026, 11, 26, 14, 0, 4, tzinfo=UTC)


@respx.mock
async def test_a_search_limit_is_told_and_not_asked_again(ctx):
    clock = Clock()
    refused = httpx.Response(
        403,
        json={"message": "You have exceeded a secondary rate limit. Please wait a few minutes"},
        headers={"x-ratelimit-resource": "search"},
    )
    route = respx.get(f"{API_URL}/search/issues").mock(return_value=refused)
    async with httpx.AsyncClient() as http:
        github = GitHub(http, "ghp_test", limits=GitHubLimits(clock, clock.nap))
        (tool,) = build_github_tools(github)
        with pytest.raises(ToolError) as caught:
            await tool.handler({}, ctx)
        assert str(caught.value) == (
            "GitHub's search rate limit is reached: asked again after 2026-11-26T14:01Z."
        )
        # One search was refused; the two behind it were not even sent.
        assert route.call_count == 1
        with pytest.raises(ToolError):
            await tool.handler({}, ctx)
        assert route.call_count == 1


@respx.mock
async def test_where_a_pull_request_stands():
    base = f"{API_URL}/repos/acme/api/pulls"
    created = "2026-11-26T10:00:00Z"
    answers = {
        1: httpx.Response(200, json={"state": "open", "created_at": created}),
        2: httpx.Response(
            200,
            json={
                "state": "closed",
                "merged_at": created,
                "created_at": created,
                "closed_at": created,
            },
        ),
        3: httpx.Response(200, json={"state": "closed", "merged_at": None, "created_at": created}),
        4: httpx.Response(404),
        5: httpx.Response(502),
        6: httpx.Response(403, json={"message": "Resource protected by SAML enforcement."}),
    }
    for number, answer in answers.items():
        respx.get(f"{base}/{number}").mock(return_value=answer)
    async with httpx.AsyncClient() as http:
        github = GitHub(http, "ghp_test")
        link = "https://github.com/acme/api/pull"
        assert await github.pull_state(f"{link}/1") == PullState("open", created)
        assert await github.pull_state(f"{link}/2") == PullState("merged", created, created)
        assert await github.pull_state(f"{link}/3") == PullState("closed", created)
        assert await github.pull_state(f"{link}/4") is None
        assert await github.pull_state(f"{link}/6") is None
        with pytest.raises(ToolError):
            await github.pull_state(f"{link}/5")
        assert await github.pull_state("https://github.com/../api/pull/1") is None


@respx.mock
async def test_a_pull_request_is_not_read_while_the_limit_holds():
    route = respx.get(f"{API_URL}/repos/acme/api/pulls/1").mock(
        return_value=httpx.Response(429, headers={"retry-after": "60"})
    )
    async with httpx.AsyncClient() as http:
        github = GitHub(http, "ghp_test")
        for _ in range(2):
            with pytest.raises(ToolError):
                await github.pull_state("https://github.com/acme/api/pull/1")
    assert route.call_count == 1
