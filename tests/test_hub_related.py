from lineup_agent import hub_dev, hub_prs, hub_related
from lineup_agent.hub_related import Known, attach, place_of

GH = "https://github.com/acme/widgets"
GL = "https://gitlab.example.com/team/sub/app"
ADO = "https://dev.azure.com/acme/Shop/_git/web"


def pr(url: str, title: str = "feat: a", status: str = "open") -> dict:
    match = hub_prs.pr_match(url)
    return {
        "id": hub_prs.record_name(url),
        "space": "perso",
        "host": hub_prs.host_of(url),
        "url": url,
        "repo": match["repo"],
        "number": int(match["id"]),
        "title": title,
        "status": status,
    }


def issue(url: str, title: str = "bug: it breaks", state: str = "open") -> dict:
    match = hub_prs.GITHUB_ISSUE_URL.match(url) or hub_prs.GITLAB_ISSUE_URL.match(url)
    return {
        "id": hub_prs.place_id(url),
        "space": "perso",
        "url": url,
        "repo": match["repo"],
        "number": int(match["id"]),
        "title": title,
        "state": state,
    }


def run(url: str, repo: str, branch: str, number: str = "7", status: str = "failed") -> dict:
    return {
        "id": hub_prs.build_id(url),
        "space": "perso",
        "host": hub_prs.host_of(url),
        "url": url,
        "repo": repo,
        "pipeline": "CI",
        "number": number,
        "branch": branch,
        "status": status,
    }


def short(items: list[dict]) -> list[tuple]:
    return [
        (i["kind"], i["number"] or i["title"], i["state"], i["relation"], i["id"] is not None)
        for i in items
    ]


def test_places_are_one_spelling_per_repository():
    assert place_of(f"{GH}/pull/4") == place_of("https://github.com/Acme/Widgets/issues/9")
    assert place_of(f"{GL}/-/merge_requests/3") == "gitlab:gitlab.example.com/team/sub/app"
    assert place_of(f"{ADO}/pullrequest/12") == "ado:acme/shop/web"
    assert place_of("https://dev.azure.com/acme/Shop/_build/results?buildId=5", "web") == (
        "ado:acme/shop/web"
    )
    assert place_of("https://example.com/x") == ""


def test_github_pr_issue_and_run_link_each_other():
    mine = pr(f"{GH}/pull/412", "fix: the importer")
    ended = pr(f"{GH}/pull/400", "fix: older try", "closed")
    followed = issue(f"{GH}/issues/9")
    on_branch = run(f"{GH}/actions/runs/901", "widgets", "fix/importer")
    on_main = run(f"{GH}/actions/runs/902", "widgets", "main", "8", "succeeded")
    known = Known(
        prs=[mine],
        recent=[ended],
        reviews=[],
        builds=[on_branch, on_main],
        issues=[followed],
        texts={
            mine["id"]: ("Closes #9, see acme/api#3 and #400.\n\nAB#77 stays out.", "fix/importer"),
            ended["id"]: ("Tried something for #9.", "fix/try"),
        },
        deployments=[
            {
                "id": "d_1",
                "url": f"{GH}/actions/runs/950",
                "owner": "acme",
                "repo": "widgets",
                "branch": "fix/importer",
                "workflow": "deploy",
                "number": 31,
            }
        ],
    )
    attach(known)
    assert short(mine["related"]) == [
        ("issue", 9, "open", "closes", True),
        ("issue", 3, None, "mentions", False),
        ("pr", 400, "closed", "mentions", True),
        ("run", 7, "failed", None, True),
        ("deployment", 31, "waiting", None, True),
    ]
    assert mine["related"][1]["url"] == "https://github.com/acme/api/issues/3"
    # The issue lists the PRs that close or mention it, the open one first.
    assert short(followed["related"]) == [
        ("pr", 412, "open", "closes", True),
        ("pr", 400, "closed", "mentions", True),
    ]
    # A run on the PR's branch names it; one on main its branch.
    assert short(on_branch["related"]) == [("pr", 412, "open", None, True)]
    assert on_main["related"] == [
        {
            "kind": "branch",
            "id": None,
            "host": "github",
            "repo": "widgets",
            "number": None,
            "title": "main",
            "state": None,
            "url": f"{GH}/tree/main",
            "relation": None,
        }
    ]


def test_github_links_the_host_named_are_used_and_the_open_prs_come_first():
    followed = issue(f"{GH}/issues/9")
    mine = pr(f"{GH}/pull/412")
    named = run(f"{GH}/actions/runs/903", "widgets", "release")
    known = Known(
        prs=[mine],
        recent=[],
        reviews=[pr(f"{GH}/pull/77", "feat: theirs")],
        builds=[named],
        issues=[followed],
        run_prs={named["id"]: [77, 5]},
        issue_links={
            followed["id"]: [
                {"url": f"{GH}/pull/300", "number": 300, "title": "old fix", "state": "merged"},
                {"url": f"{GH}/pull/412", "number": 412, "title": "x", "state": "open"},
                {"url": "https://example.com/not/a/pr", "number": 1},
            ]
        },
    )
    attach(known)
    assert short(followed["related"]) == [
        ("pr", 412, "open", "mentions", True),
        ("pr", 300, "merged", "mentions", False),
    ]
    assert followed["related"][1]["title"] == "old fix"
    # The timeline's PR names the issue back.
    assert short(mine["related"]) == [("issue", 9, "open", "mentions", True)]
    # The run's PRs as the host named them: one the hub lists (a review request), one not.
    assert short(named["related"]) == [
        ("review", 77, "open", None, True),
        ("pr", 5, None, None, False),
    ]
    assert named["related"][1]["url"] == f"{GH}/pull/5"


def test_a_link_to_another_host_in_a_description_is_left_out():
    mine = pr(f"{GH}/pull/412")
    known = Known(
        prs=[mine],
        recent=[],
        reviews=[],
        builds=[],
        issues=[],
        texts={mine["id"]: ("Fixes https://evil.example/acme/widgets/issues/9", "")},
    )
    attach(known)
    assert mine["related"] == []


def test_gitlab_merge_request_issue_and_pipeline():
    mr = pr(f"{GL}/-/merge_requests/3", "feat: export")
    followed = issue(f"{GL}/-/issues/5")
    by_ref = run(f"{GL}/-/pipelines/70", "app", "refs/merge-requests/3/head")
    by_branch = run(f"{GL}/-/pipelines/71", "app", "feat/export", "71")
    on_tag = run(f"{GL}/-/pipelines/72", "app", "v1.2.0", "72", "succeeded")
    known = Known(
        prs=[mr],
        recent=[],
        reviews=[],
        builds=[by_ref, by_branch, on_tag],
        issues=[followed],
        texts={mr["id"]: ("Implements #5 and fixes other/lib#8.", "feat/export")},
    )
    attach(known)
    assert short(mr["related"]) == [
        ("issue", 5, "open", "closes", True),
        ("issue", 8, None, "closes", False),
        ("run", 71, "failed", None, True),
    ]
    assert mr["related"][1]["url"] == "https://gitlab.example.com/other/lib/-/issues/8"
    assert short(followed["related"]) == [("pr", 3, "open", "closes", True)]
    assert short(by_ref["related"]) == [("pr", 3, "open", None, True)]
    assert short(by_branch["related"]) == [("pr", 3, "open", None, True)]
    assert short(on_tag["related"]) == [("branch", "v1.2.0", None, None, False)]
    assert on_tag["related"][0]["url"] == f"{GL}/-/tree/v1.2.0"


def test_azure_devops_pr_work_items_and_runs():
    active = pr(f"{ADO}/pullrequest/12", "feat: cart", "active")
    build = "https://dev.azure.com/acme/Shop/_build/results?buildId="
    pr_build = run(f"{build}1", "web", "refs/pull/12/merge", "20261126.1")
    other = run(f"{build}2", "web", "refs/pull/13/merge", "20261126.2")
    manual = run(f"{build}3", "web", "main", "20261126.3")
    known = Known(
        prs=[active],
        recent=[],
        reviews=[],
        builds=[pr_build, other, manual],
        issues=[],
        texts={active["id"]: ("Resolves #4512", "feat/cart")},
    )
    attach(known)
    assert short(active["related"]) == [("issue", 4512, None, "closes", False)]
    assert active["related"][0]["url"] == "https://dev.azure.com/acme/Shop/_workitems/edit/4512"
    assert short(pr_build["related"]) == [("pr", 12, "open", None, True)]
    assert other["related"][0]["url"] == f"{ADO}/pullrequest/13"
    assert short(manual["related"]) == [("branch", "main", None, None, False)]
    assert manual["related"][0]["url"] == f"{ADO}?version=GBmain"


def test_the_view_drops_related_items_of_a_space_left_out():
    mine = pr(f"{GH}/pull/412")
    work = issue(f"{GH}/issues/9")
    work["space"] = "pro"
    known = Known(
        prs=[mine],
        recent=[],
        reviews=[],
        builds=[],
        issues=[work],
        texts={mine["id"]: ("Closes #9 and #10", "")},
    )
    attach(known)
    view = hub_dev.DevView(
        watch=None,  # type: ignore[arg-type]
        status={},
        prs=[{**mine, "sessions": []}],
        reviews=[],
        builds=[],
        issues=[work],
        recent=[],
        sources={},
        related_spaces={mine["id"]: "perso", work["id"]: "pro"},
    )
    perso = view.as_json("perso")["prs"][0]["related"]
    assert [i["number"] for i in perso] == [10]
    assert [i["number"] for i in view.as_json("all")["prs"][0]["related"]] == [9, 10]


def test_lists_are_capped():
    mine = pr(f"{GH}/pull/412")
    refs = " ".join(f"#{n}" for n in range(1, 40))
    known = Known(
        prs=[mine], recent=[], reviews=[], builds=[], issues=[], texts={mine["id"]: (refs, "")}
    )
    attach(known)
    assert len(mine["related"]) == hub_related.LIMIT
