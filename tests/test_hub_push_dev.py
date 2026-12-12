"""The pushes of the dev activity (hub_push.py, docs/dev-activity.md): pr-watch's PRs,
review requests, runs and issues read from the copy of the notes repository, the events
their changes make, what clears them, the badge and the acks that end with a day."""

import json
from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

import pytest

from lineup_agent.hub_apns import ApnsResult, Push
from lineup_agent.hub_cache import CachedFile, Change
from lineup_agent.hub_push import (
    Event,
    Prefs,
    PushCenter,
    alert_payload,
    attention_count,
    build_id,
    changed_resources,
    events_between,
    handled_between,
    issue_line,
    led,
    place_id,
    pr_acked,
    read_world,
    waiting,
)
from lineup_agent.hub_store import HubStore
from lineup_agent.i18n import strings

PARIS = ZoneInfo("Europe/Paris")
# 15:00 in Paris.
START = datetime(2026, 11, 26, 14, 0, tzinfo=UTC)
NOW = START.astimezone(PARIS)
EN, FR = strings("en"), strings("fr")
PR_URL = "https://github.com/acme/widgets/pull/412"
ADO_PR_URL = "https://dev.azure.com/contoso/proj/_git/claims/pullrequest/77"
PR_PATH = "pr-watch/widgets-412-ab12cd34.json"
PR_ID = "widgets-412-ab12cd34"
TOKEN_A = "aa" * 32
TOKEN_B = "bb" * 32
DEV_KINDS = ("pr", "review", "build", "issue")


def pr_record(
    url=PR_URL,
    title="fix(deps): bump foo",
    status="active",
    checks=None,
    votes=None,
    conflicts=False,
    unread=(),
    target="main",
    **entry,
) -> str:
    seen = {
        "title": title,
        "status": status,
        "target": target,
        "source": "fix/deps",
        "conflicts": conflicts,
        "votes": votes or {},
        "comments": {},
        "checks": checks or {},
    }
    return json.dumps({"url": url, "note": "", "seen": seen, "unread": list(unread), **entry})


def check(state, required=None):
    return {"state": state, "required": required, "link": None}


GREEN = {"build": check("passed")}
FAILED = {"build-validation": check("failed")}
APPROVED = {"Jane": "approved"}
COMMENT = "new comment by Jane Doe on /src/a.py: please rename this"
BOT_COMMENT = "new comment by dependabot (bot): rebased"


def note(**meta) -> str:
    body = meta.pop("body", "")
    lines = "\n".join(f"{key}: {value}" for key, value in meta.items())
    return f"---\n{lines}\n---\n\n{body}\n"


def pro_dev(kind, item):
    """The rule set of a user who made the dev kinds Pro."""
    return "pro" if kind in DEV_KINDS or item.get("space") == "pro" else "perso"


def world(mapping: dict[str, str], now: datetime = NOW, space=pro_dev):
    return read_world({p: CachedFile(p, "r", t) for p, t in mapping.items()}, now, space)


def diff(before: dict[str, str], after: dict[str, str], s=EN):
    return events_between(world(before), world(after), s)


# --- pr-watch's rules --------------------------------------------------------------------


@pytest.mark.parametrize(
    ("seen", "expected"),
    [
        ({"status": "merged"}, ("merged", "merged")),
        (
            {"status": "active", "conflicts": True, "checks": FAILED},
            ("a conflict fix", "conflict_fix"),
        ),
        (
            {"status": "active", "votes": APPROVED, "checks": {"b": check("expired")}},
            ("CI to be queued again", "ci_requeue"),
        ),
        ({"status": "active", "checks": FAILED}, ("a CI fix", "ci_fix")),
        (
            {"status": "active", "checks": {"lint": check("failed", False), **GREEN}},
            ("a review", "review"),
        ),
        (
            {"status": "active", "votes": {"Jane": "waiting for author"}, "checks": GREEN},
            ("changes from us", "changes_from_us"),
        ),
        (
            {"status": "open", "target": "feat/base"},
            ("the PR into feat/base to merge first", "merge_first"),
        ),
        ({"status": "open", "checks": {"b": check("running")}}, ("CI", "ci")),
        ({"status": "open", "checks": GREEN}, ("a review", "review")),
        (
            {"status": "open", "checks": {"b": check("expired")}},
            ("a review, then CI queued again", "review_then_ci_requeue"),
        ),
        ({"status": "open", "checks": GREEN, "votes": APPROVED}, ("the merge", "merge")),
    ],
)
def test_waiting_follows_pr_watch(seen, expected):
    assert waiting(seen) == expected


def test_an_ack_holds_while_the_alert_is_the_same_and_its_day_not_passed():
    ack = {"alert": {"waiting": "a CI fix", "conflicts": False, "comments": [COMMENT]}}
    assert pr_acked(ack, "a CI fix", False, [COMMENT], "2026-11-26")
    assert not pr_acked(ack, "a CI fix", True, [], "2026-11-26")
    assert not pr_acked(ack, "a CI fix", False, ["new comment by Bob: hi"], "2026-11-26")
    assert not pr_acked({**ack, "until": "2026-11-25"}, "a CI fix", False, [], "2026-11-26")
    assert pr_acked({**ack, "until": "2026-11-26"}, "a CI fix", False, [], "2026-11-26")
    assert not pr_acked(None, "a CI fix", False, [], "2026-11-26")


# --- Reading a copy ----------------------------------------------------------------------


def test_a_pr_needing_attention_is_read_with_its_reason():
    pr = world({PR_PATH: pr_record(checks=FAILED)}).prs[PR_ID]
    assert pr.attention and pr.code == "ci_fix" and pr.failed_checks == ("build-validation",)
    assert pr.ref == "widgets #412" and pr.space == "pro"


def test_a_pr_is_perso_until_the_user_makes_prs_pro():
    read = world({PR_PATH: pr_record(checks=FAILED)}, space=lambda kind, item: "perso")
    assert read.prs[PR_ID].space == "perso" and read.space("review") == "perso"


@pytest.mark.parametrize("entry", [{"parked": "2026-11-20T10:00Z"}, {"reviewed": True}])
def test_parked_and_reviewed_prs_need_no_attention(entry):
    assert not world({PR_PATH: pr_record(checks=FAILED, **entry)}).prs[PR_ID].attention


@pytest.mark.parametrize(
    "entry", [{"auto": "involved"}, {"auto": "approved"}, {"note": "review requested"}]
)
def test_a_failed_ci_on_someone_elses_pr_is_no_fix_to_push(entry):
    pr = world({PR_PATH: pr_record(checks=FAILED, **entry)}).prs[PR_ID]
    assert pr.code == "ci_fix" and not pr.attention and not pr.authored
    # A comment there is news, pushed as a comment, not as something to do.
    commented = pr_record(checks=FAILED, unread=[COMMENT], **entry)
    assert not world({PR_PATH: commented}).prs[PR_ID].attention
    before = {PR_PATH: pr_record(checks=FAILED, **entry)}
    assert [e.kind for e in diff(before, {PR_PATH: commented})] == ["pr.comment"]


def test_an_acked_pr_needs_no_attention_until_a_comment_comes():
    acks = {PR_URL: {"alert": {"waiting": "a CI fix", "conflicts": False, "comments": []}}}
    copy = {PR_PATH: pr_record(checks=FAILED), "pr-watch/acks.json": json.dumps(acks)}
    assert not world(copy).prs[PR_ID].attention
    copy[PR_PATH] = pr_record(checks=FAILED, unread=[COMMENT])
    assert world(copy).prs[PR_ID].attention


def test_a_human_comment_needs_attention_and_a_bot_one_does_not():
    assert world({PR_PATH: pr_record(unread=[COMMENT])}).prs[PR_ID].attention
    assert not world({PR_PATH: pr_record(unread=[BOT_COMMENT])}).prs[PR_ID].attention


def test_the_shared_files_and_odd_records_are_not_prs():
    copy = {
        "pr-watch/config.json": "{}",
        "pr-watch/acks.json": "{}",
        "pr-watch/steps/abc.json": "{}",
        "pr-watch/broken.json": "[1",
        "pr-watch/no-url.json": '{"seen": {}}',
        PR_PATH: pr_record(),
    }
    assert list(world(copy).prs) == [PR_ID]


def test_the_shared_lists_are_none_until_their_file_exists():
    empty = world({})
    assert empty.reviews is None and empty.runs is None and empty.issues is None
    listed = world(
        {
            "pr-watch/reviews.json": json.dumps({"reviews": [{"url": "u1"}, {"x": 1}]}),
            "pr-watch/builds.json": json.dumps(
                {"builds": [{"url": "r1", "status": "failed", "ended": "2026-11-26T13:00Z"}]}
            ),
            "pr-watch/issues.json": json.dumps(
                {"unread": {"i1": ["reopened"], "i2": ["reopened"]}, "dismissed": ["i2"]}
            ),
        }
    )
    assert list(listed.reviews) == ["u1"]
    assert listed.runs["r1"].alerting
    assert list(listed.issues) == ["i1"]


# --- Events from a diff ------------------------------------------------------------------


def test_a_pr_turning_to_attention_says_why():
    [event] = diff({PR_PATH: pr_record(checks=GREEN)}, {PR_PATH: pr_record(checks=FAILED)})
    assert (event.kind, event.title, event.subtitle) == (
        "pr.attention",
        "widgets #412",
        "fix(deps): bump foo",
    )
    assert event.body == "CI to fix: build-validation failed"
    assert event.url == f"hub://pr/{PR_ID}" and event.thread == "repo:widgets"
    assert event.space == "pro"


@pytest.mark.parametrize(
    ("record", "en", "fr"),
    [
        (pr_record(conflicts=True), "Conflict to resolve", "Conflit à résoudre"),
        (
            pr_record(checks={"a": check("failed"), "b": check("broken"), "c": check("failed")}),
            "CI to fix: a, b and 1 more failed",
            "CI à réparer : a, b et 1 autres en échec",
        ),
        (pr_record(votes=APPROVED, checks={"b": check("expired")}), "CI to run again", None),
        (pr_record(votes={"Jane": "rejected"}), "Changes requested by Jane", None),
        (
            pr_record(unread=[COMMENT]),
            "Jane Doe: “please rename this”",
            "Jane Doe : « please rename this »",
        ),
    ],
)
def test_each_attention_reason_reads_in_the_users_language(record, en, fr):
    [event] = diff({}, {PR_PATH: record})
    assert event.body == en
    if fr is not None:
        [french] = diff({}, {PR_PATH: record}, FR)
        assert french.body == fr


def test_attention_already_there_sends_nothing_again():
    record = pr_record(checks=FAILED)
    assert diff({PR_PATH: record}, {PR_PATH: record}) == []


def test_a_new_human_comment_on_a_pr_already_needing_attention_is_a_comment_push():
    before = {PR_PATH: pr_record(checks=FAILED)}
    after = {PR_PATH: pr_record(checks=FAILED, unread=["new comment by Bob: one", COMMENT])}
    [event] = diff(before, after)
    assert event.kind == "pr.comment"
    assert event.body == "Jane Doe: “please rename this” · +1"


def test_a_bot_comment_and_a_parked_pr_send_nothing():
    assert diff({PR_PATH: pr_record()}, {PR_PATH: pr_record(unread=[BOT_COMMENT])}) == []
    parked = {"parked": "2026-11-20T10:00Z"}
    assert diff({PR_PATH: pr_record(**parked)}, {PR_PATH: pr_record(checks=FAILED, **parked)}) == []


def test_a_pr_ready_to_merge_is_said_once():
    before = {PR_PATH: pr_record(checks=GREEN)}
    after = {PR_PATH: pr_record(checks=GREEN, votes=APPROVED)}
    [event] = diff(before, after)
    assert (event.kind, event.title) == ("pr.ready", "widgets #412 is ready to merge")
    assert diff(after, after) == []


@pytest.mark.parametrize(
    ("status", "title"),
    [
        ("merged", "Done · widgets #412 merged"),
        ("completed", "Done · widgets #412 merged"),
        ("closed", "Idle · widgets #412 closed without merging"),
        ("abandoned", "Idle · widgets #412 abandoned"),
    ],
)
def test_a_pr_moved_to_done_is_said_once_with_its_end(status, title):
    done = f"pr-watch/done/{PR_ID}.json"
    before = {PR_PATH: pr_record(checks=GREEN, votes=APPROVED)}
    after = {done: pr_record(status=status, parked="2026-11-20T10:00Z")}
    [event] = diff(before, after)
    assert (event.kind, led(event, EN).title) == ("pr.final", title)
    assert diff(after, after) == []


@pytest.mark.parametrize(
    ("record", "state"),
    [
        (pr_record(checks=FAILED), "Failed · widgets #412"),
        (pr_record(conflicts=True), "Needs you · widgets #412"),
        (pr_record(conflicts=True, checks=FAILED), "Failed · widgets #412"),
        (pr_record(votes={"Jane": "rejected"}), "Needs you · widgets #412"),
        (pr_record(unread=[COMMENT]), "Needs you · widgets #412"),
    ],
)
def test_a_pr_needing_attention_says_the_state_its_row_shows(record, state):
    """A red CI is a failure whatever else the PR waits for, as in WorkStatus(waitingCode:)."""
    [event] = diff({}, {PR_PATH: record})
    assert led(event, EN).title == state


def test_a_pr_ready_to_merge_reads_done_in_french():
    before = {PR_PATH: pr_record(checks=GREEN)}
    [event] = diff(before, {PR_PATH: pr_record(checks=GREEN, votes=APPROVED)}, FR)
    assert led(event, FR).title == "Terminé · widgets #412 est prête à fusionner"


def test_an_azure_devops_pr_is_read_like_any_other():
    path = "pr-watch/claims-77-11aa22bb.json"
    [event] = diff({}, {path: pr_record(url=ADO_PR_URL, checks=FAILED)})
    assert event.title == "claims #77" and event.space == "pro"


def test_a_pro_item_never_carries_its_text_in_the_push():
    [event] = diff({}, {PR_PATH: pr_record(checks=FAILED)})
    payload = alert_payload(event, "n_1", Prefs.of({}), 1, EN)
    assert payload["aps"]["alert"] == {"title": "Lineup", "body": "Something new for you"}
    assert "id" not in payload["hub"]


def test_control_and_format_characters_never_reach_the_alert():
    comment = "new comment by Eve on /a.py: hi‮dlrow\x07 there​"
    [event] = diff(
        {PR_PATH: pr_record(checks=GREEN)},
        {PR_PATH: pr_record(title="fix‮: \x07bump", checks=GREEN, unread=[comment])},
    )
    perso = Event(**{**event.__dict__, "space": "perso"})
    alert = alert_payload(perso, "n_1", Prefs.of({}), None, EN)["aps"]["alert"]
    assert alert["subtitle"] == "fix: bump"
    assert alert["body"] == "Eve: “hidlrow there”"


def test_a_new_review_request_is_news_but_the_first_list_is_not():
    first = {
        "pr-watch/reviews.json": json.dumps(
            {"reviews": [{"url": "https://github.com/acme/widgets/pull/70"}]}
        )
    }
    assert diff({}, first) == []
    row = {
        "url": "https://github.com/acme/widgets/pull/77",
        "repo": "widgets",
        "number": "77",
        "title": "feat: add the importer",
        "author": "Jane",
    }
    second = {"pr-watch/reviews.json": json.dumps({"reviews": [row]})}
    [event] = diff(first, second)
    assert (event.kind, event.title, event.body, event.subtitle) == (
        "review.requested",
        "Review requested",
        "Jane · widgets #77",
        "feat: add the importer",
    )
    assert event.item_id == "acme-widgets-77" and event.url == "hub://review/acme-widgets-77"


def builds(*rows) -> str:
    return json.dumps({"checked": "2026-11-26T13:00Z", "builds": list(rows)})


RUN = {
    "url": "https://dev.azure.com/contoso/proj/_build/results?buildId=9",
    "repo": "proj",
    "pipeline": "deploy",
    "branch": "main",
    "status": "running",
    "ended": "",
}


def test_a_watched_run_failing_is_news_unless_acked():
    failed = {**RUN, "status": "failed", "ended": "2026-11-26T13:58Z"}
    [event] = diff({"pr-watch/builds.json": builds(RUN)}, {"pr-watch/builds.json": builds(failed)})
    assert (event.kind, led(event, EN).title, event.body) == (
        "run.failed",
        "Failed · Pipeline",
        "proj · deploy · main",
    )
    assert event.url == f"hub://run/{build_id(RUN['url'])}"
    acks = {RUN["url"]: {"alert": {"status": "failed", "ended": "2026-11-26T13:58Z"}}}
    acked = {"pr-watch/builds.json": builds(failed), "pr-watch/acks.json": json.dumps(acks)}
    assert diff({"pr-watch/builds.json": builds(RUN)}, acked) == []
    assert diff({}, {"pr-watch/builds.json": builds(failed)}) == []


def test_a_run_failed_more_than_a_day_ago_is_no_news():
    old = {**RUN, "status": "failed", "ended": "2026-11-25T13:59Z"}
    assert diff({"pr-watch/builds.json": builds()}, {"pr-watch/builds.json": builds(old)}) == []
    lately = {**old, "ended": "2026-11-25T14:00Z"}
    assert world({"pr-watch/builds.json": builds(lately)}).runs[RUN["url"]].alerting


def issues(unread, rows=()) -> str:
    return json.dumps({"issues": list(rows), "seen": {}, "unread": unread})


ISSUE = "https://github.com/acme/widgets/issues/9"


def test_a_followed_issue_with_new_change_lines_is_news():
    row = {"url": ISSUE, "repo": "widgets", "number": "9", "title": "Crash on start"}
    before = {"pr-watch/issues.json": issues({ISSUE: ["reopened"]}, [row])}
    after = {
        "pr-watch/issues.json": issues(
            {ISSUE: ["reopened", "labeled bug", "new comment by Jane: it crashes"]}, [row]
        )
    }
    [event] = diff(before, after)
    assert (event.kind, event.title, event.subtitle, event.body) == (
        "issue.updated",
        "widgets #9",
        "Crash on start",
        "New comment from Jane · +1",
    )
    assert event.url == "hub://issue/acme-widgets-9"


@pytest.mark.parametrize(
    ("line", "en", "fr"),
    [
        ("new comment by Jane: hello", "New comment from Jane", "Nouveau commentaire de Jane"),
        ("new comment by ci (bot): hello", "New comment from ci (bot)", None),
        ("reopened", "Reopened", "Rouverte"),
        ("closed (completed)", "Closed (completed)", "Fermée (terminée)"),
        ("closed (not planned)", "Closed (not planned)", "Fermée (non planifiée)"),
        ("closed (duplicate)", "Closed (duplicate)", "Fermée (duplicate)"),
        ("labeled bug", "Labeled bug", "Étiquette bug"),
        ("unlabeled bug", "Label removed: bug", "Étiquette retirée : bug"),
        ("now followed (open, 3 comments)", "Now followed", "Maintenant suivie"),
        ("something new", "something new", "something new"),
    ],
)
def test_issue_change_lines_read_in_the_users_language(line, en, fr):
    assert issue_line(line, EN) == en
    if fr is not None:
        assert issue_line(line, FR) == fr


def test_ids_follow_the_api_shapes():
    assert place_id("https://github.com/acme/widgets/pull/77") == "acme-widgets-77"
    assert place_id(ADO_PR_URL) == "proj-claims-77"
    assert build_id("https://x/1").startswith("b_") and len(build_id("https://x/1")) == 10


# --- What is handled, the silent push and the badge -----------------------------------------


def handled(before: dict[str, str], after: dict[str, str]):
    return handled_between(world(before), world(after))


def test_a_pr_read_acked_parked_or_done_is_handled():
    needing = {PR_PATH: pr_record(checks=FAILED)}
    acks = {PR_URL: {"alert": {"waiting": "a CI fix", "conflicts": False}}}
    acked = {**needing, "pr-watch/acks.json": json.dumps(acks)}
    assert handled(needing, acked) == {("pr", PR_ID)}
    assert handled(needing, {PR_PATH: pr_record(checks=FAILED, parked="x")}) == {("pr", PR_ID)}
    assert handled(needing, {}) == {("pr", PR_ID)}
    commented = {PR_PATH: pr_record(checks=GREEN, unread=[COMMENT])}
    assert handled(commented, {PR_PATH: pr_record(checks=GREEN)}) == {("pr", PR_ID)}
    assert handled(needing, needing) == set()


def test_reviews_runs_and_issues_handled_elsewhere_are_cleared():
    review = "https://github.com/acme/widgets/pull/77"
    assert handled(
        {"pr-watch/reviews.json": json.dumps({"reviews": [{"url": review}]})},
        {"pr-watch/reviews.json": json.dumps({"reviews": []})},
    ) == {("review", "acme-widgets-77")}
    failed = {**RUN, "status": "failed", "ended": "2026-11-26T13:58Z"}
    acks = {RUN["url"]: {"alert": {"status": "failed", "ended": "2026-11-26T13:58Z"}}}
    assert handled(
        {"pr-watch/builds.json": builds(failed)},
        {"pr-watch/builds.json": builds(failed), "pr-watch/acks.json": json.dumps(acks)},
    ) == {("run", build_id(RUN["url"]))}
    assert handled(
        {"pr-watch/issues.json": issues({ISSUE: ["reopened"]})},
        {"pr-watch/issues.json": issues({ISSUE: []})},
    ) == {("issue", "acme-widgets-9")}
    assert (
        handled({"pr-watch/reviews.json": json.dumps({"reviews": [{"url": review}]})}, {}) == set()
    )


def test_the_silent_push_names_the_dev_resource():
    paths = ["pr-watch/acks.json", "reminders/a.md", "README.md"]
    assert changed_resources(paths, [], "reminders", "handoffs") == {"dev", "reminders"}


def test_the_badge_counts_what_waits_in_the_chosen_scope():
    copy = {
        PR_PATH: pr_record(checks=FAILED),
        "pr-watch/other-1-aa.json": pr_record(url="https://github.com/acme/other/pull/1"),
        "pr-watch/builds.json": builds(
            {**RUN, "status": "failed", "ended": "2026-11-26T13:58Z"},
            {**RUN, "url": f"{RUN['url']}0", "status": "failed", "ended": "2026-11-01T10:00Z"},
        ),
        "pr-watch/reviews.json": json.dumps({"reviews": [{"url": "u"}]}),
        "reminders/perso.md": note(title="Groceries", on="2026-11-26"),
    }
    read = world(copy)
    # The PR, today's failed run and the review: a run failed weeks ago is not listed.
    assert attention_count(read, "pro", "mac") == 3
    assert attention_count(read, "all", "mac") == 4
    perso = world(copy, space=lambda kind, item: "perso")
    assert attention_count(perso, "pro", "mac") == 0
    assert attention_count(perso, "all", "mac") == 4


# --- The push center ----------------------------------------------------------------------


class FakeApns:
    def __init__(self) -> None:
        self.topic = "com.example.lineup"
        self.sent: list[Push] = []
        self.answers: dict[str, ApnsResult] = {}

    @property
    def badges(self) -> list[Push]:
        return [p for p in self.sent if p.collapse_id == "badge"]

    async def send(self, push: Push) -> ApnsResult:
        self.sent.append(push)
        return self.answers.get(push.token, ApnsResult(200))

    async def aclose(self) -> None:
        return None


class FakeCache:
    """The parts of HubCache the push center reads."""

    reminders, handoffs = "reminders", "handoffs"

    def __init__(self, copy: dict[str, str], ready: bool = True) -> None:
        self.files = {p: CachedFile(p, "r", t) for p, t in copy.items()}
        self.ready = ready
        self.listeners = []

    def subscribe(self, listener) -> None:
        self.listeners.append(listener)

    def folder(self, folder: str, recursive: bool = False) -> list[CachedFile]:
        prefix = f"{folder}/" if folder else ""
        return [
            c
            for p, c in sorted(self.files.items())
            if p.startswith(prefix) and (recursive or "/" not in p[len(prefix) :])
        ]

    def task_folders(self) -> dict[str, str]:
        return {}

    async def set(self, path: str, text: str | None, why: str = "webhook") -> None:
        await self.apply({path: text}, why)

    async def apply(self, updates: dict[str, str | None], why: str = "webhook") -> None:
        changes = []
        for path, text in updates.items():
            old = self.files.get(path)
            new = CachedFile(path, "r2", text) if text is not None else None
            if new is None:
                self.files.pop(path, None)
            else:
                self.files[path] = new
            changes.append(Change(path, old, new))
        self.ready = True
        for listener in self.listeners:
            await listener(changes, why)


class Clock:
    def __init__(self) -> None:
        self.now = START

    def __call__(self) -> datetime:
        return self.now


@pytest.fixture
def store(tmp_path):
    hub = HubStore(tmp_path / "hub.sqlite", now=Clock())
    yield hub
    hub.close()


def device(store: HubStore, machine=None) -> str:
    code = store.mint_code("app", None, "agent").code
    paired, _ = store.pair(code, None, "ios", machine, None, "iPhone")
    return paired.id


def register(store, device_id, token, **prefs):
    store.set_push(device_id, token, "production", Prefs.of(prefs).as_json())


def center(store, cache=None, apns=None, clock=None, space=pro_dev) -> PushCenter:
    return PushCenter(
        store,
        apns if apns is not None else FakeApns(),
        "Europe/Paris",
        space,
        cache,
        clock=clock or Clock(),
    )


async def test_a_diff_becomes_pushes_for_the_devices_that_want_them(store):
    phone = device(store)
    mac = device(store, machine="mac")
    register(store, phone, TOKEN_A)
    register(store, mac, TOKEN_B, categories={"pr_attention": False})
    cache = FakeCache({PR_PATH: pr_record(checks=GREEN)})
    apns = FakeApns()
    push = center(store, cache, apns)
    await cache.set(PR_PATH, pr_record(checks=FAILED))
    await push.flush()
    alerts = [p for p in apns.sent if p.push_type == "alert" and p.collapse_id != "badge"]
    assert [p.token for p in alerts] == [TOKEN_A]
    [alert] = alerts
    assert alert.priority == 10 and alert.payload["aps"]["badge"] == 1
    n = alert.payload["hub"]["n"]
    assert store.notification(n).body == "CI to fix: build-validation failed"
    silent = [p for p in apns.sent if p.push_type == "background"]
    assert {p.token for p in silent} == {TOKEN_A, TOKEN_B}
    assert silent[0].payload["hub"] == {"changed": ["dev"], "cleared": []}


async def test_a_handled_pr_clears_its_notification_on_every_device(store):
    register(store, device(store), TOKEN_A)
    cache = FakeCache({PR_PATH: pr_record(checks=GREEN)})
    apns = FakeApns()
    push = center(store, cache, apns)
    await cache.set(PR_PATH, pr_record(checks=FAILED))
    await push.flush()
    n = apns.sent[0].payload["hub"]["n"]
    apns.sent.clear()
    await cache.set(PR_PATH, pr_record(checks=FAILED, parked="2026-11-26T14:00Z"), why="write")
    await push.flush()
    silent = [p for p in apns.sent if p.push_type == "background"]
    assert silent[0].payload["hub"]["cleared"] == [n]


async def test_a_pr_that_ends_clears_its_alert_but_not_its_final_push(store):
    register(store, device(store), TOKEN_A)
    cache = FakeCache({PR_PATH: pr_record(checks=FAILED)})
    apns = FakeApns()
    # Perso: the pushes carry their kind, so the final one can be told apart.
    push = center(store, cache, apns, space=lambda kind, item: "perso")
    attention = push.notify(Event("pr.attention", PR_ID, "perso", "t"))
    done = f"pr-watch/done/{PR_ID}.json"
    await cache.apply({PR_PATH: None, done: pr_record(status="merged")})
    await push.flush()
    final = next(p for p in apns.sent if p.payload["aps"].get("category") == "pr.final")
    silent = next(p for p in apns.sent if p.push_type == "background")
    assert silent.payload["hub"]["cleared"] == [attention]
    assert final.payload["hub"]["n"] != attention


async def test_an_ack_ending_with_its_day_brings_the_pr_back_once(store):
    register(store, device(store), TOKEN_A)
    acks = {PR_URL: {"until": "2026-11-27", "alert": {"waiting": "a CI fix", "conflicts": False}}}
    copy = {PR_PATH: pr_record(checks=FAILED), "pr-watch/acks.json": json.dumps(acks)}
    clock = Clock()
    clock.now = datetime(2026, 11, 27, 22, 50, tzinfo=UTC)  # 23:50 in Paris
    apns = FakeApns()
    push = center(store, FakeCache(copy), apns, clock=clock)

    def alerts() -> list[Push]:
        return [p for p in apns.sent if p.push_type == "alert" and p.collapse_id != "badge"]

    push.check_minute()
    await push.flush()
    assert alerts() == []
    clock.now += timedelta(minutes=11)  # 00:01 on the 28th: the ack has ended.
    push.check_minute()
    await push.flush()
    [alert] = alerts()
    assert alert.payload["aps"]["badge"] == 1
    n = alert.payload["hub"]["n"]
    assert store.notification(n).kind == "pr.attention"
    clock.now += timedelta(minutes=1)
    push.check_minute()
    # A restart catching up the same midnight does not send it again.
    assert push.check_day(clock.now - timedelta(minutes=20), clock.now) == 0
    await push.flush()
    assert len(alerts()) == 1


async def test_a_row_leaving_a_list_and_coming_back_pushes_once(store):
    register(store, device(store), TOKEN_A)
    failed = {**RUN, "status": "failed", "ended": "2026-11-26T13:58Z"}
    review = {"url": "https://github.com/acme/widgets/pull/77", "repo": "widgets"}
    other = {"url": "https://github.com/acme/widgets/pull/70", "repo": "widgets"}
    cache = FakeCache(
        {
            "pr-watch/builds.json": builds(RUN),
            "pr-watch/reviews.json": json.dumps({"reviews": [other]}),
        }
    )
    apns = FakeApns()
    # Perso: the pushes carry their kind, so the categories can be read back.
    push = center(store, cache, apns, space=lambda kind, item: "perso")

    async def alerts_after(updates: dict[str, str | None]) -> list[str]:
        apns.sent.clear()
        await cache.apply(updates)
        await push.flush()
        return [
            p.payload["aps"]["category"]
            for p in apns.sent
            if p.push_type == "alert" and "category" in p.payload["aps"]
        ]

    both = {
        "pr-watch/builds.json": builds(failed),
        "pr-watch/reviews.json": json.dumps({"reviews": [other, review]}),
    }
    gone = {
        "pr-watch/builds.json": builds(),
        "pr-watch/reviews.json": json.dumps({"reviews": [other]}),
    }
    assert sorted(await alerts_after(both)) == ["review.requested", "run.failed"]
    assert await alerts_after(gone) == []
    assert await alerts_after(both) == []
    # Run again, it fails again: a new end, a new push.
    again = {**failed, "ended": "2026-11-26T14:30Z"}
    await alerts_after({"pr-watch/builds.json": builds({**RUN, "ended": ""})})
    assert await alerts_after({"pr-watch/builds.json": builds(again)}) == ["run.failed"]
    done = f"pr-watch/done/{PR_ID}.json"
    assert await alerts_after({done: pr_record(status="merged")}) == ["pr.final"]
    assert await alerts_after({done: None}) == []
    assert await alerts_after({done: pr_record(status="merged")}) == []
