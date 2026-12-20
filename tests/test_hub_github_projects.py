"""GitHub Projects in the app (docs/hub-api.md §38): the projects the token reaches, a project
as a table or a board by its Status field, and a card moved and written back. GitHub is
mocked; nothing here writes to a real project."""

import json
from types import SimpleNamespace

import httpx
import pytest
import respx
from fastapi import FastAPI
from test_hub_autonomy import _pair, assert_error

from lineup_agent import hub_github_projects
from lineup_agent.hub import install
from lineup_agent.hub_github import GitHubHost
from lineup_agent.hub_store import HubStore

BASE = "/hub/v1"
GRAPHQL = "https://api.github.com/graphql"
TOKEN = "ghp_secret_token_0001"
PROJECT = "PVT_kwDOAAAAAA"
OTHER = "PVT_kwDOBBBBBB"
STATUS = "PVTSSF_status0001"
PRIORITY = "PVTSSF_priority01"
NOTE = "PVTF_note0001"
TODO, DOING, DONE = "f75ad846", "47fc9ee4", "98236657"
SCOPE_ERROR = {
    "errors": [
        {
            "type": "INSUFFICIENT_SCOPES",
            "message": "Your token has not been granted the required scopes to execute this query.",
        }
    ]
}


def project_node(ident: str = PROJECT, number: int = 1, closed: bool = False, owner: str = "acme"):
    return {
        "id": ident,
        "number": number,
        "title": f"Roadmap {number}",
        "url": f"https://github.com/orgs/{owner}/projects/{number}",
        "closed": closed,
        "shortDescription": "What we build",
        "owner": {"__typename": "Organization", "login": owner},
    }


def card(ident: str, title: str, option: str | None, updated: str = "2026-12-01T10:00:00Z"):
    values = [{"__typename": "ProjectV2ItemFieldTextValue", "text": "x", "field": {"id": NOTE}}]
    if option:
        values.append(
            {
                "__typename": "ProjectV2ItemFieldSingleSelectValue",
                "name": "n",
                "optionId": option,
                "field": {"id": STATUS},
            }
        )
    return {
        "id": ident,
        "updatedAt": updated,
        "isArchived": False,
        "content": {
            "__typename": "Issue",
            "title": title,
            "number": 7,
            "url": "https://github.com/acme/api/issues/7",
            "state": "OPEN",
            "repository": {"nameWithOwner": "acme/api"},
        },
        "fieldValues": {"nodes": values},
    }


FIELDS = [
    {"__typename": "ProjectV2Field", "id": NOTE, "name": "Note", "dataType": "TEXT"},
    {
        "__typename": "ProjectV2SingleSelectField",
        "id": STATUS,
        "name": "Status",
        "dataType": "SINGLE_SELECT",
        "options": [
            {"id": TODO, "name": "Todo"},
            {"id": DOING, "name": "In Progress"},
            {"id": DONE, "name": "Done"},
        ],
    },
    {
        "__typename": "ProjectV2SingleSelectField",
        "id": PRIORITY,
        "name": "Priority",
        "dataType": "SINGLE_SELECT",
        "options": [{"id": "p1p1p1p1", "name": "P1"}],
    },
]


class Github:
    """What GitHub's GraphQL says, changed by the tests."""

    def __init__(self) -> None:
        self.cards = {
            "PVTI_card0001": card("PVTI_card0001", "Fix the crash", TODO),
            "PVTI_card0002": card("PVTI_card0002", "Write docs", None),
            "PVTI_card0003": card("PVTI_card0003", "Ship it", DONE),
        }
        self.fields = FIELDS
        self.pages = 1
        self.writes: list[dict] = []
        self.refuse_writes = False
        self.scope_error = False
        self.project_pages = [[project_node()]]
        self.queries: list[str] = []
        self.owners = {item: PROJECT for item in self.cards}

    def __call__(self, request: httpx.Request) -> httpx.Response:
        sent = json.loads(request.content)
        query, variables = sent["query"], sent["variables"]
        self.queries.append(query)
        assert request.headers["Authorization"] == f"Bearer {TOKEN}"
        if self.scope_error:
            return httpx.Response(200, json=SCOPE_ERROR)
        if "updateProjectV2ItemFieldValue" in query or "clearProjectV2ItemFieldValue" in query:
            if self.refuse_writes:
                return httpx.Response(200, json=SCOPE_ERROR)
            self.writes.append({"clear": "clear" in query, **variables})
            item = self.cards[variables["item"]]
            values = [
                v for v in item["fieldValues"]["nodes"] if v.get("field", {}).get("id") != STATUS
            ]
            if "option" in variables:
                values.append(
                    {
                        "__typename": "ProjectV2ItemFieldSingleSelectValue",
                        "name": "n",
                        "optionId": variables["option"],
                        "field": {"id": STATUS},
                    }
                )
            item["fieldValues"] = {"nodes": values}
            item["updatedAt"] = "2026-12-02T09:00:00Z"
            return httpx.Response(200, json={"data": {}})
        if "viewer" in query:
            page = int(variables["after"] or 0)
            nodes = self.project_pages[page]
            more = page + 1 < len(self.project_pages)
            viewer = {
                "login": "sam",
                "projectsV2": {
                    "pageInfo": {"hasNextPage": more, "endCursor": str(page + 1)},
                    "nodes": nodes,
                },
            }
            if variables["orgs"]:
                other = project_node(OTHER, 2, owner="other")
                viewer["organizations"] = {
                    "nodes": [{"login": "other", "projectsV2": {"nodes": [other]}}]
                }
            return httpx.Response(200, json={"data": {"viewer": viewer}})
        if "ProjectV2Item {" in query:
            item = self.cards.get(variables["id"])
            if item is None:
                return httpx.Response(200, json={"data": {"node": None}})
            owner = self.owners[variables["id"]]
            return httpx.Response(200, json={"data": {"node": {**item, "project": {"id": owner}}}})
        if variables["id"] != PROJECT:
            return httpx.Response(200, json={"data": {"node": None}})
        if "items(first" not in query:
            return httpx.Response(
                200, json={"data": {"node": {"id": PROJECT, "fields": {"nodes": self.fields}}}}
            )
        every = list(self.cards.values())
        size = -(-len(every) // self.pages)
        page = int(variables["after"] or 0)
        node = {
            **project_node(),
            "items": {
                "pageInfo": {"hasNextPage": page + 1 < self.pages, "endCursor": str(page + 1)},
                "nodes": every[page * size : (page + 1) * size],
            },
        }
        if variables["fields"]:
            node["fields"] = {"nodes": self.fields}
        return httpx.Response(200, json={"data": {"node": node}})


class Client:
    def __init__(self, http: httpx.AsyncClient, token: str) -> None:
        self.http, self.token = http, token
        self.bodies: list[str] = []

    async def call(self, method: str, path: str, body=None) -> httpx.Response:
        sent = {"Authorization": f"Bearer {self.token}"}
        answer = await self.http.request(method, f"{BASE}{path}", json=body, headers=sent)
        self.bodies.append(answer.text)
        return answer


@pytest.fixture
async def hub(tmp_path):
    app = FastAPI()
    install(app)
    app.include_router(hub_github_projects.router)
    store = HubStore(tmp_path / "hub.sqlite")
    app.state.hub = store
    async with httpx.AsyncClient() as outside:
        app.state.hub_github = SimpleNamespace(host=GitHubHost(outside, TOKEN), actions=True)
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://hub") as http:
            client = Client(http, _pair(store, "app", "ios", None))
            client.app = app
            yield client
    for body in client.bodies:
        assert TOKEN not in body, "the token reached an answer"


@pytest.fixture
def github():
    with respx.mock:
        fake = Github()
        respx.post(GRAPHQL).mock(side_effect=fake)
        yield fake


async def test_the_projects_of_the_token_and_its_organizations_are_listed_across_pages(hub, github):
    github.project_pages = [
        [project_node(PROJECT, 1)],
        [project_node("PVT_kwDOCCCCCC", 3, closed=True, owner="acme")],
    ]
    found = (await hub.call("GET", "/dev/github-projects")).json()
    assert [p["number"] for p in found["projects"]] == [1, 2, 3]
    assert found["projects"][0] == {
        "id": PROJECT,
        "number": 1,
        "title": "Roadmap 1",
        "url": "https://github.com/orgs/acme/projects/1",
        "closed": False,
        "description": "What we build",
        "owner": "acme",
    }
    assert found["projects"][2]["closed"] and found["more"] is False and found["write"] is True


async def test_a_project_is_a_board_by_its_status_field_and_a_table(hub, github):
    github.pages = 2
    github.cards["PVTI_gone0001"] = {**card("PVTI_gone0001", "Old", TODO), "isArchived": True}
    found = (await hub.call("GET", f"/dev/github-projects/{PROJECT}")).json()
    assert found["board"] == {
        "id": STATUS,
        "name": "Status",
        "type": "single_select",
        "options": [
            {"id": TODO, "name": "Todo"},
            {"id": DOING, "name": "In Progress"},
            {"id": DONE, "name": "Done"},
        ],
    }
    assert [f["name"] for f in found["fields"]] == ["Note", "Status", "Priority"]
    by_title = {i["title"]: i for i in found["items"]}
    assert set(by_title) == {"Fix the crash", "Write docs", "Ship it"}
    assert by_title["Fix the crash"]["status"] == TODO and by_title["Write docs"]["status"] is None
    assert by_title["Fix the crash"]["values"][NOTE] == "x"
    assert by_title["Fix the crash"]["repo"] == "acme/api" and found["truncated"] is False
    assert sum("after" in q for q in github.queries) >= 2
    assert found["project"]["owner"] == "acme"
    assert all("owner {" in q for q in github.queries if "items(first" in q)


async def test_another_single_select_field_can_group_the_board(hub, github):
    found = (await hub.call("GET", f"/dev/github-projects/{PROJECT}?field={PRIORITY}")).json()
    assert found["board"]["name"] == "Priority"
    # A field that is not a single-select one groups nothing: the project is a table.
    plain = (await hub.call("GET", f"/dev/github-projects/{PROJECT}?field={NOTE}")).json()
    assert plain["board"] is None
    assert_error(
        await hub.call("GET", f"/dev/github-projects/{PROJECT}?field=bad id"),
        422,
        "invalid",
        "field",
    )


async def test_a_project_without_a_status_field_is_a_table_only(hub, github):
    github.fields = [FIELDS[0]]
    found = (await hub.call("GET", f"/dev/github-projects/{PROJECT}")).json()
    assert found["board"] is None and len(found["items"]) == 3


async def test_a_project_longer_than_the_pages_read_says_so(hub, github):
    github.pages = 20
    for n in range(40):
        github.cards[f"PVTI_more{n:04d}"] = card(f"PVTI_more{n:04d}", f"Task {n}", TODO)
    found = (await hub.call("GET", f"/dev/github-projects/{PROJECT}")).json()
    assert found["truncated"] is True and len(found["items"]) > 0


async def test_a_token_without_the_project_scope_is_told_in_words_not_as_a_failure(hub, github):
    github.scope_error = True
    for path in ("/dev/github-projects", f"/dev/github-projects/{PROJECT}"):
        answer = await hub.call("GET", path)
        assert_error(answer, 409, "scope_missing")
        assert "read:project" in answer.json()["detail"] and "`project`" in answer.json()["detail"]


async def test_an_unknown_project_and_an_odd_id_are_not_found(hub, github):
    assert_error(await hub.call("GET", "/dev/github-projects/PVT_kwDOZZZZZZ"), 404, "not_found")
    assert_error(await hub.call("GET", "/dev/github-projects/x"), 404, "not_found")


def move(card_id="PVTI_card0001", **body):
    shown = {"option": DOING, "from": TODO, "seen": "2026-12-01T10:00:00Z", **body}
    return f"/dev/github-projects/{PROJECT}/items/{card_id}/status", shown


async def test_a_card_moves_and_is_written_back_to_github(hub, github):
    path, body = move()
    answer = await hub.call("PUT", path, body)
    assert answer.status_code == 200, answer.text
    assert github.writes == [
        {
            "clear": False,
            "project": PROJECT,
            "item": "PVTI_card0001",
            "field": STATUS,
            "option": DOING,
        }
    ]
    item = answer.json()["item"]
    assert item["status"] == DOING and item["updated"] == "2026-12-02T09:00:00Z"


async def test_a_card_can_leave_every_option(hub, github):
    path, body = move(option=None)
    assert (await hub.call("PUT", path, body)).json()["item"]["status"] is None
    assert github.writes[0]["clear"] is True and "option" not in github.writes[0]


async def test_a_card_that_changed_since_it_was_shown_is_not_moved(hub, github):
    github.cards["PVTI_card0001"]["updatedAt"] = "2026-12-01T11:00:00Z"
    path, body = move()
    answer = await hub.call("PUT", path, body)
    assert_error(answer, 409, "card_changed")
    assert answer.json()["item"]["updated"] == "2026-12-01T11:00:00Z"
    github.cards["PVTI_card0001"] = card("PVTI_card0001", "Fix the crash", DONE)
    assert_error(await hub.call("PUT", *move()), 409, "card_changed")
    assert github.writes == []


async def test_a_move_to_the_option_it_has_writes_nothing(hub, github):
    path, body = move(option=TODO)
    assert (await hub.call("PUT", path, body)).status_code == 200
    assert github.writes == []


async def test_a_move_is_checked_before_anything_is_written(hub, github):
    path, body = move()
    assert_error(
        await hub.call("PUT", path, {**body, "option": "deadbeef"}), 422, "invalid", "option"
    )
    assert_error(
        await hub.call("PUT", path, {k: v for k, v in body.items() if k != "from"}),
        422,
        "invalid",
        "from",
    )
    assert_error(await hub.call("PUT", path, {**body, "seen": ""}), 422, "invalid", "seen")
    assert_error(await hub.call("PUT", path, {**body, "field": NOTE}), 422, "invalid", "field")
    github.owners["PVTI_card0001"] = OTHER
    assert_error(await hub.call("PUT", path, body), 404, "not_found")
    assert_error(await hub.call("PUT", *move("PVTI_nothing01")), 404, "not_found")
    assert_error(await hub.call("PUT", *move("bad id")), 404, "not_found")
    assert github.writes == []


async def test_moving_needs_the_host_actions_switch(hub, github):
    hub.app.state.hub_github.actions = False
    assert_error(await hub.call("PUT", *move()), 503, "disabled")
    assert github.writes == []
    # Looking stays allowed.
    assert (await hub.call("GET", f"/dev/github-projects/{PROJECT}")).status_code == 200


async def test_a_token_that_can_read_but_not_write_says_so_in_words(hub, github):
    github.refuse_writes = True
    answer = await hub.call("PUT", *move())
    assert_error(answer, 409, "scope_missing")
    assert "`project`" in answer.json()["detail"]
