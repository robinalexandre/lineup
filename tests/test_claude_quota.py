"""A session's estimated share of the plan's windows (claude_quota): each rise between two
readings split across the responses written in between, by list price."""

from datetime import UTC, datetime, timedelta

import pytest

from lineup_agent import claude_prices
from lineup_agent.claude_quota import Point, Response, covering, intervals, shares

T = datetime(2026, 12, 10, 9, 0, tzinfo=UTC)
RESETS = T + timedelta(hours=3)  # A 5-hour period that began at T - 2 h.


def minutes(n: float) -> datetime:
    return T + timedelta(minutes=n)


def point(at, used, machine="mac", window="five_hour", resets=RESETS) -> Point:
    return Point(machine, window, resets, used, minutes(at))


def response(session, at, weight=1.0, machine="mac", key=None) -> Response:
    when = None if at is None else minutes(at)
    return Response(session, key or f"{session}-{at}", machine, when, weight)


def split(points, responses, partial=None, since=None):
    timeline = intervals(points, since or {})
    sessions = partial or {r.session_id: False for r in responses}
    return shares(timeline, responses, responses, sessions)


def test_concurrent_sessions_split_a_rise_by_their_weight():
    found = split(
        [point(0, 10), point(30, 14)],
        [response("a", 10, weight=3), response("b", 20, weight=1)],
    )
    assert found["a"]["five_hour"] == {"share": pytest.approx(3.0), "partial": False}
    assert found["b"]["five_hour"] == {"share": pytest.approx(1.0), "partial": False}


def test_a_session_sums_its_parts_over_several_rises():
    found = split(
        [point(0, 10), point(10, 12), point(20, 16)],
        [response("a", 5), response("a", 15), response("b", 15)],
    )
    assert found["a"]["five_hour"]["share"] == pytest.approx(2 + 2)
    assert found["b"]["five_hour"]["share"] == pytest.approx(2)


def test_opus_weighs_more_than_haiku():
    tokens = claude_prices.Tokens(input=1_000, output=1_000)
    opus = claude_prices.weight("claude-opus-5-5", tokens)
    haiku = claude_prices.weight("claude-haiku-4-5", tokens)
    assert opus > haiku > 0
    # A model with no price still weighs something, as a mid-range one.
    assert claude_prices.weight("claude-opus-9-9", tokens) > 0
    assert claude_prices.weight("claude-opus-5-5", claude_prices.Tokens()) == 0


def test_the_first_reading_is_only_a_baseline_when_nothing_reported_before_the_period():
    # The machine's first reading ever is at 0, after the period began: the 10 % already
    # used before it belongs to nobody known.
    found = split([point(0, 10), point(30, 12)], [response("early", -30), response("a", 10)])
    assert found["early"] is None
    assert found["a"]["five_hour"]["share"] == pytest.approx(2)


def test_a_period_starts_empty_when_the_machine_was_already_reporting():
    since = {"mac": T - timedelta(days=3)}
    found = split(
        [point(0, 10), point(30, 12)], [response("early", -30), response("a", 10)], since=since
    )
    assert found["early"]["five_hour"]["share"] == pytest.approx(10)
    assert found["a"]["five_hour"]["share"] == pytest.approx(2)


def test_a_window_reset_in_the_middle_starts_a_new_period():
    since = {"mac": T - timedelta(days=3)}
    later = RESETS + timedelta(hours=5)
    readings = [
        point(0, 10),
        point(60, 40),
        # The window reset at RESETS (180 min); the next one began then, from 0.
        point(200, 5, resets=later),
        point(230, 8, resets=later),
    ]
    found = split(
        readings,
        [response("old", 30), response("new", 190), response("new", 220, key="n2")],
        since=since,
    )
    assert found["old"]["five_hour"]["share"] == pytest.approx(30)
    # 5 from the new period's start to its first reading, then 3: never 40 - 5 < 0.
    assert found["new"]["five_hour"]["share"] == pytest.approx(5 + 3)


def test_missing_readings_spread_the_rise_over_the_whole_gap():
    found = split(
        [point(0, 10), point(120, 16)],
        [response("a", 10), response("b", 100), response("b", 110, key="b2")],
    )
    assert found["a"]["five_hour"]["share"] == pytest.approx(2)
    assert found["b"]["five_hour"]["share"] == pytest.approx(4)


def test_a_response_after_the_last_reading_makes_the_share_partial():
    found = split([point(0, 10), point(30, 12)], [response("a", 10), response("a", 40)])
    assert found["a"]["five_hour"] == {"share": pytest.approx(2), "partial": True}


def test_no_reading_around_a_session_is_no_share_not_zero():
    found = split([point(0, 10), point(30, 12)], [response("a", 10), response("late", 90)])
    assert found["late"] is None


def test_a_covered_session_with_no_rise_shares_zero():
    found = split([point(0, 10), point(30, 10)], [response("a", 10)])
    assert found["a"]["five_hour"]["share"] == 0


def test_partial_counts_make_the_share_partial():
    responses = [response("a", 10)]
    found = split([point(0, 10), point(30, 12)], responses, partial={"a": True})
    assert found["a"]["five_hour"]["partial"] is True


def test_a_lower_reading_from_another_computer_adds_nothing():
    readings = [point(0, 10), point(10, 14), point(12, 13, machine="pc"), point(20, 15)]
    found = split(readings, [response("a", 5), response("b", 15, machine="pc")])
    assert found["a"]["five_hour"]["share"] == pytest.approx(4)
    assert found["b"]["five_hour"]["share"] == pytest.approx(1)


def test_two_computers_on_one_account_share_its_rises():
    readings = [point(0, 10), point(30, 14, machine="pc")]
    found = split(readings, [response("a", 10, weight=1), response("b", 20, machine="pc")])
    assert found["a"]["five_hour"]["share"] == pytest.approx(2)
    assert found["b"]["five_hour"]["share"] == pytest.approx(2)


def test_another_account_never_takes_a_share():
    # The work laptop is on another account: its own reset time, its own rises.
    other = RESETS + timedelta(hours=2)
    readings = [
        point(0, 10),
        point(30, 14),
        point(0, 50, machine="work", resets=other),
        point(30, 51, machine="work", resets=other),
    ]
    found = split(readings, [response("a", 10), response("w", 10, machine="work")])
    assert found["a"]["five_hour"]["share"] == pytest.approx(4)
    assert found["w"]["five_hour"]["share"] == pytest.approx(1)


def test_each_window_is_split_on_its_own():
    week = RESETS + timedelta(days=4)
    readings = [
        point(0, 10),
        point(30, 14),
        point(0, 30, window="seven_day", resets=week),
        point(30, 31, window="seven_day", resets=week),
    ]
    found = split(readings, [response("a", 10)])
    assert found["a"]["five_hour"]["share"] == pytest.approx(4)
    assert found["a"]["seven_day"]["share"] == pytest.approx(1)


def test_a_response_with_no_time_is_never_covered():
    found = split([point(0, 10), point(30, 12)], [response("a", 10), response("a", None)])
    assert found["a"]["five_hour"] == {"share": pytest.approx(2), "partial": True}


def test_covering_merges_the_spans_the_responses_need():
    timeline = intervals([point(0, 1), point(10, 2), point(20, 3), point(60, 4)], {})
    spans = covering(timeline, [response("a", 5), response("a", 15)])
    assert spans == [(minutes(0), minutes(20))]
