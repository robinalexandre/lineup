"""What a computer sends of its Claude usage: tokens and edited lines counted from the
transcripts (API §8.2), and the plan's windows the wrapped status line or a headless run
saw (API §8.6). Numbers only."""

from __future__ import annotations

import importlib.util
import io
import json
import os
import sys
import time
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest

from tests.test_session_upload import BASE, SESSION, prompt, su, transcript, write_lines
from tests.test_session_upload import hub as _hub
from tests.test_session_upload import paired as _paired
from tests.test_session_upload import paths as _paths

hub, paired, paths = _hub, _paired, _paths

STATUSLINE = Path(su.__file__).with_name("statusline.py")
_spec = importlib.util.spec_from_file_location("statusline", STATUSLINE)
assert _spec and _spec.loader
sl = importlib.util.module_from_spec(_spec)
sys.modules["statusline"] = sl
_spec.loader.exec_module(sl)

SECRET = "THE FILE BODY sk-ant-api03-" + "a1B2" * 10


def answer(n: int, message_id: str, said: str = "Done.", **usage: Any) -> dict[str, Any]:
    counts = {
        "input_tokens": 3,
        "output_tokens": 50,
        "cache_read_input_tokens": 1000,
        "cache_creation_input_tokens": 400,
        "cache_creation": {"ephemeral_1h_input_tokens": 400, "ephemeral_5m_input_tokens": 0},
        **usage,
    }
    return {
        **BASE,
        "type": "assistant",
        "uuid": f"a{n}",
        "requestId": "req_1",
        "timestamp": f"2026-11-26T14:01:{n:02d}.000Z",
        "message": {
            "id": message_id,
            "model": "claude-opus-5-5",
            "content": [{"type": "text", "text": said}],
            "usage": counts,
        },
    }


def edited(n: int, patch: list[dict[str, Any]] | None = None, **result: Any) -> dict[str, Any]:
    block = {"type": "tool_result", "tool_use_id": f"toolu_{n}", "content": SECRET}
    if result.pop("error", False):
        block["is_error"] = True
    found = {
        "filePath": "/Users/x/dev/widgets/x.py",
        "oldString": SECRET,
        "newString": SECRET,
        **result,
    }
    if patch is not None:
        found["structuredPatch"] = patch
    return {
        **BASE,
        "type": "user",
        "uuid": f"r{n}",
        "timestamp": "2026-11-26T14:02:01.000Z",
        "message": {"role": "user", "content": [block]},
        "toolUseResult": found,
    }


HUNK = {"oldStart": 1, "oldLines": 2, "newStart": 1, "newLines": 3}
HUNK_LINES = [" keep", "-" + SECRET, "+" + SECRET, "+added"]


# --- Counting -----------------------------------------------------------------------------


def test_a_response_gives_its_id_model_and_counts_only():
    found = su.count_usage(answer(2, "msg_a"), 2)
    assert found == {
        "line": 2,
        "id": "msg_a",
        "model": "claude-opus-5-5",
        "input": 3,
        "output": 50,
        "cache_read": 1000,
        "cache_write": 400,
        "cache_write_1h": 400,
        "at": "2026-11-26T14:01:02.000Z",
    }


def test_a_response_with_an_odd_time_is_sent_without_it():
    for odd in ("yesterday", 1764165662, "2026-11-26T14:01:02.000Z; rm -rf"):
        entry = {**answer(2, "msg_a"), "timestamp": odd}
        assert "at" not in su.count_usage(entry, 2)


@pytest.mark.parametrize(
    "entry",
    [
        prompt("hello", 1),
        answer(
            2,
            "msg_a",
            input_tokens=0,
            output_tokens=0,
            cache_read_input_tokens=0,
            cache_creation_input_tokens=0,
        ),
        {**answer(2, "msg_a"), "message": {"id": "msg_a", "content": []}},
        answer(2, "has space"),
        "not an object",
    ],
)
def test_lines_without_usage_count_nothing(entry):
    assert su.count_usage(entry, 2) is None


def test_odd_counts_are_bounded_never_refused():
    found = su.count_usage(answer(2, "msg_a", output_tokens=-5, input_tokens=float("inf")), 2)
    assert found["output"] == 0 and found["input"] == 0
    model = {**answer(2, "msg_a")}
    model["message"] = {**model["message"], "model": "a model; rm -rf"}
    assert su.count_usage(model, 2)["model"] is None


def test_an_edit_gives_the_lines_it_added_and_removed():
    patch = [{**HUNK, "lines": HUNK_LINES}]
    assert su.count_edit(edited(3, patch), 3) == {"line": 3, "added": 2, "removed": 1}


def test_a_new_file_counts_its_lines():
    created = edited(3, [], type="create", content="a\nb\nc")
    assert su.count_edit(created, 3) == {"line": 3, "added": 3, "removed": 0}


def test_a_failed_edit_or_another_tool_counts_nothing():
    assert su.count_edit(edited(3, [{**HUNK, "lines": HUNK_LINES}], error=True), 3) is None
    bash = {**edited(3), "toolUseResult": {"stdout": SECRET}}
    assert su.count_edit(bash, 3) is None


# --- Sent with the transcript ---------------------------------------------------------------


def test_the_batch_carries_counts_and_nothing_of_the_files(paired, hub):
    write_lines(
        transcript(paired),
        [
            prompt("fix it", 1),
            answer(2, "msg_a", said="Editing."),
            answer(3, "msg_a", said="More."),
            edited(4, [{**HUNK, "lines": HUNK_LINES}]),
        ],
    )
    done = su.upload(paired, budget=5)
    assert done["ok"], done
    (sent,) = hub.ingests()
    body = sent["body"]
    assert body["counts"] is True
    assert [u["line"] for u in body["usage"]] == [2, 3]
    assert {u["id"] for u in body["usage"]} == {"msg_a"}
    assert body["edits"] == [{"line": 4, "added": 2, "removed": 1}]
    assert "THE FILE BODY" not in sent["raw"].decode()


def test_preview_shows_the_counts_too(paired):
    path = transcript(paired)
    write_lines(path, [prompt("fix it", 1), answer(2, "msg_a")])
    shown = list(su.preview(path, None))
    assert {"usage": su.count_usage(answer(2, "msg_a"), 2)} in shown


# --- The plan's windows -------------------------------------------------------------------


def status_input(**limits: Any) -> bytes:
    payload = {
        "session_id": SESSION,
        "model": {"id": "claude-opus-5-5", "display_name": "Opus"},
        "cwd": "/Users/x/dev/widgets",
        "cost": {"total_cost_usd": 1.0},
    }
    if limits:
        payload["rate_limits"] = limits
    return json.dumps(payload).encode()


def later(hours: float) -> float:
    return time.time() + hours * 3600


def test_the_status_line_script_parses_as_python_3_9():
    import ast

    ast.parse(STATUSLINE.read_text(encoding="utf-8"), feature_version=(3, 9))


def test_the_status_line_keeps_the_windows_and_nothing_else(tmp_path):
    home = tmp_path / "session-upload"
    raw = status_input(
        five_hour={"used_percentage": 42.5, "resets_at": later(2)},
        seven_day={"used_percentage": 12, "resets_at": later(50)},
    )
    assert sl.status_line(home, raw) == b""
    kept = json.loads((home / "rate-limits.json").read_text())
    assert set(kept) == {"observed_at", "source", "five_hour", "seven_day"}
    assert kept["five_hour"]["used_percentage"] == 42.5
    assert kept["source"] == "statusline"
    if os.name != "nt":
        assert (home / "rate-limits.json").stat().st_mode & 0o077 == 0


def test_without_rate_limits_nothing_is_kept(tmp_path):
    home = tmp_path / "session-upload"
    sl.status_line(home, status_input())
    sl.status_line(home, b"not json")
    assert not (home / "rate-limits.json").exists()


def test_the_wrapped_status_line_keeps_its_output(tmp_path):
    home = tmp_path / "session-upload"
    script = tmp_path / "mine.py"
    script.write_text(
        "import json, sys\nd = json.load(sys.stdin)\nprint('model ' + d['model']['id'])\n"
    )
    sl.wrap(home, f'"{sys.executable}" "{script}"')
    raw = status_input(five_hour={"used_percentage": 1, "resets_at": later(1)})
    assert sl.status_line(home, raw).strip() == b"model claude-opus-5-5"
    assert (home / "rate-limits.json").exists()


def test_the_status_line_refuses_to_wrap_itself(tmp_path):
    with pytest.raises(SystemExit):
        sl.wrap(tmp_path, 'python3 -I "/x/statusline.py"')


def test_the_file_is_rewritten_when_a_window_changes_or_after_a_minute(tmp_path):
    windows = {"five_hour": {"used_percentage": 10.0, "resets_at": later(2)}}
    assert sl.keep(tmp_path, windows, "statusline", now=1000.0)
    assert not sl.keep(tmp_path, windows, "statusline", now=1010.0)
    assert sl.keep(tmp_path, windows, "statusline", now=1061.0)
    moved = {"five_hour": {"used_percentage": 11.0, "resets_at": windows["five_hour"]["resets_at"]}}
    assert sl.keep(tmp_path, moved, "statusline", now=1062.0)


def test_install_wraps_the_status_line_and_uninstall_puts_it_back(tmp_path):
    claude = tmp_path / ".claude"
    home = claude / "session-upload"
    claude.mkdir()
    settings = {
        "model": "opus",
        "statusLine": {"type": "command", "command": "~/mine.sh", "padding": 1},
    }
    (claude / "settings.json").write_text(json.dumps(settings))
    sl.install(claude, home)
    after = json.loads((claude / "settings.json").read_text())
    assert "statusline.py" in after["statusLine"]["command"]
    assert after["statusLine"]["padding"] == 1
    assert after["model"] == "opus"
    assert sl.wrapped_command(home) == "~/mine.sh"
    assert (claude / "settings.json.before-statusline").exists()
    assert sl.install(claude, home) == "Already installed."
    sl.uninstall(claude, home)
    back = json.loads((claude / "settings.json").read_text())
    assert back["statusLine"]["command"] == "~/mine.sh"


def test_the_main_entry_reads_stdin_and_prints_the_wrapped_line(tmp_path, monkeypatch):
    monkeypatch.setenv("CLAUDE_CONFIG_DIR", str(tmp_path))
    raw = status_input(five_hour={"used_percentage": 5, "resets_at": later(1)})
    monkeypatch.setattr(sys, "stdin", io.TextIOWrapper(io.BytesIO(raw)))
    out = io.BytesIO()
    monkeypatch.setattr(sys, "stdout", io.TextIOWrapper(out))
    assert sl.main([]) == 0
    assert (tmp_path / "session-upload" / "rate-limits.json").exists()


def seen(paths, now: float, **windows: Any) -> None:
    su.write_json(paths.limits, {"observed_at": now, "source": "statusline", **windows})


def test_the_stop_hook_sends_the_windows_once_until_they_change(paired, hub):
    now = time.time()
    seen(paired, now, five_hour={"used_percentage": 42.5, "resets_at": now + 3600})
    state: dict[str, Any] = {}
    client = su.Client(hub.url, su.load_token(paired))
    assert su.send_limits(paired, client, "mac", state, now=now)
    (sent,) = hub.limits
    assert sent["machine"] == "mac"
    assert sent["source"] == "statusline"
    assert sent["five_hour"]["used_percentage"] == 42.5
    assert sent["five_hour"]["resets_at"].endswith("Z")
    assert "seven_day" not in sent
    assert set(sent) == {"machine", "observed_at", "source", "five_hour"}
    # The same windows, seen again: sent again only after ten minutes.
    seen(paired, now + 70, five_hour={"used_percentage": 42.5, "resets_at": now + 3600})
    assert not su.send_limits(paired, client, "mac", state, now=now + 70)
    seen(paired, now + 80, five_hour={"used_percentage": 50, "resets_at": now + 3600})
    assert su.send_limits(paired, client, "mac", state, now=now + 80)
    seen(paired, now + 700, five_hour={"used_percentage": 50, "resets_at": now + 3600})
    assert su.send_limits(paired, client, "mac", state, now=now + 700)
    assert len(hub.limits) == 3


def test_a_window_past_its_reset_is_not_sent(paired, hub):
    now = time.time()
    seen(paired, now, five_hour={"used_percentage": 90, "resets_at": now - 1})
    client = su.Client(hub.url, su.load_token(paired))
    assert su.send_limits(paired, client, "mac", {}, now=now)
    assert "five_hour" not in hub.limits[0]


def test_a_hub_without_the_route_is_asked_again_a_day_later(paired, hub):
    hub.usage = False
    now = time.time()
    seen(paired, now, five_hour={"used_percentage": 1, "resets_at": now + 3600})
    state: dict[str, Any] = {}
    client = su.Client(hub.url, su.load_token(paired))
    assert not su.send_limits(paired, client, "mac", state, now=now)
    seen(paired, now + 120, five_hour={"used_percentage": 2, "resets_at": now + 3600})
    assert not su.send_limits(paired, client, "mac", state, now=now + 120)
    puts = [r for r in hub.requests if r["path"].endswith("/sessions/usage")]
    assert len(puts) == 1


def test_upload_sends_the_windows_after_the_transcripts(paired, hub):
    now = time.time()
    seen(paired, now, seven_day={"used_percentage": 81, "resets_at": now + 86400})
    write_lines(transcript(paired), [prompt("fix it", 1)])
    assert su.upload(paired, budget=5)["ok"]
    assert hub.limits[0]["seven_day"]["used_percentage"] == 81
    report = su.status(paired)
    assert report["limits"]["seven_day"]["used_percentage"] == 81
    assert "seven day 81%" in su.render_status(report)


def test_a_headless_runs_rate_limit_event_replaces_its_window(paths):
    now = time.time()
    seen(paths, now - 5, five_hour={"used_percentage": 10, "resets_at": now + 3600})
    event = {
        "type": "rate_limit_event",
        "rate_limit_info": {
            "status": "allowed_warning",
            "rateLimitType": "seven_day",
            "utilization": 0.85,
            "resetsAt": int(now + 86400),
        },
    }
    assert su.note_rate_limit(paths, event, now=now)
    kept = su.read_limits(paths, now)
    assert kept["source"] == "stream"
    assert kept["seven_day"]["used_percentage"] == 85
    assert kept["five_hour"]["used_percentage"] == 10
    assert not su.note_rate_limit(paths, {"type": "rate_limit_event", "rate_limit_info": {}})
    overage = {"rate_limit_info": {"rateLimitType": "overage", "utilization": 1, "resetsAt": 1}}
    assert not su.note_rate_limit(paths, overage)


# --- The Codex plan's windows (API §8.6, source "codex") --------------------------------


def codex_count(at: str, total: int, limits: Any) -> dict[str, Any]:
    usage = {"input_tokens": 10, "cached_input_tokens": 0, "output_tokens": 5}
    return {
        "timestamp": at,
        "type": "event_msg",
        "payload": {
            "type": "token_count",
            "info": {
                "total_token_usage": {"total_tokens": total},
                "last_token_usage": {**usage, "total_tokens": 15},
            },
            "rate_limits": limits,
        },
    }


def test_codex_windows_are_read_from_a_token_count_event():
    both = codex_count(
        "2026-12-13T09:00:06.000Z",
        15,
        {
            "primary": {"used_percent": 12.0, "window_minutes": 300, "resets_at": 1765627200},
            "secondary": {"used_percent": 40, "window_minutes": 10080, "resets_in_seconds": 3600},
        },
    )
    found = su.codex_rate_limits(both)
    assert found is not None
    assert found["five_hour"] == {"used_percentage": 12.0, "resets_at": 1765627200.0}
    # A relative reset counts from the reading.
    assert found["seven_day"]["resets_at"] == found["observed_at"] + 3600
    assert found["seven_day"]["used_percentage"] == 40
    # The window is told by its length, not by primary or secondary.
    swapped = codex_count(
        "2026-12-13T09:00:06.000Z",
        15,
        {"primary": {"used_percent": 7, "window_minutes": 10080, "resets_at": 1765627200}},
    )
    assert list(su.codex_rate_limits(swapped)) == ["observed_at", "seven_day"]
    assert su.codex_rate_limits(codex_count("2026-12-13T09:00:06.000Z", 15, None)) is None
    assert su.codex_rate_limits({"type": "response_item", "payload": {}}) is None
    odd = {"primary": {"used_percent": 1, "window_minutes": 1440, "resets_at": 1765627200}}
    assert su.codex_rate_limits(codex_count("2026-12-13T09:00:06.000Z", 15, odd)) is None


def test_the_newer_reading_of_a_codex_window_wins():
    older = {"observed_at": 100.0, "five_hour": {"used_percentage": 50, "resets_at": 9.0}}
    newer = {
        "observed_at": 200.0,
        "five_hour": {"used_percentage": 20, "resets_at": 99.0},
        "seven_day": {"used_percentage": 3, "resets_at": 99.0},
    }
    merged = su.merge_codex_limits(newer, older)
    assert merged["five_hour"]["used_percentage"] == 20
    assert merged["seven_day"]["used_percentage"] == 3
    assert su.merge_codex_limits(older, newer)["five_hour"]["used_percentage"] == 20
    assert su.merge_codex_limits(None, None) is None


def test_a_codex_rollout_batch_carries_its_windows_apart_from_its_counts(paths, tmp_path):
    now = time.time()
    reset = int(now + 3600)
    # Read a minute ago: a reading over 8 days old is no longer kept.
    read_at = datetime.fromtimestamp(now - 60, UTC)
    path = tmp_path / "rollout-2026-12-13T09-00-00-0198a1b2-0000-7000-8000-000000000001.jsonl"
    lines = [
        codex_count(
            read_at.strftime("%Y-%m-%dT%H:%M:%S.000Z"),
            15,
            {"primary": {"used_percent": 12, "window_minutes": 300, "resets_at": reset}},
        ),
        # The same totals again, carrying only a newer rate limit: no second count.
        codex_count(
            (read_at + timedelta(seconds=1)).strftime("%Y-%m-%dT%H:%M:%S.000Z"),
            15,
            {"primary": {"used_percent": 14, "window_minutes": 300, "resets_at": reset}},
        ),
    ]
    write_lines(path, lines)
    source = su.Source(path, "k", "0198a1b2-0000-7000-8000-000000000001", "main", kind="codex")
    record = su._fresh(source)
    batch = su._read_batch(source, record, su.Run(None, "mac", None), 50)  # type: ignore[arg-type]
    assert batch is not None
    counts = batch[5]
    assert len(counts.usage) == 1
    assert counts.limits["five_hour"]["used_percentage"] == 14
    # Kept on the computer, apart from Claude's, and joined with what was kept.
    assert su.keep_codex_limits(paths, counts.limits, now=now)
    kept = su.read_limits(paths, now, codex=True)
    assert kept["source"] == "codex"
    assert kept["five_hour"]["used_percentage"] == 14
    assert su.read_limits(paths, now) is None


def test_codex_windows_are_sent_with_their_own_source(paired, hub):
    now = time.time()
    su.write_json(
        paired.codex_limits,
        {"observed_at": now, "five_hour": {"used_percentage": 33, "resets_at": now + 3600}},
    )
    client = su.Client(hub.url, su.load_token(paired))
    state: dict[str, Any] = {}
    assert su.send_limits(paired, client, "mac", state, now=now, codex=True)
    (sent,) = hub.limits
    assert sent["source"] == "codex"
    assert sent["five_hour"]["used_percentage"] == 33
    assert "codex_limits" in state and "limits" not in state
    report = su.status(paired)
    assert report["codex_limits"]["five_hour"]["used_percentage"] == 33
    assert "Codex usage" in su.render_status(report)
