from __future__ import annotations

import httpx
import pytest
import respx

from lineup_agent.jobs import DONE, IDLE, Event, SessionGone
from lineup_agent.jobs_claude_code import ClaudeCodeBackend
from lineup_agent.tools import ToolError

CODER = "http://coder:8100"


def backend(http: httpx.AsyncClient) -> ClaudeCodeBackend:
    return ClaudeCodeBackend(http, CODER, "shared-secret", poll_seconds=0.01)


@respx.mock
async def test_start_posts_the_brief_with_the_rubric_and_the_token():
    route = respx.post(f"{CODER}/jobs").mock(
        return_value=httpx.Response(200, json={"session": "ab12", "status": "running"})
    )
    async with httpx.AsyncClient() as http:
        session = await backend(http).start(
            "ab12", "Cache", "Le brief.", "- PR ouverte", "me/shop", "dev", "claude-opus-5-5"
        )
    assert session == "ab12"
    request = route.calls[0].request
    assert request.headers["authorization"] == "Bearer shared-secret"
    body = httpx.Response(200, content=request.content).json()
    assert body == {
        "id": "ab12",
        "title": "Cache",
        "brief": "Le brief.\n\nDone means every line of this holds:\n- PR ouverte",
        "repo": "me/shop",
        "branch": "dev",
        "model": "claude-opus-5-5",
    }
    assert backend(http).console_url("ab12") == f"{CODER}/jobs/ab12"


@respx.mock
async def test_the_model_shown_is_the_one_the_coder_says():
    answer = {"session": "ab12", "status": "running", "engine": "codex", "model": ""}
    route = respx.post(f"{CODER}/jobs").respond(json=answer)
    async with httpx.AsyncClient() as http:
        runner = backend(http)
        ask = ("ab12", "Cache", "Brief.", "", "", "", "claude-opus-5-5")
        assert runner.model_used(await runner.start(*ask), "claude-opus-5-5") == ""
        # An older coder says nothing: what was asked.
        route.respond(json={"session": "ab12", "status": "running"})
        assert runner.model_used(await runner.start(*ask), "claude-opus-5-5") == "claude-opus-5-5"


@respx.mock
async def test_follow_polls_the_events_and_ends_with_the_job():
    pages = [
        {
            "status": "running",
            "events": [
                {"n": 1, "kind": "tool", "text": "Bash", "status": "", "at": "t1"},
                {"n": 2, "kind": "said", "text": "Je lis.", "status": "", "at": "t1"},
            ],
        },
        {"status": "idle", "events": [{"n": 3, "kind": "stopped", "status": "idle", "at": "t2"}]},
        {"status": "done", "events": [{"n": 4, "kind": "ended", "status": "", "at": "t3"}]},
    ]
    seen_after: list[str] = []

    def page(request: httpx.Request) -> httpx.Response:
        seen_after.append(request.url.params["after"])
        return httpx.Response(200, json=pages.pop(0))

    respx.get(f"{CODER}/jobs/ab12/events").mock(side_effect=page)
    async with httpx.AsyncClient() as http:
        events = [e async for e in backend(http).follow("ab12")]
    assert events == [
        Event("said", "Je lis.", IDLE, "t1"),
        Event("stopped", "", IDLE, "t2"),
        Event("ended", "", IDLE, "t3"),
    ]
    assert seen_after == ["0", "2", "3"]
    assert DONE == "done"


@respx.mock
async def test_messages_interrupts_and_errors():
    respx.post(f"{CODER}/jobs/ab12/messages").mock(return_value=httpx.Response(200, json={}))
    respx.post(f"{CODER}/jobs/ab12/interrupt").mock(return_value=httpx.Response(200, json={}))
    respx.post(f"{CODER}/jobs/zz/messages").mock(
        return_value=httpx.Response(404, json={"detail": "No such job"})
    )
    respx.get(f"{CODER}/jobs/zz/events").mock(
        return_value=httpx.Response(404, json={"detail": "No such job"})
    )
    respx.post(f"{CODER}/jobs").mock(side_effect=httpx.ConnectError("down"))
    async with httpx.AsyncClient() as http:
        await backend(http).send("ab12", "Encore")
        await backend(http).interrupt("ab12")
        with pytest.raises(SessionGone, match="does not know this job"):
            await backend(http).send("zz", "x")
        with pytest.raises(SessionGone):
            async for _ in backend(http).follow("zz"):
                pass
        with pytest.raises(ToolError, match="unreachable"):
            await backend(http).start("ab12", "t", "b", "", "", "", "")


@respx.mock
async def test_a_closed_job_asks_the_coder_to_clean_it():
    route = respx.post(f"{CODER}/jobs/ab12/cleanup").mock(
        return_value=httpx.Response(200, json={"cleaned": True, "freed_bytes": 12})
    )
    async with httpx.AsyncClient() as http:
        await backend(http).cleanup("ab12")
    assert route.calls[0].request.headers["authorization"] == "Bearer shared-secret"
