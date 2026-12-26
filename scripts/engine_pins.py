#!/usr/bin/env python3
"""Print the pin of a new version of an engine's program, for src/lineup_agent/engine_cli.py,
from the checksums its vendor publishes. Standard library only.

    python3 scripts/engine_pins.py claude-code 2.1.340
    python3 scripts/engine_pins.py codex 0.175.0
    python3 scripts/engine_pins.py opencode 2.6.8
    python3 scripts/engine_pins.py copilot 1.0.130
    python3 scripts/engine_pins.py claude-code --latest [--min-age-days 2]

Claude Code: the release's manifest.json on downloads.claude.ai, the same file Anthropic's
installer checks against. Its version goes with the SDK release that bundles it
(_cli_version.py): --latest finds the newest SDK out for that many days and writes every pin
of the pair (engine_cli.py, pyproject.toml, coder/Dockerfile), or nothing when it is there.

Codex, Copilot, OpenCode: GitHub's own SHA-256 digest of each release archive; each archive is
then downloaded (some 120 to 190 MB each), checked against that digest, and the program inside
is hashed too.
"""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import re
import sys
import tarfile
import urllib.request
from datetime import UTC, datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SDK_RELEASES = "https://pypi.org/pypi/claude-agent-sdk/json"
VERSION = r"\d+\.\d+\.\d+"
CLAUDE_CODE = "https://downloads.claude.ai/claude-code-releases"
PLATFORMS = (
    "linux-x64",
    "linux-arm64",
    "linux-x64-musl",
    "linux-arm64-musl",
    "darwin-arm64",
    "darwin-x64",
)
CODEX_RELEASE = "https://api.github.com/repos/openai/codex/releases/tags/rust-v{version}"
OPENCODE_RELEASE = "https://api.github.com/repos/anomalyco/opencode/releases/tags/v{version}"
OPENCODE_PLATFORMS = ("linux-x64", "linux-arm64")
CODEX_CHECKS = """
Before taking a new Codex (src/lineup_agent/engine_codex.py):
- `codex features list`: every feature that is on and lets it act by itself is in OFF. Code
  mode (code_mode, code_mode_only, code_mode_host) stays there: what it runs is no item.
- signed in to a plan, with no codex-code-mode-host beside it, the new Codex calls a tool of
  the agent's and searches the web: its list of models (`codex debug models`) says how each
  model gets its tools, which engine_cli.codex_catalog sets back to "direct";
- the archive still holds Codex alone, and the program that runs code for it is still named
  codex-code-mode-host (CODE_MODE_HOST);
- the approval policy still asks for every command, even ls (APPROVAL_POLICY)."""
CODEX_TARGETS = (
    "x86_64-unknown-linux-musl",
    "aarch64-unknown-linux-musl",
    "aarch64-apple-darwin",
    "x86_64-apple-darwin",
)
COPILOT_RELEASE = "https://api.github.com/repos/github/copilot-cli/releases/tags/v{version}"
COPILOT_TARGETS = (
    "linux-x64",
    "linux-arm64",
    "linuxmusl-x64",
    "linuxmusl-arm64",
    "darwin-arm64",
    "darwin-x64",
)
COPILOT_CHECKS = """
Before taking a new Copilot (src/lineup_agent/engine_copilot.py):
- it goes with the SDK release made for it (`CLI_VERSION` in copilot/_cli_version.py): bump
  COPILOT_SDK and microsoft-copilot-sdk in pyproject.toml together with it;
- run tests/copilot_live.py against the new pair: the model must be offered the agent's tools
  and nothing else, and a call to `bash` must not run;
- the events of `copilot/_generated/session_events.py`: one that says Copilot acted by itself
  belongs in ACTS."""


def fetch(url: str) -> bytes:
    if not url.startswith("https://"):
        raise SystemExit(f"refused: {url}")
    with urllib.request.urlopen(url, timeout=120) as response:  # noqa: S310 (https only)
        return response.read()


def fetch_json(url: str) -> dict:
    return json.loads(fetch(url))


def claude_code(version: str) -> str:
    manifest = fetch_json(f"{CLAUDE_CODE}/{version}/manifest.json")
    if manifest.get("version") != version:
        raise SystemExit(f"the manifest is for {manifest.get('version')!r}, not {version}")
    lines = [f'CLAUDE_CODE = _claude_code(\n    "{version}",\n    {{']
    for key in PLATFORMS:
        entry = manifest["platforms"][key]
        checksum, size = entry["checksum"], int(entry["size"])
        if not re.fullmatch(r"[0-9a-f]{64}", checksum):
            raise SystemExit(f"{key}: not a SHA-256: {checksum!r}")
        lines.append(f'        "{key}": ("{checksum}", {size}),')
    lines.append("    },\n)")
    return "\n".join(lines)


def program_sha256(archive: bytes, member: str) -> str:
    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        source = tar.extractfile(tar.getmember(member))
        if source is None:
            raise SystemExit(f"{member}: not a regular file")
        return hashlib.sha256(source.read()).hexdigest()


def codex(version: str) -> str:
    names = {target: f"codex-{target}" for target in CODEX_TARGETS}
    return github_pins("CODEX = _codex(", version, CODEX_RELEASE, names)


def opencode(version: str) -> str:
    names = dict.fromkeys(OPENCODE_PLATFORMS, "opencode")
    return github_pins("OPENCODE = _opencode(", version, OPENCODE_RELEASE, names, "opencode-")


def copilot(version: str) -> str:
    names = dict.fromkeys(COPILOT_TARGETS, "copilot")
    return github_pins("COPILOT = _copilot(", version, COPILOT_RELEASE, names, "copilot-")


def github_pins(
    start: str, version: str, release_url: str, members: dict[str, str], prefix: str = "codex-"
) -> str:
    """members: per target, the program's name inside its archive."""
    release = fetch_json(release_url.format(version=version))
    assets = {asset["name"]: asset for asset in release.get("assets", [])}
    lines = [f'{start}\n    "{version}",\n    {{']
    for target, member in members.items():
        asset = assets[f"{prefix}{target}.tar.gz"]
        digest = str(asset.get("digest") or "").removeprefix("sha256:")
        if not re.fullmatch(r"[0-9a-f]{64}", digest):
            raise SystemExit(f"{target}: GitHub gives no SHA-256 for the archive")
        archive = fetch(asset["browser_download_url"])
        if hashlib.sha256(archive).hexdigest() != digest or len(archive) != asset["size"]:
            raise SystemExit(f"{target}: the archive doesn't match GitHub's digest")
        inside = program_sha256(archive, member)
        lines.append(f'        "{target}": ("{digest}", {asset["size"]}, "{inside}"),')
    lines.append("    },\n)")
    return "\n".join(lines)


def numbers(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split("."))


def newest_sdk(min_age: timedelta) -> tuple[str, dict]:
    """The newest SDK release whose files are all older than ``min_age``, and its source
    package: (version, the file's entry on PyPI)."""
    before = datetime.now(UTC) - min_age
    ready = {}
    for version, files in fetch_json(SDK_RELEASES)["releases"].items():
        source = next((f for f in files if f["packagetype"] == "sdist"), None)
        if source is None or not re.fullmatch(VERSION, version):
            continue
        if any(f["yanked"] or _uploaded(f) > before for f in files):
            continue
        ready[version] = source
    if not ready:
        raise SystemExit("PyPI lists no SDK release old enough")
    version = max(ready, key=numbers)
    return version, ready[version]


def _uploaded(file: dict) -> datetime:
    return datetime.fromisoformat(file["upload_time_iso_8601"])


def bundled_claude_code(source: dict) -> str:
    """The Claude Code version an SDK release was made with, read from its source package."""
    archive = fetch(source["url"])
    if hashlib.sha256(archive).hexdigest() != source["digests"]["sha256"]:
        raise SystemExit("the SDK's archive doesn't match PyPI's digest")
    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as tar:
        for member in tar.getmembers():
            if member.name.endswith("/claude_agent_sdk/_cli_version.py") and member.isfile():
                text = tar.extractfile(member).read().decode()
                if found := re.search(rf'__cli_version__ = "({VERSION})"', text):
                    return found[1]
    raise SystemExit("the SDK's archive names no Claude Code version")


def write_pins(root: Path, sdk: str, cli: str, block: str) -> None:
    edits = {
        "src/lineup_agent/engine_cli.py": [
            (rf'^CLAUDE_AGENT_SDK = "{VERSION}"$', f'CLAUDE_AGENT_SDK = "{sdk}"'),
            (r"^CLAUDE_CODE = _claude_code\(\n.*?^\)$", block),
        ],
        "pyproject.toml": [(rf"claude-agent-sdk=={VERSION}", f"claude-agent-sdk=={sdk}")],
        "coder/Dockerfile": [
            (rf"claude-agent-sdk=={VERSION}", f"claude-agent-sdk=={sdk}"),
            (rf"@anthropic-ai/claude-code@{VERSION}", f"@anthropic-ai/claude-code@{cli}"),
        ],
    }
    written = {}
    for name, changes in edits.items():
        text = (root / name).read_text()
        for pattern, new in changes:
            text, count = re.subn(pattern, lambda _, new=new: new, text, flags=re.M | re.S)
            if count != 1:
                raise SystemExit(f"{name}: {count} matches for {pattern!r}, expected one")
        written[name] = text
    for name, text in written.items():
        (root / name).write_text(text)


def formatted(block: str) -> str:
    """The block as `ruff format` leaves it, so the bump needs nothing installed."""
    return re.sub(
        r'^        (".*?"): \((".*?"), (\d+)\),$',
        r"        \1: (\n            \2,\n            \3,\n        ),",
        block,
        flags=re.M,
    )


def latest(root: Path, min_age: timedelta) -> str | None:
    """Writes the newest pair's pins; what changed in one line, None when already there."""
    current = re.search(
        rf'^CLAUDE_AGENT_SDK = "({VERSION})"$',
        (root / "src/lineup_agent/engine_cli.py").read_text(),
        flags=re.M,
    )[1]
    sdk, source = newest_sdk(min_age)
    if numbers(sdk) <= numbers(current):
        return None
    cli = bundled_claude_code(source)
    write_pins(root, sdk, cli, formatted(claude_code(cli)))
    return f"Claude Code {cli} (claude-agent-sdk {sdk})"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("program", choices=["claude-code", "codex", "copilot", "opencode"])
    parser.add_argument("version", nargs="?", default="", help="an exact version, e.g. 2.1.340")
    parser.add_argument("--latest", action="store_true", help="write the newest pair's pins")
    parser.add_argument("--min-age-days", type=float, default=2)
    args = parser.parse_args(argv)
    if args.latest:
        if args.program != "claude-code" or args.version:
            parser.error("--latest is for claude-code, without a version")
        if changed := latest(ROOT, timedelta(days=args.min_age_days)):
            print(changed)
        return 0
    if not re.fullmatch(VERSION, args.version):
        parser.error("an exact version, like 2.1.340")
    pins = {
        "claude-code": claude_code,
        "codex": codex,
        "copilot": copilot,
        "opencode": opencode,
    }
    print(pins[args.program](args.version))
    print("\nThen run `ruff format src/lineup_agent/engine_cli.py`.", file=sys.stderr)
    if checks := {"codex": CODEX_CHECKS, "copilot": COPILOT_CHECKS}.get(args.program):
        print(checks, file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
