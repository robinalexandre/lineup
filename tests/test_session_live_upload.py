"""The live state a computer's hooks send (session_upload.py ``live``, API §8.7): what each
Claude Code event says, throttled and coalesced, never a prompt or a command; and the hooks
added to settings.json next to the user's own."""

from __future__ import annotations

import io
import json
import time
from typing import Any

import pytest

from tests.test_session_upload import SESSION, conversation, su, transcript, write_lines
from tests.test_session_upload import hub as _hub
from tests.test_session_upload import paired as _paired
from tests.test_session_upload import paths as _paths

hub, paired, paths = _hub, _paired, _paths

SECRET = "sk-ant-api03-" + "a1B2" * 10


def event(name: str, **extra: Any) -> dict[str, Any]:
    return {
        "session_id": SESSION,
        "transcript_path": "/Users/x/.claude/projects/x/s.jsonl",
        "cwd": "/Users/x/dev/widgets",
        "hook_event_name": name,
        **extra,
    }


@pytest.fixture(autouse=True)
def not_the_runner(monkeypatch):
    monkeypatch.delenv("LINEUP_RUNNER", raising=False)


# --- What each event says ------------------------------------------------------------------


@pytest.mark.parametrize(
    ("hook", "last", "expected"),
    [
        (event("UserPromptSubmit", prompt=SECRET), None, ("working", None, None)),
        (event("PreToolUse", tool_name="Bash"), None, None),
        (
            event("PreToolUse", tool_name="AskUserQuestion"),
            None,
            ("needs_you", "question", "AskUserQuestion"),
        ),
        (
            event("PreToolUse", tool_name="ExitPlanMode"),
            None,
            ("needs_you", "plan", "ExitPlanMode"),
        ),
        (event("PermissionRequest", tool_name="Bash"), None, ("needs_you", "permission", "Bash")),
        (
            event("PostToolUse", tool_name="Bash"),
            {"state": "needs_you", "tool": "Bash"},
            ("working", None, None),
        ),
        # Another tool of the same batch ending does not answer the prompt still shown.
        (event("PostToolUse", tool_name="Read"), {"state": "needs_you", "tool": "Bash"}, None),
        (
            event("Notification", notification_type="permission_prompt", message=SECRET),
            None,
            ("needs_you", "permission", None),
        ),
        (
            event("Notification", notification_type="elicitation_dialog"),
            None,
            ("needs_you", "question", None),
        ),
        (
            event("Notification", notification_type="auth_storage_failure"),
            None,
            ("needs_you", "auth", None),
        ),
        (
            event("Notification", notification_type="idle_prompt"),
            {"state": "working"},
            ("done", None, None),
        ),
        (event("Notification", notification_type="idle_prompt"), {"state": "done"}, None),
        (
            event("Notification", notification_type="auth_success"),
            {"state": "needs_you", "reason": "auth"},
            ("idle", None, None),
        ),
        (event("Notification", notification_type="something_new"), None, None),
        (event("Stop"), None, ("done", None, None)),
        (event("StopFailure", error="rate_limit"), None, ("failed", None, None)),
        (event("StopFailure", error="authentication_failed"), None, ("needs_you", "auth", None)),
        (event("Interrupt", source="user"), None, ("idle", None, None)),
        (event("SessionEnd", reason="other"), None, ("idle", None, None)),
        (event("SubagentStop"), None, None),
        (
            event("PermissionRequest", tool_name="a tool; rm -rf"),
            None,
            ("needs_you", "permission", None),
        ),
    ],
)
def test_each_event_says_one_state(hook, last, expected):
    assert su.live_state(hook, last) == expected


def test_the_same_tool_waits_keep_their_tool():
    last = {"state": "needs_you", "reason": "permission", "tool": "Bash"}
    hook = event("Notification", notification_type="permission_prompt")
    assert su.live_state(hook, last) == ("needs_you", "permission", "Bash")


# --- Sending -------------------------------------------------------------------------------


def sent_events(hub) -> list[dict[str, Any]]:
    return [e for body in hub.live for e in body["events"]]


def test_a_change_goes_at_once_with_nothing_but_the_state(paired, hub):
    now = time.time()
    hook = event("PermissionRequest", tool_name="Bash", tool_input={"command": SECRET})
    assert su.send_live(paired, hook, 2.0, now=now)["ok"]
    (body,) = hub.live
    assert body["machine"] == "mac"
    (sent,) = body["events"]
    assert set(sent) == {"session_id", "state", "reason", "tool", "repo", "at"}
    assert (sent["state"], sent["reason"], sent["tool"], sent["repo"]) == (
        "needs_you",
        "permission",
        "Bash",
        "widgets",
    )
    assert sent["at"].endswith("Z") and "." in sent["at"]
    assert SECRET not in json.dumps(hub.requests[-1]["body"])


def test_working_is_a_heartbeat_every_two_minutes(paired, hub):
    now = time.time()
    su.send_live(paired, event("UserPromptSubmit"), 2.0, now=now)
    for step in range(1, 10):
        hook = event("PostToolUse", tool_name="Read")
        assert su.send_live(paired, hook, 2.0, now=now + step)["reason"] == "throttled"
    assert su.send_live(paired, event("PostToolUse", tool_name="Read"), 2.0, now=now + 121)["ok"]
    assert [e["state"] for e in sent_events(hub)] == ["working", "working"]


def test_changes_are_never_held_back(paired, hub):
    now = time.time()
    for step, hook in enumerate(
        [
            event("UserPromptSubmit"),
            event("PermissionRequest", tool_name="Bash"),
            event("PostToolUse", tool_name="Bash"),
            event("Stop"),
            event("SessionEnd"),
        ]
    ):
        su.send_live(paired, hook, 2.0, now=now + step * 0.1)
    states = [e["state"] for e in sent_events(hub)]
    assert states == ["working", "needs_you", "working", "done", "idle"]
    # The session ended: nothing is kept for it any more.
    assert SESSION not in su.read_json(paired.live, {})["sessions"]


def test_an_end_of_a_session_never_reported_sends_nothing(paired, hub):
    assert su.send_live(paired, event("SessionEnd"), 2.0)["reason"] == "nothing"
    assert hub.live == []


def test_a_storm_is_capped(paired, hub, monkeypatch):
    monkeypatch.setattr(su, "LIVE_PER_MINUTE", 3)
    now = time.time()
    hooks = [event("UserPromptSubmit"), event("Stop")] * 3
    results = [su.send_live(paired, h, 2.0, now=now + i * 0.01) for i, h in enumerate(hooks)]
    assert [r["ok"] for r in results] == [True, True, True, False, False, False]
    assert len(hub.live) == 3


def test_a_hub_without_the_route_is_asked_again_a_day_later(paired, hub):
    hub.live_route = False
    now = time.time()
    assert not su.send_live(paired, event("UserPromptSubmit"), 2.0, now=now)["ok"]
    assert su.send_live(paired, event("Stop"), 2.0, now=now + 60)["reason"] == "unsupported"
    posts = [r for r in hub.requests if r["path"].endswith("/sessions/live")]
    assert len(posts) == 1
    hub.live_route = True
    assert su.send_live(paired, event("Stop"), 2.0, now=now + 86401)["ok"]


def test_a_run_from_the_app_is_left_to_the_runner(paired, hub, monkeypatch):
    monkeypatch.setenv("LINEUP_RUNNER", "1")
    assert su.send_live(paired, event("UserPromptSubmit"), 2.0)["reason"] == "runner"
    assert hub.requests == []


def test_not_paired_or_unreachable_never_fails_the_hook(paths, hub):
    assert su.send_live(paths, event("UserPromptSubmit"), 2.0)["reason"] == "not_paired"
    su.write_json(paths.config, {"url": "http://127.0.0.1:9/hub/v1", "machine": "mac"})
    su.write_private(paths.token, "hub_x\n")
    assert su.send_live(paths, event("UserPromptSubmit"), 1.0)["reason"] == "unreachable"


def test_a_session_never_uploaded_is_sent_with_its_first_state(paired, hub):
    write_lines(transcript(paired), conversation())
    su.send_live(paired, event("UserPromptSubmit"), 2.0)
    assert hub.ingests(), "the transcript goes with the first state"
    before = len(hub.ingests())
    su.send_live(paired, event("PermissionRequest", tool_name="Bash"), 2.0)
    assert len(hub.ingests()) == before, "once uploaded, the Stop hook keeps it going"


def test_the_live_hook_reads_its_event_and_prints_nothing(paired, hub, monkeypatch, capsys):
    monkeypatch.setattr("sys.stdin", io.StringIO(json.dumps(event("Stop"))))
    assert su.main(["live", "--hook"], paths=paired) == 0
    assert capsys.readouterr().out == ""
    assert sent_events(hub)[0]["state"] == "done"


# --- Installing the hooks ------------------------------------------------------------------


USER_HOOKS = {
    "hooks": {
        "Stop": [{"hooks": [{"type": "command", "command": "afplay done.aiff"}]}],
        "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "guard.sh"}]}],
    },
    "model": "opus",
}


def settings_of(paths) -> dict[str, Any]:
    return json.loads((paths.claude / "settings.json").read_text())


def commands(settings: dict[str, Any], event_name: str) -> list[str]:
    return [
        entry["command"]
        for group in settings["hooks"].get(event_name, [])
        for entry in group["hooks"]
    ]


def test_install_keeps_the_users_hooks_and_uninstall_puts_them_back(paths):
    paths.claude.mkdir(parents=True, exist_ok=True)
    (paths.claude / "settings.json").write_text(json.dumps(USER_HOOKS))
    added = su.install_hooks(paths.claude, (2, 1, 100))
    assert "Stop (upload)" in added and "PermissionRequest (live)" in added
    settings = settings_of(paths)
    assert settings["model"] == "opus"
    stop = commands(settings, "Stop")
    assert stop[0] == "afplay done.aiff"
    assert any("upload --hook" in c for c in stop) and any("live --hook" in c for c in stop)
    assert commands(settings, "PreToolUse")[0] == "guard.sh"
    live_pre = [g for g in settings["hooks"]["PreToolUse"] if g.get("matcher") != "Bash"]
    assert live_pre[0]["matcher"] == "AskUserQuestion|ExitPlanMode"
    assert live_pre[0]["hooks"][0]["async"] is True
    # An older Claude Code gets no event it does not know.
    assert "Interrupt" not in settings["hooks"] and "StopFailure" not in settings["hooks"]
    assert (paths.claude / "settings.json.before-session-upload").exists()
    # Twice is once.
    assert su.install_hooks(paths.claude, (2, 1, 100)) == []
    assert su.uninstall_hooks(paths.claude)
    assert settings_of(paths) == USER_HOOKS


def test_a_recent_claude_code_also_gets_interrupt_and_stop_failure(paths):
    su.install_hooks(paths.claude, (2, 1, 340))
    settings = settings_of(paths)
    assert "Interrupt" in settings["hooks"] and "StopFailure" in settings["hooks"]
    assert su.uninstall_hooks(paths.claude)
    assert settings_of(paths) == {}


def test_install_adds_the_live_hooks_next_to_hooks_set_by_hand(paths):
    by_hand = "python3 -I ~/.claude/hooks/session_upload.py upload --hook"
    paths.claude.mkdir(parents=True, exist_ok=True)
    (paths.claude / "settings.json").write_text(
        json.dumps({"hooks": {"Stop": [{"hooks": [{"type": "command", "command": by_hand}]}]}})
    )
    su.install_hooks(paths.claude, None)
    stop = commands(settings_of(paths), "Stop")
    assert stop[0] == by_hand and sum("upload --hook" in c for c in stop) == 1
    assert any("live --hook" in c for c in stop)


def test_a_settings_file_that_is_not_an_object_is_left_alone(paths):
    paths.claude.mkdir(parents=True, exist_ok=True)
    (paths.claude / "settings.json").write_text("[1, 2]")
    with pytest.raises(SystemExit):
        su.install_hooks(paths.claude, None)
    assert (paths.claude / "settings.json").read_text() == "[1, 2]"
