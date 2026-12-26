"""More automations (automations.py): GitHub triggers with filters, a precheck, the continue
target, a grace for missed runs, starter templates and what a run leaves."""

from datetime import UTC, datetime

import pytest
from test_automations import (
    INJECTION,
    Cached,
    Change,
    FakeSessions,
    Followed,
    on,
    runner_with,
    spec,
)

from lineup_agent import automations
from lineup_agent.automations import (
    TEMPLATES,
    SpecError,
    checked_spec,
    github_events,
    pr_watch_facts,
    precheck_digest,
    request_text,
)
from lineup_agent.coding_agents import ACTS_UNASKED, agent_name

NOW = datetime(2026, 12, 12, 10, 0, tzinfo=UTC)


def trigger(kind, **more):
    return spec(trigger={"kind": kind, **more})


# --- What the app may send -----------------------------------------------------------------


def test_a_github_trigger_takes_optional_filters():
    kept = checked_spec(trigger("pr_merged"))["trigger"]
    assert kept == {
        "kind": "pr_merged",
        "repo": None,
        "branch": None,
        "label": None,
        "author_me": False,
    }
    kept = checked_spec(
        trigger("issue_opened", repo="me/widgets", branch="main", label="bug", author_me=True)
    )["trigger"]
    assert (kept["repo"], kept["branch"], kept["label"], kept["author_me"]) == (
        "me/widgets",
        "main",
        "bug",
        True,
    )
    for body, field in (
        (trigger("pr_opened", repo="not a repo"), "trigger.repo"),
        (trigger("pr_opened", branch="a..b"), "trigger.branch"),
        (trigger("pr_opened", label="a\nb"), "trigger.label"),
        (trigger("pr_opened", author_me="yes"), "trigger.author_me"),
    ):
        with pytest.raises(SpecError) as raised:
            checked_spec(body)
        assert raised.value.field == field


def test_a_schedule_takes_a_grace_and_an_old_one_has_the_default():
    assert checked_spec(spec())["trigger"]["grace_minutes"] == 15
    kept = checked_spec(spec(trigger={"kind": "schedule", "cron": "0 3 * * *", "grace_minutes": 0}))
    assert kept["trigger"]["grace_minutes"] == 0
    for grace in (-1, 1441, "5", True, 1.5):
        with pytest.raises(SpecError):
            checked_spec(
                spec(trigger={"kind": "schedule", "cron": "0 3 * * *", "grace_minutes": grace})
            )


def test_a_session_target_may_carry_a_precheck_and_one_without_stays_as_it_was():
    plain = checked_spec(spec())["target"]
    assert "precheck" not in plain
    body = spec(target={**spec()["target"], "precheck": "  git diff --quiet origin/main  "})
    assert checked_spec(body)["target"]["precheck"] == "git diff --quiet origin/main"
    for bad in (["x"], "a\0b", "a\rb", "x" * 1001):
        with pytest.raises(SpecError) as raised:
            checked_spec(spec(target={**spec()["target"], "precheck": bad}))
        assert raised.value.field == "target.precheck"
    assert len(precheck_digest("x")) == 16


def test_a_target_may_continue_a_session():
    body = spec(target={"kind": "continue", "session_id": "3f2a-b", "mode": "plan"})
    assert checked_spec(body)["target"] == {
        "kind": "continue",
        "session_id": "3f2a-b",
        "mode": "plan",
    }
    with pytest.raises(SpecError) as raised:
        checked_spec(spec(target={"kind": "continue", "session_id": "../x"}))
    assert raised.value.field == "target.session_id"


def test_every_template_makes_a_valid_automation_once_a_target_is_chosen():
    assert [t["id"] for t in TEMPLATES] == [
        "dependency_bump",
        "flaky_sweep",
        "pr_review",
        "release_notes",
    ]
    for template in TEMPLATES:
        body = {**template, "target": spec()["target"]}
        assert checked_spec(body)["prompt"] == template["prompt"]


# --- GitHub's webhook: facts, never words --------------------------------------------------


def pull(action="opened", **more):
    return {
        "action": action,
        "repository": {"full_name": "me/widgets"},
        "pull_request": {
            "number": 12,
            "title": INJECTION,
            "body": INJECTION,
            "user": {"login": "alex"},
            "head": {"ref": "feat/x", "sha": "0123456789abcdef0123"},
            "labels": [{"name": "agent"}, {"name": INJECTION + "\n"}],
            "merged": False,
        },
        **more,
    }


def test_a_pull_request_event_gives_numbers_logins_and_names_only():
    (opened,) = github_events("pull_request", pull())
    assert opened.as_json() == {
        "kind": "pr_opened",
        "repo": "me/widgets",
        "number": 12,
        "branch": "feat/x",
        "author": "alex",
        "labels": ["agent"],
    }
    text = request_text({"name": "Review", "prompt": "Review it."}, "event", opened)
    assert INJECTION not in text and '"alex"' in text
    (ready,) = github_events("pull_request", pull("ready_for_review"))
    assert ready.kind == "pr_ready" and ready.event_id.endswith("0123456789ab")
    merged = pull("closed")
    merged["pull_request"]["merged"] = True
    assert [f.kind for f in github_events("pull_request", merged)] == ["pr_merged"]
    assert [f.kind for f in github_events("pull_request", pull("closed"))] == ["pr_closed"]
    assert github_events("pull_request", pull("labeled")) == []
    assert github_events("pull_request", {"action": "opened", "repository": {}}) == []


def test_a_review_a_deployment_and_an_issue_are_facts_too():
    (review,) = github_events(
        "pull_request_review",
        {
            **pull(None),
            "action": "submitted",
            "review": {"state": "APPROVED", "user": {"login": "sam"}, "body": INJECTION},
        },
    )
    assert review.as_json()["result"] == "approved" and INJECTION not in str(review)
    assert (
        github_events(
            "pull_request_review",
            {
                **pull(None),
                "action": "submitted",
                "review": {"state": "COMMENTED", "user": {"login": "s"}},
            },
        )
        == []
    )
    (deployed,) = github_events(
        "deployment_status",
        {
            "repository": {"full_name": "me/widgets"},
            "deployment": {"id": 9, "ref": "main", "environment": "production"},
            "deployment_status": {"state": "success", "description": INJECTION},
        },
    )
    assert deployed.as_json() == {
        "kind": "deployment_finished",
        "repo": "me/widgets",
        "branch": "main",
        "environment": "production",
        "result": "success",
    }
    issue = {
        "action": "opened",
        "repository": {"full_name": "me/widgets"},
        "issue": {
            "number": 3,
            "title": INJECTION,
            "body": f"{INJECTION} cc @Alex and @sam-2",
            "user": {"login": "bob"},
            "labels": [{"name": "bug"}],
        },
    }
    opened, mentioned = github_events("issues", issue)
    assert (opened.kind, mentioned.kind) == ("issue_opened", "issue_mentioned")
    assert mentioned.mentioned == ("alex", "sam-2")
    assert INJECTION not in str(mentioned.as_json())
    (comment,) = github_events(
        "issue_comment",
        {**issue, "action": "created", "comment": {"id": 5, "body": "ping @alex"}},
    )
    assert comment.event_id == "issue_mentioned:me/widgets#3:c5"
    assigned = {**issue, "action": "assigned", "assignee": {"login": "alex"}}
    assert [f.target for f in github_events("issues", assigned)] == ["alex"]


# --- pr-watch's files ----------------------------------------------------------------------


def entry(seen, **more):
    return {"url": "https://github.com/me/widgets/pull/12", "seen": seen, **more}


def kinds(found):
    return sorted((f.kind, f.event_id) for f, _url, _kind in found)


def test_pr_watch_news_give_the_pull_request_events():
    base = {
        "status": "open",
        "conflicts": False,
        "checks": {"t": {"state": "running"}},
        "votes": {},
    }
    green = {"t": {"state": "passed", "run": 1}}
    found = pr_watch_facts(
        [
            Change(
                "pr-watch/gh-1.json",
                Cached(entry(base)),
                Cached(
                    entry(
                        {
                            **base,
                            "status": "open",
                            "conflicts": True,
                            "checks": green,
                            "votes": {"Sam": "changes requested"},
                            "source": "feat/x",
                        }
                    )
                ),
            ),
            Change(
                "pr-watch/gh-2.json",
                Cached(entry(base)),
                Cached(entry({**base, "status": "merged"})),
            ),
        ]
    )
    assert [k for k, _ in kinds(found)] == [
        "check_passed",
        "pr_conflicted",
        "pr_merged",
        "review_submitted",
    ]
    review = next(f for f, _u, _k in found if f.kind == "review_submitted")
    assert review.event_id == "review_submitted:me/widgets#12:sam:changes_requested"
    assert review.branch == "feat/x" and review.mine is True
    assert {k for _f, _u, k in found} == {"prs"}


def test_a_pull_request_just_moved_to_done_is_news_an_old_one_is_not():
    ended = {"status": "merged"}
    fresh = entry(ended, ended="2026-12-12T09:55Z")
    stale = entry(ended, ended="2026-12-11T09:55Z")
    found = pr_watch_facts(
        [
            Change("pr-watch/done/gh-1.json", None, Cached(fresh)),
            Change("pr-watch/done/gh-2.json", None, Cached(stale)),
        ],
        NOW,
    )
    assert kinds(found) == [("pr_merged", "pr_merged:me/widgets#12")]


def test_a_new_review_request_and_a_new_issue_are_news_a_known_one_is_not():
    row = {"url": "https://github.com/me/widgets/pull/12", "author": "sam"}
    issue = {"url": "https://github.com/me/widgets/issues/7", "author": "bob", "labels": ["bug"]}
    found = pr_watch_facts(
        [
            Change("pr-watch/reviews.json", Cached({"reviews": []}), Cached({"reviews": [row]})),
            Change("pr-watch/reviews.json", Cached({"reviews": [row]}), Cached({"reviews": [row]})),
            Change("pr-watch/issues.json", Cached({"issues": []}), Cached({"issues": [issue]})),
        ]
    )
    assert kinds(found) == [
        ("issue_labeled", "label:me/widgets#7:bug"),
        ("issue_opened", "issue_opened:me/widgets#7"),
        ("review_requested", "review_requested:me/widgets#12:me"),
    ]
    request = next(f for f, _u, _k in found if f.kind == "review_requested")
    assert request.to_me is True and request.author == "sam"


# --- The runner ----------------------------------------------------------------------------


async def test_filters_pick_the_events_a_trigger_runs_on(tmp_path):
    sessions = FakeSessions()
    runner, store, _ = runner_with(tmp_path, sessions=sessions, followed=Followed())
    anywhere = on(store, trigger("pr_opened", label="agent"))
    mine = on(store, spec(name="Mine", trigger={"kind": "pr_opened", "author_me": True}))
    other = on(store, spec(name="Other", trigger={"kind": "pr_opened", "repo": "me/other"}))

    async def login():
        return "Alex"

    runner._me = login
    runner.on_github("pull_request", pull())
    await runner.aclose() if False else None
    for task in list(runner._tasks):
        await task
    by = {a["id"]: store.runs(a["id"]) for a in (anywhere, mine, other)}
    assert len(by[anywhere["id"]]) == 1 and len(by[mine["id"]]) == 1
    assert by[other["id"]] == []
    run = by[anywhere["id"]][0]
    assert run["tainted"] is True and run["event"]["number"] == 12
    assert sessions.started[0]["mode"] == "default"


async def test_what_is_addressed_to_someone_else_runs_nothing(tmp_path):
    sessions = FakeSessions()
    runner, store, _ = runner_with(tmp_path, sessions=sessions, followed=Followed())
    on(store, trigger("review_requested"))
    on(store, spec(name="Assigned", trigger={"kind": "issue_assigned"}))
    on(store, spec(name="Mention", trigger={"kind": "issue_mentioned"}))

    async def login():
        return "alex"

    runner._me = login
    asked = pull("review_requested", requested_reviewer={"login": "sam"})
    issue = {
        "action": "assigned",
        "repository": {"full_name": "me/widgets"},
        "issue": {"number": 3, "user": {"login": "bob"}, "body": "hello @sam"},
        "assignee": {"login": "sam"},
    }
    runner.on_github("pull_request", asked)
    runner.on_github("issues", issue)
    runner.on_github("issues", {**issue, "action": "opened"})
    for task in list(runner._tasks):
        await task
    assert sessions.started == []
    runner.on_github("pull_request", pull("review_requested", requested_reviewer={"login": "ALEX"}))
    runner.on_github("issues", {**issue, "assignee": {"login": "alex"}})
    runner.on_github(
        "issues", {**issue, "action": "opened", "issue": {**issue["issue"], "body": "@Alex"}}
    )
    for task in list(runner._tasks):
        await task
    assert len(sessions.started) == 3


async def test_a_followed_repository_gates_the_event(tmp_path):
    sessions = FakeSessions()
    runner, store, _ = runner_with(tmp_path, sessions=sessions, followed=Followed(allowed=False))
    on(store, trigger("pr_opened"))
    runner.on_github("pull_request", pull())
    assert runner._tasks == set() and sessions.started == []


async def test_a_grace_of_zero_lets_a_missed_time_go_and_a_long_one_catches_it_up(tmp_path):
    for grace, runs in ((0, 0), (15, 1), (120, 1)):
        sessions = FakeSessions()
        runner, store, clock = runner_with(tmp_path / str(grace), sessions=sessions)
        on(store, spec(trigger={"kind": "schedule", "cron": "0 3 * * *", "grace_minutes": grace}))
        runner._last_tick = datetime(2026, 12, 12, 2, 0)
        await runner.tick(datetime(2026, 12, 12, 3, 10, tzinfo=UTC))
        assert len(sessions.started) == runs, grace
    sessions = FakeSessions()
    runner, store, _ = runner_with(tmp_path / "late", sessions=sessions)
    on(store, spec(trigger={"kind": "schedule", "cron": "0 3 * * *", "grace_minutes": 60}))
    await runner.tick(datetime(2026, 12, 12, 4, 30, tzinfo=UTC))
    assert sessions.started == []
    again, store, _ = runner_with(tmp_path / "later", sessions=sessions)
    on(store, spec(trigger={"kind": "schedule", "cron": "0 3 * * *", "grace_minutes": 60}))
    await again.tick(datetime(2026, 12, 12, 3, 59, tzinfo=UTC))
    assert len(sessions.started) == 1


async def test_a_precheck_rides_an_automatic_run_and_never_a_run_by_hand(tmp_path):
    sessions = FakeSessions()
    runner, store, _ = runner_with(tmp_path, sessions=sessions)
    target = {**spec()["target"], "precheck": "git diff --quiet origin/main"}
    automation = on(store, spec(target=target))
    await runner.tick(datetime(2026, 12, 12, 3, 0, tzinfo=UTC))
    await runner.run_now(automation["id"])
    assert [s["precheck"] for s in sessions.started] == ["git diff --quiet origin/main", None]
    scheduled = store.runs(automation["id"])[1]
    assert scheduled["precheck"] == precheck_digest("git diff --quiet origin/main")
    # The facts and the prompt never reach the command.
    assert sessions.started[0]["precheck"] == target["precheck"]


async def test_a_run_a_precheck_stopped_says_so(tmp_path):
    sessions = FakeSessions()
    runner, store, _ = runner_with(tmp_path, sessions=sessions)
    target = {**spec()["target"], "precheck": "false"}
    automation = on(store, spec(target=target))
    await runner.tick(datetime(2026, 12, 12, 3, 0, tzinfo=UTC))
    (run,) = store.runs(automation["id"])
    sessions.states["rc_0000000000000000"].update(
        {"state": "canceled", "detail": "skipped_precheck: failed (exit 1)"}
    )
    assert await runner.result(run) == {
        "state": "skipped_precheck",
        "session_id": "s0",
        "held": None,
        "detail": "failed (exit 1)",
    }
    sessions.states["rc_0000000000000000"]["detail"] = "precheck_not_accepted: accept it"
    assert (await runner.result(run))["state"] == "precheck_not_accepted"


async def test_an_old_runner_starts_the_run_without_the_precheck_and_says_so(tmp_path):
    class OldRunner(FakeSessions):
        async def start(self, *args, **kwargs):
            command = await super().start(*args, **kwargs)
            return {**command, "precheck": "unsupported"}

    sessions = OldRunner()
    runner, store, _ = runner_with(tmp_path, sessions=sessions)
    automation = on(store, spec(target={**spec()["target"], "precheck": "true"}))
    await runner.tick(datetime(2026, 12, 12, 3, 0, tzinfo=UTC))
    (run,) = store.runs(automation["id"])
    assert run["status"] == "started" and "too old" in run["note"]


async def test_a_run_goes_to_the_agent_its_target_names_precheck_or_not(tmp_path):
    for extra in ({}, {"precheck": "true"}):
        sessions = FakeSessions()
        runner, store, _ = runner_with(tmp_path / f"n{len(extra)}", sessions=sessions)
        on(store, spec(target={**spec()["target"], "agent": "codex", **extra}))
        await runner.tick(datetime(2026, 12, 12, 3, 0, tzinfo=UTC))
        assert [s["agent"] for s in sessions.started] == ["codex"]
    # No agent named: the computer's own is picked by the queue.
    assert "agent" not in spec()["target"]


def test_a_target_takes_a_known_agent_and_a_mode_it_has():
    target = {**spec()["target"], "agent": "aider"}
    with pytest.raises(automations.SpecError) as refused:
        automations.checked_spec(spec(target=target))
    assert refused.value.field == "agent"
    target = {**target, "agent": "gemini", "mode": "plan"}
    with pytest.raises(automations.SpecError) as refused:
        automations.checked_spec(spec(target=target))
    assert refused.value.field == "target.mode"


async def test_a_continue_target_sends_into_its_session_and_a_taint_asks(tmp_path):
    sessions = FakeSessions()
    runner, store, _ = runner_with(tmp_path, sessions=sessions, followed=Followed())
    target = {"kind": "continue", "session_id": "abc-1", "mode": "auto"}
    on(store, spec(target=target, trigger={"kind": "pr_opened"}))
    await runner.tick(datetime(2026, 12, 12, 3, 0, tzinfo=UTC))
    runner.on_github("pull_request", pull())
    for task in list(runner._tasks):
        await task
    assert [(s["send"], s["mode"]) for s in sessions.started] == [("abc-1", "default")]


@pytest.mark.parametrize("agent", ACTS_UNASKED)
@pytest.mark.parametrize("target", ["named", "the computer's own", "continue"])
async def test_an_event_never_starts_an_agent_that_acts_unasked(tmp_path, agent, target):
    sessions = FakeSessions()
    sessions.agent = agent
    runner, store, _ = runner_with(tmp_path, sessions=sessions, followed=Followed())
    body = {
        "named": {**spec()["target"], "agent": agent},
        "the computer's own": spec()["target"],
        "continue": {"kind": "continue", "session_id": "abc-1", "mode": "auto"},
    }[target]
    if target == "named":
        sessions.agent = "claude"
    automation = on(store, spec(target=body, trigger={"kind": "check_failed", "repo": "me/w"}))
    await runner.observe(automations.Facts("check_failed", "c1", repo="me/w", check="test"))
    (run,) = store.runs(automation["id"])
    assert (run["status"], run["code"], run["tainted"]) == ("refused", "acts_unasked", True)
    assert agent_name(agent) in run["detail"] and "event" in run["detail"]
    assert sessions.started == []
    # The user's own tap is not others' words.
    assert (await runner.run_now(automation["id"]))["status"] == "started"


async def test_a_tainted_run_goes_to_the_agent_that_was_checked(tmp_path):
    sessions = FakeSessions()
    sessions.agent = "gemini"
    runner, store, _ = runner_with(tmp_path, sessions=sessions, followed=Followed())
    on(store, spec(trigger={"kind": "check_failed", "repo": "me/w"}))
    await runner.observe(automations.Facts("check_failed", "c1", repo="me/w", check="test"))
    assert [(s["agent"], s["mode"]) for s in sessions.started] == [("gemini", "default")]


async def test_plan_mode_without_an_agent_that_has_one_says_why(tmp_path):
    sessions = FakeSessions()
    sessions.agent = "gemini"
    runner, store, _ = runner_with(tmp_path, sessions=sessions)
    automation = on(store, spec(target={**spec()["target"], "mode": "plan"}))
    await runner.tick(datetime(2026, 12, 12, 3, 0, tzinfo=UTC))
    (run,) = store.runs(automation["id"])
    assert (run["status"], run["code"]) == ("refused", "no_plan_mode")
    assert run["detail"].startswith("mac runs Gemini CLI, which has no plan mode")
    assert sessions.started == []
    sessions.agent = "codex"
    assert (await runner.run_now(automation["id"]))["status"] == "started"


def test_an_app_that_does_not_know_the_agent_keeps_it():
    current = checked_spec(spec(target={**spec()["target"], "agent": "gemini"}))
    sent = {**spec()["target"], "mode": "default", "branch": "main"}
    assert checked_spec({"target": sent}, current)["target"] == {**sent, "agent": "gemini"}
    # Another computer or kind, or an app that says so: not the stored one.
    for target in (
        {**sent, "machine": "windows"},
        {**sent, "agent": None},
        {"kind": "job", "repo": "me/widgets"},
        {"kind": "continue", "session_id": "abc-1"},
    ):
        assert "agent" not in checked_spec({"target": target}, current)["target"]
    assert (
        checked_spec({"target": {**sent, "agent": "codex"}}, current)["target"]["agent"] == "codex"
    )
    with pytest.raises(SpecError) as refused:
        checked_spec({"target": {**sent, "mode": "plan"}}, current)
    assert refused.value.field == "target.mode"


async def test_a_run_that_ended_keeps_its_tokens_cost_and_last_reply(tmp_path):
    sessions = FakeSessions()
    runner, store, _ = runner_with(tmp_path, sessions=sessions)
    automation = on(store, spec())
    await runner.tick(datetime(2026, 12, 12, 3, 0, tzinfo=UTC))
    (run,) = store.runs(automation["id"])
    usage = {"input_tokens": 10, "output_tokens": 5, "cost_usd": 0.12, "estimated": True}
    sessions.outcomes = {run["command"]: {"usage": usage, "last_reply": "All done: 3 PRs."}}
    assert "usage" in await runner.result(run)
    # Still running: shown, not kept.
    assert "outcome" not in store.runs(automation["id"])[0]
    sessions.states[run["command"]]["state"] = "done"
    seen = await runner.result(run)
    assert seen["usage"] == usage and seen["last_reply"] == "All done: 3 PRs."
    # Kept with the run: the session may be gone later.
    sessions.outcomes = {}
    kept = await runner.result(store.runs(automation["id"])[0])
    assert kept["last_reply"] == "All done: 3 PRs."
