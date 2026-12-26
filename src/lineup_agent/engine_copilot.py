"""The agent on the user's GitHub Copilot plan: a turn run by the Copilot CLI through GitHub's
Copilot SDK (ENGINE=copilot-subscription, only with LLM_PROVIDER=github-copilot;
docs/copilot-subscription.md).

Copilot is the model here and nothing more, as Codex is on a ChatGPT plan (engine_codex.py).
The SDK's "empty" mode starts it with no tool, no instruction file, no memory, no skill, no
hook and no MCP server; the session is given the agent's own tools and only those
(``custom:*``), whose calls come back here and run through the registry, so every guardrail
applies exactly as on the API. Three things hold it, each closed by default: the tools it
lists once the session is up must all be the agent's, before a word is sent to it; a permission
it asks for, a tool of an MCP server or anything else it does by itself (``ACTS``) kills it at
once and turns the engine off until the agent restarts; and a tool that succeeded without having
run here counts as such. GitHub may offer a signed-in plan a tool that no test without an
account can show: that is what the second is for.

A model also asks, by mistake, for a tool nobody gave it: the CLI says it starts, then that it
doesn't exist. That kills the CLI and ends the turn too, but the engine stays on, unless it
happens ``UNKNOWN_TOOLS`` times within an hour, which looks like an injection.

It starts in an empty folder of its own, with an environment that holds nothing of the
agent's (no key, no GITHUB_TOKEN), and only the GitHub sign-in kept in COPILOT_HOME
(DATA_DIR/copilot) is accepted: another credential, or a model provider of the user's own,
is refused. Each turn is a fresh process that gets the history in its prompt, killed on the
way out; what it wrote of the session is erased with it.

The sign-in is ``copilot login --device-code``: the first turn without one starts it and the
user gets the address and the code in the reply. Without a keyring the CLI refuses to keep the
login unless its settings say to write it in a file, which prepare() does: it stays in
COPILOT_HOME, readable by the agent's user only.
"""

from __future__ import annotations

import asyncio
import base64
import contextlib
import importlib
import importlib.util
import json
import logging
import re
import shutil
import tempfile
import time
import uuid
from collections.abc import Callable, Iterator, Sequence
from pathlib import Path
from typing import Any

from lineup_agent.engine import (
    FAILURE_PAUSE_SECONDS,
    FILE_NOTE,
    LIMIT,
    LIMIT_PAUSE_SECONDS,
    EngineNeedsLogin,
    EngineNotReady,
    EngineTurn,
    Progress,
    SubscriptionUnavailable,
    ToolCall,
    ToolSource,
    UnknownTool,
    files_apart,
    not_ready,
    render_prompt,
    wire_schema,
)
from lineup_agent.engine_cli import Program
from lineup_agent.engine_plan import (
    LOGIN_SECONDS,
    OUT_OF_ROUNDS,
    PICTURES,
    READ,
    TURN_SECONDS,
    Shown,
    TurnLog,
    attached,
    check_files,
    device_sign_in,
    run_seconds,
)
from lineup_agent.pdf_reading import without_pdfs
from lineup_agent.sign_ins import COPILOT, REFUSED

log = logging.getLogger(__name__)

PLAN = "GitHub Copilot"
SDK = "copilot"
# How get_auth_status names the login of `copilot login`; any other (a token of the
# environment, the gh CLI's, an API key) is another account's than the one the user chose here.
USER_LOGIN = "user"
# Written once `copilot login` ended well: whether there is a login, without starting the CLI.
SIGNED_IN = "signed-in"
SETTINGS = "settings.json"
CONFIG = "config.json"
CACHE = "cache"
RUNS = "runs"
# What a run leaves in COPILOT_HOME, erased after it: the session, the logs, and whatever would
# give the next one a tool, a hook, an instruction or a model of someone else's.
LEFT_BY_RUNS = (
    "session-state",
    "session-store.db",
    "session-store.db-shm",
    "session-store.db-wal",
    "logs",
    "agents",
    "hooks",
    "skills",
    "installed-plugins",
    "mcp-config.json",
    "permissions-config.json",
    "providers.json",
    "copilot-instructions.md",
)
ENVIRONMENT = {
    "PATH": "/usr/local/bin:/usr/bin:/bin",
    "LANG": "C.UTF-8",
    "COPILOT_TELEMETRY_DISABLED": "true",
    "COPILOT_AUTO_UPDATE": "false",
    "COPILOT_DISABLE_LOGIN_SHELL_ENV": "1",
    # The login in its file, never a keyring of the machine's.
    "COPILOT_DISABLE_KEYTAR": "1",
}
# The events that say Copilot did, or asks to do, something by itself. None can happen with
# what it is given: any of them stops the turn and turns the engine off.
ACTS = (
    "permission.requested",
    "subagent.",
    "skill.",
    "hook.",
    "workflow.",
    "command.",
    "sampling.",
    "mcp.oauth_required",
    "mcp_app.",
    "user_input.requested",
    "elicitation.requested",
    "exit_plan_mode.requested",
    "tool.user_requested",
    "tool.shell_output",
    "tool_search.activated",
    "assistant.server_tool_progress",
    "session.schedule_created",
    "session.managed_plugin_progress",
    "session.canvas.opened",
)
# Turns in which the model asked for a tool it does not have, within UNKNOWN_SECONDS, that turn
# the engine off.
UNKNOWN_TOOLS = 3
UNKNOWN_SECONDS = 3600
LOGIN_URL = re.compile(r"https://[^\s'\"<>]+")
LOGIN_CODE = re.compile(r"\b[A-Z0-9]{4}-[A-Z0-9]{4}\b")
SIGNED_OUT_CODES = {"no_account", "unauthorized"}
LIMITS = {"rate_limit", "quota"}
# How often a turn under way checks that the CLI still runs.
ALIVE_SECONDS = 1
# How long a limit may pause the plan when GitHub says when it ends.
LONGEST_PAUSE = 24 * 3600
# The CLI keeps its files here only (COPILOT_HOME, its cache): no .netrc, no .gitconfig.
OWNER_ONLY = 0o700


def copilot_sdk_installed() -> bool:
    return importlib.util.find_spec(SDK) is not None


class _Run:
    """One turn: what Copilot's events say, and the agent's tools it calls."""

    def __init__(
        self,
        engine: CopilotEngine,
        client: Any,
        tools: frozenset[str],
        call: ToolCall | None,
        max_turns: int,
        progress: Progress | None,
    ) -> None:
        self.log = TurnLog(progress)
        self.over = asyncio.Event()
        # What Copilot did that it must not: the reason, as the user's log says it.
        self.violation = ""
        # The tool the model asked for and does not have.
        self.unknown = ""
        self.error: Any = None
        self.failure: Exception | None = None
        self.killing: asyncio.Task[None] | None = None
        self._engine = engine
        self._client = client
        self._tools = tools
        self._call = call
        self._max_turns = max_turns
        self._started: dict[str, str] = {}
        self._ran: set[str] = set()
        # One at a time, as the agent's taint asks: a call decided beside another one runs
        # after what that one read is known.
        self._one = asyncio.Lock()

    def acted(self, what: str) -> None:
        if self.violation:
            return
        self.violation = (
            f"Copilot acted by itself ({what}): stopped, and the engine is off until the "
            "agent restarts"
        )
        self._engine.break_down()
        log.error("Copilot acted by itself (%s): killed, engine off", what)
        self._kill()

    def asked_unknown(self, name: str) -> None:
        if self.killed:
            return
        self.unknown = name or "unnamed"
        self._kill()
        if self._engine.too_many_unknown():
            self.acted(f"{UNKNOWN_TOOLS} tools it does not have within an hour, the last {name}")
        else:
            log.warning("The model asked for %s, which it does not have: Copilot killed", name)

    @property
    def killed(self) -> bool:
        return self.killing is not None

    def _kill(self) -> None:
        if self.killing is None:
            self.killing = asyncio.get_running_loop().create_task(self._client.force_stop())
        self.over.set()

    def event(self, event: Any) -> None:
        """Every event of the session, in order. The SDK only logs what a handler raises, so
        an event this can't read stops the run too."""
        try:
            self._read(event)
        except Exception as exc:  # noqa: BLE001 (fails closed)
            self.acted(f"an event this agent can't read: {type(exc).__name__}")

    def _read(self, event: Any) -> None:
        kind = str(getattr(event.type, "value", event.type))
        if kind == "unknown":
            kind = str(event.raw_type or kind)
        data = event.data
        if kind == "tool.execution_start":
            if data.mcp_server_name:
                self.acted(f"tool {data.tool_name}")
                return
            # An unknown one too: should it then succeed, it did run, and not here.
            self._started[data.tool_call_id] = data.tool_name
            if data.tool_name not in self._tools:
                self.asked_unknown(data.tool_name)
        elif kind == "tool.execution_complete":
            if data.tool_call_id not in self._started:
                self.acted("a tool that never said it started")
            elif data.success and data.tool_call_id not in self._ran:
                self.acted(f"a {self._started[data.tool_call_id]} that is not the agent's")
        elif kind == "external_tool.requested":
            if data.tool_name not in self._tools:
                self.acted(f"tool {data.tool_name}")
        elif kind.startswith(ACTS):
            self.acted(kind)
        elif kind == "assistant.message":
            served = data.server_tools
            if served is not None and (
                served.items or served.raw_content_blocks or served.advisor_model
            ):
                self.acted("a tool run by the model's provider")
            else:
                self.log.text(data.content)
        elif kind == "session.error":
            self.error = data
            self.over.set()
        elif kind == "session.idle":
            self.over.set()

    def refuse(self, request: Any, _invocation: Any) -> Any:
        self.acted(f"permission asked for {getattr(request, 'kind', 'something')}")
        return importlib.import_module(f"{SDK}.session").PermissionDecisionReject()

    async def tool(self, invocation: Any) -> Any:
        """One of the agent's tools, called by the model: run by the registry."""
        result = importlib.import_module(f"{SDK}.tools").ToolResult
        async with self._one:
            if self.killed or self.failure is not None or self._call is None:
                return result("Not run.", result_type="failure")
            call_id, name = invocation.tool_call_id, invocation.tool_name
            args = invocation.arguments if isinstance(invocation.arguments, dict) else {}
            self._ran.add(call_id)
            self.log.calls += 1
            if self.log.calls > self._max_turns:
                self.log.turn.out_of_rounds = True
                if self.log.calls > self._max_turns + 2:
                    self.over.set()
                return result(OUT_OF_ROUNDS, result_type="failure")
            try:
                await self.log.called(call_id, name, args)
                content, is_error = await self._call(name, args)
                self.log.result(call_id, content, is_error)
                text, pictures = _output(await without_pdfs(content))
            except Exception as exc:  # noqa: BLE001 (the SDK would hand it to the model)
                self.failure = exc
                self.over.set()
                raise
            return result(
                text,
                result_type="failure" if is_error else "success",
                binary_results_for_llm=pictures or None,
                # Never written to a file the model couldn't open.
                skip_large_output_processing=True,
            )


def _output(content: Any) -> tuple[str, list[Any]]:
    """A tool's result as the SDK takes it: its text, and its pictures."""
    if isinstance(content, str):
        return content, []
    picture = importlib.import_module(f"{SDK}.tools").ToolBinaryResult
    texts, pictures = [], []
    for block in content:
        source = block.get("source") or {} if isinstance(block, dict) else {}
        if isinstance(block, dict) and block.get("type") == "text":
            texts.append(block["text"])
        elif source.get("type") == "base64" and block.get("type") == "image":
            pictures.append(picture(data=source["data"], mime_type=source["media_type"]))
        else:
            texts.append(FILE_NOTE)
    return "\n".join(texts), pictures


# Runs under way per COPILOT_HOME, whichever engine (model) they belong to: what they left is
# erased when none is left.
_RUNNING: dict[str, int] = {}


class CopilotEngine:
    def __init__(
        self,
        *,
        model: str,
        home: Path,
        program: Program | None,
        command: Callable[[], list[str]] | None = None,
        clock: Callable[[], float] = time.monotonic,
        turn_seconds: float = TURN_SECONDS,
    ) -> None:
        # Empty: Copilot's own default model for the plan.
        self._model = model
        # Absolute: the CLI starts in a run's own folder, where a relative DATA_DIR ("data")
        # points nowhere.
        self._home = home.absolute()
        self._program = program
        # The CLI's command line, given by the tests; the installed program otherwise.
        self._command = command
        self._clock = clock
        self._turn_seconds = turn_seconds
        self._paused_until = 0.0
        self._broken = False
        # Times in a row the CLI said it is not signed in.
        self._unknown = 0
        # When the model asked for a tool it does not have.
        self._unknown_tools: list[float] = []
        self._login_lock = asyncio.Lock()
        self.plan = PLAN

    @property
    def available(self) -> bool:
        return (
            not self._broken
            and self._clock() >= self._paused_until
            and (self._program is None or self._program.ready)
        )

    def not_ready(self) -> EngineNotReady | None:
        return not_ready(self._program)

    def pause(self, seconds: float, why: str) -> None:
        self._paused_until = self._clock() + seconds
        log.warning("GitHub Copilot plan engine paused for %d s: %s", seconds, why)

    def break_down(self) -> None:
        """Off until the agent restarts."""
        self._broken = True

    def too_many_unknown(self) -> bool:
        """One more turn ended by a tool the model does not have: whether that is too many."""
        now = self._clock()
        recent = [at for at in self._unknown_tools if now - at < UNKNOWN_SECONDS]
        self._unknown_tools = [*recent, now]
        return len(self._unknown_tools) >= UNKNOWN_TOOLS

    @property
    def signed_in(self) -> bool:
        return (self._home / SIGNED_IN).is_file()

    async def run_turn(
        self,
        system: str,
        messages: list[dict[str, Any]],
        tools: ToolSource,
        call: ToolCall,
        *,
        max_turns: int,
        progress: Progress | None = None,
        builtin: Sequence[str] = (),
        files: dict[str, bytes] | None = None,
        max_fetches: int = 20,
    ) -> EngineTurn:
        """builtin and files are Claude Code's (engine.ClaudeCodeEngine): Read of pictures
        and PDFs is their content attached, as the files of the new message are; the web is
        for the agent's own tools, so anything else goes to the API."""
        messages, sent = files_apart(messages)
        files = {**(files or {}), **sent}
        self._check(builtin, files)
        prompt, pictures = await attached(render_prompt(messages, prefix=""), files)
        return await self._run(
            system, prompt, tools.definitions(), call, max_turns, progress, pictures
        )

    async def complete(
        self,
        system: str,
        text: str,
        *,
        builtin: Sequence[str] = (),
        files: dict[str, bytes] | None = None,
        max_turns: int = 1,
    ) -> str:
        self._check(builtin, files)
        prompt, pictures = await attached(text, files or {})
        turn = await self._run(system, prompt, [], None, max_turns, None, pictures)
        if not turn.text:
            raise SubscriptionUnavailable("no answer")
        return turn.text

    def _check(self, builtin: Sequence[str], files: dict[str, bytes] | None) -> None:
        if why := self.not_ready():
            raise why
        if not self.available:
            raise SubscriptionUnavailable("the engine is paused")
        if other := set(builtin) - {READ}:
            raise SubscriptionUnavailable(f"Copilot has nothing here for {sorted(other)}")
        check_files("Copilot", builtin, files)

    # --- The CLI -------------------------------------------------------------------------------

    def _argv(self) -> list[str]:
        if self._command is not None:
            return self._command()
        assert self._program is not None and self._program.path is not None
        return [str(self._program.path)]

    def _env(self, folder: Path) -> dict[str, str]:
        """Nothing of the agent's environment: no key, no token, no proxy secret."""
        return {
            **ENVIRONMENT,
            "HOME": str(self._home),
            "TMPDIR": str(folder),
            "COPILOT_HOME": str(self._home),
            # The program unpacks itself there once (some 350 MB): kept from a run to the next.
            "COPILOT_CACHE_HOME": str(self._home / CACHE),
        }

    @contextlib.contextmanager
    def _folder(self) -> Iterator[Path]:
        """An empty folder for one run. What the runs left behind is erased when the last one
        ends, and before the first one starts (after a crash)."""
        key = str(self._home)
        if not _RUNNING.get(key):
            self._prepare()
        _RUNNING[key] = _RUNNING.get(key, 0) + 1
        folder = Path(tempfile.mkdtemp(prefix="run-", dir=self._home / RUNS))
        try:
            yield folder
        finally:
            shutil.rmtree(folder, ignore_errors=True)
            _RUNNING[key] -= 1
            if not _RUNNING[key]:
                self._sweep()

    def _prepare(self) -> None:
        (self._home / RUNS).mkdir(parents=True, exist_ok=True)
        self._home.chmod(OWNER_ONLY)
        self._sweep()
        for old in (self._home / RUNS).iterdir():
            shutil.rmtree(old, ignore_errors=True)
        # Written whole at each start: the only settings the CLI has here.
        settings = self._home / SETTINGS
        settings.write_text(json.dumps({"storeTokenPlaintext": True}))
        settings.chmod(0o600)
        # The copies an earlier version of the program unpacked.
        if self._program is not None:
            for version in (self._home / CACHE / "pkg").glob("*/*.*.*"):
                if version.is_dir() and version.name != self._program.cli.version:
                    shutil.rmtree(version, ignore_errors=True)

    def _sweep(self) -> None:
        for name in LEFT_BY_RUNS:
            left = self._home / name
            if left.is_dir() and not left.is_symlink():
                shutil.rmtree(left, ignore_errors=True)
            else:
                left.unlink(missing_ok=True)

    def _client(self, sdk: Any, folder: Path) -> Any:
        program, *args = self._argv()
        return sdk.CopilotClient(
            mode="empty",
            # The sign-in of COPILOT_HOME; _account checks it is that one.
            github={"use_logged_in_user": True},
            runtime=sdk.RuntimeConnection.for_spawned_stdio(
                path=program,
                args=args,
                env=self._env(folder),
                working_directory=str(folder),
                base_directory=str(self._home),
            ),
        )

    def _models(self) -> dict[str, Any]:
        """Where the models come from, in create_session's words: the plan (nothing to say).
        tests/copilot_live.py puts a model of its own there; nothing else may."""
        return {"model": self._model} if self._model else {}

    async def _run(
        self,
        system: str,
        prompt: str,
        definitions: list[dict[str, Any]],
        call: ToolCall | None,
        max_turns: int,
        progress: Progress | None,
        pictures: dict[str, bytes],
    ) -> EngineTurn:
        if not self.signed_in:
            raise await self.sign_in()
        # A second or so the first time, off the loop: the SDK is a large module.
        sdk = await asyncio.to_thread(importlib.import_module, SDK)
        tool = (await asyncio.to_thread(importlib.import_module, f"{SDK}.tools")).Tool
        names = frozenset(d["name"] for d in definitions)
        with self._folder() as folder:
            client = self._client(sdk, folder)
            run = _Run(self, client, names, call, max_turns, progress)
            try:
                async with asyncio.timeout(run_seconds(self._turn_seconds, max_turns)):
                    await client.start()
                    await self._account(client)
                    session = await client.create_session(
                        session_id=str(uuid.uuid4()),
                        client_name="lineup-agent",
                        system_message={"mode": "replace", "content": system or "Answer."},
                        working_directory=str(folder),
                        tools={
                            "definitions": [
                                tool(
                                    name=d["name"],
                                    description=d["description"],
                                    parameters=wire_schema(d["input_schema"]),
                                    handler=run.tool,
                                    skip_permission=True,
                                    defer="never",
                                    # One of the agent's may bear the name of one of Copilot's.
                                    overrides_built_in_tool=True,
                                )
                                for d in definitions
                            ],
                            "available_tools": ["custom:*"],
                            "search": {"enabled": False},
                            "image_generation": {"enabled": False},
                            "programmatic_tool_calling": {"enabled": False},
                            "large_output": {"enabled": False},
                        },
                        agents={"included_builtin_agents": []},
                        hooks={"enable_host_hooks": False},
                        permissions={"on_request": run.refuse},
                        events={"on_event": run.event},
                        **self._models(),
                    )
                    await self._only_ours(session, run, names)
                    if not run.over.is_set():
                        await session.send(prompt, attachments=_blobs(pictures))
                    await self._over(client, run)
            except SubscriptionUnavailable as exc:
                if not isinstance(exc, EngineNeedsLogin) and self.available:
                    self.pause(FAILURE_PAUSE_SECONDS, str(exc))
                raise
            except TimeoutError:
                self.pause(FAILURE_PAUSE_SECONDS, "Copilot took too long")
                raise SubscriptionUnavailable("Copilot took too long") from None
            except Exception as exc:
                # Killed for what it did, every request under way fails: _ended says why.
                if not run.killed:
                    self.pause(FAILURE_PAUSE_SECONDS, f"{type(exc).__name__}: {exc}")
                    raise SubscriptionUnavailable(str(exc) or type(exc).__name__) from exc
            finally:
                await self._stop(client, run)
        self._ended(run)
        return run.log.finish()

    async def _over(self, client: Any, run: _Run) -> None:
        """Until the turn ends, or the CLI does: the SDK says nothing of a process that died,
        which would hold the turn to its deadline (no public name for it in the pinned SDK)."""
        while not run.over.is_set():
            if client._connection_lost:
                raise SubscriptionUnavailable("Copilot stopped by itself")
            with contextlib.suppress(TimeoutError):
                await asyncio.wait_for(run.over.wait(), ALIVE_SECONDS)

    async def _stop(self, client: Any, run: _Run) -> None:
        """Killed on every way out: nothing of a turn is worth waiting for once it ended."""
        with contextlib.suppress(Exception):
            if run.killing is not None:
                await run.killing
            await client.force_stop()

    async def _only_ours(self, session: Any, run: _Run, names: frozenset[str]) -> None:
        """The tools the model will be offered, checked before anything is sent to it."""
        listed = (await session.rpc.tools.get_current_metadata()).tools or []
        for entry in listed:
            if entry.name not in names or entry.mcp_server_name:
                run.acted(f"it offers the model a tool of its own, {entry.name}")
                return

    async def _account(self, client: Any) -> None:
        """The GitHub sign-in of COPILOT_HOME, and nothing else."""
        status = await client.get_auth_status()
        if not status.is_authenticated:
            # Once may be GitHub out of reach: the login is only dropped the second time.
            self._unknown += 1
            if self._unknown < 2 and (self._home / CONFIG).is_file():
                why = status.status_message or "GitHub did not confirm the sign-in"
                self.pause(FAILURE_PAUSE_SECONDS, why)
                raise SubscriptionUnavailable(why)
            self._signed_out()
            raise await self.sign_in()
        self._unknown = 0
        if status.auth_type != USER_LOGIN:
            self.break_down()
            raise SubscriptionUnavailable(
                f"Copilot is signed in with {status.auth_type}, not with the GitHub account "
                "chosen here"
            )

    def _signed_out(self) -> None:
        for name in (SIGNED_IN, CONFIG):
            (self._home / name).unlink(missing_ok=True)
        REFUSED.refused(COPILOT)

    def _ended(self, run: _Run) -> None:
        if run.violation:
            raise SubscriptionUnavailable(run.violation)
        if run.unknown:
            raise UnknownTool(run.unknown)
        if run.failure is not None:
            raise run.failure
        if run.error is None:
            REFUSED.worked(COPILOT)
            return
        error = run.error
        why = str(error.message or error.error_type)
        if error.error_type == "authentication" or error.error_code in SIGNED_OUT_CODES:
            self._signed_out()
            raise SubscriptionUnavailable(f"the GitHub Copilot sign-in no longer works: {why}")
        if (
            error.error_type in LIMITS
            or error.error_code in LIMITS
            or error.status_code in {402, 429}
            or LIMIT.search(why)
        ):
            told = error.retry_after_seconds
            self.pause(min(max(told, 60), LONGEST_PAUSE) if told else LIMIT_PAUSE_SECONDS, why)
        else:
            self.pause(FAILURE_PAUSE_SECONDS, why)
        raise SubscriptionUnavailable(why)

    # --- The sign-in ---------------------------------------------------------------------------

    async def sign_in(self) -> EngineNeedsLogin:
        """GitHub's device code; the CLI writes the login in COPILOT_HOME once the user has
        typed it."""
        async with self._login_lock:
            return await device_sign_in(PLAN, self._home, self._clock, self._device_login)

    async def _device_login(self, shown: Shown) -> None:
        with self._folder() as folder:
            process = None
            try:
                process = await asyncio.create_subprocess_exec(
                    *self._argv(),
                    "login",
                    "--device-code",
                    stdin=asyncio.subprocess.DEVNULL,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.STDOUT,
                    cwd=folder,
                    env=self._env(folder),
                )
                async with asyncio.timeout(LOGIN_SECONDS):
                    said = await self._follow(process, shown)
                    status = await process.wait()
                if status == 0 and shown.done():
                    self._keep_login()
                    REFUSED.worked(COPILOT)
                    log.info("GitHub Copilot sign-in done")
                else:
                    raise SubscriptionUnavailable(said or f"copilot login ended with {status}")
            except Exception as exc:
                if not shown.done():
                    shown.set_exception(exc)
                else:
                    log.warning("GitHub Copilot sign-in ended: %s", exc or type(exc).__name__)
            finally:
                if process is not None and process.returncode is None:
                    process.kill()
                    await process.wait()

    async def _follow(self, process: asyncio.subprocess.Process, shown: Shown) -> str:
        """The page and the code said through ``shown`` as soon as the CLI prints them; its
        last line, which says why when it stops."""
        assert process.stdout is not None
        text = last = ""
        async for raw in process.stdout:
            line = raw.decode(errors="replace").strip()
            last = line or last
            text = f"{text}\n{line}"[-4000:]
            if not shown.done():
                url, code = LOGIN_URL.search(text), LOGIN_CODE.search(text)
                if url and code:
                    shown.set_result((url[0].rstrip(".,)"), code[0]))
        return last[:300]

    def _keep_login(self) -> None:
        config = self._home / CONFIG
        if config.exists():
            config.chmod(0o600)
        mark = self._home / SIGNED_IN
        mark.touch(mode=0o600)


def _blobs(pictures: dict[str, bytes]) -> list[Any] | None:
    return [
        {
            "type": "blob",
            "data": base64.b64encode(data).decode(),
            "mimeType": PICTURES[Path(name).suffix.lower()],
            "displayName": f"picture-{name}",
        }
        for name, data in pictures.items()
    ] or None
