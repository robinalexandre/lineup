#!/usr/bin/env python3
"""Claude Code's status line, wrapped: keeps the plan's usage it shows for the uploader.

Claude Code hands its status line a JSON object on standard input each time it redraws it;
for a Pro, Max or Ultra plan that object carries ``rate_limits`` (the 5-hour and weekly
windows: the share used and the reset time). This script keeps those numbers, and only
those, in ``~/.claude/session-upload/rate-limits.json``; the uploader's Stop hook sends
them to the Hub (docs/hub-api.md §8.6). No request, no model call: what Claude Code already
computed is read on its way to the screen.

Your own status line keeps working: the command you had runs as before, with the same
input, and what it prints is what Claude Code shows. Standard library only, Python 3.9 or
later, macOS, Linux and Windows.

    python3 -I statusline.py install          # wraps the status line of settings.json
    python3 -I statusline.py wrap "COMMAND"   # or name the command to wrap yourself
    python3 -I statusline.py show             # what is wrapped, what was seen last
    python3 -I statusline.py uninstall        # puts your status line back
"""

from __future__ import annotations

import contextlib
import json
import math
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

WINDOWS = ("five_hour", "seven_day")
# A redraw comes at most every 300 ms; the file is rewritten when a window changes, else
# once a minute, so its time says how fresh it is.
REFRESH_SECONDS = 60.0
INPUT_LIMIT = 1024 * 1024
COMMAND_TIMEOUT = 10.0
OWN = "statusline.py"


def claude_dir(env: dict[str, str] | None = None) -> Path:
    env = dict(os.environ if env is None else env)
    return Path(env.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")


def home_dir(env: dict[str, str] | None = None) -> Path:
    return claude_dir(env) / "session-upload"


def limits_file(home: Path) -> Path:
    return home / "rate-limits.json"


def wrap_file(home: Path) -> Path:
    return home / "statusline.json"


def read_json(path: Path, default: Any) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, RecursionError):
        return default


def write_json(path: Path, data: Any) -> None:
    """Written whole or not at all, mode 600 in a folder of mode 700."""
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    temporary = path.with_name(f"{path.name}.{os.getpid()}.tmp")
    fd = os.open(str(temporary), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(json.dumps(data, ensure_ascii=True, indent=1))
    if os.name != "nt":
        with contextlib.suppress(OSError):
            os.chmod(temporary, 0o600)
    os.replace(temporary, path)


def _number(value: Any) -> float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return float(value) if math.isfinite(value) else None


def _epoch(value: Any) -> float | None:
    """Epoch seconds, as the status line sends them; milliseconds are recognised."""
    number = _number(value)
    if number is None or number <= 0:
        return None
    return number / 1000 if number > 1e11 else number


def window(value: Any) -> dict[str, float] | None:
    """A window as kept: the share used (0 to 100) and when it resets (epoch seconds)."""
    if not isinstance(value, dict):
        return None
    used = _number(value.get("used_percentage"))
    if used is None:
        used = _number(value.get("utilization"))
    resets_at = _epoch(value.get("resets_at"))
    if used is None or resets_at is None:
        return None
    return {"used_percentage": round(min(max(used, 0.0), 1000.0), 2), "resets_at": resets_at}


def limits_of(payload: Any) -> dict[str, Any] | None:
    """The windows of a status line's input, None when it carries none (an API key, a
    session before its first answer)."""
    if not isinstance(payload, dict) or not isinstance(payload.get("rate_limits"), dict):
        return None
    found = {name: window(payload["rate_limits"].get(name)) for name in WINDOWS}
    if not any(found.values()):
        return None
    return {name: value for name, value in found.items() if value}


def keep(home: Path, windows: dict[str, Any], source: str, now: float | None = None) -> bool:
    """Writes the windows seen when they changed or the file is a minute old. A window
    missing from them is unknown now (the status line drops one past its reset)."""
    now = time.time() if now is None else now
    path = limits_file(home)
    before = read_json(path, {})
    same = isinstance(before, dict) and all(
        before.get(name) == windows.get(name) for name in WINDOWS
    )
    seen = _number(before.get("observed_at")) if isinstance(before, dict) else None
    if same and seen is not None and 0 <= now - seen < REFRESH_SECONDS:
        return False
    write_json(path, {"observed_at": now, "source": source, **windows})
    return True


def wrapped_command(home: Path) -> str | None:
    data = read_json(wrap_file(home), {})
    command = data.get("command") if isinstance(data, dict) else None
    return command if isinstance(command, str) and command.strip() else None


def _shell(command: str) -> list:
    """Runs a status line command the way Claude Code does: a POSIX shell, Git Bash on
    Windows when there is one."""
    if os.name == "nt":
        bash = os.environ.get("CLAUDE_CODE_GIT_BASH_PATH") or shutil.which("bash")
        return [bash, "-c", command] if bash else ["cmd", "/c", command]
    return ["/bin/sh", "-c", command]


def run_wrapped(command: str, raw: bytes) -> bytes:
    """The user's own status line, given the same input; what it prints, or nothing."""
    try:
        done = subprocess.run(  # noqa: S603 (the user's own status line, as Claude Code runs it)
            _shell(command),
            input=raw,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=COMMAND_TIMEOUT,
            check=False,
        )
    except (OSError, subprocess.SubprocessError, ValueError):
        return b""
    return done.stdout or b""


def status_line(home: Path, raw: bytes) -> bytes:
    try:
        payload = json.loads(raw.decode("utf-8", errors="replace"))
    except (ValueError, RecursionError):
        payload = None
    windows = limits_of(payload)
    if windows is not None:
        with contextlib.suppress(OSError):
            keep(home, windows, "statusline")
    command = wrapped_command(home)
    return run_wrapped(command, raw) if command else b""


# --- Setting it up ---------------------------------------------------------------------


def own_command() -> str:
    """The status line command that runs this script (``py -3 -I`` on Windows)."""
    script = Path(__file__).resolve()
    python = "py -3 -I" if os.name == "nt" else "python3 -I"
    return f'{python} "{script.as_posix()}"'


def _is_own(command: Any) -> bool:
    return isinstance(command, str) and OWN in command


def wrap(home: Path, command: str) -> None:
    if _is_own(command):
        raise SystemExit("That is this script: name the status line command you had before.")
    write_json(wrap_file(home), {"command": command})


def install(claude: Path, home: Path) -> str:
    """Puts this script in settings.json's statusLine and keeps the command it held, which
    keeps running. A copy of settings.json is left next to it first."""
    settings_path = claude / "settings.json"
    settings = read_json(settings_path, None) if settings_path.exists() else {}
    if not isinstance(settings, dict):
        raise SystemExit(f"{settings_path} is not a JSON object: edit it by hand (README).")
    line = settings.get("statusLine")
    line = dict(line) if isinstance(line, dict) else {}
    if _is_own(line.get("command")):
        return "Already installed."
    if isinstance(line.get("command"), str) and line["command"].strip():
        wrap(home, line["command"])
    if settings_path.exists():
        shutil.copyfile(settings_path, settings_path.with_name("settings.json.before-statusline"))
    line.update({"type": "command", "command": own_command()})
    settings["statusLine"] = line
    text = json.dumps(settings, indent=2, ensure_ascii=False) + "\n"
    temporary = settings_path.with_name(f"settings.json.{os.getpid()}.tmp")
    temporary.write_text(text, encoding="utf-8")
    os.replace(temporary, settings_path)
    kept = wrapped_command(home)
    return f"Installed; your status line runs as before: {kept}" if kept else "Installed."


def uninstall(claude: Path, home: Path) -> str:
    settings_path = claude / "settings.json"
    settings = read_json(settings_path, None)
    line = settings.get("statusLine") if isinstance(settings, dict) else None
    if (
        not isinstance(settings, dict)
        or not isinstance(line, dict)
        or not _is_own(line.get("command"))
    ):
        return "Not installed in settings.json."
    kept = wrapped_command(home)
    if kept:
        line["command"] = kept
    else:
        settings.pop("statusLine")
    temporary = settings_path.with_name(f"settings.json.{os.getpid()}.tmp")
    temporary.write_text(
        json.dumps(settings, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
    )
    os.replace(temporary, settings_path)
    with contextlib.suppress(OSError):
        wrap_file(home).unlink()
    return f"Your status line is back: {kept}" if kept else "Status line removed."


def show(home: Path) -> str:
    kept = wrapped_command(home)
    lines = [f"Wrapped command: {kept or 'none'}"]
    seen = read_json(limits_file(home), None)
    if isinstance(seen, dict) and _number(seen.get("observed_at")):
        lines.append(f"Last seen: {time.ctime(seen['observed_at'])} ({seen.get('source')})")
        for name in WINDOWS:
            value = seen.get(name)
            if isinstance(value, dict):
                resets = time.ctime(value["resets_at"])
                lines.append(f"  {name}: {value['used_percentage']}%, resets {resets}")
    else:
        lines.append("Nothing seen yet (a plan's limits show after Claude's first answer).")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    home = home_dir()
    if not args:
        raw = sys.stdin.buffer.read(INPUT_LIMIT)
        out = status_line(home, raw)
        sys.stdout.buffer.write(out)
        sys.stdout.flush()
        return 0
    command = args[0]
    if command == "wrap" and len(args) == 2:
        wrap(home, args[1])
        print(f"Wrapped: {args[1]}")
    elif command == "install" and len(args) == 1:
        print(install(claude_dir(), home))
    elif command == "uninstall" and len(args) == 1:
        print(uninstall(claude_dir(), home))
    elif command == "show" and len(args) == 1:
        print(show(home))
    else:
        print("usage: statusline.py [install | wrap COMMAND | show | uninstall]", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
