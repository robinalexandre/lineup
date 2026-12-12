"""A session linked to every PR it works on (hub_session_prs.py, API §7.1 and §8.3)."""

import pytest

from lineup_agent import hub_dev, hub_session_prs
from lineup_agent.hub_github import record_name
from tests.test_hub_github import ADO_RECORD, ENTRY, PR_ID, RECORD, SEEN, URL
from tests.test_hub_session_drafts import OTHER, SID, call
from tests.test_hub_session_drafts import routes as drafts_routes  # noqa: F401

URL2 = "https://github.com/acme/widgets/pull/413"
RECORD2 = f"pr-watch/{record_name(URL2)}"
PR2 = RECORD2.removeprefix("pr-watch/").removesuffix(".json")
ADO_ID = ADO_RECORD.removeprefix("pr-watch/").removesuffix(".json")
BRANCH = SEEN["source"]
BRANCH2 = "feat/export/csv"
LINK = {"repo": "acme/widgets", "number": 412, "url": URL}
LINK2 = {"repo": "acme/widgets", "number": 413, "url": URL2}


@pytest.fixture
async def routes(drafts_routes):  # noqa: F811
    drafts_routes.app.state.hub_pr_index = hub_dev.pr_index
    await two_prs(drafts_routes.w)
    return drafts_routes


async def two_prs(w, first: str = "open", second: str = "open") -> None:
    w.write(RECORD, {**ENTRY, "seen": {**SEEN, "status": first}})
    seen = {**SEEN, "title": "feat(export): csv", "source": BRANCH2, "status": second}
    w.write(RECORD2, {**ENTRY, "url": URL2, "seen": seen})
    await w.cache.refresh("poll")


async def a_session(routes, session_id=SID, repo="widgets", branch="main", **fields) -> None:
    body = {
        "machine": "mac",
        "session": {
            "id": session_id,
            "stream": "main",
            "cwd": f"/Users/x/dev/{repo}",
            "repo": repo,
            "branch": branch,
            "entrypoint": "cli",
            **fields,
        },
        "from_line": 0,
        "to_line": 1,
        "messages": [{"line": 1, "role": "user", "kind": "prompt", "text": "Go", "ts": None}],
    }
    answer = await call(routes.app, "POST", "/sessions/ingest", routes.uploader, body)
    assert answer.status_code == 200, answer.text


async def read(routes, path: str) -> dict:
    answer = await call(routes.app, "GET", path, routes.token)
    assert answer.status_code == 200, answer.text
    return answer.json()


async def pr_rows(routes) -> dict[str, list[str]]:
    """Each PR row's sessions, by the PR's id. The Azure DevOps record of the fixtures is
    on the same branch in another repository (``app``): never any session's."""
    body = await read(routes, "/dev")
    rows = {pr["id"]: [s["id"] for s in pr["sessions"]] for pr in body["prs"]}
    assert rows.pop(ADO_ID) == []
    return rows


async def session(routes, session_id=SID) -> dict:
    return (await read(routes, f"/sessions/{session_id}"))["session"]


async def test_a_session_that_opened_two_prs_shows_on_both(routes):
    await a_session(routes, prs=[LINK, LINK2])
    assert await pr_rows(routes) == {PR_ID: [SID], PR2: [SID]}
    row = next(pr for pr in (await read(routes, "/dev"))["prs"] if pr["id"] == PR2)
    shown = row["sessions"][0]
    assert shown["machine"] == "mac" and shown["title"] == "Go" and shown["open"] is False
    found = await session(routes)
    assert [(pr["id"], pr["status"]) for pr in found["prs"]] == [(PR_ID, "open"), (PR2, "open")]
    assert found["pr"]["id"] == PR2 and found["pr"]["title"] == "feat(export): csv"
    assert found["pr_state"] == "open"
    listed = (await read(routes, "/sessions"))["sessions"][0]
    assert listed["pr"]["number"] == 413 and listed["pr_state"] == "open"


async def test_a_scope_without_the_sessions_space_names_none(routes):
    await a_session(routes, prs=[LINK])
    # The sessions are Pro here (open_sessions' default), the PRs Perso.
    perso = await read(routes, "/dev?space=perso")
    assert {pr["id"]: pr["sessions"] for pr in perso["prs"]}[PR_ID] == []
    every = await read(routes, "/dev?space=all")
    assert [s["id"] for s in {pr["id"]: pr for pr in every["prs"]}[PR_ID]["sessions"]] == [SID]


async def test_merging_one_does_not_end_it_while_the_other_is_open(routes):
    await a_session(routes, prs=[LINK, LINK2])
    await two_prs(routes.w, first="merged")
    found = await session(routes)
    assert [pr["status"] for pr in found["prs"]] == ["merged", "open"]
    assert found["pr_state"] == "open"
    await two_prs(routes.w, first="merged", second="closed")
    assert (await session(routes))["pr_state"] == "done"


async def test_an_ended_pr_of_done_is_still_known(routes):
    await a_session(routes, prs=[LINK])
    routes.w.repo.files.pop(RECORD)
    ended = {**ENTRY, "seen": {**SEEN, "status": "merged"}, "ended": "2026-11-26T12:00Z"}
    routes.w.write(f"pr-watch/done/{PR_ID}.json", ended)
    await routes.w.cache.refresh("poll")
    found = await session(routes)
    assert found["prs"][0]["status"] == "merged" and found["pr_state"] == "done"
    recent = (await read(routes, "/dev"))["recent"]
    assert [(pr["id"], [s["id"] for s in pr["sessions"]]) for pr in recent] == [(PR_ID, [SID])]


async def test_a_session_on_a_prs_branch_works_on_it_in_that_repo_only(routes):
    await a_session(routes, branch=BRANCH, branches=["main", BRANCH])
    await a_session(routes, session_id=OTHER, repo="gadgets", branch=BRANCH)
    assert await pr_rows(routes) == {PR_ID: [SID], PR2: []}
    found = await session(routes)
    assert found["prs"] == [
        {
            "repo": "acme/widgets",
            "number": 412,
            "url": URL,
            "id": PR_ID,
            "status": "open",
            "title": SEEN["title"],
        }
    ]
    assert (await session(routes, OTHER))["prs"] == []


async def test_a_session_that_moved_on_is_named_after_its_latest_pr(routes):
    # It opened 413 on its branch, then went to work on 412, which someone else opened.
    await a_session(routes, branch=BRANCH, branches=[BRANCH2, BRANCH], prs=[LINK2])
    found = await session(routes)
    assert [pr["id"] for pr in found["prs"]] == [PR2, PR_ID]
    assert found["pr"]["id"] == PR_ID
    assert await pr_rows(routes) == {PR_ID: [SID], PR2: [SID]}


async def test_the_branches_build_up_across_batches_latest_last(routes):
    await a_session(routes, branch=BRANCH2)
    await a_session(routes, branch=BRANCH)
    store = routes.app.state.hub_sessions
    assert store.branches_of([SID]) == {SID: [BRANCH2, BRANCH]}
    assert (await session(routes))["pr"]["id"] == PR_ID


async def test_branches_must_be_a_list_of_names(routes):
    body = {
        "machine": "mac",
        "session": {"id": SID, "stream": "main", "branches": "main"},
        "from_line": 0,
        "to_line": 0,
        "messages": [],
    }
    answer = await call(routes.app, "POST", "/sessions/ingest", routes.uploader, body)
    assert answer.status_code == 422 and answer.json()["field"] == "session.branches"
    await a_session(routes, branch=None, branches=["HEAD", 3, "", BRANCH, "x" * 400])
    assert routes.app.state.hub_sessions.branches_of([SID]) == {SID: [BRANCH, "x" * 249 + "…"]}


async def test_without_the_dev_activity_a_session_keeps_its_own_links(routes):
    routes.app.state.hub_pr_index = None
    await a_session(routes, prs=[LINK])
    found = await session(routes)
    assert found["prs"] == [{**LINK, "id": None, "status": None, "title": None}]
    assert found["pr"] == found["prs"][0] and found["pr_state"] is None


@pytest.mark.parametrize(
    ("statuses", "state"),
    [
        ([], None),
        (["open"], "open"),
        (["merged", "open"], "open"),
        (["merged", "closed"], "done"),
        (["merged", None], None),
        ([None, "open"], "open"),
    ],
)
def test_pr_state(statuses, state):
    assert hub_session_prs.pr_state([{"status": s} for s in statuses]) == state


@pytest.mark.parametrize(
    ("raw", "status"),
    [
        ("open", "open"),
        ("active", "open"),
        ("merged", "merged"),
        ("completed", "merged"),
        ("closed", "closed"),
        ("abandoned", "closed"),
    ],
)
def test_pr_status(raw, status):
    assert hub_session_prs.pr_status(raw) == status
