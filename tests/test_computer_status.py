"""What a computer sends of its own state (API §8.9): battery, CPU, memory, free disk and
uptime on macOS, Linux and Windows. Every parser is tested on what its system prints, from
any computer; the real probe only on the one running the tests."""

from __future__ import annotations

import sys
import time
from typing import Any

import pytest

from tests.test_session_upload import hub as _hub
from tests.test_session_upload import paired as _paired
from tests.test_session_upload import paths as _paths
from tests.test_session_upload import su

hub, paired, paths = _hub, _paired, _paths

GB = 2**30

# --- macOS ---------------------------------------------------------------------------------

PMSET_DISCHARGING = """Now drawing from 'Battery Power'
 -InternalBattery-0 (id=4653155)\t87%; discharging; 4:12 remaining present: true
"""
PMSET_CHARGING = """Now drawing from 'AC Power'
 -InternalBattery-0 (id=4653155)\t54%; charging; 1:20 remaining present: true
"""
PMSET_FINISHING = """Now drawing from 'AC Power'
 -InternalBattery-0 (id=4653155)\t99%; finishing charge; 0:05 remaining present: true
"""
PMSET_CHARGED = """Now drawing from 'AC Power'
 -InternalBattery-0 (id=4653155)\t100%; charged; 0:00 remaining present: true
"""
PMSET_AC_ATTACHED = """Now drawing from 'AC Power'
 -InternalBattery-0 (id=4653155)\t80%; AC attached; not charging present: true
"""
PMSET_DESKTOP = """Now drawing from 'AC Power'
"""

VM_STAT = """Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages free:                               12000.
Pages active:                            300000.
Pages inactive:                          280000.
Pages speculative:                         8000.
Pages throttled:                              0.
Pages wired down:                        150000.
Pages purgeable:                           5000.
"Translation faults":                 123456789.
Pages occupied by compressor:            100000.
"""

BOOTTIME = "{ sec = 1765000000, usec = 123456 } Sat Dec  6 06:26:40 2025\n"


@pytest.mark.parametrize(
    ("text", "expected"),
    [
        (PMSET_DISCHARGING, {"percent": 87, "charging": False, "plugged": False}),
        (PMSET_CHARGING, {"percent": 54, "charging": True, "plugged": True}),
        (PMSET_FINISHING, {"percent": 99, "charging": True, "plugged": True}),
        (PMSET_CHARGED, {"percent": 100, "charging": False, "plugged": True}),
        (PMSET_AC_ATTACHED, {"percent": 80, "charging": False, "plugged": True}),
        (PMSET_DESKTOP, None),
        ("", None),
        ("garbage 250%; weird", None),
    ],
)
def test_pmset_battery(text, expected):
    assert su.parse_pmset_battery(text) == expected


def test_vm_stat_counts_what_a_program_could_take():
    # free + inactive + speculative + purgeable = 305000 pages of 16 KiB
    assert su.parse_vm_stat(VM_STAT) == 305_000 * 16384
    assert su.parse_vm_stat("not vm_stat") is None
    assert su.parse_vm_stat("page size of 4096 bytes\nnothing else\n") is None


def test_sysctl_numbers_and_boot_time():
    assert su.parse_integer("17179869184\n") == 17179869184
    assert su.parse_integer("hw.memsize: 1") is None and su.parse_integer(None) is None
    assert su.parse_boottime(BOOTTIME, 1765000000 + 7200) == 7200
    assert su.parse_boottime(BOOTTIME, 1) is None, "a boot time in the future says nothing"
    assert su.parse_boottime("", 1) is None


def test_load_is_the_one_minute_average_over_the_cores():
    assert su.load_percent(4.0, 8) == 50.0
    assert su.load_percent(20.0, 8) == 100.0, "a long queue counts as busy, not as 250 %"
    assert su.load_percent(-1.0, 8) == 0.0
    assert su.load_percent(1.0, 0) == 100.0


# --- Linux ---------------------------------------------------------------------------------

MEMINFO = """MemTotal:       16314420 kB
MemFree:          812340 kB
MemAvailable:    9876540 kB
Buffers:          420000 kB
Cached:          7000000 kB
SwapTotal:       2097148 kB
"""
MEMINFO_OLD = """MemTotal:        1000000 kB
MemFree:          100000 kB
Buffers:           50000 kB
Cached:           150000 kB
"""


def test_meminfo_gives_total_and_available():
    assert su.parse_meminfo(MEMINFO) == (16314420 * 1024, 9876540 * 1024)
    assert su.parse_meminfo(MEMINFO_OLD) == (1000000 * 1024, 300000 * 1024)
    assert su.parse_meminfo("") is None and su.parse_meminfo("MemFree: 1 kB") is None


def test_proc_uptime():
    assert su.parse_proc_uptime("350735.47 234388.90\n") == 350735
    assert su.parse_proc_uptime("") is None


LAPTOP = {
    "AC": {"type": "Mains\n", "online": "0\n"},
    "BAT0": {"type": "Battery\n", "capacity": "42\n", "status": "Discharging\n"},
    "hid-0003:046D-battery": {
        "type": "Battery\n",
        "scope": "Device\n",
        "capacity": "7\n",
        "status": "Discharging\n",
    },
}


def test_the_systems_battery_is_the_first_one_that_is_not_a_device():
    assert su.parse_power_supplies(LAPTOP) == {"percent": 42, "charging": False, "plugged": False}
    on_mains = {**LAPTOP, "AC": {"type": "Mains\n", "online": "1\n"}}
    assert su.parse_power_supplies(on_mains) == {"percent": 42, "charging": False, "plugged": True}
    charging = {**LAPTOP, "BAT0": {"type": "Battery", "capacity": "10", "status": "Charging"}}
    assert su.parse_power_supplies(charging) == {"percent": 10, "charging": True, "plugged": True}
    full = {"BAT0": {"type": "Battery", "capacity": "100", "status": "Full"}}
    assert su.parse_power_supplies(full) == {"percent": 100, "charging": False, "plugged": True}


def test_a_server_has_no_battery():
    assert su.parse_power_supplies({}) is None
    assert su.parse_power_supplies({"AC": {"type": "Mains", "online": "1"}}) is None
    assert su.parse_power_supplies({"BAT0": {"type": "Battery", "capacity": "n/a"}}) is None


def test_the_power_supplies_are_read_from_their_folder(tmp_path):
    folder = tmp_path / "BAT1"
    folder.mkdir()
    (folder / "type").write_text("Battery\n")
    (folder / "capacity").write_text("63\n")
    (folder / "status").write_text("Discharging\n")
    read = su.read_power_supplies(tmp_path)
    assert su.parse_power_supplies(read) == {"percent": 63, "charging": False, "plugged": False}
    assert su.read_power_supplies(tmp_path / "missing") == {}


# --- Windows -------------------------------------------------------------------------------


@pytest.mark.parametrize(
    ("ac", "flag", "percent", "expected"),
    [
        (0, 1, 80, {"percent": 80, "charging": False, "plugged": False}),
        (0, 2, 30, {"percent": 30, "charging": False, "plugged": False}),
        (1, 9, 50, {"percent": 50, "charging": True, "plugged": True}),
        (1, 1, 100, {"percent": 100, "charging": False, "plugged": True}),
        (1, 128, 255, None),
        (1, 255, 255, None),
        (0, 4, 255, None),
    ],
)
def test_windows_power_status(ac, flag, percent, expected):
    assert su.parse_windows_power(ac, flag, percent) == expected


def test_windows_cpu_is_the_busy_share_between_two_readings():
    # Kernel time includes idle time: 100 idle of 400 kernel and 100 user ticks = 80 % busy.
    assert su.windows_cpu_percent((0, 0, 0), (100, 400, 100)) == 80.0
    assert su.windows_cpu_percent((100, 400, 100), (100, 400, 100)) is None
    assert su.windows_cpu_percent((100, 400, 100), (50, 500, 200)) is None


# --- The whole status ----------------------------------------------------------------------


def test_the_status_of_each_os_is_the_same_shape(monkeypatch):
    shape = {"os", "observed_at", "battery", "cpu", "memory", "disk", "uptime_seconds"}
    figures: dict[str, Any] = {
        "battery": {"percent": 50, "charging": False, "plugged": True},
        "cpu": {"percent": 12.5, "cores": 4},
        "memory": {"total": 8 * GB, "available": 3 * GB},
        "disk": {"total": 100 * GB, "free": 40 * GB},
        "uptime_seconds": 99,
    }
    monkeypatch.setattr(
        su, "STATUS_PROBES", {name: (lambda now: dict(figures)) for name in su.STATUS_PROBES}
    )
    for platform, name in (("darwin", "macos"), ("linux", "linux"), ("win32", "windows")):
        found = su.computer_status(1_765_000_000, platform)
        assert set(found) == shape and found["os"] == name
        assert found["observed_at"] == su.iso(1_765_000_000)
        assert {k: found[k] for k in figures} == figures


def test_an_unknown_system_still_reports_its_disk():
    found = su.computer_status(platform="haiku")
    assert found["os"] == "other" and found["battery"] is None
    assert found["disk"] is None or found["disk"]["total"] > 0


def test_a_probe_that_crashes_never_raises(monkeypatch):
    def broken(now: float) -> dict[str, Any]:
        raise RuntimeError("pmset exploded")

    monkeypatch.setitem(su.STATUS_PROBES, "macos", broken)
    found = su.computer_status(platform="darwin")
    assert found["os"] == "macos" and found["battery"] is None and found["cpu"] is None


def test_platform_names():
    assert [su.probe_platform(p) for p in ("darwin", "linux", "linux2", "win32", "cygwin")] == [
        "macos",
        "linux",
        "linux",
        "windows",
        "other",
    ]


def test_a_command_that_fails_or_hangs_says_nothing(monkeypatch):
    assert su._probe_command(["definitely-not-a-program"]) is None
    assert su._probe_command([sys.executable, "-c", "raise SystemExit(3)"]) is None
    monkeypatch.setattr(su, "STATUS_COMMAND_TIMEOUT", 0.2)
    assert su._probe_command([sys.executable, "-c", "import time; time.sleep(5)"]) is None


@pytest.mark.skipif(sys.platform not in ("darwin", "linux"), reason="reads this computer")
def test_the_real_probe_on_this_computer():
    found = su.computer_status()
    assert found["os"] == su.probe_platform()
    assert found["disk"]["total"] >= found["disk"]["free"] > 0
    assert found["memory"]["total"] >= found["memory"]["available"] > 0
    assert 0 <= found["cpu"]["percent"] <= 100 and found["cpu"]["cores"] >= 1
    assert found["uptime_seconds"] > 0
    battery = found["battery"]
    assert battery is None or 0 <= battery["percent"] <= 100


# --- Sending -------------------------------------------------------------------------------


def fixed(monkeypatch) -> None:
    monkeypatch.setattr(
        su,
        "computer_status",
        lambda now=None, platform=None: {
            "os": "macos",
            "observed_at": su.iso(now or time.time()),
            "battery": None,
            "cpu": {"percent": 5.0, "cores": 8},
            "memory": {"total": 8 * GB, "available": 4 * GB},
            "disk": {"total": 100 * GB, "free": 50 * GB},
            "uptime_seconds": 60,
        },
    )


def test_the_status_goes_at_most_every_fifteen_minutes(paired, hub, monkeypatch):
    fixed(monkeypatch)
    now = time.time()
    state: dict[str, Any] = {}
    client = su.Client(hub.url, su.load_token(paired))
    assert su.send_status(paired, client, "mac", state, now=now)
    (sent,) = hub.statuses
    assert sent["machine"] == "mac" and sent["os"] == "macos"
    assert sent["disk"] == {"total": 100 * GB, "free": 50 * GB} and sent["battery"] is None
    assert not su.send_status(paired, client, "mac", state, now=now + 60)
    assert not su.send_status(paired, client, "mac", state, now=now + 899)
    assert su.send_status(paired, client, "mac", state, now=now + 901)
    assert len(hub.statuses) == 2


def test_only_numbers_and_the_computer_name_leave(paired, hub, monkeypatch):
    now = time.time()
    client = su.Client(hub.url, su.load_token(paired))
    monkeypatch.setattr(
        su, "computer_presence", lambda now=None: {"idle_seconds": 7, "locked": False}
    )
    monkeypatch.setattr(su, "local_notes", lambda: {"until": "2026-12-09", "agents": None})
    assert su.send_status(paired, client, "mac", {}, now=now)
    (sent,) = hub.statuses
    assert sent.pop("notes") == {"until": "2026-12-09", "agents": None}
    assert set(sent) == {
        "machine",
        "os",
        "observed_at",
        "battery",
        "cpu",
        "memory",
        "disk",
        "uptime_seconds",
        "uploader_version",
        "presence",
    }
    assert sent["presence"] == {"idle_seconds": 7, "locked": False}
    assert sent["uploader_version"] == su.VERSION
    assert str(paired.home) not in str(sent)


def test_a_hub_without_the_route_is_asked_again_a_day_later(paired, hub, monkeypatch):
    fixed(monkeypatch)
    hub.status_route = False
    now = time.time()
    state: dict[str, Any] = {}
    client = su.Client(hub.url, su.load_token(paired))
    assert not su.send_status(paired, client, "mac", state, now=now)
    assert not su.send_status(paired, client, "mac", state, now=now + 3600)
    assert su.status_due(state, now + 24 * 3600 + 1)
    puts = [r for r in hub.requests if r["path"].endswith("/sessions/status")]
    assert len(puts) == 1


def test_an_unreachable_hub_is_logged_and_retried_at_the_next_run(paired, hub, monkeypatch):
    fixed(monkeypatch)
    hub.server.shutdown()
    hub.server.server_close()
    now = time.time()
    state: dict[str, Any] = {}
    client = su.Client(hub.url, su.load_token(paired))
    assert not su.send_status(paired, client, "mac", state, now=now)
    assert su.status_due(state, now + 1)


def test_presence_is_read_from_what_each_system_says(monkeypatch):
    assert su.parse_hid_idle('    | |   "HIDIdleTime" = 212511139833\n') == 212
    assert su.parse_hid_idle("nothing") is None
    assert su.parse_console_locked("<key>IOConsoleLocked</key>\n\t<true/>") is True
    assert su.parse_console_locked("<key>IOConsoleLocked</key>\n\t<false/>") is False
    assert su.parse_console_locked("<dict/>") is None
    assert su.parse_login_session("IdleHint=no\nLockedHint=no\n", 100.0) == (0, False)
    since = 1_000_000 * 40
    assert su.parse_login_session(
        f"IdleHint=yes\nIdleSinceHint={since}\nLockedHint=yes\n", 100.0
    ) == (60, True)
    assert su.parse_login_session("", 100.0) == (None, None)

    answers = {
        "IOHIDSystem": '"HIDIdleTime" = 5000000000',
        "-a": "<key>IOConsoleLocked</key><true/>",
    }
    monkeypatch.setattr(
        su, "_probe_command", lambda argv: answers["IOHIDSystem" if "IOHIDSystem" in argv else "-a"]
    )
    assert su.computer_presence(0.0, "darwin") == {"idle_seconds": 5, "locked": True}
    monkeypatch.setattr(su, "_probe_command", lambda argv: None)
    assert su.computer_presence(0.0, "darwin") is None
    assert su.computer_presence(0.0, "win32") is None


def test_the_upload_sends_the_status_after_the_transcripts(paired, hub, monkeypatch):
    fixed(monkeypatch)
    assert su.upload(paired, budget=5)["ok"]
    assert len(hub.statuses) == 1
    assert su.upload(paired, budget=5)["ok"]
    assert len(hub.statuses) == 1, "the second run is inside the fifteen minutes"
