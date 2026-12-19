"""apple/ci_scripts/ci_post_clone.sh, the first step of every Xcode Cloud build: it stops at
once when the build would be the generic org.example.lineup, which Apple refuses to sign at
export, and otherwise writes the signing settings and generates the project."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "apple" / "ci_scripts" / "ci_post_clone.sh"
IDENTITY = {
    "LINEUP_BUNDLE_ID": "com.example.sam.lineup",
    "LINEUP_APP_GROUP": "group.com.example.sam.lineup",
    "LINEUP_KEYCHAIN_SERVICE": "com.example.sam.lineup",
    "LINEUP_ID_PREFIX": "lineup",
}

pytestmark = pytest.mark.skipif(shutil.which("sh") is None, reason="needs a POSIX shell")


def run(tmp_path: Path, **env: str) -> subprocess.CompletedProcess[str]:
    """The script in a fake clone, with an xcodegen that only records it ran."""
    apple = tmp_path / "clone" / "apple"
    (apple / "Config").mkdir(parents=True)
    (apple / "Package.resolved").write_text('{"pins": []}\n')
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    defaults = bin_dir / "defaults"
    defaults.write_text(f'#!/bin/sh\necho "$@" > "{tmp_path}/defaults-ran"\n')
    defaults.chmod(0o755)
    xcodegen = bin_dir / "xcodegen"
    xcodegen.write_text("#!/bin/sh\nmkdir -p Lineup.xcodeproj && touch ../xcodegen-ran\n")
    xcodegen.chmod(0o755)
    return subprocess.run(  # noqa: S603 - the repository's own script
        [shutil.which("sh") or "/bin/sh", str(SCRIPT)],
        env={
            "PATH": f"{bin_dir}:/usr/bin:/bin",
            "CI_PRIMARY_REPOSITORY_PATH": str(tmp_path / "clone"),
            "LINEUP_TEAM_ID": "ABCDE12345",
            **env,
        },
        capture_output=True,
        text=True,
        timeout=30,
    )


@pytest.mark.parametrize("ci", [{"CI_XCODE_CLOUD": "TRUE", "CI": "TRUE"}, {"CI": "TRUE"}])
def test_xcode_cloud_without_a_bundle_id_stops_before_anything_and_says_what_to_set(tmp_path, ci):
    done = run(tmp_path, **ci)

    assert done.returncode == 1
    for name in [*IDENTITY, "LINEUP_LINK_HOST"]:
        assert name in done.stderr
    assert "org.example.lineup" in done.stderr
    assert "apple/ARCHITECTURE.md" in done.stderr and "#0-names" in done.stderr
    assert not (tmp_path / "clone" / "apple" / "Config" / "Signing.xcconfig").exists()
    assert not (tmp_path / "clone" / "xcodegen-ran").exists()


def test_xcode_cloud_with_the_publishers_identity_writes_it_and_generates_the_project(
    tmp_path,
):
    done = run(tmp_path, CI_XCODE_CLOUD="TRUE", CI="TRUE", **IDENTITY)

    assert done.returncode == 0, done.stderr
    apple = tmp_path / "clone" / "apple"
    signing = (apple / "Config" / "Signing.xcconfig").read_text().splitlines()
    assert "DEVELOPMENT_TEAM = ABCDE12345" in signing
    for name, value in IDENTITY.items():
        assert f"{name} = {value}" in signing
    assert (tmp_path / "clone" / "xcodegen-ran").exists()
    pins = apple / "Lineup.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    assert pins.read_text() == '{"pins": []}\n'
    assert "IDESkipPackagePluginFingerprintValidatation" in (tmp_path / "defaults-ran").read_text()


def test_the_committed_pins_cover_every_package_of_the_app():
    def pins(path: Path) -> dict[str, dict]:
        return {pin["identity"]: pin["state"] for pin in json.loads(path.read_text())["pins"]}

    app = pins(ROOT / "apple" / "Package.resolved")
    for identity, state in pins(ROOT / "apple/Packages/HubKit/Package.resolved").items():
        assert app[identity] == state
    project = (ROOT / "apple" / "project.yml").read_text()
    remote = re.findall(r'url: "([^"]+)", exactVersion: ([\d.]+)', project)
    assert remote and len(remote) == project.count("url: ")
    for url, version in remote:
        assert app[url.rsplit("/", 1)[-1].removesuffix(".git").lower()]["version"] == version


def test_outside_xcode_cloud_the_generic_build_still_goes_through(tmp_path):
    done = run(tmp_path)

    assert done.returncode == 0, done.stderr
    assert not (tmp_path / "defaults-ran").exists()
    signing = (tmp_path / "clone" / "apple" / "Config" / "Signing.xcconfig").read_text()
    assert "LINEUP_BUNDLE_ID" not in signing
