"""Viewed files, the merge queue, stacked PRs and the threads resolved after a push
(hub_pr_actions.py, hub_pr_stacks.py, hub_pr_threads.py; API §7.4). GitHub is a fake: no real PR
is written."""

import json
from urllib.parse import parse_qs

import httpx
import pytest

from lineup_agent import hub_features, hub_pr_stacks, hub_pr_threads
from lineup_agent.hub_pr_threads import ThreadResolves
from tests.test_hub import assert_error
from tests.test_hub_github import PR_ID, URL
from tests.test_hub_pr_actions import HEAD, call, pr
from tests.test_hub_pr_actions import routes as plain  # noqa: F401

NEW_HEAD = "e" * 40
OTHER = "d" * 40
REPO = "acme/widgets"


def pull(number, head, base, state="open", merged=False, draft=False, repo=REPO):
    return {
        "number": number,
        "title": f"PR {number}",
        "state": "closed" if merged else state,
        "merged_at": "2026-11-26T10:00:00Z" if merged else None,
        "draft": draft,
        "html_url": f"https://github.com/acme/widgets/pull/{number}",
        "head": {"ref": head, "sha": "a" * 40, "repo": {"full_name": repo}},
        "base": {"ref": base},
    }


class GitHub:
    """The GraphQL and listing calls the new actions make, on top of the REST fake."""

    def __init__(self, routes_):
        self.files = {"src/a.py": "UNVIEWED", "src/b.py": "VIEWED", "docs/c.md": "DISMISSED"}
        self.queue = {"available": False, "entry": None}
        self.threads = [
            {
                "id": "PRRT_1",
                "isResolved": False,
                "comments": {
                    "totalCount": 2,
                    "nodes": [
                        {"databaseId": 7, "author": {"login": "bob"}},
                        {"databaseId": 8, "author": {"login": "ana"}},
                    ],
                },
            },
            {
                "id": "PRRT_2",
                "isResolved": False,
                "comments": {
                    "totalCount": 1,
                    "nodes": [{"databaseId": 20, "author": {"login": "bob"}}],
                },
            },
            {
                "id": "PRRT_3",
                "isResolved": True,
                "comments": {
                    "totalCount": 1,
                    "nodes": [{"databaseId": 30, "author": {"login": "bob"}}],
                },
            },
        ]
        self.pulls: list[dict] = []
        self.mutations: list[tuple[str, dict]] = []
        self.creations: list[dict] = []
        self.refuse_resolve: str | None = None
        self.refuse_enqueue: str | None = None
        self.push_on_refuse = False
        self.pull412 = routes_.w.host.pulls[("acme", "widgets", 412)]
        self.listed: list[str] = []
        inner = routes_.w.host.handle
        host = routes_.w.host
        current = host.pulls[("acme", "widgets", 412)]
        current.update(number=412, html_url=URL)
        current["head"]["repo"] = {"full_name": REPO}

        async def handle(request: httpx.Request) -> httpx.Response:
            path = request.url.path.strip("/")
            body = json.loads(request.content) if request.content else None
            if path == "graphql":
                return httpx.Response(200, json=self.graphql(body))
            if path == "repos/acme/widgets/pulls":
                if request.method == "POST":
                    self.creations.append(body)
                    if host.refuse.get(path):
                        status, message = host.refuse[path]
                        return httpx.Response(status, json={"message": message})
                    made = pull(500, body["head"], body["base"], draft=body["draft"])
                    return httpx.Response(201, json=made)
                self.listed.append(request.url.query.decode())
                query = {k: v[0] for k, v in parse_qs(request.url.query.decode()).items()}
                found = [p for p in [*self.pulls, current] if self.matches(p, query)]
                return httpx.Response(200, json=found)
            return await inner(request)

        host.handle = handle

    @staticmethod
    def matches(p, query):
        if "head" in query and f"acme:{p['head']['ref']}" != query["head"]:
            return False
        if "base" in query and p["base"]["ref"] != query["base"]:
            return False
        return query.get("state") != "open" or p["state"] == "open"

    def graphql(self, body):
        text, variables = body["query"], body["variables"]
        if "unmarkFileAsViewed" in text or "markFileAsViewed" in text:
            self.mutations.append((text.split("(")[0] + variables["path"], variables))
            self.files[variables["path"]] = "UNVIEWED" if "unmark" in text else "VIEWED"
            return {"data": {}}
        if "viewerViewedState" in text:
            nodes = [{"path": p, "viewerViewedState": s} for p, s in self.files.items()]
            files = {"nodes": nodes, "pageInfo": {"hasNextPage": False, "endCursor": None}}
            return {"data": {"node": {"files": files}}}
        if "enqueuePullRequest" in text:
            assert "expectedHeadOid: $head" in text
            if self.refuse_enqueue:
                if self.push_on_refuse:
                    self.pull412["head"]["sha"] = NEW_HEAD
                return {"errors": [{"message": self.refuse_enqueue}]}
            self.mutations.append(("enqueue", variables))
            self.queue["entry"] = {"id": "MQE_1", "position": 1, "state": "QUEUED"}
            return {"data": {}}
        if "dequeuePullRequest" in text:
            self.mutations.append(("dequeue", variables))
            self.queue["entry"] = None
            return {"data": {}}
        if "mergeQueue(branch" in text:
            queue = {"id": "MQ_1"} if self.queue["available"] else None
            return {
                "data": {
                    "repository": {"mergeQueue": queue},
                    "node": {"mergeQueueEntry": self.queue["entry"]},
                }
            }
        if "resolveReviewThread" in text:
            if self.refuse_resolve:
                return {"errors": [{"message": self.refuse_resolve}]}
            self.mutations.append(("resolve", variables))
            for thread in self.threads:
                if thread["id"] == variables["id"]:
                    thread["isResolved"] = True
            return {"data": {}}
        if "reviewThreads" in text:
            nodes = {"nodes": self.threads, "pageInfo": {"hasNextPage": False}}
            return {"data": {"repository": {"pullRequest": {"reviewThreads": nodes}}}}
        raise AssertionError(text)


@pytest.fixture
def routes(plain, tmp_path):  # noqa: F811
    plain.app.include_router(hub_pr_stacks.router)
    plain.app.include_router(hub_pr_threads.router)
    plain.store = ThreadResolves(tmp_path / "hub" / "pr-thread-resolves.json")
    plain.app.state.hub_thread_resolves = plain.store
    plain.tmp = tmp_path
    return plain


@pytest.fixture
def gh(routes):
    return GitHub(routes)


# --- Files viewed ---------------------------------------------------------------------------


async def test_viewed_files_are_read_and_marked_on_github(routes, gh):
    body = (await call(routes, "GET", pr("/viewed"))).json()
    assert body["head"] == HEAD and body["viewed"] == ["src/b.py"]
    answer = await call(
        routes,
        "POST",
        pr("/viewed"),
        {"head": HEAD, "paths": ["src/a.py", "src/b.py"], "viewed": True},
    )
    assert answer.status_code == 200, answer.text
    # src/b.py was viewed already: only src/a.py is asked of GitHub.
    assert answer.json()["changed"] == 1 and answer.json()["viewed"] == ["src/a.py", "src/b.py"]
    assert [m[1] for m in gh.mutations] == [{"id": "PR_kw1", "path": "src/a.py"}]
    answer = await call(
        routes,
        "POST",
        pr("/viewed"),
        {"head": HEAD, "paths": ["src/b.py", "docs/c.md"], "viewed": False},
    )
    assert answer.json()["viewed"] == ["src/a.py"]
    assert [m[1]["path"] for m in gh.mutations] == ["src/a.py", "src/b.py"]


async def test_viewed_refuses_a_moved_head_unknown_files_and_malformed_bodies(routes, gh):
    base = {"head": HEAD, "paths": ["src/a.py"], "viewed": True}
    assert_error(
        await call(routes, "POST", pr("/viewed"), {**base, "head": OTHER}), 409, "head_moved"
    )
    assert_error(
        await call(routes, "POST", pr("/viewed"), {**base, "paths": ["nope.py"]}), 404, "not_found"
    )
    for change, field in (
        ({"paths": []}, "paths"),
        ({"paths": [1]}, "paths"),
        ({"paths": ["a"] * 101}, "paths"),
        ({"viewed": "yes"}, "viewed"),
    ):
        assert_error(
            await call(routes, "POST", pr("/viewed"), {**base, **change}), 422, "invalid", field
        )
    assert gh.mutations == []
    routes.w.github.actions = False
    assert_error(await call(routes, "POST", pr("/viewed"), base), 503, "disabled")
    assert (await call(routes, "GET", pr("/viewed"))).status_code == 200


# --- The merge queue ------------------------------------------------------------------------


async def test_a_repository_without_a_queue_refuses_to_add_to_it(routes, gh):
    body = (await call(routes, "GET", pr("/merge-queue"))).json()
    assert body["available"] is False and body["in_queue"] is False and body["base"] == "main"
    answer = await call(routes, "POST", pr("/merge-queue"), {"head": HEAD, "enqueued": True})
    assert "no merge queue" in assert_error(answer, 409, "host_refused")["detail"]
    assert gh.mutations == []


async def test_a_pr_joins_and_leaves_the_merge_queue_at_the_head_shown(routes, gh):
    gh.queue["available"] = True
    answer = await call(routes, "POST", pr("/merge-queue"), {"head": HEAD, "enqueued": True})
    assert answer.status_code == 200, answer.text
    queue = answer.json()["merge_queue"]
    assert queue["in_queue"] is True and queue["position"] == 1 and queue["state"] == "QUEUED"
    assert answer.json()["pr"]["id"] == PR_ID
    assert gh.mutations == [("enqueue", {"id": "PR_kw1", "head": HEAD})]
    # Already queued: nothing more is asked of GitHub.
    await call(routes, "POST", pr("/merge-queue"), {"head": HEAD, "enqueued": True})
    assert len(gh.mutations) == 1
    answer = await call(routes, "POST", pr("/merge-queue"), {"head": HEAD, "enqueued": False})
    assert answer.json()["merge_queue"]["in_queue"] is False
    assert gh.mutations[1] == ("dequeue", {"id": "MQE_1"})


async def test_a_refused_enqueue_is_head_moved_only_when_the_head_moved(routes, gh):
    gh.queue["available"] = True
    gh.refuse_enqueue = "Head branch was modified"
    answer = await call(routes, "POST", pr("/merge-queue"), {"head": HEAD, "enqueued": True})
    assert "modified" in assert_error(answer, 409, "host_refused")["detail"]
    gh.push_on_refuse = True
    answer = await call(routes, "POST", pr("/merge-queue"), {"head": HEAD, "enqueued": True})
    assert_error(answer, 409, "head_moved")
    assert gh.mutations == []


async def test_the_merge_queue_refuses_what_cannot_be_done(routes, gh):
    gh.queue["available"] = True
    assert_error(
        await call(routes, "POST", pr("/merge-queue"), {"head": OTHER, "enqueued": True}),
        409,
        "head_moved",
    )
    assert_error(
        await call(routes, "POST", pr("/merge-queue"), {"head": HEAD}), 422, "invalid", "enqueued"
    )
    routes.w.host.pulls[("acme", "widgets", 412)].update(draft=True)
    answer = await call(routes, "POST", pr("/merge-queue"), {"head": HEAD, "enqueued": True})
    assert "draft" in assert_error(answer, 409, "host_refused")["detail"]
    routes.w.host.pulls[("acme", "widgets", 412)].update(draft=False, state="closed")
    assert_error(
        await call(routes, "POST", pr("/merge-queue"), {"head": HEAD, "enqueued": True}),
        409,
        "host_refused",
    )
    assert gh.mutations == []


# --- Stacked PRs ----------------------------------------------------------------------------


def numbers(body):
    return [(m["number"], m["depth"]) for m in body["stack"]]


async def test_a_pr_alone_is_a_stack_of_one(routes, gh):
    body = (await call(routes, "GET", pr("/stack"))).json()
    assert numbers(body) == [(412, 0)] and body["stack"][0]["current"] is True
    assert body["forks"] is False and body["cycle"] is False and body["base_gone"] is False
    assert body["stack"][0]["id"] == PR_ID


async def test_the_stack_shows_the_prs_below_and_above_each(routes, gh):
    routes.w.host.pulls[("acme", "widgets", 412)]["base"]["ref"] = "feat/one"
    gh.pulls = [
        pull(411, "feat/one", "main"),
        pull(413, "feat/three", "fix/deps/bump-foo"),
        pull(414, "feat/four", "feat/three"),
    ]
    body = (await call(routes, "GET", pr("/stack"))).json()
    assert numbers(body) == [(411, 0), (412, 1), (413, 2), (414, 3)]
    assert [m["parent"] for m in body["stack"]] == [None, 411, 412, 413]
    assert [m["current"] for m in body["stack"]] == [False, True, False, False]
    assert body["stack"][0]["id"] is None


async def test_a_fork_lists_every_pr_on_the_same_base(routes, gh):
    gh.pulls = [pull(413, "feat/a", "fix/deps/bump-foo"), pull(414, "feat/b", "fix/deps/bump-foo")]
    body = (await call(routes, "GET", pr("/stack"))).json()
    assert numbers(body) == [(412, 0), (413, 1), (414, 1)] and body["forks"] is True


async def test_a_merged_base_is_said_and_the_walk_stops_there(routes, gh):
    routes.w.host.pulls[("acme", "widgets", 412)]["base"]["ref"] = "feat/one"
    gh.pulls = [pull(411, "feat/one", "feat/zero", merged=True), pull(410, "feat/zero", "main")]
    body = (await call(routes, "GET", pr("/stack"))).json()
    assert numbers(body) == [(411, 0), (412, 1)]
    assert body["stack"][0]["state"] == "merged" and body["base_gone"] is True


async def test_an_open_pr_wins_over_an_older_merged_one_on_the_same_branch(routes, gh):
    routes.w.host.pulls[("acme", "widgets", 412)]["base"]["ref"] = "feat/one"
    gh.pulls = [pull(300, "feat/one", "main", merged=True), pull(411, "feat/one", "main")]
    assert numbers((await call(routes, "GET", pr("/stack"))).json()) == [(411, 0), (412, 1)]


async def test_a_loop_of_branches_stops_the_walk_and_is_said(routes, gh):
    routes.w.host.pulls[("acme", "widgets", 412)]["base"]["ref"] = "feat/loop"
    gh.pulls = [pull(410, "feat/loop", "fix/deps/bump-foo")]
    body = (await call(routes, "GET", pr("/stack"))).json()
    assert body["cycle"] is True
    assert sorted(n for n, _ in numbers(body)) == [410, 412]


async def test_the_walk_up_stops_at_the_default_branch(routes, gh):
    routes.w.host.pulls[("acme", "widgets", 412)]["base"]["repo"] = {"default_branch": "main"}
    gh.pulls = [pull(300, "main", "production", merged=True)]
    body = (await call(routes, "GET", pr("/stack"))).json()
    assert numbers(body) == [(412, 0)] and body["base_gone"] is False
    assert gh.listed == [q for q in gh.listed if "head=" not in q]


async def test_a_long_lived_branch_is_no_stack_base(routes, gh):
    routes.w.host.pulls[("acme", "widgets", 412)]["base"]["ref"] = "develop"
    gh.pulls = [
        pull(300, "develop", "main", merged=True),
        pull(301, "develop", "main", merged=True),
    ]
    body = (await call(routes, "GET", pr("/stack"))).json()
    assert numbers(body) == [(412, 0)] and body["base_gone"] is False
    # An open PR from that branch is still the base.
    gh.pulls.append(pull(302, "develop", "main"))
    assert numbers((await call(routes, "GET", pr("/stack"))).json()) == [(302, 0), (412, 1)]


async def test_a_pr_from_a_fork_is_not_the_base_s_pr(routes, gh):
    routes.w.host.pulls[("acme", "widgets", 412)]["base"]["ref"] = "feat/one"
    gh.pulls = [pull(411, "feat/one", "main", repo="mallory/widgets")]
    assert numbers((await call(routes, "GET", pr("/stack"))).json()) == [(412, 0)]


async def test_a_very_long_stack_is_cut_and_says_so(routes, gh):
    gh.pulls = [
        pull(500 + i, f"b{i}", "fix/deps/bump-foo" if i == 0 else f"b{i - 1}") for i in range(12)
    ]
    body = (await call(routes, "GET", pr("/stack"))).json()
    assert body["truncated"] is True and len(body["stack"]) <= hub_pr_stacks.MEMBERS
    assert len(gh.listed) <= hub_pr_stacks.LISTINGS


async def test_a_pr_is_opened_on_top_of_another(routes, gh):
    answer = await call(
        routes,
        "POST",
        pr("/stack"),
        {
            "head": HEAD,
            "branch": "feat/next",
            "title": "feat: next step",
            "description": "Builds on it.",
        },
    )
    assert answer.status_code == 201, answer.text
    assert (
        answer.json()["pull"]["number"] == 500
        and answer.json()["pull"]["base"] == "fix/deps/bump-foo"
    )
    assert gh.creations == [
        {
            "title": "feat: next step",
            "head": "feat/next",
            "base": "fix/deps/bump-foo",
            "body": "Builds on it.",
            "draft": False,
        }
    ]


async def test_a_pr_is_not_stacked_where_it_would_loop_or_cannot_be(routes, gh):
    body = {"head": HEAD, "branch": "feat/next", "title": "t"}
    for branch in ("fix/deps/bump-foo", "main"):
        answer = await call(routes, "POST", pr("/stack"), {**body, "branch": branch})
        assert "loop" in assert_error(answer, 409, "host_refused")["detail"]
    for branch in ("", "../x", "-x", "a b", "x.lock", "a//b", 4):
        assert_error(
            await call(routes, "POST", pr("/stack"), {**body, "branch": branch}),
            422,
            "invalid",
            "branch",
        )
    assert_error(
        await call(routes, "POST", pr("/stack"), {**body, "title": ""}), 422, "invalid", "title"
    )
    assert_error(
        await call(routes, "POST", pr("/stack"), {**body, "head": OTHER}), 409, "head_moved"
    )
    pulls = routes.w.host.pulls
    pulls[("acme", "widgets", 412)]["head"]["repo"] = {"full_name": "mallory/widgets"}
    assert_error(await call(routes, "POST", pr("/stack"), body), 409, "host_refused")
    pulls[("acme", "widgets", 412)]["head"]["repo"] = {"full_name": REPO}
    pulls[("acme", "widgets", 412)].update(state="closed")
    assert_error(await call(routes, "POST", pr("/stack"), body), 409, "host_refused")
    assert gh.creations == []


async def test_github_refusing_a_stacked_pr_is_said_in_its_words(routes, gh):
    routes.w.host.refuse["repos/acme/widgets/pulls"] = (422, "No commits between the branches")
    answer = await call(
        routes, "POST", pr("/stack"), {"head": HEAD, "branch": "feat/next", "title": "t"}
    )
    assert "No commits" in assert_error(answer, 409, "host_refused")["detail"]


# --- Threads resolved after a push ----------------------------------------------------------


async def opt_in(routes, comments, head=HEAD, enabled=True):
    return await call(
        routes,
        "POST",
        pr("/threads/resolve-after-push"),
        {"head": head, "comments": comments, "enabled": enabled},
    )


async def test_threads_are_listed_with_the_ones_set_to_resolve(routes, gh):
    await opt_in(routes, ["review/7"])
    body = (await call(routes, "GET", pr("/threads"))).json()
    assert body["head"] == HEAD
    assert body["threads"] == [
        {"comment": "review/7", "resolved": False, "after_push": True},
        {"comment": "review/20", "resolved": False, "after_push": False},
        {"comment": "review/30", "resolved": True, "after_push": False},
    ]


async def test_only_the_threads_opted_in_are_resolved_once_and_after_a_new_head(routes, gh):
    answer = await opt_in(routes, ["review/7"])
    assert answer.status_code == 200, answer.text
    assert answer.json()["pending"][0]["comment"] == "review/7"
    github = routes.w.github
    # No push yet: nothing is resolved.
    assert await hub_pr_threads.sweep(github, routes.store) == 0
    routes.w.host.pulls[("acme", "widgets", 412)]["head"]["sha"] = NEW_HEAD
    assert await hub_pr_threads.sweep(github, routes.store) == 1
    assert gh.mutations == [("resolve", {"id": "PRRT_1"})]
    assert {t["id"]: t["isResolved"] for t in gh.threads} == {
        "PRRT_1": True,
        "PRRT_2": False,
        "PRRT_3": True,
    }
    # Once: the thread is reopened by a reviewer and a second push lands: it stays open.
    gh.threads[0]["isResolved"] = False
    routes.w.host.pulls[("acme", "widgets", 412)]["head"]["sha"] = "f" * 40
    assert await hub_pr_threads.sweep(github, routes.store) == 0
    assert len(gh.mutations) == 1 and routes.store.choices() == []


async def test_the_choice_survives_a_restart(routes, gh):
    await opt_in(routes, ["review/20"])
    reopened = ThreadResolves(routes.tmp / "hub" / "pr-thread-resolves.json")
    assert [c["thread"] for c in reopened.choices()] == ["PRRT_2"]
    routes.w.host.pulls[("acme", "widgets", 412)]["head"]["sha"] = NEW_HEAD
    assert await hub_pr_threads.sweep(routes.w.github, reopened) == 1
    assert gh.mutations == [("resolve", {"id": "PRRT_2"})]


async def test_a_thread_answered_since_is_left_open(routes, gh):
    await opt_in(routes, ["review/20"])
    gh.threads[1]["comments"]["nodes"].append({"databaseId": 21, "author": {"login": "bob"}})
    gh.threads[1]["comments"]["totalCount"] = 2
    routes.w.host.pulls[("acme", "widgets", 412)]["head"]["sha"] = NEW_HEAD
    assert await hub_pr_threads.sweep(routes.w.github, routes.store) == 0
    assert gh.mutations == [] and routes.store.choices() == []


async def test_a_reply_by_the_token_s_own_user_does_not_hold_the_resolve_back(routes, gh):
    routes.w.host.login = "ana"
    await routes.w.github.host.me()
    await opt_in(routes, ["review/20"])
    gh.threads[1]["comments"]["nodes"].append({"databaseId": 21, "author": {"login": "ana"}})
    gh.threads[1]["comments"]["totalCount"] = 2
    routes.w.host.pulls[("acme", "widgets", 412)]["head"]["sha"] = NEW_HEAD
    assert await hub_pr_threads.sweep(routes.w.github, routes.store) == 1


async def test_choices_wait_while_the_actions_are_off_and_github_down_loses_none(routes, gh):
    await opt_in(routes, ["review/7"])
    routes.w.host.pulls[("acme", "widgets", 412)]["head"]["sha"] = NEW_HEAD
    routes.w.github.actions = False
    assert await hub_pr_threads.sweep(routes.w.github, routes.store) == 0
    routes.w.github.actions = True
    routes.w.host.down = True
    assert await hub_pr_threads.sweep(routes.w.github, routes.store) == 0
    assert len(routes.store.choices()) == 1
    routes.w.host.down = False
    gh.refuse_resolve = "Resource not accessible by integration"
    for _ in range(hub_pr_threads.ATTEMPTS):
        assert await hub_pr_threads.sweep(routes.w.github, routes.store) == 0
    assert routes.store.choices() == [] and gh.mutations == []


async def test_a_choice_is_taken_back_and_refused_for_what_is_not_a_thread(routes, gh):
    await opt_in(routes, ["review/7", "review/20"])
    answer = await opt_in(routes, ["review/7"], enabled=False)
    assert [p["comment"] for p in answer.json()["pending"]] == ["review/20"]
    assert_error(await opt_in(routes, ["review/99"]), 404, "not_found")
    assert_error(await opt_in(routes, ["issue/1"]), 422, "invalid", "comments")
    assert_error(await opt_in(routes, [], head=HEAD), 422, "invalid", "comments")
    assert_error(await opt_in(routes, ["review/7"], head=OTHER), 409, "head_moved")
    # A thread already resolved on GitHub is not followed.
    answer = await opt_in(routes, ["review/30"])
    assert [p["comment"] for p in answer.json()["pending"]] == ["review/20"]
    routes.w.host.pulls[("acme", "widgets", 412)].update(state="closed")
    assert_error(await opt_in(routes, ["review/7"]), 409, "host_refused")


def test_the_features_come_with_the_dev_activity_and_the_main_app_mounts_the_routes():
    from lineup_agent.main import app

    dev = next(f for f in hub_features.FEATURES if f.name == "dev")
    for name in ("dev_pr_viewed", "dev_merge_queue", "dev_pr_stacks", "dev_thread_resolve"):
        assert name in dev.names
    base = "/hub/v1/dev/prs/x"
    for method, path in (
        ("GET", "/viewed"),
        ("POST", "/viewed"),
        ("GET", "/merge-queue"),
        ("POST", "/merge-queue"),
        ("GET", "/stack"),
        ("POST", "/stack"),
        ("GET", "/threads"),
        ("POST", "/threads/resolve-after-push"),
    ):
        scope = {"type": "http", "method": method, "path": base + path}
        assert any(r.matches(scope)[0].name == "FULL" for r in app.routes), path
