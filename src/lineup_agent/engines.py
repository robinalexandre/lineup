"""The plan engines of the server, one per model: Claude Code on a Claude plan
(ENGINE=subscription), Codex on a ChatGPT plan (ENGINE=chatgpt-subscription) or Copilot on a
GitHub Copilot plan (ENGINE=copilot-subscription). The last two are signed in with a device
code, one login per server: SIGN_IN_PLANS says all that tells them apart.

The chat's turns run on one model, the server's own model calls (a web search, a scan to
read) on smaller ones: each gets the user's plan first and the API only when the plan
can't take it (engine.subscription_first). None when no plan is set, or when the SDK it runs
on isn't installed (the "subscription" extra): the API takes everything. They
share one program, installed at the first start (engine_cli.py, engine_program).
"""

from __future__ import annotations

import logging
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

from lineup_agent import engine_codex, engine_copilot
from lineup_agent.config import CHATGPT_ENGINE, COPILOT_ENGINE, Settings
from lineup_agent.engine import ClaudeCodeEngine, sdk_installed
from lineup_agent.engine_cli import CLAUDE_CODE, CODEX, COPILOT, Cli, Program
from lineup_agent.engine_codex import CodexEngine
from lineup_agent.engine_copilot import CopilotEngine

log = logging.getLogger(__name__)

MISSING_SDK = (
    "ENGINE={engine} needs {sdk}, which isn't installed: "
    'pip install ".[subscription]", or with Docker EXTRAS=documents,subscription in .env '
    "and docker compose up -d --build ({doc})."
)

SignInEngine = CodexEngine | CopilotEngine
PlanEngine = ClaudeCodeEngine | SignInEngine
_ENGINES: dict[tuple[str, str, str], PlanEngine] = {}
_PROGRAMS: dict[tuple[str, str], Program] = {}


@dataclass(frozen=True)
class SignInPlan:
    # As the user reads it: "ChatGPT", "GitHub Copilot".
    name: str
    cli: Cli
    engine: type[CodexEngine] | type[CopilotEngine]
    # The login's own folder in DATA_DIR, never the user's own ~/.codex or ~/.copilot, and the
    # file there that says it is signed in.
    folder: str
    login: str
    installed: Callable[[], bool] = lambda: True

    def home(self, settings: Settings) -> Path:
        return Path(settings.data_dir) / self.folder

    def signed_in(self, settings: Settings) -> bool:
        return (self.home(settings) / self.login).is_file()

    def build(self, settings: Settings, model: str) -> SignInEngine:
        return self.engine(
            model=model, home=self.home(settings), program=program_for(settings, self.cli)
        )


SIGN_IN_PLANS = {
    CHATGPT_ENGINE: SignInPlan(engine_codex.PLAN, CODEX, CodexEngine, "codex", "auth.json"),
    COPILOT_ENGINE: SignInPlan(
        engine_copilot.PLAN,
        COPILOT,
        CopilotEngine,
        "copilot",
        engine_copilot.SIGNED_IN,
        engine_copilot.copilot_sdk_installed,
    ),
}


def config_dir(settings: Settings) -> Path:
    """Claude Code's own files (its config, its transcripts), with what the agent keeps.
    Never the CLAUDE_CONFIG_DIR of the shell that starts the agent: that one is the user's
    own Claude Code, whose settings and sessions are not the agent's."""
    return Path(settings.data_dir) / "claude"


def engines_dir(settings: Settings) -> Path:
    """Where the engines' programs are installed, on the data volume (engine_cli.py)."""
    return Path(settings.data_dir) / "engines"


def check_subscription(settings: Settings) -> None:
    """Said once at startup. With an API key the agent still works without the SDK, on
    the API alone; without a key nothing could answer, so it doesn't start."""
    if settings.subscription_enabled and not sdk_installed():
        sdk, doc = "the Claude Agent SDK", "docs/subscription.md"
    elif settings.copilot_enabled and not SIGN_IN_PLANS[COPILOT_ENGINE].installed():
        sdk, doc = "GitHub's Copilot SDK", "docs/copilot-subscription.md"
    else:
        return
    missing = MISSING_SDK.format(engine=settings.engine, sdk=sdk, doc=doc)
    if settings.llm_api_key is None:
        raise RuntimeError(missing + " Or set LLM_PROVIDER, LLM_API_KEY and ENGINE=api.")
    log.warning("%s Until then the API answers everything.", missing)


def erase_leftovers(settings: Settings) -> None:
    """At startup: the conversation a crash left in Copilot's folder, whether or not the plan
    is still used. Its other runs erase their own."""
    home = SIGN_IN_PLANS[COPILOT_ENGINE].home(settings)
    try:
        if home.is_dir():
            engine_copilot.clean_up(home)
    except OSError as exc:
        log.warning("What Copilot left in %s could not be erased: %s", home, exc)


def engine_program(settings: Settings) -> Program | None:
    """The program the configured engine runs, to install at startup; None without one."""
    if plan := SIGN_IN_PLANS.get(settings.engine):
        return program_for(settings, plan.cli) if plan.installed() else None
    if settings.subscription_enabled and sdk_installed():
        return program_for(settings, CLAUDE_CODE)
    return None


def program_for(settings: Settings, cli: Cli) -> Program:
    """One program per engine and folder, whichever model needs it: .env's or one added in
    the app (llm_models.py)."""
    root = engines_dir(settings)
    key = (cli.name, str(root))
    if key not in _PROGRAMS:
        _PROGRAMS[key] = Program(cli, root)
    return _PROGRAMS[key]


def picture_engine(settings: Settings) -> CodexEngine:
    """Codex for the pictures made on the ChatGPT plan (tools/generation.py), whatever model
    answers in the chat: the server's own ChatGPT sign-in, the one the chat uses with
    ENGINE=chatgpt-subscription, and the same engine when the chat runs on it. Its program is
    installed at the first picture when nothing else installed it."""
    plan = SIGN_IN_PLANS[CHATGPT_ENGINE]
    model = settings.llm_model if settings.chatgpt_enabled else ""
    key = (CHATGPT_ENGINE, model, str(plan.home(settings)))
    if key not in _ENGINES:
        _ENGINES[key] = plan.build(settings, model)
    engine = _ENGINES[key]
    assert isinstance(engine, CodexEngine)
    return engine


def subscription_engine(settings: Settings, model: str) -> PlanEngine | None:
    program = engine_program(settings)
    if program is None:
        return None
    if plan := SIGN_IN_PLANS.get(settings.engine):
        key = (settings.engine, model, str(plan.home(settings)))
        if key not in _ENGINES:
            _ENGINES[key] = plan.build(settings, model)
        return _ENGINES[key]
    token = settings.claude_code_oauth_token
    if token is None:
        return None
    folder = config_dir(settings)
    key = ("claude", model, str(folder))
    if key not in _ENGINES:
        _ENGINES[key] = ClaudeCodeEngine(
            model=model, token=token.get_secret_value(), config_dir=folder, program=program
        )
    return _ENGINES[key]
