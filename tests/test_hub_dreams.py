"""What the assistant thought about at night, in the Lineup app (docs/hub-api.md §22)."""

from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import httpx
import pytest
from test_hub_autonomy import _pair, assert_error
from test_hub_portrait import ZONE, Client, night_app, today

from lineup_agent.dreams import DreamBook, Dreamer
from lineup_agent.foresight import ForesightBook
from lineup_agent.hub_dreams import instant, split_dream


@pytest.fixture
async def hub(tmp_path: Path):
    app = night_app(tmp_path)
    token = _pair(app.state.hub, "app", "ios", None)
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://hub") as http:
        yield Client(http, token, app, tmp_path)


def book(hub: Client) -> DreamBook:
    dreamer: Dreamer = hub.app.state.dreamer
    return dreamer.book


def ideas(hub: Client) -> ForesightBook:
    return hub.app.state.foresight.book


def night(days_ago: int) -> str:
    return (today() - timedelta(days=days_ago)).isoformat()


async def dreams(hub: Client, query: str = "") -> dict:
    answer = await hub.call("GET", f"/dreams{query}")
    assert answer.status_code == 200, answer.text
    return answer.json()


async def test_the_app_reads_the_nights_as_they_are_kept(hub):
    book(hub).add(night(3), "An older dream.")
    book(hub).add(night(2), "")
    book(hub).add(
        night(1),
        "You come back to the garden on Sundays.\n→ A reminder to sow the tomatoes?",
        ("Cooks with friends on Sundays",),
    )
    book(hub).mark_told(night(1), f"{today()} 08:05")
    ideas(hub).update(today(), idea={"text": "I could plan Sunday's list?", "told": None})

    data = await dreams(hub)

    assert data["today"] == today().isoformat() and data["ideas"] is True
    assert [n["night"] for n in data["nights"]] == [night(1), night(3)]
    last = data["last_night"]
    assert last == data["nights"][0]
    assert last["text"] == "You come back to the garden on Sundays."
    assert last["proposal"] == "A reminder to sow the tomatoes?"
    assert last["told_at"].endswith("Z") and last["answer"] is None
    assert [f["text"] for f in last["facts"]] == ["Cooks with friends on Sundays"]
    assert last["facts"][0]["answer"] is None
    assert last["idea"] == {
        "morning": today().isoformat(),
        "text": "I could plan Sunday's list?",
        "told_at": None,
        "taken": None,
        "answer": None,
    }
    assert data["nights"][1]["idea"] is None and data["nights"][1]["facts"] == []
    assert [n["night"] for n in (await dreams(hub, "?days=2"))["nights"]] == [night(1)]
    for wrong in ("?days=0", "?days=91", "?days=x"):
        assert_error(await hub.call("GET", f"/dreams{wrong}"), 400, "bad_request")
    assert_error(await hub.call("GET", "/dreams", token="hub_wrong"), 401, "unauthorized")


async def test_a_night_with_only_an_idea_is_listed(hub):
    ideas(hub).update(today(), idea={"text": "An idea.", "told": "2026-12-08 08:00"})
    data = await dreams(hub)
    assert data["last_night"]["text"] is None and data["last_night"]["idea"]["text"] == "An idea."
    assert data["last_night"]["idea"]["told_at"] is not None


async def test_without_a_night_nothing_is_made_up(hub):
    data = await dreams(hub)
    assert data["last_night"] is None and data["nights"] == []


async def test_the_user_keeps_or_drops_a_dream(hub):
    book(hub).add(night(1), "A dream.")
    answer = await hub.call("POST", f"/dreams/{night(1)}/answer", {"answer": "dropped"})
    assert answer.status_code == 200, answer.text
    assert answer.json()["night"]["answer"] == "dropped"
    assert book(hub).night(night(1))["answer"] == "dropped"
    material = hub.app.state.dreamer.told_before()
    assert "A dream. (dropped by the user)" in material
    assert_error(
        await hub.call("POST", f"/dreams/{night(1)}/answer", {"answer": "maybe"}),
        422,
        "invalid",
        "answer",
    )
    for wrong in (night(5), "yesterday", "2026-13-01"):
        answer = await hub.call("POST", f"/dreams/{wrong}/answer", {"answer": "kept"})
        assert_error(answer, 404, "not_found")


async def test_a_fact_kept_goes_to_the_memory_and_is_not_asked_again(hub):
    book(hub).add(night(1), "", ("Cooks with friends on Sundays", "Runs on Tuesdays"))
    [cooks, runs] = (await dreams(hub))["last_night"]["facts"]
    portrait = (await hub.call("GET", "/portrait")).json()
    assert [k["id"] for k in portrait["to_keep"]] == [cooks["id"], runs["id"]]

    kept = await hub.call("POST", f"/dreams/{night(1)}/facts/{cooks['id']}", {"answer": "kept"})
    assert kept.status_code == 200, kept.text
    assert kept.json()["night"]["facts"][0]["answer"] == "kept"
    assert [f.split(" (")[0] for f in await hub.memory.facts()] == ["Cooks with friends on Sundays"]
    again = await hub.call("POST", f"/dreams/{night(1)}/facts/{cooks['id']}", {"answer": "kept"})
    assert_error(again, 409, "answered")

    await hub.call("POST", f"/dreams/{night(1)}/facts/{runs['id']}", {"answer": "dropped"})
    assert len(await hub.memory.facts()) == 1
    # The briefing asks about nothing that was answered.
    assert book(hub).pending(night(1)) is None
    assert (await hub.call("GET", "/portrait")).json()["to_keep"] == []
    answer = await hub.call("POST", f"/dreams/{night(1)}/facts/k_nope", {"answer": "kept"})
    assert_error(answer, 404, "not_found")


async def test_the_briefing_asks_only_about_the_facts_left(hub):
    book(hub).add(night(1), "A dream.", ("Fact one", "Fact two"))
    [one, _two] = (await dreams(hub))["last_night"]["facts"]
    await hub.call("POST", f"/dreams/{night(1)}/facts/{one['id']}", {"answer": "dropped"})
    pending = hub.app.state.dreamer.pending()
    assert pending["keep"] == ["Fact two"]
    assert "Fact one" not in hub.app.state.dreamer.briefing_note(pending)


async def test_a_secret_never_reaches_the_memory(hub):
    book(hub).add(night(1), "", ("The alarm password is 1234",))
    [fact] = (await dreams(hub))["last_night"]["facts"]
    answer = await hub.call("POST", f"/dreams/{night(1)}/facts/{fact['id']}", {"answer": "kept"})
    assert_error(answer, 422, "invalid", "answer")
    assert await hub.memory.facts() == []
    assert (await dreams(hub))["last_night"]["facts"][0]["answer"] is None


async def test_keeping_a_fact_needs_the_memory(tmp_path):
    app = night_app(tmp_path, memory=False)
    token = _pair(app.state.hub, "app", "ios", None)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://hub"
    ) as http:
        hub = Client(http, token, app, tmp_path)
        book(hub).add(night(1), "", ("A fact",))
        [fact] = (await dreams(hub))["last_night"]["facts"]
        path = f"/dreams/{night(1)}/facts/{fact['id']}"
        assert_error(await hub.call("POST", path, {"answer": "kept"}), 409, "not_set_up")
        assert (await hub.call("POST", path, {"answer": "dropped"})).status_code == 200


async def test_the_user_keeps_or_drops_an_idea_and_the_next_ideas_see_it(hub):
    ideas(hub).update(today(), idea={"text": "An idea.", "told": None, "taken": None})
    answer = await hub.call("POST", f"/dreams/{night(1)}/idea", {"answer": "dropped"})
    assert answer.status_code == 200, answer.text
    assert answer.json()["night"]["idea"]["answer"] == "dropped"
    foresight = hub.app.state.foresight
    assert "dropped by the user" in foresight._ideas_text(today())
    # Dropped before the briefing: it is not told.
    assert "An idea." not in foresight.briefing_note()
    answer = await hub.call("POST", f"/dreams/{night(4)}/idea", {"answer": "kept"})
    assert_error(answer, 404, "not_found")


async def test_without_foresight_there_are_no_ideas(tmp_path):
    app = night_app(tmp_path, foresight=False)
    token = _pair(app.state.hub, "app", "ios", None)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://hub"
    ) as http:
        hub = Client(http, token, app, tmp_path)
        assert (await dreams(hub))["ideas"] is False
        answer = await hub.call("POST", f"/dreams/{night(1)}/idea", {"answer": "kept"})
        assert_error(answer, 404, "not_found")


def test_a_dream_shows_its_proposal_apart():
    assert split_dream("A thought.\n→ A reminder?") == ("A thought.", "A reminder?")
    assert split_dream("A thought.") == ("A thought.", None)
    assert split_dream("→ Only a proposal") == (None, "Only a proposal")
    assert split_dream("") == (None, None)


def test_a_local_moment_becomes_an_instant():
    assert instant("2026-12-08 08:05", ZoneInfo(ZONE)) == "2026-12-08T07:05:00Z"
    assert instant(None, ZoneInfo(ZONE)) is None and instant("soon", ZoneInfo(ZONE)) is None
    assert datetime.fromisoformat(instant("2026-07-01 12:00", ZoneInfo(ZONE))).hour == 10
