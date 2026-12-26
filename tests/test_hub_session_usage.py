"""Each session's tokens, estimated cost and edited lines (API §8.2, §8.3), and each
computer's plan limits (API §8.6)."""

from datetime import UTC, datetime, timedelta

import pytest

from lineup_agent import claude_prices
from lineup_agent.claude_prices import Tokens, estimate, normalize_model
from tests.test_hub_sessions import (
    BASE,
    SID,
    assert_error,
    bearer,
    get,
    pair,
    payload,
    prompt,
    reply,
    result,
    sid,
    tool,
)
from tests.test_hub_sessions import app_token as _app_token
from tests.test_hub_sessions import client as _client
from tests.test_hub_sessions import env as _env
from tests.test_hub_sessions import uploader as _uploader

env, client, uploader, app_token = _env, _client, _uploader, _app_token


def usage(line, key, model="claude-opus-5-5", at=None, **counts):
    entry = {
        "line": line,
        "id": key,
        "model": model,
        "input": counts.get("input", 0),
        "output": counts.get("output", 0),
        "cache_read": counts.get("cache_read", 0),
        "cache_write": counts.get("cache_write", 0),
        "cache_write_1h": counts.get("cache_write_1h", 0),
    }
    if at is not None:
        entry["at"] = at
    return entry


def counted(
    client, token, messages, *, from_line=0, to_line=None, usage=(), edits=(), reset=False, **extra
):
    body = payload(messages, from_line, to_line, **extra)
    body["counts"] = True
    if reset:
        body["reset"] = True
    body["usage"] = list(usage)
    body["edits"] = list(edits)
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(token))
    assert answer.status_code == 200, answer.text
    return answer.json()


def summary(client, token, session_id=SID) -> dict:
    return get(client, token, f"/sessions/{session_id}")["session"]


# --- The price table ---------------------------------------------------------------------


@pytest.mark.parametrize(
    ("model", "key"),
    [
        ("claude-opus-5-6", "claude-opus-5-6"),
        ("claude-opus-5-5", "claude-opus-5-5"),
        ("claude-sonnet-4-5-20250929", "claude-sonnet-4-5"),
        ("claude-3-5-sonnet-20241022", "claude-sonnet-3-5"),
        ("claude-opus-4-0", "claude-opus-4"),
        ("claude-haiku-4.5", "claude-haiku-4-5"),
        ("claude-sonnet-4-5[1m]", "claude-sonnet-4-5"),
        ("<synthetic>", None),
        ("claude-opus-9-9", None),
        ("gpt-5.4", "gpt-5.4"),
        ("openai/gpt-5.4-2026-03-05", "gpt-5.4"),
        ("gpt-5.4[reasoning=medium]", "gpt-5.4"),
        ("google/gemini-2.5-pro", "gemini-2.5-pro"),
        # Never its neighbour's price.
        ("gpt-5", None),
        ("gpt-5.5-codex", None),
        ("gemini-2.5-pro-exp", None),
        (None, None),
    ],
)
def test_model_ids_find_their_row(model, key):
    assert normalize_model(model) == key


def test_the_cost_counts_each_kind_of_token_at_its_rate():
    tokens = Tokens(input=1_000_000, output=1_000_000, cache_read=1_000_000, cache_write=2_000_000)
    tokens.cache_write_1h = 1_000_000
    # Opus 5.5: 4 + 20 + 0.2 + 5 (5-minute writes) + 8 (1-hour writes).
    assert estimate("claude-opus-5-5", tokens) == pytest.approx(37.2)
    assert estimate("claude-opus-5-6", tokens) == pytest.approx(37.2)
    assert estimate("claude-opus-9-9", tokens) is None


def test_a_request_past_the_long_context_threshold_is_billed_at_its_rates():
    tokens = Tokens(input=300_000, output=1_000)
    over = {200_000: Tokens(input=300_000, output=1_000)}
    assert estimate("claude-sonnet-4-5", tokens, over) == pytest.approx(
        (300_000 * 6 + 1_000 * 22.5) / 1_000_000
    )
    assert estimate("claude-sonnet-4-6", tokens, over) == pytest.approx(
        (300_000 * 3 + 1_000 * 15) / 1_000_000
    )
    assert 200_000 in claude_prices.LONG_CONTEXT_THRESHOLDS
    # OpenAI's tier starts further, at twice the input and one and a half times the output.
    over = {200_000: tokens, 272_000: tokens}
    assert estimate("gpt-6.3-astra", tokens, over) == pytest.approx(
        (300_000 * 16 + 1_000 * 60) / 1_000_000
    )
    assert estimate("gpt-6.3-astra", tokens, {200_000: tokens}) == pytest.approx(
        (300_000 * 8 + 1_000 * 40) / 1_000_000
    )


# --- A session's usage -------------------------------------------------------------------


def test_a_session_from_an_uploader_that_does_not_count_has_no_usage(client, uploader, app_token):
    answer = client.post(
        f"{BASE}/sessions/ingest",
        json=payload([prompt(1, "Fix the importer")]),
        headers=bearer(uploader),
    )
    assert answer.status_code == 200
    assert summary(client, app_token)["usage"] is None


def test_a_counted_session_shows_its_tokens_cost_and_lines(client, uploader, app_token):
    counted(
        client,
        uploader,
        [prompt(1, "Fix the importer"), tool(3, "t1", name="Edit"), result(4, "t1")],
        to_line=5,
        usage=[
            usage(2, "msg_a", input=10, output=100, cache_write=1_000_000),
            # The same response on its next line, its output grown: counted once, larger.
            usage(3, "msg_a", input=10, output=500, cache_write=1_000_000),
            usage(5, "msg_b", input=5, output=0, cache_read=1_000_000),
        ],
        edits=[{"line": 4, "added": 12, "removed": 3}],
    )
    found = summary(client, app_token)["usage"]
    assert found["input_tokens"] == 15
    assert found["output_tokens"] == 500
    assert found["cache_read_tokens"] == 1_000_000
    assert found["cache_write_tokens"] == 1_000_000
    assert found["lines_added"] == 12
    assert found["lines_removed"] == 3
    assert found["estimated"] is True
    assert found["partial"] is False
    assert found["unpriced"] is False
    assert found["models"] == ["claude-opus-5-5"]
    expected = (15 * 4 + 500 * 20 + 1_000_000 * 0.2 + 1_000_000 * 5) / 1_000_000
    assert found["cost_usd"] == pytest.approx(expected, abs=1e-4)
    listed = get(client, app_token, "/sessions")["sessions"][0]["usage"]
    assert listed == found


def test_sending_the_counts_twice_changes_nothing(client, uploader, app_token):
    batch = dict(usage=[usage(2, "msg_a", output=100)], edits=[{"line": 2, "added": 1}])
    counted(client, uploader, [prompt(1, "Go")], to_line=2, **batch)
    counted(client, uploader, [prompt(1, "Go")], to_line=2, **batch)
    found = summary(client, app_token)["usage"]
    assert found["output_tokens"] == 100
    assert found["lines_added"] == 1


def test_sub_agents_count_toward_their_session(client, uploader, app_token):
    counted(client, uploader, [prompt(1, "Go")], to_line=2, usage=[usage(2, "msg_a", output=10)])
    counted(
        client,
        uploader,
        [prompt(1, "Look around")],
        to_line=2,
        usage=[usage(2, "msg_b", output=30)],
        edits=[{"line": 2, "added": 4, "removed": 4}],
        stream="agent-a1",
    )
    found = summary(client, app_token)["usage"]
    assert found["output_tokens"] == 40
    assert found["lines_added"] == 4


def test_a_session_counted_from_its_middle_is_partial(client, uploader, app_token):
    old = client.post(
        f"{BASE}/sessions/ingest",
        json=payload([prompt(1, "Fix the importer")]),
        headers=bearer(uploader),
    )
    assert old.status_code == 200
    counted(
        client,
        uploader,
        [reply(2, "Done")],
        from_line=1,
        to_line=2,
        usage=[usage(2, "msg_a", output=10)],
    )
    assert summary(client, app_token)["usage"]["partial"] is True
    # Sent again whole (a reset), it is complete.
    counted(
        client,
        uploader,
        [prompt(1, "Fix the importer"), reply(2, "Done")],
        to_line=2,
        usage=[usage(2, "msg_a", output=10)],
        reset=True,
    )
    assert summary(client, app_token)["usage"]["partial"] is False


def test_a_reset_drops_the_counts_of_its_stream(client, uploader, app_token):
    counted(client, uploader, [prompt(1, "Go")], to_line=2, usage=[usage(2, "msg_a", output=99)])
    counted(client, uploader, [prompt(1, "Go")], to_line=1, reset=True)
    found = summary(client, app_token)["usage"]
    assert found["output_tokens"] == 0
    assert found["cost_usd"] == 0


def test_a_model_without_a_price_is_counted_but_not_priced(client, uploader, app_token):
    counted(
        client,
        uploader,
        [prompt(1, "Go")],
        to_line=2,
        usage=[usage(2, "msg_a", model="claude-future-1", output=10)],
    )
    found = summary(client, app_token)["usage"]
    assert found["output_tokens"] == 10
    assert found["unpriced"] is True
    assert found["cost_usd"] is None


@pytest.mark.parametrize(
    ("entry", "field"),
    [
        ({"line": 9, "id": "msg_a"}, "usage[0].line"),
        ({"line": 1, "id": "msg_a", "output": -1}, "usage[0].output"),
        ({"line": 1, "id": "msg_a", "output": True}, "usage[0].output"),
        ({"line": 1, "id": "msg_a", "model": "a b"}, "usage[0].model"),
    ],
)
def test_counts_are_checked(client, uploader, entry, field):
    body = payload([prompt(1, "Go")])
    body.update(counts=True, usage=[entry])
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert_error(answer, 422, "invalid", field)


def test_counts_without_the_flag_are_ignored(client, uploader, app_token):
    body = payload([prompt(1, "Go")])
    body["usage"] = [usage(1, "msg_a", output=10)]
    answer = client.post(f"{BASE}/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code == 200
    assert summary(client, app_token)["usage"] is None


# --- The plan's limits -------------------------------------------------------------------


def soon(hours: float) -> str:
    return (datetime.now(UTC) + timedelta(hours=hours)).isoformat()


def report(client, token, machine="mac", **body):
    sent = {"machine": machine, "observed_at": soon(0), "source": "statusline", **body}
    return client.put(f"{BASE}/sessions/usage", json=sent, headers=bearer(token))


def test_nothing_reported_is_no_gauge(client, app_token):
    found = get(client, app_token, "/sessions/usage")
    assert found["machines"] == []
    assert found["overall"] is None
    assert found["warning"] is False
    assert found["warn_at"] == 80


def test_the_about_route_lists_the_usage(client, app_token):
    assert "sessions_usage" in get(client, app_token, "/about")["features"]


def test_a_computer_reports_its_windows_tightest_first(client, uploader, app_token):
    answer = report(
        client,
        uploader,
        five_hour={"used_percentage": 42.5, "resets_at": soon(2)},
        seven_day={"used_percentage": 81, "resets_at": soon(72)},
    )
    assert answer.status_code == 200, answer.text
    assert answer.json() == {"machine": "mac", "stored": True}
    found = get(client, app_token, "/sessions/usage")
    (mac,) = found["machines"]
    assert [w["kind"] for w in mac["windows"]] == ["seven_day", "five_hour"]
    assert mac["windows"][0]["used_percentage"] == 81
    assert mac["warning"] is True
    assert found["warning"] is True
    assert found["overall"]["windows"][0]["machine"] == "mac"


def test_the_overall_gauge_is_the_fullest_of_each_window(client, uploader, app_token):
    laptop = pair(client, "uploader", "laptop")
    report(client, uploader, five_hour={"used_percentage": 10, "resets_at": soon(2)})
    report(
        client,
        laptop,
        machine="laptop",
        five_hour={"used_percentage": 30, "resets_at": soon(2)},
        seven_day={"used_percentage": 20, "resets_at": soon(100)},
    )
    found = get(client, app_token, "/sessions/usage")
    assert [m["machine"] for m in found["machines"]] == ["laptop", "mac"]
    overall = {w["kind"]: w for w in found["overall"]["windows"]}
    assert overall["five_hour"]["used_percentage"] == 30
    assert overall["five_hour"]["machine"] == "laptop"
    assert found["warning"] is False


def test_a_window_past_its_reset_is_unavailable_never_zero(client, uploader, app_token):
    report(client, uploader, five_hour={"used_percentage": 90, "resets_at": soon(-0.1)})
    found = get(client, app_token, "/sessions/usage")
    assert found["machines"][0]["windows"] == []
    assert found["overall"] is None
    assert found["warning"] is False


def test_an_older_report_does_not_replace_a_newer_one(client, uploader, app_token):
    report(client, uploader, five_hour={"used_percentage": 50, "resets_at": soon(2)})
    old = report(
        client,
        uploader,
        observed_at=soon(-1),
        five_hour={"used_percentage": 5, "resets_at": soon(2)},
    )
    assert old.json()["stored"] is False
    found = get(client, app_token, "/sessions/usage")
    assert found["machines"][0]["windows"][0]["used_percentage"] == 50


@pytest.mark.parametrize(
    ("change", "field"),
    [
        ({"machine": "laptop"}, "machine"),
        ({"source": "probe"}, "source"),
        ({"observed_at": "yesterday"}, "observed_at"),
        (
            {"five_hour": {"used_percentage": "a lot", "resets_at": None}},
            "five_hour.used_percentage",
        ),
        (
            {"five_hour": {"used_percentage": 10, "resets_at": "2000-01-01T00:00:00+00:00"}},
            "five_hour.resets_at",
        ),
        ({"seven_day": [1]}, "seven_day"),
    ],
)
def test_a_report_is_checked(client, uploader, change, field):
    sent = {"machine": "mac", "observed_at": soon(0), "source": "statusline", **change}
    answer = client.put(f"{BASE}/sessions/usage", json=sent, headers=bearer(uploader))
    assert_error(answer, 422, "invalid", field)


def test_only_an_uploader_reports_and_only_the_app_reads(client, uploader, app_token):
    assert report(client, app_token).status_code == 403
    answer = client.get(f"{BASE}/sessions/usage", headers=bearer(uploader))
    assert answer.status_code == 403


# --- Each session's share of the plan ----------------------------------------------------


def ago(minutes: float) -> str:
    return (datetime.now(UTC) - timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%SZ")


def windows(five_hour: float, seven_day: float) -> dict:
    return {
        "five_hour": {"used_percentage": five_hour, "resets_at": soon(3)},
        "seven_day": {"used_percentage": seven_day, "resets_at": soon(100)},
    }


def test_each_session_gets_its_share_of_the_rise_by_price(client, uploader, app_token):
    report(client, uploader, observed_at=ago(60), **windows(10, 20))
    opus, haiku = sid("opus"), sid("haiku")
    counted(
        client,
        uploader,
        [prompt(1, "Fix the importer")],
        to_line=2,
        usage=[usage(2, "msg_a", output=1_000, at=ago(30))],
        session_id=opus,
    )
    counted(
        client,
        uploader,
        [prompt(1, "Rename a file")],
        to_line=2,
        usage=[usage(2, "msg_b", model="claude-haiku-4-5", output=1_000, at=ago(20))],
        session_id=haiku,
    )
    report(client, uploader, observed_at=ago(1), **windows(14, 21))
    # Opus 5.5 output is $20 a million, Haiku 4.5 $5: 4/5 and 1/5 of each rise.
    quota = summary(client, app_token, opus)["usage"]["quota"]
    assert quota["five_hour"] == {"share": pytest.approx(3.2), "partial": False}
    assert quota["seven_day"] == {"share": pytest.approx(0.8), "partial": False}
    listed = {s["id"]: s["usage"]["quota"] for s in get(client, app_token, "/sessions")["sessions"]}
    assert listed[haiku]["five_hour"]["share"] == pytest.approx(0.8)
    assert listed[opus] == quota


def test_another_agent_s_claude_model_takes_no_share_of_the_plan(client, uploader, app_token):
    report(client, uploader, observed_at=ago(60), **windows(10, 20))
    mine, other = sid("mine"), sid("other")
    for session, message in ((mine, "msg_a"), (other, "copilot-2")):
        counted(
            client,
            uploader,
            [prompt(1, "Fix the importer")],
            to_line=2,
            usage=[usage(2, message, output=1_000, at=ago(30))],
            session_id=session,
            **({"coding_agent": "copilot"} if session == other else {}),
        )
    report(client, uploader, observed_at=ago(1), **windows(14, 21))
    found = summary(client, app_token, other)["usage"]
    assert found["output_tokens"] == 1_000 and found["quota"] is None
    # The whole rise is Claude Code's own session's.
    share = summary(client, app_token, mine)["usage"]["quota"]["five_hour"]["share"]
    assert share == pytest.approx(4)


def test_a_response_without_its_time_takes_its_message_time(client, uploader, app_token):
    report(client, uploader, observed_at=ago(60), **windows(10, 20))
    answer = {"line": 2, "ts": ago(30), "role": "assistant", "kind": "text", "text": "Done"}
    counted(
        client,
        uploader,
        [prompt(1, "Go"), {**answer, "message_id": "msg_a", "block": 0}],
        to_line=2,
        usage=[usage(2, "msg_a", output=1_000)],
    )
    report(client, uploader, observed_at=ago(1), **windows(12, 20))
    assert summary(client, app_token)["usage"]["quota"]["five_hour"]["share"] == pytest.approx(2)


def test_a_session_no_reading_covers_has_no_share(client, uploader, app_token):
    report(client, uploader, observed_at=ago(60), **windows(10, 20))
    counted(
        client,
        uploader,
        [prompt(1, "Go")],
        to_line=2,
        usage=[usage(2, "msg_a", output=1_000, at=ago(30))],
    )
    found = summary(client, app_token)["usage"]
    assert found["quota"] is None
    assert found["cost_usd"] > 0


def test_an_older_report_still_counts_for_the_shares(client, uploader, app_token):
    report(client, uploader, observed_at=ago(1), **windows(14, 21))
    counted(
        client,
        uploader,
        [prompt(1, "Go")],
        to_line=2,
        usage=[usage(2, "msg_a", output=1_000, at=ago(30))],
    )
    # Sent late (another computer's Stop hook): history, not the gauges.
    late = report(client, uploader, observed_at=ago(60), **windows(10, 20))
    assert late.json()["stored"] is False
    assert summary(client, app_token)["usage"]["quota"]["five_hour"]["share"] == pytest.approx(4)
    gauges = get(client, app_token, "/sessions/usage")["machines"][0]["windows"]
    assert {w["kind"]: w["used_percentage"] for w in gauges} == {"five_hour": 14, "seven_day": 21}


# --- The Codex plan's windows (source "codex") -------------------------------------------


def test_codex_windows_are_kept_apart_from_claudes(client, uploader, app_token):
    assert "codex" not in get(client, app_token, "/sessions/usage")
    report(client, uploader, five_hour={"used_percentage": 10, "resets_at": soon(2)})
    answer = report(
        client,
        uploader,
        source="codex",
        five_hour={"used_percentage": 85, "resets_at": soon(2)},
        seven_day={"used_percentage": 20, "resets_at": soon(70)},
    )
    assert answer.status_code == 200, answer.text
    assert answer.json() == {"machine": "mac", "stored": True}
    found = get(client, app_token, "/sessions/usage")
    # Claude's gauges do not move.
    assert [w["kind"] for w in found["machines"][0]["windows"]] == ["five_hour"]
    assert found["machines"][0]["windows"][0]["used_percentage"] == 10
    assert found["warning"] is False
    codex = found["codex"]
    (mac,) = codex["machines"]
    assert mac["source"] == "codex"
    assert [w["kind"] for w in mac["windows"]] == ["five_hour", "seven_day"]
    assert codex["overall"]["windows"][0]["machine"] == "mac"
    assert codex["warning"] is True and codex["warn_at"] == 80


def test_an_older_codex_reading_does_not_replace_a_newer_one(client, uploader, app_token):
    report(
        client, uploader, source="codex", five_hour={"used_percentage": 50, "resets_at": soon(2)}
    )
    old = report(
        client,
        uploader,
        source="codex",
        observed_at=soon(-1),
        five_hour={"used_percentage": 5, "resets_at": soon(2)},
    )
    assert old.json()["stored"] is False
    found = get(client, app_token, "/sessions/usage")["codex"]
    assert found["machines"][0]["windows"][0]["used_percentage"] == 50


def test_a_codex_window_past_its_reset_is_unavailable_never_zero(client, uploader, app_token):
    report(
        client,
        uploader,
        source="codex",
        five_hour={"used_percentage": 90, "resets_at": soon(-0.1)},
    )
    found = get(client, app_token, "/sessions/usage")["codex"]
    assert found["machines"][0]["windows"] == []
    assert found["overall"] is None
