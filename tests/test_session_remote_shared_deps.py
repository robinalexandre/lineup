"""A session in a worktree whose node_modules or .venv is shared with the main checkout:
Claude Code is told, and a command that would change those folders always asks the app,
whatever the project's allow rules say. Real git repositories, a fake hub and a stand-in
for Claude Code that runs the runner's hooks in Claude Code's order."""

from __future__ import annotations

import io
import json
import subprocess
import sys
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import BRANCH, NEW, command, runner, sr
from test_session_remote_setup import node_project

hub, files, repo, paired = base.hub, base.files, base.repo, base.paired


# --- Which commands change the shared folders -------------------------------------------


@pytest.mark.parametrize(
    "line",
    [
        "npm install",
        "npm i left-pad",
        "npm ci",
        "npm uninstall left-pad",
        "npm update",
        "npm audit fix",
        "npm --prefix web install",
        "pnpm add left-pad",
        "pnpm -r update",
        "yarn",
        "yarn add left-pad",
        "yarn workspace app add left-pad",
        "bun add left-pad",
        "bun i",
        "pip install requests",
        "pip3 install -r requirements.txt",
        "pip3.12 uninstall -y requests",
        ".venv/bin/pip install requests",
        "python -m pip install requests",
        "python3 -m pip uninstall -y requests",
        ".venv/bin/python -mpip install requests",
        "uv pip install requests",
        "uv add requests",
        "uv sync",
        "uv venv",
        "poetry install",
        "poetry add requests",
        "poetry remove requests",
        "pipenv install requests",
        "python -m venv .venv",
        "rm -rf node_modules",
        "rm -rf ./node_modules/",
        "rm -fr web/node_modules",
        "rm -rf .venv",
        "find node_modules -name '*.map' -delete",
        "sudo npm i -g left-pad",
        "env CI=1 npm ci",
        "CI=1 npm ci",
        "C:/nodejs/npm.cmd install",
    ],
)
def test_a_command_that_changes_the_shared_folders_is_found(line):
    assert sr.dependency_commands(line), line


@pytest.mark.parametrize(
    "line",
    [
        "npm test",
        "npm run build",
        "npm run test -- --watch",
        "npm ls",
        "npx vitest run",
        "pnpm run lint",
        "yarn test",
        "yarn --version",
        "bun run dev",
        "pip --version",
        "pip list",
        "pip show requests",
        "uv run pytest",
        "uv lock",
        "poetry run pytest",
        "python -m pytest -q",
        "rm build/app.js",
        "ls node_modules",
        "cat .venv/pyvenv.cfg",
        'git commit -m "npm install left-pad"',
        "grep -rn 'pip install' docs",
        "echo hello",
        "echo 'an open quote",
    ],
)
def test_a_command_that_leaves_them_alone_is_not(line):
    assert sr.dependency_commands(line) == [], line


@pytest.mark.parametrize(
    ("line", "parts"),
    [
        ("cd web && npm i left-pad", ["npm i left-pad"]),
        ("npm test && npm install left-pad", ["npm install left-pad"]),
        ("npm test; rm -rf node_modules", ["rm -rf node_modules"]),
        ("npm test || npm ci", ["npm ci"]),
        ("(cd web; pnpm add left-pad)", ["pnpm add left-pad"]),
        ("npm test\nnpm install left-pad", ["npm install left-pad"]),
        ("cat names | xargs npm uninstall", ["npm uninstall"]),
        ('bash -c "npm ci"', ["npm ci"]),
        ("sh -lc 'cd web && yarn'", ["yarn"]),
        ("eval npm ci", ["npm ci"]),
        ("cmd /c npm install left-pad", ["npm install left-pad"]),
        ("echo $(npm i)", ["npm i"]),
        ("echo `npm i`", ["npm i"]),
        ("cd web && npm test && npm run build", []),
    ],
)
def test_chained_commands_are_split_and_each_part_judged(line, parts):
    assert sr.dependency_commands(line) == parts


@pytest.mark.parametrize(
    "line",
    ["echo 'npm install", 'x="$(npm ci)"', "ls 'node_modules", "npm i " + "x " * 20_000],
)
def test_in_doubt_the_whole_line_asks(line):
    assert sr.dependency_commands(line) == [line.strip()]


def test_odd_input_is_no_command():
    assert sr.dependency_commands(None) == []
    assert sr.dependency_commands(["npm", "ci"]) == []


# --- The PreToolUse hook ----------------------------------------------------------------


def bash(line: str, session: str = NEW) -> dict:
    return {
        "hook_event_name": "PreToolUse",
        "session_id": session,
        "tool_name": "Bash",
        "tool_input": {"command": line},
    }


def test_the_guard_asks_with_its_reason(files):
    answer = sr.shared_guard(files, bash("npm install left-pad"))
    output = answer["hookSpecificOutput"]
    assert output["hookEventName"] == "PreToolUse"
    assert output["permissionDecision"] == "ask"
    assert output["permissionDecisionReason"] == sr.SHARED_REASON
    assert sr.SHARED_REASON == "changes node_modules/.venv shared with your main checkout"


def test_the_guard_lets_everything_else_through(files):
    assert sr.shared_guard(files, bash("npm test")) == {}
    assert sr.shared_guard(files, {"tool_name": "Edit", "tool_input": {"file_path": "x"}}) == {}
    assert sr.shared_guard(files, {"tool_name": "Bash", "tool_input": "npm ci"}) == {}


def remember(files, *rules: str) -> None:
    updates = [
        {
            "type": "addRules",
            "rules": [
                {"toolName": r.split("(", 1)[0], "ruleContent": r.split("(", 1)[1][:-1]}
                if "(" in r
                else {"toolName": r}
                for r in rules
            ],
            "behavior": "allow",
            "destination": "session",
        }
    ]
    sr.remember_rules(files, NEW, updates)


def test_what_the_user_allowed_for_the_session_is_not_asked_again(files):
    remember(files, "Bash(npm install left-pad)", "Bash(pip install:*)")
    assert sr.shared_guard(files, bash("npm install left-pad")) == {}
    assert sr.shared_guard(files, bash("pip install requests")) == {}
    assert sr.shared_guard(files, bash("cd web && pip install requests")) == {}
    # Not covered: another command, another session, a part left out of the rule.
    assert sr.shared_guard(files, bash("npm ci")) == sr.SHARED_ASK
    assert sr.shared_guard(files, bash("pip install requests", base.SESSION)) == sr.SHARED_ASK
    assert sr.shared_guard(files, bash("pip install requests && npm ci")) == sr.SHARED_ASK


@pytest.mark.parametrize(
    ("rule", "covered"),
    [
        ("Bash", True),
        ("Bash(npm i:*)", True),
        ("Bash(npm i *)", True),
        ("Bash(npm install:*)", False),
        ("Bash(npm*)", False),
        ("Bash(npm i left-pad)", True),
        ("Read", False),
    ],
)
def test_a_session_rule_covers_as_claude_code_reads_it(rule, covered):
    assert sr._rule_covers(rule, "npm i left-pad", "npm i left-pad") is covered


def hook_answer(line: str, request: dict) -> dict:
    """A hook's command line run as Claude Code runs it: by a shell, the request on stdin."""
    done = subprocess.run(  # noqa: S602 (the runner's own hook command, as Claude Code runs it)
        line, shell=True, input=json.dumps(request), capture_output=True, text=True
    )
    assert done.returncode == 0, done.stderr
    return json.loads(done.stdout)


def test_the_guard_runs_as_claude_code_starts_it(paired):
    line = sr.guard_command(paired.home)
    assert hook_answer(line, bash("npm ci")) == sr.SHARED_ASK
    assert hook_answer(line, bash("npm test")) == {}


def test_a_guard_that_cannot_read_its_input_asks(files):
    assert sr.run_shared_guard(files, io.StringIO("not json")) == sr.SHARED_ASK
    assert sr.run_shared_guard(files, io.StringIO("[]")) == {}


# --- The prompt the app gets ------------------------------------------------------------


def test_the_prompt_says_why_in_a_linked_worktree_only():
    request = {"tool_name": "Bash", "tool_input": {"command": "npm install left-pad"}}
    sent = sr.prompt_of(request, shared=True)
    assert sent["risk"]["level"] == "high"
    assert sent["risk"]["reasons"][0] == sr.SHARED_REASON
    # "Always" offers the exact command, as the forced prompt comes with no suggestion.
    assert sent["session_rules"] == ["Bash(npm install left-pad)"]
    plain = sr.prompt_of(request)
    assert sr.SHARED_REASON not in plain["risk"]["reasons"] and plain["session_rules"] == []
    other = sr.prompt_of({"tool_name": "Bash", "tool_input": {"command": "npm test"}}, shared=True)
    assert other["risk"] == {"level": "normal", "reasons": []}


def test_claude_code_s_own_suggestion_is_kept_when_it_has_one():
    request = {
        "tool_name": "Bash",
        "tool_input": {"command": "npm install left-pad"},
        "permission_suggestions": [
            {
                "type": "addRules",
                "rules": [{"toolName": "Bash", "ruleContent": "npm install:*"}],
                "behavior": "allow",
                "destination": "localSettings",
            }
        ],
    }
    assert sr.prompt_of(request, shared=True)["session_rules"] == ["Bash(npm install:*)"]


def test_always_for_this_session_then_runs_without_asking(paired, hub):
    hub.answer = {"decision": "allow", "scope": "session"}
    request = {
        "session_id": NEW,
        "tool_name": "Bash",
        "tool_input": {"command": "npm install left-pad"},
    }
    answer = sr.permission(
        paired,
        "rc_00000000000000a1",
        "run-1234-abcd",
        io.StringIO(json.dumps(request)),
        shared=True,
    )
    decision = answer["hookSpecificOutput"]["decision"]
    assert decision["updatedPermissions"][0]["rules"] == [
        {"toolName": "Bash", "ruleContent": "npm install left-pad"}
    ]
    (prompt,) = hub.prompts.values()
    assert prompt["risk"]["reasons"][0] == sr.SHARED_REASON
    assert sr.shared_guard(paired, bash("npm install left-pad")) == {}
    assert sr.shared_guard(paired, bash("npm ci")) == sr.SHARED_ASK


# --- A run, end to end ------------------------------------------------------------------

# Claude Code's order for one Bash call: the PreToolUse hooks, then, when one says "ask"
# or nothing allows the call, the PermissionRequest hook. The project's allow rules let
# `npm install` run here, as `Bash(npm:*)` would.
FAKE_CLAUDE = r"""
import json, os, subprocess, sys
argv = sys.argv[1:]
settings = json.load(open(argv[argv.index("--settings") + 1]))
hooks = settings["hooks"]
record = {"argv": argv, "settings": settings, "ran": False, "decision": None, "guard": None}
request = {"session_id": "SESSION_HERE", "tool_name": "Bash",
           "tool_input": {"command": "cd web && npm install left-pad"}}

def run(hook, event):
    done = subprocess.run(hook["hooks"][0]["command"], shell=True, capture_output=True,
                          text=True, input=json.dumps(dict(request, hook_event_name=event)))
    return json.loads(done.stdout or "{}")

def out(event):
    print(json.dumps(event), flush=True)

out({"type": "system", "subtype": "init"})
for raw in sys.stdin:
    line = json.loads(raw)
    if line.get("type") != "user":
        continue
    out(dict(line, isReplay=True))
    out({"type": "command_lifecycle", "command_uuid": line["uuid"], "state": "started"})
    asks = False
    for hook in hooks.get("PreToolUse", []):
        record["guard"] = run(hook, "PreToolUse")
        output = record["guard"].get("hookSpecificOutput", {})
        asks = asks or output.get("permissionDecision") == "ask"
    if asks:
        record["decision"] = run(hooks["PermissionRequest"][0], "PermissionRequest")
        allowed = record["decision"]["hookSpecificOutput"]["decision"]["behavior"] == "allow"
        record["ran"] = allowed
    else:
        record["ran"] = True
    json.dump(record, open(os.environ["FAKE_CLAUDE_RECORD"], "w"))
    out({"type": "result", "subtype": "success", "is_error": False})
    out({"type": "command_lifecycle", "command_uuid": line["uuid"], "state": "completed"})
"""


@pytest.fixture
def claude(tmp_path, monkeypatch):
    script = tmp_path / "bin" / "claude"
    script.parent.mkdir()
    script.write_text(
        f"#!{sys.executable}\n" + FAKE_CLAUDE.replace("SESSION_HERE", NEW), encoding="utf-8"
    )
    script.chmod(0o755)
    record = tmp_path / "record.json"
    monkeypatch.setenv("FAKE_CLAUDE_RECORD", str(record))
    return script, record


def run_once(files, hub, script, found: dict) -> dict:
    hub.answer = {"decision": "deny", "message": "Not in the main checkout"}
    hub.offer(found)
    started = runner(files, script)
    started.step(0)
    started.join(60)
    return json.loads(Path(base.os.environ["FAKE_CLAUDE_RECORD"]).read_text())


def test_a_linked_worktree_tells_claude_and_asks_before_an_install(
    paired, hub, repo, tmp_path, claude
):
    script, _ = claude
    node_project(repo, tmp_path)
    done = run_once(paired, hub, script, command(branch=BRANCH))
    argv = done["argv"]
    assert argv[argv.index("--append-system-prompt") + 1] == sr.SHARED_NOTE
    assert "Do not install, upgrade or remove dependencies" in sr.SHARED_NOTE
    (guard,) = done["settings"]["hooks"]["PreToolUse"]
    assert guard["matcher"] == "Bash" and "shared-guard" in guard["hooks"][0]["command"]
    assert "--shared" in done["settings"]["hooks"]["PermissionRequest"][0]["hooks"][0]["command"]
    # The install asked, the app's no came back, and it never ran.
    assert done["guard"] == sr.SHARED_ASK
    assert done["decision"]["hookSpecificOutput"]["decision"]["behavior"] == "deny"
    assert done["ran"] is False
    (prompt,) = hub.prompts.values()
    assert prompt["risk"]["reasons"][0] == sr.SHARED_REASON
    assert prompt["session_rules"] == ["Bash(cd web && npm install left-pad)"]
    # The rights page lists the rule and the hook, both the runner's.
    rights = [e for e in hub.events if e["event"] == "started"][0]["rights"]
    assert {"kind": "ask", "rule": sr.SHARED_RULE, "source": "runner"} in rights["permissions"]
    assert any(h["event"] == "PreToolUse" and h["source"] == "runner" for h in rights["hooks"])


def test_without_a_link_nothing_changes(paired, hub, repo, tmp_path, claude):
    script, _ = claude
    node_project(repo, tmp_path)
    config = sr.load_config(paired)
    config["worktree_setup"] = {"widgets": {"link": []}}
    sr.save_config(paired, config)
    done = run_once(paired, hub, script, command(branch=BRANCH))
    assert not Path(sr.worktree_path(str(repo), BRANCH), "node_modules").exists()
    assert "--append-system-prompt" not in done["argv"]
    assert "PreToolUse" not in done["settings"]["hooks"]
    permission_hook = done["settings"]["hooks"]["PermissionRequest"][0]["hooks"][0]
    assert "--shared" not in permission_hook["command"]
    # The project's allow rules decide, as before: the install runs, nothing is asked.
    assert done["guard"] is None and done["ran"] is True
    assert hub.prompts == {}
    rights = [e for e in hub.events if e["event"] == "started"][0]["rights"]
    assert all(r["rule"] != sr.SHARED_RULE for r in rights["permissions"])


def test_the_main_checkout_itself_is_never_treated_as_linked(paired, hub, repo, tmp_path, claude):
    script, _ = claude
    node_project(repo, tmp_path)
    done = run_once(paired, hub, script, command())
    assert "--append-system-prompt" not in done["argv"] and done["ran"] is True


def test_the_uploader_s_live_hooks_leave_the_guard_alone(paired, monkeypatch):
    """The live-state hooks sit in the user's settings and run in a runner's process too:
    async, so they decide nothing, none matches Bash, and under LINEUP_RUNNER they send
    nothing. A Bash call in a linked run meets the runner's guard only."""
    user = base.su.wanted_hooks((2, 1, 346))
    for event, matcher, line, asynchronous in user:
        if event in ("PreToolUse", "PermissionRequest") and " live " in line:
            assert asynchronous
        if event == "PreToolUse":
            assert matcher and "Bash" not in matcher.split("|")
    monkeypatch.setenv("LINEUP_RUNNER", sr.run_env({})["LINEUP_RUNNER"])
    hook = {"hook_event_name": "PreToolUse", "session_id": NEW, "tool_name": "Bash"}
    assert base.su.send_live(paired.paths, hook, 1.0)["reason"] == "runner"


def test_a_later_run_in_the_worktree_is_still_told(paired, repo, tmp_path):
    node_project(repo, tmp_path)
    path = sr.folder_for(runner(paired), command(branch=BRANCH))
    assert sr.shared_links(paired, path) == ["node_modules"]
    assert sr.shared_links(paired, str(Path(path, "src"))) == ["node_modules"]
    assert sr.shared_links(paired, str(repo)) == []
    # A link taken away by hand (an install made a real folder there) shares nothing.
    Path(path, "node_modules").unlink()
    Path(path, "node_modules").mkdir()
    assert sr.shared_links(paired, path) == []


def test_the_rights_line_never_pushes_past_the_bound(repo):
    config = {"repos": {"widgets": str(repo)}}
    shown = sr.rights_of(str(repo), config, "default", {}, True)
    assert shown["permissions"] == [{"kind": "ask", "rule": sr.SHARED_RULE, "source": "runner"}]
    (repo / ".claude").mkdir()
    rules = [f"Bash(cmd{n}:*)" for n in range(sr.MAX_RULES)]
    (repo / ".claude" / "settings.json").write_text(json.dumps({"permissions": {"allow": rules}}))
    full = sr.rights_of(str(repo), config, "default", {}, True)
    assert len(full["permissions"]) == sr.MAX_RULES and full["truncated"] is True
