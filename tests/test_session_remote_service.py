"""The runner as a service: the files written on each platform, an install that can be
repeated, an uninstall that removes everything, the commands issued (faked, never run)."""

from __future__ import annotations

import plistlib
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import sr

files = base.files


class Shell:
    """Stands in for the platform's service manager and records what was asked of it."""

    def __init__(self) -> None:
        self.calls: list[list[str]] = []
        self.answers: dict[str, tuple[int, str]] = {}
        self.spawned: list[list[str]] = []

    def __call__(self, argv: list[str]) -> tuple[int, str]:
        self.calls.append(argv)
        for key, answer in self.answers.items():
            if key in " ".join(argv):
                return answer
        return 0, ""

    def lines(self) -> list[str]:
        return [" ".join(c) for c in self.calls]


@pytest.fixture
def shell(monkeypatch, tmp_path):
    fake = Shell()
    home = tmp_path / "home"
    home.mkdir()
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("USERPROFILE", str(home))
    monkeypatch.setenv("APPDATA", str(home / "AppData" / "Roaming"))
    monkeypatch.setattr(sr, "service_exec", fake)
    monkeypatch.setattr(sr, "service_uid", lambda: 501)
    monkeypatch.setattr(sr, "service_spawn", fake.spawned.append)
    return fake


def on(monkeypatch, platform: str) -> None:
    monkeypatch.setattr(sr, "service_platform", lambda: platform)


def test_macos_install_writes_a_launch_agent_and_loads_it(shell, files, monkeypatch, capsys):
    on(monkeypatch, "macos")
    assert sr.main(["service", "install"], files) == 0
    plist = Path.home() / "Library" / "LaunchAgents" / "tech.lineup.session-remote.plist"
    data = plistlib.loads(plist.read_bytes())
    assert data["Label"] == "tech.lineup.session-remote"
    assert data["ProgramArguments"] == [
        sr.sys.executable,
        "-I",
        str(Path(sr.__file__).resolve()),
        "run",
    ]
    assert data["RunAtLoad"] is True
    assert data["KeepAlive"] is True
    assert data["ThrottleInterval"] == 30
    assert data["EnvironmentVariables"]["HOME"] == str(Path.home())
    path = data["EnvironmentVariables"]["PATH"].split(sr.os.pathsep)
    assert "/usr/local/bin" in path and "/opt/homebrew/bin" in path
    assert data["StandardErrorPath"] == str(files.home / "remote-service.log")
    assert shell.lines() == [
        "launchctl bootout gui/501/tech.lineup.session-remote",
        f"launchctl bootstrap gui/501 {plist}",
    ]
    assert "installed and started" in capsys.readouterr().out


def test_the_path_holds_the_folders_of_the_agents_found(shell, files, monkeypatch, tmp_path):
    on(monkeypatch, "macos")
    tools = tmp_path / "tools"
    tools.mkdir()
    for name in ("claude", "git"):
        program = tools / name
        program.write_text("#!/bin/sh\n")
        program.chmod(0o755)
    monkeypatch.setenv("PATH", str(tools))
    sr.main(["service", "install"], files)
    plist = Path.home() / "Library" / "LaunchAgents" / "tech.lineup.session-remote.plist"
    path = plistlib.loads(plist.read_bytes())["EnvironmentVariables"]["PATH"].split(sr.os.pathsep)
    assert path[0] == str(tools)
    assert len(path) == len(set(path))


def test_macos_install_twice_is_the_same_install(shell, files, monkeypatch):
    on(monkeypatch, "macos")
    sr.main(["service", "install"], files)
    plist = Path.home() / "Library" / "LaunchAgents" / "tech.lineup.session-remote.plist"
    first = plist.read_bytes()
    assert sr.main(["service", "install"], files) == 0
    assert plist.read_bytes() == first
    assert len(list(plist.parent.iterdir())) == 1
    assert sum(c[1] == "bootstrap" for c in shell.calls) == 2


def test_macos_install_reports_a_refused_load(shell, files, monkeypatch, capsys):
    on(monkeypatch, "macos")
    shell.answers["bootstrap"] = (5, "Bootstrap failed: 5: Input/output error")
    monkeypatch.setattr(sr, "BOOTSTRAP_WAIT", 0.0)
    assert sr.main(["service", "install"], files) == 1
    assert "Input/output error" in capsys.readouterr().err


def test_macos_install_waits_for_the_old_runner_to_end(shell, files, monkeypatch, capsys):
    on(monkeypatch, "macos")
    monkeypatch.setattr(sr, "BOOTSTRAP_EVERY", 0.0)
    refusals = [(5, "Bootstrap failed: 5: Input/output error")] * 3

    def launchctl(argv):
        shell(argv)
        return refusals.pop() if argv[1] == "bootstrap" and refusals else (0, "")

    monkeypatch.setattr(sr, "service_exec", launchctl)
    assert sr.main(["service", "install"], files) == 0
    assert [c[1] for c in shell.calls] == ["bootout"] + ["bootstrap"] * 4
    assert "installed and started" in capsys.readouterr().out


def test_macos_uninstall_unloads_and_removes_the_file(shell, files, monkeypatch, capsys):
    on(monkeypatch, "macos")
    sr.main(["service", "install"], files)
    shell.calls.clear()
    assert sr.main(["service", "uninstall"], files) == 0
    plist = Path.home() / "Library" / "LaunchAgents" / "tech.lineup.session-remote.plist"
    assert not plist.exists()
    assert shell.lines() == ["launchctl bootout gui/501/tech.lineup.session-remote"]
    assert "removed" in capsys.readouterr().out
    assert sr.main(["service", "uninstall"], files) == 0
    assert "No service installed" in capsys.readouterr().out


def test_linux_install_writes_a_user_unit_and_enables_it(shell, files, monkeypatch, capsys):
    on(monkeypatch, "linux")
    assert sr.main(["service", "install"], files) == 0
    unit = Path.home() / ".config" / "systemd" / "user" / "lineup-session-remote.service"
    text = unit.read_text()
    exe = str(Path(sr.__file__).resolve())
    assert f'ExecStart="{sr.sys.executable}" "-I" "{exe}" "run"' in text
    assert "Restart=always" in text and "RestartSec=30" in text
    assert 'Environment="PATH=' in text and "/usr/bin" in text
    assert "WantedBy=default.target" in text
    assert shell.lines() == [
        "systemctl --user daemon-reload",
        "systemctl --user enable --now lineup-session-remote.service",
        "systemctl --user restart lineup-session-remote.service",
    ]
    assert "loginctl enable-linger" in capsys.readouterr().out


def test_a_unit_quotes_what_systemd_would_expand():
    unit = sr.service_unit(["/opt/my python/bin/python3", "-I", "/a%b/$c.py", "run"], "/x:/y")
    assert 'ExecStart="/opt/my python/bin/python3" "-I" "/a%%b/$$c.py" "run"' in unit


def test_linux_install_twice_is_the_same_install(shell, files, monkeypatch):
    on(monkeypatch, "linux")
    sr.main(["service", "install"], files)
    unit = Path.home() / ".config" / "systemd" / "user" / "lineup-session-remote.service"
    first = unit.read_text()
    assert sr.main(["service", "install"], files) == 0
    assert unit.read_text() == first
    assert len(list(unit.parent.iterdir())) == 1


def test_linux_install_reports_a_missing_systemd(shell, files, monkeypatch, capsys):
    on(monkeypatch, "linux")
    shell.answers["daemon-reload"] = (1, "Failed to connect to bus")
    assert sr.main(["service", "install"], files) == 1
    assert "Failed to connect to bus" in capsys.readouterr().err


def test_linux_uninstall_disables_removes_and_reloads(shell, files, monkeypatch):
    on(monkeypatch, "linux")
    sr.main(["service", "install"], files)
    shell.calls.clear()
    assert sr.main(["service", "uninstall"], files) == 0
    unit = Path.home() / ".config" / "systemd" / "user" / "lineup-session-remote.service"
    assert not unit.exists()
    assert shell.lines() == [
        "systemctl --user disable --now lineup-session-remote.service",
        "systemctl --user daemon-reload",
    ]


def test_windows_install_creates_a_logon_task_and_runs_it(shell, files, monkeypatch, tmp_path):
    on(monkeypatch, "windows")
    assert sr.main(["service", "install"], files) == 0
    create = next(c for c in shell.calls if "/Create" in c)
    assert create[:8] == [
        "schtasks",
        "/Create",
        "/TN",
        "Lineup session runner",
        "/SC",
        "ONLOGON",
        "/RL",
        "LIMITED",
    ]
    assert "/F" in create
    command = create[create.index("/TR") + 1]
    assert command.startswith(f'"{sr.sys.executable}" "-I" "')
    assert command.endswith('run"')
    assert shell.calls[-1] == ["schtasks", "/Run", "/TN", "Lineup session runner"]
    assert not (Path.home() / "Library").exists()


def test_windows_prefers_pythonw_when_it_sits_beside_python(shell, files, monkeypatch, tmp_path):
    on(monkeypatch, "windows")
    python = tmp_path / "py" / "python.exe"
    python.parent.mkdir()
    python.write_text("")
    (python.parent / "pythonw.exe").write_text("")
    monkeypatch.setattr(sr.sys, "executable", str(python))
    assert sr.service_command("windows")[0] == str(python.parent / "pythonw.exe")
    assert sr.service_command("linux")[0] == str(python)


def test_windows_uninstall_ends_and_deletes_the_task(shell, files, monkeypatch):
    on(monkeypatch, "windows")
    assert sr.main(["service", "uninstall"], files) == 0
    assert [line for line in shell.lines() if not line.startswith("powershell")] == [
        "schtasks /End /TN Lineup session runner",
        "schtasks /Delete /TN Lineup session runner /F",
    ]


def test_windows_uninstall_stops_only_the_runner_of_this_script(shell, files, monkeypatch, capsys):
    on(monkeypatch, "windows")
    startup_launcher().parent.mkdir(parents=True)
    startup_launcher().write_text("old")
    shell.answers["/Delete"] = shell.answers["/Query"] = (1, "ERROR")
    script = Path(sr.__file__).resolve()
    processes = [
        f'11|"C:\\Py\\pythonw.exe" "-I" "{script}" "run"',
        f"12|C:\\Py\\python.exe -I {script} service uninstall",
        f"13|C:\\Py\\python.exe -I C:\\other{script} run",
        "14|python manage.py run",
        "15|",
    ]
    shell.answers["Get-CimInstance"] = (0, "\r\n".join(processes))
    assert sr.main(["service", "uninstall"], files) == 0
    assert [c for c in shell.calls if c[0] == "taskkill"] == [
        ["taskkill", "/PID", "11", "/T", "/F"]
    ]
    assert "The running program was stopped." in capsys.readouterr().out
    shell.answers["Get-CimInstance"] = (0, "")
    startup_launcher().write_text("old")
    assert sr.main(["service", "uninstall"], files) == 0
    assert "No running program was found" in capsys.readouterr().out


def test_windows_uninstall_of_nothing_says_so(shell, files, monkeypatch, capsys):
    on(monkeypatch, "windows")
    shell.answers["/Delete"] = (1, "ERROR: The system cannot find the file specified.")
    shell.answers["/Query"] = (1, "ERROR")
    assert sr.main(["service", "uninstall"], files) == 0
    assert "No service installed" in capsys.readouterr().out


def startup_launcher() -> Path:
    return (
        Path.home()
        / "AppData"
        / "Roaming"
        / "Microsoft"
        / "Windows"
        / "Start Menu"
        / "Programs"
        / "Startup"
        / "Lineup session runner.cmd"
    )


def test_windows_without_admin_falls_back_to_the_startup_folder(shell, files, monkeypatch, capsys):
    on(monkeypatch, "windows")
    shell.answers["/Create"] = (1, "ERROR: Access is denied.")
    shell.answers["/Query"] = (1, "ERROR: The system cannot find the file specified.")
    assert sr.main(["service", "install"], files) == 0
    command = sr.service_command("windows")
    assert shell.spawned == [command]
    assert not any("/Run" in c for c in shell.calls)
    script = startup_launcher().read_bytes().decode()
    assert script.endswith("\r\n")
    assert 'start "" /MIN ' + " ".join(f'"{a}"' for a in command) in script
    out = capsys.readouterr().out
    assert "Startup launcher" in out
    assert "Access is denied" in out

    assert sr.service_state("windows") == (True, None)
    assert sr.service_form("windows") == "Startup launcher"
    assert sr.service_summary("windows") == "installed (Startup launcher)"

    shell.answers["/Delete"] = (1, "ERROR: The system cannot find the file specified.")
    assert sr.main(["service", "uninstall"], files) == 0
    assert not startup_launcher().exists()
    assert "Startup launcher" in capsys.readouterr().out
    assert sr.service_state("windows") == (False, None)


def test_the_startup_launcher_doubles_percent_signs():
    script = sr.service_startup_script(["C:\\100%\\pythonw.exe", "-I", "x.py", "run"])
    assert '"C:\\100%%\\pythonw.exe"' in script


def test_a_failed_fallback_is_reported(shell, files, monkeypatch, capsys):
    on(monkeypatch, "windows")
    shell.answers["/Create"] = (1, "ERROR: Access is denied.")

    def refuse(argv):
        raise OSError("no such program")

    monkeypatch.setattr(sr, "service_spawn", refuse)
    assert sr.main(["service", "install"], files) == 1
    assert "Access is denied" in capsys.readouterr().err


def test_a_task_that_works_replaces_an_old_startup_launcher(shell, files, monkeypatch, capsys):
    on(monkeypatch, "windows")
    startup_launcher().parent.mkdir(parents=True)
    startup_launcher().write_text("old")
    assert sr.main(["service", "install"], files) == 0
    assert not startup_launcher().exists()
    shell.answers["/Query"] = (0, "Status:   Ready")
    assert sr.service_form("windows") == "scheduled task"
    assert sr.service_summary("windows") == "installed (scheduled task)"


def test_uninstall_removes_both_forms(shell, files, monkeypatch, capsys):
    on(monkeypatch, "windows")
    startup_launcher().parent.mkdir(parents=True)
    startup_launcher().write_text("old")
    assert sr.main(["service", "uninstall"], files) == 0
    assert not startup_launcher().exists()
    assert any("/Delete" in c for c in shell.calls)
    assert "Service stopped and removed." in capsys.readouterr().out


def test_an_unknown_platform_is_refused(shell, files, monkeypatch, capsys):
    on(monkeypatch, "plan9")
    assert sr.main(["service", "install"], files) == 2
    assert shell.calls == []


def test_service_alone_says_where_it_stands(shell, files, monkeypatch, capsys):
    on(monkeypatch, "linux")
    sr.main(["service"], files)
    assert "Service: not installed" in capsys.readouterr().out
    sr.main(["service", "install"], files)
    capsys.readouterr()
    shell.answers["is-active"] = (0, "")
    sr.main(["service"], files)
    assert "Service: installed · running" in capsys.readouterr().out
    shell.answers["is-active"] = (3, "")
    sr.main(["service"], files)
    assert "Service: installed · not running" in capsys.readouterr().out


def test_macos_state_reads_the_loaded_job(shell, files, monkeypatch):
    on(monkeypatch, "macos")
    sr.main(["service", "install"], files)
    shell.answers["launchctl print"] = (0, "state = running\n pid = 42")
    assert sr.service_state("macos") == (True, True)
    shell.answers["launchctl print"] = (0, "state = waiting")
    assert sr.service_state("macos") == (True, False)
    shell.answers["launchctl print"] = (113, "Could not find service")
    assert sr.service_state("macos") == (True, False)


def test_windows_state_reads_the_task(shell, monkeypatch):
    shell.answers["/Query"] = (0, "Status:   Running")
    assert sr.service_state("windows") == (True, True)
    shell.answers["/Query"] = (0, "Status:   Ready")
    assert sr.service_state("windows") == (True, None)
    shell.answers["/Query"] = (1, "ERROR")
    assert sr.service_state("windows") == (False, None)


def test_status_has_a_service_line(shell, files, monkeypatch):
    on(monkeypatch, "linux")
    config = sr.load_config(files)
    assert "Service           not installed · run service install" in sr.render_status(
        files, config
    )
    sr.main(["service", "install"], files)
    shell.answers["is-active"] = (0, "")
    assert "Service           installed · running" in sr.render_status(files, config)


def test_on_tells_the_one_command_left_until_a_service_exists(shell, files, monkeypatch, capsys):
    on(monkeypatch, "linux")
    sr.main(["on"], files)
    assert "run 'service install'" in capsys.readouterr().out
    sr.main(["service", "install"], files)
    capsys.readouterr()
    sr.main(["on"], files)
    assert "service install" not in capsys.readouterr().out
    sr.main(["off"], files)
    assert "service install" not in capsys.readouterr().out


def test_the_service_keeps_where_the_agents_keep_their_sessions(files, monkeypatch):
    for name in sr.SERVICE_ENV:
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("CODEX_HOME", "/x/my codex")
    assert 'Environment="CODEX_HOME=/x/my codex"' in sr.service_unit(["python3"], "/x")
    plist = plistlib.loads(sr.service_plist(files, ["python3"], "/x"))
    assert plist["EnvironmentVariables"]["CODEX_HOME"] == "/x/my codex"
    assert "COPILOT_HOME" not in plist["EnvironmentVariables"]


def test_exec_answers_a_missing_program(monkeypatch):
    code, out = sr.service_exec(["lineup-no-such-program-here"])
    assert code == 127 and out
