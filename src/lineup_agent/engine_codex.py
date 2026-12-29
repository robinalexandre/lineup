"""The agent on the user's ChatGPT plan: a turn run by Codex, OpenAI's command-line agent,
through its app-server (ENGINE=chatgpt-subscription, only with LLM_PROVIDER=openai;
docs/chatgpt-subscription.md).

Codex is the model here and nothing more. Every tool of its own is switched off by the
configuration it is started with (shell, file edits, patches, images, web search, skills,
sub-agents, plugins, apps, MCP servers), its sandbox is read-only and every approval it
might ask for is refused; the agent's tools reach it as the app-server's "dynamic tools",
whose calls come back here and run through the registry, so every guardrail applies
exactly as on the API. If Codex ever asks to run a command or edit a file anyway, the turn
is refused and the engine stays off until the agent restarts: something offered it a tool
it must not have. The server's own runs get what Claude Code's do (engine.BuiltinGuard),
where nothing runs on the server: a web search run gets Codex's hosted web search (OpenAI
runs it, and the run sees only the query), a run that looks at a picture or a PDF gets the
pictures, or the PDF's text and scanned pages, attached to its message, as a chat turn does
with the files the user sent. A picture run (CodexEngine.picture, for generate_image) gets
Codex's own image generation and nothing else: OpenAI makes the picture on the plan, and the
run sees only the description and the reference pictures attached. It starts in an empty
folder of its own, with an environment that holds nothing of the agent's (no key, no token),
and only the ChatGPT sign-in is accepted: an API key login is refused and turns the engine
off.

The sign-in is Codex's device code: the first turn without one starts it and the user gets
the address and the code in the reply; Codex keeps the login (auth.json, refreshed by
itself) in DATA_DIR/codex, on the server only. Each turn is a fresh app-server that gets
the history in its prompt; nothing is kept between turns (an ephemeral thread).
"""

from __future__ import annotations

import asyncio
import base64
import binascii
import contextlib
import json
import logging
import os
import shutil
import tempfile
import time
from collections.abc import Awaitable, Callable, Sequence
from dataclasses import dataclass, field
from datetime import UTC, datetime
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
    PlanEngineBase,
    PlanLimit,
    Progress,
    SubscriptionUnavailable,
    ToolCall,
    ToolSource,
    files_apart,
    not_ready,
    render_prompt,
    urls_in,
    wire_schema,
)
from lineup_agent.engine_cli import InstallError, Program, codex_catalog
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
from lineup_agent.sign_ins import CHATGPT, REFUSED

log = logging.getLogger(__name__)

PLAN = "ChatGPT"
LABEL = "Codex"
# Everything Codex could do by itself, off. A key it doesn't know is only warned about.
OFF = (
    "shell_tool",
    "unified_exec",
    "shell_snapshot",
    "view_image",
    "image_generation",
    "goals",
    "multi_agent",
    "multi_agent_v2",
    "apps",
    "plugins",
    "remote_plugin",
    "hooks",
    "computer_use",
    "browser_use",
    "in_app_browser",
    "tool_suggest",
    "sleep_tool",
    "memories",
    "skill_mcp_dependency_install",
    # The auto-reviewer that may approve a request in the user's place.
    "guardian_approval",
    # Its "functions.exec": code run by a program of its own, which no item reports.
    "code_mode",
    "code_mode_only",
    "code_mode_host",
)
# That program, which Codex looks for beside itself and in its PATH. The install takes Codex
# alone out of its archive; found all the same, the engine doesn't start (_no_code_mode).
CODE_MODE_HOST = "codex-code-mode-host"
# What a model's entry in Codex's list (engine_cli.codex_catalog) would add to the agent's
# tools whatever OFF says: patching files, sub-agents, tools of its own.
MODEL_TOOLS = {
    "apply_patch_tool_type": None,
    "multi_agent_version": None,
    "experimental_supported_tools": [],
}
# The approval policy that sends every command to the client, given per thread (the config
# key refuses this value): with Codex 0.174.0, "untrusted" asked even for ls, pwd, cat and
# echo (each declined here), where "on-request", "never" and the granular policy ran ls
# without asking. Checked again on each bump.
APPROVAL_POLICY = "untrusted"
CONFIG = (
    *(f"features.{name}=false" for name in OFF),
    # No MCP server at all, whatever a config file would add.
    "mcp_servers={}",
    'approvals_reviewer="user"',
    'web_search="disabled"',
    "skills.include_instructions=false",
    "tools.experimental_request_user_input.enabled=false",
    "tools.update_plan.enabled=false",
    "project_doc_max_bytes=0",
    'history.persistence="none"',
    "analytics.enabled=false",
    "check_for_update_on_startup=false",
    'forced_login_method="chatgpt"',
    'cli_auth_credentials_store="file"',
    'shell_environment_policy.inherit="none"',
    'sandbox_mode="read-only"',
)
# What Codex may ask its client; anything else is refused.
TOOL_CALL = "item/tool/call"
APPROVALS = {
    "item/commandExecution/requestApproval",
    "item/fileChange/requestApproval",
    "item/permissions/requestApproval",
    "execCommandApproval",
    "applyPatchApproval",
}
# The only items a turn may hold: the user's message, Codex's words and reasoning, the
# agent's own tools, and the history squeezed when it grows long. Any other one (a command,
# a file change, an MCP or web call, a sub-agent, a kind added in a later Codex) stops the
# turn as soon as it starts and turns the engine off.
ALLOWED_ITEMS = {"userMessage", "agentMessage", "reasoning", "dynamicToolCall", "contextCompaction"}
# Claude Code's own tools a server run may ask for (engine.ClaudeCodeEngine's builtin), and
# what stands for them here, running nothing on the server: WebSearch is Codex's hosted web
# search (OpenAI runs it; only in a run without the agent's tools, which sees only the
# query, as Claude's does; held by a WebGuard); Read of a picture or a PDF is its content
# attached to the message (engine_plan.attached). Anything else (WebFetch) goes to the API.
WEB_SEARCH = "WebSearch"
WEB_SEARCH_ITEM = "webSearch"
LIVE_SEARCH = 'web_search="live"'
# What a webSearch item may do: search, or open (and look inside) a page whose address the
# run already holds, as engine.BuiltinGuard lets Claude Code's WebFetch.
SEARCH_ACTIONS = {"search"}
PAGE_ACTIONS = {"openPage", "open_page", "findInPage", "find_in_page"}
MAX_PAGES = 20
# Told so, Codex answers from its results; left alone it often opens one, which WebGuard
# stops, and the search is lost (Codex 0.180.0).
SEARCH_ONLY = (
    "Use searches only, and answer from what their results say. Never open a page nor look "
    "for words inside one, unless the question itself gives its address: the run would be "
    "stopped."
)
# Codex's own image generation (its image_gen tool: gpt-image on the plan, which only the
# ChatGPT sign-in gets, never an API key, and no Free plan), on in a picture run only: a run
# without the agent's tools that sees the description and the reference pictures, as the web
# search run sees only the query. Held by an ImageGuard.
IMAGE_OFF = "features.image_generation=false"
IMAGE_ON = "features.image_generation=true"
IMAGE_ITEM = "imageGeneration"
# Where Codex keeps a copy of each picture it makes, in its home.
IMAGE_COPIES = "generated_images"
# One picture is asked for; a second try after a refusal is let through, no more.
MAX_IMAGE_TRIES = 2
IMAGE_SIGNATURES = (
    (b"\x89PNG\r\n\x1a\n", "image/png"),
    (b"\xff\xd8\xff", "image/jpeg"),
    (b"GIF87a", "image/gif"),
    (b"GIF89a", "image/gif"),
)
IMAGE_SYSTEM = (
    "You make one picture with your image generation tool, and do nothing else. Call it once, "
    "with the description you are given as its prompt, word for word. Pictures attached to "
    "the message are the references to edit or to follow: include every one of them with "
    "num_last_images_to_include, never by a path. You have no other tool: never run a "
    "command, read a file or search. When the picture is made, answer with the single word "
    "done. If it cannot be made, say why in one short sentence."
)
NO_IMAGE_PLAN = "free"
RPC_LIMIT = 64 * 1024 * 1024


class Violation(SubscriptionUnavailable):
    """Codex did what it must never do here: the engine is off until the agent restarts."""


@dataclass
class WebGuard:
    """What Codex's hosted search may do in a web search run, whatever the pages say: run
    searches, and open a page (or look inside one) only at an address the run already
    holds, at most max_pages of them. Codex reports an action as it runs at OpenAI, not
    before: a refusal stops the turn there, so nothing that page said goes further. The
    results' own addresses are not in the item, so only the prompt's are known."""

    known: set[str]
    max_pages: int = MAX_PAGES
    opened: set[str] = field(default_factory=set)

    def check(self, item: dict[str, Any], *, over: bool = True) -> None:
        """over: the item is complete. One being set up says nothing yet of its action, or
        "other"."""
        action = item.get("action")
        if action is None:
            return
        kind = action.get("type") if isinstance(action, dict) else None
        if kind == "other" and not over:
            return
        if kind in SEARCH_ACTIONS:
            return
        if kind not in PAGE_ACTIONS:
            raise Violation(f"Codex's web search did something else ({kind})")
        url = str(action.get("url") or "").rstrip("/")
        if url not in {k.rstrip("/") for k in self.known}:
            raise SubscriptionUnavailable("Codex's web search opened an address not in the run")
        key = f"{item.get('id')}:{kind}:{url}"
        if key not in self.opened:
            self.opened.add(key)
            if len(self.opened) > self.max_pages:
                raise SubscriptionUnavailable("Codex's web search opened too many pages")


@dataclass
class ImageGuard:
    """What Codex's image generation may do in a picture run: make the picture from the
    description and the pictures the code attached, in at most max_tries tries. A picture
    made from a file Codex picked by itself turns the engine off. The picture is taken from
    the item, or from the copy Codex keeps in its home, and that copy is erased."""

    home: Path
    given: set[str] = field(default_factory=set)
    max_tries: int = MAX_IMAGE_TRIES
    tries: set[str] = field(default_factory=set)
    picture: tuple[bytes, str] | None = None

    def check(self, item: dict[str, Any], *, over: bool = True) -> None:
        """over: the item is complete, with its picture or its failure."""
        self.tries.add(str(item.get("id")))
        if len(self.tries) > self.max_tries:
            raise SubscriptionUnavailable("Codex tried to make too many pictures")
        if not over:
            return
        for read in item.get("inputImages") or []:
            path = str(read.get("path") or "") if isinstance(read, dict) else ""
            if path not in self.given:
                raise Violation("Codex's image generation read a file of its own")
        try:
            if item.get("status") == "failed":
                failure = item.get("failure")
                if isinstance(failure, dict) and failure.get("type") == "usageLimitExceeded":
                    raise self._limit(failure)
                return
            data = self._data(item)
        finally:
            self._erase(item)
        if not data:
            return
        mimetype = next(
            (kind for start, kind in IMAGE_SIGNATURES if data.startswith(start)),
            "image/webp" if data[:4] == b"RIFF" and data[8:12] == b"WEBP" else "",
        )
        if not mimetype:
            raise SubscriptionUnavailable("Codex's picture is not one that can be read")
        self.picture = (data, mimetype)

    @staticmethod
    def _limit(failure: dict[str, Any]) -> PlanLimit:
        resets = failure.get("resetsAt")
        ends = None
        if isinstance(resets, int | float) and not isinstance(resets, bool) and resets > 0:
            with contextlib.suppress(OverflowError, OSError, ValueError):
                ends = datetime.fromtimestamp(resets, UTC)
        return PlanLimit("the plan's image generation reached its usage limit", ends)

    def _copy(self, item: dict[str, Any]) -> Path | None:
        """Codex's copy of the picture, when it is where Codex keeps them and nowhere else."""
        saved = item.get("savedPath")
        if not isinstance(saved, str) or not saved:
            return None
        path, copies = Path(saved).resolve(), (self.home / IMAGE_COPIES).resolve()
        return path if copies in path.parents and path.parent != copies else None

    def _data(self, item: dict[str, Any]) -> bytes:
        result = item.get("result")
        if isinstance(result, str) and result.strip():
            try:
                return base64.b64decode(result.strip(), validate=True)
            except (binascii.Error, ValueError):
                raise SubscriptionUnavailable(
                    "Codex's picture is not one that can be read"
                ) from None
        copy = self._copy(item)
        try:
            return copy.read_bytes() if copy is not None and copy.is_file() else b""
        except OSError:
            return b""

    def _erase(self, item: dict[str, Any]) -> None:
        if (copy := self._copy(item)) is not None:
            shutil.rmtree(copy.parent, ignore_errors=True)


class Codex:
    """One app-server over stdio: JSON-RPC requests in order, the server's own requests
    and notifications handed to ``on_message`` while a response is awaited."""

    def __init__(self, process: asyncio.subprocess.Process, deadline: float) -> None:
        self._process = process
        self._deadline = deadline
        self._ids = 0
        # Killed at once when it ends, unless the turn ended well with nothing out of place
        # (then it is given its end of input): fails closed on every other way out.
        self.stop_now = True

    async def send(self, message: dict[str, Any]) -> None:
        assert self._process.stdin is not None
        self._process.stdin.write((json.dumps({"jsonrpc": "2.0", **message}) + "\n").encode())
        await self._process.stdin.drain()

    async def read(self) -> dict[str, Any]:
        assert self._process.stdout is not None
        left = self._deadline - time.monotonic()
        if left <= 0:
            raise SubscriptionUnavailable("Codex took too long")
        try:
            line = await asyncio.wait_for(self._process.stdout.readline(), left)
        except TimeoutError:
            raise SubscriptionUnavailable("Codex took too long") from None
        if not line:
            raise SubscriptionUnavailable("Codex stopped")
        message = json.loads(line)
        if not isinstance(message, dict):
            raise SubscriptionUnavailable("Codex sent something else than a message")
        return message

    async def request(self, method: str, params: dict[str, Any]) -> int:
        self._ids += 1
        await self.send({"id": self._ids, "method": method, "params": params})
        return self._ids

    async def call(
        self,
        method: str,
        params: dict[str, Any],
        on_message: Callable[[dict[str, Any]], Awaitable[None]] | None = None,
    ) -> dict[str, Any]:
        rid = await self.request(method, params)
        while True:
            message = await self.read()
            if message.get("id") == rid and "method" not in message:
                if "error" in message:
                    error = message["error"] or {}
                    raise SubscriptionUnavailable(f"{method}: {error.get('message') or error}")
                result = message.get("result")
                return result if isinstance(result, dict) else {}
            if on_message is not None:
                await on_message(message)
            elif "id" in message and "method" in message:
                await self.refuse(message)

    async def refuse(self, message: dict[str, Any]) -> None:
        await self.send(
            {"id": message["id"], "error": {"code": -32601, "message": "not allowed here"}}
        )

    async def notify(self, method: str, params: dict[str, Any] | None = None) -> None:
        await self.send({"method": method, **({"params": params} if params else {})})


def _output(content: Any) -> list[dict[str, str]]:
    """A tool's result as the app-server's content items: text, and pictures as data URLs."""
    if isinstance(content, str):
        return [{"type": "inputText", "text": content}]
    items = []
    for block in content:
        if isinstance(block, dict) and block.get("type") == "text":
            items.append({"type": "inputText", "text": block["text"]})
        elif (
            isinstance(block, dict)
            and block.get("type") == "image"
            and block.get("source", {}).get("type") == "base64"
        ):
            source = block["source"]
            url = f"data:{source['media_type']};base64,{source['data']}"
            items.append({"type": "inputImage", "imageUrl": url})
        else:
            items.append({"type": "inputText", "text": FILE_NOTE})
    return items or [{"type": "inputText", "text": ""}]


class CodexEngine(PlanEngineBase):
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
        # Empty: Codex's own default model for the plan.
        self._model = model
        # CODEX_HOME: Codex's login (auth.json) and its own files, on the data volume.
        # Absolute: Codex starts in a run's own folder, where a relative DATA_DIR ("data")
        # points nowhere, and it stops at once when its home does not exist.
        self._home = home.absolute()
        self._program = program
        # The app-server's command line, given by the tests; the installed Codex otherwise.
        self._command = command
        self._listing = asyncio.Lock()
        self._clock = clock
        self._turn_seconds = turn_seconds
        self._paused_until = 0.0
        self._broken = False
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

    @property
    def signed_in(self) -> bool:
        return (self._home / "auth.json").is_file()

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
        and PDFs is their content attached; anything else goes to the API. So are the files of
        the new message. Codex's web search is never given beside the agent's tools: its pages
        are only seen once opened, so a turn that holds the conversation and the tools must
        not open any."""
        if WEB_SEARCH in builtin:
            raise SubscriptionUnavailable("Codex searches the web only in a run of its own")
        messages, sent = files_apart(messages)
        files = {**(files or {}), **sent}
        self._check(builtin, files)
        prompt, pictures = await attached(render_prompt(messages, prefix=""), files)
        return await self._run(
            system, prompt, tools.definitions(), call, max_turns, progress, files=pictures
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
        web = self._check(builtin, files)
        if web:
            system = f"{system}\n\n{SEARCH_ONLY}".strip()
        prompt, pictures = await attached(text, files or {})
        turn = await self._run(system, prompt, [], None, max_turns, None, web=web, files=pictures)
        if not turn.text:
            raise SubscriptionUnavailable("no answer")
        return turn.text

    async def picture(
        self, description: str, references: Sequence[tuple[str, bytes]] = ()
    ) -> tuple[bytes, str]:
        """A picture made by Codex's own image generation, on the plan: its bytes and its
        type. The run sees the description and the reference pictures (name, bytes) and
        nothing else, and has no tool but the image generation."""
        if limit := self.limit:
            raise limit
        self._check((), None)
        files = {
            f"{n}{Path(name).suffix.lower()}": data
            for n, (name, data) in enumerate(references, 1)
            if Path(name).suffix.lower() in PICTURES
        }
        if len(files) != len(references):
            raise SubscriptionUnavailable("Codex takes only pictures as references")
        guard = ImageGuard(self._home)
        turn = await self._run(
            IMAGE_SYSTEM, description, [], None, 1, None, files=files, image=guard
        )
        if guard.picture is None:
            raise SubscriptionUnavailable(f"Codex made no picture: {turn.text[:300]}")
        return guard.picture

    def _check(self, builtin: Sequence[str], files: dict[str, bytes] | None) -> bool:
        """Whether the run searches the web; refused when it needs what Codex can't do here
        without running something."""
        if why := self.not_ready():
            raise why
        if not self.available:
            raise SubscriptionUnavailable("the engine is paused")
        if other := set(builtin) - {WEB_SEARCH, READ}:
            raise SubscriptionUnavailable(f"Codex has nothing here for {sorted(other)}")
        check_files(LABEL, builtin, files)
        return WEB_SEARCH in builtin

    def _catalog(self) -> str:
        """The setting with the list of models (blocking), of a plan signed in."""
        command = self._argv()[: -2 * len(CONFIG)]
        if command[-1] == "app-server":
            command.pop()
        try:
            return codex_catalog(command, self._env(), self._home, **MODEL_TOOLS)
        except InstallError as exc:
            raise SubscriptionUnavailable(str(exc)) from exc

    def _argv(self, web: bool = False, catalog: str = "", image: bool = False) -> list[str]:
        settings = [
            LIVE_SEARCH if web and item.startswith("web_search=") else item for item in CONFIG
        ]
        if image:
            settings[settings.index(IMAGE_OFF)] = IMAGE_ON
        if catalog:
            settings.append(catalog)
        flags = [arg for item in settings for arg in ("-c", item)]
        if self._command is not None:
            return [*self._command(), *flags]
        assert self._program is not None and self._program.path is not None
        return [str(self._program.path), "app-server", *flags]

    def _env(self) -> dict[str, str]:
        """Nothing of the agent's environment: no key, no token, no proxy secret."""
        return {
            "PATH": "/usr/local/bin:/usr/bin:/bin",
            "HOME": str(self._home),
            "CODEX_HOME": str(self._home),
            "LANG": "C.UTF-8",
            "RUST_LOG": "error",
        }

    def _no_code_mode(self) -> None:
        program = Path(self._argv()[0])
        folders = {program.parent, program.resolve().parent, self._home, self._home / "bin"}
        folders |= {Path(p) for p in self._env()["PATH"].split(":")}
        for folder in sorted(folders):
            if (folder / CODE_MODE_HOST).exists():
                why = (
                    f"{folder / CODE_MODE_HOST} lets Codex run code this server can't see: "
                    "remove it for the ChatGPT plan to answer"
                )
                log.error("ChatGPT plan engine not started: %s", why)
                raise SubscriptionUnavailable(why)

    @contextlib.asynccontextmanager
    async def _codex(
        self,
        folder: Path,
        seconds: float,
        *,
        web: bool = False,
        catalog: str = "",
        image: bool = False,
    ):
        self._home.mkdir(parents=True, exist_ok=True, mode=0o700)
        await asyncio.to_thread(self._no_code_mode)
        process = await asyncio.create_subprocess_exec(
            *self._argv(web, catalog, image),
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
            cwd=folder,
            env=self._env(),
            limit=RPC_LIMIT,
        )
        codex = Codex(process, time.monotonic() + seconds)
        try:
            await codex.call(
                "initialize",
                {
                    "clientInfo": {"name": "lineup-agent", "version": "1"},
                    "capabilities": {"experimentalApi": True},
                },
            )
            await codex.notify("initialized")
            yield codex
        finally:
            if process.returncode is None and codex.stop_now:
                # A violation, an error, a turn that didn't end: killed at once.
                process.kill()
                await process.wait()
            elif process.returncode is None and process.stdin:
                # A turn that ended well: its end of input, and it exits by itself.
                process.stdin.close()
                with contextlib.suppress(TimeoutError):
                    await asyncio.wait_for(process.wait(), 2)
            if process.returncode is None:
                process.kill()
                await process.wait()

    async def _run(
        self,
        system: str,
        prompt: str,
        definitions: list[dict[str, Any]],
        call: ToolCall | None,
        max_turns: int,
        progress: Progress | None,
        *,
        web: bool = False,
        files: dict[str, bytes] | None = None,
        image: ImageGuard | None = None,
    ) -> EngineTurn:
        if not self.signed_in:
            raise await self.sign_in()
        runs = self._home / "runs"
        runs.mkdir(parents=True, exist_ok=True)
        folder = Path(tempfile.mkdtemp(prefix="run-", dir=runs))
        state = TurnLog(progress)
        guard = WebGuard(set(urls_in(prompt)), MAX_PAGES) if web else None
        given: list[dict[str, Any]] = [{"type": "text", "text": prompt}]
        try:
            for name, data in (files or {}).items():
                # Named by the code, in the run's folder: attached to the message by the
                # app-server, never opened by a tool of Codex's.
                picture = folder / f"picture-{len(given)}{Path(name).suffix.lower()}"
                picture.write_bytes(data)
                given.append({"type": "localImage", "path": str(picture)})
                if image is not None:
                    image.given.add(str(picture))
            seconds = run_seconds(self._turn_seconds, max_turns)
            async with self._listing:
                await asyncio.to_thread(self._no_code_mode)
                catalog = await asyncio.to_thread(self._catalog)
            made = image is not None
            async with self._codex(folder, seconds, web=web, catalog=catalog, image=made) as codex:
                account = await self._account(codex)
                if made and str(account.get("planType") or "").lower() == NO_IMAGE_PLAN:
                    raise SubscriptionUnavailable(
                        "a Free ChatGPT plan has no image generation in Codex"
                    )
                started = await codex.call(
                    "thread/start",
                    {
                        **({"model": self._model} if self._model else {}),
                        "cwd": str(folder),
                        "approvalPolicy": APPROVAL_POLICY,
                        # Every request to the client, never to Codex's own auto-reviewer.
                        "approvalsReviewer": "user",
                        "sandbox": "read-only",
                        "baseInstructions": system,
                        "ephemeral": True,
                        "dynamicTools": [
                            {
                                "type": "function",
                                "name": d["name"],
                                "description": d["description"],
                                "inputSchema": wire_schema(d["input_schema"]),
                            }
                            for d in definitions
                        ],
                    },
                )
                thread = str((started.get("thread") or {}).get("id") or "")
                done = asyncio.Event()
                outcome: dict[str, Any] = {}

                async def on_message(message: dict[str, Any]) -> None:
                    await self._take(
                        codex, message, state, call, max_turns, thread, outcome, guard, image
                    )
                    # The picture is all a picture run is for: it ends there.
                    if "turn" in outcome or (image is not None and image.picture is not None):
                        done.set()

                await codex.call("turn/start", {"threadId": thread, "input": given}, on_message)
                while not done.is_set():
                    message = await codex.read()
                    await on_message(message)
                # Reached only when the turn ended and nothing was out of place.
                codex.stop_now = "turn" not in outcome
        except SubscriptionUnavailable:
            raise
        except (OSError, ValueError) as exc:
            self.pause(FAILURE_PAUSE_SECONDS, f"{type(exc).__name__}: {exc}")
            raise SubscriptionUnavailable(str(exc)) from exc
        finally:
            shutil.rmtree(folder, ignore_errors=True)
        if "turn" in outcome:
            await self._ended(outcome["turn"])
        return state.finish()

    async def _account(self, codex: Codex) -> dict[str, Any]:
        """The ChatGPT sign-in, and nothing else: an API key would bill another account."""
        read = await codex.call("account/read", {"refreshToken": False})
        account = read.get("account")
        if not isinstance(account, dict):
            (self._home / "auth.json").unlink(missing_ok=True)
            REFUSED.refused(CHATGPT)
            raise await self.sign_in()
        if account.get("type") != "chatgpt":
            self._broken = True
            raise SubscriptionUnavailable(
                f"Codex is signed in with {account.get('type')}, not a ChatGPT plan"
            )
        return account

    async def _take(
        self,
        codex: Codex,
        message: dict[str, Any],
        state: TurnLog,
        call: ToolCall | None,
        max_turns: int,
        thread: str,
        outcome: dict[str, Any],
        web: WebGuard | None = None,
        image: ImageGuard | None = None,
    ) -> None:
        allowed = ALLOWED_ITEMS | ({WEB_SEARCH_ITEM} if web is not None else set())
        method = str(message.get("method") or "")
        params = message.get("params") if isinstance(message.get("params"), dict) else {}
        if "id" in message and method:
            if method == TOOL_CALL and call is not None:
                await self._tool(codex, message, params, state, call, max_turns, thread)
                return
            if method in APPROVALS:
                # Declined, never run: then Codex is killed at once and the engine is off.
                codex.stop_now = True
                await codex.send({"id": message["id"], "result": {"decision": "decline"}})
                self._broken = True
                log.error("Codex asked to act by itself (%s): declined, engine off", method)
                raise SubscriptionUnavailable(
                    f"Codex asked to act by itself ({method}): declined, and the engine is "
                    "off until the agent restarts"
                )
            await codex.refuse(message)
            return
        if method in {"item/started", "item/updated", "item/completed"}:
            item = params.get("item") or {}
            kind = item.get("type")
            if kind == WEB_SEARCH_ITEM and web is not None:
                try:
                    web.check(item, over=method == "item/completed")
                except SubscriptionUnavailable as exc:
                    codex.stop_now = True
                    if isinstance(exc, Violation):
                        self._broken = True
                    log.error("Codex's web search stopped: %s", exc)
                    raise
                return
            if kind == IMAGE_ITEM and image is not None:
                if method == "item/updated":
                    return
                try:
                    image.check(item, over=method == "item/completed")
                except SubscriptionUnavailable as exc:
                    codex.stop_now = True
                    if isinstance(exc, Violation):
                        self._broken = True
                    log.error("Codex's image generation stopped: %s", exc)
                    raise
                return
            if method == "item/updated":
                return
            if kind not in allowed:
                codex.stop_now = True
                self._broken = True
                log.error("Codex started a %s item: turn stopped, engine off", kind)
                raise SubscriptionUnavailable(
                    f"Codex acted by itself ({kind}): stopped, and the engine is off until "
                    "the agent restarts"
                )
            if method == "item/completed" and kind == "agentMessage":
                state.text(str(item.get("text") or ""))
        elif method == "turn/completed":
            outcome["turn"] = params.get("turn") or {}
        elif method == "error":
            outcome["error"] = (params.get("error") or {}).get("message") or ""

    async def _tool(
        self,
        codex: Codex,
        message: dict[str, Any],
        params: dict[str, Any],
        state: TurnLog,
        call: ToolCall,
        max_turns: int,
        thread: str,
    ) -> None:
        name = str(params.get("tool") or "")
        call_id = str(params.get("callId") or "")
        args = params.get("arguments")
        args = args if isinstance(args, dict) else {}
        state.calls += 1
        if state.calls > max_turns:
            state.turn.out_of_rounds = True
            await codex.send(
                {
                    "id": message["id"],
                    "result": {
                        "success": False,
                        "contentItems": [{"type": "inputText", "text": OUT_OF_ROUNDS}],
                    },
                }
            )
            if state.calls > max_turns + 2 and params.get("turnId"):
                # Its answer is read with the rest, and ignored.
                await codex.request(
                    "turn/interrupt", {"threadId": thread, "turnId": params["turnId"]}
                )
            return
        await state.called(call_id, name, args)
        content, is_error = await call(name, args)
        state.result(call_id, content, is_error)
        items = _output(await without_pdfs(content))
        await codex.send(
            {"id": message["id"], "result": {"success": not is_error, "contentItems": items}}
        )

    async def _ended(self, turn: dict[str, Any]) -> None:
        if turn.get("status") in {"completed", "interrupted"}:
            return
        error = turn.get("error") or {}
        why = str(error.get("message") or turn.get("status") or "error")
        info = error.get("codexErrorInfo")
        if info == "unauthorized":
            (self._home / "auth.json").unlink(missing_ok=True)
            REFUSED.refused(CHATGPT)
            log.warning("The ChatGPT sign-in no longer works: %s", why)
            raise await self.sign_in()
        if info in {"usageLimitExceeded", "rateLimitExceeded"} or LIMIT.search(why):
            raise self.limited(LIMIT_PAUSE_SECONDS, why)
        self.pause(FAILURE_PAUSE_SECONDS, why)
        raise SubscriptionUnavailable(why)

    async def sign_in(self) -> EngineNeedsLogin:
        """The device code sign-in; Codex writes the login in CODEX_HOME when the user has
        typed the code."""
        return await device_sign_in(PLAN, self._home, self._clock, self._device_login)

    async def _device_login(self, shown: Shown) -> None:
        folder = self._home / "runs" / "login"
        folder.mkdir(parents=True, exist_ok=True)
        try:
            async with self._codex(folder, LOGIN_SECONDS) as codex:
                started = await codex.call("account/login/start", {"type": "chatgptDeviceCode"})
                url = str(started.get("verificationUrl") or "")
                code = str(started.get("userCode") or "")
                if not url.startswith("https://") or not code:
                    raise SubscriptionUnavailable("Codex gave no sign-in code")
                shown.set_result((url, code))
                while True:
                    message = await codex.read()
                    if "id" in message and "method" in message:
                        await codex.refuse(message)
                    elif message.get("method") == "account/login/completed":
                        params = message.get("params") or {}
                        if params.get("success"):
                            auth = self._home / "auth.json"
                            if auth.exists():
                                os.chmod(auth, 0o600)
                            REFUSED.worked(CHATGPT)
                            log.info("ChatGPT sign-in done")
                        else:
                            log.warning("ChatGPT sign-in failed: %s", params.get("error"))
                        return
        except Exception as exc:
            if not shown.done():
                shown.set_exception(exc)
            else:
                log.warning("ChatGPT sign-in ended: %s", exc)
