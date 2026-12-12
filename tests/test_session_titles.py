"""The session title rule (src/lineup_agent/session_titles.py), run by the uploader and the hub
on the same real-shaped transcripts (tests/fixtures/session_titles)."""

from __future__ import annotations

import importlib.util
import json
import sys
from pathlib import Path
from typing import Any

import pytest

from lineup_agent import session_titles
from lineup_agent.session_titles import pick_title, readable_title, title_text
from scripts import vendor_redaction
from tests.test_hub_sessions import bearer, client, env, get, pair  # noqa: F401

ROOT = Path(__file__).resolve().parent.parent
UPLOADER = ROOT / "clients" / "session_upload" / "session_upload.py"
FIXTURES = ROOT / "tests" / "fixtures" / "session_titles"
CASES: dict[str, dict[str, str]] = json.loads((FIXTURES / "cases.json").read_text())["cases"]

_spec = importlib.util.spec_from_file_location("session_upload", UPLOADER)
assert _spec and _spec.loader
su = sys.modules.get("session_upload") or importlib.util.module_from_spec(_spec)
if "session_upload" not in sys.modules:
    sys.modules["session_upload"] = su
    _spec.loader.exec_module(su)


# --- One rule, two copies --------------------------------------------------------------------


def test_the_uploader_carries_the_rule_byte_for_byte():
    begin, end = vendor_redaction.TITLES_BEGIN, vendor_redaction.TITLES_END
    source = Path(session_titles.__file__)
    block = vendor_redaction.shared(source.read_text(encoding="utf-8"), source, begin, end)
    assert "def pick_title" in block
    uploader = UPLOADER.read_text(encoding="utf-8")
    assert vendor_redaction.shared(uploader, UPLOADER, begin, end) == block
    assert vendor_redaction.main(["--check"]) == 0


# --- Readable --------------------------------------------------------------------------------


@pytest.mark.parametrize(
    "name",
    [
        "Login flakiness",
        "fix-importer-dates",
        "PR #1122 live gift prices",
        "修复登录",
        "Écrans de connexion",
        "WIP",
        "Fix [secret] rotation",
        "SÃO PAULO office",
        "Âge des données",
    ],
)
def test_readable_names(name):
    assert readable_title(title_text(name))


@pytest.mark.parametrize(
    "name",
    [
        "",
        "x",
        "^[[A^[[A^[[B",
        "fix login^[[A",
        "[200~Release notes",
        "#!/$% --",
        "Ã©crans de connexion",
        "Ã‰crans",
        "itâ€™s broken",
        "�����",
        "Login � test",
        "[secret]",
        "[secret] [redacted]",
        "7c1d2e3f-0007-4000-8000-00000000a007",
        "7c1d2e3f000740008000000000000a07",
        "3e4f5a6b7c8d",
        "🚀🚀🚀",
    ],
)
def test_unreadable_names(name):
    assert not readable_title(title_text(name))


def test_a_name_is_one_line_without_terminal_sequences():
    assert title_text("\x1b[200~Release\nnotes\x1b[201~") == "Release notes"
    assert title_text("\x1b]0;tab title\x07Fix it") == "Fix it"
    assert title_text("a​b‮c") == "a b c"
    assert title_text("word " * 40).endswith("…") and len(title_text("word " * 40)) == 120
    assert title_text(None) == "" and title_text(42) == ""


def test_the_order_is_rename_ai_agent_then_prompt():
    assert pick_title("Mine", "AI", "agent", "prompt") == ("Mine", "custom")
    assert pick_title(None, "AI", "agent", "prompt") == ("AI", "ai")
    assert pick_title("", None, "agent", "prompt") == ("agent", "agent")
    assert pick_title(None, None, None, "  the  prompt ") == ("the prompt", "prompt")
    assert pick_title("^[[A", "^[[B", "x", "a prompt") == ("a prompt", "prompt")


def test_with_nothing_readable_the_first_name_that_is_there_shows():
    assert pick_title("^[[A", None, None, "?!") == ("^[[A", "custom")
    assert pick_title(None, None, None, "?!") == ("?!", "prompt")
    assert pick_title(None, "", "  ", None) == (None, None)


# --- The same transcripts, through the uploader and the hub ----------------------------------


def uploaded(name: str) -> tuple[dict[str, Any], dict[str, Any]]:
    """What the uploader sends for a fixture: the ingest body, and its folded meta."""
    path = FIXTURES / name
    ctx: dict[str, Any] = su.new_context()
    meta: dict[str, Any] = {}
    messages = []
    lines = path.read_bytes().splitlines()
    for number, raw in enumerate(lines, 1):
        message = su.convert(su.parse(raw), number, ctx, meta)
        if message:
            messages.append(message)
    session_id = json.loads(lines[0])["sessionId"]
    source = su.Source(path, f"x/{name}", session_id, "main")
    body = {
        "machine": "mac",
        "session": su.session_payload(source, meta),
        "from_line": 0,
        "to_line": len(lines),
        "messages": messages,
    }
    return body, meta


@pytest.mark.parametrize("name", sorted(CASES))
def test_the_uploader_picks_the_expected_title(name):
    expected = CASES[name]
    body, meta = uploaded(name)
    names = body["session"]["titles"]
    picked = su.pick_title(names["custom"], names["ai"], names["agent"], meta.get("first_prompt"))
    assert picked == (expected["title"], expected["source"]), expected["why"]
    assert pick_title(names["custom"], names["ai"], names["agent"], meta.get("first_prompt")) == (
        picked
    )
    # An older hub reads title and title_source only: custom or ai, never the first prompt.
    sent = body["session"]
    if expected["source"] == "prompt":
        assert (sent["title"], sent["title_source"]) == (None, None)
    else:
        legacy = "custom" if expected["source"] == "custom" else "ai"
        assert (sent["title"], sent["title_source"]) == (expected["title"], legacy)


@pytest.mark.parametrize("name", sorted(CASES))
def test_the_hub_picks_the_same_title(client, name):  # noqa: F811
    expected = CASES[name]
    uploader = pair(client, "uploader", "mac")
    app = pair(client, "app")
    body, _ = uploaded(name)
    answer = client.post("/hub/v1/sessions/ingest", json=body, headers=bearer(uploader))
    assert answer.status_code == 200, answer.text
    found = get(client, app, f"/sessions/{body['session']['id']}")["session"]
    assert (found["title"], found["title_source"]) == (expected["title"], expected["source"])
    listed = get(client, app, "/sessions", kind="all")["sessions"]
    assert [s["title"] for s in listed] == [expected["title"]]


def test_a_state_from_an_older_uploader_keeps_its_title():
    meta = {"title": "Fix the importer", "title_source": "custom"}
    fields = su._title_fields(meta)
    assert fields["titles"] == {"custom": "Fix the importer", "ai": None, "agent": None}
    assert (fields["title"], fields["title_source"]) == ("Fix the importer", "custom")
    fields = su._title_fields({"title": "fix-importer", "title_source": "ai", "agent_name": "x"})
    assert fields["titles"]["ai"] == "fix-importer"
