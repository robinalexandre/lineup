"""The programs a subscription engine runs (Claude Code, Codex, Copilot) and those of the coder
(Codex, OpenCode), fetched at the agent's first start, or at a first job, into
DATA_DIR/engines/<name>/<version>/ instead of being baked into the image.

Each is pinned here: an exact version and, per platform, the SHA-256 of the download and
of the program itself. A download comes over HTTPS from the vendor's own release host
only (redirects included), is checked before it is put where it runs, and the program is
checked again at each start; a mismatch is refused, never retried elsewhere. Nothing runs
during the install: no package manager, no install script. A release of the agent that
bumps a pin installs the new version at its next start and removes the old one; once a
version is installed, nothing is downloaded again, so the agent starts offline.
scripts/engine_pins.py prints a new pin from the vendor's published checksums.
"""

from __future__ import annotations

import asyncio
import contextlib
import hashlib
import json
import logging
import os
import platform
import shutil
import subprocess
import tarfile
import threading
import time
from collections.abc import Callable, Iterator, Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Literal
from urllib.parse import urlsplit

import httpx

log = logging.getLogger(__name__)

CHUNK = 1 << 20
MAX_REDIRECTS = 5
TIMEOUT = httpx.Timeout(60.0, connect=30.0)


class InstallError(Exception):
    """The program could not be installed; the message says why, for the log and the user."""


class Unreachable(InstallError):
    """The download didn't go through (the network, the host): tried again later."""


@dataclass(frozen=True)
class Download:
    url: str
    # Of the file downloaded, and of the program once out of its archive (the same for a
    # program downloaded bare).
    sha256: str
    size: int
    program_sha256: str
    # The program's name inside a .tar.gz; empty when the download is the program.
    member: str = ""


@dataclass(frozen=True)
class Cli:
    name: str
    label: str
    version: str
    program: str
    # Where a download, and each redirect it takes, may go.
    hosts: frozenset[str]
    downloads: Mapping[str, Download]


def _claude_code(version: str, pins: dict[str, tuple[str, int]]) -> Cli:
    base = "https://downloads.claude.ai/claude-code-releases"
    return Cli(
        name="claude-code",
        label="Claude Code",
        version=version,
        program="claude",
        hosts=frozenset({"downloads.claude.ai"}),
        downloads={
            key: Download(f"{base}/{version}/{key}/claude", sha, size, sha)
            for key, (sha, size) in pins.items()
        },
    )


# The SDK the "subscription" extra pins (pyproject.toml), and the Claude Code it was
# released with (its _cli_version.py): the two are bumped together. The checksums are the
# release's own manifest: https://downloads.claude.ai/claude-code-releases/<version>/manifest.json
CLAUDE_AGENT_SDK = "0.2.202"
CLAUDE_CODE = _claude_code(
    "2.1.355",
    {
        "linux-x64": (
            "74c5538dddbdbacc701f55ada9b49f5b28790929678fcefe7e2e0c0331e48eb2",
            326361776,
        ),
        "linux-arm64": (
            "9122e782be1afe2477fc686d38ef821670a92d5a9ae1b7a24835bf924b4d9947",
            350545480,
        ),
        "linux-x64-musl": (
            "9379e8d2af9f9c0f5ee053d18facf0b6eac6b230fbf2333a519a030e4aff2b18",
            317002960,
        ),
        "linux-arm64-musl": (
            "5e2998af7aca24fd14b62700389a056dcced847ebafc610a09e73c5002436b1c",
            341865496,
        ),
        "darwin-arm64": (
            "6242fc4c883d615fa49ad051efe64b5879bc8d580252cf5e85ebb6860ee64853",
            339611984,
        ),
        "darwin-x64": (
            "fe99e8b15d56c7411accf28e98ad0d72975520690b4f609ff44e0438d7347ec9",
            318132368,
        ),
    },
)


# The vendor's name for each platform's build of Codex: Linux builds are static (musl),
# so one serves glibc and musl alike.
CODEX_TARGETS = {
    "linux-x64": "x86_64-unknown-linux-musl",
    "linux-x64-musl": "x86_64-unknown-linux-musl",
    "linux-arm64": "aarch64-unknown-linux-musl",
    "linux-arm64-musl": "aarch64-unknown-linux-musl",
    "darwin-arm64": "aarch64-apple-darwin",
    "darwin-x64": "x86_64-apple-darwin",
}


def _codex(version: str, pins: dict[str, tuple[str, int, str]]) -> Cli:
    """pins: per vendor target, the archive's SHA-256 (GitHub's own digest of the release
    asset), its size, and the SHA-256 of the program inside."""
    base = f"https://github.com/openai/codex/releases/download/rust-v{version}"
    return Cli(
        name="codex",
        label="Codex",
        version=version,
        program="codex",
        # github.com answers with a redirect to its release storage.
        hosts=frozenset(
            {
                "github.com",
                "release-assets.githubusercontent.com",
                "objects.githubusercontent.com",
            }
        ),
        downloads={
            key: Download(
                f"{base}/codex-{target}.tar.gz",
                pins[target][0],
                pins[target][1],
                pins[target][2],
                member=f"codex-{target}",
            )
            for key, target in CODEX_TARGETS.items()
        },
    )


# https://github.com/openai/codex/releases/tag/rust-v<version>; scripts/engine_pins.py
# prints a new pin, and what to check in engine_codex.py before taking it.
CODEX = _codex(
    "0.174.0",
    {
        "x86_64-unknown-linux-musl": (
            "f724403204e9c42ce4d4f7d4a3de15b1d7aadb267cd0dd86e1f8d6e6da54aca1",
            116702170,
            "3ad531ae35b6619a9a6545d8d337aefb6efe9a63c7595da813a2c1e837944c1f",
        ),
        "aarch64-unknown-linux-musl": (
            "0e9d1672dababe7ff0acdb78126d44faefaba7481805e7f1adad6f96e371275f",
            118341914,
            "33a9518a5c8a23bb9e6706f57dae81db0dd48c2f7defd024edb3e060411806f7",
        ),
        "aarch64-apple-darwin": (
            "129aec211a2fcaffc7292fca4b7d9a413daa87b1cb562b83b31ed3058bb222d0",
            111757402,
            "5a636cfee64f3f39399a37ba9808fdeb737c6d90c5534dfa90deab7b8b9126c7",
        ),
        "x86_64-apple-darwin": (
            "aa52912c59d71e6bfd61ec8af2b5da193a36a333fb54bb81cc2a51da45d5957c",
            121166866,
            "eb2f2f803a94c7e2299f79c4fbd08c465bba0c09c6ab9e084f88e43cb4e054a8",
        ),
    },
)


# Codex's list of models gives each the way it gets its tools. "code_mode_only", every
# model's since late 2026, is one tool that runs code in a program shipped beside Codex
# (codex-code-mode-host): without it, as installed here, the model is offered no tool at all,
# neither the client's nor Codex's own. "direct" offers them one by one, as before; Responses
# Lite, which goes with the first, would replace the hosted web search by a tool of its own.
DIRECT_TOOLS = {"tool_mode": "direct", "use_responses_lite": False}
CATALOG_SECONDS = 24 * 3600
CATALOG_TIMEOUT = 60
CATALOG_RETRY = 3600


def codex_catalog(
    command: list[str], env: Mapping[str, str], folder: Path, **change: object
) -> str:
    """The setting that gives Codex its own list of models with the tools offered directly
    (and ``change``), written in ``folder`` once a day. ``command``: Codex. Blocking."""
    path = folder / "models-direct.json"
    with _catalog_lock:
        _renew_catalog(path, command, env, change)
    return f"model_catalog_json={json.dumps(str(path))}"


_catalog_lock = threading.Lock()
_catalog_failed: dict[Path, float] = {}


def _renew_catalog(
    path: Path, command: list[str], env: Mapping[str, str], change: Mapping[str, object]
) -> None:
    folder = path.parent
    with contextlib.suppress(OSError):
        written = path.stat().st_mtime
        if time.time() - CATALOG_SECONDS < written > Path(command[0]).stat().st_mtime:
            return
        if time.monotonic() < _catalog_failed.get(path, 0):
            return
    try:
        said = subprocess.run(  # noqa: S603 (the pinned program)
            [*command, "debug", "models"],
            env=dict(env),
            cwd=folder,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=CATALOG_TIMEOUT,
            check=True,
        ).stdout
        models = [{**m, **DIRECT_TOOLS, **change} for m in json.loads(said)["models"]]
        if not models:
            raise ValueError("no model")
    except (OSError, subprocess.SubprocessError, ValueError, LookupError, TypeError) as exc:
        if not path.is_file():
            raise InstallError(f"Codex did not give its list of models: {exc!r}") from exc
        log.warning("Codex did not give its list of models, the last one is kept: %r", exc)
        _catalog_failed[path] = time.monotonic() + CATALOG_RETRY
    else:
        # Named after the process: the assistant and a job may share the folder.
        part = path.with_suffix(f".{os.getpid()}.part")
        part.write_text(json.dumps({"models": models}))
        part.replace(path)
        _catalog_failed.pop(path, None)


def _opencode(version: str, pins: dict[str, tuple[str, int, str]]) -> Cli:
    """pins: per platform, the archive's SHA-256 (GitHub's own digest of the release asset),
    its size, and the SHA-256 of the program inside. Linux with glibc only: the coder's
    container is what runs it (coder/opencode.py)."""
    base = f"https://github.com/anomalyco/opencode/releases/download/v{version}"
    return Cli(
        name="opencode",
        label="OpenCode",
        version=version,
        program="opencode",
        hosts=CODEX.hosts,
        downloads={
            key: Download(f"{base}/opencode-{key}.tar.gz", *pin, member="opencode")
            for key, pin in pins.items()
        },
    )


# https://github.com/anomalyco/opencode/releases/tag/v<version>; scripts/engine_pins.py
# prints a new pin.
OPENCODE = _opencode(
    "2.6.7",
    {
        "linux-x64": (
            "528ca8f31e1260ac12e3a1898227637fec5254fd0286f0b56dbe740b8ba87217",
            129773307,
            "e92f7128630d206bd32ae5a8e9adfed106b1c97082ffdc591e742ae6a396d34f",
        ),
        "linux-arm64": (
            "0dfa90d9c80b232d017b6d14432306e47ed491eb9e99efdf2a8c2b4e261ee184",
            127608651,
            "1eeba81d810fff55f6cfbbacbeb566ee8b39c542b21650137000879294643634",
        ),
    },
)


def _copilot(version: str, pins: dict[str, tuple[str, int, str]]) -> Cli:
    """pins: per vendor target, the archive's SHA-256 (the release's SHA256SUMS.txt, GitHub's
    own digest of the asset too), its size, and the SHA-256 of the program inside."""
    base = f"https://github.com/github/copilot-cli/releases/download/v{version}"

    def key(target: str) -> str:
        system, _, arch = target.partition("-")
        return f"linux-{arch}-musl" if system == "linuxmusl" else target

    return Cli(
        name="copilot",
        label="GitHub Copilot",
        version=version,
        program="copilot",
        hosts=CODEX.hosts,
        downloads={
            key(target): Download(f"{base}/copilot-{target}.tar.gz", *pin, member="copilot")
            for target, pin in pins.items()
        },
    )


# The SDK the "subscription" extra pins (pyproject.toml), and the Copilot CLI it was released
# for (its _cli_version.py): the two are bumped together.
# https://github.com/github/copilot-cli/releases/tag/v<version>; scripts/engine_pins.py prints
# a new pin, and what to check in engine_copilot.py before taking it.
COPILOT_SDK = "2.0.16"
COPILOT = _copilot(
    "1.0.129",
    {
        "linux-x64": (
            "b505a3226876543e5f24a20fe00916b80ece8d349a78e7ab6d37dcb368bddf87",
            188981323,
            "d1eadd609a339dfd7131a677b375885dee1eeedf27fffe93c06a40d1db0a5bb3",
        ),
        "linux-arm64": (
            "cf54443fc1a324fa72eb1a5a94f22f622252b54bf43af7c9d8e892f155ea6701",
            182604262,
            "c32e59c1b1b881c8110b4fd6a80d3cb0069374a5f21741fb6e0fe75fa8016d71",
        ),
        "linuxmusl-x64": (
            "e89a2420568d3596f476c25b6093ff9fce313635bb0c38c2be1f82872f4646c3",
            191757564,
            "3480683d79e3ccf6cc29e2a86c57ae1a4e90c438a83af5e6d9b383c910e4638e",
        ),
        "linuxmusl-arm64": (
            "0fb981542876c915b352628fdee195b1992b487d8baa4d1435ce792f6c2913ea",
            176527702,
            "c04c6176e669f55b2a9577606d52d0fd284d4248a671987bab8796ad3df9b752",
        ),
        "darwin-arm64": (
            "27bfe735803d9b3aabfe1d56a56467e25b651314219c57f7c4657742d6cf1397",
            172653518,
            "cb3ed7c1687351480be40134599f4802a7b3823e1a9e594747ce7a383a269b06",
        ),
        "darwin-x64": (
            "43244295147a8cd36826374d5869d2b81bbf54feab27632fc54ac0dc0c6dc4db",
            181439134,
            "28a6504779f9f9c35c6c0f184520121e3889558c518d54e0504ff9b29a18e2aa",
        ),
    },
)


def platform_key() -> str:
    """This machine as the vendors name their builds: linux-x64, linux-arm64-musl,
    darwin-arm64..."""
    system = platform.system().lower()
    machine = platform.machine().lower()
    arch = {"x86_64": "x64", "amd64": "x64", "aarch64": "arm64", "arm64": "arm64"}.get(machine)
    if arch is None or system not in {"linux", "darwin"}:
        return f"{system}-{machine}"
    if system == "linux" and platform.libc_ver()[0] != "glibc":
        return f"linux-{arch}-musl"
    return f"{system}-{arch}"


def sha256_of(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as file:
        while chunk := file.read(CHUNK):
            digest.update(chunk)
    return digest.hexdigest()


def _allowed(cli: Cli, url: str) -> bool:
    parts = urlsplit(url)
    return parts.scheme == "https" and (parts.hostname or "") in cli.hosts


@contextlib.contextmanager
def _locked(path: Path) -> Iterator[None]:
    """One install at a time per program, across the agent's processes."""
    try:
        import fcntl
    except ImportError:  # not POSIX: the agent's server runs on Linux or macOS
        yield
        return
    with path.open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


def _fetch(cli: Cli, download: Download, dest: Path, client: httpx.Client) -> None:
    """The download into dest, its checksum checked; following redirects only within the
    vendor's hosts, over HTTPS."""
    url = download.url
    for _ in range(MAX_REDIRECTS + 1):
        if not _allowed(cli, url):
            raise InstallError(f"{cli.label}: refused to download from {url}")
        with client.stream("GET", url) as response:
            if response.is_redirect:
                url = str(response.url.join(response.headers.get("location", "")))
                continue
            if response.status_code != 200:
                raise Unreachable(
                    f"{cli.label} {cli.version}: the download answered "
                    f"{response.status_code} ({download.url})"
                )
            digest, size = hashlib.sha256(), 0
            with dest.open("wb") as file:
                for chunk in response.iter_bytes(CHUNK):
                    size += len(chunk)
                    if size > download.size:
                        raise InstallError(
                            f"{cli.label} {cli.version}: the download is larger than pinned"
                        )
                    digest.update(chunk)
                    file.write(chunk)
            if size != download.size or digest.hexdigest() != download.sha256:
                raise InstallError(
                    f"{cli.label} {cli.version}: the download doesn't match its pinned "
                    f"checksum (sha256 {digest.hexdigest()}, {size} bytes); refused"
                )
            return
    raise InstallError(f"{cli.label}: too many redirects from {download.url}")


def _unpack(cli: Cli, download: Download, archive: Path, dest: Path) -> None:
    """The one pinned member of a .tar.gz, read as a regular file and written by us: no
    path from the archive is ever used."""
    with tarfile.open(archive, "r:gz") as tar:
        try:
            member = tar.getmember(download.member)
        except KeyError:
            raise InstallError(f"{cli.label}: {download.member} is not in the archive") from None
        source = tar.extractfile(member) if member.isfile() else None
        if source is None:
            raise InstallError(f"{cli.label}: {download.member} is not a regular file")
        with source, dest.open("wb") as file:
            shutil.copyfileobj(source, file, CHUNK)


def install(
    cli: Cli,
    root: Path,
    *,
    client: httpx.Client | None = None,
    platform_name: str | None = None,
) -> Path:
    """The program's path, installed and checked; downloaded only when it isn't there or
    no longer matches its pin. Blocking: run it in a thread."""
    key = platform_name or platform_key()
    download = cli.downloads.get(key)
    if download is None:
        raise InstallError(f"{cli.label} {cli.version} has no build for {key}")
    home = root / cli.name
    folder = home / cli.version
    target = folder / cli.program
    home.mkdir(parents=True, exist_ok=True)
    with _locked(home / ".lock"):
        if target.is_file():
            if sha256_of(target) == download.program_sha256:
                _drop_others(home, cli.version)
                return target
            log.warning("%s %s changed on disk: installed again", cli.label, cli.version)
            target.unlink()
        folder.mkdir(parents=True, exist_ok=True)
        fetched = folder / f".{cli.program}.download"
        part = folder / f".{cli.program}.part"
        http = client or httpx.Client(timeout=TIMEOUT)
        try:
            try:
                _fetch(cli, download, fetched, http)
            finally:
                if client is None:
                    http.close()
            if download.member:
                _unpack(cli, download, fetched, part)
            else:
                fetched.replace(part)
            if sha256_of(part) != download.program_sha256:
                raise InstallError(
                    f"{cli.label} {cli.version}: the program doesn't match its pinned checksum"
                )
            # Run by the agent's own user only, like the rest of DATA_DIR.
            os.chmod(part, 0o700)
            part.replace(target)
        except httpx.HTTPError as exc:
            raise Unreachable(
                f"{cli.label} {cli.version}: download failed ({type(exc).__name__})"
            ) from exc
        finally:
            fetched.unlink(missing_ok=True)
            part.unlink(missing_ok=True)
        _drop_others(home, cli.version)
    log.info("%s %s installed in %s", cli.label, cli.version, folder)
    return target


def _drop_others(home: Path, keep: str) -> None:
    """The versions an earlier pin installed: a bump replaces them."""
    for entry in home.iterdir():
        if entry.is_dir() and entry.name != keep:
            shutil.rmtree(entry, ignore_errors=True)


State = Literal["waiting", "installing", "ready", "failed"]


class Program:
    """One engine's program for the running agent: installed in the background at
    startup, its state read by the engine (which waits for it) and by /health. A download
    that didn't go through is tried again when the engine is next asked, at most every
    RETRY_SECONDS; a checksum that doesn't match is not, until the agent restarts."""

    RETRY_SECONDS = 600
    SETTLE_SECONDS = 8

    def __init__(self, cli: Cli, root: Path, clock: Callable[[], float] = time.monotonic) -> None:
        self.cli = cli
        # Absolute: the SDK starts the program from another folder (its config dir), so a
        # relative DATA_DIR such as "data" would point nowhere.
        self.root = root.absolute()
        self.state: State = "waiting"
        self.error = ""
        self.path: Path | None = None
        self._clock = clock
        self._retry_at: float | None = None
        self._lock = asyncio.Lock()
        self._task: asyncio.Task[Path | None] | None = None

    @property
    def ready(self) -> bool:
        return self.path is not None

    def start(self) -> None:
        """The install in the background, unless it runs, is done, or may not run again
        yet."""
        if self.path is not None or (self._task is not None and not self._task.done()):
            return
        if self.state == "failed" and (self._retry_at is None or self._clock() < self._retry_at):
            return
        self._task = asyncio.get_running_loop().create_task(self.ensure())

    async def settle(self) -> None:
        """Waits a little for a program installed already, which is only being checked: a
        download is not worth waiting for."""
        target = self.root / self.cli.name / self.cli.version / self.cli.program
        if self.path is None and target.is_file():
            self.start()
            if self._task is not None:
                await asyncio.wait({self._task}, timeout=self.SETTLE_SECONDS)

    async def stop(self) -> None:
        if self._task is not None and not self._task.done():
            self._task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await self._task

    async def ensure(self) -> Path | None:
        async with self._lock:
            if self.path is not None:
                return self.path
            self.state = "installing"
            log.info(
                "%s %s: checking its install in %s", self.cli.label, self.cli.version, self.root
            )
            try:
                self.path = await asyncio.to_thread(install, self.cli, self.root)
            except (InstallError, OSError, tarfile.TarError) as exc:
                self.state, self.error = "failed", str(exc)
                again = isinstance(exc, Unreachable)
                self._retry_at = self._clock() + self.RETRY_SECONDS if again else None
                log.error("%s could not be installed: %s", self.cli.label, exc)
                return None
            self.state, self.error = "ready", ""
            return self.path
