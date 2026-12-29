"""A connected tool that reads the notes (mcp_server.Readers.notes, docs/hub-api.md §39.5)."""

import pytest
from test_hub_mcp import (  # noqa: F401 (the fixtures)
    SECRET,
    app_token,
    client,
    env,
    made,
    names,
    notes,
    read,
    refused,
    rpc,
)
from test_hub_sessions_remote import BASE, bearer

from lineup_agent.hub_kb import KbUnavailable


class Kb:
    """The knowledge map, as far as the tools ask it."""

    def __init__(self) -> None:
        self.held: dict[str, dict] = {}
        self.down = False

    def add(self, name: str, **said) -> None:
        self.held[name] = {
            "name": name,
            "title": name.title(),
            "type": "decision",
            "trust": "agent",
            "source": "curator, session:x",
            "topics": [],
            "root": "knowledge",
            "extra": {},
            "created": "2026-12-01",
            "body": "The boiler is serviced each May.",
            **said,
        }

    async def search(self, params) -> list[dict]:
        if self.down:
            raise KbUnavailable("down")
        return [{"name": name, "snippet": "The [boiler]"} for name in self.held]

    async def note(self, name: str) -> dict | None:
        if self.down:
            raise KbUnavailable("down")
        return self.held.get(name)


@pytest.fixture
def kb(client) -> Kb:  # noqa: F811
    found = Kb()
    state = client.app.state
    state.hub_kb = found
    state.hub_features |= {"kb", "mcp_notes_read"}
    state.hub_switches.env.__dict__["kb_url"] = "http://kb"
    yield found
    state.hub_kb = None


def test_a_tool_finds_a_note_and_opens_it(client, app_token, kb):  # noqa: F811
    kb.add("boiler", body=f"Serviced each May.\n{SECRET}")
    kb.add("ours", source="saved by the assistant")
    kb.add("said", trust="user", source="")
    _, secret = made(client, app_token, ["notes_read"])
    assert names(client, secret) == ["search_notes", "read_note"]
    found = read(client, secret, "search_notes", query="boiler")["notes"]
    assert [(n["name"], n["written_by"]) for n in found] == [
        ("boiler", "curator"),
        ("ours", "saved by the assistant"),
        ("said", "the user"),
    ]
    assert "text" not in found[1] and found[1]["snippet"] == "The [boiler]"
    assert len(read(client, secret, "search_notes", query="boiler", limit=1)["notes"]) == 1
    told = read(client, secret, "read_note", name="boiler")
    assert told["note"]["text"].startswith("Serviced each May.") and SECRET not in str(told)
    assert told["cut"] is False


def test_a_key_cut_by_the_marks_of_the_words_found_is_not_shown(client, app_token, kb):  # noqa: F811
    key = "ghp_" + "a1B2" * 9
    kb.add("boiler", body=f"The panel's token: {key}")

    async def search(params) -> list[dict]:
        return [{"name": "boiler", "snippet": f"The panel's token: [ghp]_{key[4:]}"}]

    kb.search = search
    _, secret = made(client, app_token, ["notes_read"])
    (found,) = read(client, secret, "search_notes", query="ghp")["notes"]
    assert found["name"] == "boiler" and found["snippet"] == ""


def test_a_long_note_is_given_whole_up_to_its_limit(client, app_token, kb):  # noqa: F811
    kb.add("long", body="word " * 3_000)
    kb.add("endless", body="word " * 5_000)
    _, secret = made(client, app_token, ["notes_read"])
    told = read(client, secret, "read_note", name="long")
    assert told["cut"] is False and len(told["note"]["text"]) == 15_000
    told = read(client, secret, "read_note", name="endless")
    assert told["cut"] is True and len(told["note"]["text"]) == 20_000


def test_what_stays_here_reads_as_not_there(client, app_token, kb):  # noqa: F811
    client.put(
        f"{BASE}/settings",
        json={"pro_repos": ["acme/widgets"], "kb_pro_topics": ["work"]},
        headers=bearer(app_token),
    )
    state = client.app.state
    state.settings = state.settings.model_copy(update={"dreams_leave_out": ["my weight"]})
    kb.add("pro", extra={"space": "pro"})
    kb.add("work-topic", topics=["work"])
    kb.add("confidential", body="See acme/widgets for it.")
    # The words found do not show it: the whole note is judged.
    kb.add("left-out", body="The boiler, and my weight.")
    kb.add("others", trust="third-party")
    kb.add("assistant-home", source="assistant")
    kb.add("fine")
    _, secret = made(client, app_token, ["notes_read"])
    found = read(client, secret, "search_notes", query="boiler", limit=10)["notes"]
    assert [n["name"] for n in found] == ["fine"]
    for name in [*kb.held, "missing", "../etc", "", 3]:
        if name != "fine":
            assert refused(client, secret, "read_note", name=name) == "No such note."


def test_the_arguments_are_checked_and_an_outage_is_told(client, app_token, kb):  # noqa: F811
    _, secret = made(client, app_token, ["notes_read"])
    for wrong in ({}, {"query": " "}, {"query": "x" * 201}, {"query": "x", "limit": 11}):
        refused(client, secret, "search_notes", **wrong)
    kb.down = True
    assert "reached" in refused(client, secret, "search_notes", query="x")
    assert "reached" in refused(client, secret, "read_note", name="x")


def test_the_right_and_the_switch_both_count(client, app_token, kb):  # noqa: F811
    _, other = made(client, app_token, ["reminders"])
    assert "search_notes" not in names(client, other)
    _, secret = made(client, app_token, ["notes_read"])

    def switch(name: str, on: bool) -> dict:
        path = f"{BASE}/features/{name}"
        answer = client.put(path, json={"on": on}, headers=bearer(app_token))
        assert answer.status_code == 200, answer.text
        return answer.json()["feature"]

    assert switch("mcp_notes_read", False)["restart_needed"] is False
    assert names(client, secret) == []
    call = rpc(client, secret, "tools/call", {"name": "read_note", "arguments": {"name": "x"}})
    assert call.json()["error"]["message"] == "Unknown tool."
    assert switch("mcp_notes_read", True)["on"] is True
    assert names(client, secret) == ["search_notes", "read_note"]
