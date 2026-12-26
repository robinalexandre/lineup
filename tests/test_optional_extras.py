"""The agent starts without any optional extra: the Docker image installs only "documents"
by default, and `pip install .` none. A feature whose library is missing stays off; its
module must not be imported by the app before that is decided."""

from __future__ import annotations

import subprocess
import sys
import textwrap

# The top-level modules of every optional extra of pyproject.toml (crypt and hub included:
# a plain `pip install ".[documents]"` has neither).
OPTIONAL_MODULES = [
    "androidtvremote2",
    "av",
    "claude_agent_sdk",
    "copilot",
    "cryptography",
    "faster_whisper",
    "fpdf",
    "h2",
    "kb",
    "patchright",
    "pdfminer",
    "pyatv",
    "pyicloud",
    "pypetkitapi",
    "pytr",
    "resvg_py",
    "srptools",
    "weasyprint",
]

SCRIPT = textwrap.dedent(
    """
    import importlib.abc
    import sys

    BLOCKED = set(sys.argv[1].split(","))

    class Block(importlib.abc.MetaPathFinder):
        def find_spec(self, name, path=None, target=None):
            if name.split(".")[0] in BLOCKED:
                raise ModuleNotFoundError(f"No module named {name!r}", name=name)
            return None

    sys.meta_path.insert(0, Block())
    import lineup_agent.main  # noqa: F401
    """
)


def test_the_app_imports_without_any_optional_extra():
    result = subprocess.run(  # noqa: S603 - this interpreter, a fixed script
        [sys.executable, "-c", SCRIPT, ",".join(OPTIONAL_MODULES)],
        capture_output=True,
        text=True,
        timeout=120,
    )
    assert result.returncode == 0, result.stderr[-2000:]
