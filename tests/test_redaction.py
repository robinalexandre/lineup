"""The shared secret redaction (src/lineup_agent/redaction.py), run by the hub
server and, as a byte-for-byte copy, by the session uploader: both are tested on the corpus
in tests/fixtures/redaction/."""

from __future__ import annotations

import ast
import importlib.util
import json
import random
import re
import sys
import time
from pathlib import Path
from types import ModuleType
from typing import Any

import pytest

from lineup_agent import hub_sessions, redaction
from lineup_agent.tools import assistant_notes
from scripts import vendor_redaction

ROOT = Path(__file__).resolve().parent.parent
CORPUS = ROOT / "tests" / "fixtures" / "redaction"
UPLOADER = ROOT / "clients" / "session_upload" / "session_upload.py"


def _load_uploader() -> ModuleType:
    """The uploader as tests/test_session_upload.py loads it (one module for both)."""
    if "session_upload" in sys.modules:
        return sys.modules["session_upload"]
    spec = importlib.util.spec_from_file_location("session_upload", UPLOADER)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules["session_upload"] = module
    spec.loader.exec_module(module)
    return module


su = _load_uploader()
LAYERS = {"server": redaction, "uploader": su}
_REPEAT = re.compile(r"⟦(.+?)\*([0-9]+)⟧")


def expand(value: Any) -> Any:
    """``⟦ab*4⟧`` written out (``abababab``), through lists and objects."""
    if isinstance(value, str):
        return _REPEAT.sub(lambda m: m.group(1) * int(m.group(2)), value)
    if isinstance(value, list):
        return [expand(item) for item in value]
    if isinstance(value, dict):
        return {key: expand(item) for key, item in value.items()}
    return value


def corpus(name: str) -> list[Any]:
    return expand(json.loads((CORPUS / name).read_text(encoding="utf-8")))


MUST_MASK = corpus("must_mask.json")
MUST_PASS = corpus("must_pass.json")
MUST_DROP = corpus("must_drop.json")
KNOWN_GAPS = corpus("known_gaps.json")


def _id(case: Any) -> str:
    return (case["why"] if isinstance(case, dict) else case)[:60]


# --- One rule set ---------------------------------------------------------------------------


def test_the_uploader_carries_the_server_rules_byte_for_byte():
    source = (ROOT / "src" / "lineup_agent" / "redaction.py").read_text(encoding="utf-8")
    uploader = UPLOADER.read_text(encoding="utf-8")
    block = vendor_redaction.shared(source, vendor_redaction.SOURCE)
    assert len(block.splitlines()) > 100
    assert vendor_redaction.shared(uploader, UPLOADER) == block
    assert vendor_redaction.main(["--check"]) == 0


def test_the_vendoring_script_puts_the_block_back_in_place():
    source = (ROOT / "src" / "lineup_agent" / "redaction.py").read_text(encoding="utf-8")
    uploader = UPLOADER.read_text(encoding="utf-8")
    start, end = vendor_redaction.block(uploader, UPLOADER)
    stale = uploader[:start] + "# --- shared redaction: begin\nold\n# --- shared redaction: end ---"
    stale += uploader[end:]
    assert vendor_redaction.vendored(source, stale) == uploader
    with pytest.raises(SystemExit):
        vendor_redaction.block("no block here", UPLOADER)


def test_the_uploader_still_parses_as_python_3_9():
    ast.parse(UPLOADER.read_text(encoding="utf-8"), feature_version=(3, 9))


def test_both_layers_are_the_same_functions():
    shared = [
        name
        for name, value in vars(redaction).items()
        if callable(value)
        and getattr(value, "__module__", "") == redaction.__name__
        and name in vars(su)
    ]
    assert len(shared) > 40
    for name in shared:
        server, uploader = getattr(redaction, name), getattr(su, name)
        assert server.__code__.co_code == uploader.__code__.co_code, name
    assert su.clean.__globals__["redact"] is su.redact


@pytest.mark.parametrize("name", ["session_upload.py", "session_remote.py", "install.py"])
def test_no_name_of_a_client_script_is_defined_twice(name):
    """The uploader holds the shared rules and its own code in one file: a function named like
    one of the rules' would silently take its place."""
    seen: set[str] = set()
    for node in ast.parse((UPLOADER.parent / name).read_text(encoding="utf-8")).body:
        if isinstance(node, (ast.FunctionDef, ast.ClassDef)):
            names = [node.name]
        elif isinstance(node, (ast.Assign, ast.AnnAssign)):
            targets = node.targets if isinstance(node, ast.Assign) else [node.target]
            names = [target.id for target in targets if isinstance(target, ast.Name)]
        else:
            names = []
        for found in names:
            assert found not in seen, f"{name} defines {found} twice"
            seen.add(found)


@pytest.mark.parametrize("layer", LAYERS)
@pytest.mark.parametrize(
    "text",
    [
        "the key is ghp\\_{key} here",
        "password%3D{key}",
        "&quot;password&quot;: &quot;{key}&quot;",
        "\\u0070assword={key}",
    ],
)
def test_a_secret_spelled_with_escapes_is_masked(layer, text):
    key = "Zx9" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q"
    masked = LAYERS[layer].redact(text.replace("{key}", key))
    assert key not in masked and "[secret]" in masked
    # An encoded spelling with nothing to hide stays as it was typed.
    assert LAYERS[layer].redact("50%25 of a \\_name\\_") == "50%25 of a \\_name\\_"


# --- The corpus -----------------------------------------------------------------------------


@pytest.mark.parametrize("layer", LAYERS)
@pytest.mark.parametrize("case", MUST_MASK, ids=_id)
def test_every_secret_of_the_corpus_is_masked(layer, case):
    rules = LAYERS[layer]
    text = case["text"]
    redacted = rules.redact(text)
    for leak in case["leaks"]:
        assert leak not in redacted, (case["why"], redacted)
    if "expected" in case:
        assert redacted == case["expected"]
    assert rules.holds_secret(text)
    assert not rules.holds_secret(redacted)
    assert rules.redact(redacted) == redacted
    other = rules.redact(text, "[redacted]")
    assert other == redacted.replace("[secret]", "[redacted]")
    assert not rules.holds_secret(other)


@pytest.mark.parametrize("layer", LAYERS)
@pytest.mark.parametrize("text", MUST_PASS, ids=_id)
def test_ordinary_text_of_the_corpus_is_left_alone(layer, text):
    rules = LAYERS[layer]
    assert rules.redact(text) == text
    assert not rules.holds_secret(text)


@pytest.mark.parametrize("layer", LAYERS)
@pytest.mark.parametrize("case", KNOWN_GAPS, ids=_id)
def test_every_known_gap_still_leaks(layer, case):
    # A gap a rule now covers moves to must_mask.json, and out of the README's list.
    redacted = LAYERS[layer].redact(case["text"])
    for leak in case["leaks"]:
        assert leak in redacted, (case["why"], redacted)


def _user_line(content: Any) -> dict[str, Any]:
    return {
        "type": "user",
        "uuid": "u1",
        "timestamp": "2026-11-28T10:00:00.000Z",
        "sessionId": "3f2a9c1e-0000-4000-8000-000000000001",
        "cwd": "/Users/x/dev/repo",
        "message": {"role": "user", "content": content},
        "origin": {"kind": "human"},
    }


@pytest.mark.parametrize("case", MUST_DROP, ids=_id)
def test_what_claude_code_wraps_never_leaves_the_computer(case):
    message = su.convert(_user_line(case["content"]), 1, su.new_context(), {})
    sent = json.dumps(message)
    for leak in case["leaks"]:
        assert leak not in sent
    assert (message or {}).get("text") == case["text"]


def test_many_different_unclosed_wrappers_stay_linear():
    text = "fix it " + "".join(f"<tag-{n}>x " for n in range(40_000))
    started = time.process_time()
    su.strip_framing(text)
    assert time.process_time() - started < 0.5


def test_a_wrapper_left_open_in_a_cut_block_takes_the_rest():
    block = "please fix it\n<some-new-wrapper>" + "OUTPUT " * (su.SCAN_LIMIT // 7)
    message = su.convert(_user_line(block), 1, su.new_context(), {})
    assert message["text"] == "please fix it"


# --- Failing closed ------------------------------------------------------------------------


@pytest.mark.parametrize("layer", LAYERS)
def test_an_error_while_redacting_masks_the_whole_text(layer, monkeypatch):
    rules = LAYERS[layer]

    def broken(text: str) -> str:
        raise RecursionError("too deep")

    monkeypatch.setattr(rules, "_redacted", broken)
    assert rules.redact("anything at all") == "[secret]"
    assert rules.redact("anything at all", "[redacted]") == "[redacted]"
    assert rules.holds_secret("anything at all")


def test_the_server_logs_a_failed_redaction_without_the_text(monkeypatch, caplog):
    def broken(text: str) -> str:
        raise RecursionError("too deep")

    monkeypatch.setattr(redaction, "_redacted", broken)
    with caplog.at_level("WARNING", logger="lineup_agent.redaction"):
        assert redaction.redact("password hunter22") == "[secret]"
    assert "RecursionError" in caplog.text
    assert "hunter22" not in caplog.text and "too deep" not in caplog.text
    # The uploader has no hook: it masks and goes on.
    assert su._FAILURE_HOOKS == []


def test_empty_text_stays_empty_and_holds_nothing():
    assert redaction.redact("") == ""
    assert redaction.redact(None) is None
    assert not redaction.holds_secret("")


def test_the_internal_mark_in_the_input_is_dropped_not_taken_for_a_mask():
    text = "TOKEN=﷐abc123def"
    assert redaction.redact(text) == "TOKEN=[secret]"
    assert redaction.redact("plain ﷐ text") == "plain  text"
    assert not redaction.holds_secret("plain ﷐ text")


@pytest.mark.parametrize("layer", LAYERS)
def test_redact_data_masks_the_value_it_could_not_redact(layer, monkeypatch):
    rules = LAYERS[layer]

    def broken(name: str) -> str:
        raise ValueError("broken")

    monkeypatch.setattr(rules, "_secret_name", broken)
    record = {"title": "Rotate it", "comments": [{"text": "fine"}], "number": 412}
    assert rules.redact_data(record) == {
        "title": "[secret]",
        "comments": "[secret]",
        "number": "[secret]",
    }
    assert rules.redact_data("plain text") == "plain text"


@pytest.mark.parametrize("layer", LAYERS)
def test_redact_data_masks_a_value_nested_too_deep(layer):
    deep: Any = "password: hunter22"
    for _ in range(3_000):
        deep = {"x": deep}
    redacted = LAYERS[layer].redact_data({"title": "Rotate it", "body": deep})
    assert redacted["title"] == "Rotate it"
    assert "hunter22" not in json.dumps(redacted)


def test_the_uploader_clean_masks_when_redaction_fails(monkeypatch):
    monkeypatch.setattr(su, "_redacted", lambda text: 1 / 0)
    assert su.clean("my key is sk-ant-" + "k" * 30) == "[secret]"


# --- The server's other layers --------------------------------------------------------------


def test_the_config_repo_writer_uses_the_shared_rules_with_its_own_mask():
    note = "Rotate it\npassword: hunter22\n-----BEGIN RSA PRIVATE KEY-----\nMIIEow"
    assert assistant_notes.holds_secret(note)
    redacted = assistant_notes.redact(note)
    assert redacted == "Rotate it\npassword: [redacted]\n[redacted]"
    assert not assistant_notes.holds_secret(redacted)
    with pytest.raises(assistant_notes.HoldsSecret):
        assistant_notes.refuse_secrets(note)
    assistant_notes.refuse_secrets(redacted)
    assert assistant_notes.redact_data({"token": "abc"}) == {"token": "[redacted]"}


@pytest.mark.parametrize(
    "text",
    [case["text"] for case in MUST_MASK] + MUST_PASS,
    ids=lambda text: text[:50],
)
def test_whatever_the_masking_leaves_the_config_repo_writer_takes(text):
    redacted = assistant_notes.redact(text)
    assistant_notes.refuse_secrets(redacted)
    assistant_notes.refuse_secrets(f"---\ntitle: x\n---\n\n- {redacted}\n")


@pytest.mark.parametrize(
    "text",
    [
        "ghp_abcdefgh12",
        "sk-ant-api03-abcdefgh",
        "-----BEGIN OPENSSH PRIVATE KEY-----",
        "PuTTY\nPrivate-Lines: 1\nAAAA",
        "postgres://app:hunter2@db:5432/x",
        "pat abcdefghijklmnopqrstuvwxyz234567abcdefghijklmnopqrst",
        "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjdozj",
    ],
)
def test_the_writes_refuse_key_shapes(text):
    assert redaction.holds_key(text)
    assert assistant_notes.holds_secret(text)
    assert not redaction.holds_key(redaction.redact(text, "[redacted]"))


@pytest.mark.parametrize(
    "text",
    [
        "PASSWORD_MIN_LENGTH=12",
        "tests pass: 4025",
        "changer le mot de passe : routeur",
        'password = input("Password: ")',
        "id -u jane:staff",
        "password: hunter22",
        "postgres://u:${DB_PASSWORD}@h/db",
        "postgres://u:[redacted]@h/db",
        "-----BEGIN CERTIFICATE-----",
        "Mot de passe : celui du coffre",
        "Clé API : hunter22",
    ],
)
def test_the_writes_take_what_only_the_masking_hides(text):
    assert not redaction.holds_key(text)
    assert not assistant_notes.holds_secret(text)


def test_the_session_store_masks_with_the_shared_rules():
    assert hub_sessions.redact is redaction.redact
    assert hub_sessions.clean_text("KEY_TOKEN=env-9f8e7d6c5b4a3210") == "KEY_TOKEN=[secret]"
    # A colour sequence goes whole, not leaving `[0m` between the name and its sign.
    coloured = "\x1b[32mAPI_TOKEN\x1b[0m=Zx9qLm27VbTr84KdPw"
    assert hub_sessions.clean_text(coloured) == "API_TOKEN=[secret]"


# What a person reads as a secret's setting in .env.example, by the end of its name.
_SECRET_SETTING = re.compile(r"(?:TOKEN|SECRET|PASSWORD|KEY|AUTHKEY|PIN|SPIN|PHRASE)")
# Settings that hold a secret with no such word: a client id and secret in base64.
_HINTLESS_SECRETS = {"METEOFRANCE_APPLICATION_ID": "amFuZTpaeDlxTG0yN1ZiVHI4NEtkUHc="}


def _env_example_secrets() -> dict[str, str]:
    settings = {}
    for line in (ROOT / ".env.example").read_text(encoding="utf-8").splitlines():
        found = re.match(r"(?:# )?([A-Z][A-Z0-9_]*)=", line)
        if not found:
            continue
        name = found.group(1)
        if _SECRET_SETTING.fullmatch(name.rsplit("_", 1)[-1]):
            settings[name] = "4829" if name.endswith("PIN") else "Zx9qLm27VbTr84KdQw"
        elif name in _HINTLESS_SECRETS:
            settings[name] = _HINTLESS_SECRETS[name]
    return settings


def test_every_secret_setting_of_the_env_example_is_masked():
    settings = _env_example_secrets()
    assert {"CAR_PIN", "UNLOCK_PHRASE", "GITHUB_TOKEN"} <= set(settings)
    assert "METEOFRANCE_APPLICATION_ID" in settings
    for name, value in settings.items():
        for written in (f"{name}={value}", f"{name}: {value}", f'{{"{name}": "{value}"}}'):
            for rules in LAYERS.values():
                assert value not in rules.redact(written), written
    assert hub_sessions._pr_url("https://github.com/a/b/pull/1?access_token=abc123def") is None
    assert hub_sessions._pr_url("https://github.com/a/b/pull/1") == "https://github.com/a/b/pull/1"


# --- JSON records ---------------------------------------------------------------------------


def test_redact_data_keeps_json_valid_where_a_mask_runs_to_the_end():
    record = {
        "title": "Rotate the key",
        "description": "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA",
        "comments": {"issue/2": {"text": "password='hunter22 and the rest", "file": None}},
        "votes": {"jane": "approved"},
        "number": 412,
        "draft": False,
    }
    redacted = redaction.redact_data(record, "[redacted]")
    assert json.loads(json.dumps(redacted)) == redacted
    assert redacted["description"] == "[redacted]"
    assert redacted["comments"]["issue/2"]["text"] == "password='[redacted]"
    assert redacted["number"] == 412 and redacted["draft"] is False
    assert redacted["title"] == "Rotate the key"


def test_redact_data_masks_the_value_of_a_key_named_like_a_secret():
    redacted = redaction.redact_data({"token": "abc", "api_key": "y", "key": "name", "pat": "1"})
    assert redacted == {"token": "[secret]", "api_key": "[secret]", "key": "name", "pat": "1"}
    assert redaction.redact_data({"password": "", "token": "[secret]"}) == {
        "password": "",
        "token": "[secret]",
    }
    assert redaction.redact_data([{"OPENAI_KEY": "abcd1234efgh5678"}]) == [
        {"OPENAI_KEY": "[secret]"}
    ]


def test_redact_data_masks_whatever_a_secret_key_holds():
    assert redaction.redact_data(("ghp_abcdefgh12345",)) == ("[secret]",)
    redacted = redaction.redact_data(
        {
            "password": 12345678,
            "token": ["abcd1234efgh"],
            "secrets": {"db": "hunter2", "port": 5432, "on": True},
            "max_tokens": 4096,
            "pin_count": 3,
        }
    )
    assert redacted == {
        "password": "[secret]",
        "token": ["[secret]"],
        "secrets": {"db": "[secret]", "port": "[secret]", "on": True},
        "max_tokens": 4096,
        "pin_count": 3,
    }


def test_redact_data_keeps_data_keys_and_every_key_apart():
    record = {"votes": {"token-bot": "approved", "secret-scanner": "changes requested"}}
    assert redaction.redact_data(record, plain_keys=("votes",)) == record
    assert redaction.redact_data({"ghp_abcdefgh12": 1, "ghp_abcdefgh34": 2}) == {
        "[secret]": 1,
        "[secret] (2)": 2,
    }


# --- Invariants -----------------------------------------------------------------------------


def _joins(count: int) -> list[str]:
    """Two or three corpus texts joined, some cut short or cut in the middle."""
    texts = [case["text"] for case in MUST_MASK] + MUST_PASS
    pick = random.Random(20261128)  # noqa: S311 (a fixed sample, not a secret)
    joints = (" ", "\n", "; ", ", ", " && ", "\n\n", "", "}", "#", "=", ": ", "'", '"', "\t")
    joined = []
    for _ in range(count):
        parts = []
        for _ in range(pick.choice((2, 2, 3))):
            text = pick.choice(texts)
            if pick.random() < 0.3:
                start = pick.randrange(len(text))
                text = text[start : start + pick.randrange(1, 80)]
            parts.append(text)
            parts.append(pick.choice(joints))
        joined.append("".join(parts[:-1]))
    return joined


@pytest.mark.parametrize("layer", LAYERS)
def test_redacted_text_holds_nothing_and_stays_as_it_is(layer):
    rules = LAYERS[layer]
    for text in _joins(3_000):
        redacted = rules.redact(text)
        assert not rules.holds_secret(redacted), (text, redacted)
        assert rules.redact(redacted) == redacted, (text, redacted)


# The config sync's SECRET_RE (sync.sh of the private config sync): what it refuses to push.
SYNC_SECRET = re.compile(
    r"sk-ant-[A-Za-z0-9_-]{20,}|xkeysib-[A-Za-z0-9-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}"
    r"|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----"
)
SYNC_SHAPES = [
    "sk-ant-" + "aB3" * 8,
    "xkeysib-" + "a1b2" * 6,
    "ghp_" + "Ab1" * 12,
    "gho_" + "x" * 30,
    "github_pat_" + "A1_" * 8,
    "AKIA" + "Q7ZX" * 4,
    "-----BEGIN PRIVATE KEY-----",
    "-----BEGIN XPRIVATE KEY-----",
]
GLUED_BEFORE = ["", "x", "_", "TOKEN_", "\\n", "\\t", "\x1b[1m", "%3D", "1", "-", "é"]


@pytest.mark.parametrize("shape", SYNC_SHAPES, ids=lambda shape: shape[:12])
@pytest.mark.parametrize("before", GLUED_BEFORE)
def test_whatever_the_sync_refuses_the_writes_refuse_and_the_masking_hides(shape, before):
    text = f'"stdout": "first line{before}{shape} after"'
    assert SYNC_SECRET.search(text)
    assert redaction.holds_key(text)
    for rules in LAYERS.values():
        assert not SYNC_SECRET.search(rules.redact(text)), before
    assert not redaction.holds_key(redaction.redact(text))


@pytest.mark.parametrize("text", [case["text"] for case in MUST_MASK] + MUST_PASS + _joins(500))
def test_every_text_the_sync_refuses_is_refused_by_the_writes(text):
    if SYNC_SECRET.search(text):
        assert redaction.holds_key(text)


@pytest.mark.parametrize(
    "text",
    [
        "hub_sessions_redaction_with_the_shared_rules_and_more_things_x",
        "sk-learn-preprocessing-pipeline-configuration",
        "postgres://user:password@localhost/db",
        "postgres://postgres:postgres@localhost:5432/app",
        "mysql://app:changeme@db/x",
        "https://example.com/reset?token=abc",
        "- 10:02 · Mac: id -u jane:staff",
        "Password manager: 1Password8",
        "Secret Manager (GCP): projects/123456/secrets/foo",
        "Token limit (Fable): 200k-ctx1M",
        "Secret santa budget: 25EUR-max2026",
        "Password reset (flow): sendResetEmail2FA",
        "secret scanning alerts: GHSA-xxxx-1234-abcd",
        "Clé API Acme : DataDome-bloque-le-serveur-2026",
    ],
)
def test_the_writes_take_names_and_example_urls(text):
    assert not redaction.holds_key(text)


@pytest.mark.parametrize(
    "text",
    [
        "hub_" + "aB3dE5" * 8,
        "sk-" + "aB3dE5" * 5,
        "postgres://app:Zx9hunter2@localhost/db",
        "postgres://app:hunter@127.0.0.1/db",
        "https://api.example.com/x?token=aB3dE5fG7hJ9kL2mN4pQ",
        "password=Zx9qLm27VbTr84KdPw",
        "Mot de passe : Zx9qLm27VbTr84KdPw",
        "Clé API : Zx9qLm27VbTr84KdPw",
        "Token GitHub: Zx9qLm27VbTr84KdPw",
        "password: « Zx9qLm27VbTr84KdPw »",
        "PASSWORD=« Zx9qLm27VbTr84KdPw »",
        "mot de passe : « Zx9qLm27VbTr84KdPw »",
        "Clé API : « Zx9qLm27VbTr84KdPw »",
        "token: → Zx9qLm27VbTr84KdPw",
        "password:" + " " * 40 + "Zx9qLm27VbTr84KdPw",
        "API key for prod: Zx9qLm27VbTr84KdPw",
        "Password (prod):\nZx9qLm27VbTr84KdPw",
        "| Clé API | Zx9qLm27VbTr84KdPw |",
        "xcrun notarytool submit a.zip --wait --password Zx9qLm27VbTr84KdQw",
        '["--verbose", "--password", "Zx9qLm27VbTr84KdQw"]',
        '{"DATABASE_URL":"postgres:\\/\\/app:Zx9qLm27VbTr84KdQw@db.internal:5432\\/app"}',
        "https://Zx9qLm27VbTr84KdQw:x-oauth-basic@github.com/a/b",
        "| user | password |\n|---|---|\n| jane | Zx9qLm27VbTr84KdQw |",
        "ghp\\_" + "Ab1" * 12,
        "password%3DZx9qLm27VbTr84KdQw",
        "eyJhbGciOiJkaXIiLCJlbmMiOiJBMjU2R0NNIn0.."
        + "Ab1-" * 4
        + "."
        + "Cd2_" * 8
        + "."
        + "Ef3" * 7,
        "-----begin rsa private key-----\nMIIEowIBAAKCAQEAx7lXq3mE9dGz0FuF1hJkXq",
        "key:\nMIIEowIBAAKCAQEAx7lXq3mE9dGz0FuF1hJkXq",
        "here dckr_pat_" + "Ab1" * 8,
        "ghp_️" + "Ab1" * 12,
    ],
)
def test_the_writes_refuse_real_looking_keys_and_url_passwords(text):
    # A real password on a loopback host is still one: only an example word or the user's
    # own name is taken as a document's.
    assert redaction.holds_key(text)
    assert not redaction.holds_key(redaction.redact_keys(text))


@pytest.mark.parametrize("layer", LAYERS)
def test_a_bound_drops_the_run_it_cuts(layer):
    bounded = LAYERS[layer].bounded
    assert bounded("short", 10) == "short"
    assert bounded("see ghp_" + "a" * 40, 20) == "see "
    assert bounded("x" * 40, 20) == LAYERS[layer].MASK


def test_masking_keys_only_keeps_the_words_around_them():
    text = "token ghp_" + "Ab1" * 12 + " then postgres://a:Zx9hunter2@h/x and password: hunter22"
    assert redaction.redact_keys(text) == (
        "token [secret] then postgres://a:[secret]@h/x and password: hunter22"
    )
    assert redaction.redact_keys("") == ""


# --- Speed ----------------------------------------------------------------------------------


@pytest.mark.parametrize(
    "text",
    [
        "A" * 30_000 + "_PASSWORD=x",
        'password="' + "a" * 30_000,
        "x_token='" * 4_000,
        '--token "' * 4_000,
        "curl " + "-u a:b " * 4_000,
        "sort -u a:b; " * 3_000,
        "-----END RSA PRIVATE KEY-----\n" * 1_000,
        "MIIEow\n" * 5_000 + "-----END RSA PRIVATE KEY-----",
        "?token=" * 4_000,
        "&sig=a" * 4_000,
        "abcdefghijklmnopqrstuvwxyz234567" * 1_000,
        "password: str = " * 2_000,
        "TOKEN=$X" * 4_000,
        "token = get(x)." * 2_000,
        "Private-Lines: 1\n" * 2_000,
        "https://u:p@" * 3_000,
        "private key " + "-" * 36_000,
        "private key " + "-" * 36_000 + "END RSA PRIVATE KEY-----",
        "private key -----BEGIN RSA PRIVATE KEY-----\n" + "-" * 36_000,
        "x " + "-a " * 10_000,
        "password: abc123x, " * 3_000,
        "Authorization: " + "x" * 30_000,
        "DB_PASSWORD=a" + ",b" * 10_000,
        "curl -sSu a:b " * 3_000,
        "docker exec c " * 2_000 + "curl -u a:b",
        "x = $(" * 5_000,
        "token = f(" * 4_000,
        "\\" * 20_000 + '"password": ',
        "password = a.b or " * 3_000,
        'password = x if y else "' * 3_000,
        "PASSWORD=;" * 6_000,
        "curl -u a:'" * 4_000,
        "curl -u a:b\\ " * 4_000,
        'password="a"b' * 4_000,
        "x['token'] = " * 4_000,
        "-----BEGIN PRIVATE KEY-----\n" * 1_500,
        "-----BEGIN PRIVATE KEY-----\n" + "QUJD" * 9_000,
        "-----BEGIN PRIVATE KEY-----\\n" + "QUJD\\n" * 6_000,
        "x" + "_ghp" * 9_000,
        "%3A%2F%2Fa%3A" * 2_700,
        "%3A%2F%2Fa%3A" * 2_700 + "%40",
        "[secret]&sig=a" * 2_500,
        "user,password\n" + "a,b\n" * 10_000,
        "| password |\n" * 10_000,
        "<th>Password</th>" * 4_000 + "<td>x</td>" * 4_000,
        "%3D" * 10_000,
        "&quot;" * 6_000,
        "\\_" * 15_000,
        "password = <<EOF\n" * 3_000,
        "MIIEowIBAAKCAQEA" * 2_000,
        "MIIEowIBAAKCAQEA\n" * 2_000,
        '-----BEGIN PRIVATE KEY-----\\n" +\n' * 2_000,
        ("AKIA" + "Q7ZX" * 4 + " ") * 2_000,
        "Password\n" * 10_000,
        "## Password\n\n\n" * 5_000,
        "ghp_\n" * 8_000,
        "eyJhbGciOi.." * 3_000,
        "amFuZTpa" * 5_000,
        "abcd-efgh-ijkl-mnop " * 3_000,
        "define('password', " * 3_000,
        "--a --b " * 6_000,
        "smtp://" + "a@b" * 5_000 + ":",
        "//a:" * 8_000,
        "\x1b[1m" * 8_000 + "password=x",
        "echo x | " * 4_000 + "base64",
        *(
            hint + blank * 36_000 + tail
            for hint in (
                "password",
                "key",
                "token",
                "password,",
                "identified by",
                "x-api-key",
                "--password",
                "<td>password</td>",
                "mot de passe",
                "app password",
                "Clé API",
                "| password |",
                "requirepass",
            )
            for blank in (" ", "\t", " ")
            for tail in ("", "x")
        ),
        "password" + " " * 36_000 + "->",
        "password ->" + " " * 36_000 + "|",
        "password " + " " * 36_000 + "# x",
        "<td>password</td>" + " " * 36_000 + "<td>x",
        "| password | " + " " * 36_000 + "`x",
        # A strong name assigned a bracket that does not close, at the server's bound.
        *(
            (unit * (36_384 // len(unit) + 1))[:36_384]
            for unit in (
                'password={"a":1 ',
                "password: [ x ",
                "token = {{ a ",
                "password = ( x ",
                "user, password = { a ",
                "password=().",
                "password=()",
                "password=(]",
                "password: [ x\n",
                "password: « x ",
                "Password:\nx\n",
                "API key for x: y ",
            )
        ),
    ],
    ids=lambda text: repr(text[:20]) + str(len(text)),
)
@pytest.mark.parametrize("check", ("redact", "holds_key"))
@pytest.mark.parametrize("layer", LAYERS)
def test_redaction_stays_linear(layer, check, text):
    if check == "holds_key" and layer == "uploader":
        pytest.skip("the uploader has no write check")
    # CPU time: on a loaded machine, wall-clock time says nothing of the rules. The slowest
    # input here takes 0.4 s on a Mac and half as long again on a CI runner, in linear time;
    # a rule gone superlinear goes far past the budget.
    started = time.process_time()
    getattr(LAYERS[layer], check)(text)
    assert time.process_time() - started < 1.0
