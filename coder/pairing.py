"""Pairing the coder's uploader and runner with the hub, on the agent's word (docs/sessions.md).

The agent mints a pairing code for each (it alone holds the means to) and hands it over on
``POST /pairing``; the coder never holds a secret of the agent's. What is already paired is
never touched, so a pairing the user made, or revoked from the app, stays as it is: the
agent asks ``GET /pairing`` first and only mints what is missing.

The runner, once paired here, is turned on and allowed every checkout of the repositories
folder by its folder name, the first one alphabetically being the default. A checkout the
runner was already allowed (or that the user took back) is not allowed again.
"""

from __future__ import annotations

import importlib.util
import logging
import os
import sys
from pathlib import Path
from types import ModuleType
from typing import Any

log = logging.getLogger("coder.pairing")

REMOTE = Path(
    os.environ.get(
        "CODER_REMOTE",
        Path(__file__).resolve().parents[1] / "clients" / "session_upload" / "session_remote.py",
    )
)
REPOS = Path(os.environ.get("CODER_REPOS", "/work/repos"))
MACHINE = "coder"
AUTO_ALLOWED = "auto_allowed"


def remote() -> ModuleType:
    """session_remote.py, which loads the uploader beside it."""
    spec = importlib.util.spec_from_file_location("session_remote", REMOTE)
    if spec is None or spec.loader is None:
        raise ImportError(f"no session runner at {REMOTE}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def state(sr: ModuleType) -> dict[str, bool]:
    return {
        "uploader": sr.su.Paths.default(hook=True).token.exists(),
        "runner": sr.Files.default().token.exists(),
    }


def checkouts() -> list[Path]:
    try:
        found = [p for p in REPOS.iterdir() if p.is_dir() and (p / ".git").exists()]
    except OSError:
        return []
    return sorted(found, key=lambda p: p.name)


def allow_checkouts(sr: ModuleType, files: Any) -> list[str]:
    config = sr.load_config(files)
    done = list(config.get(AUTO_ALLOWED) or [])
    added: list[str] = []
    for folder in checkouts():
        name = folder.name
        if name in done or name in config["repos"] or not sr.REPO_ID.fullmatch(name):
            continue
        config["repos"][name] = os.path.realpath(folder)
        done.append(name)
        added.append(name)
    if added:
        config[AUTO_ALLOWED] = done
        if not config.get("default"):
            config["default"] = sorted(config["repos"])[0]
        sr.save_config(files, config)
    return added


def pair(
    hub_url: str, uploader_code: str | None, runner_code: str | None, sr: ModuleType | None = None
) -> dict[str, Any]:
    """Pairs what has a code and is not paired yet, then sets the runner up if it is paired.
    Says what is paired afterwards and what went wrong, by name."""
    sr = sr or remote()
    files = sr.Files.default()
    paths = sr.su.Paths.default(hook=True)
    before = state(sr)
    errors: dict[str, str] = {}
    if uploader_code and not before["uploader"]:
        try:
            sr.su.pair(paths, hub_url, uploader_code, None, MACHINE)
        except (ValueError, sr.su.HubError, sr.su.Unreachable) as error:
            errors["uploader"] = str(error)
    if runner_code and not before["runner"]:
        try:
            sr.pair(files, hub_url, runner_code, "coder runner", MACHINE)
        except (ValueError, sr.su.HubError, sr.su.Unreachable) as error:
            errors["runner"] = str(error)
    after = state(sr)
    if after["runner"]:
        config = sr.load_config(files)
        turned_on = not before["runner"]
        if turned_on:
            config["enabled"] = True
            sr.save_config(files, config)
        added = allow_checkouts(sr, files)
        if turned_on:
            log.info("The coder's runner is paired and on; allowed: %s", ", ".join(added) or "-")
            sr.tell_hub(files)
        elif added:
            log.info("Allowed in the runner: %s", ", ".join(added))
            if config["enabled"]:
                sr.tell_hub(files)
    for name, message in errors.items():
        log.warning("Pairing the coder's %s failed: %s", name, message)
    return {**after, **({"errors": errors} if errors else {})}
