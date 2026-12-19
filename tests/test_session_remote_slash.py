"""The commands and skills of a session's folder and its user, for the app's `/` menu
(clients/session_upload/session_remote.py, docs/hub-api.md §8.26): names and one line of
description, never a file's content or a path, only in a folder offered to the app, and read in a
temporary home, never the real one."""

from __future__ import annotations

import json
import os
import threading

import test_session_remote as base
from test_session_remote import runner, sr

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo

SECRET = "ghp_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
SESSION = "11111111-2222-3333-4444-555555555555"


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def homes(paired, repo):
    home = paired.paths.claude.parent
    write(
        home / ".claude" / "commands" / "fix-issue.md",
        '---\ndescription: "Fix a GitHub issue"\n---\nBody mentions sk-secret\n',
    )
    write(
        home / ".claude" / "commands" / "git" / "sync.md",
        f"---\ndescription: >\n  Pull and rebase\n  then push {SECRET}\n---\nbody",
    )
    write(home / ".claude" / "commands" / "bare.md", "No front matter, a body only.")
    write(home / ".claude" / "commands" / "bad name.md", "---\ndescription: no\n---\n")
    write(
        home / ".claude" / "skills" / "review" / "SKILL.md",
        "---\nname: x\ndescription: Review code\n---\n",
    )
    write(
        repo / ".claude" / "commands" / "fix-issue.md", "---\ndescription: The project's own\n---\n"
    )
    write(
        repo / ".claude" / "skills" / "ship" / "SKILL.md",
        "---\ndescription: Open the PR.\n---\nsecret",
    )
    plugin = home / ".claude" / "plugins" / "cache" / "tools"
    write(plugin / "commands" / "lint.md", "---\ndescription: Lint the code\n---\n")
    write(plugin / "skills" / "format" / "SKILL.md", "---\ndescription: Format it\n---\n")
    write(
        home / ".claude" / "plugins" / "installed_plugins.json",
        json.dumps({"plugins": {"tools@market": [{"installPath": str(plugin)}]}}),
    )
    write(home / ".codex" / "skills" / "deploy" / "SKILL.md", "---\ndescription: Deploy it\n---\n")
    write(home / ".agents" / "skills" / "triage" / "SKILL.md", "no front matter")
    write(repo / ".agents" / "skills" / "own" / "SKILL.md", "---\ndescription: Folder skill\n---\n")
    return home


def listed(items):
    return {(i["kind"], i["name"]): (i["scope"], i["description"]) for i in items}


def test_claude_commands_and_skills_come_by_place_with_one_line_each(paired, repo):
    home = homes(paired, repo)
    found = listed(sr.slash_items(paired, sr.load_config(paired), "claude", str(repo)))
    assert found == {
        ("command", "fix-issue"): ("project", "The project's own"),
        ("skill", "ship"): ("project", "Open the PR."),
        ("command", "bare"): ("user", None),
        ("command", "sync"): ("user", found[("command", "sync")][1]),
        ("skill", "review"): ("user", "Review code"),
        ("command", "tools:lint"): ("plugin", "Lint the code"),
        ("skill", "tools:format"): ("plugin", "Format it"),
    }
    text = str(found)
    assert SECRET not in text and "sk-secret" not in text and "Body mentions" not in text
    assert "Pull and rebase" in found[("command", "sync")][1]
    assert str(home) not in text and str(repo) not in text


def test_codex_has_skills_only(paired, repo):
    homes(paired, repo)
    found = listed(sr.slash_items(paired, sr.load_config(paired), "codex", str(repo)))
    assert found == {
        ("skill", "own"): ("project", "Folder skill"),
        ("skill", "deploy"): ("user", "Deploy it"),
        ("skill", "triage"): ("user", None),
    }
    assert sr.slash_items(paired, sr.load_config(paired), "gemini", str(repo)) == []


def test_a_description_is_one_cut_line(paired, repo):
    home = paired.paths.claude.parent
    write(
        home / ".claude" / "commands" / "long.md", "---\ndescription: " + "word " * 100 + "\n---\n"
    )
    found = listed(sr.slash_items(paired, sr.load_config(paired), "claude", str(repo)))
    assert len(found[("command", "long")][1]) <= sr.SLASH_DESCRIPTION
    assert "\n" not in found[("command", "long")][1]


def test_a_repository_link_may_stay_inside_it_but_never_leave_it(paired, repo, tmp_path):
    outside = tmp_path / "elsewhere"
    write(outside / "stolen" / "SKILL.md", "---\ndescription: from elsewhere\n---\n")
    write(outside / "cmds" / "leak.md", "---\ndescription: from elsewhere\n---\n")
    write(outside / "one.md", "---\ndescription: from elsewhere\n---\n")
    write(repo / "shared" / "kept" / "SKILL.md", "---\ndescription: inside\n---\n")
    write(repo / "shared" / "mine.md", "---\ndescription: inside\n---\n")
    claude = repo / ".claude"
    claude.mkdir()
    # A folder, a skill's folder and a file that leave; the same three that stay.
    os.symlink(outside / "cmds", claude / "commands")
    skills = claude / "skills"
    skills.mkdir()
    os.symlink(outside / "stolen", skills / "stolen")
    os.symlink(repo / "shared" / "kept", skills / "kept")
    os.symlink(repo / "shared" / "mine.md", repo / "mine.md")
    found = listed(sr.slash_items(paired, sr.load_config(paired), "claude", str(repo)))
    assert found[("skill", "kept")] == ("project", "inside")
    assert ("skill", "stolen") not in found and ("command", "leak") not in found
    assert "elsewhere" not in str(found)
    local = repo / ".claude" / "commands"
    local.unlink()
    local.mkdir()
    os.symlink(outside / "one.md", local / "one.md")
    os.symlink(repo / "shared" / "mine.md", local / "mine.md")
    found = listed(sr.slash_items(paired, sr.load_config(paired), "claude", str(repo)))
    assert ("command", "one") not in found
    assert found[("command", "mine")] == ("project", "inside")


def test_a_linked_personal_skill_is_followed_but_a_plugin_stays_in_its_root(paired, repo, tmp_path):
    home = paired.paths.claude.parent
    mine = tmp_path / "my-skills" / "dotfiles"
    write(mine / "SKILL.md", "---\ndescription: from my dotfiles\n---\n")
    (home / ".claude" / "skills").mkdir(parents=True)
    os.symlink(mine, home / ".claude" / "skills" / "dotfiles")
    write(tmp_path / "other" / "SKILL.md", "---\ndescription: not the plugin's\n---\n")
    plugin = home / ".claude" / "plugins" / "cache" / "tools"
    write(plugin / "skills" / "own" / "SKILL.md", "---\ndescription: the plugin's\n---\n")
    os.symlink(tmp_path / "other", plugin / "skills" / "escape")
    write(
        home / ".claude" / "plugins" / "installed_plugins.json",
        json.dumps({"plugins": {"tools@market": [{"installPath": str(plugin)}]}}),
    )
    found = listed(sr.slash_items(paired, sr.load_config(paired), "claude", str(repo)))
    assert found[("skill", "dotfiles")] == ("user", "from my dotfiles")
    assert found[("skill", "tools:own")] == ("plugin", "the plugin's")
    assert ("skill", "tools:escape") not in found


def test_a_session_held_by_a_second_account_reads_that_accounts_home(paired, repo, tmp_path):
    home = paired.paths.claude.parent
    write(home / ".claude" / "skills" / "mine" / "SKILL.md", "---\ndescription: default\n---\n")
    (tmp_path / "accounts").mkdir()
    work = tmp_path / "accounts" / "work"
    assert (
        sr.main(["accounts", "add", "claude", "--label", "Work", "--home", str(work)], paired) == 0
    )
    write(work / "skills" / "billing" / "SKILL.md", "---\ndescription: work account\n---\n")
    write(work / "commands" / "invoice.md", "---\ndescription: work command\n---\n")
    plugin = work / "plugins" / "cache" / "tools"
    write(plugin / "skills" / "lint" / "SKILL.md", "---\ndescription: work plugin\n---\n")
    write(
        work / "plugins" / "installed_plugins.json",
        json.dumps({"plugins": {"tools@market": [{"installPath": str(plugin)}]}}),
    )
    # The session lives in the work account's home; the computer's own account stays active.
    write(work / "projects" / "-x" / f"{SESSION}.jsonl", "{}\n")
    found = runner(paired)
    ask = {"target": SESSION, "agent": "claude"}
    held = listed(answer(found, ask, str(repo))["items"])
    assert held[("skill", "billing")] == ("user", "work account")
    assert held[("command", "invoice")] == ("user", "work command")
    assert held[("skill", "tools:lint")] == ("plugin", "work plugin")
    assert ("skill", "mine") not in held
    other = "9c1e0d2f-2222-4000-8000-000000000003"
    fresh = listed(answer(found, {"target": other, "agent": "claude"}, str(repo))["items"])
    assert ("skill", "mine") in fresh and ("skill", "billing") not in fresh
    # ~/.agents/skills stays the user's own, whatever the account.
    write(home / ".agents" / "skills" / "shared" / "SKILL.md", "---\ndescription: mine\n---\n")
    codex = listed(answer(found, {"target": other, "agent": "codex"}, str(repo))["items"])
    assert codex[("skill", "shared")] == ("user", "mine")
    assert str(work) not in str(held)
    # A new session follows the account that is active when it asks.
    assert sr.main(["accounts", "use", "claude", "work"], paired) == 0
    switched = listed(answer(found, {"target": other, "agent": "claude"}, str(repo))["items"])
    assert ("skill", "billing") in switched and ("skill", "mine") not in switched


def answer(found, request, cwd):
    return sr.slash_answer(found, {"id": "mc_0000000000000001", "kind": "commands", **request}, cwd)


def test_only_a_folder_offered_to_the_app_is_read(paired, repo, tmp_path):
    homes(paired, repo)
    found = runner(paired)
    ask = {"target": SESSION, "agent": "claude"}
    done = answer(found, ask, str(repo))
    assert done["result"] == "done" and done["items"]
    stranger = tmp_path / "elsewhere"
    stranger.mkdir()
    assert answer(found, ask, str(stranger)) == {"result": "refused", "code": "not_allowed"}
    assert answer(found, ask, None) == {"result": "refused", "code": "not_found"}
    assert answer(found, ask, str(tmp_path / "gone"))["code"] == "not_allowed"
    for bad in ({"target": "x", "agent": "claude"}, {"target": SESSION, "agent": "evil"}):
        assert answer(found, bad, str(repo))["result"] == "failed"


def test_the_request_goes_through_the_mcp_channel(paired, repo):
    homes(paired, repo)
    found = runner(paired)
    request = {"id": "mc_0000000000000001", "kind": "commands", "target": SESSION, "agent": "codex"}
    done = sr.answer_mcp(found, {**request, "cwd": str(repo)})
    assert done["result"] == "done" and {i["name"] for i in done["items"]} == {
        "own",
        "deploy",
        "triage",
    }
    assert "commands" in sr.MCP_KINDS and "slash" in sr.SUPPORTS
    assert sr.Codex.supports["slash"] is True and sr.ClaudeCode.supports["slash"] is True


def test_the_folder_is_found_by_the_runner_never_taken_from_the_hub(paired, repo, monkeypatch):
    found = runner(paired)
    assert found._slash_folder("not-a-session", "claude") is None
    assert found._slash_folder(SESSION, "claude") is None
    seen: list = []
    done = threading.Event()

    def take(_runner, request):
        seen.append(request)
        done.set()

    monkeypatch.setattr(sr, "send_mcp", take)
    sent = {"id": "mc_0000000000000001", "kind": "commands", "target": SESSION, "agent": "claude"}
    found.mcp_requested([{**sent, "cwd": "/etc"}])
    assert done.wait(5)
    assert seen[0]["cwd"] is None and seen[0]["target"] == SESSION
