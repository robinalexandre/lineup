"""What the coding agents did, per week, computer and repository (docs/hub-api.md §8.27, feature
``sessions_stats``): the agent's working time, the sessions started from the app and the pull
requests the agents opened.

Nothing new is uploaded: every figure is counted from what the hub already keeps (the sessions'
messages and their times, the commands the app queued, the pull requests the transcripts
linked). The queries are bounded to the weeks asked for. A repository named under a rule that
makes it confidential (the user's Pro space) is left out unless the request's space includes it.
"""

from __future__ import annotations

import json
from datetime import UTC, date, datetime, timedelta
from typing import Annotated, Any

from fastapi import APIRouter, Depends, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent.hub import ROUTE, require_device, respond
from lineup_agent.hub_sessions import SPACES, SessionStore, _query_choice, _query_int, session_store
from lineup_agent.hub_store import Device, iso

router = APIRouter(prefix=ROUTE, include_in_schema=False)
AppDevice = Annotated[Device, Depends(require_device("app"))]

# A gap between two messages of a session longer than this is the user's or the machine's idle
# time, not the agent's: it counts for nothing.
IDLE_GAP = 600
DEFAULT_WEEKS = 8
MAX_WEEKS = 26
MAX_REPOS = 20
MAX_PR_ROWS = 20_000
NO_REPO = None

_GAPS = """
WITH recent AS (
    SELECT id, machine, repo FROM sessions WHERE last_at >= :since
),
gaps AS (
    SELECT r.machine AS machine, r.repo AS repo, m.role AS role, m.ts AS ts,
           (julianday(m.ts) - julianday(
               LAG(m.ts) OVER (PARTITION BY m.session_id ORDER BY m.line)
           )) * 86400.0 AS gap
    FROM recent r
    JOIN messages m ON m.session_id = r.id AND m.stream = 'main' AND m.ts IS NOT NULL
)
SELECT machine, repo, date(ts, 'weekday 0', '-6 days') AS week, SUM(gap) AS seconds
FROM gaps
WHERE role IN ('assistant', 'tool') AND gap > 0 AND gap <= :idle AND ts >= :since
GROUP BY machine, repo, week
"""

_STARTS = """
SELECT rc.machine AS machine, COALESCE(s.repo, rc.repo) AS repo,
       date(rc.started_at, 'weekday 0', '-6 days') AS week,
       COUNT(DISTINCT rc.session_id) AS sessions
FROM remote_commands rc LEFT JOIN sessions s ON s.id = rc.session_id
WHERE rc.kind = 'start' AND rc.started_at IS NOT NULL AND rc.started_at >= :since
GROUP BY rc.machine, COALESCE(s.repo, rc.repo), week
"""

_PRS = """
SELECT machine, repo, date(started_at, 'weekday 0', '-6 days') AS week, prs
FROM sessions WHERE started_at >= :since AND prs != '[]'
ORDER BY started_at LIMIT :limit
"""


def monday_of(day: date) -> date:
    return day - timedelta(days=day.weekday())


def collect(store: SessionStore, since: datetime) -> dict[tuple[str, str | None, str], list[float]]:
    """``{(machine, repo, week): [agent seconds, sessions started, pull requests]}`` for every
    week from ``since`` (a Monday, UTC)."""
    stamp = iso(since)
    found: dict[tuple[str, str | None, str], list[float]] = {}

    def row(machine: str, repo: str | None, week: str) -> list[float]:
        return found.setdefault((machine, repo, week), [0.0, 0.0, 0.0])

    with store.lock:
        gaps = store.db.execute(_GAPS, {"since": stamp, "idle": IDLE_GAP}).fetchall()
        starts = store.db.execute(_STARTS, {"since": stamp}).fetchall()
        prs = store.db.execute(_PRS, {"since": stamp, "limit": MAX_PR_ROWS}).fetchall()
    for item in gaps:
        row(item["machine"], item["repo"], item["week"])[0] += float(item["seconds"] or 0)
    for item in starts:
        row(item["machine"], item["repo"], item["week"])[1] += item["sessions"]
    # A pull request counts once, for the first session that linked it.
    seen: set[tuple[Any, Any]] = set()
    for item in prs:
        try:
            linked = json.loads(item["prs"])
        except ValueError:
            continue
        for pr in linked if isinstance(linked, list) else []:
            key = (pr.get("repo"), pr.get("number")) if isinstance(pr, dict) else None
            if key is None or key in seen:
                continue
            seen.add(key)
            row(item["machine"], item["repo"], item["week"])[2] += 1
    return found


def _space(app: Any, machine: str, repo: str | None) -> str:
    """The space of one repository on one computer under the user's rule set: Pro when there
    is no rule or it fails, so confidential work is never counted as Perso."""
    rule = getattr(app.state, "hub_space", None)
    if rule is None:
        return "pro"
    try:
        item = {"machine": machine, **({"repo": repo} if repo else {})}
        return "perso" if rule.space("session", item) == "perso" else "pro"
    except Exception:  # noqa: BLE001 (a rule that cannot judge keeps it Pro)
        return "pro"


def build(
    store: SessionStore,
    app: Any,
    weeks: int,
    space: str,
    now: datetime | None = None,
) -> dict[str, Any]:
    now = now or datetime.now(UTC)
    this_week = monday_of(now.date())
    first = this_week - timedelta(weeks=weeks - 1)
    since = datetime(first.year, first.month, first.day, tzinfo=UTC)
    counted = collect(store, since)
    spaces: dict[tuple[str, str | None], str] = {}
    by_week = {(first + timedelta(weeks=i)).isoformat(): [0.0, 0, 0] for i in range(weeks)}
    machines: dict[str, list[float]] = {}
    repos: dict[str | None, list[float]] = {}
    repo_space: dict[str | None, str] = {}
    for (machine, repo, week), (seconds, started, opened) in counted.items():
        if week not in by_week:
            continue
        kind = spaces.setdefault((machine, repo), _space(app, machine, repo))
        if space != "all" and kind != space:
            continue
        for bucket in (
            by_week[week],
            machines.setdefault(machine, [0.0, 0, 0]),
            repos.setdefault(repo, [0.0, 0, 0]),
        ):
            bucket[0] += seconds
            bucket[1] += started
            bucket[2] += opened
        repo_space[repo] = "pro" if "pro" in (repo_space.get(repo), kind) else "perso"

    def figures(values: list[float]) -> dict[str, int]:
        return {
            "agent_seconds": round(values[0]),
            "sessions": int(values[1]),
            "prs": int(values[2]),
        }

    ranked = sorted(repos.items(), key=lambda i: (-i[1][0], -i[1][1], str(i[0])))
    return {
        "since": iso(since),
        "weeks": [{"start": start, **figures(v)} for start, v in sorted(by_week.items())],
        "totals": figures([sum(v[i] for v in by_week.values()) for i in range(3)]),
        "machines": [
            {"machine": name, **figures(v)}
            for name, v in sorted(machines.items(), key=lambda i: (-i[1][0], i[0]))
        ],
        "repos": [
            {"repo": name, "space": repo_space[name], **figures(v)}
            for name, v in ranked[:MAX_REPOS]
        ],
        "repos_left": max(0, len(ranked) - MAX_REPOS),
        "idle_gap_seconds": IDLE_GAP,
        "space": space,
    }


@router.get("/sessions/stats")
async def get_stats(request: Request, _: AppDevice) -> Response:
    """The agent time, the sessions started from the app and the pull requests opened by
    sessions, per week, per computer and per repository, over the last ``weeks`` weeks
    (default 8, at most 26; weeks start on Monday, UTC). ``space`` leaves out what is not in
    that space (``all`` by default)."""
    store = session_store(request)
    weeks = _query_int(request, "weeks", DEFAULT_WEEKS, 1, MAX_WEEKS) or DEFAULT_WEEKS
    space = _query_choice(request, "space", SPACES, "all")
    found = await run_in_threadpool(build, store, request.app, weeks, space)
    return respond(request, found)
