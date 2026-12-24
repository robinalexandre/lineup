"""Merging a PR before its branch rules are met, when GitHub says the user may
(hub_pr_force.py, API §7.4). GitHub is a fake: no real PR is merged."""

import json

import httpx
import pytest

from lineup_agent import hub_features, hub_pr_force
from tests.test_hub import assert_error
from tests.test_hub_pr_actions import HEAD, call, pr
from tests.test_hub_pr_actions import routes as plain  # noqa: F401

FORCE = pr("/force-merge")
MERGE = "PUT repos/acme/widgets/pulls/412/merge"


class Rules:
    """The branch's rulesets and GitHub's "merge as admin", on top of the REST fake."""

    def __init__(self, routes_) -> None:
        host = routes_.w.host
        self.host = host
        self.pull = host.pulls[("acme", "widgets", 412)]
        self.rules = [
            {
                "type": "pull_request",
                "ruleset_id": 5,
                "parameters": {"required_approving_review_count": 1},
            },
            {"type": "required_status_checks", "ruleset_id": 5},
        ]
        self.bypass: dict[int, str | None] = {5: "always"}
        self.admin: dict | None = {"viewerCanMergeAsAdmin": False, "reviewDecision": None}
        host.repo["permissions"] = {"push": True}
        inner = host.handle

        async def handle(request: httpx.Request) -> httpx.Response:
            path = request.url.path.strip("/")
            if path == "repos/acme/widgets/rules/branches/main":
                if self.rules is None:
                    return httpx.Response(403, json={"message": "Upgrade to use rulesets"})
                return httpx.Response(200, json=self.rules)
            if path.startswith("repos/acme/widgets/rulesets/"):
                said = self.bypass[int(path.rpartition("/")[2])]
                return httpx.Response(200, json={"current_user_can_bypass": said} if said else {})
            if (
                path == "graphql"
                and "viewerCanMergeAsAdmin" in json.loads(request.content)["query"]
            ):
                if self.admin is None:
                    return httpx.Response(200, json={"errors": [{"message": "no"}]})
                return httpx.Response(200, json={"data": {"node": self.admin}})
            return await (merged if path.endswith("/412/merge") else inner)(request)

        async def merged(request: httpx.Request) -> httpx.Response:
            body = json.loads(request.content)
            routes_.writes.calls.append(("PUT", request.url.path.strip("/"), body))
            if refusal := host.refuse.get("merge"):
                return httpx.Response(refusal[0], json={"message": refusal[1]})
            assert body["sha"] == self.pull["head"]["sha"]
            self.pull.update(state="closed", merged_at="2026-11-26T14:00:00Z")
            return httpx.Response(200, json={"merged": True})

        host.handle = handle

    def check(self, conclusion: str | None, name: str = "build") -> None:
        status = "completed" if conclusion else "in_progress"
        self.host.check_runs[HEAD] = [
            {"name": name, "status": status, "conclusion": conclusion, "html_url": None, "id": 1}
        ]


@pytest.fixture
def routes(plain):  # noqa: F811
    plain.app.include_router(hub_pr_force.router)
    return plain


@pytest.fixture
def gh(routes):
    return Rules(routes)


def ask(*unmet: str, **over) -> dict:
    return {"head": HEAD, "confirmed": True, "unmet": list(unmet), **over}


def merges(routes) -> list[dict]:
    return [body for m, p, body in routes.writes.calls if f"{m} {p}" == MERGE]


async def offered(routes) -> dict:
    answer = await call(routes, "GET", FORCE)
    assert answer.status_code == 200, answer.text
    return answer.json()


async def test_a_pr_waiting_for_a_review_is_merged_by_who_may_bypass_the_ruleset(routes, gh):
    found = await offered(routes)
    assert found == {
        "head": HEAD,
        "base": "main",
        "available": True,
        "reason": None,
        "bypass": True,
        "unmet": [{"code": "review_missing", "names": [], "count": 0}],
    }
    # The plain merge keeps its rule: it refuses a PR that waits for a review.
    refused = await call(routes, "POST", pr("/merge"), {})
    assert_error(refused, 409, "host_refused")
    answer = await call(routes, "POST", FORCE, ask("review_missing"))
    assert answer.status_code == 200, answer.text
    assert answer.json()["pr"]["status"] == "merged"
    assert merges(routes) == [{"merge_method": "squash", "sha": HEAD}]


async def test_what_is_skipped_is_named(routes, gh):
    gh.check("failure")
    gh.pull["mergeable_state"] = "behind"
    routes.w.host.reviews[412] = [
        {"id": 7, "user": {"login": "jane"}, "state": "CHANGES_REQUESTED", "body": ""}
    ]
    found = await offered(routes)
    assert [(u["code"], u["names"]) for u in found["unmet"]] == [
        ("checks_failed", ["build"]),
        ("changes_requested", ["jane"]),
        ("review_missing", []),
        ("behind", []),
    ]


def test_a_stacked_pr_names_the_branch_that_goes_first_and_nothing_is_left_unsaid():
    seen = {"status": "open", "target": "feat/base", "checks": {}, "votes": {}}
    assert hub_pr_force.unmet_of(seen, "clean", 0, False) == [
        {"code": "base_first", "names": ["feat/base"], "count": 1}
    ]
    alone = {**seen, "target": "main"}
    assert [u["code"] for u in hub_pr_force.unmet_of(alone, "clean", 0, False)] == [
        "review_missing"
    ]


async def test_something_new_since_the_confirmation_refuses(routes, gh):
    gh.check("failure")
    answer = await call(routes, "POST", FORCE, ask("review_missing"))
    assert_error(answer, 409, "head_moved")
    answer = await call(routes, "POST", FORCE, ask("review_missing", head="d" * 40))
    assert_error(answer, 409, "head_moved")
    assert merges(routes) == []


@pytest.mark.parametrize("answer", ["never", None])
async def test_who_may_not_bypass_is_not_offered_it_and_is_refused(routes, gh, answer):
    gh.bypass[5] = answer
    found = await offered(routes)
    assert found["available"] is False and found["reason"] == "no_right"
    refused = await call(routes, "POST", FORCE, ask("review_missing"))
    assert_error(refused, 409, "host_refused")
    assert merges(routes) == []


async def test_one_ruleset_that_says_never_is_enough(routes, gh):
    gh.rules.append({"type": "deletion", "ruleset_id": 6})
    gh.bypass[6] = "never"
    gh.admin = {"viewerCanMergeAsAdmin": True}
    assert (await offered(routes))["reason"] == "no_right"


@pytest.mark.parametrize("rules", [[], None])
async def test_classic_protection_asks_the_pr_itself(routes, gh, rules):
    gh.rules = rules
    assert (await offered(routes))["reason"] == "no_right"
    gh.admin = {"viewerCanMergeAsAdmin": True, "reviewDecision": "REVIEW_REQUIRED"}
    found = await offered(routes)
    assert found["available"] is True and found["unmet"][0]["code"] == "review_missing"
    gh.admin = None
    assert (await offered(routes))["reason"] == "no_right"


async def test_a_failed_check_that_is_not_required_needs_only_write_access(routes, gh):
    gh.check("failure", "lint")
    gh.pull["mergeable_state"] = "unstable"
    found = await offered(routes)
    assert found["available"] is True and found["bypass"] is False
    assert [u["code"] for u in found["unmet"]] == ["checks_failed"]
    routes.w.host.repo["permissions"] = {"push": False}
    assert (await offered(routes))["reason"] == "no_right"


async def test_a_draft_a_conflict_a_ready_or_an_ended_pr_is_not_forced(routes, gh):
    for change, reason in (
        ({"draft": True}, "draft"),
        ({"draft": False, "mergeable_state": "dirty"}, "conflicts"),
        ({"mergeable_state": "clean"}, "ready"),
        ({"state": "closed"}, "ended"),
    ):
        gh.pull.update(change)
        found = await offered(routes)
        assert (found["available"], found["reason"]) == (False, reason)
        refused = await call(routes, "POST", FORCE, ask(*hub_pr_force.UNMET))
        assert_error(refused, 409, "host_refused")
    assert merges(routes) == []


async def test_a_retry_after_the_merge_answers_the_merged_pr(routes, gh):
    for _ in range(2):
        answer = await call(routes, "POST", FORCE, ask("review_missing"))
        assert answer.status_code == 200, answer.text
        assert answer.json()["pr"]["status"] == "merged"
    assert len(merges(routes)) == 1


async def test_only_a_trusted_device_forces_a_merge(routes, gh):
    store = routes.app.state.hub
    minted = store.mint_code("app", None, "agent")
    _, web = store.pair(minted.code, None, "web", None, None, "Browser", client="web")
    answer = await call(routes, "POST", FORCE, ask("review_missing"), web)
    assert_error(answer, 403, "no_passkey")
    assert (await call(routes, "GET", FORCE, token=web)).status_code == 200
    assert (await call(routes, "POST", FORCE, {}, routes.uploader)).status_code == 403
    assert merges(routes) == []


async def test_actions_off_malformed_bodies_and_github_s_refusal(routes, gh):
    for body, field in (
        (ask("review_missing", head="x"), "head"),
        ({"head": HEAD, "confirmed": True}, "unmet"),
        (ask("everything"), "unmet"),
        (ask("review_missing", confirmed=False), "confirmed"),
        (ask("review_missing", method="fast"), "method"),
    ):
        assert_error(await call(routes, "POST", FORCE, body), 422, "invalid", field=field)
    routes.w.host.refuse["merge"] = (405, "Repository rule violations found")
    refused = await call(routes, "POST", FORCE, ask("review_missing"))
    assert_error(refused, 409, "host_refused")
    assert "Repository rule violations" in refused.text
    routes.w.github.actions = False
    assert_error(await call(routes, "POST", FORCE, ask("review_missing")), 503, "disabled")


def test_the_feature_comes_with_dev_and_the_main_app_mounts_the_routes():
    from lineup_agent.main import app

    dev = next(f for f in hub_features.FEATURES if f.name == "dev")
    assert "dev_force_merge" in dev.names
    for method in ("GET", "POST"):
        scope = {"type": "http", "method": method, "path": "/hub/v1/dev/prs/x/force-merge"}
        assert any(r.matches(scope)[0].name == "FULL" for r in app.routes)
