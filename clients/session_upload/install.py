"""Sets a computer up for Lineup with one code: its Claude Code sessions sent to the hub and,
when the app asked for it, driven from the app (docs/sessions.md, "Adding a computer").

The hub serves this file at ``/hub/v1/computers/install`` with its address and the digests of
the scripts written in; ``install.sh`` runs it, from the line the app shows:

    curl -fsSL https://agent.example.com/hub/v1/computers/install.sh | sh -s -- ABCDE-FGHJK

In order: the scripts downloaded into Claude Code's hooks folder and checked against their
digests; the setup code traded once for the pairing codes it stands for; the uploader paired,
its hooks added, the status line wrapped, the last 30 days sent; with a runner, the runner
paired, the folder the app gave allowed, the runner turned on and kept running at login.

Safe to run again: what is paired and still works stays as it is (no second device in the
app), the scripts and the hooks are brought up to date, the runner's service restarted on the
new script. Without a code it only updates. Standard library only, Python 3.9 or later,
macOS, Linux and Windows (Git Bash).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

# Written by the hub when it serves this file (hub_computer_setup.py); empty in the repository.
HUB_URL = ""
DIGESTS: dict[str, str] = {}

SCRIPTS = ("session_upload.py", "session_remote.py", "statusline.py")
TIMEOUT = 60
LOCAL = ("localhost", "127.0.0.1", "::1")


class Stop(Exception):
    """Ends the setup with a sentence for the person, and nothing else run."""


def say(text: str) -> None:
    print(text, flush=True)


def step(text: str) -> None:
    say(f"\n> {text}")


def claude_dir() -> Path:
    configured = os.environ.get("CLAUDE_CONFIG_DIR")
    return Path(configured).expanduser() if configured else Path.home() / ".claude"


def upload_home() -> Path:
    moved = os.environ.get("SESSION_UPLOAD_HOME")
    return Path(moved).expanduser() if moved else claude_dir() / "session-upload"


def check_url(url: str) -> str:
    """HTTPS only (plain HTTP on this computer itself, for a hub run locally): the setup code
    and the tokens never travel in clear."""
    parts = urllib.parse.urlsplit(url.strip())
    if parts.scheme != "https" and not (parts.scheme == "http" and parts.hostname in LOCAL):
        raise Stop("The hub's address must start with https://: copy the line from the app.")
    if not parts.hostname:
        raise Stop("The hub's address has no host name: copy the line from the app.")
    return url.strip().rstrip("/")


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """A redirect is an error: urllib would carry the token along, even to another host."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: ANN001, ANN201
        return None


_OPENER = urllib.request.build_opener(_NoRedirect)


def _open(target: str | urllib.request.Request) -> Any:
    return _OPENER.open(target, timeout=TIMEOUT)


def request(
    method: str, url: str, body: dict[str, Any] | None = None, token: str | None = None
) -> tuple[int, Any]:
    """The status and the JSON answer; 0 when the hub could not be reached."""
    headers = {"Accept": "application/json", "User-Agent": "lineup-install"}
    data = None
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = f"Bearer {token}"
    call = urllib.request.Request(url, data=data, headers=headers, method=method)  # noqa: S310
    try:
        with _open(call) as answer:
            status, raw = answer.status, answer.read()
    except urllib.error.HTTPError as error:
        status, raw = error.code, error.read()
    except (urllib.error.URLError, OSError):
        return 0, None
    try:
        return status, json.loads(raw or b"null")
    except ValueError:
        return status, None


def download(base: str, name: str, target: Path) -> None:
    """One script from the hub, checked against the digest the hub wrote in, then moved in
    place in one step (a hook running meanwhile reads the old file or the new one)."""
    url = f"{base}/computers/install/files/{name}"
    try:
        with _open(url) as answer:
            data = answer.read()
    except (urllib.error.URLError, OSError) as error:
        raise Stop(f"Could not download {name} ({error}): run the line again.") from None
    expected = DIGESTS.get(name)
    if expected and hashlib.sha256(data).hexdigest() != expected:
        raise Stop(f"{name} did not arrive whole (its digest differs): run the line again.")
    target.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=str(target.parent), prefix=f".{name}.")
    with os.fdopen(handle, "wb") as out:
        out.write(data)
    os.replace(temporary, target)


def run(script: Path, *args: str, check: bool = True) -> int:
    """One of the scripts' own commands, with this Python, isolated (-I) as its hooks run."""
    code = subprocess.call([sys.executable, "-I", str(script), *args])  # noqa: S603
    if code and check:
        raise Stop(f"Stopped: '{script.name} {args[0]}' failed (above). Nothing else ran.")
    return code


def saved_token(path: Path) -> str | None:
    try:
        token = path.read_text(encoding="utf-8").splitlines()[0].strip()
    except (OSError, IndexError):
        return None
    return token or None


def still_paired(base: str, path: Path) -> bool | None:
    """Whether the token kept in ``path`` still works on this hub: None when there is none,
    True too when the hub cannot be reached (nothing is paired twice on a doubt)."""
    token = saved_token(path)
    if token is None:
        return None
    status, _ = request("GET", f"{base}/devices/me", token=token)
    return status != 401


def claim(base: str, code: str) -> dict[str, Any] | None:
    """The pairing codes a setup code stands for; None when it is unknown, used or expired."""
    status, answer = request("POST", f"{base}/computers/claim", {"code": code})
    if status == 200 and isinstance(answer, dict) and answer.get("uploader_code"):
        return answer
    if status == 404:
        return None
    if status == 429:
        raise Stop("Too many tries: wait a minute, then run the line again.")
    if status == 0:
        raise Stop("The hub cannot be reached: check the network, then run the line again.")
    raise Stop(f"The hub refused the setup code (HTTP {status}): get a new line from the app.")


def parse(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="install.py", description="Set up this computer for Lineup."
    )
    parser.add_argument("code", nargs="?", help="the setup code the app shows (ten minutes, once)")
    parser.add_argument("--url", default=HUB_URL, help="the hub's address, .../hub/v1")
    parser.add_argument("--days", type=float, default=30, help="history sent once (days)")
    parser.add_argument(
        "--no-statusline", action="store_true", help="leave the status line as it is"
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse(argv)
    try:
        return setup(args)
    except Stop as stop:
        say(f"\n{stop}")
        return 1


def setup(args: argparse.Namespace) -> int:
    if not args.url:
        raise Stop("No hub address: copy the whole line from the Lineup app.")
    base = check_url(args.url)
    hooks = claude_dir() / "hooks"
    uploader, runner, statusline = (hooks / name for name in SCRIPTS)
    home = upload_home()

    step(f"Downloading Lineup's scripts into {hooks}")
    for name in SCRIPTS:
        download(base, name, hooks / name)
    say("  done: " + ", ".join(SCRIPTS))

    uploading = still_paired(base, home / "token")
    driving = still_paired(base, home / "runner-token")
    codes: dict[str, Any] = {}
    if args.code:
        claimed = claim(base, args.code)
        if claimed is None and not uploading:
            raise Stop(
                "This setup code is unknown, already used or expired: get a new line from the app."
            )
        if claimed is None:
            say("\nThis setup code was used or expired: this computer stays paired as it is.")
        codes = claimed or {}
    elif not uploading:
        raise Stop("This computer is not set up yet: copy the whole line from the Lineup app.")

    machine = ["--machine", codes["machine"]] if codes.get("machine") else []
    paired_now = False
    if not uploading and codes.get("uploader_code"):
        step("Pairing: this computer sends its Claude Code sessions to Lineup")
        run(uploader, "pair", "--url", base, "--code", codes["uploader_code"], *machine)
        paired_now = True
    elif codes:
        say("\nAlready sending its sessions: kept as it is.")
    step("Adding Lineup's hooks to Claude Code (yours stay as they are)")
    run(uploader, "hooks", "install")
    if not args.no_statusline:
        step("Wrapping the status line, for the plan's gauges (yours keeps showing)")
        run(statusline, "install", check=False)
    if paired_now:
        step(f"Sending the last {args.days:g} days once")
        run(uploader, "backfill", "--days", str(args.days), check=False)

    runner_now, runner_stopped = False, 0
    if codes.get("runner_code") and not driving:
        step("Pairing the runner: Lineup can drive Claude Code sessions here")
        run(runner, "pair", "--url", base, "--code", codes["runner_code"], *machine)
        runner_now = True
    if runner_now or driving:
        folder = codes.get("folder")
        if folder:
            path = os.path.realpath(os.path.expanduser(folder))
            step(f"Letting Lineup start sessions in {path}")
            if run(runner, "allow", path, "--default", check=False):
                say(f"  Skipped: create it, then run: {sys.executable} -I {runner} allow {path}")
        if runner_now:
            run(runner, "on")
        step("Keeping the runner running at login")
        runner_stopped = run(runner, "service", "install", check=False)

    step("Checking")
    run(uploader, "status", "--check", check=False)
    if runner_stopped:
        raise Stop(
            "Not finished: the scripts are installed, but the runner did not start (above), so "
            "Lineup cannot drive sessions here.\n"
            f"Start it with: {sys.executable} -I {runner} service install"
        )
    say("\nDone: this computer shows in Lineup, Settings > Devices.")
    return 0


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(errors="replace")  # a Windows console without UTF-8
    sys.exit(main())
