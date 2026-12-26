"""A computer set up with one code and one command (hub_computer_setup.py,
clients/session_upload/install.py and install.sh, docs/sessions.md "Adding a computer")."""

from __future__ import annotations

import hashlib
import importlib.util
import re
import shutil
import subprocess
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from lineup_agent import main
from lineup_agent.hub_store import HubStore
from tests.test_hub_sessions_remote import AGENT_TOKEN, BASE, bearer, pair
from tests.test_hub_sessions_remote import client as _client
from tests.test_hub_sessions_remote import env as _env

env, client = _env, _client

CLIENTS = Path(__file__).resolve().parents[1] / "clients" / "session_upload"
SCRIPTS = ("session_upload.py", "session_remote.py", "statusline.py")
CODE = re.compile(r"^[2-9A-Z]{5}-[2-9A-Z]{5}$")


@pytest.fixture
def app_token(client) -> str:
    return pair(client, "app")


def web_token(client) -> str:
    minted = client.post(
        f"{BASE}/pairing-codes", json={"kind": "app"}, headers=bearer(AGENT_TOKEN)
    ).json()
    answer = client.post(
        f"{BASE}/devices/pair",
        json={"code": minted["code"], "platform": "macos", "client": "web"},
    )
    return answer.json()["token"]


def setup(client, token: str, **body):
    return client.post(f"{BASE}/computers/setup", json=body, headers=bearer(token))


def claim(client, code: str):
    return client.post(f"{BASE}/computers/claim", json={"code": code})


# --- The app's side ----------------------------------------------------------------------


def test_the_about_route_lists_the_feature(client, app_token):
    answer = client.get(f"{BASE}/about", headers=bearer(app_token))
    assert "computers_setup" in answer.json()["features"]


def test_one_code_and_the_line_that_uses_it(client, app_token):
    answer = setup(client, app_token, machine="laptop", drive=True, folder="~/dev")
    assert answer.status_code == 201, answer.text
    data = answer.json()
    assert CODE.match(data["code"])
    assert data["machine"] == "laptop" and data["drive"] is True and data["folder"] == "~/dev"
    assert data["command"] == (
        f"curl -fsSL https://testserver/hub/v1/computers/install.sh | sh -s -- {data['code']}"
    )
    assert (
        data["update_command"] == "curl -fsSL https://testserver/hub/v1/computers/install.sh | sh"
    )


def test_a_browser_sets_up_sending_but_never_driving(client):
    token = web_token(client)
    refused = setup(client, token, machine="laptop", drive=True)
    assert refused.status_code == 403
    assert refused.json()["code"] == "untrusted_pairing"
    assert setup(client, token, machine="laptop").status_code == 201


@pytest.mark.parametrize("machine", ["", "Mac Book", "-mac", "x" * 41, None, 3])
def test_a_computer_needs_a_short_name(client, app_token, machine):
    answer = setup(client, app_token, machine=machine)
    assert answer.status_code == 422
    assert answer.json()["field"] == "machine"


def test_an_uploader_token_cannot_mint_one(client):
    token = pair(client, "uploader", "mac")
    assert setup(client, token, machine="mac").status_code == 403


def test_a_hub_reached_in_plain_http_offers_no_line(env, monkeypatch):
    monkeypatch.setenv("PUBLIC_URL", "http://192.168.1.50:8000")
    from lineup_agent.config import get_settings

    get_settings.cache_clear()
    with TestClient(main.app) as test_client:
        token = pair(test_client, "app")
        answer = setup(test_client, token, machine="mac")
    assert answer.status_code == 409
    assert answer.json()["code"] == "needs_https"


# --- The claim ---------------------------------------------------------------------------


def test_the_code_is_traded_once_for_the_computers_pairing_codes(client, app_token):
    code = setup(client, app_token, machine="laptop", drive=True, folder="~/dev").json()["code"]
    answer = claim(client, code.lower().replace("-", ""))
    assert answer.status_code == 200, answer.text
    data = answer.json()
    assert data["machine"] == "laptop" and data["folder"] == "~/dev"
    for kind in ("uploader", "runner"):
        paired = client.post(
            f"{BASE}/devices/pair",
            json={"code": data[f"{kind}_code"], "platform": "linux", "machine": "laptop"},
        )
        assert paired.status_code == 201, paired.text
        assert paired.json()["device"]["kind"] == kind
    assert claim(client, code).status_code == 404


def test_without_driving_there_is_no_runner_code(client, app_token):
    code = setup(client, app_token, machine="mac", folder="~/dev").json()["code"]
    data = claim(client, code).json()
    assert data["uploader_code"] and data["runner_code"] is None and data["folder"] is None


def my_machine(client, token: str):
    devices = client.get(f"{BASE}/devices", headers=bearer(token)).json()["devices"]
    return next(device for device in devices if device["is_me"])["machine"]


def test_the_app_that_sets_up_its_own_computer_takes_its_name(client, app_token):
    code = setup(client, app_token, machine="laptop", this_device=True).json()["code"]
    assert my_machine(client, app_token) is None
    assert claim(client, code).status_code == 200
    assert my_machine(client, app_token) == "laptop"


def test_without_this_device_the_app_keeps_no_machine(client, app_token):
    code = setup(client, app_token, machine="laptop").json()["code"]
    claim(client, code)
    assert my_machine(client, app_token) is None


def test_an_app_that_already_names_a_computer_keeps_it(client, app_token):
    client.patch(f"{BASE}/devices/me", json={"machine": "mac"}, headers=bearer(app_token))
    code = setup(client, app_token, machine="laptop", this_device=True).json()["code"]
    claim(client, code)
    assert my_machine(client, app_token) == "mac"


def test_this_device_is_a_yes_or_no(client, app_token):
    answer = setup(client, app_token, machine="laptop", this_device="yes")
    assert answer.status_code == 422
    assert answer.json()["field"] == "this_device"


def test_the_agent_has_no_device_to_link(client):
    answer = setup(client, AGENT_TOKEN, machine="laptop", this_device=True)
    assert answer.status_code == 201
    assert claim(client, answer.json()["code"]).status_code == 200


def test_a_setup_code_pairs_nothing_itself(client, app_token):
    code = setup(client, app_token, machine="mac").json()["code"]
    paired = client.post(f"{BASE}/devices/pair", json={"code": code, "platform": "macos"})
    assert paired.status_code == 404
    assert claim(client, code).status_code == 200


def test_an_ordinary_pairing_code_is_no_setup_code(client):
    minted = client.post(
        f"{BASE}/pairing-codes", json={"kind": "uploader"}, headers=bearer(AGENT_TOKEN)
    ).json()
    assert claim(client, minted["code"]).status_code == 404


def test_a_code_of_a_device_revoked_since_is_refused(client, app_token):
    code = setup(client, app_token, machine="mac").json()["code"]
    me = client.get(f"{BASE}/devices/me", headers=bearer(app_token)).json()["device"]["id"]
    other = pair(client, "app")
    assert client.delete(f"{BASE}/devices/{me}", headers=bearer(other)).status_code == 204
    assert claim(client, code).status_code == 404


def test_claims_share_the_pairing_budget(client):
    statuses = [claim(client, "AAAAA-AAAAA").status_code for _ in range(6)]
    assert statuses[:5] == [404] * 5 and statuses[5] == 429


def test_the_store_counts_a_wrong_claim_against_every_live_code(tmp_path):
    store = HubStore(tmp_path / "hub.sqlite")
    minted = store.mint_setup_code({"machine": "mac"}, "agent", trusted=True)
    assert store.claim_setup("WRONG-CODES") is None
    row = store._db.execute("SELECT failed_attempts FROM pairing_codes").fetchone()
    assert row[0] == 1
    assert store.claim_setup(minted.code) == ({"machine": "mac"}, "agent", True)


# --- What the computer downloads ---------------------------------------------------------


def test_the_bootstrap_carries_the_hubs_address(client, tmp_path):
    answer = client.get(f"{BASE}/computers/install.sh")
    assert answer.status_code == 200
    assert answer.headers["cache-control"] == "no-store"
    assert "HUB_URL='https://testserver/hub/v1'\n" in answer.text
    script = tmp_path / "install.sh"
    script.write_text(answer.text)
    if sh := shutil.which("sh"):
        assert subprocess.run([sh, "-n", str(script)], check=False).returncode == 0  # noqa: S603


def test_the_installer_carries_the_hubs_address_and_the_digests(client):
    answer = client.get(f"{BASE}/computers/install")
    assert answer.status_code == 200
    text = answer.text
    assert 'HUB_URL = "https://testserver/hub/v1"\n' in text
    for name in SCRIPTS:
        digest = hashlib.sha256((CLIENTS / name).read_bytes()).hexdigest()
        assert f'"{name}": "{digest}"' in text
    compile(text, "install.py", "exec")


@pytest.mark.parametrize("name", SCRIPTS)
def test_each_script_is_served_as_it_is(client, name):
    answer = client.get(f"{BASE}/computers/install/files/{name}")
    assert answer.status_code == 200
    assert answer.content == (CLIENTS / name).read_bytes()


@pytest.mark.parametrize(
    "name", ["install.py", "install.sh", "README.md", "..%2Fpyproject.toml", "x.py"]
)
def test_nothing_else_is_served(client, name):
    assert client.get(f"{BASE}/computers/install/files/{name}").status_code == 404


# --- The installer, on the computer ------------------------------------------------------

URL = "https://agent.example.com/hub/v1"


class Hub:
    """What the installer asks the hub, answered as a test says."""

    def __init__(self) -> None:
        self.valid: set[str] = set()
        self.claims: dict[str, dict] = {}
        self.asked: list[tuple[str, str]] = []

    def __call__(self, method, url, body=None, token=None):
        path = url.removeprefix(URL)
        self.asked.append((method, path))
        if path == "/devices/me":
            return (200, {}) if token in self.valid else (401, None)
        if path == "/computers/claim":
            found = self.claims.pop(body["code"], None)
            return (200, found) if found else (404, None)
        raise AssertionError(path)


@pytest.fixture
def installer(tmp_path, monkeypatch):
    spec = importlib.util.spec_from_file_location("lineup_install", CLIENTS / "install.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    monkeypatch.setenv("CLAUDE_CONFIG_DIR", str(tmp_path / "claude"))
    monkeypatch.delenv("SESSION_UPLOAD_HOME", raising=False)
    calls: list[list[str]] = []

    def download(base, name, target):
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes((CLIENTS / name).read_bytes())

    def call(command):
        assert command[:2] == [sys.executable, "-I"]
        calls.append([Path(command[2]).name, *command[3:]])
        return 0

    hub = Hub()
    monkeypatch.setattr(module, "download", download)
    monkeypatch.setattr(module, "request", hub)
    monkeypatch.setattr(module.subprocess, "call", call)
    monkeypatch.setattr(module, "claude_here", lambda: True)
    monkeypatch.setattr(module, "other_agents", list)
    module.calls = calls
    module.hub = hub
    module.home = tmp_path / "claude" / "session-upload"
    return module


def paired(installer, *names: str) -> None:
    installer.home.mkdir(parents=True, exist_ok=True)
    for name in names:
        (installer.home / name).write_text(f"hub_{name}\nhttps://agent.example.com\n")
        installer.hub.valid.add(f"hub_{name}")


def test_a_new_computer_gets_everything_in_order(installer, tmp_path):
    folder = tmp_path / "dev"
    folder.mkdir()
    installer.hub.claims["ABCDE-FGHJK"] = {
        "machine": "laptop",
        "uploader_code": "UP12",
        "runner_code": "RN34",
        "folder": str(folder),
    }
    assert installer.main(["ABCDE-FGHJK", "--url", URL]) == 0
    assert installer.calls == [
        ["session_upload.py", "pair", "--url", URL, "--code", "UP12", "--machine", "laptop"],
        ["session_upload.py", "hooks", "install"],
        ["statusline.py", "install"],
        ["session_upload.py", "backfill", "--days", "30"],
        ["session_remote.py", "pair", "--url", URL, "--code", "RN34", "--machine", "laptop"],
        ["session_remote.py", "allow", str(folder.resolve()), "--default"],
        ["session_remote.py", "on"],
        ["session_remote.py", "service", "install"],
        ["session_upload.py", "status", "--check"],
    ]


def test_sending_only_leaves_the_runner_alone(installer):
    installer.hub.claims["CODE"] = {"machine": "mac", "uploader_code": "UP12", "runner_code": None}
    assert installer.main(["CODE", "--url", URL, "--no-statusline"]) == 0
    scripts = {call[0] for call in installer.calls}
    assert "session_remote.py" not in scripts and "statusline.py" not in scripts


def test_a_computer_with_codex_only_gets_nothing_of_claude_code_s(installer, monkeypatch, capsys):
    monkeypatch.setattr(installer, "claude_here", lambda: False)
    monkeypatch.setattr(installer, "other_agents", lambda: ["Codex"])
    installer.hub.claims["CODE"] = {"machine": "mac", "uploader_code": "UP12", "runner_code": None}
    assert installer.main(["CODE", "--url", URL]) == 0
    assert [call[:2] for call in installer.calls] == [
        ["session_upload.py", "pair"],
        ["session_upload.py", "backfill"],
        ["session_remote.py", "service"],
        ["session_upload.py", "status"],
    ]
    out = capsys.readouterr().out
    assert "found here: Codex" in out and "cannot drive anything here" in out
    assert "Claude Code (" not in out and "run this line again" in out


def test_codex_s_hook_comes_with_the_runner_only(installer, monkeypatch):
    monkeypatch.setattr(installer, "other_agents", lambda: ["Codex", "Gemini CLI"])
    paired(installer, "token", "runner-token")
    assert installer.main(["--url", URL]) == 0
    hook = ["session_remote.py", "codex-hook", "install", "--if-present"]
    service = ["session_remote.py", "service", "install"]
    assert installer.calls.index(hook) < installer.calls.index(service)
    installer.calls.clear()
    (installer.home / "runner-token").unlink()
    assert installer.main(["--url", URL]) == 0
    assert service in installer.calls and hook not in installer.calls


def test_a_background_program_that_does_not_start_stops_nothing(installer, monkeypatch, capsys):
    monkeypatch.setattr(installer, "other_agents", lambda: ["Codex"])
    paired(installer, "token")
    monkeypatch.setattr(
        installer.subprocess, "call", lambda c: int(c[3:] == ["service", "install"])
    )
    assert installer.main(["--url", URL]) == 0
    assert "sent only when you run" in capsys.readouterr().out


def test_what_is_here_is_told_from_what_each_agent_leaves(tmp_path, monkeypatch):
    spec = importlib.util.spec_from_file_location("lineup_install4", CLIENTS / "install.py")
    fresh = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fresh)
    for name in ("CLAUDE_CONFIG_DIR", "CODEX_HOME", "COPILOT_HOME", "GEMINI_CLI_HOME"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.delenv("XDG_DATA_HOME", raising=False)
    monkeypatch.setattr(fresh.Path, "home", lambda: tmp_path)
    monkeypatch.setattr(fresh.shutil, "which", lambda name: None)
    # Our own scripts in Claude Code's folder do not make a Claude Code.
    (tmp_path / ".claude" / "hooks").mkdir(parents=True)
    (tmp_path / ".claude" / "session-upload").mkdir()
    assert not fresh.claude_here() and fresh.other_agents() == []
    (tmp_path / ".claude" / "projects").mkdir()
    (tmp_path / ".cursor" / "projects").mkdir(parents=True)
    assert fresh.claude_here() and fresh.other_agents() == ["Cursor"]
    monkeypatch.setattr(fresh.shutil, "which", lambda name: name == "codex" or None)
    assert fresh.other_agents() == ["Codex", "Cursor"]


def test_uninstall_takes_out_what_was_added_and_keeps_the_pairing(installer, capsys):
    paired(installer, "token", "runner-token")
    hooks = installer.home.parent / "hooks"
    for name in SCRIPTS:
        installer.download(URL, name, hooks / name)
    (hooks / "mine.sh").write_text("mine")
    assert installer.main(["--uninstall", "--url", URL]) == 0
    assert installer.calls == [
        ["session_remote.py", "service", "uninstall"],
        ["session_remote.py", "codex-hook", "uninstall", "--if-present"],
        ["session_upload.py", "hooks", "uninstall"],
        ["statusline.py", "uninstall"],
    ]
    assert [p.name for p in hooks.iterdir()] == ["mine.sh"] and installer.hub.asked == []
    assert (installer.home / "token").exists()
    assert str(installer.home) in capsys.readouterr().out


def test_uninstall_of_nothing_says_so(installer, capsys):
    assert installer.main(["--uninstall", "--url", URL]) == 0
    out = capsys.readouterr().out
    assert installer.calls == [] and "Nothing to take out" in out and "Done" not in out


def test_run_again_it_pairs_nothing_twice_and_updates(installer):
    paired(installer, "token", "runner-token")
    installer.hub.claims["CODE"] = {"machine": "mac", "uploader_code": "UP", "runner_code": "RN"}
    assert installer.main(["CODE", "--url", URL]) == 0
    assert not any(call[1] in ("pair", "backfill", "on") for call in installer.calls)
    assert ["session_upload.py", "hooks", "install"] in installer.calls
    assert ["session_remote.py", "service", "install"] in installer.calls


def test_without_a_code_a_computer_set_up_is_updated(installer):
    paired(installer, "token", "runner-token")
    assert installer.main(["--url", URL]) == 0
    assert ("POST", "/computers/claim") not in installer.hub.asked
    assert ["session_remote.py", "service", "install"] in installer.calls


def test_a_runner_that_did_not_start_is_said_and_nothing_is_called_done(
    installer, monkeypatch, capsys
):
    paired(installer, "token", "runner-token")
    asked: list[list[str]] = []

    def call(command):
        asked.append([Path(command[2]).name, *command[3:]])
        return 1 if command[3:] == ["service", "install"] else 0

    monkeypatch.setattr(installer.subprocess, "call", call)
    assert installer.main(["--url", URL]) == 1
    out = capsys.readouterr().out
    assert "the runner did not start" in out and "service install" in out
    assert "Done:" not in out
    assert asked[-1] == ["session_upload.py", "status", "--check"]


def test_a_used_code_on_a_computer_set_up_still_updates(installer):
    paired(installer, "token")
    assert installer.main(["USED", "--url", URL]) == 0
    assert ["session_upload.py", "hooks", "install"] in installer.calls
    assert not any(call[0] == "session_remote.py" for call in installer.calls)


def test_a_revoked_computer_pairs_again(installer):
    paired(installer, "token")
    installer.hub.valid.clear()
    installer.hub.claims["CODE"] = {"machine": "mac", "uploader_code": "UP12", "runner_code": None}
    assert installer.main(["CODE", "--url", URL]) == 0
    assert installer.calls[0][:2] == ["session_upload.py", "pair"]


@pytest.mark.parametrize("argv", [["USED"], []])
def test_a_new_computer_without_a_good_code_is_told_to_copy_the_line(installer, argv, capsys):
    assert installer.main([*argv, "--url", URL]) == 1
    assert installer.calls == []
    assert "line from the" in capsys.readouterr().out


def test_a_failed_pairing_stops_before_touching_claude_code(installer, monkeypatch):
    installer.hub.claims["CODE"] = {"machine": "mac", "uploader_code": "BAD", "runner_code": None}
    monkeypatch.setattr(installer.subprocess, "call", lambda command: 1)
    assert installer.main(["CODE", "--url", URL]) == 1


@pytest.mark.parametrize("url", ["http://agent.example.com/hub/v1", "ftp://x/hub/v1", ""])
def test_only_https_is_taken(installer, url):
    assert installer.main(["CODE", "--url", url]) == 1
    assert installer.hub.asked == [] and installer.calls == []


def test_a_script_that_arrives_damaged_is_refused(tmp_path, monkeypatch):
    class Answer:
        def __enter__(self):
            return self

        def __exit__(self, *exc):
            return False

        def read(self):
            return b"evil"

    spec = importlib.util.spec_from_file_location("lineup_install2", CLIENTS / "install.py")
    fresh = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fresh)
    fresh.DIGESTS = {"session_upload.py": "0" * 64}
    monkeypatch.setattr(fresh, "_open", lambda url: Answer())
    target = tmp_path / "hooks" / "session_upload.py"
    with pytest.raises(fresh.Stop, match="digest"):
        fresh.download(URL, "session_upload.py", target)
    assert not target.exists()


def test_a_redirect_never_carries_the_token_on():
    import http.server
    import threading

    spec = importlib.util.spec_from_file_location("lineup_install3", CLIENTS / "install.py")
    fresh = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fresh)
    seen: list[str] = []

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):  # noqa: N802
            seen.append(self.path)
            if self.path == "/devices/me":
                self.send_response(302)
                self.send_header("Location", "/elsewhere")
            else:
                self.send_response(200)
            self.send_header("Content-Length", "0")
            self.end_headers()

        def log_message(self, *args):
            pass

    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        url = f"http://127.0.0.1:{server.server_port}/devices/me"
        status, _ = fresh.request("GET", url, token="hub_secret")
    finally:
        server.shutdown()
    assert status == 302 and seen == ["/devices/me"]


def test_the_bootstrap_without_an_address_runs_nothing():
    sh = shutil.which("sh")
    if not sh:
        pytest.skip("no sh")
    done = subprocess.run(  # noqa: S603
        [sh, str(CLIENTS / "install.sh"), "CODE"], capture_output=True, text=True, check=False
    )
    assert done.returncode == 2 and "from the Lineup app" in done.stderr
