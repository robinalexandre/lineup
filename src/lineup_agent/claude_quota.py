"""A coding session's estimated share of the Claude plan's windows (docs/sessions.md, "The
Claude plan and each session's cost"; API §8.3 ``usage.quota``).

The 5-hour and weekly windows belong to the account, not to a session: a computer only
ever reads how full each one is. A session's share is therefore attributed. Between two
readings of a window, its rise is split across the responses written in between on the
computers that read that window, in proportion to their list price
(``claude_prices.weight``), and each session sums the parts of its own responses.

- One period of a window is one reset time: readings whose ``resets_at`` agree within
  SAME_PERIOD are the same window of the same account, whichever computer read them.
  Computers on two accounts read different reset times, so they never share a rise.
- A period starts empty at its reset time minus its length when one of its computers was
  already reporting by then; otherwise its first reading is only where counting starts.
- Within a period the level only goes up: a reading below an earlier one (another computer
  that read a little before) adds nothing.
- A response that no interval covers (written before reporting started, or after the last
  reading) gets nothing in that window: its session shows no share there, or a partial one.
- Use outside these sessions (claude.ai, a computer without the uploader) rises the gauge
  too and lands on the sessions running then: the share is an estimate, and says so.
"""

from __future__ import annotations

import bisect
from collections import defaultdict
from collections.abc import Iterable, Iterator
from dataclasses import dataclass, replace
from datetime import datetime, timedelta
from typing import Any

WINDOWS = {"five_hour": timedelta(hours=5), "seven_day": timedelta(days=7)}
LONGEST_WINDOW = max(WINDOWS.values())
SAME_PERIOD = timedelta(hours=1)


@dataclass(frozen=True, slots=True)
class Point:
    """One reading of one window, as a computer sent it (API §8.6)."""

    machine: str
    window: str
    resets_at: datetime
    used: float
    observed_at: datetime


@dataclass(frozen=True, slots=True)
class Response:
    """One model response: its session, the computer it ran on, when it was written and
    its list price. ``key`` tells two responses of a session apart."""

    session_id: str
    key: str
    machine: str
    at: datetime | None
    weight: float


@dataclass(frozen=True, slots=True)
class Interval:
    """Between two readings of a window (``start`` excluded, ``end`` included), how much
    it rose, and the computers whose responses caused it."""

    window: str
    machines: frozenset[str]
    start: datetime
    end: datetime
    rise: float


def _periods(points: Iterable[Point]) -> Iterator[tuple[str, list[Point]]]:
    by_window: dict[str, list[Point]] = defaultdict(list)
    for point in points:
        if point.window in WINDOWS:
            by_window[point.window].append(point)
    for window, found in by_window.items():
        found.sort(key=lambda p: p.resets_at)
        group: list[Point] = []
        for point in found:
            if group and point.resets_at - group[0].resets_at > SAME_PERIOD:
                yield window, group
                group = []
            group.append(point)
        if group:
            yield window, group


def intervals(points: Iterable[Point], since: dict[str, datetime]) -> list[Interval]:
    """Every rise between two readings of a period. ``since``: per computer, its first
    reading ever, which says whether it was reporting when a period began."""
    found: list[Interval] = []
    for window, group in _periods(points):
        machines = frozenset(p.machine for p in group)
        start = min(p.resets_at for p in group) - WINDOWS[window]
        reporting = any(m in since and since[m] <= start for m in machines)
        level, last = (0.0, start) if reporting else (None, None)
        period: list[Interval] = []
        for point in sorted(group, key=lambda p: (p.observed_at, p.used)):
            if level is None or last is None:
                level, last = point.used, point.observed_at
                continue
            rise = max(0.0, point.used - level)
            if point.observed_at > last:
                period.append(Interval(window, machines, last, point.observed_at, rise))
                last = point.observed_at
            elif period and rise:
                period[-1] = replace(period[-1], rise=period[-1].rise + rise)
            level = max(level, point.used)
        found.extend(period)
    return found


def covering(
    timeline: Iterable[Interval], responses: Iterable[Response]
) -> list[tuple[datetime, datetime]]:
    """The spans of time, merged, of the intervals that hold one of ``responses``: every
    response written in them is needed to split their rises."""
    times = sorted(r.at for r in responses if r.at is not None)
    spans = []
    for interval in timeline:
        index = bisect.bisect_right(times, interval.start)
        if index < len(times) and times[index] <= interval.end:
            spans.append((interval.start, interval.end))
    merged: list[tuple[datetime, datetime]] = []
    for start, end in sorted(spans):
        if merged and start <= merged[-1][1]:
            merged[-1] = (merged[-1][0], max(end, merged[-1][1]))
        else:
            merged.append((start, end))
    return merged


def shares(
    timeline: Iterable[Interval],
    responses: Iterable[Response],
    own: Iterable[Response],
    partial: dict[str, bool],
) -> dict[str, dict[str, Any] | None]:
    """Per session of ``partial`` (its id to whether its counts are partial), its share of
    each window in percentage points, or None when no interval covers any of its
    responses. ``responses``: every response the intervals may hold, of any session;
    ``own``: all of the listed sessions' responses, which say whether a share is partial."""
    ordered = sorted((r for r in responses if r.at is not None), key=lambda r: r.at)
    times = [r.at for r in ordered]
    share: dict[tuple[str, str], float] = defaultdict(float)
    covered: dict[tuple[str, str], set[str]] = defaultdict(set)
    for interval in timeline:
        low = bisect.bisect_right(times, interval.start)
        high = bisect.bisect_right(times, interval.end)
        members = [r for r in ordered[low:high] if r.machine in interval.machines]
        total = sum(r.weight for r in members)
        for response in members:
            covered[(response.session_id, interval.window)].add(response.key)
            if total > 0 and interval.rise > 0:
                share[(response.session_id, interval.window)] += (
                    interval.rise * response.weight / total
                )
    counts: dict[str, int] = defaultdict(int)
    for response in own:
        counts[response.session_id] += 1
    found: dict[str, dict[str, Any] | None] = {}
    for session_id, counted_in_part in partial.items():
        windows = {}
        for window in WINDOWS:
            hits = covered.get((session_id, window))
            if not hits:
                continue
            windows[window] = {
                "share": round(share[(session_id, window)], 3),
                "partial": counted_in_part or len(hits) < counts[session_id],
            }
        found[session_id] = windows or None
    return found
