from __future__ import annotations

import asyncio
import importlib.util
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace
from typing import Any

import pytest

from lineup_agent.conversations import Conversation
from lineup_agent.jobs import (
    DENIED,
    DONE,
    FAILED,
    GONE,
    IDLE,
    MAX_NUDGES,
    QUESTION,
    REPLY,
    REPORT,
    REPORT_RUBRIC,
    RUNNING,
    SILENT,
    STOPPED,
    UNFINISHED,
    Event,
    Job,
    JobRunner,
    JobStore,
    SessionGone,
    asks_user,
)
from lineup_agent.jobs_managed import ManagedAgentsBackend
from lineup_agent.tools import ToolContext, ToolError, ToolRegistry, build_job_tools
from lineup_agent.tools.base import MAX_TASK_JOBS, JobGrant
from lineup_agent.tools.github import PullState

ROOT = Path(__file__).resolve().parents[1]


class FakeBackend:
    """Sessions whose events the test feeds: the first ones at once, the rest when pushed.
    A new follow replays everything seen so far, like a real backend's history."""

    def __init__(self) -> None:
        self.started: list[dict[str, Any]] = []
        self.sent: list[tuple[str, str]] = []
        self.interrupted: list[str] = []
        self.cleaned: list[str] = []
        self.history: dict[str, list[Event]] = {}
        self.pushed: dict[str, asyncio.Queue] = {}

    def feed(self, session: str, *events: Event) -> None:
        self.history.setdefault(session, []).extend(events)

    async def start(self, job_id, title, brief, rubric, repo, branch, model) -> str:
        self.started.append(
            {
                "id": job_id,
                "title": title,
                "brief": brief,
                "rubric": rubric,
                "repo": repo,
                "model": model,
            }
        )
        return f"s-{job_id}"

    async def send(self, session: str, text: str) -> None:
        self.sent.append((session, text))

    async def interrupt(self, session: str) -> None:
        self.interrupted.append(session)

    async def cleanup(self, session: str) -> None:
        self.cleaned.append(session)

    async def follow(self, session: str):
        # Marks the session as followed; each event is yielded once per follow.
        self.pushed.setdefault(session, asyncio.Queue())
        given = 0
        while True:
            history = self.history.get(session, [])
            if given < len(history):
                yield history[given]
                given += 1
            else:
                await asyncio.sleep(0.005)

    def console_url(self, session: str) -> str:
        return f"http://coder/jobs/{session}"


class Reports:
    def __init__(self) -> None:
        self.items: list[tuple[str, str, str]] = []
        self.arrived = asyncio.Event()

    async def __call__(self, job: Job, text: str) -> None:
        self.items.append((job.id, job.status, text))
        self.arrived.set()

    async def wait(self, count: int = 1) -> None:
        while len(self.items) < count:
            self.arrived.clear()
            await asyncio.wait_for(self.arrived.wait(), 2)


def runner(tmp_path: Path, backend: Any, reports: Reports) -> JobRunner:
    return JobRunner(
        backend,
        JobStore(tmp_path / "jobs.json"),
        report=reports,
        repo_path="/work/{job}/{name}",
        git_name="Sam",
        git_email="sam@example.com",
        user_name="Sam",
        models={"complex": "claude-test-big"},
        reconnect_seconds=0.01,
    )


def stopped(at: str = "2026-10-23T10:00:00Z", status: str = IDLE) -> Event:
    return Event("stopped", status=status, at=at)


async def test_a_job_briefs_the_coder_and_reports_when_it_stops(tmp_path):
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)

    job = await jobs.start("Price cache", "Add a cache.", "me/shop", "develop")
    backend.feed(
        job.session_id,
        Event("said", "Reading the code."),
        Event("said", "Done: https://github.com/me/shop/pull/12 (tests pass)."),
        stopped(),
    )
    await reports.wait()
    await jobs.aclose()

    started = backend.started[0]
    assert started["id"] == job.id and started["repo"] == "me/shop"
    assert "Add a cache." in started["brief"]
    assert f"cloned at /work/{job.id}/shop (branch develop)" in started["brief"]
    assert "Sam <sam@example.com>" in started["brief"]
    assert "me/shop" in started["rubric"]
    assert started["model"] == "claude-opus-5-6" == job.model
    # The note it wrote on the way is left out: the user gets its last words, its report.
    said = "Done: https://github.com/me/shop/pull/12 (tests pass)."
    assert reports.items == [(job.id, IDLE, said)]
    kept = JobStore(tmp_path / "jobs.json").get(job.id)
    assert kept.status == IDLE and kept.pr_url == "https://github.com/me/shop/pull/12"
    assert kept.stop == REPORT and kept.summary()["stopped_on"] == REPORT
    assert kept.reported_at == "2026-10-23T10:00:00Z" and kept.session_id == f"s-{job.id}"
    assert kept.model == "claude-opus-5-6" and kept.summary()["model"] == "claude-opus-5-6"
    assert jobs.console_url(kept) == f"http://coder/jobs/s-{job.id}"


async def test_a_job_keeps_the_review_its_last_message_links_to(tmp_path):
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    pull = "https://github.com/me/shop/pull/12"
    job = await jobs.start("Review", "Review it.", "me/shop")
    said = f"Approved: {pull}#pullrequestreview-42"
    backend.feed(job.session_id, Event("said", said), stopped())
    await reports.wait()
    kept = JobStore(tmp_path / "jobs.json").get(job.id)
    assert (kept.review_url, kept.pr_url) == (f"{pull}#pullrequestreview-42", pull)

    backend.feed(
        job.session_id, Event("said", f"Nothing to add on {pull}."), stopped("2026-10-23T11:00:00Z")
    )
    await reports.wait(2)
    await jobs.aclose()
    assert JobStore(tmp_path / "jobs.json").get(job.id).review_url == ""


async def test_a_job_takes_another_rubric_and_its_stops_are_heard(tmp_path):
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    heard: list[tuple[str, str]] = []

    async def listener(job: Job) -> None:
        heard.append((job.id, job.status))

    async def broken(job: Job) -> None:
        raise RuntimeError("a listener that fails")

    jobs.on_stop(broken)
    jobs.on_stop(listener)
    job = await jobs.start("Read", "Find the bug.", "me/shop", rubric=REPORT_RUBRIC)
    said = Event("said", "Found it in a.py. Shall I fix it?")
    backend.feed(job.session_id, said, stopped())
    await reports.wait()
    await jobs.aclose()
    assert backend.started[0]["rubric"] == REPORT_RUBRIC.format(repo="me/shop")
    assert heard == [(job.id, IDLE)]


async def test_a_writer_rewrites_the_report_from_every_message(tmp_path):
    from lineup_agent.job_reports import ReportWriter

    asked: list[tuple[str, str]] = []

    async def complete(system: str, material: str) -> str:
        asked.append((system, material))
        return "PR open: https://github.com/me/shop/pull/12. Yours to review."

    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    jobs.attach(writer=ReportWriter(complete, user="Sam"))
    job = await jobs.start("Price cache", "Add a cache.", "me/shop", "develop")
    backend.feed(
        job.session_id,
        Event("said", "Reading the code."),
        Event("said", "Done: https://github.com/me/shop/pull/12 (tests pass)."),
        stopped(),
    )
    await reports.wait()
    await jobs.aclose()

    assert reports.items == [
        (job.id, IDLE, "PR open: https://github.com/me/shop/pull/12. Yours to review.")
    ]
    system, material = asked[0]
    assert "Sam" in system
    assert material.startswith('Job "Price cache" on me/shop, idle, stopped on: its final report.')
    assert "https://github.com/me/shop/pull/12" in material.splitlines()[0]
    assert "--- Message 1 ---\nReading the code." in material


async def test_a_job_the_user_waits_for_is_tracked_with_what_its_coder_last_said(tmp_path):
    from lineup_agent.progress import Tracker

    async def send(text):
        pass

    backend, reports = FakeBackend(), Reports()
    news = Tracker(send, tmp_path / "durations.json", "en")
    jobs = runner(tmp_path, backend, reports)
    jobs._tracker = news
    jobs._progress_updates = True

    job = await jobs.start("Cache", "Add a cache.", "me/shop", announce=True)
    quiet = await jobs.start("Review", "Read the day again.", "me/agent", quiet=True, announce=True)
    assert jobs.estimate_minutes(job) == 25 and jobs.estimate_minutes(quiet) is None
    backend.feed(job.session_id, Event("said", "Running the tests.\nTests pass."))
    for _ in range(100):
        if "Tests pass" in news.line():
            break
        await asyncio.sleep(0.01)
    assert news.line().startswith(f"⏳ Job {job.id}: ~0%") and '"Tests pass."' in news.line()

    backend.feed(job.session_id, Event("said", "https://github.com/me/shop/pull/2"), stopped())
    await reports.wait()
    assert news.line() == "⏳ " and "job_normal" in news._durations()
    # The user's follow-up is a new wait of its own.
    await jobs.ask(job.id, "Add a test.", announce=True)
    assert news.line().startswith(f"⏳ Job {job.id}") and jobs.estimate_minutes(job) == 10
    await jobs.aclose()


async def test_by_default_a_job_sends_no_progress_only_its_stops(tmp_path):
    from lineup_agent.progress import Tracker

    sent = []

    async def send(text):
        sent.append(text)

    clock = [0.0]
    news = Tracker(send, tmp_path / "durations.json", "en", min_gap=0, clock=lambda: clock[0])
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    jobs._tracker = news

    job = await jobs.start("Cache", "Add a cache.", "me/shop", announce=True)
    assert jobs.estimate_minutes(job) == 25
    backend.feed(job.session_id, Event("said", "Committing.\nPushing."))
    clock[0] = 20 * 60
    await news.check()
    assert sent == [] and news.line() == "⏳ "

    backend.feed(job.session_id, Event("said", "PR: https://github.com/me/shop/pull/2"), stopped())
    await reports.wait()
    assert reports.items == [(job.id, IDLE, "PR: https://github.com/me/shop/pull/2")]
    # Its run was still timed, for the next estimates.
    assert "job_normal" in news._durations()
    await jobs.aclose()


async def test_a_quiet_job_ends_at_its_first_stop(tmp_path):
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)

    job = await jobs.start("Review", "Read the day again.", "me/agent", quiet=True)
    backend.feed(job.session_id, Event("said", "Nothing to fix."), stopped())
    await reports.wait()
    await jobs.aclose()

    assert reports.items == [(job.id, DONE, "Nothing to fix.")]
    kept = JobStore(tmp_path / "jobs.json").get(job.id)
    assert kept.quiet and kept.status == DONE
    assert backend.cleaned == [job.session_id]


async def test_a_job_without_a_repo_gets_no_rubric(tmp_path):
    backend = FakeBackend()
    jobs = runner(tmp_path, backend, Reports())
    await jobs.start("Audit", "Explain X to me.")
    await jobs.aclose()
    assert backend.started[0]["rubric"] == "" and "cloned" not in backend.started[0]["brief"]


async def test_the_complexity_picks_the_model(tmp_path):
    backend = FakeBackend()
    jobs = runner(tmp_path, backend, Reports())
    simple = await jobs.start("Typo", "Fix the typo.", "me/shop", complexity="simple")
    complex_ = await jobs.start("Rework", "Redo the cache.", "me/shop", complexity="complex")
    await jobs.aclose()
    assert simple.model == "claude-sonnet-5-6" and complex_.model == "claude-test-big"
    assert [s["model"] for s in backend.started] == ["claude-sonnet-5-6", "claude-test-big"]
    with pytest.raises(ToolError, match="complexity must be one of"):
        await jobs.start("x", "y", "me/shop", complexity="huge")
    assert len(backend.started) == 2


async def test_a_session_the_runner_lost_closes_the_job(tmp_path):
    store = JobStore(tmp_path / "jobs.json")
    store.put(Job("old1", "Fix", "Fix it.", "sesn_other", "me/shop", status=RUNNING))

    class Forgetful(FakeBackend):
        async def follow(self, session: str):
            raise SessionGone("No such job")
            yield  # pragma: no cover

    reports = Reports()
    jobs = runner(tmp_path, Forgetful(), reports)
    await jobs.resume()
    await reports.wait()
    await jobs.aclose()
    assert reports.items == [("old1", STOPPED, GONE)]
    assert store.get("old1").status == STOPPED and store.get("old1").report == GONE


async def test_the_user_talks_to_a_job_and_stops_it(tmp_path):
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    job = await jobs.start("Fix", "Fix it.", "me/shop")
    backend.feed(job.session_id, Event("said", "One cache or two?"), stopped())
    await reports.wait()
    assert reports.items == [(job.id, IDLE, "One cache or two?")]
    assert jobs.get(job.id).stop == QUESTION
    # Idle, it may go on: its artifacts stay until it is closed.
    assert backend.cleaned == []

    asked = await jobs.ask(job.id, "Use the cache too.")
    assert asked.status == RUNNING and asked.asked
    assert backend.sent == [(job.session_id, "Use the cache too.")]

    stopping = await jobs.stop(f"#{job.id}")
    assert stopping.status == RUNNING and stopping.closing
    assert backend.interrupted == [job.session_id]

    backend.feed(job.session_id, Event("said", "Stopped there."), stopped("2026-10-23T10:05:00Z"))
    await reports.wait(2)
    await jobs.aclose()
    assert reports.items[1] == (job.id, STOPPED, "Stopped there.")
    assert jobs.get(job.id).status == STOPPED
    assert backend.cleaned == [job.session_id]
    with pytest.raises(ToolError, match="is stopped"):
        await jobs.ask(job.id, "Again?")
    assert (await jobs.stop(job.id)).status == STOPPED


async def test_an_idle_job_stops_at_once(tmp_path):
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    job = await jobs.start("Fix", "Fix it.", "me/shop")
    backend.feed(job.session_id, Event("said", "https://github.com/me/shop/pull/1"), stopped())
    await reports.wait()

    assert (await jobs.stop(job.id)).status == STOPPED
    await jobs.aclose()
    assert backend.interrupted == []
    assert backend.cleaned == [job.session_id]


async def test_a_cleanup_the_runner_refuses_still_closes_the_job(tmp_path):
    class Unreachable(FakeBackend):
        async def cleanup(self, session: str) -> None:
            raise ToolError("The coder is unreachable")

    backend, reports = Unreachable(), Reports()
    jobs = runner(tmp_path, backend, reports)
    job = await jobs.start("Fix", "Fix it.", "me/shop")
    backend.feed(job.session_id, Event("said", "https://github.com/me/shop/pull/1"), stopped())
    await reports.wait()
    assert (await jobs.stop(job.id)).status == STOPPED
    await jobs.aclose()
    assert JobStore(tmp_path / "jobs.json").get(job.id).status == STOPPED


async def test_a_silent_stop_sends_the_coder_back_to_work_and_is_not_reported(tmp_path):
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    job = await jobs.start("Fix", "Fix it.", "me/shop")

    backend.feed(job.session_id, Event("tool", "Bash"), stopped("2026-10-23T10:00:00Z"))
    for _ in range(100):
        if backend.sent:
            break
        await asyncio.sleep(0.01)
    assert len(backend.sent) == 1 and backend.sent[0][0] == job.session_id
    nudge = backend.sent[0][1]
    assert nudge.startswith("Your last turn ended without a word")
    assert "wait in the foreground" in nudge and "pull request's URL" in nudge
    assert reports.items == [] and job.status == RUNNING and job.nudges == 1
    assert JobStore(tmp_path / "jobs.json").get(job.id).reported_at == "2026-10-23T10:00:00Z"

    backend.feed(
        job.session_id,
        Event("said", "Done: https://github.com/me/shop/pull/3, tests pass."),
        stopped("2026-10-23T10:05:00Z"),
    )
    await reports.wait()
    await jobs.aclose()
    assert reports.items == [(job.id, IDLE, "Done: https://github.com/me/shop/pull/3, tests pass.")]
    assert job.stop == REPORT and job.nudges == 0 and len(backend.sent) == 1


async def test_a_stop_without_a_report_or_a_question_is_nudged_then_reported(tmp_path):
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    job = await jobs.start("CI", "Cut the CI minutes.", "me/shop")

    waits = ["PR is open (#103); waiting for its CI run.", "Still waiting for the CI.", "Waiting."]
    assert len(waits) == MAX_NUDGES + 1
    for n, text in enumerate(waits, 1):
        backend.feed(job.session_id, Event("said", text), stopped(f"2026-10-23T10:0{n}:00Z"))
        if n > MAX_NUDGES:
            await reports.wait()
            break
        for _ in range(100):
            if len(backend.sent) == n:
                break
            await asyncio.sleep(0.01)
        assert len(backend.sent) == n and job.status == RUNNING and job.nudges == n
    await jobs.aclose()

    assert len(backend.sent) == MAX_NUDGES
    assert all(t.startswith("Your last turn ended without a final report") for _, t in backend.sent)
    # Past the nudges, the stop is reported as it is, for the user to see.
    assert reports.items == [(job.id, IDLE, "Waiting.")]
    assert job.stop == UNFINISHED and job.nudges == 0


async def test_a_question_waits_for_the_user_and_a_reply_to_them_is_reported_at_once(tmp_path):
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    job = await jobs.start("Fix", "Fix it.", "me/shop")

    backend.feed(
        job.session_id,
        Event("said", "Two ways to do it.\n\nShould the cache be cleared too?"),
        stopped("2026-10-23T10:00:00Z"),
    )
    await reports.wait()
    assert job.stop == QUESTION and backend.sent == []

    await jobs.ask(job.id, "Yes.")
    backend.feed(
        job.session_id, Event("said", "Done, cache cleared."), stopped("2026-10-23T10:10:00Z")
    )
    await reports.wait(2)
    assert reports.items[1] == (job.id, IDLE, "Done, cache cleared.")
    assert job.stop == REPLY and not job.asked and len(backend.sent) == 1

    # An empty answer to the user is sent back too.
    await jobs.ask(job.id, "And the tests?")
    backend.feed(job.session_id, stopped("2026-10-23T10:20:00Z"))
    for _ in range(100):
        if len(backend.sent) == 3:
            break
        await asyncio.sleep(0.01)
    await jobs.aclose()
    assert backend.sent[2][1].startswith("Your last turn ended without a word")
    assert len(reports.items) == 2 and job.asked and job.nudges == 1


async def test_a_nudge_that_cannot_be_sent_leaves_the_stop_reported(tmp_path):
    class Unreachable(FakeBackend):
        async def send(self, session: str, text: str) -> None:
            raise ToolError("The coder is unreachable")

    backend, reports = Unreachable(), Reports()
    jobs = runner(tmp_path, backend, reports)
    job = await jobs.start("Fix", "Fix it.", "me/shop")
    backend.feed(job.session_id, stopped())
    await reports.wait()
    await jobs.aclose()
    assert reports.items == [(job.id, IDLE, "")] and job.stop == SILENT and job.nudges == 0


async def test_after_a_restart_a_silent_stop_already_seen_is_not_nudged_again(tmp_path):
    store = JobStore(tmp_path / "jobs.json")
    job = Job("ab12", "Fix", "Fix it.", "s-ab12", "me/shop", status=RUNNING, nudges=1)
    job.reported_at = "2026-10-23T10:00:00Z"
    store.put(job)
    backend, reports = FakeBackend(), Reports()
    backend.history["s-ab12"] = [
        stopped("2026-10-23T10:00:00Z"),
        Event("said", "https://github.com/me/shop/pull/3: done."),
        stopped("2026-10-23T10:30:00Z"),
    ]
    jobs = runner(tmp_path, backend, reports)
    await jobs.resume()
    await reports.wait()
    await jobs.aclose()
    assert backend.sent == []
    assert reports.items == [("ab12", IDLE, "https://github.com/me/shop/pull/3: done.")]


PULL = "https://github.com/me/shop/pull/12"
OTHER = "https://github.com/me/shop/pull/13"
BEFORE, LATER = "2020-01-01T00:00:00Z", "2100-01-01T00:00:00Z"


class Finished:
    """GitHub's answers and the check of what is still expected, for ``close_finished``."""

    def __init__(self, over: bool | None = True) -> None:
        self.pulls: dict[str, PullState | None] = {}
        self.over = over
        self.asked: list[str] = []
        self.meanwhile: Any = None

    async def read(self, url: str) -> PullState | None:
        return self.pulls.get(url)

    async def is_over(self, known: str) -> bool | None:
        self.asked.append(known)
        if self.meanwhile is not None:
            await self.meanwhile()
        return self.over


async def reported_job(
    tmp_path: Path, finished: Finished, said: str = f"Done: {PULL}", request: str = "Add a cache."
) -> tuple[JobRunner, FakeBackend, Reports, Job]:
    backend, reports = FakeBackend(), Reports()
    jobs = runner(tmp_path, backend, reports)
    jobs.attach(pulls=finished.read, is_over=finished.is_over)
    job = await jobs.start("Price cache", request, "me/shop")
    backend.feed(job.session_id, Event("said", said), stopped())
    await reports.wait()
    return jobs, backend, reports, job


@pytest.mark.parametrize("state", ["merged", "closed"])
async def test_a_reported_job_closes_quietly_once_its_pull_request_is_over(tmp_path, state):
    finished = Finished()
    jobs, backend, reports, job = await reported_job(tmp_path, finished)
    heard: list[str] = []

    async def listener(stopped_job: Job) -> None:
        heard.append(stopped_job.status)

    jobs.on_stop(listener)
    finished.pulls[PULL] = PullState("open", LATER)
    await jobs.close_finished()
    assert jobs.get(job.id).status == IDLE and finished.asked == []

    finished.pulls[PULL] = PullState(state, LATER)
    await jobs.close_finished()
    await jobs.aclose()
    assert JobStore(tmp_path / "jobs.json").get(job.id).status == DONE
    # Nothing more in the chat; its handoff note hears it, and the coder cleans up.
    assert len(reports.items) == 1 and heard == [DONE]
    assert backend.cleaned == [job.session_id]
    assert [j.id for j in jobs.list()] == [job.id]


async def test_a_job_waits_for_every_pull_request_it_opened(tmp_path):
    finished = Finished()
    jobs, _, _, job = await reported_job(tmp_path, finished, f"Done: {PULL} and {OTHER}")
    assert job.pr_urls == [PULL, OTHER] and job.pr_url == OTHER
    finished.pulls = {PULL: PullState("open", LATER), OTHER: PullState("merged", LATER)}
    await jobs.close_finished()
    assert job.status == IDLE and finished.asked == []
    finished.pulls[PULL] = PullState("closed", LATER)
    await jobs.close_finished()
    assert job.status == DONE
    await jobs.aclose()


async def test_an_older_pull_request_it_only_names_does_not_hold_a_job(tmp_path):
    finished = Finished()
    jobs, _, _, job = await reported_job(tmp_path, finished, f"Done: {PULL}, after {OTHER}")
    finished.pulls = {PULL: PullState("merged", LATER), OTHER: PullState("open", BEFORE)}
    await jobs.close_finished()
    assert job.status == DONE
    assert f"- {OTHER}: open (not opened by this job)" in finished.asked[0]
    await jobs.aclose()


async def test_a_job_on_a_pull_request_that_was_there_waits_for_it(tmp_path):
    finished = Finished()
    jobs, _, _, job = await reported_job(tmp_path, finished, f"Fixed {PULL}")
    finished.pulls[PULL] = PullState("open", BEFORE)
    await jobs.close_finished()
    assert job.status == IDLE
    finished.pulls[PULL] = PullState("merged", BEFORE, LATER)
    await jobs.close_finished()
    assert job.status == DONE
    await jobs.aclose()


async def test_a_job_that_only_names_a_pull_request_already_over_is_left_open(tmp_path):
    finished = Finished()
    jobs, _, _, job = await reported_job(tmp_path, finished, f"The bug came with {PULL}.")
    finished.pulls[PULL] = PullState("merged", BEFORE, BEFORE)
    await jobs.close_finished()
    assert job.status == IDLE and finished.asked == []
    await jobs.aclose()


async def test_a_job_is_not_closed_while_its_report_is_on_its_way(tmp_path):
    finished = Finished()
    finished.pulls[PULL] = PullState("merged", LATER, LATER)
    backend, arriving, release = FakeBackend(), asyncio.Event(), asyncio.Event()
    delivered: list[str] = []

    async def slow_report(job: Job, text: str) -> None:
        arriving.set()
        await release.wait()
        delivered.append(text)

    jobs = runner(tmp_path, backend, slow_report)
    jobs.attach(pulls=finished.read, is_over=finished.is_over)
    job = await jobs.start("Price cache", "Add a cache.", "me/shop")
    backend.feed(job.session_id, Event("said", f"Done: {PULL}"), stopped())
    await asyncio.wait_for(arriving.wait(), 2)
    await jobs.close_finished()
    assert job.status == IDLE and finished.asked == []
    release.set()
    await asyncio.sleep(0.05)
    await jobs.close_finished()
    assert delivered == [f"Done: {PULL}"] and job.status == DONE
    await jobs.aclose()


@pytest.mark.parametrize(
    ("states", "declined"), [(("closed", "closed"), True), (("closed", "merged"), False)]
)
async def test_a_job_keeps_that_its_pull_requests_were_turned_down(tmp_path, states, declined):
    finished = Finished()
    jobs, _, _, job = await reported_job(tmp_path, finished, f"Done: {PULL} and {OTHER}")
    finished.pulls = {
        url: PullState(state, LATER, LATER)
        for url, state in zip((PULL, OTHER), states, strict=True)
    }
    await jobs.close_finished()
    await jobs.aclose()
    kept = JobStore(tmp_path / "jobs.json").get(job.id)
    assert (kept.status, kept.declined) == (DONE, declined)


async def test_a_job_something_is_still_expected_of_stays_open(tmp_path):
    finished = Finished(over=False)
    jobs, _, reports, job = await reported_job(
        tmp_path,
        finished,
        f"{PULL} is ready.\n\nWhich version number do you want?",
        request="Add a cache, then prepare the release once it is merged.",
    )
    finished.pulls[PULL] = PullState("merged", LATER)
    await jobs.close_finished()
    assert job.status == IDLE and job.stop == QUESTION
    known = finished.asked[0]
    assert "prepare the release once it is merged" in known
    assert "stopped on: a question for the user" in known and "Which version number" in known
    assert f"- {PULL}: merged" in known
    # Not asked again while nothing changed, a restart included.
    await jobs.close_finished()
    assert len(finished.asked) == 1
    assert JobStore(tmp_path / "jobs.json").get(job.id).kept_open_on
    await jobs.aclose()


async def test_a_follow_up_given_to_a_job_counts_in_what_is_expected_of_it(tmp_path):
    finished = Finished(over=False)
    jobs, backend, reports, job = await reported_job(tmp_path, finished)
    finished.pulls[PULL] = PullState("merged", LATER)
    await jobs.close_finished()
    await jobs.ask(job.id, "Publish 2.0 now.")
    # At work: never looked at.
    finished.over = True
    await jobs.close_finished()
    assert job.status == RUNNING and len(finished.asked) == 1

    backend.feed(job.session_id, Event("said", "Published."), stopped("2026-10-23T11:00:00Z"))
    await reports.wait(2)
    await jobs.close_finished()
    assert "Publish 2.0 now." in finished.asked[1] and job.status == DONE
    with pytest.raises(ToolError, match="is done"):
        await jobs.ask(job.id, "One more thing.")
    await jobs.aclose()


async def test_a_message_sent_while_a_job_is_checked_keeps_it_open(tmp_path):
    finished = Finished()
    jobs, backend, _, job = await reported_job(tmp_path, finished)
    finished.pulls[PULL] = PullState("merged", LATER)
    sending, release = asyncio.Event(), asyncio.Event()

    async def slow_send(session: str, text: str) -> None:
        sending.set()
        await release.wait()

    backend.send = slow_send
    asks: list[asyncio.Task] = []

    async def write() -> None:
        asks.append(asyncio.create_task(jobs.ask(job.id, "Wait, one more fix.")))
        await sending.wait()

    finished.meanwhile = write
    await jobs.close_finished()
    assert job.status == IDLE
    release.set()
    await asks[0]
    assert job.status == RUNNING and backend.cleaned == []
    await jobs.aclose()


async def test_a_job_stays_open_when_nothing_can_be_told(tmp_path):
    finished = Finished(over=None)
    jobs, _, _, job = await reported_job(tmp_path, finished)
    await jobs.close_finished()  # the token sees no such pull request
    assert job.status == IDLE and finished.asked == []

    finished.pulls[PULL] = PullState("merged", LATER)
    await jobs.close_finished()  # the model did not answer: asked again next time
    await jobs.close_finished()
    assert job.status == IDLE and len(finished.asked) == 2

    async def down(url: str) -> None:
        raise ToolError("GitHub unavailable")

    jobs.attach(pulls=down)
    await jobs.close_finished()
    assert job.status == IDLE
    await jobs.aclose()


async def test_a_job_without_a_pull_request_is_left_open(tmp_path):
    finished = Finished()
    jobs, _, _, job = await reported_job(tmp_path, finished, "Which branch?")
    await jobs.close_finished()
    assert job.status == IDLE and finished.asked == []
    await jobs.aclose()


@pytest.mark.parametrize(("stop", "status"), [(REPORT, DONE), (REPLY, IDLE), (QUESTION, IDLE)])
async def test_a_job_an_older_version_started_closes_unless_it_was_written_to(
    tmp_path, stop, status
):
    # That version did not keep the user's messages: one may give it work for later.
    (tmp_path / "jobs.json").write_text(
        json.dumps(
            [
                {
                    "id": "ab12",
                    "title": "Fix",
                    "request": "Fix it.",
                    "session_id": "s-ab12",
                    "status": IDLE,
                    "stop": stop,
                    "created_at": "2026-10-23T09:00:00Z",
                    "reported_at": "2026-10-23T10:00:00Z",
                    "pr_url": PULL,
                }
            ]
        )
    )
    finished = Finished()
    finished.pulls[PULL] = PullState("merged", LATER)
    jobs = runner(tmp_path, FakeBackend(), Reports())
    jobs.attach(pulls=finished.read, is_over=finished.is_over)
    await jobs.resume()
    await jobs.close_finished()
    await jobs.aclose()
    assert JobStore(tmp_path / "jobs.json").get("ab12").status == status


def test_a_question_is_one_in_the_coders_last_paragraph():
    assert asks_user("Done.\n\nShould the cache be cleared too?")
    assert asks_user("Which one? ")
    assert not asks_user("Clear it? No: done.\n\nPR: https://github.com/me/shop/pull/1")
    assert not asks_user("") and not asks_user("Done.")


def test_the_brief_asks_for_messages_in_the_users_language(tmp_path):
    jobs = JobRunner(
        FakeBackend(), JobStore(tmp_path / "jobs.json"), report=Reports(), language="French"
    )
    assert "reads French: write your messages to them" in jobs.brief("ab12", "Fix it.", "", "")


async def test_after_a_restart_only_stops_not_yet_reported_are_reported(tmp_path):
    store = JobStore(tmp_path / "jobs.json")
    job = Job("ab12", "Fix", "Fix it.", "s-ab12", "me/shop", status=RUNNING)
    job.reported_at = "2026-10-23T10:00:00Z"
    store.put(job)
    backend, reports = FakeBackend(), Reports()
    backend.history["s-ab12"] = [
        Event("said", "Old report."),
        stopped("2026-10-23T10:00:00Z"),
        Event("said", "New: https://github.com/me/shop/pull/3"),
        stopped("2026-10-23T10:30:00Z"),
        Event("ended", at="2026-10-23T11:00:00Z"),
    ]
    jobs = runner(tmp_path, backend, reports)

    await jobs.resume()
    await reports.wait()
    for _ in range(100):
        if store.get("ab12").status == DONE:
            break
        await asyncio.sleep(0.01)
    await jobs.aclose()

    # The session's end, with nothing new said after its report, is not a message of its own.
    assert [(s, t) for _, s, t in reports.items] == [
        (IDLE, "New: https://github.com/me/shop/pull/3")
    ]
    kept = store.get("ab12")
    assert kept.status == DONE and kept.pr_url == "https://github.com/me/shop/pull/3"
    assert kept.summary()["pull_request"] == "https://github.com/me/shop/pull/3"


async def test_a_lost_connection_is_retried_and_a_closed_job_is_not_followed(tmp_path):
    store = JobStore(tmp_path / "jobs.json")
    store.put(Job("done1", "Fix", "Fix it.", "s-done1", status=DONE))
    store.put(Job("live1", "Fix", "Fix it.", "s-live1", status=RUNNING))

    class Flaky(FakeBackend):
        calls = 0

        async def follow(self, session: str):
            Flaky.calls += 1
            if Flaky.calls == 1:
                raise ConnectionError("gone")
            async for event in super().follow(session):
                yield event

    backend, reports = Flaky(), Reports()
    backend.history["s-live1"] = [Event("said", "Ready."), stopped(status=FAILED)]
    jobs = runner(tmp_path, backend, reports)
    await jobs.resume()
    await reports.wait()
    await jobs.aclose()
    assert Flaky.calls == 2 and reports.items == [("live1", FAILED, "Ready.")]
    assert store.get("done1").status == DONE and "s-done1" not in backend.pushed


class FakeStream:
    def __init__(self, events: list[Any], pushed: asyncio.Queue) -> None:
        self._events = events
        self._pushed = pushed

    async def __aenter__(self) -> FakeStream:
        return self

    async def __aexit__(self, *_: Any) -> None:
        return None

    async def __aiter__(self):
        for event in self._events:
            yield event
        while True:
            yield await self._pushed.get()


class FakeSessions:
    def __init__(self) -> None:
        self.created: list[dict[str, Any]] = []
        self.sent: list[tuple[str, dict[str, Any]]] = []
        self.history: list[Any] = []
        self.live: list[Any] = []
        self.pushed: asyncio.Queue = asyncio.Queue()
        self.events = self

    async def create(self, **kwargs: Any) -> SimpleNamespace:
        self.created.append(kwargs)
        return SimpleNamespace(id="sesn_1", status="running")

    async def send(self, session_id: str, *, events: list[dict[str, Any]]) -> None:
        self.sent.extend((session_id, e) for e in events)

    async def stream(self, session_id: str) -> FakeStream:
        return FakeStream(self.live, self.pushed)

    async def list(self, session_id: str, *, order: str):
        assert order == "asc"
        for event in self.history:
            yield event


def managed(sessions: FakeSessions, **kwargs: Any) -> ManagedAgentsBackend:
    return ManagedAgentsBackend(
        sessions,
        agent_id="agent_1",
        environment_id="env_1",
        github_token="github_pat_x",
        vault_ids=["vlt_1"],
        **kwargs,
    )


async def test_managed_agents_start_a_session_on_the_repo_with_a_cap_and_an_outcome():
    sessions = FakeSessions()
    backend = managed(sessions, budget_usd=2.5)
    session = await backend.start(
        "ab12", "Cache", "The brief.", "The rubric.", "me/shop", "dev", "claude-opus-5-6"
    )
    assert session == "sesn_1"
    created = sessions.created[0]
    assert created["agent"] == "agent_1" and created["environment_id"] == "env_1"
    assert created["budget"]["max_list_cost"] == {"amount": "250", "currency": "USD"}
    assert created["vault_ids"] == ["vlt_1"] and created["metadata"] == {"job": "ab12"}
    assert created["resources"] == [
        {
            "type": "github_repository",
            "url": "https://github.com/me/shop",
            "authorization_token": "github_pat_x",
            "checkout": {"type": "branch", "name": "dev"},
        }
    ]
    brief, outcome = created["initial_events"]
    assert brief == {"type": "user.message", "content": [{"type": "text", "text": "The brief."}]}
    assert outcome["type"] == "user.define_outcome" and outcome["max_iterations"] == 5
    assert outcome["rubric"] == {"type": "text", "content": "The rubric."}
    assert backend.console_url("sesn_1").endswith("/workspaces/default/sessions/sesn_1")

    await backend.start("cd34", "Audit", "Explain.", "", "", "", "")
    assert "resources" not in sessions.created[1]
    assert [e["type"] for e in sessions.created[1]["initial_events"]] == ["user.message"]


def text(event_id: str, body: str) -> SimpleNamespace:
    return SimpleNamespace(
        type="agent.message", id=event_id, content=[SimpleNamespace(type="text", text=body)]
    )


def idle(event_id: str, reason: str = "end_turn", at: Any = "2026-10-23T10:00:00Z"):
    return SimpleNamespace(
        type="session.status_idle",
        id=event_id,
        stop_reason=SimpleNamespace(type=reason),
        processed_at=at,
    )


async def test_managed_agents_events_become_what_the_coder_said_and_when_it_stopped():
    sessions = FakeSessions()
    # The real SDK stamps events with aware datetimes, which the runner must get as strings.
    stamped = datetime(2026, 10, 23, 11, 0, 0, 571834, tzinfo=timezone(timedelta(hours=2)))
    sessions.history = [text("h1", "Starting."), idle("h2", at=stamped)]
    sessions.live = [
        text("h2", "duplicate"),
        SimpleNamespace(type="agent.tool_use", id="e1", name="bash", evaluated_permission="ask"),
        idle("e2", "requires_action"),
        SimpleNamespace(type="agent.tool_use", id="e3", name="edit", evaluated_permission="allow"),
        SimpleNamespace(
            type="span.outcome_evaluation_end",
            id="e4",
            result="needs_revision",
            explanation="No tests.",
        ),
        SimpleNamespace(type="session.error", id="e5", error=SimpleNamespace(message="boom")),
        text("e6", "Going on."),
        idle("e7", "budget_reached", at="2026-10-23T10:00:00Z"),
        idle("e8", "retries_exhausted", at="2026-10-23T10:01:00Z"),
        SimpleNamespace(
            type="session.status_terminated", id="e9", processed_at="2026-10-23T11:00:00Z"
        ),
    ]
    backend = managed(sessions)

    seen: list[Event] = []
    async for event in backend.follow("sesn_1"):
        seen.append(event)
        if event.kind == "ended":
            break

    assert [(e.kind, e.text, e.status, e.at) for e in seen] == [
        ("said", "Starting.", IDLE, ""),
        ("stopped", "", IDLE, "2026-10-23T09:00:00.571834Z"),
        ("said", "⛔ Call to bash refused: nobody watches the run.", IDLE, ""),
        ("said", "Evaluation: needs_revision. No tests.", IDLE, ""),
        ("said", "⚠️ boom", IDLE, ""),
        ("said", "Going on.", IDLE, ""),
        (
            "said",
            "💸 The session's budget is reached: the job is paused.",
            IDLE,
            "2026-10-23T10:00:00Z",
        ),
        ("stopped", "", IDLE, "2026-10-23T10:00:00Z"),
        ("stopped", "", FAILED, "2026-10-23T10:01:00Z"),
        ("ended", "", IDLE, "2026-10-23T11:00:00Z"),
    ]
    assert sessions.sent == [
        (
            "sesn_1",
            {
                "type": "user.tool_confirmation",
                "tool_use_id": "e1",
                "result": "deny",
                "deny_message": DENIED,
            },
        )
    ]
    await backend.send("sesn_1", "More")
    await backend.interrupt("sesn_1")
    assert sessions.sent[1:] == [
        ("sesn_1", {"type": "user.message", "content": [{"type": "text", "text": "More"}]}),
        ("sesn_1", {"type": "user.interrupt"}),
    ]


def tool_set(jobs: JobRunner) -> ToolRegistry:
    return ToolRegistry(build_job_tools(jobs))


async def test_jobs_start_only_on_the_users_own_clean_message(tmp_path, ctx):
    backend = FakeBackend()
    jobs = runner(tmp_path, backend, Reports())
    tools = tool_set(jobs)
    args = {"title": "Cache", "request": "Add a cache\n- prices\n- stock", "repo": "me/shop"}

    tainted = ToolContext(conversation=ctx.conversation, tainted=True)
    parked = await tools.run("start_job", args, tainted)
    assert parked["status"] == "waiting_for_the_user"
    assert ctx.conversation.proposals[0].summary == (
        'Start the job "Cache" on me/shop: Add a cache ⏎ - prices ⏎ - stock'
    )
    scheduled = ToolContext(conversation=Conversation(id="t", turn=1), scheduled=True)
    assert (await tools.run("start_job", args, scheduled))["status"] == "waiting_for_the_user"
    assert backend.started == []

    started = await tools.run("start_job", args, ctx)
    simple = await tools.run("start_job", {**args, "complexity": "Simple"}, ctx)
    await jobs.aclose()
    assert {started["job"], simple["job"]} == {j.id for j in jobs.list()}
    assert started["console"] == f"http://coder/jobs/s-{started['job']}"
    assert backend.started[0]["title"] == "Cache"
    assert started["model"] == "claude-opus-5-6" and simple["model"] == "claude-sonnet-5-6"

    listed = await tools.run("list_jobs", {}, ctx)
    assert listed["jobs"][0]["status"] == RUNNING and tools.taints("list_jobs")


def stored(jobs: JobRunner, job_id: str, repo: str, number: int, status: str = IDLE) -> None:
    url = f"https://github.com/{repo}/pull/{number}"
    jobs._store.put(Job(job_id, "Shelf", "", f"s-{job_id}", repo, status=status, pr_url=url))


async def test_a_message_goes_to_the_job_of_the_pull_request_named(tmp_path, ctx):
    backend = FakeBackend()
    jobs = runner(tmp_path, backend, Reports())
    tools = tool_set(jobs)
    stored(jobs, "aa11", "sam/shelf", 12)
    stored(jobs, "bb22", "sam/shelf", 112)
    stored(jobs, "cc33", "sam/shelf", 13)
    message = "There is a conflict."

    by_number = await tools.run("ask_job", {"pull_request": "#12", "message": message}, ctx)
    address = "https://github.com/sam/shelf/pull/13"
    by_address = await tools.run("ask_job", {"pull_request": address, "message": message}, ctx)
    by_job = await tools.run("ask_job", {"job": "bb22", "message": message}, ctx)
    await jobs.aclose()

    assert [r["job"] for r in (by_number, by_address, by_job)] == ["aa11", "cc33", "bb22"]
    assert by_job["pull_request"] == "https://github.com/sam/shelf/pull/112"
    assert [session for session, _ in backend.sent] == ["s-aa11", "s-cc33", "s-bb22"]


async def test_the_job_of_a_pull_request_is_never_guessed(tmp_path, ctx):
    backend = FakeBackend()
    jobs = runner(tmp_path, backend, Reports())
    tools = tool_set(jobs)
    stored(jobs, "aa11", "sam/shelf", 12)
    stored(jobs, "bb22", "sam/desk", 12)
    stored(jobs, "cc33", "sam/shelf", 9, STOPPED)
    # A closed job that had the same one does not count.
    stored(jobs, "dd44", "sam/desk", 12, DONE)

    # The same refusals once others' content was read: no card for what could never run.
    tainted = ToolContext(conversation=ctx.conversation, tainted=True)
    for asked, refusal in (
        ({"pull_request": "12"}, "Several open jobs"),
        ({"pull_request": "#9"}, "cc33.* is stopped"),
        ({"pull_request": "#2"}, "No job has pull request #2"),
        ({"pull_request": "the last one"}, "number or its GitHub address"),
        (
            {"pull_request": "https://github.com/sam/desk/pull/12", "job": "aa11"},
            "is job bb22's, not job aa11's",
        ),
        ({}, "job is required"),
    ):
        for request in (ctx, tainted):
            with pytest.raises(ToolError, match=refusal):
                await tools.run("ask_job", {**asked, "message": "Go on."}, request)
    assert backend.sent == [] and not ctx.conversation.proposals


async def test_a_waiting_message_names_the_pull_request_it_goes_to(tmp_path, ctx):
    jobs = runner(tmp_path, FakeBackend(), Reports())
    stored(jobs, "aa11", "sam/shelf", 12)
    tainted = ToolContext(conversation=ctx.conversation, tainted=True)
    args = {"pull_request": "#12", "message": "There is a conflict."}
    parked = await tool_set(jobs).run("ask_job", args, tainted)
    assert parked["status"] == "waiting_for_the_user"
    assert ctx.conversation.proposals[0].summary == (
        "Tell the job of pull request #12: There is a conflict."
    )


async def test_job_arguments_are_checked(tmp_path, ctx):
    tools = tool_set(runner(tmp_path, FakeBackend(), Reports()))
    with pytest.raises(ToolError, match="owner/name"):
        await tools.run("start_job", {"title": "x", "request": "y", "repo": "shop"}, ctx)
    with pytest.raises(ToolError, match="branch"):
        await tools.run(
            "start_job", {"title": "x", "request": "y", "repo": "me/shop", "branch": "a b"}, ctx
        )
    with pytest.raises(ToolError, match="request is required"):
        await tools.run("start_job", {"title": "x", "request": " ", "repo": "me/shop"}, ctx)
    with pytest.raises(ToolError, match="complexity"):
        await tools.run(
            "start_job",
            {"title": "x", "request": "y", "repo": "me/shop", "complexity": "huge"},
            ctx,
        )
    with pytest.raises(ToolError, match="No job"):
        await tools.run("ask_job", {"job": "zz", "message": "hello"}, ctx)
    assert build_job_tools(None) == []


def load_setup_script():
    spec = importlib.util.spec_from_file_location("jobs_setup", ROOT / "scripts" / "jobs_setup.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_the_agent_and_environment_files_are_valid_create_bodies():
    setup = load_setup_script()
    agent = setup.load_agent()
    assert agent["name"] == "Lineup coder"
    assert agent["model"] == {"id": "claude-opus-5-6", "effort": "high"}
    toolset = agent["tools"][0]
    assert toolset["type"] == "agent_toolset_20260401"
    assert toolset["default_config"]["permission_policy"] == {"type": "auto"}
    assert {c["name"]: c["enabled"] for c in toolset["configs"]} == {
        "web_fetch": False,
        "web_search": False,
    }
    assert agent["system"].startswith("You are a software engineer")
    assert "GH_TOKEN" in agent["system"] and "---" not in agent["system"]
    environment = setup.load_environment()
    assert environment["config"]["type"] == "cloud"
    assert environment["config"]["networking"]["type"] == "limited"
    assert "api.github.com" in environment["config"]["networking"]["allowed_hosts"]


async def test_a_task_allowed_to_start_jobs_starts_them_only_from_its_own_request(tmp_path):
    backend = FakeBackend()
    jobs = runner(tmp_path, backend, Reports())
    tools = tool_set(jobs)
    args = {"title": "Deps", "request": "Upgrade the dependencies", "repo": "Me/Shop"}

    def task_run(jobs_line: str, **kwargs: Any) -> ToolContext:
        run = ToolContext(Conversation(id="t", turn=1), scheduled=True, **kwargs)
        run.job_grant = JobGrant.parse(jobs_line)
        return run

    # Nothing read yet: what it asks comes from the task's own request.
    run = task_run("me/shop, me/blog")
    started = [await tools.run("start_job", args, run) for _ in range(MAX_TASK_JOBS)]
    assert [j["job"] for j in started] == [j["job"] for j in run.job_grant.started]
    assert run.job_grant.summary().splitlines()[0] == (
        f'🛠️ Job {started[0]["job"]} started by the task: "Deps" on Me/Shop'
    )
    with pytest.raises(ToolError, match=f"may start {MAX_TASK_JOBS} jobs per run"):
        await tools.run("start_job", args, run)

    # After reading others' content, on another repository, without the line, in a reply
    # quoting a message or in an approved plan: the user's go.
    for waiting in (
        task_run("me/shop", tainted=True),
        task_run("me/blog"),
        task_run(""),
        task_run("me/shop", quoted="other"),
        task_run("me/shop", approved_plan="1. Start the job Deps on Me/Shop"),
    ):
        parked = await tools.run("start_job", args, waiting)
        assert parked["status"] == "waiting_for_the_user"
        assert waiting.job_grant is None or waiting.job_grant.started == []
    # A read in the run takes the grant away for what follows.
    run = task_run("me/shop")
    run.private_read = True
    assert (await tools.run("start_job", args, run))["status"] == "waiting_for_the_user"
    # The user's own message never needed it, and a grant means nothing there.
    own = ToolContext(Conversation(id="u", turn=1))
    own.job_grant = JobGrant.parse("me/other")
    assert "job" in await tools.run("start_job", args, own)
    assert own.job_grant.started == []
    await jobs.aclose()
    assert len(backend.started) == MAX_TASK_JOBS + 1


async def test_an_own_grant_covers_only_the_users_repositories(tmp_path):
    backend = FakeBackend()
    jobs = runner(tmp_path, backend, Reports())
    tools = tool_set(jobs)

    async def owned() -> list[dict[str, Any]]:
        return [{"repo": "me/shop"}]

    tools.owned_repos = owned
    run = ToolContext(Conversation(id="t", turn=1), scheduled=True)
    run.job_grant = JobGrant.parse("own", "fr")
    args = {"title": "Deps", "request": "Upgrade", "repo": "me/shop"}
    assert "job" in await tools.run("start_job", args, run)
    other = await tools.run("start_job", {**args, "repo": "someone/else"}, run)
    assert other["status"] == "waiting_for_the_user"
    await jobs.aclose()
    assert [s["repo"] for s in backend.started] == ["me/shop"]
    assert run.job_grant.summary().endswith("lancé par la tâche : « Deps » sur me/shop")


def test_a_jobs_line_names_repositories_or_all_of_the_users():
    assert JobGrant.parse("own").repos == {"own"}
    assert JobGrant.parse(" Me/App , me/site ").repos == {"me/app", "me/site"}
    assert JobGrant.parse("") is None and JobGrant.parse(None) is None
    assert JobGrant.parse("me/app, ../etc") is None and JobGrant.parse("yes") is None
