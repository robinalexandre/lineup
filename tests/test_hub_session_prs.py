"""A session linked to every PR it works on (hub_session_prs.py, API §7.1 and §8.3)."""

import pytest

from lineup_agent import hub_dev, hub_session_prs
from lineup_agent.hub_github import record_name
from tests.test_hub_github import ADO_RECORD, ENTRY, PR_ID, RECORD, SEEN, URL
from tests.test_hub_session_drafts import OTHER, SID, call, ready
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


# --- Linked and unlinked by hand (API §8.8) ------------------------------------------------------


async def put(routes, session_id=SID, repo="acme/widgets", number=413, method="PUT", token=None):
    path = f"/sessions/{session_id}/pr-links/{repo}/{number}"
    return await call(routes.app, method, path, token or routes.token)


async def test_a_pr_linked_by_hand_shows_on_the_session_and_on_the_pr(routes):
    await a_session(routes, prs=[LINK])
    assert await pr_rows(routes) == {PR_ID: [SID], PR2: []}
    answer = await put(routes)
    assert answer.status_code == 200, answer.text
    body = answer.json()
    assert body["session_id"] == SID
    assert [(pr["id"], pr.get("manual")) for pr in body["prs"]] == [(PR_ID, None), (PR2, True)]
    assert body["pr"]["id"] == PR2 and body["pr_state"] == "open"
    assert (await session(routes))["prs"] == body["prs"]
    assert await pr_rows(routes) == {PR_ID: [SID], PR2: [SID]}


async def test_a_pr_of_the_dev_activity_is_named_by_its_id(routes):
    await a_session(routes, prs=[LINK])
    answer = await call(routes.app, "PUT", f"/sessions/{SID}/pr-links/{PR2}", routes.token)
    assert answer.status_code == 200, answer.text
    assert [pr["id"] for pr in answer.json()["prs"]] == [PR_ID, PR2]
    answer = await call(routes.app, "DELETE", f"/sessions/{SID}/pr-links/{PR_ID}", routes.token)
    assert [pr["id"] for pr in answer.json()["prs"]] == [PR2]
    assert await pr_rows(routes) == {PR_ID: [], PR2: [SID]}


async def test_an_id_the_dev_activity_does_not_hold_is_not_found(routes):
    await a_session(routes)
    for method in ("PUT", "DELETE"):
        answer = await call(
            routes.app, method, f"/sessions/{SID}/pr-links/nope-1-abcd", routes.token
        )
        assert answer.status_code == 404
    routes.app.state.hub_pr_index = None
    assert (
        await call(routes.app, "PUT", f"/sessions/{SID}/pr-links/{PR2}", routes.token)
    ).status_code == 404


async def test_a_pr_unlinked_by_hand_leaves_the_session_and_the_pr(routes):
    await a_session(routes, branch=BRANCH, branches=[BRANCH2, BRANCH], prs=[LINK2])
    assert await pr_rows(routes) == {PR_ID: [SID], PR2: [SID]}
    answer = await put(routes, number=413, method="DELETE")
    assert [pr["id"] for pr in answer.json()["prs"]] == [PR_ID]
    assert await pr_rows(routes) == {PR_ID: [SID], PR2: []}
    # The branch's PR is an automatic link too, and goes the same way.
    await put(routes, number=412, method="DELETE")
    assert (await session(routes))["prs"] == []
    assert (await session(routes))["pr"] is None and (await session(routes))["pr_state"] is None
    assert await pr_rows(routes) == {PR_ID: [], PR2: []}


async def test_what_was_said_by_hand_wins_and_the_last_word_stands(routes):
    await a_session(routes, prs=[LINK])
    await put(routes, number=412, method="DELETE")
    await put(routes, number=412)
    again = await put(routes, number=412)
    assert [pr["id"] for pr in again.json()["prs"]] == [PR_ID]
    assert await pr_rows(routes) == {PR_ID: [SID], PR2: []}
    await put(routes, number=412, method="DELETE")
    assert (await session(routes))["prs"] == []


async def test_the_manual_links_survive_the_next_uploads(routes):
    await a_session(routes, prs=[LINK])
    await put(routes, number=412, method="DELETE")
    await put(routes, number=413)
    await a_session(routes, prs=[LINK], branch=BRANCH, branches=[BRANCH])
    assert [pr["id"] for pr in (await session(routes))["prs"]] == [PR2]
    store = routes.app.state.hub_sessions
    assert store.pr_links_of([SID]) == {
        SID: [("acme/widgets", 412, False), ("acme/widgets", 413, True)]
    }


async def test_a_repository_is_matched_whatever_its_case(routes):
    await a_session(routes, prs=[LINK])
    assert (await put(routes, repo="Acme/Widgets", number=412, method="DELETE")).status_code == 200
    assert (await session(routes))["prs"] == []
    await put(routes, repo="ACME/widgets", number=413)
    assert [pr["id"] for pr in (await session(routes))["prs"]] == [PR2]


async def test_a_pr_the_dev_activity_does_not_follow_is_linked_with_no_state(routes):
    await a_session(routes)
    assert (await put(routes, repo="acme/gadgets", number=9)).status_code == 200
    found = await session(routes)
    assert found["prs"] == [
        {
            "repo": "acme/gadgets",
            "number": 9,
            "url": "https://github.com/acme/gadgets/pull/9",
            "id": None,
            "status": None,
            "title": None,
            "manual": True,
        }
    ]
    assert found["pr_state"] is None
    assert (await put(routes, repo="acme/gadgets", number=9, method="DELETE")).status_code == 200
    assert (await session(routes))["prs"] == []


async def test_without_the_dev_activity_the_hand_links_still_apply(routes):
    routes.app.state.hub_pr_index = None
    await a_session(routes, prs=[LINK])
    await put(routes, number=412, method="DELETE")
    await put(routes, number=413)
    assert [pr["number"] for pr in (await session(routes))["prs"]] == [413]


async def test_a_unlinked_pr_stays_out_of_the_lists_and_the_overview(routes):
    await a_session(routes, prs=[LINK])
    await put(routes, number=412, method="DELETE")
    listed = (await read(routes, "/sessions"))["sessions"][0]
    assert listed["prs"] == [] and listed["pr"] is None
    found = await read(routes, "/sessions/search?q=Go")
    assert found["results"][0]["session"]["prs"] == []


@pytest.mark.parametrize(
    ("kwargs", "status", "field"),
    [
        ({"session_id": "9b0c0000-0000-4000-8000-00000000ffff"}, 404, None),
        ({"number": 0}, 422, "number"),
        ({"number": "12x"}, 422, "number"),
        ({"number": 10**9 + 1}, 422, "number"),
        ({"repo": "acme/wid gets"}, 422, "repo"),
    ],
)
async def test_a_link_by_hand_is_validated(routes, kwargs, status, field):
    await a_session(routes)
    for method in ("PUT", "DELETE"):
        answer = await put(routes, method=method, **kwargs)
        assert answer.status_code == status, answer.text
        if field:
            assert answer.json()["field"] == field


async def test_any_paired_app_may_but_an_uploader_may_not(routes):
    await a_session(routes)
    assert (await put(routes, token=routes.uploader)).status_code == 403
    assert (await put(routes, token="nope")).status_code == 401


async def test_the_sessions_being_off_the_routes_are_not_found(routes):
    routes.app.state.hub_sessions = None
    assert (await put(routes)).status_code == 404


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


# --- The worktrees a runner made (API §8.4, "Worktrees") --------------------------------------

WT = "wt_" + "0" * 16
WT2 = "wt_" + "1" * 16


def worktree(worktree_id=WT, branch=BRANCH2, sessions=(SID,), local="clean", repo="widgets"):
    return {
        "id": worktree_id,
        "repo": repo,
        "branch": branch,
        "sessions": list(sessions),
        "local": local,
    }


async def report(routes, *worktrees, machine="mac"):
    body = {"machine": machine, "worktrees": list(worktrees)}
    return await call(routes.app, "POST", "/sessions/remote/runner/worktrees", routes.runner, body)


async def decided(routes, *worktrees) -> dict[str, object]:
    """Each reported worktree's fate: True to remove it, else why it is kept."""
    answer = await report(routes, *worktrees)
    assert answer.status_code == 200, answer.text
    return {w["id"]: w["remove"] or w["kept"] for w in answer.json()["worktrees"]}


async def kept(routes) -> list[dict]:
    """The computer's worktrees as GET /sessions/remote lists them (that route is shadowed
    by GET /sessions/{id} in this fixture's order of routers)."""
    machines = routes.app.state.hub_sessions_remote.machines({"mac"}, set())
    return next(m for m in machines if m["machine"] == "mac")["worktrees"]


async def test_a_clean_worktree_goes_once_every_pr_of_its_sessions_ended(routes):
    await a_session(routes, branch=BRANCH2, prs=[LINK2, LINK])
    assert await decided(routes, worktree()) == {WT: "pr_open"}
    shown = await kept(routes)
    assert [(w["id"], w["repo"], w["branch"], w["kept"], w["sessions"]) for w in shown] == [
        (WT, "widgets", BRANCH2, "pr_open", [SID])
    ]
    assert {(pr["id"], pr["status"]) for pr in shown[0]["prs"]} == {(PR2, "open"), (PR_ID, "open")}
    # One merged while the other is open: still kept.
    await two_prs(routes.w, second="merged")
    assert await decided(routes, worktree()) == {WT: "pr_open"}
    await two_prs(routes.w, first="closed", second="merged")
    assert await decided(routes, worktree()) == {WT: True}
    assert await kept(routes) == []


async def test_what_the_computer_sees_keeps_it_whatever_the_prs(routes):
    await a_session(routes, branch=BRANCH2, prs=[LINK2])
    await two_prs(routes.w, second="merged")
    reported = [worktree(local=local) for local in ("uncommitted", "unpushed", "open_session")]
    for one in reported:
        assert await decided(routes, one) == {WT: one["local"]}
    assert [w["kept"] for w in await kept(routes)] == ["open_session"]


async def test_its_branchs_pr_counts_without_a_session(routes):
    await two_prs(routes.w, second="merged")
    found = await decided(
        routes,
        worktree(sessions=()),
        worktree(WT2, sessions=(), repo="gadgets"),
    )
    assert found == {WT: True, WT2: "no_pr"}
    assert [w["id"] for w in await kept(routes)] == [WT2]


async def test_a_session_still_at_work_keeps_it(routes):
    await a_session(routes, branch=BRANCH2, prs=[LINK2])
    await two_prs(routes.w, second="merged")
    await ready(routes)
    sent = {"session_id": SID, "text": "One more thing"}
    answer = await call(routes.app, "POST", "/sessions/remote/send", routes.token, sent)
    assert answer.status_code == 201, answer.text
    assert await decided(routes, worktree()) == {WT: "running"}


async def test_a_pr_the_dev_activity_does_not_know_keeps_it(routes):
    unknown = {"repo": "acme/widgets", "number": 999, "url": URL[:-3] + "999"}
    await a_session(routes, branch="feat/other", prs=[unknown])
    assert await decided(routes, worktree(branch="feat/other")) == {WT: "pr_unknown"}
    routes.app.state.hub_pr_index = None
    await a_session(routes, branch=BRANCH2, prs=[LINK2])
    assert await decided(routes, worktree()) == {WT: "pr_unknown"}


async def test_the_report_replaces_the_list(routes):
    await decided(routes, worktree(sessions=(), repo="gadgets"), worktree(WT2, sessions=()))
    assert len(await kept(routes)) == 2
    await decided(routes)
    assert await kept(routes) == []


@pytest.mark.parametrize(
    ("change", "field"),
    [
        ({"id": "../../etc"}, "worktrees[0].id"),
        ({"id": "/Users/x/dev/widgets"}, "worktrees[0].id"),
        ({"repo": "../widgets"}, "worktrees[0].repo"),
        ({"branch": "-b"}, "worktrees[0].branch"),
        ({"sessions": ["not-a-session"]}, "worktrees[0].sessions"),
        ({"local": "gone"}, "worktrees[0].local"),
    ],
)
async def test_a_report_is_validated(routes, change, field):
    answer = await report(routes, {**worktree(), **change})
    assert answer.status_code == 422 and answer.json()["field"] == field


async def test_a_runner_reports_for_its_own_computer_only(routes):
    answer = await report(routes, worktree(), machine="other")
    assert answer.status_code == 422 and answer.json()["field"] == "machine"
    twice = await report(routes, worktree(), worktree())
    assert twice.status_code == 422 and twice.json()["field"] == "worktrees[1].id"
    app = await call(routes.app, "POST", "/sessions/remote/runner/worktrees", routes.token, {})
    assert app.status_code == 403


async def preview(routes) -> dict:
    machines = routes.app.state.hub_sessions_remote.machines({"mac"}, set())
    return next(m for m in machines if m["machine"] == "mac")["cleanup"]


async def test_the_preview_lists_what_goes_and_what_stays_with_why(routes):
    await two_prs(routes.w, second="merged")
    assert (await preview(routes))["worktrees"] == []
    answer = await decided(
        routes, worktree(sessions=()), worktree(WT2, sessions=(), repo="gadgets")
    )
    assert answer == {WT: True, WT2: "no_pr"}
    shown = await preview(routes)
    assert shown["removal"] is None and shown["reported_at"]
    verdicts = {w["id"]: (w["remove"], w["kept"]) for w in shown["worktrees"]}
    # The preview is the very answer the runner acts on at its next pass.
    assert verdicts == {WT: (True, None), WT2: (False, "no_pr")}
    # The older list still holds only what stays.
    assert [w["id"] for w in await kept(routes)] == [WT2]
    await decided(routes)
    assert (await preview(routes))["worktrees"] == []


async def test_a_failed_archive_script_keeps_it_and_is_listed(routes):
    await two_prs(routes.w, second="merged")
    for state in ("failed", "timeout"):
        found = await decided(routes, {**worktree(sessions=()), "archive": state})
        assert found == {WT: "archive_failed"}
    found = await decided(routes, {**worktree(sessions=()), "archive": "pending"})
    assert found == {WT: True}
    (item,) = (await preview(routes))["worktrees"]
    assert item["remove"] is True and item["archive"] == "pending"
    answer = await report(routes, {**worktree(), "archive": "later"})
    assert answer.status_code == 422 and answer.json()["field"] == "worktrees[0].archive"


async def test_the_poll_carries_the_removal_switch(routes):
    base = {"machine": "mac", "computer": "on", "repos": [], "version": "1.4"}
    for extra, stored in (({"cleanup": "off"}, "off"), ({}, None), ({"cleanup": "on"}, "on")):
        answer = await call(
            routes.app, "POST", "/sessions/remote/runner/poll", routes.runner, {**base, **extra}
        )
        assert answer.status_code == 200, answer.text
        assert (await preview(routes))["removal"] == stored
    answer = await call(
        routes.app,
        "POST",
        "/sessions/remote/runner/poll",
        routes.runner,
        {**base, "cleanup": "maybe"},
    )
    assert answer.status_code == 422 and answer.json()["field"] == "cleanup"
