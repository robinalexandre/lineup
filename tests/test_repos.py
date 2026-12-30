import base64

import httpx
import pytest
import respx

from lineup_agent.config_crypt import ConfigCrypt
from lineup_agent.tools import Repositories, ToolError, build_repository_tools
from lineup_agent.tools.github import API_URL
from lineup_agent.tools.repos import MAX_OPEN_PULLS

CONFIG = f"{API_URL}/repos/me/config/contents"


def tools(http):
    return {t.name: t for t in build_repository_tools(Repositories(http, "ghp_test", "me/config"))}


@respx.mock
async def test_browses_the_notes_repository_by_default(ctx):
    respx.get(f"{CONFIG}/").mock(
        return_value=httpx.Response(
            200,
            json=[
                {"name": "README.md", "type": "file"},
                {"name": "reminders", "type": "dir"},
            ],
        )
    )
    note = "# Handoff\nDeploy with docker compose."
    route = respx.get(f"{CONFIG}/handoffs/vps.md").mock(
        return_value=httpx.Response(
            200,
            json={
                "type": "file",
                "path": "handoffs/vps.md",
                "content": base64.b64encode(note.encode()).decode(),
            },
        )
    )
    async with httpx.AsyncClient() as http:
        browse = tools(http)["browse_repository"]
        folder = await browse.handler({}, ctx)
        file = await browse.handler({"path": "/handoffs/vps.md"}, ctx)

    assert folder == {
        "repo": "me/config",
        "folder": "/",
        "entries": [{"name": "reminders", "type": "dir"}, {"name": "README.md", "type": "file"}],
    }
    assert file == {
        "repo": "me/config",
        "file": "handoffs/vps.md",
        "content": note,
        "truncated": False,
    }
    assert route.calls[0].request.headers["authorization"] == "Bearer ghp_test"
    assert browse.taints


@respx.mock
async def test_searches_another_repo(ctx):
    route = respx.get(f"{API_URL}/search/code").mock(
        return_value=httpx.Response(
            200,
            json={"items": [{"path": "deploy.md", "text_matches": [{"fragment": "ssh root@"}]}]},
        )
    )
    async with httpx.AsyncClient() as http:
        result = await tools(http)["search_repository"].handler(
            {"query": "deploy", "repo": "me/site"}, ctx
        )

    assert result == {
        "repo": "me/site",
        "results": [{"path": "deploy.md", "matches": ["ssh root@"]}],
    }
    assert route.calls[0].request.url.params["q"] == "deploy repo:me/site"


@respx.mock
async def test_missing_path_is_a_clear_error(ctx):
    respx.get(f"{CONFIG}/nope").mock(return_value=httpx.Response(404))
    async with httpx.AsyncClient() as http:
        with pytest.raises(ToolError, match="Not found"):
            await tools(http)["browse_repository"].handler({"path": "nope"}, ctx)


async def test_repo_must_be_owner_and_name(ctx):
    async with httpx.AsyncClient() as http:
        with pytest.raises(ToolError, match="owner/name"):
            await tools(http)["browse_repository"].handler({"repo": "config"}, ctx)


def test_no_repositories_means_no_tools():
    assert build_repository_tools(None) == []


@respx.mock
async def test_without_a_notes_repository_the_repo_is_asked_for(ctx):
    respx.get(f"{API_URL}/user/repos").mock(
        return_value=httpx.Response(
            200, json=[{"full_name": "me/site", "private": True, "pushed_at": "2026-10-01T08:00"}]
        )
    )
    async with httpx.AsyncClient() as http:
        named = {t.name: t for t in build_repository_tools(Repositories(http, "t"))}
        listed = await named["list_repositories"].handler({}, ctx)
        with pytest.raises(ToolError, match="owner/name"):
            await named["browse_repository"].handler({}, ctx)

    assert listed["notes_repo"] is None
    assert listed["repositories"][0] == {
        "repo": "me/site",
        "description": None,
        "private": True,
        "last_push": "2026-10-01",
    }
    assert "repo" in named["search_repository"].input_schema["required"]
    assert all(t.taints and not t.needs_clean_turn for t in named.values())


@respx.mock
async def test_the_reachable_repos_include_shared_ones_and_leave_archived_ones_out():
    route = respx.get(f"{API_URL}/user/repos").mock(
        return_value=httpx.Response(
            200,
            json=[
                {"full_name": "acme/widgets", "pushed_at": "2026-11-02T08:00"},
                {"full_name": "sam/old", "archived": True, "pushed_at": "2025-01-01T08:00"},
            ],
        )
    )
    async with httpx.AsyncClient() as http:
        found = await Repositories(http, "t").reachable()
    assert found == [{"repo": "acme/widgets", "last_push": "2026-11-02"}]
    asked = route.calls.last.request.url.params
    assert asked["affiliation"] == "owner,collaborator,organization_member"


@respx.mock
async def test_an_encrypted_file_is_read_with_the_key_and_refused_without(ctx):
    from test_config_crypt import ENCRYPTED, KEY, PLAIN

    respx.get(f"{CONFIG}/notes/note.md").mock(
        return_value=httpx.Response(
            200,
            json={
                "type": "file",
                "path": "notes/note.md",
                "content": base64.b64encode(ENCRYPTED).decode(),
            },
        )
    )
    crypt = ConfigCrypt.from_base64(KEY, ["notes/**"])
    async with httpx.AsyncClient() as http:
        repos = Repositories(http, "t", "me/config", crypt=crypt)
        (browse,) = [t for t in build_repository_tools(repos) if t.name == "browse_repository"]
        file = await browse.handler({"path": "notes/note.md"}, ctx)
        with pytest.raises(ToolError, match="no key"):
            await tools(http)["browse_repository"].handler({"path": "notes/note.md"}, ctx)

    assert file["content"] == PLAIN.decode()


PULLS = f"{API_URL}/repos/sam/shelf/pulls"


def pull(number, **extra):
    return {
        "number": number,
        "title": f"Change {number}",
        "user": {"login": "sam"},
        "html_url": f"https://github.com/sam/shelf/pull/{number}",
        **extra,
    }


def row(number, **extra):
    return {
        "number": number,
        "title": f"Change {number}",
        "author": "sam",
        "url": f"https://github.com/sam/shelf/pull/{number}",
        **extra,
    }


def mock_pulls(opened, ended=()):
    """The two lists, and each open pull request read by itself."""

    def listed(request):
        params = request.url.params
        kept = opened if params["state"] == "open" else list(ended)
        return httpx.Response(200, json=kept[: int(params["per_page"])])

    respx.get(PULLS).mock(side_effect=listed)
    return [respx.get(f"{PULLS}/{p['number']}").respond(json=p) for p in opened]


@respx.mock
async def test_a_repositorys_pull_requests_say_what_can_be_merged(ctx):
    mock_pulls(
        [
            pull(7, mergeable=True, mergeable_state="clean"),
            pull(6, mergeable=False, mergeable_state="dirty", draft=True),
        ],
        [
            pull(5, merged_at="2026-10-02T09:00:00Z", closed_at="2026-10-02T09:00:00Z"),
            pull(4, merged_at=None, closed_at="2026-10-01T09:00:00Z"),
        ],
    )
    async with httpx.AsyncClient() as http:
        tool = tools(http)["list_repository_pull_requests"]
        result = await tool.handler({"repo": "sam/shelf"}, ctx)

    assert result == {
        "repo": "sam/shelf",
        "open": [
            row(7, draft=False, merge="ready to merge"),
            row(6, draft=True, merge="has conflicts"),
        ],
        "more_open": False,
        "last_ended": [
            row(5, state="merged", ended_at="2026-10-02T09:00:00Z"),
            row(4, state="closed without a merge", ended_at="2026-10-01T09:00:00Z"),
        ],
    }
    assert tool.taints


@pytest.mark.parametrize(
    ("answer", "said"),
    [
        ({"mergeable": None, "mergeable_state": "unknown"}, "not known yet"),
        ({}, "not known yet"),
        ({"mergeable": True, "mergeable_state": "blocked"}, "blocked"),
        ({"mergeable": True, "mergeable_state": "unstable"}, "a check failed"),
        # Conflicts are said even when the state names something else.
        ({"mergeable": False, "mergeable_state": "draft"}, "has conflicts"),
        ({"mergeable": True, "mergeable_state": "queued"}, "queued"),
    ],
)
@respx.mock
async def test_what_keeps_a_pull_request_from_merging(ctx, answer, said):
    mock_pulls([pull(7, **answer)])
    async with httpx.AsyncClient() as http:
        result = await tools(http)["list_repository_pull_requests"].handler(
            {"repo": "sam/shelf"}, ctx
        )
    assert said in result["open"][0]["merge"]


@respx.mock
async def test_only_the_latest_open_pull_requests_are_read_one_by_one(ctx):
    numbers = range(50, 50 - MAX_OPEN_PULLS - 3, -1)
    routes = mock_pulls([pull(n, mergeable_state="clean") for n in numbers])
    async with httpx.AsyncClient() as http:
        result = await tools(http)["list_repository_pull_requests"].handler(
            {"repo": "sam/shelf"}, ctx
        )
    assert [p["number"] for p in result["open"]] == list(numbers)[:MAX_OPEN_PULLS]
    assert result["more_open"] is True
    assert [r.called for r in routes] == [True] * MAX_OPEN_PULLS + [False] * 3
