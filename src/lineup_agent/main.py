"""HTTP API: what the Siri Shortcut, Home Assistant or any other client talks to."""

from __future__ import annotations

import asyncio
import base64
import binascii
import functools
import hashlib
import html
import logging
import re
import secrets
import time
from collections.abc import AsyncIterator, Awaitable, Callable, Coroutine
from contextlib import asynccontextmanager
from dataclasses import dataclass
from datetime import UTC, date, datetime
from functools import lru_cache
from pathlib import Path
from typing import Any, Literal
from urllib.parse import parse_qs
from zoneinfo import ZoneInfo

import httpx
from fastapi import Depends, FastAPI, HTTPException, Request, Response, status
from fastapi.openapi.docs import get_redoc_html, get_swagger_ui_html
from fastapi.responses import JSONResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, Field, SecretStr, ValidationError, field_validator

from lineup_agent import (
    __version__,
    curation,
    dev_providers,
    hub_features,
    hub_repos,
    kb_store,
    leave_out,
)
from lineup_agent.accounts import (
    GOOGLE_CALLBACK_PATH,
    WEB_RETURN_PATH,
    AccountsRuntime,
    open_accounts,
)
from lineup_agent.activities import CATALOG
from lineup_agent.activity_alerts import (
    ActivityAlerts,
    Conditions,
    build_activity_alert_tools,
)
from lineup_agent.agent import REPEATING_TAG, TASK_TAG, Agent, Brain
from lineup_agent.animal_translation import AnimalSoundStore
from lineup_agent.apple_health import DB_FILE as HEALTH_DB
from lineup_agent.apple_health import AppleHealthWorkouts, HealthStore
from lineup_agent.automations import FILE as AUTOMATIONS_FILE
from lineup_agent.automations import AutomationRunner, AutomationStore, Jobs
from lineup_agent.autonomy import Autonomy
from lineup_agent.banking import APP_RETURN_URL as BANKING_APP_RETURN_URL
from lineup_agent.banking import CALLBACK_PATH as BANKING_CALLBACK_PATH
from lineup_agent.banking import WEB_RETURN_PATH as BANKING_RETURN_PATH
from lineup_agent.banking import Banking, BankStore
from lineup_agent.banking import build_provider as banking_provider
from lineup_agent.browser_door import BrowserDoor
from lineup_agent.browser_door import hub_router as hub_browser_door_router
from lineup_agent.browser_door import router as browser_door_router
from lineup_agent.browser_exits import TRIES_FILE as EXIT_TRIES_FILE
from lineup_agent.browser_exits import ExitFallback, Exits, ExitsStore, HomeControl
from lineup_agent.browser_exits import seed as seed_exits
from lineup_agent.chat import DONE, FAILED, ChatChannel, same_message, split_expression
from lineup_agent.chat_notes import STATE_FILE as CHAT_NOTES_FILE
from lineup_agent.chat_notes import ChatNotes
from lineup_agent.chat_session import (
    PLAN_TAG,
    ChatReports,
    ChatSession,
    too_long_for_option,
)
from lineup_agent.claude_login import (
    ClaudeLogin,
    LoginWatch,
    SignInLinks,
    build_claude_login_tools,
)
from lineup_agent.coder_approvals import Approvals, build_coder_permission_tools
from lineup_agent.coder_pairing import CoderPairing, hub_address
from lineup_agent.coder_sessions import (
    CoderSessions,
    SessionWatcher,
    build_coder_session_tools,
)
from lineup_agent.config import MailAccount, Place, Settings, get_settings, home_on
from lineup_agent.config_crypt import ConfigCrypt, CryptError, patterns_from_attributes
from lineup_agent.config_crypt import available as crypt_available
from lineup_agent.connector_sign_in import WEB_CALLBACK
from lineup_agent.conversations import (
    Attachment,
    Conversation,
    ConversationStore,
    FileStore,
    Proposal,
)
from lineup_agent.deliver import Delivery, NtfyReports, Outbox, ReportChannel
from lineup_agent.departure import CAR_NOTE, Departure, Report, Whereabouts
from lineup_agent.departure import NOTE as DEPARTURE_NOTE
from lineup_agent.departure import record as record_departure
from lineup_agent.dev_provider_sync import open_provider_sync
from lineup_agent.device_wake import HandoffWakes, Wakers, WakingClient, build_wakers
from lineup_agent.dreams import Complete, DreamBook, Dreamer
from lineup_agent.drive_content import (
    build_drive_content_tools,
    build_drive_contents,
    model_ocr,
)
from lineup_agent.drive_login import build_drive_login_tools, build_drive_logins
from lineup_agent.engine import NoApi, SubscriptionFirst
from lineup_agent.engine_cli import CLAUDE_CODE
from lineup_agent.engines import (
    check_subscription,
    engine_program,
    erase_leftovers,
    picture_engine,
    program_for,
    subscription_engine,
)
from lineup_agent.feature_settings import (
    client_for,
    transport_for,
    with_app_settings,
)
from lineup_agent.followups import FollowUps, build_follow_up_tools, follow_up_request
from lineup_agent.foresight import Foresight, ForesightBook, Profile
from lineup_agent.goals import GoalSources, GoalStore
from lineup_agent.guides import GuideStore
from lineup_agent.ha_client import HomeAssistantClient
from lineup_agent.health_profile import HealthProfileStore
from lineup_agent.home_devices import (
    build_home_device_tools,
    has_extra,
    has_home_devices,
    home_network_client,
    unlock_codes,
)
from lineup_agent.hub import AGENT as HUB_AGENT
from lineup_agent.hub import ROUTE as HUB_ROUTE
from lineup_agent.hub import install as install_hub
from lineup_agent.hub import open_hub
from lineup_agent.hub_accounts import router as hub_accounts_router
from lineup_agent.hub_agent_accounts import AccountRequests
from lineup_agent.hub_agent_accounts import router as hub_agent_accounts_router
from lineup_agent.hub_agent_clis import CliRequests
from lineup_agent.hub_agent_clis import router as hub_agent_clis_router
from lineup_agent.hub_agent_mcp import McpRequests
from lineup_agent.hub_agent_mcp import router as hub_agent_mcp_router
from lineup_agent.hub_animal_translation import router as hub_animal_translation_router
from lineup_agent.hub_apns import build_apns
from lineup_agent.hub_assistant import open_assistant
from lineup_agent.hub_assistant import router as hub_assistant_router
from lineup_agent.hub_automations import router as hub_automations_router
from lineup_agent.hub_autonomy import router as hub_autonomy_router
from lineup_agent.hub_banking import router as hub_banking_router
from lineup_agent.hub_browser_exits import router as hub_browser_exits_router
from lineup_agent.hub_cache import HubCache
from lineup_agent.hub_cache import router as hub_cache_router
from lineup_agent.hub_channels import channel_rows, watch_whatsapp
from lineup_agent.hub_chat import LINEUP, SETTLED, AppChat, open_chat
from lineup_agent.hub_chat import router as hub_chat_router
from lineup_agent.hub_composer_aids import router as hub_composer_aids_router
from lineup_agent.hub_computer_setup import router as hub_computer_setup_router
from lineup_agent.hub_computers import router as hub_computers_router
from lineup_agent.hub_connector_sign_in import router as hub_connector_sign_in_router
from lineup_agent.hub_deployments import open_deployments
from lineup_agent.hub_deployments import router as hub_deployments_router
from lineup_agent.hub_dev import open_dev
from lineup_agent.hub_dev import router as hub_dev_router
from lineup_agent.hub_dev_servers import DevServers
from lineup_agent.hub_dev_servers import router as hub_dev_servers_router
from lineup_agent.hub_dreams import router as hub_dreams_router
from lineup_agent.hub_feature_settings import router as hub_feature_settings_router
from lineup_agent.hub_features import (
    open_features,
    opt_in_goals,
    opt_in_meals,
    switches,
    with_choices,
)
from lineup_agent.hub_features import router as hub_features_router
from lineup_agent.hub_followups import router as hub_followups_router
from lineup_agent.hub_github import open_github
from lineup_agent.hub_github import router as hub_github_router
from lineup_agent.hub_github_projects import router as hub_github_projects_router
from lineup_agent.hub_github_sync import open_github_sync
from lineup_agent.hub_goals import router as hub_goals_router
from lineup_agent.hub_guides import router as hub_guides_router
from lineup_agent.hub_handoff_sessions import router as hub_handoff_sessions_router
from lineup_agent.hub_handoff_sessions import serve as serve_handoff_sessions
from lineup_agent.hub_handoff_trust import router as hub_handoff_trust_router
from lineup_agent.hub_health import router as hub_health_router
from lineup_agent.hub_health_profile import router as hub_health_profile_router
from lineup_agent.hub_identity import name_expressions, open_faces
from lineup_agent.hub_identity import router as hub_identity_router
from lineup_agent.hub_kb import open_kb
from lineup_agent.hub_kb import router as hub_kb_router
from lineup_agent.hub_locate import PhoneLocator
from lineup_agent.hub_location import HubLocation, home_name, open_location, zones_of
from lineup_agent.hub_location import router as hub_location_router
from lineup_agent.hub_lost_phone import LostPhoneWatch
from lineup_agent.hub_mail import router as hub_mail_router
from lineup_agent.hub_mail_automations import router as hub_mail_automations_router
from lineup_agent.hub_mail_send import router as hub_mail_send_router
from lineup_agent.hub_mcp import request_rows, serve_mcp
from lineup_agent.hub_mcp import router as hub_mcp_router
from lineup_agent.hub_mcp_sign_in import router as hub_mcp_sign_in_router
from lineup_agent.hub_mcp_sign_in import well_known as mcp_well_known_router
from lineup_agent.hub_meals import router as hub_meals_router
from lineup_agent.hub_models import router as hub_models_router
from lineup_agent.hub_needs_you import needs_you_items
from lineup_agent.hub_needs_you import router as hub_needs_you_router
from lineup_agent.hub_notes import router as hub_notes_router
from lineup_agent.hub_overview import router as hub_overview_router
from lineup_agent.hub_overview import unread_counts
from lineup_agent.hub_passkeys import router as hub_passkeys_router
from lineup_agent.hub_password_fill import router as hub_password_fill_router
from lineup_agent.hub_payments import router as hub_payments_router
from lineup_agent.hub_payments_setup import router as hub_payments_setup_router
from lineup_agent.hub_portrait import router as hub_portrait_router
from lineup_agent.hub_pr_actions import router as hub_pr_actions_router
from lineup_agent.hub_pr_files import router as hub_pr_files_router
from lineup_agent.hub_pr_force import router as hub_pr_force_router
from lineup_agent.hub_pr_notes import NOTES_FILE as PR_NOTES_FILE
from lineup_agent.hub_pr_notes import PrNotes
from lineup_agent.hub_pr_notes import router as hub_pr_notes_router
from lineup_agent.hub_pr_stacks import router as hub_pr_stacks_router
from lineup_agent.hub_pr_threads import open_thread_resolves
from lineup_agent.hub_pr_threads import router as hub_pr_threads_router
from lineup_agent.hub_pr_threads import run_forever as run_thread_resolves
from lineup_agent.hub_projects import router as hub_projects_router
from lineup_agent.hub_projects import step_reminders
from lineup_agent.hub_proof import router as hub_proof_router
from lineup_agent.hub_push import PushCenter
from lineup_agent.hub_push import router as hub_push_router
from lineup_agent.hub_qonto import build_board as qonto_board
from lineup_agent.hub_qonto import router as hub_qonto_router
from lineup_agent.hub_queue_routes import router as hub_queue_routes_router
from lineup_agent.hub_relay import build_relay
from lineup_agent.hub_repos import open_followed
from lineup_agent.hub_repos import router as hub_repos_router
from lineup_agent.hub_reviews import ReviewCloser
from lineup_agent.hub_sentinel import router as hub_sentinel_router
from lineup_agent.hub_session_changes import SessionChanges
from lineup_agent.hub_session_changes import router as hub_session_changes_router
from lineup_agent.hub_session_ci_watch import router as hub_session_ci_watch_router
from lineup_agent.hub_session_ci_watch import serve as serve_ci_watch
from lineup_agent.hub_session_drafts import router as hub_session_drafts_router
from lineup_agent.hub_session_files import router as hub_session_files_router
from lineup_agent.hub_session_git import GitWrites
from lineup_agent.hub_session_git import router as hub_session_git_router
from lineup_agent.hub_session_handover import router as hub_session_handover_router
from lineup_agent.hub_session_handover import serve as serve_handover
from lineup_agent.hub_session_live import live_rows
from lineup_agent.hub_session_live import router as hub_session_live_router
from lineup_agent.hub_session_rewind import router as hub_session_rewind_router
from lineup_agent.hub_session_stats import router as hub_session_stats_router
from lineup_agent.hub_session_usage import router as hub_session_usage_router
from lineup_agent.hub_session_workers import router as hub_session_workers_router
from lineup_agent.hub_session_workers import serve as serve_workers
from lineup_agent.hub_sessions import open_sessions
from lineup_agent.hub_sessions import router as hub_sessions_router
from lineup_agent.hub_sessions_remote import (
    AutomationSessions,
    RemoteQueue,
    check_trusted,
    prompt_space,
    waiting_rows,
)
from lineup_agent.hub_sessions_remote import router as hub_sessions_remote_router
from lineup_agent.hub_signing import load_key, note_signer
from lineup_agent.hub_space import confidential, open_space_settings
from lineup_agent.hub_space import router as hub_space_router
from lineup_agent.hub_store import HubStore
from lineup_agent.hub_terminals import router as hub_terminals_router
from lineup_agent.hub_trackers import open_trackers
from lineup_agent.hub_trackers import router as hub_trackers_router
from lineup_agent.hub_usage import router as hub_usage_router
from lineup_agent.hub_watches import router as hub_watches_router
from lineup_agent.hub_webhook import HubWebhook
from lineup_agent.hub_webhook import router as hub_webhook_router
from lineup_agent.hub_whatsapp import router as hub_whatsapp_router
from lineup_agent.hub_worktree_manage import WorktreeRequests
from lineup_agent.hub_worktree_manage import router as hub_worktree_manage_router
from lineup_agent.i18n import Strings, strings
from lineup_agent.icloud_web import (
    AppleLogin,
    ICloudLogin,
    ICloudWeb,
    build_icloud_login_tools,
    session_dir,
)
from lineup_agent.icloud_web import available as icloud_available
from lineup_agent.job_reports import OverCheck, ReportWriter, needs_of
from lineup_agent.jobs import DONE as JOB_DONE
from lineup_agent.jobs import FAILED as JOB_FAILED
from lineup_agent.jobs import IDLE as JOB_IDLE
from lineup_agent.jobs import QUESTION as JOB_QUESTION
from lineup_agent.jobs import REPLY as JOB_REPLY
from lineup_agent.jobs import REPORT as JOB_REPORT
from lineup_agent.jobs import SILENT as JOB_SILENT
from lineup_agent.jobs import STOPPED as JOB_STOPPED
from lineup_agent.jobs import UNFINISHED as JOB_UNFINISHED
from lineup_agent.jobs import Backend, Job, JobRunner, JobStore
from lineup_agent.jobs_claude_code import ClaudeCodeBackend
from lineup_agent.journal import Journal
from lineup_agent.lineup_links import deep_link, universal_link
from lineup_agent.lineup_links import router as lineup_links_router
from lineup_agent.lineup_web import router as lineup_web_router
from lineup_agent.llm import (
    ANTHROPIC,
    DEFAULT_ANTHROPIC_SEARCH_MODEL,
    DOCUMENT_PROVIDERS,
    WEB_SEARCH_PROVIDERS,
    LLMClient,
    LLMError,
    build_llm_client,
)
from lineup_agent.llm_models import CLAUDE_PLAN, ModelSpec, env_spec, open_models
from lineup_agent.llm_models import off_note as models_off_note
from lineup_agent.loop_watchdog import LoopWatchdog
from lineup_agent.mail_automations import MailAutomations
from lineup_agent.mail_folders import FolderSuggestions
from lineup_agent.mail_send import SEND_FILE, Hold, MailOutbox
from lineup_agent.mail_watch import Arrival, MailTold, MailWatch, new_mail_request
from lineup_agent.main_channels import MainChats, MainReports, open_main_chats
from lineup_agent.main_channels import router as main_channels_router
from lineup_agent.mcp_notes import ToolNotes
from lineup_agent.meals import MealStore, llm_meal_adviser, llm_meal_estimator
from lineup_agent.model_roles import Background, RoleClient, plan_for
from lineup_agent.note_merges import STATE_FILE as NOTE_MERGES_FILE
from lineup_agent.note_merges import NoteMerges, merged_in
from lineup_agent.note_merges import router as note_merges_router
from lineup_agent.notes_folder import FolderNotes, FolderReader
from lineup_agent.notify import NotifyError, Ntfy
from lineup_agent.password_fill import Filler
from lineup_agent.payments import Payments, drop_local_key, key_problem
from lineup_agent.pet_alerts import Ask, PetAlerts
from lineup_agent.picture_notes import (
    PictureInbox,
    PictureKeeper,
    PictureRunner,
    build_picture_tools,
    pictures_repo,
)
from lineup_agent.places import place_store, places_file
from lineup_agent.plugins import Plugins, load_plugins, read_persona
from lineup_agent.progress import Tracker
from lineup_agent.projects import PlanStore
from lineup_agent.prompts import PromptConfig
from lineup_agent.review import (
    NightlyReview,
    lessons,
    publish_request,
    review_links,
    review_note,
    reviewed_day,
)
from lineup_agent.self_update import SelfUpdate, open_self_update
from lineup_agent.self_update import router as self_update_router
from lineup_agent.sentinel import (
    AnyPresence,
    DeparturePresence,
    HomeAssistantPresence,
    LineupPresence,
    Presence,
    Sentinel,
    build_sentinel_tools,
    picture_describer,
)
from lineup_agent.sentinel import Outbox as SentinelOutbox
from lineup_agent.server_bricks import open_supervisor
from lineup_agent.server_bricks import router as server_bricks_router
from lineup_agent.service_switches import open_switches, watch_settings
from lineup_agent.session_notes import MAX_TOKENS as SESSION_NOTES_TOKENS
from lineup_agent.session_notes import STATE_FILE as SESSION_NOTES_FILE
from lineup_agent.session_notes import NotesRunner, SessionNotes
from lineup_agent.session_notes import router as session_notes_router
from lineup_agent.setup_token import SetupToken
from lineup_agent.shared_links import LINKS
from lineup_agent.sign_in_watch import CoderToken, Secret, SignInWatch, TokenLogin
from lineup_agent.sign_ins import FILE as CLAUDE_TOKENS_FILE
from lineup_agent.sign_ins import RENEWAL_LINKS, TOKENS
from lineup_agent.speech import APP_OUTPUT_FORMAT, OUTPUT_FORMAT, ElevenLabs
from lineup_agent.tasks import (
    TaskReports,
    TaskRunner,
    built_in_tasks,
    says_nothing,
    stays_silent,
)
from lineup_agent.telegram import TelegramApi, TelegramBot
from lineup_agent.tools import (
    EntityPolicy,
    FindMy,
    GitHub,
    GitHubFile,
    ICloudNotes,
    ICloudReminders,
    ImapMailbox,
    Investigator,
    KnowledgeBase,
    LocalFile,
    LocalTrash,
    Memory,
    OpenMeteo,
    RcloneDrive,
    ReminderRepo,
    RemoteBrowser,
    Router,
    Tool,
    ToolContext,
    ToolError,
    ToolRegistry,
    TurnedDown,
    WebPages,
    build_assistant_reminder_tools,
    build_browser_tools,
    build_calendar_tools,
    build_calendar_write_tools,
    build_draft_tools,
    build_drive_tools,
    build_drives,
    build_email_tools,
    build_engine_web_tools,
    build_find_my_tools,
    build_general_tools,
    build_github_tools,
    build_goal_tools,
    build_guide_tools,
    build_home_assistant_tools,
    build_knowledge_tools,
    build_live_sources,
    build_live_wind_tools,
    build_mail_send_tools,
    build_meal_tools,
    build_memory_tools,
    build_note_tools,
    build_osint_tools,
    build_outdoor_tools,
    build_past_conversation_tools,
    build_payment_tools,
    build_procedure_tools,
    build_project_tools,
    build_reminder_tools,
    build_search_engine,
    build_surf_tools,
    build_travel_tools,
    build_turned_down_tools,
    build_vault_fill_tools,
    build_weather_tools,
    build_web_page_tools,
    build_web_tools,
    build_wind_tools,
    build_writing_style_tools,
    live_wind_reporter,
    trusted_domains,
)
from lineup_agent.tools.archives import build_archive_tools
from lineup_agent.tools.assistant_notes import (
    LocalFolder,
    NoteFolder,
    NotesRepo,
    RepoFolder,
    build_assistant_note_tools,
)
from lineup_agent.tools.banking import build_banking_tools
from lineup_agent.tools.base import JobGrant, request_context
from lineup_agent.tools.browser import EXIT_ACTION, LOGIN_ACTION
from lineup_agent.tools.browser import available as browser_available
from lineup_agent.tools.browser_runs import BrowserRun, BrowserRuns, build_browser_run_tools
from lineup_agent.tools.capabilities import build_capability_tools
from lineup_agent.tools.code_runner import build_code_tools
from lineup_agent.tools.connectors import Connector, build_connector_tools, service_of
from lineup_agent.tools.data_gouv import (
    build_data_gouv_tools,
    data_gouv_client,
    is_france,
)
from lineup_agent.tools.deliveries import Deliveries, build_delivery_tools
from lineup_agent.tools.documents import (
    FONT_DIR,
    build_document_tools,
    can_write_pdfs,
    paper_for,
)
from lineup_agent.tools.foresight import build_foresight_tools
from lineup_agent.tools.generation import (
    OPENAI_URL,
    ChatGPTPlan,
    Gemini,
    OpenAI,
    Provider,
    build_generation_tools,
)
from lineup_agent.tools.github import API_URL
from lineup_agent.tools.handoff_runs import build_handoff_run_tools
from lineup_agent.tools.home_exit import HomeExit
from lineup_agent.tools.hosting import build_hosting_provider, build_hosting_tools
from lineup_agent.tools.hub_pairing import build_hub_pairing_tools, pairing_lines
from lineup_agent.tools.illustrations import build_illustration_tools
from lineup_agent.tools.jobs import build_job_tools
from lineup_agent.tools.location import build_location_tools
from lineup_agent.tools.long_results import build_long_result_tools
from lineup_agent.tools.mcp_client import (
    MCPClient,
    NoAuth,
    OAuthToken,
    StaticToken,
    TokenSource,
)
from lineup_agent.tools.memory import assistant_folder
from lineup_agent.tools.memory_notes import (
    NotesMirror,
    NotesWriter,
    build_memory_mirrors,
    model_topic_tagger,
)
from lineup_agent.tools.memory_notes import default_folder as default_notes_folder
from lineup_agent.tools.outside_fetch import AnthropicFetch
from lineup_agent.tools.pdf_forms import build_pdf_form_tools
from lineup_agent.tools.pdf_pages import build_pdf_page_tools
from lineup_agent.tools.place_names import NEIGHBOURHOOD_M, PlaceNamer
from lineup_agent.tools.proposals import build_proposal_tools
from lineup_agent.tools.provider_search import ProviderSearch, build_provider_search
from lineup_agent.tools.qonto import build_qonto_tools
from lineup_agent.tools.qonto_transfers import (
    TRANSFER_ACTION,
    TransferRules,
    build_transfer_tools,
)
from lineup_agent.tools.repos import Repositories, build_repository_tools
from lineup_agent.tools.ridexp import RideXP
from lineup_agent.tools.save_note import AssistantNotes, build_save_note_tools
from lineup_agent.tools.scheduled_tasks import build_task_tools
from lineup_agent.tools.server_update import build_server_update_tools
from lineup_agent.tools.standing_approvals import build_standing_approval_tools
from lineup_agent.tools.startups import (
    FAILURES,
    VERDICTS,
    MemoStore,
    OwnWeb,
    StartupReviews,
    build_startup_tools,
)
from lineup_agent.tools.startups import Review as StartupReview
from lineup_agent.tools.trade_republic import (
    SessionStore,
    TradeRepublic,
    build_trade_republic_tools,
)
from lineup_agent.tools.vpn import Vpn
from lineup_agent.tools.vulnerabilities import (
    Vulnerabilities,
    build_security_bump_tools,
    build_vulnerability_tools,
)
from lineup_agent.tools.wake import build_wake_tools
from lineup_agent.tools.web import SearchEngine
from lineup_agent.tools.whatsapp_chats import build_whatsapp_chat_tools
from lineup_agent.tools.whereabouts import build_where_away
from lineup_agent.tools.withings import (
    Withings,
    WithingsAuth,
    WithingsLogin,
    build_withings_tools,
)
from lineup_agent.tools.withings_health import build_withings_health_tools
from lineup_agent.tools.workouts import (
    GuideLogWorkouts,
    WithingsWorkouts,
    WorkoutSource,
    build_workout_tools,
)
from lineup_agent.tracker_watch import TrackerWatch
from lineup_agent.trackers import TrackerStore
from lineup_agent.transcription import Transcriber, shared_transcriber
from lineup_agent.transcription import available as voice_available
from lineup_agent.usage_analytics import DB_FILE as USAGE_DB
from lineup_agent.usage_analytics import UsageStore
from lineup_agent.vaults import build_vaults
from lineup_agent.watch_sites import (
    Ebay,
    Geocoder,
    Page,
    Reader,
    SearchUrls,
    ebay_marketplace,
    home_fetcher,
)
from lineup_agent.watches import Sources, WatchRunner, WatchStore, build_watch_tools
from lineup_agent.whatsapp import Waha, WhatsAppChannel
from lineup_agent.whatsapp_watchdog import STATE_FILE as WATCHDOG_FILE
from lineup_agent.whatsapp_watchdog import SessionWatchdog

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s %(message)s")
# A chat channel asks for news every few seconds, and a Telegram address holds the bot's
# token: neither belongs in the log. Tool calls are logged anyway.
logging.getLogger("httpx").setLevel(logging.WARNING)
log = logging.getLogger(__name__)

# The notes' writer: GitHub's repository, or the local folder that stands for it.
Notes = NotesRepo | FolderNotes


class _NoLoginQuery(logging.Filter):
    """The access log keeps the login pages' paths, never their query string: it holds the
    iCloud one-time links' state, the Withings login's code and state, a connector's code
    and state on the web app's callback page."""

    PATHS = (
        ICloudLogin.PAGE_PATH,
        ClaudeLogin.PAGE_PATH,
        WithingsLogin.CALLBACK_PATH,
        WEB_CALLBACK,
        BANKING_CALLBACK_PATH,
    )

    def filter(self, record: logging.LogRecord) -> bool:
        args = record.args
        if isinstance(args, tuple) and len(args) >= 3 and isinstance(args[2], str):
            for kept in self.PATHS:
                if args[2].startswith(kept + "?"):
                    record.args = (*args[:2], kept, *args[3:])
        return True


logging.getLogger("uvicorn.access").addFilter(_NoLoginQuery())

DEFAULT_CONVERSATION = "default"
MAX_FILES = 5
# A PDF of 20 MB, the most the agent reads, once in base64.
MAX_FILE_BASE64_CHARS = 28_000_000


class FileIn(BaseModel):
    """A file sent with a request: read in that request, then kept by name."""

    filename: str = Field(min_length=1, max_length=200)
    # e.g. application/pdf, image/jpeg, text/plain, or an office document's type.
    mimetype: str = Field(min_length=1, max_length=200)
    # The file's bytes, in base64.
    data: str = Field(min_length=1, max_length=MAX_FILE_BASE64_CHARS)

    @field_validator("data")
    @classmethod
    def _is_base64(cls, value: str) -> str:
        try:
            base64.b64decode(value, validate=True)
        except (binascii.Error, ValueError) as exc:
            raise ValueError("data must be the file in base64") from exc
        return value

    def attachment(self) -> Attachment:
        return Attachment(self.filename, self.mimetype, base64.b64decode(self.data))


class AskRequest(BaseModel):
    text: str = Field(min_length=1, max_length=2000)
    conversation_id: str = Field(default=DEFAULT_CONVERSATION, max_length=64)
    # Extra data from the phone, e.g. today's reminders for the morning briefing.
    context: str | None = Field(default=None, max_length=4000)
    # "notification" when the reply is read on screen (briefing, recap), not spoken;
    # "chat" when it is sent in a chat the user can answer.
    display: Literal["voice", "notification", "chat"] = "voice"
    # Files the user sends along (a PDF, a photo, a text or office document).
    files: list[FileIn] = Field(default=[], max_length=MAX_FILES)
    # "chat" also sends the reply in the chat channel (docs/chat.md) and continues the
    # conversation there, whatever conversation_id and display say; a channel's name
    # ("whatsapp", "telegram") picks one when several are set up.
    deliver: str = Field(default="response", max_length=64)

    @field_validator("conversation_id")
    @classmethod
    def _not_a_chats(cls, value: str) -> str:
        return not_a_chats_conversation(value)


def not_a_chats_conversation(value: str) -> str:
    """A chat's own conversation (``chat-<channel>``) is only its chat's: there, what waits
    for the user's go is approved in the chat (in the Lineup app, by a tap on its card)."""
    if value.startswith("chat-"):
        raise ValueError("This conversation id belongs to a chat channel: use deliver.")
    return value


class FileOut(BaseModel):
    # GET /v1/files/{name}?conversation_id=... downloads it while the conversation lasts.
    name: str
    mimetype: str


class AskResponse(BaseModel):
    reply: str
    conversation_id: str
    # Things the client must do on the phone, e.g. {"type": "reminder", "title": ...}.
    actions: list[dict] = []
    # Files the agent made or fetched for the user in this request.
    files: list[FileOut] | None = None
    # The Shortcut listens again unless the user just closed the conversation. Left out
    # rather than false, since a missing key is what Shortcuts tests reliably.
    follow_up: bool | None = None


class BriefingRequest(BaseModel):
    kind: Literal["morning", "evening"] = "morning"
    # Same as AskRequest.context: e.g. open reminders sent by the phone.
    context: str | None = Field(default=None, max_length=4000)
    # Also send the reply as a push notification (needs NTFY_URL).
    push: bool = False
    # "chat" (or a channel's name) sends the briefing in the chat channel, where the
    # user can answer it: it then joins that chat's conversation (docs/chat.md).
    deliver: str = Field(default="response", max_length=64)


class BriefingResponse(BaseModel):
    reply: str
    actions: list[dict] = []
    pushed: bool = False
    # Sent in the chat channel (deliver).
    delivered: bool = False


class DepartureRequest(BaseModel):
    # The conversation the user answers in: their yes there runs the fixes.
    conversation_id: str = Field(default=DEFAULT_CONVERSATION, max_length=64)
    # Also send the message as a push notification (needs NTFY_URL).
    push: bool = False
    # "chat" (or a channel's name) says it in the chat channel instead, where each fix is
    # a tick away (docs/chat.md); conversation_id is then that chat's.
    deliver: str = Field(default="response", max_length=64)

    @field_validator("conversation_id")
    @classmethod
    def _not_a_chats(cls, value: str) -> str:
        return not_a_chats_conversation(value)


class DepartureResponse(BaseModel):
    # Empty when everything is locked and off: say nothing then.
    reply: str
    conversation_id: str
    pushed: bool = False
    # Fixes wait for the user's yes in this conversation.
    follow_up: bool | None = None


# Longer than this, a word with no space is a message, not thanks run together.
MAX_JOINED_CLOSING_CHARS = 64


def closes_conversation(text: str, language: str = "en", assistant_name: str = "") -> bool:
    """True when the message only says thanks or goodbye ("no thanks", "that's all")."""
    closing = strings(language).closing_words | strings("en").closing_words
    closing |= set(assistant_name.casefold().split())
    words = re.findall(r"[\w']+", text.casefold().replace("’", "'"))
    return bool(words) and all(_made_of(word, closing) for word in words)


def _made_of(word: str, closing: set[str] | frozenset[str]) -> bool:
    """The word is a closing word, or, in a language written without spaces (Chinese:
    "不用了谢谢"), closing words run together."""
    if word in closing:
        return True
    if word.isascii() or len(word) > MAX_JOINED_CLOSING_CHARS:
        return False
    longest = max(map(len, closing), default=0)
    ends = {0}
    for end in range(1, len(word) + 1):
        if any(
            start in ends and word[start:end] in closing
            for start in range(max(0, end - longest), end)
        ):
            ends.add(end)
    return len(word) in ends


def home_today_of(settings: Settings) -> Callable[[], Place | None]:
    """Where home is today: it may move (HOME_MOVES), so forecasts, alerts and the home zone
    ask each time."""
    first_home = None
    if settings.home_latitude is not None and settings.home_longitude is not None:
        first_home = (settings.home_latitude, settings.home_longitude)

    def home_today() -> Place | None:
        today = datetime.now(ZoneInfo(settings.timezone)).date()
        return home_on(first_home, settings.home_moves, today)

    return home_today


def place_namer(settings: Settings, http: httpx.AsyncClient) -> PlaceNamer | None:
    """Positions in words from the Nominatim server, with LOCATION_PLACE_NAMES only."""
    if not settings.location_place_names:
        return None
    return PlaceNamer(
        http,
        nominatim_url=settings.nominatim_url,
        language=settings.language,
        user_agent=settings.nominatim_user_agent,
    )


def build_banking(settings: Settings, http: httpx.AsyncClient) -> Banking | None:
    """The bank connector (docs/banking.md): a provider named with its keys, the store's key
    and a public address for the bank to send the browser back to."""
    key = settings.banking_store_key
    if not settings.banking_provider or key is None or not settings.public_url:
        return None
    if not has_extra("cryptography", "banking", "the bank connector"):
        return None
    try:
        provider = banking_provider(settings, http)
        if provider is None:
            return None
        store = BankStore(Path(settings.data_dir) / "banking.json", key.get_secret_value())
    except (ValueError, TypeError):
        # Either key pasted wrong in the Configure sheet must not keep the server from starting.
        log.error(
            "The bank connector is off: ENABLE_BANKING_PRIVATE_KEY is not a PEM private key, "
            "or BANKING_STORE_KEY is not a Fernet key (docs/banking.md)"
        )
        return None
    return Banking(
        provider,
        store,
        settings.public_url,
        consent_days=settings.banking_consent_days,
        sync_minutes=settings.banking_sync_minutes,
        language=settings.language,
        timezone=settings.timezone,
    )


def trade_republic(settings: Settings) -> TradeRepublic | None:
    """The investments at Trade Republic, read-only, when the login is set and pytr (the
    investments extra) is installed."""
    phone, pin = settings.trade_republic_phone, settings.trade_republic_pin
    if not (phone and pin) or not has_extra("pytr", "investments", "Trade Republic"):
        return None
    key = settings.trade_republic_session_key
    return TradeRepublic(
        phone.get_secret_value(),
        pin.get_secret_value(),
        SessionStore(
            Path(settings.data_dir) / "trade-republic.session",
            key.get_secret_value() if key else None,
        ),
        language=settings.language,
        waf=settings.trade_republic_waf,
    )


def build_registry(
    settings: Settings,
    ha: HomeAssistantClient | None,
    http: httpx.AsyncClient,
    llm: LLMClient,
    home: httpx.AsyncClient | None = None,
    kept: Kept | None = None,
    hub: HubStore | None = None,
    location: HubLocation | None = None,
    accounts: AccountsRuntime | None = None,
    plugins: Plugins | None = None,
) -> ToolRegistry:
    # The mailboxes, calendars and contacts of .env and of the app's Accounts screen.
    accounts = accounts or open_accounts(settings, http)
    policy = EntityPolicy.from_lists(
        settings.ha_exposed_domains, settings.ha_sensitive_domains, settings.ha_entity_denylist
    )
    meteo = OpenMeteo(http, settings.timezone)
    # The client for the home network; `home` is the home's coordinates from here on.
    home_network = home
    home_today = home_today_of(settings)
    home = home_today()

    registry = ToolRegistry()
    # The server's own model calls go to the background model picked in the app first,
    # read at each call, and to .env's when it follows .env's or can't (model_roles.py).
    registry.background = Background()
    if llm is not None:
        llm = RoleClient(registry.background, llm)
    # What the night's dream reads beside the journal (dreams.py), when set up.
    registry.calendar = None
    registry.reminders = None
    registry.knowledge = None
    icloud = build_icloud(settings)
    # With iCloud, reminders are written there; else the client app makes them on
    # the phone.
    registry.extend(build_general_tools(settings.timezone, phone_reminders=icloud is None))
    if icloud is not None:
        reminders = ICloudReminders(
            icloud, settings.icloud_reminder_lists, settings.icloud_reminders_default_list
        )
        registry.extend(build_reminder_tools(reminders, settings.timezone, settings.language))
        registry.reminders = reminders
        if settings.icloud_notes:
            registry.extend(build_note_tools(ICloudNotes(icloud), settings.timezone))
        if settings.icloud_find_my:
            find_my = FindMy(icloud, settings.icloud_find_my_keep_alive_minutes * 60)
            registry.extend(
                build_find_my_tools(find_my, settings.timezone, home, settings.language)
            )
            if settings.icloud_find_my_keep_alive_minutes > 0:
                registry.jobs.append(find_my.keep_alive)
        if settings.public_url:
            # The login redone from the chat: its page needs an address the phone reaches.
            registry.icloud_login = ICloudLogin(icloud, settings.public_url)
            registry.extend(build_icloud_login_tools(registry.icloud_login))
    if ha is not None:
        registry.extend(build_home_assistant_tools(ha, policy))
    # The clients others share (the pet supplies watch) and those to close at the end.
    registry.devices = {}
    registry.extend(build_home_device_tools(settings, home_network, http, registry.devices, llm))
    registry.sentinel = build_sentinel(settings, ha, llm, registry.devices, location)
    registry.extend(build_sentinel_tools(registry.sentinel, settings.language))
    # The sport sessions' sources, merged by get_workouts in this order.
    workout_sources: list[WorkoutSource] = []
    registry.withings_login = None
    # What the Lineup app reads from Apple Health, kept on this server (docs/apple-health.md);
    # the hub serves the same store (hub_health.py).
    registry.health = (
        HealthStore(Path(settings.hub_path) / HEALTH_DB)
        if settings.apple_health_enabled and settings.hub_enabled
        else None
    )
    withings = None
    if settings.withings_client_id and settings.withings_client_secret:
        token = settings.withings_refresh_token
        auth = WithingsAuth(
            http,
            settings.withings_client_id,
            settings.withings_client_secret.get_secret_value(),
            token.get_secret_value() if token else None,
            Path(settings.data_dir) / "withings.json",
        )
        withings = Withings(http, auth)
        registry.withings = withings
        if settings.withings_login_link and settings.public_url:
            registry.withings_login = WithingsLogin(
                auth, settings.withings_client_id, settings.public_url
            )
        workout_sources.append(WithingsWorkouts(withings))
    registry.extend(
        build_withings_tools(withings, settings.timezone, registry.withings_login, registry.health)
    )
    registry.extend(build_withings_health_tools(withings, settings.timezone, registry.health))
    if registry.health is not None:
        workout_sources.append(AppleHealthWorkouts(registry.health))
    # Away from home, the weather and the wind also cover where the user is.
    away = build_where_away(location, home_today, location.namer if location else None)
    registry.extend(
        build_weather_tools(meteo, home=home_today, language=settings.language, away=away)
    )
    # RideXP for the spots' wind, waves and tides when turned on, Open-Meteo otherwise.
    ridexp = RideXP(http, settings.timezone, settings.language) if settings.ridexp_enabled else None
    # The spots are places kept in the app; WIND_SPOTS and SURF_SPOTS are copied in once.
    places = place_store(places_file(settings))
    places.migrate_spots(settings.wind_spots, settings.surf_spots)
    activities = [CATALOG[key] for key in settings.outdoor_activities]
    registry.extend(
        build_outdoor_tools(meteo, activities, home=home_today, language=settings.language)
    )
    # Wind measured now, from the sources named in LIVE_WIND_SOURCES (docs/outdoor.md).
    mf_id = settings.meteofrance_application_id
    live_sources = build_live_sources(
        http,
        settings.live_wind_sources,
        meteofrance_application_id=mf_id.get_secret_value() if mf_id else None,
    )
    if plugins is not None:
        live_sources += plugins.live_sources

    def spot_tools() -> list[Tool]:
        wind, surf = places.spots("wind"), places.spots("surf")
        return [
            *build_wind_tools(meteo, wind, model=settings.wind_model, ridexp=ridexp, away=away),
            *build_surf_tools(meteo, surf, model=settings.wind_model, ridexp=ridexp),
            *build_live_wind_tools(
                [*wind, *surf],
                live_sources,
                timezone=settings.timezone,
                radius_km=settings.live_wind_radius_km,
                home=home_today,
            ),
        ]

    # Built again when a spot changes in the app: the next request sees it.
    registry.swap("spots", spot_tools())
    places.observe(lambda: registry.swap("spots", spot_tools()))
    # Activity alerts: only when something can carry them to the user.
    registry.activity_alerts = None
    if alerts_reach(settings):
        live = None
        if live_sources:
            live = live_wind_reporter(
                live_sources, timezone=settings.timezone, radius_km=settings.live_wind_radius_km
            )
        registry.activity_alerts = ActivityAlerts(
            Path(settings.data_dir) / "activity-alerts.json",
            Conditions(
                meteo,
                wind_spots=lambda: places.spots("wind"),
                surf_spots=lambda: places.spots("surf"),
                model=settings.wind_model,
                home=home_today,
                live=live,
                ridexp=ridexp,
            ),
            settings.timezone,
            language=settings.language,
            lead_hours=settings.activity_alerts_lead_hours,
            quiet=(settings.activity_alerts_quiet_start, settings.activity_alerts_quiet_end),
        )
        registry.activity_alerts.seed(settings.activity_alerts)
        registry.extend(
            build_activity_alert_tools(registry.activity_alerts, language=settings.language)
        )
    # The agenda of every account with a calendar (CalDAV, Google, Microsoft) and the
    # contacts' birthdays, read as the accounts stand at each request.
    registry.accounts = accounts
    calendar = accounts.calendar

    def calendar_tools() -> list[Tool]:
        if not accounts.has_calendar():
            return []
        tools = build_calendar_tools(calendar, settings.timezone, settings.language)
        if calendar.can_write():
            tools += build_calendar_write_tools(calendar, settings.timezone, settings.language)
        return tools

    registry.extend_group("calendar", calendar_tools())
    registry.calendar = calendar if accounts.has_calendar() else None
    mailboxes = [ImapMailbox(account) for account in accounts.mail_accounts()]
    # What the mail watch handled as it arrived, kept apart in the tasks' runs (lifespan).
    keep_told = mailboxes or accounts.store.path is not None
    registry.mail_told = MailTold(Path(settings.data_dir) / "mail-told.json") if keep_told else None
    writable = [m for m in mailboxes if m.writable]
    # The same lists, changed in place with the accounts (accounts_changed): what starts
    # with the first mailbox the agent may write to reads them (mail_follows_accounts).
    registry.mailboxes, registry.writable_mailboxes = mailboxes, writable
    registry.folder_suggestions = build_folder_suggestions(settings, writable, llm)
    registry.mail_automations = None
    if (suggestions := registry.folder_suggestions) is not None:
        registry.jobs.append(suggestions.keep_index)
        registry.on_approved.append(suggestions.approved)

    async def suggest(account: str, uid: str, ctx: ToolContext, read: dict) -> str:
        """A folder for the email read, once folder suggestions run (they may start with a
        mailbox added in the app)."""
        found = registry.folder_suggestions
        if found is None:
            return ""
        return await found.in_chat(account, uid, ctx, registry.get, registry.run, read=read)

    # Sending a draft on the user's tap, for the accounts whose switch is on (mail_send.py).
    # With the app's Accounts, a mailbox that can send may come later: the outbox is there.
    registry.mail_outbox = None
    if settings.mail_send and (
        any(m.account.smtp_server for m in writable)
        or (settings.hub_enabled and settings.accounts_in_app)
    ):
        registry.mail_outbox = MailOutbox(
            Path(settings.data_dir) / SEND_FILE,
            writable,
            per_hour=settings.mail_send_per_hour,
            undo_seconds=settings.mail_send_undo_seconds,
            language=settings.language,
        )
    # The Accounts screen shows each mailbox's send switch while the server can send.
    accounts.outbox = registry.mail_outbox

    def mail_tools() -> list[Tool]:
        return [
            *build_email_tools(mailboxes, settings.timezone, registry.mail_told, suggest),
            *build_draft_tools(writable, settings.language),
            *build_writing_style_tools(mailboxes if writable else []),
            *build_mail_send_tools(registry.mail_outbox, settings.language),
        ]

    registry.extend_group("mail", mail_tools())

    def accounts_changed() -> None:
        """The user changed their accounts in the app: the tools read them at once. The
        lists are changed in place, so what holds them (follow-ups, folder suggestions,
        mail automations) sees the new mailboxes too."""
        # A mailbox whose login did not change stays the same object: a send held after its
        # tap is tied to it (MailOutbox.may_leave) and goes on through an unrelated change.
        before = {box.name: box for box in mailboxes}

        def same_or_new(account: MailAccount) -> ImapMailbox:
            kept = before.get(account.name)
            if (
                kept is not None
                and account.oauth is None
                and kept.account.model_dump() == account.model_dump()
            ):
                return kept
            return ImapMailbox(account)

        mailboxes[:] = [same_or_new(account) for account in accounts.mail_accounts()]
        writable[:] = [m for m in mailboxes if m.writable]
        for holder in (registry.folder_suggestions, getattr(registry, "mail_automations", None)):
            if holder is not None:
                holder.mailboxes = {box.name.casefold(): box for box in writable}
        if registry.mail_outbox is not None:
            registry.mail_outbox.mailboxes = list(writable)
        registry.swap("mail", mail_tools())
        registry.swap("calendar", calendar_tools())
        registry.calendar = calendar if accounts.has_calendar() else None

    accounts.listeners.append(accounts_changed)
    registry.followups = None
    if settings.follow_ups and writable and settings.chat_enabled:
        # Watched by the code, asked about in the first chat (lifespan).
        registry.followups = FollowUps(
            Path(settings.data_dir) / "followups.json",
            mailboxes,
            settings.timezone,
            settings.follow_up_days,
            settings.language,
        )
        registry.extend(build_follow_up_tools(registry.followups, settings.language))
    if mailboxes and settings.deliveries_enabled:
        deliveries = Deliveries(Path(settings.data_dir) / "deliveries.json")
        registry.extend(build_delivery_tools(deliveries))
    if settings.travel_enabled:
        router = Router(
            http,
            language=settings.language,
            geocoding_url=settings.nominatim_url,
            routing_url=settings.osrm_url,
        )
        registry.extend(
            build_travel_tools(
                router,
                # Asked each time: home may move (HOME_MOVES).
                home=home_today if home is not None else None,
                timezone=settings.timezone,
                margin_minutes=settings.travel_margin_minutes,
            )
        )
    # Groups the app's Configure sheet and switches rebuild while the server runs
    # (live_settings, live_switches).
    registry.extend_group("hosting", hosting_tools(settings, http))
    registry.extend(build_trade_republic_tools(trade_republic(settings), settings.timezone))
    registry.banking = build_banking(settings, http)
    if registry.banking is not None:
        registry.jobs.append(registry.banking.watch)
        registry.watching["bank_alerts"] = True
        registry.extend(build_banking_tools(registry.banking, settings.timezone, settings.language))
    if settings.github_token:
        token = settings.github_token.get_secret_value()
        github = GitHub(http, token)
        registry.github = github
        # One count of the token's rate limits for the tools and the hub's GitHub sync.
        registry.github_limits = github.limits
        registry.extend(build_github_tools(github))
        add_notes(registry, settings, http, token)
    if reaches := reports_reach(settings):
        registry.extend(
            build_task_tools(
                build_task_folder(settings, http),
                settings.timezone,
                settings.language,
                built_in_tasks(
                    strings(settings.language),
                    settings.morning_briefing_at,
                    settings.evening_recap_at,
                ),
                reaches,
                zones=(lambda: [z["name"] for z in location.zones()]) if location else None,
                owned=registry.owned_repos,
            )
        )
    if location is not None:
        registry.extend(
            build_location_tools(location, settings.timezone, home_name(settings), location.namer)
        )
    # The user's computers the agent may wake (device_wake.py): before the connectors, as
    # one that runs on such a computer (the private bridge) wakes it when it can't reach it.
    registry.wakers = build_wakers(
        settings.wake_devices, proxy=settings.home_proxy_url or settings.ha_proxy_url, ha=ha
    )
    registry.extend(build_wake_tools(registry.wakers, settings.language))
    # Connectors added from the app are called through the guarded client: public addresses
    # only, checked at each connection.
    registry.connectors = build_connectors(
        settings, client_for(settings, "MCP_SERVERS", http), registry.wakers
    )
    # A Qonto account gets typed tools of its own; any other connector the generic three.
    qonto = [c for c in registry.connectors if c.service == "qonto"]
    registry.extend(build_connector_tools([c for c in registry.connectors if c not in qonto]))
    registry.extend(build_qonto_tools(qonto))
    registry.extend(transfer_tools(settings, qonto))
    # The notes on this server, made at the first start, before kb clones them.
    kb_store.server_store(settings)
    if settings.kb_url and (kb_token := kb_store.kb_token(settings)):
        kb = KnowledgeBase(http, settings.kb_url, kb_token)
        registry.extend(build_knowledge_tools(kb))
        registry.knowledge = kb
    # A note kept there when the user asks.
    if settings.kb_save_notes and settings.kb_url and "recall" in registry.names():
        target = private_notes(settings, http, "notes the user asks for", curated=False)
        if target is not None:
            asked = AssistantNotes(*target, settings.timezone)
            registry.extend(build_save_note_tools(asked, settings.language))
    # The pictures the user sends, kept there when they will be useful again.
    registry.pictures = build_picture_keeper(settings, http, llm)
    if registry.pictures is not None:
        registry.extend(build_picture_tools(registry.pictures))
        registry.jobs.append(registry.pictures.run)
    drives = add_drives(registry, settings, http, llm) if settings.drives_enabled else []
    if settings.web_search_enabled and settings.web_search_backend == "native":
        registry.extend(
            build_web_tools(
                llm,
                model=settings.web_search_model,
                max_uses=settings.web_search_max_uses,
                city=settings.home_city,
                country=settings.home_country,
                timezone=settings.timezone,
                language=settings.language,
                engine=plan_for(llm, subscription_engine(settings, settings.web_search_model)),
                # The other providers' chat has no search tool: their search API, then
                # DuckDuckGo's results.
                fallback=native_fallback(settings, http),
                provider=provider_search(settings, http),
                # Its results answered on the plan first: a plan alone has no other model.
                writer=SubscriptionFirst(
                    subscription_engine(settings, settings.web_search_model), llm
                ),
            )
        )
    elif settings.web_search_enabled:
        key = settings.web_search_api_key
        engine = build_search_engine(
            settings.web_search_backend,
            http,
            url=settings.web_search_url,
            api_key=key.get_secret_value() if key else None,
            language=settings.language,
            country=settings.home_country,
        )
        registry.extend(
            build_engine_web_tools(
                # The answer written from the results: on the Claude subscription first.
                SubscriptionFirst(subscription_engine(settings, settings.web_search_model), llm),
                engine,
                model=settings.web_search_model,
                max_results=settings.web_search_results,
                language=settings.language,
                provider=provider_search(settings, http) if settings.search_by_provider else None,
            )
        )
    registry.extend(build_document_side_tools(settings, http, llm, drives))
    if settings.code_execution_enabled and registry.get("run_code") is None:
        registry.unavailable["run_code"] = NO_SANDBOX
    registry.extend_group("pictures", picture_tools(settings, http))
    # What the agent keeps: facts about the user, how-tos, alerts turned down, the journal.
    kept = kept or build_kept(settings, http)
    registry.kept = kept
    registry.extend(build_memory_tools(kept.memory, settings.language, settings.timezone))
    registry.extend(
        build_procedure_tools(
            kept.procedures, settings.timezone, settings.assistant_name, settings.language
        )
    )
    registry.memory_mirrors = build_memory_notes(registry, settings, http, llm, kept)
    registry.jobs += [mirror.reconcile for mirror in registry.memory_mirrors]
    registry.extend(build_turned_down_tools(kept.turned_down))
    registry.extend(build_past_conversation_tools(kept.journal))
    # What the night learns of the user (docs/foresight.md), after the dream.
    registry.foresight = build_foresight(settings, llm, kept)
    registry.extend(
        build_foresight_tools(
            kept.profile, registry.foresight, settings.timezone, settings.language
        )
    )
    registry.extend_group("web_pages", web_page_tools(settings, registry, llm))
    if settings.data_gouv_enabled and is_france(settings.home_country):
        registry.extend(build_data_gouv_tools(data_gouv_client(http), settings.language))
    registry.browser_door = (
        BrowserDoor(settings.browser_public_url)
        if settings.browser_door and settings.browser_public_url
        else None
    )
    browser = build_browser(settings, http, registry.browser_door)
    registry.browser = browser
    if browser is not None and plugins is not None:
        browser.paces += plugins.paces
    registry.extend(build_browser_tools(browser, language=settings.language))
    # Paying on a merchant's site with the card saved in the app (docs/payments.md): off by
    # default, and switched from the app while the server runs (live_switches).
    # Never without PAYMENTS_KEY: no vault, no card, no tool. A card an earlier version sealed
    # with a key file beside it is deleted with that file, and typed again in the app.
    registry.payments = None
    key = settings.payments_key.get_secret_value() if settings.payments_key else ""
    drop_local_key(Path(settings.data_dir), key)
    unusable = "the remote browser is not set up" if browser is None else key_problem(key)
    if unusable is None:
        registry.payments = Payments(Path(settings.data_dir), key)
        registry.scrubbers.append(registry.payments.vault.scrub)
        registry.extend_group(
            "payments",
            build_payment_tools(
                browser,
                registry.payments,
                settings.language,
                proved=unlock_codes(settings) is not None,
            )
            if settings.payments_enabled
            else [],
        )
    elif settings.payments_enabled:
        log.warning(
            "PAYMENTS_ENABLED is set but payments stay off: %s (docs/payments.md)", unusable
        )
    # Long navigations handed to a sub-agent in a tab of its own (docs/browser.md); lifespan
    # gives it where its reports go.
    registry.browser_runs = (
        BrowserRuns(
            browser,
            llm,
            settings.llm_model,
            max_steps=settings.browser_run_max_steps,
            language=settings.language,
            engine=subscription_engine(settings, settings.subscription_model or settings.llm_model),
        )
        if browser is not None
        else None
    )
    registry.extend(build_browser_run_tools(registry.browser_runs))
    # Logins typed from the user's own passwords: the app's AutoFill sheet, and the vaults
    # the user turned on (password_fill.py, vaults.py); the model never sees one.
    registry.password_filler = (
        Filler(browser, build_vaults(settings), phone=settings.browser_password_fill)
        if browser is not None
        else None
    )
    if browser is not None:
        browser.filler = registry.password_filler
    registry.extend(build_vault_fill_tools(browser, registry.password_filler))
    if browser is not None and browser.vpn is not None:
        # gluetun connects as it starts: the VPN is stopped whenever nothing browses abroad.
        registry.jobs.append(browser.keep_vpn_off)
    registry.extend_group("investigations", investigation_tools(settings, http))
    # Coding jobs (docs/jobs.md): the runner is built here for its tools; lifespan gives
    # it where its reports go and starts following the sessions still open.
    registry.llm = llm
    registry.job_runner = build_job_runner(settings, http)
    registry.extend(build_job_tools(registry.job_runner, settings.language))
    registry.extend(
        build_security_bump_tools(registry.vulnerabilities, registry.job_runner, settings.language)
    )
    # Startup reviews (docs/startup-reviews.md): lifespan gives them where they report.
    registry.startup_reviews = build_startup_reviews(settings, llm, registry)
    registry.extend(build_startup_tools(registry.startup_reviews, startup_sites(settings)))
    # Every Claude Code session of the coder container, the ones the user opened too
    # (coder_sessions.py): with the jobs, and only where the coder runs them.
    registry.coder_sessions = None
    registry.session_watcher = None
    registry.claude_login = None
    if registry.job_runner is not None and settings.jobs_runner == "claude_code":
        registry.claude_login = ClaudeLogin(
            http,
            settings.coder_url,
            settings.coder_token.get_secret_value(),
            settings.public_url,
        )
        registry.coder_sessions = CoderSessions(
            http, settings.coder_url, settings.coder_token.get_secret_value()
        )

        def session_asked(session_id: str) -> None:
            # The watcher starts with the app (start_jobs): its answer is then news.
            if registry.session_watcher is not None:
                registry.session_watcher.asked(session_id)

        registry.extend(
            build_coder_session_tools(
                registry.coder_sessions,
                settings.language,
                user_name=settings.user_name or "the user",
                assistant_name=settings.assistant_name,
                on_sent=session_asked,
            )
        )
    if settings.whatsapp_enabled and settings.whatsapp_reading_enabled and http is not None:
        # On the user's own account, whichever session the chat itself goes through.
        waha = Waha(
            http, settings.waha_url, settings.waha_api_key.get_secret_value(), settings.waha_session
        )
        transcriber = build_transcriber(settings)
        registry.extend(
            build_whatsapp_chat_tools(
                waha,
                settings.whatsapp_readable_chats,
                settings.timezone,
                language=settings.language,
                transcribe=transcriber.transcribe if transcriber else None,
            )
        )
    registry.autonomy_store = None
    if settings.standing_approvals:
        # The few writes the user lets run without asking (docs/standing-approvals.md).
        autonomy = Autonomy(
            Path(settings.data_dir) / "standing-approvals.json",
            settings.language,
            settings.standing_approvals_threshold,
        )
        registry.autonomy = autonomy
        # Kept while the app's switch takes registry.autonomy away: the Mails screen of a
        # mailbox added later is built over it (mail_follows_accounts).
        registry.autonomy_store = autonomy
        registry.extend(build_standing_approval_tools(autonomy, settings.language))
        if (suggestions := registry.folder_suggestions) is not None:
            # A sender's suggestion accepted twice offers its rule (mail_folders.py).
            suggestions.autonomy = autonomy
        if writable:
            # The Lineup app's Mails screen: the mail rules and what they did.
            registry.mail_automations = MailAutomations(autonomy, list(writable))
    # Workouts, recipes and guides followed in Lineup (docs/guides.md); the hub serves the
    # same store (hub_guides.py).
    registry.guides = None
    if settings.guides_enabled:
        registry.guides = GuideStore(Path(settings.guides_path), settings.timezone)
        registry.extend(
            build_guide_tools(
                registry.guides,
                settings.public_url,
                settings.language,
                link_host=settings.lineup_link_host,
            )
        )
        workout_sources.append(GuideLogWorkouts(registry.guides))
    registry.extend(build_workout_tools(settings.timezone, workout_sources))
    # Long-term goals and the week's activity (docs/goals.md), measured against the same
    # sources; the hub serves the same store (hub_goals.py).
    registry.goal_sources = GoalSources(
        settings.timezone,
        workout_sources,
        getattr(registry, "withings", None),
        lambda: getattr(registry, "meals", None),
        registry.health,
        health_profile(settings).weight,
    )
    registry.goals = GoalStore(Path(settings.goals_path)) if settings.goals_enabled else None
    registry.extend(build_goal_tools(registry.goals, registry.goal_sources, settings.language))
    # One animal's sounds learned from the user's recordings, under test (config.UNDOCUMENTED):
    # the hub serves the store (hub_animal_translation.py), the assistant has no tool for it.
    registry.animal_translation = (
        AnimalSoundStore(Path(settings.animal_translation_path))
        if settings.animal_translation_enabled
        else None
    )
    # Long tasks planned in dated steps whose validated ones are reminders (docs/projects.md);
    # the hub serves the same store with the goals (hub_projects.py).
    registry.projects = (
        PlanStore(Path(settings.projects_path)) if settings.projects_enabled else None
    )
    registry.extend(
        build_project_tools(
            registry.projects,
            settings.timezone,
            settings.language,
            link=(
                (
                    lambda plan: universal_link(
                        deep_link("project", plan["id"], space=plan.get("space")),
                        settings.public_url,
                        settings.lineup_link_host,
                    )
                )
                if settings.public_url
                else None
            ),
        )
    )
    # Searches and prices followed across sites (docs/watches.md); the hub serves the same
    # watches (hub_watches.py).
    registry.watches = build_watches(settings, http, llm, registry.connectors, location)
    registry.extend(
        build_watch_tools(
            registry.watches.store if registry.watches else None,
            registry.watches,
            language=settings.language,
        )
    )
    registry.meals = build_meals(settings, llm, registry.guides, registry.health)
    registry.extend(
        build_meal_tools(
            registry.meals,
            settings.public_url,
            settings.timezone,
            settings.language,
            link_host=settings.lineup_link_host,
        )
    )
    if hub is not None and settings.public_url:
        # A pairing link for the Lineup app, written by the code under the reply.
        registry.extend(
            build_hub_pairing_tools(hub, settings.public_url, settings.timezone, settings.language)
        )
    if plugins is not None:
        # The plugins' tools and loops (docs/plugins.md).
        plugins.install(registry)
    # The core's own tools, last: the writes waiting for the user's go (the registry parks
    # them whatever is configured), the long results read part by part, and what the agent
    # can do, from the tools above.
    registry.extend(
        build_proposal_tools(registry, language=settings.language, polls=settings.chat_enabled)
    )
    registry.extend(build_long_result_tools())
    registry.extend(
        build_capability_tools(
            registry, settings.language, settings.assistant_name, app=settings.hub_enabled
        )
    )
    log.info("tools: %s", ", ".join(d["name"] for d in registry.definitions()))
    return registry


def on_declined(registry: object) -> Callable[[list[Proposal]], None] | None:
    """What the writes the user turned down (or let expire) change: a standing approval's
    count starts from zero again, a folder suggestion turned down leaves its sender alone."""
    hooks: list[Callable[[list[Proposal]], None]] = []
    if isinstance(autonomy := getattr(registry, "autonomy", None), Autonomy):
        hooks.append(autonomy.reset)
    if isinstance(suggestions := getattr(registry, "folder_suggestions", None), FolderSuggestions):
        hooks.append(suggestions.declined)
    if not hooks:
        return None

    def declined(proposals: list[Proposal]) -> None:
        for hook in hooks:
            hook(proposals)

    return declined


def build_folder_suggestions(
    settings: Settings, writable: list[ImapMailbox], llm: LLMClient
) -> FolderSuggestions | None:
    """The folders suggested for the emails the user reads (mail_folders.py): with a mailbox
    the agent may file in, even while switched off, so the app's switch turns them on at
    once (live_switches)."""
    if not writable:
        return None
    model = settings.mail_folder_model or settings.llm_model
    return FolderSuggestions(
        list(writable),
        Path(settings.data_dir),
        llm=SubscriptionFirst(subscription_engine(settings, model), llm),
        model=model,
        language=settings.language,
        enabled=settings.mail_folder_suggestions,
    )


def provider_search(settings: Settings, http: httpx.AsyncClient | None) -> ProviderSearch | None:
    """The search API of the model's provider, when it has one (tools/provider_search.py)."""
    key = settings.llm_api_key
    return build_provider_search(
        settings.llm_provider,
        key.get_secret_value() if key else None,
        settings.web_search_model,
        settings.llm_base_url,
        http,
    )


def native_fallback(settings: Settings, http: httpx.AsyncClient | None) -> SearchEngine | None:
    """WEB_SEARCH_BACKEND=native: the engine for what the plan or the search API can't take;
    none where the provider's chat has a search tool."""
    if settings.llm_provider in WEB_SEARCH_PROVIDERS:
        return None
    return build_search_engine("duckduckgo", http)


def build_watches(
    settings: Settings,
    http: httpx.AsyncClient | None,
    llm: LLMClient,
    connectors: list[Connector] | None = None,
    location: HubLocation | None = None,
) -> WatchRunner | None:
    """The watches (docs/watches.md): their store, the sources they read and the runner
    lifespan starts; the hub serves the same watches (hub_watches.py). A watch's place may
    name one of the user's places (home, the watched places: ``location``'s zones, else
    home from the settings)."""
    if not settings.watches_enabled or http is None:
        return None
    pages = WebPages(trusted_domains(settings.home_country, settings.web_trusted_domains))

    async def fetch(url: str) -> Page:
        # A clean request of its own: public addresses only, every redirect checked.
        got = await pages.fetch(url, ToolContext(Conversation(id="watches")))
        return Page(got.url, got.status, got.mimetype, got.text)

    model = settings.watches_model or settings.llm_model
    client = SubscriptionFirst(subscription_engine(settings, model), llm)
    search = None
    if settings.web_search_enabled and settings.web_search_backend != "native":
        key = settings.web_search_api_key
        engine = build_search_engine(
            settings.web_search_backend,
            http,
            url=settings.web_search_url,
            api_key=key.get_secret_value() if key else None,
            language=settings.language,
            country=settings.home_country,
        )
        own = provider_search(settings, http) if settings.search_by_provider else None
        search = SearchUrls(engine=engine, provider=own)
    elif settings.web_search_enabled:
        search = SearchUrls(
            llm=llm,
            model=settings.web_search_model,
            plan=plan_for(llm, subscription_engine(settings, settings.web_search_model)),
            provider=provider_search(settings, http),
            fallback=native_fallback(settings, http),
        )
    bridge = next((c for c in connectors or [] if c.name == settings.watches_computer), None)
    if settings.watches_computer and bridge is None:
        log.warning("WATCHES_COMPUTER names no MCP_SERVERS entry: %s", settings.watches_computer)
    reader = Reader(
        fetch=fetch,
        llm=client,
        model=model,
        search=search,
        browse=bridge.browse if bridge is not None else None,
        home=(
            home_fetcher(settings.browser_home_proxy)
            if settings.watches_through_home and settings.browser_home_proxy
            else None
        ),
        computer_sites=tuple(
            d.strip().lower().strip(".").removeprefix("www.")
            for d in settings.watches_computer_sites
            if d.strip()
        ),
    )
    ebay = None
    if settings.watches_ebay_client_id and settings.watches_ebay_client_secret:
        ebay = Ebay(
            http,
            settings.watches_ebay_client_id,
            settings.watches_ebay_client_secret.get_secret_value(),
            ebay_marketplace(settings.watches_ebay_marketplace, settings.home_country),
        )
    store = WatchStore(Path(settings.data_dir) / "watches.json", settings.timezone)
    store.places = location.zones if location is not None else (lambda: zones_of(settings))
    namer = location.namer if location is not None else None
    area_of = None
    if namer is not None:
        # LOCATION_PLACE_NAMES on: the point's town and postcode, for the sites' searches.
        async def area_of(latitude: float, longitude: float) -> str:
            words = await namer.name(latitude, longitude, NEIGHBOURHOOD_M) or {}
            return " ".join(w for w in (words.get("postcode"), words.get("town")) if w)

    return WatchRunner(
        store,
        Sources(reader, ebay),
        language=settings.language,
        calls_per_run=settings.watches_calls_per_run,
        calls_per_month=settings.watches_calls_per_month,
        quiet=(settings.watches_quiet_start, settings.watches_quiet_end),
        locate=Geocoder(
            http,
            url=settings.nominatim_url,
            user_agent=settings.nominatim_user_agent,
            country=settings.home_country or "",
        ),
        area_of=area_of,
    )


def health_profile(settings: Settings) -> HealthProfileStore:
    """The user's health profile (docs/health-profile.md), read from its file at each use:
    what the server's settings say holds until the user says otherwise in the app."""
    bands = {
        "protein_g": ("meals_protein_target_g", settings.meals_protein_target_g),
        "kcal": ("meals_kcal_target", settings.meals_kcal_target),
    }
    return HealthProfileStore(
        Path(settings.data_dir) / "health-profile.json",
        server_targets={
            name: (band[0], band[1])
            for name, (setting, band) in bands.items()
            if setting in settings.model_fields_set
        },
        server_goal=settings.meals_goal,
        server_unasked=settings.body_measurements_unasked,
    )


def build_meals(
    settings: Settings,
    llm: LLMClient,
    guides: GuideStore | None,
    health: HealthStore | None = None,
) -> MealStore | None:
    """The food journal (docs/meals.md), with its background estimates and the day's
    advice when MEALS_AUTO_ESTIMATE is on; the hub serves the same store (hub_meals.py).
    The advice weighs what Apple Health says of the day (steps, sport) when it holds it."""
    if not settings.meals_enabled:
        return None
    profile = health_profile(settings)
    store = MealStore(
        Path(settings.meals_path),
        timezone=settings.timezone,
        language=settings.language,
        profile=profile,
        leave_out=tuple(settings.dreams_leave_out),
    )
    if health is not None:
        tz = ZoneInfo(settings.timezone)
        store.activity = lambda day: health.day_line(day, tz)
    if settings.meals_auto_estimate:
        model = settings.meals_estimate_model or settings.llm_model
        engine = subscription_engine(settings, model)
        client = SubscriptionFirst(engine, llm)
        # A meal's photo too goes to the plan first (the engine reads it), the API after.
        store.estimator = llm_meal_estimator(
            client,
            model,
            settings.language,
            profile.goal,
            plan_for(llm, engine),
            settings.dreams_leave_out,
        )
        store.adviser = llm_meal_adviser(client, model)
        if guides is not None:
            store.recipes = lambda: [
                {"id": g["id"], "title": g["title"]}
                for g in guides.guides().values()
                if g.get("kind") == "recipe"
            ]
    return store


NO_SANDBOX = (
    "Calculations and charts in a code sandbox (CODE_EXECUTION_ENABLED) run at Anthropic: they "
    "need LLM_PROVIDER=anthropic and its API key in the server's settings; no other provider "
    "nor a plan alone has them here."
)


def build_document_side_tools(
    settings: Settings, http: httpx.AsyncClient, llm: LLMClient, drives: list[RcloneDrive]
) -> list[Tool]:
    """Documents, PDFs, zips, drawings and the code sandbox (docs/documents.md), each only when
    it is switched on and can work here; the generated pictures are picture_tools."""
    language = settings.language
    tools: list[Tool] = []
    if settings.documents_enabled:
        fonts = Path(settings.pdf_font_dir) if settings.pdf_font_dir else FONT_DIR
        paper = paper_for(settings.paper_size, settings.home_country)
        tools += build_document_tools(
            fonts, paper=paper, language=language, country=settings.home_country
        )
        tools += build_pdf_form_tools(fonts, language=language)
        tools += build_pdf_page_tools()
        tools += build_archive_tools(drives)
        bank = http if settings.exercise_photos_enabled else None
        tools += build_illustration_tools(bank, fonts, language=language)
    if settings.code_execution_enabled:
        # Anthropic only: code never runs on this server, and no other provider's sandbox is
        # wired here (docs/documents.md), so run_code stays off.
        files = getattr(llm, "files", None) if settings.llm_provider == ANTHROPIC else None
        if files is None:
            log.warning("CODE_EXECUTION_ENABLED: run_code is off. %s", NO_SANDBOX)
        model = settings.code_execution_model or settings.llm_model
        tools += build_code_tools(llm, files, model, language=language)
    return tools


def picture_providers(settings: Settings, http: httpx.AsyncClient) -> list[Provider]:
    """The image and video providers set up, with the keys set in .env or the app's
    Configure sheet, or the user's ChatGPT plan with no key; the default one first."""
    providers: list[Provider] = []
    if settings.generation_chatgpt_enabled:
        providers.append(ChatGPTPlan(picture_engine(settings)))
    if key := settings.generation_gemini_api_key:
        providers.append(
            Gemini(
                http,
                key.get_secret_value(),
                _model(settings.generation_gemini_image_model),
                _model(settings.generation_gemini_video_model),
            )
        )
    if settings.generation_openai_api_key or settings.generation_openai_base_url:
        key = settings.generation_openai_api_key
        providers.append(
            OpenAI(
                http,
                key.get_secret_value() if key else "",
                _model(settings.generation_openai_image_model),
                _model(settings.generation_openai_video_model),
                settings.generation_openai_base_url or OPENAI_URL,
            )
        )
    providers.sort(key=lambda p: p.name != settings.generation_default_provider)
    return providers


def picture_tools(settings: Settings, http: httpx.AsyncClient) -> list[Tool]:
    """The pictures and clips made for the user (docs/documents.md)."""
    return build_generation_tools(
        picture_providers(settings, http),
        settings.generation_max_images,
        settings.generation_max_videos,
        language=settings.language,
    )


def hosting_tools(settings: Settings, http: httpx.AsyncClient) -> list[Tool]:
    """The user's servers at their hosting provider (docs/hosting.md)."""
    if not (settings.hosting_provider and settings.hosting_api_token):
        return []
    hosting = build_hosting_provider(
        settings.hosting_provider, settings.hosting_api_token.get_secret_value(), http
    )
    return build_hosting_tools(hosting, settings.language)


def web_page_tools(
    settings: Settings, registry: Any = None, llm: LLMClient | None = None
) -> list[Tool]:
    """Public web pages read from site to site (docs/web.md); a page our reader doesn't get
    is asked of Anthropic's web fetch, then goes to the registry's remote browser, built
    after them (docs/browser.md)."""
    if not settings.web_pages_enabled:
        return []
    trusted = trusted_domains(settings.home_country, settings.web_trusted_domains)
    outside = None
    if settings.web_fetch_fallback and settings.llm_provider == ANTHROPIC and llm is not None:
        outside = AnthropicFetch(llm, DEFAULT_ANTHROPIC_SEARCH_MODEL)
    pages = WebPages(trusted, browser=lambda: getattr(registry, "browser", None), outside=outside)
    return build_web_page_tools(pages, language=settings.language)


def investigation_tools(settings: Settings, http: httpx.AsyncClient) -> list[Tool]:
    """A photo's metadata, a reverse image search, a domain's owner (docs/web.md)."""
    if not settings.investigations_enabled:
        return []
    investigator = Investigator(http, nominatim_url=settings.nominatim_url)
    return build_osint_tools(investigator, settings.public_url)


def _model(name: str) -> str:
    """A model's name, or nothing when the setting switches that kind off."""
    return "" if name.strip().casefold() in {"off", "none"} else name.strip()


def add_drives(
    registry: ToolRegistry, settings: Settings, http: httpx.AsyncClient, llm: LLMClient
) -> list[RcloneDrive]:
    """The file drives of the rclone sidecar: their tools, and the jobs that keep the
    index of names and the index of contents fresh."""
    data = Path(settings.data_dir)
    assert settings.drive_url and settings.drive_password
    trash = LocalTrash(
        data / "drive-trash",
        keep_days=settings.drive_trash_days,
        max_item_bytes=settings.drive_trash_max_item_mb * 1024**2,
        max_total_bytes=settings.drive_trash_max_total_mb * 1024**2,
    )
    drives = build_drives(
        http,
        settings.drive_url,
        settings.drive_user,
        settings.drive_password.get_secret_value(),
        settings.drives,
        data_dir=data,
        trash=trash,
        index_max_age=settings.drive_index_hours * 3600,
    )
    registry.extend(build_drive_tools(drives, language=settings.language))
    if settings.public_url:
        # An iCloud Drive's login redone from the chat, on the same page as the iCloud apps'.
        registry.drive_logins = build_drive_logins(drives, settings.public_url)
        registry.extend(build_drive_login_tools(registry.drive_logins))
    registry.jobs += [drive.keep_index_fresh for drive in drives]
    if not settings.drive_content:
        return drives
    ocr = None
    if settings.drive_ocr_enabled:
        plan = plan_for(llm, subscription_engine(settings, settings.drive_ocr_model))
        takes_pdfs = settings.llm_provider in DOCUMENT_PROVIDERS
        ocr = model_ocr(llm, settings.drive_ocr_model, plan, takes_pdfs=takes_pdfs)
    contents = build_drive_contents(drives, data, ocr)
    registry.extend(build_drive_content_tools(contents, ocr=ocr is not None))
    for drive in drives:
        if drive.name in contents:
            registry.jobs.append(
                lambda d=drive: contents[d.name].keep_fresh(lambda: d.index)  # type: ignore[misc]
            )
    return drives


def build_browser(
    settings: Settings, http: httpx.AsyncClient, door: BrowserDoor | None = None
) -> RemoteBrowser | None:
    """The remote Chrome the user logs into (docs/browser.md), with its VPN exit when
    compose/vpn.yml is there, and the agent as its page's door when it has no login of its
    own (browser_door.py)."""
    if not settings.browser_cdp_host:
        return None
    if not settings.browser_public_url:
        log.error("The remote browser needs BROWSER_PUBLIC_URL, the address of its page")
        return None
    if not browser_available():
        log.error('BROWSER_CDP_HOST needs the patchright package: pip install ".[browser]"')
        return None
    key = settings.vpn_control_key
    return RemoteBrowser(
        settings.browser_cdp_host,
        settings.browser_cdp_port,
        settings.browser_public_url,
        Path(settings.browser_downloads_dir),
        Path(settings.data_dir) / "browser-sites.json",
        trusted_domains(settings.home_country, settings.web_trusted_domains),
        vpn=Vpn(http, settings.vpn_control_url, key.get_secret_value()) if key else None,
        abroad_proxy=settings.browser_abroad_proxy or "",
        vpn_sites=settings.browser_vpn_sites,
        vpn_country=settings.browser_vpn_country or "",
        home=(
            HomeExit(
                settings.browser_home_proxy,
                filter_proxy=settings.browser_home_filter_proxy or "",
            )
            if settings.browser_home_proxy
            else None
        ),
        home_sites=settings.browser_home_sites,
        door=door is not None,
    )


def build_icloud(settings: Settings) -> ICloudWeb | None:
    """The iCloud web session behind Reminders, Notes and Find My (docs/apple.md)."""
    if not settings.icloud_apple_id:
        return None
    if not icloud_available():
        log.error('ICLOUD_APPLE_ID needs the pyicloud package: pip install ".[icloud]"')
        return None
    return ICloudWeb(settings.icloud_apple_id, session_dir(settings.data_dir))


def build_connectors(
    settings: Settings, http: httpx.AsyncClient, wakers: Wakers | None = None
) -> list[Connector]:
    connectors = []
    for server in settings.mcp_servers:
        label = server.label or server.name
        auth: TokenSource = NoAuth()
        if server.token:
            auth = StaticToken(server.token.get_secret_value())
        elif server.client_id and server.token_url:
            secret, refresh = server.client_secret, server.refresh_token
            auth = OAuthToken(
                http,
                label,
                server.token_url,
                server.client_id,
                client_secret=secret.get_secret_value() if secret else None,
                refresh_token=refresh.get_secret_value() if refresh else None,
                resource=server.resource,
                scope=server.scope,
                store=Path(settings.data_dir) / f"mcp-{server.name}.json",
            )
        # A server reached through a proxy (the private bridge, over the tailnet) gets a
        # client of its own; the login, if any, still goes out directly.
        reach = httpx.AsyncClient(proxy=server.proxy, trust_env=False) if server.proxy else http
        client: Any = MCPClient(reach, auth, server.url, label)
        if wakers is not None and (waker := wakers.connectors.get(server.name)) is not None:
            # A server on one of the user's computers: unreachable, that computer is woken.
            client = WakingClient(client, waker)
        service = service_of(server.url)
        connectors.append(
            Connector(
                server.name,
                client,
                writes=server.writes == "confirm",
                also_read=frozenset(server.read_tools) | (service.also_read if service else set()),
                language=settings.language,
                deletes_apart=bool(service and service.deletes_apart),
                service=service.key if service else "",
            )
        )
    return connectors


def transfer_tools(settings: Settings, qonto: list[Connector]) -> list[Tool]:
    """Transfer requests for the organisations QONTO_TRANSFERS names; none without the
    unlock codes, as a plain yes is never enough here."""
    if not settings.qonto_transfers:
        return []
    if (codes := unlock_codes(settings)) is None:
        log.warning(
            "QONTO_TRANSFERS is set without unlock codes: transfer requests stay off "
            "(scripts/unlock_codes_setup.py)"
        )
        return []
    wanted = set(settings.qonto_transfers)
    if unknown := wanted - {c.name for c in qonto}:
        log.warning("QONTO_TRANSFERS names no Qonto connector: %s", ", ".join(sorted(unknown)))
    rules = TransferRules(
        codes,
        Path(settings.data_dir) / "qonto-transfers.json",
        settings.qonto_transfer_max,
        settings.qonto_transfer_daily_max,
    )
    return build_transfer_tools([c for c in qonto if c.name in wanted], rules)


def prompt_config(settings: Settings, plugins: Plugins | None = None) -> PromptConfig:
    spots = place_store(places_file(settings)).spots()
    return PromptConfig(
        assistant_name=settings.assistant_name,
        language=settings.language,
        timezone=settings.timezone,
        activities=[CATALOG[key] for key in settings.outdoor_activities],
        brief_sections=settings.brief_sections,
        weather_detail=settings.weather_detail,
        spot_example=spots[0].name if spots else None,
        user_name=settings.user_name,
        browser_abroad=bool(settings.vpn_control_key and settings.browser_abroad_proxy),
        persona=read_persona(settings),
        sections=list(plugins.sections) if plugins is not None else [],
        leave_out=tuple(settings.dreams_leave_out),
        measurements_unasked=health_profile(settings).unasked,
    )


def sentinel_presence(
    settings: Settings, ha: HomeAssistantClient | None, location: HubLocation | None
) -> Presence | None:
    """Where the sentinel learns the user is away, before the departure watcher starts (its
    Wi-Fi look joins in then, lifespan): Lineup's word, and Home Assistant's entity."""
    sources: list[Presence] = []
    if location is not None:
        sources.append(LineupPresence(Whereabouts(location)))
    if ha is not None and settings.sentinel_presence_entity:
        sources.append(HomeAssistantPresence(ha, settings.sentinel_presence_entity))
    if len(sources) > 1:
        return AnyPresence(*sources)
    return sources[0] if sources else None


def build_sentinel(
    settings: Settings,
    ha: HomeAssistantClient | None,
    llm: LLMClient,
    devices: dict,
    location: HubLocation | None = None,
) -> Sentinel | None:
    """The home sentinel (sentinel.py), when it is on, has a way to reach the user and
    something to watch: the router, the Netatmo cameras and the Nuki lock the home devices
    built, and where the user is from Lineup or Home Assistant."""
    if not settings.sentinel:
        return None
    if not alerts_reach(settings):
        log_error_once("sentinel: off, nothing reaches the user for its alerts (a chat, NTFY_URL)")
        return None
    presence = sentinel_presence(settings, ha, location)
    model = settings.sentinel_describe_model
    sentinel = Sentinel(
        Path(settings.data_dir) / "sentinel.json",
        settings.timezone,
        router=devices.get("router"),
        netatmo=devices.get("netatmo"),
        nuki=devices.get("nuki"),
        presence=presence,
        describe=picture_describer(
            llm, model, settings.language, plan_for(llm, subscription_engine(settings, model))
        ),
        language=settings.language,
    )
    sentinel.location = location
    if not sentinel.watches_something():
        log_error_once(
            "sentinel: off, nothing to watch (a router, Netatmo with Lineup's location or "
            "a presence entity, or Nuki)"
        )
        return None
    return sentinel


def sentinel_outbox(app: FastAPI, sentinel: Sentinel) -> SentinelOutbox:
    """How the sentinel's alerts leave: in the main chats, where a new device's choice can
    be tapped and a picture shown, else as a push (tell_user)."""
    settings: Settings = app.state.settings
    title = strings(settings.language).sentinel_title
    main = main_chats(app)

    async def text(line: str) -> None:
        await tell_user(app, title, line)

    async def poll(question: str, options: list[str]) -> str | None:
        if main.first is None:
            await tell_user(app, title, question)
            return None
        return await main.ask(question, options)

    async def picture(file: Attachment, caption: str) -> None:
        if main.first is None:
            await tell_user(app, title, caption)
            return
        try:
            await main.send_file(file, caption)
        except httpx.HTTPError as exc:
            log.warning("Could not send the sentinel's picture: %s", exc)

    async def answer(
        session: ChatSession, question_id: str, choice_id: str, selected: list[str]
    ) -> str | None:
        return sentinel.answer(question_id, selected)

    main.answers(answer)
    return SentinelOutbox(text, poll, picture)


def start_self_update(app: FastAPI, http: httpx.AsyncClient, background: list) -> SelfUpdate:
    """The server's updates (self_update.py): a release proposed in the main chats with an
    Install button, else said as a push; the first tap in any chat taken, no turn of the
    agent. Looked for in the background."""
    settings: Settings = app.state.settings
    title = strings(settings.language).update_title
    main = main_chats(app)

    async def ask(question: str, options: list[str]) -> str | None:
        if main.first is None:
            await tell_user(app, title, question)
            return ""
        return await main.ask(question, options)

    async def tell(text: str) -> None:
        await tell_user(app, title, text)

    updates = open_self_update(settings, http, ask, tell, current=__version__)

    async def answer(
        session: ChatSession, question_id: str, choice_id: str, selected: list[str]
    ) -> str | None:
        return await updates.answer(question_id, selected)

    main.answers(answer)
    background.append(updates.run)
    # The same updates asked from the chat: the version running, and the install on the
    # user's go.
    registry = getattr(app.state.agent, "tools", None)
    if isinstance(registry, ToolRegistry):
        registry.extend(build_server_update_tools(updates, settings.language))
    return updates


def ask_in_main_chats(app: FastAPI, watcher: Any) -> Ask | None:
    """A watcher's one-tap question (the pet's bin emptied, an activity alert turned down)
    in the main chats, its taps answered by ``watcher.answer`` with no turn of the agent.
    None without a chat; the ask gives None while no main chat is there to take it, and
    the watcher then says its words without a choice."""
    main = main_chats(app)
    if not main.chats:
        return None

    async def ask(question: str, options: list[str]) -> str | None:
        return await main.ask(question, options) if main.first is not None else None

    async def answer(
        session: ChatSession, question_id: str, choice_id: str, selected: list[str]
    ) -> str | None:
        return watcher.answer(question_id, selected)

    main.answers(answer)
    return ask


def build_pet_alerts(settings: Settings, devices: dict) -> PetAlerts | None:
    """The pet supplies watch, when the PetKit tools and a push channel are set up."""
    reached = settings.ntfy_url or settings.chat_enabled
    if not (settings.petkit_alerts and reached and "petkit" in devices):
        return None
    return PetAlerts(
        devices["petkit"].status,
        Path(settings.data_dir) / "pet-alerts.json",
        settings.timezone,
        language=settings.language,
        litter_percent=settings.petkit_litter_alert_percent,
        food_percent=settings.petkit_food_alert_percent,
        remind_minutes=settings.petkit_bin_remind_minutes,
        check_minutes=settings.petkit_check_minutes,
        quiet=(settings.petkit_quiet_start, settings.petkit_quiet_end),
    )


def build_journal(settings: Settings) -> Journal | None:
    if not settings.journal_keep_days:
        return None
    directory = Path(settings.data_dir) / "journal"
    return Journal(directory, settings.timezone, settings.journal_keep_days)


@dataclass
class Kept:
    """What the agent keeps between conversations (docs/memory.md)."""

    memory: Memory | None = None
    procedures: Memory | None = None
    turned_down: TurnedDown | None = None
    journal: Journal | None = None
    # The portrait the user adopted (foresight.py), when foresight is on.
    profile: Profile | None = None

    async def prompt_text(self) -> str:
        """For the system prompt: the facts kept, the portrait the user adopted, and the
        alerts they turned down."""
        facts = await self.memory.prompt_text() if self.memory else ""
        portrait = self.profile.prompt_text() if self.profile else ""
        turned_down = self.turned_down.prompt_text() if self.turned_down else ""
        return "\n\n".join(p for p in (facts, portrait, turned_down) if p)


def memory_paths(settings: Settings) -> tuple[str, str]:
    """Where the memory and the procedures are: files of DATA_DIR, or paths of the
    repository in a folder named after the assistant."""
    if settings.memory_store == "local":
        base = Path(settings.data_dir)
        return (
            str(base / (settings.memory_path or "memory.md")),
            str(base / (settings.procedures_path or "procedures.md")),
        )
    folder = assistant_folder(settings)
    return (
        (settings.memory_path or f"{folder}/memory.md").strip("/"),
        (settings.procedures_path or f"{folder}/procedures.md").strip("/"),
    )


def memory_in_notes_dir(settings: Settings) -> bool:
    """The memory is kept in the notes repository, and that repository is the notes folder
    here (NOTES_DIR): its files are read and written there, not through GitHub."""
    return bool(
        settings.notes_dir
        and settings.memory_store == "github"
        and settings.memory_repo in (None, "", settings.notes_repo)
    )


def tasks_path(settings: Settings) -> str:
    """Where the tasks are: a folder of DATA_DIR, or of the notes repository, there in a
    folder named after the assistant."""
    if settings.tasks_store == "local":
        return str(Path(settings.data_dir) / (settings.tasks_path.strip("/") or "tasks"))
    return (settings.tasks_path or f"{assistant_folder(settings)}/tasks").strip("/")


def memory_notes_folder(settings: Settings) -> str | None:
    """The folder the memory's notes go to, in the notes kept on this server (kb_store.py)
    or else in the notes repository; None while they are off (MEMORY_NOTES,
    docs/memory-notes.md)."""
    if not settings.memory_notes or settings.memory_store == "off":
        return None
    # compose/syncthing.yml's kb reads the same folder in the synced notes.
    synced = bool(settings.kb_store_dir) and kb_store.in_folder(settings)
    if synced or kb_store.on_server(settings):
        return kb_store.memory_folder(settings)
    if not settings.notes_on:
        return None
    default = default_notes_folder(assistant_folder(settings))
    return settings.memory_notes_path.strip("/") or default


def _crypt_repos(settings: Settings) -> dict[str, tuple[SecretStr, list[str]]]:
    """Each repository the agent has a git-crypt key for, with the paths it writes there."""
    repos: dict[str, tuple[SecretStr, list[str]]] = {}
    if settings.memory_store == "github" and settings.memory_repo and settings.memory_crypt_key:
        if not memory_in_notes_dir(settings):
            repos[settings.memory_repo] = (settings.memory_crypt_key, list(memory_paths(settings)))
    # The notes folder (NOTES_DIR) holds clear text: no key is used to read it.
    if settings.notes_repo and not settings.notes_dir:
        key = settings.notes_crypt_key
        if key is None and settings.notes_repo in repos:
            key = repos[settings.notes_repo][0]
        if key is not None:
            paths = repos.get(settings.notes_repo, (key, []))[1]
            paths += [
                f"{settings.assistant_reminders_path.strip('/')}/x",
                f"{settings.handoffs_path.strip('/')}/x",
            ]
            if settings.tasks_store == "github":
                paths.append(f"{tasks_path(settings)}/x")
            notes_folder = memory_notes_folder(settings)
            if notes_folder and not kb_store.on_server(settings):
                paths.append(f"{notes_folder}/x")
            repos[settings.notes_repo] = (key, paths)
    return repos


def build_crypt(settings: Settings, repo: str | None = None) -> ConfigCrypt | None:
    """The git-crypt codec of a repository the agent has a key for (the memory's by
    default, or the notes repository); its perimeter is read from the repository's
    .gitattributes at startup (load_crypt_patterns)."""
    if repo is None:
        repo = settings.memory_repo if settings.memory_store == "github" else None
    if repo is None or repo not in (repos := _crypt_repos(settings)):
        return None
    key, paths = repos[repo]
    # Until the repository's .gitattributes is read, the agent's own folders count as
    # encrypted: a write made before that, or after a failed read, is never in clear by
    # default.
    own = dict.fromkeys(f"{path.rsplit('/', 1)[0]}/**" if "/" in path else path for path in paths)
    return _crypt_for(key.get_secret_value(), tuple(own))


@lru_cache
def log_error_once(message: str) -> None:
    """A startup line about a setting that cannot work, said once however many parts of
    the agent ask for the same thing."""
    log.error(message)


@lru_cache
def _crypt_for(key: str, own: tuple[str, ...]) -> ConfigCrypt | None:
    if not crypt_available():
        log.error('A git-crypt key needs the cryptography package: pip install ".[crypt]"')
        return None
    try:
        return ConfigCrypt.from_base64(key, list(own))
    except CryptError as exc:
        log.error("MEMORY_CRYPT_KEY or NOTES_CRYPT_KEY is not a git-crypt key (%s)", exc)
        return None


async def load_crypt_patterns(settings: Settings, http: httpx.AsyncClient) -> None:
    for repo in _crypt_repos(settings):
        crypt = build_crypt(settings, repo)
        if crypt is None or not settings.github_token:
            continue
        try:
            resp = await http.get(
                f"{API_URL}/repos/{repo}/contents/.gitattributes",
                headers={
                    "Authorization": f"Bearer {settings.github_token.get_secret_value()}",
                    "Accept": "application/vnd.github.raw+json",
                    "X-GitHub-Api-Version": "2022-11-28",
                },
            )
            resp.raise_for_status()
        except httpx.HTTPError as exc:
            log.warning("could not read the .gitattributes of %s (%s)", repo, exc)
            continue
        patterns = patterns_from_attributes(resp.text)
        if patterns:
            crypt.patterns = patterns
        log.info("encrypted folders of %s: %s", repo, ", ".join(crypt.patterns))


def build_kept(settings: Settings, http: httpx.AsyncClient) -> Kept:
    kept = Kept(
        turned_down=TurnedDown(
            Path(settings.data_dir) / "turned-down-alerts.json", settings.timezone
        ),
        journal=build_journal(settings),
    )
    memory_path, procedures_path = memory_paths(settings)
    name, timezone = settings.assistant_name, settings.timezone
    if settings.memory_store == "local":
        kept.memory = Memory(LocalFile(Path(memory_path)), timezone, name)
        kept.procedures = Memory(LocalFile(Path(procedures_path)), timezone, name)
    elif memory_in_notes_dir(settings):
        notes = Path(settings.notes_dir or "")
        kept.memory = Memory(LocalFile(notes / memory_path), timezone, name)
        kept.procedures = Memory(LocalFile(notes / procedures_path), timezone, name)
    elif settings.memory_store == "github" and settings.github_token and settings.memory_repo:
        crypt = build_crypt(settings)
        if settings.memory_crypt_key and crypt is None:
            # Never fall back to writing in clear where a key says the folder is encrypted.
            log.error("memory is off: MEMORY_CRYPT_KEY is set but cannot be used")
            return kept
        token, repo = settings.github_token.get_secret_value(), settings.memory_repo
        copies = Path(settings.memory_copy_dir or Path(settings.data_dir) / "memory-copy")

        def copy(path: str) -> Path:
            return copies / path.strip("/").replace("/", "--")

        kept.memory = Memory(
            GitHubFile(http, token, repo, memory_path, crypt), timezone, name, copy(memory_path)
        )
        kept.procedures = Memory(
            GitHubFile(http, token, repo, procedures_path, crypt),
            timezone,
            name,
            copy(procedures_path),
        )
    return kept


def add_notes(
    registry: ToolRegistry, settings: Settings, http: httpx.AsyncClient, token: str
) -> None:
    """The notes repository (reminders and handoff notes for the user's coding sessions)
    and, when asked for, the user's repositories read-only."""
    repo = settings.notes_repo
    crypt = build_crypt(settings, repo) if repo else None
    if repo and crypt is None and repo in _crypt_repos(settings):
        # A key that can't be used: nothing is read as ciphertext nor written in clear.
        log.error("the notes repository is off: its git-crypt key cannot be used")
        repo = None
    repos = Repositories(http, token, repo, crypt=crypt) if settings.github_repositories else None
    reminders: ReminderRepo | FolderReader | None = None
    if settings.notes_dir:
        folder = shared_notes_repo(registry, settings, http)
        if isinstance(folder, FolderNotes):
            reminders = FolderReader(folder, settings.assistant_reminders_path)
    elif repo:
        reminders = ReminderRepo(http, token, repo, settings.assistant_reminders_path, crypt=crypt)
    if reminders is not None:
        registry.extend(build_assistant_reminder_tools(reminders, settings.timezone))
        if settings.notes_write:
            notes = shared_notes_repo(registry, settings, http)
            # The hub's own key signs the handoffs that run by themselves (hub_signing.py).
            signs = settings.hub_enabled and settings.hub_signing
            key = functools.partial(load_key, settings.hub_path) if signs else None
            reachable = repos.reachable if repos else None
            sign = (
                note_signer(key, notes, settings.handoffs_path, reachable)
                if key and notes
                else None
            )
            registry.extend(
                build_assistant_note_tools(
                    notes,
                    settings.timezone,
                    settings.language,
                    settings.assistant_reminders_path,
                    settings.handoffs_path,
                    sign=sign,
                )
            )
            registry.extend(
                build_handoff_run_tools(
                    notes,
                    key,
                    settings.timezone,
                    settings.language,
                    settings.handoffs_path,
                    reachable=repos.reachable if repos else None,
                )
            )
    if repos is not None:
        registry.reachable_repos = repos.reachable
        registry.owned_repos = repos.owned
        registry.repositories = repos
        registry.extend(build_repository_tools(repos))
        registry.vulnerabilities = Vulnerabilities(http, repos)
        registry.extend(build_vulnerability_tools(registry.vulnerabilities))


def notes_repo(settings: Settings, http: httpx.AsyncClient) -> Notes | None:
    """The notes' writer: the local folder (NOTES_DIR), else the repository on GitHub."""
    github = None
    if settings.github_token and settings.notes_repo:
        github = NotesRepo(
            http,
            settings.github_token.get_secret_value(),
            settings.notes_repo,
            crypt=build_crypt(settings, settings.notes_repo),
            author=assistant_folder(settings),
        )
    if settings.notes_dir:
        return FolderNotes(
            Path(settings.notes_dir),
            assistant_folder(settings),
            private=settings.notes_dir_private,
            remote=github,
        )
    return github


def in_notes_dir(settings: Settings, repo: str | None) -> bool:
    """``repo`` (a setting naming the repository some notes go to) is the notes repository,
    kept here as the notes folder (NOTES_DIR)."""
    return bool(settings.notes_dir and repo and repo == settings.notes_repo)


def shared_notes_repo(
    registry: ToolRegistry, settings: Settings, http: httpx.AsyncClient
) -> Notes | None:
    """One writer of the notes repository for the tools and the hub, so what the agent
    writes shows in the hub's copy at once (hub_cache.py)."""
    if getattr(registry, "notes", None) is None:
        registry.notes = notes_repo(settings, http)
    return registry.notes


def build_memory_notes(
    registry: ToolRegistry,
    settings: Settings,
    http: httpx.AsyncClient,
    llm: LLMClient,
    kept: Kept,
) -> list[NotesMirror]:
    """The memory and the procedures as notes of the knowledge base (MEMORY_NOTES), kept in
    step after each change and once at startup; [] while off."""
    folder = memory_notes_folder(settings)
    if folder is None:
        return []
    model = settings.memory_notes_topics_model or settings.subscription_model or settings.llm_model
    api_model = settings.memory_notes_topics_model or settings.llm_model
    knowledge = getattr(registry, "knowledge", None)
    tagger = model_topic_tagger(
        SubscriptionFirst(subscription_engine(settings, model), llm),
        api_model,
        knowledge.topics if isinstance(knowledge, KnowledgeBase) else None,
        also_not=(assistant_folder(settings),),
    )
    writer: NotesWriter | None
    if kb_store.on_server(settings):
        writer = kb_store.server_store(settings)
    else:
        writer = shared_notes_repo(registry, settings, http)
    return build_memory_mirrors(
        writer,
        kept.memory,
        kept.procedures,
        folder,
        tagger,
        also_not=(assistant_folder(settings),),
    )


def reports_reach(settings: Settings) -> str | None:
    """How a report the agent writes by itself reaches the user, in a few words for the
    model; None when nothing does, and then there are no tasks. A new channel
    (deliver.ReportChannel) is named here and added in build_delivery."""
    if settings.tasks_store == "off":
        return None
    if settings.chat_enabled:
        return ChatReports.reaches
    return NtfyReports.reaches if settings.ntfy_url else None


def alerts_reach(settings: Settings) -> str | None:
    """How a line the code writes by itself (an activity alert) reaches the user, as
    tell_user sends it; None when nothing does, and then there are no alerts."""
    if settings.chat_enabled:
        return ChatReports.reaches
    return NtfyReports.reaches if settings.ntfy_url else None


def build_delivery(
    settings: Settings,
    ntfy: Ntfy | None,
    chats: dict[str, ChatSession] | None = None,
    *,
    main: MainChats | None = None,
) -> Delivery:
    """The main chats first (``main``: every one of them gets the report, and the user can
    answer and approve in the first), else each chat in turn; ntfy after them, for a report
    no chat could take."""
    channels: list[ReportChannel]
    if main is not None:
        channels = [MainReports(main)] if main.chats else []
    else:
        channels = [ChatReports(session) for session in (chats or {}).values()]
    if ntfy is not None:
        channels.append(NtfyReports(ntfy, settings.assistant_name))
    return Delivery(channels, Outbox(Path(settings.data_dir) / "task-outbox.json"))


def jobs_reach(settings: Settings) -> bool:
    """Whether a coding job's report can reach the user: without a way, there are no jobs.
    A new channel of build_delivery is named here too."""
    return bool(settings.chat_enabled or settings.ntfy_url)


def build_job_runner(settings: Settings, http: httpx.AsyncClient) -> JobRunner | None:
    """The coding jobs' runner (docs/jobs.md), None unless a runner is set up and its
    reports can reach the user."""
    if not settings.jobs_enabled:
        return None
    if not jobs_reach(settings):
        log.warning(
            "coding jobs: off, nothing reaches the user for their reports (a chat, NTFY_URL)"
        )
        return None
    s = strings(settings.language)
    backend: Backend
    if settings.jobs_runner == "claude_code":
        backend = ClaudeCodeBackend(
            http, settings.coder_url, settings.coder_token.get_secret_value()
        )
        repo_path = "/work/{job}/{name}"
    else:
        # Anthropic's own API (Managed Agents), not a model call: no other provider has it.
        from anthropic import AsyncAnthropic

        from lineup_agent.jobs_managed import ManagedAgentsBackend

        backend = ManagedAgentsBackend(
            AsyncAnthropic(api_key=settings.llm_api_key.get_secret_value()).beta.sessions,
            agent_id=settings.jobs_agent_id,
            environment_id=settings.jobs_environment_id,
            github_token=settings.jobs_github_token.get_secret_value(),
            vault_ids=[settings.jobs_vault_id] if settings.jobs_vault_id else None,
            budget_usd=settings.jobs_budget_usd,
            max_iterations=settings.jobs_max_iterations,
            workspace=settings.jobs_workspace,
            texts=s,
        )
        repo_path = "/workspace/{name}"

    async def unsent(job: Job, text: str) -> None:
        log.warning("Job %s reported before the app was up", job.id)

    if settings.jobs_runner == "claude_code":
        engine = settings.jobs_engine or "the engine it has a sign-in or a key for"
        log.info("coding jobs: on, run by claude_code (%s in the coder)", engine)
    else:
        log.info("coding jobs: on, run by %s", settings.jobs_runner)
    return JobRunner(
        backend,
        JobStore(Path(settings.data_dir) / "jobs.json"),
        report=unsent,
        repo_path=repo_path,
        git_name=settings.jobs_git_name or "",
        git_email=settings.jobs_git_email or "",
        user_name=settings.user_name or "the user",
        assistant_name=settings.assistant_name,
        models={
            "simple": settings.jobs_model_simple,
            "normal": settings.jobs_model_normal,
            "complex": settings.jobs_model_complex,
        },
        gone=s.job_gone,
        label=s.job_label,
        progress_updates=settings.jobs_progress_updates,
        language=s.name,
    )


def _plain(text: str) -> str:
    """Text written elsewhere, coming into a conversation: one line, without brackets that
    could pass for the code's own notes."""
    return "".join(c for c in " ".join(text.split()) if c.isprintable() and c not in "[]")


def _answered_in(app: FastAPI) -> Conversation | None:
    """The conversation the user answers the agent's own reports in, when the channel they
    leave through has one (deliver.ReportChannel.conversation_id)."""
    channel = app.state.delivery.channel
    if channel is None or channel.conversation_id is None:
        return None
    settings: Settings = app.state.settings
    return app.state.store.get(channel.conversation_id, settings.chat_conversation_ttl_seconds)


def job_head(job: Job, s: Strings) -> str:
    """The line the code writes above a job's report. An idle job stays open for
    follow-ups: its line says why it stopped, and asks for an answer only when the coder
    asked something."""
    if job.status == JOB_IDLE:
        heads = {
            JOB_QUESTION: s.job_idle_head,
            JOB_REPLY: s.job_reply_head,
            JOB_REPORT: s.job_done_head,
            JOB_UNFINISHED: s.job_unfinished_head,
            JOB_SILENT: s.job_silent_head,
        }
        head = heads.get(job.stop, s.job_head)
    else:
        heads = {
            JOB_DONE: s.job_done_head,
            JOB_FAILED: s.job_failed_head,
            JOB_STOPPED: s.job_stopped_head,
        }
        head = heads.get(job.status, s.job_head)
    return head.format(id=job.id, title=job.title)


def job_state(job: Job) -> str:
    """Where a job's report leaves it, as the apps get it (docs/hub-api.md §20.2)."""
    if job.status != JOB_IDLE:
        return job.status
    states = {JOB_QUESTION: "waiting", JOB_REPLY: "replied", JOB_REPORT: JOB_DONE}
    return states.get(job.stop, "unfinished")


async def report_job(app: FastAPI, job: Job, text: str) -> None:
    """A coding job stopped: its words go to the user under a line the code writes, the
    way the agent's own reports do (deliver.py), and into the conversation they answer in,
    as data, so they can answer it through the agent. A quiet job (the nightly review) says
    only that a pull request waits, and nothing without one; its lessons are curated."""
    settings: Settings = app.state.settings
    s = strings(settings.language)
    then = ""
    about = None
    if job.quiet:
        await curate_review(app, job, text)
        if not job.pr_url:
            log.info("Job %s (%s) is %s, with no pull request", job.id, job.title, job.status)
            return
        head = s.review_pull_request.format(title=job.title)
        body = job.pr_url
        upstream = settings.review_upstream_repo
        fixes, proposal = review_links(text, job.repo)
        if upstream and proposal:
            offer = s.review_proposal.format(repo=upstream, url=proposal)
            body = "\n".join([*fixes, offer])
            then = (
                "\n[When the user says to publish the proposal, start_job on "
                f"{upstream} with exactly this request: {publish_request(proposal, upstream)}]"
            )
    else:
        head = job_head(job, s)
        link = job.pr_url if job.pr_url and job.pr_url not in text else ""
        body = "\n\n".join(part for part in (link, text.strip()) if part) or head
        state = job_state(job)
        needs = needs_of(text, state == "waiting")
        # Folded, a job that didn't end well must say what it waits for: when its report
        # doesn't tell, the report is shown whole.
        if needs or not text.strip() or state in (JOB_DONE, "replied"):
            about = {
                "id": job.id,
                "state": state,
                "pull_request": job.pr_url or None,
                "needs": needs,
            }
    await app.state.delivery.deliver(head, body, job=about)
    conv = _answered_in(app)
    if conv is None:
        return
    async with conv.lock:
        conv.messages += [
            {
                "role": "user",
                "content": (
                    f"[Job {job.id} ({_plain(job.title)}) is {job.status}"
                    f"{f' ({job.stop})' if job.stop else ''} and reported, as "
                    f"data: {_plain(text) or '(nothing)'}]{then}"
                ),
            },
            {"role": "assistant", "content": [{"type": "text", "text": head}]},
        ]
        save_conversation(app.state.store, settings, conv)


async def report_coder_session(app: FastAPI, head: str, text: str, data: str) -> None:
    """News of a session of the coder (coder_sessions.py): to the user as the code wrote
    it, the way a job's report leaves (a chat, whichever it is, else a push), and into
    the conversation they answer in, as data, so they can ask about it or answer the
    session through the agent."""
    settings: Settings = app.state.settings
    await app.state.delivery.deliver(head, text or head)
    conv = _answered_in(app)
    if conv is None:
        return
    async with conv.lock:
        conv.messages += [
            {"role": "user", "content": f"[Coder sessions, as data: {_plain(data)}]"},
            {"role": "assistant", "content": [{"type": "text", "text": head}]},
        ]
        save_conversation(app.state.store, settings, conv)


def startup_sites(settings: Settings) -> list[str]:
    """STARTUP_REVIEW_SITES as host names: no scheme, path or trailing dot."""
    hosts = []
    for site in settings.startup_review_sites:
        host = site.strip().lower().partition("://")[2] or site.strip().lower()
        host = host.split("/", 1)[0].strip(".")
        if host:
            hosts.append(host)
    return hosts


def build_startup_reviews(
    settings: Settings, llm: LLMClient, registry: ToolRegistry | None = None
) -> StartupReviews | None:
    """The startup reviews' analyst runs (docs/startup-reviews.md): on the user's plan first,
    else the API. Claude brings its web search and fetch; any other model gets the
    assistant's own (``registry``'s web_search, and the page reader without the remote
    browser). They need the documents extra, which writes their memos as PDFs."""
    if not settings.startup_reviews_enabled:
        return None
    if not can_write_pdfs():
        log.warning('startup reviews: off, they need the documents extra (".[documents]")')
        return None
    model = settings.startup_review_model or settings.subscription_model or settings.llm_model
    engine = subscription_engine(settings, model)
    web = None
    if settings.llm_provider not in WEB_SEARCH_PROVIDERS:
        search = registry.get("web_search") if registry is not None else None
        if search is None or not settings.web_pages_enabled:
            log.warning(
                "startup reviews: off, they need web search and web pages "
                "(WEB_SEARCH_ENABLED, WEB_PAGES_ENABLED)"
            )
            return None
        pages = WebPages(trusted_domains(settings.home_country, settings.web_trusted_domains))
        web = OwnWeb(search.handler, build_web_page_tools(pages)[0].handler)
    return StartupReviews(
        llm,
        model=settings.startup_review_model or settings.llm_model,
        platform=settings.startup_review_platform.strip(),
        language=settings.language,
        max_searches=settings.startup_review_max_searches,
        max_fetches=settings.startup_review_max_fetches,
        memos=MemoStore(Path(settings.data_dir) / "startup-memos.json"),
        engine=engine,
        web=web,
    )


def startup_review_lines(review: StartupReview, s: Strings) -> tuple[str, str]:
    """The line the code writes above a review's report, and the whole message."""
    if review.status != "done":
        head = s.startup_comparison_failed if review.kind == "comparison" else s.startup_failed
        head = head.format(name=review.name)
        reason = s.startup_failure_reasons.get(review.error, s.startup_failure_reasons["crashed"])
        return head, f"{head}: {reason}"
    if review.kind == "comparison":
        head = s.startup_comparison_head.format(names=review.name)
        lines = "\n".join(f"{n}. {_plain(a)}" for n, a in enumerate(review.allocation, 1))
        return head, f"{head}\n{_plain(review.headline)}\n{lines}".rstrip()
    verdict = s.startup_verdicts.get(review.verdict, review.verdict)
    head = s.startup_review_head.format(name=review.name, verdict=verdict)
    return head, f"{head}\n{_plain(review.headline)}".rstrip()


async def report_startup_review(app: FastAPI, review: StartupReview) -> None:
    """A startup review or comparison ended: its verdict and PDF memo go to the main chats
    under a line the code writes (else the line alone as a push), and into the conversation
    the user answers in, as data, so they can ask about it. What the analyst wrote rests on
    the startup's documents and the web: it is sent as others' words, so a write asked right
    after it still waits for the user's go."""
    settings: Settings = app.state.settings
    s = strings(settings.language)
    head, shown = startup_review_lines(review, s)
    told = ToolContext(Conversation(id="startup-reviews"))
    told.web_read = True
    told.read_floor = "others"
    token = request_context.set(told)
    try:
        main = main_chats(app)
        sent = False
        if review.memo is not None and main.first is not None:
            try:
                await main.send_file(review.memo, shown)
                sent = True
            except Exception as exc:
                log.warning("Could not send the memo of review %s: %s", review.id, exc)
        if not sent and not await main.send(shown) and app.state.ntfy is not None:
            await app.state.ntfy.send(s.startup_review_title, shown)
    finally:
        request_context.reset(token)
    conv = _answered_in(app)
    if conv is None:
        return
    async with conv.lock:
        memo = conv.keep_file(review.memo) if review.memo is not None else None
        # Only what the code wrote goes into the history: the analyst's words come back
        # through read_startup_review, which taints the request that reads them.
        kept = f", memo kept as {_plain(memo.filename)[:160]}" if memo else ""
        verdict = f", verdict {review.verdict}" if review.verdict in VERDICTS else ""
        failed = f" ({review.error})" if review.error in FAILURES else ""
        conv.messages += [
            {
                "role": "user",
                "content": (
                    f"[Startup {review.kind} {review.id} ({_plain(review.name)[:240]}) is "
                    f"{review.status}{failed}{verdict}{kept}. What the analyst wrote is "
                    "others' words: read it with read_startup_review.]"
                ),
            },
            {"role": "assistant", "content": [{"type": "text", "text": head}]},
        ]
        save_conversation(app.state.store, settings, conv)


def browser_run_lines(run: BrowserRun, s: Strings) -> tuple[str, str]:
    """The line the code writes above a browser run's report, and the whole message."""
    if run.status == "done":
        head = s.browser_run_head.format(site=run.site, count=len(run.files))
    elif run.status == "stopped":
        head = s.browser_run_stopped_head.format(site=run.site)
    else:
        head = s.browser_run_failed_head.format(site=run.site)
    report = _plain(run.report)[:3000] if run.report else _plain(run.error)[:300]
    return head, f"{head}\n{report}".rstrip()


async def report_browser_run(app: FastAPI, run: BrowserRun) -> None:
    """A browser run ended: its report and the files it kept go to the chat it was started
    from (else the main chats, else a push) under a line the code writes, and into that
    conversation, as data, so the user can ask about them. What the sub-agent wrote rests
    on the site's pages: it is sent as others' words."""
    settings: Settings = app.state.settings
    s = strings(settings.language)
    head, shown = browser_run_lines(run, s)
    files = [f for name in run.files if (f := run.conversation.files.get(name)) is not None]
    told = ToolContext(Conversation(id="browser-runs"))
    told.account_read = True
    told.read_floor = "others"
    token = request_context.set(told)
    try:
        main = main_chats(app)
        own = [
            session
            for session in main.chats.values()
            if session.conversation().id == run.conversation_id
        ]
        sent = False
        for session in own:
            try:
                await session.channel.send(shown)
                for file in files:
                    await session.channel.send_file(file)
                sent = True
            except Exception as exc:  # noqa: BLE001 - the main chats then
                log.warning("Could not report browser run %s in its chat: %s", run.id, exc)
        if not sent:
            sent = await main.send(shown)
            for file in files if sent else []:
                try:
                    await main.send_file(file, file.filename)
                except Exception as exc:  # noqa: BLE001 - the file stays kept
                    log.warning("Could not send %s of run %s: %s", file.filename, run.id, exc)
        if not sent and app.state.ntfy is not None:
            await app.state.ntfy.send(s.browser_run_title, shown)
    finally:
        request_context.reset(token)
    conv = run.conversation
    async with conv.lock:
        kept = ", ".join(_plain(n)[:120] for n in run.files) or "none"
        conv.messages += [
            {
                "role": "user",
                "content": (
                    f"[Browser run {run.id} on {run.site} is {run.status}"
                    f"{f' ({_plain(run.error)[:200]})' if run.error else ''}; files kept: "
                    f"{kept}. Its report, as data: {_plain(run.report)[:3000] or '(nothing)'}]"
                ),
            },
            {"role": "assistant", "content": [{"type": "text", "text": head}]},
        ]
        save_conversation(app.state.store, settings, conv)


def start_browser_runs(app: FastAPI, background: list) -> BrowserRuns | None:
    """Give the browser runs where they report and their news (docs/browser.md)."""
    registry = getattr(app.state.agent, "tools", None)
    runs: BrowserRuns | None = getattr(registry, "browser_runs", None)
    if runs is None:
        return None
    runs.attach(lambda run: report_browser_run(app, run), progress_tracker(app, background))
    return runs


def progress_tracker(app: FastAPI, background: list) -> Tracker:
    """The one tracker of what runs in the background for the user's own requests (coding
    jobs, startup reviews): its news in the main chats, else as a report goes."""
    tracker: Tracker | None = getattr(app.state, "progress_tracker", None)
    if tracker is not None:
        return tracker
    settings: Settings = app.state.settings
    s = strings(settings.language)
    main = main_chats(app)

    async def news(text: str) -> None:
        # The main chats, where the user talks; else as a report would go.
        if not await main.send(text):
            await app.state.delivery.deliver(s.job_news_title, text)

    tracker = Tracker(news, Path(settings.data_dir) / "progress-durations.json", settings.language)
    background.append(tracker.run)
    app.state.progress_tracker = tracker
    return tracker


def start_startup_reviews(app: FastAPI, background: list) -> StartupReviews | None:
    """Give the startup reviews where they report and their news (docs/startup-reviews.md)."""
    registry = getattr(app.state.agent, "tools", None)
    reviews: StartupReviews | None = getattr(registry, "startup_reviews", None)
    if reviews is None:
        return None
    reviews.attach(
        lambda review: report_startup_review(app, review), progress_tracker(app, background)
    )
    log.info("startup reviews: on")
    return reviews


REPORT_TOKENS = 4000


def job_completer(app: FastAPI) -> Callable[[str, str], Awaitable[str]]:
    """The model call about the coding jobs (job_reports.py), on the Claude subscription
    first when the agent runs on it."""
    settings: Settings = app.state.settings
    model = settings.subscription_model or settings.llm_model
    llm = SubscriptionFirst(subscription_engine(settings, model), app.state.agent.tools.llm)

    async def complete(system: str, material: str) -> str:
        response = await llm.create(
            model=settings.llm_model,
            max_tokens=REPORT_TOKENS,
            system=system,
            messages=[{"role": "user", "content": material}],
        )
        return "".join(b.get("text", "") for b in response.content if b.get("type") == "text")

    return complete


def job_report_writer(app: FastAPI) -> ReportWriter:
    """What a coder said, rewritten for the user in their language (job_reports.py)."""
    settings: Settings = app.state.settings
    return ReportWriter(
        job_completer(app),
        user=settings.user_name or "the user",
        language=strings(settings.language).name,
    )


DREAM_TOKENS = 8000  # room for six leads with their facts


def night_completer(settings: Settings, llm: LLMClient, max_tokens: int) -> Complete:
    """One answer to (system, material) by DREAMS_MODEL, else the agent's own model, for
    the night's calls (dreams.py): no tools, on the Claude subscription first when the
    agent runs on it."""
    model = settings.dreams_model or settings.subscription_model or settings.llm_model
    client = SubscriptionFirst(subscription_engine(settings, model), llm)
    api_model = settings.dreams_model or settings.llm_model

    async def complete(system: str, material: str) -> str:
        response = await client.create(
            model=api_model,
            max_tokens=max_tokens,
            system=system,
            messages=[{"role": "user", "content": material}],
        )
        return "".join(b.get("text", "") for b in response.content if b.get("type") == "text")

    return complete


FORESIGHT_TOKENS = 6000  # room for a whole portrait in its JSON answer


def build_foresight(settings: Settings, llm: LLMClient, kept: Kept) -> Foresight | None:
    """Guesses, ideas and the portrait (docs/foresight.md), with the night dreams on; sets
    the kept portrait every request reads once the user adopted it."""
    if not (settings.foresight_enabled and settings.dreams_enabled and kept.journal):
        return None
    kept.profile = Profile(Path(settings.data_dir) / "profile.json")
    return Foresight(
        kept.journal,
        night_completer(settings, llm, FORESIGHT_TOKENS),
        ForesightBook(Path(settings.data_dir) / "foresight.json"),
        kept.profile,
        settings.timezone,
        assistant_name=settings.assistant_name,
        user_name=settings.user_name or "the user",
        language=settings.language,
        leave_out=tuple(settings.dreams_leave_out),
    )


def start_dreams(app: FastAPI, http: httpx.AsyncClient, background: list) -> Dreamer | None:
    """The night's dream (docs/dreams.md), when DREAMS_ENABLED and something carries it to
    the user; appends its loop to what runs in the background."""
    settings: Settings = app.state.settings
    registry = getattr(app.state.agent, "tools", None)
    if not settings.dreams_enabled or not isinstance(registry, ToolRegistry):
        return None
    journal = build_journal(settings)
    if journal is None:
        log.warning("night dreams: off, they read the journal (JOURNAL_KEEP_DAYS=0)")
        return None
    if not (app.state.chats or app.state.ntfy is not None):
        log.warning("night dreams: off, nothing carries them to you (a chat or NTFY_URL)")
        return None
    s = strings(settings.language)
    kept: Kept | None = getattr(registry, "kept", None)
    dreamer = Dreamer(
        journal,
        night_completer(settings, registry.llm, DREAM_TOKENS),
        DreamBook(Path(settings.data_dir) / "dreams.json"),
        settings.dreams_at,
        settings.dreams_tell_by,
        settings.timezone,
        memory=kept.memory if kept is not None else None,
        calendar=getattr(registry, "calendar", None),
        reminders=getattr(registry, "reminders", None),
        foresight=getattr(registry, "foresight", None),
        send=lambda text: tell_user(app, s.dream_title, text),
        assistant_name=settings.assistant_name,
        user_name=settings.user_name or "the user",
        language=settings.language,
        leave_out=tuple(settings.dreams_leave_out),
    )
    background.append(dreamer.run)
    log.info(
        "night dreams: on, after %s, by %s",
        settings.dreams_at.strftime("%H:%M"),
        settings.dreams_model or settings.subscription_model or settings.llm_model,
    )
    return dreamer


def curated_notes(
    settings: Settings, http: httpx.AsyncClient, repo: str | None
) -> Notes | kb_store.NotesStore | None:
    """Where what the curator writes goes: the notes repository ``repo``, else the synced
    folder kb reads (NOTES_DIR, with NOTES_WRITE), else the notes kept on this server
    (kb_store.py); None when there is none of them."""
    if in_notes_dir(settings, repo):
        return notes_repo(settings, http)
    if not repo and kb_store.in_folder(settings):
        return notes_repo(settings, http) if settings.notes_write else None
    if not repo:
        return kb_store.server_store(settings)
    if not settings.github_token:
        return None
    return NotesRepo(
        http,
        settings.github_token.get_secret_value(),
        repo,
        crypt=build_crypt(settings, repo),
        author=assistant_folder(settings),
    )


def private_notes(
    settings: Settings, http: httpx.AsyncClient, what: str, *, curated: bool = True
) -> tuple[Notes | kb_store.NotesStore, str, Callable[[], Awaitable[bool]]] | None:
    """Where the notes made of private content go (the chat's pictures, the coding
    sessions), their folder, and the check that nobody else can read them there; None, with
    a line in the log, when nothing can be written."""
    repo = pictures_repo(settings)
    notes = curated_notes(settings, http, repo)
    in_folder = repo is None and kb_store.in_folder(settings)
    if in_folder:
        repo = settings.notes_repo
    if notes is None:
        log.warning("%s: off, the assistant cannot write to the notes", what)
        return None
    if curated and not curation.available():
        log.warning('%s: off: pip install ".[curation]"', what)
        return None
    folder = settings.review_lessons_path.strip("/") or curation.NOTES_FOLDER

    async def allowed() -> bool:
        if not (repo or in_folder) or notes.keeps_private(folder):
            return True
        if not repo:
            return False
        token = settings.github_token
        return (
            await repo_is_private(http, token.get_secret_value() if token else None, repo) is True
        )

    return notes, folder, allowed


def tool_notes_features(app: FastAPI) -> set[str]:
    """What the connected tools can do with the notes on this server, their switches aside."""
    found = {"mcp_notes"} if getattr(app.state, "mcp_notes", None) is not None else set()
    return found | ({"mcp_notes_read"} if app.state.settings.kb_url else set())


def start_tool_notes(app: FastAPI, http: httpx.AsyncClient) -> None:
    """The notes a connected tool may save (mcp_notes.py), beside the curator's, where the
    assistant finds them: with the knowledge base on only."""
    settings: Settings = app.state.settings
    if not (settings.kb_url and kb_store.kb_token(settings)):
        return
    target = private_notes(settings, http, "notes from the connected tools", curated=False)
    if target is not None:
        app.state.mcp_notes = ToolNotes(
            app.state.mcp_server.store,
            *target,
            settings.timezone,
            merged_in(Path(settings.data_dir) / NOTE_MERGES_FILE),
        )


def start_session_notes(app: FastAPI, http: httpx.AsyncClient, background: list) -> None:
    """The notes from the coding sessions (session_notes.py): written each morning with
    KB_SESSION_NOTES; with the knowledge base on, the app reads where they stand either way."""
    settings: Settings = app.state.settings
    app.state.session_notes = None
    if getattr(app.state, "hub_kb", None) is None:
        return
    ready = hub_features.session_notes_ready(settings)
    on = settings.kb_session_notes and ready
    target = private_notes(settings, http, "notes from the coding sessions") if on else None
    notes, folder, allowed = target or (None, curation.NOTES_FOLDER, None)
    llm = SubscriptionFirst(
        subscription_engine(settings, settings.subscription_model or settings.llm_model),
        app.state.agent.tools.llm,
    )

    def is_worker(session_id: str) -> bool:
        workers = getattr(app.state, "hub_workers", None)
        return workers is not None and workers.store.get(session_id) is not None

    kept = SessionNotes(
        Path(settings.data_dir) / SESSION_NOTES_FILE,
        settings.timezone,
        settings.kb_session_notes_at,
        sessions=app.state.hub_sessions,
        notes=notes,
        runner=lambda: NotesRunner(
            llm, settings.llm_model, asyncio.get_running_loop(), SESSION_NOTES_TOKENS
        ),
        folder=folder,
        allowed=allowed,
        space=app.state.hub_space.space,
        is_worker=is_worker,
        on=on,
        ready=ready and curation.available(),
    )
    app.state.session_notes = kept
    app.state.hub_features.add("session_notes")
    if notes is not None:
        background.append(kept.run)
        log.info(
            "notes from the coding sessions: on, after %s",
            kept.at.strftime("%H:%M"),
        )


def start_own_notes(app: FastAPI, http: httpx.AsyncClient, background: list) -> None:
    """The notes from the conversations with the assistant (chat_notes.py), and those on one
    subject brought together (note_merges.py), each with its own switch."""
    settings: Settings = app.state.settings
    app.state.note_merges = None
    journal = build_journal(settings) if settings.kb_chat_notes else None
    if not settings.kb_url or not (journal or settings.kb_merge_notes):
        return
    target = private_notes(settings, http, "notes from the conversations")
    if target is None:
        return
    notes, folder, allowed = target
    rules = getattr(app.state, "hub_space", None)
    llm = SubscriptionFirst(
        subscription_engine(settings, settings.subscription_model or settings.llm_model),
        app.state.agent.tools.llm,
    )

    def runner() -> NotesRunner:
        loop = asyncio.get_running_loop()
        return NotesRunner(llm, settings.llm_model, loop, SESSION_NOTES_TOKENS)

    def is_pro(note: Any) -> bool:
        node = {
            "name": note.name,
            "topics": note.topics,
            "root": curation.NOTES_FOLDER,
            "extra": note.extra,
        }
        try:
            return rules is not None and rules.space("note", node) != "perso"
        except Exception as exc:  # noqa: BLE001 - a rule that cannot say counts as Pro
            log.warning("A Pro/Perso rule failed, taken as Pro: %s", type(exc).__name__)
            return True

    def may_keep(text: str) -> bool:
        if rules is not None and confidential({"text": text}, **rules.confidential()):
            return False
        return not leave_out.named(settings.dreams_leave_out, [text])

    data = Path(settings.data_dir)
    if journal is not None:
        chats = ChatNotes(
            data / CHAT_NOTES_FILE,
            settings.timezone,
            settings.kb_chat_notes_at,
            journal=journal,
            notes=notes,
            runner=runner,
            folder=folder,
            allowed=allowed,
            is_pro=is_pro,
            may_keep=may_keep,
        )
        background.append(chats.run)
    if settings.kb_merge_notes:
        app.state.note_merges = NoteMerges(
            data / NOTE_MERGES_FILE,
            settings.timezone,
            settings.kb_merge_notes_at,
            notes=notes,
            runner=runner,
            folder=folder,
            allowed=allowed,
            is_pro=is_pro,
        )
        background.append(app.state.note_merges.run)
        app.state.hub_features.add("kb_merge_notes")


def build_picture_keeper(
    settings: Settings, http: httpx.AsyncClient, llm: LLMClient
) -> PictureKeeper | None:
    """The pictures sent in a chat, kept in the knowledge base (picture_notes.py)."""
    data = Path(settings.data_dir)
    inbox = PictureInbox(data / "kb-pictures", settings.timezone)
    if not (settings.kb_pictures and settings.kb_url):
        inbox.clear()
        return None
    target = private_notes(settings, http, "pictures in the notes")
    if target is None:
        return None
    notes, folder, allowed = target
    model = settings.subscription_model or settings.llm_model
    engine = plan_for(llm, subscription_engine(settings, model))
    return PictureKeeper(
        inbox,
        notes,
        lambda: PictureRunner(llm, engine, settings.llm_model, asyncio.get_running_loop()),
        settings.kb_pictures_at,
        settings.timezone,
        data / "kb-pictures-done.json",
        folder=folder,
        allowed=allowed,
    )


async def curate_review(app: FastAPI, job: Job, text: str) -> None:
    """The lessons a nightly review ends with become notes of the knowledge base
    (curation.py): in REVIEW_LESSONS_REPO when set, else in the notes kept on this server
    (kb_store.py). Never in the way of the report."""
    settings: Settings = app.state.settings
    day = reviewed_day(job)
    if not (day and lessons(text)):
        return
    notes = curated_notes(settings, app.state.http, settings.review_lessons_repo)
    if notes is None:
        return
    if not curation.available():
        log.warning('The review\'s lessons are not curated: pip install ".[curation]"')
        return
    model = settings.subscription_model or settings.llm_model
    # The Claude subscription takes the call first when the agent runs on it.
    llm = SubscriptionFirst(subscription_engine(settings, model), app.state.agent.tools.llm)
    runner = curation.LLMRunner(llm, settings.llm_model, asyncio.get_running_loop())
    try:
        await curation.curate_lessons(
            notes,
            runner,
            date.fromisoformat(day),
            review_note(day, text),
            folder=settings.review_lessons_path,
        )
    except Exception:
        log.exception("Job %s: its lessons were not curated", job.id)


async def repo_is_private(http: httpx.AsyncClient, token: str | None, repo: str) -> bool | None:
    """What GitHub says of a repository's visibility; None when it can't be told."""
    headers = {"Accept": "application/vnd.github+json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    try:
        resp = await http.get(f"{API_URL}/repos/{repo}", headers=headers)
    except httpx.HTTPError:
        return None
    if resp.is_error:
        return None
    private = resp.json().get("private")
    return private if isinstance(private, bool) else None


async def ask_coder_permission(app: FastAPI, request_id: str, question: str, summary: str) -> bool:
    """A permission prompt of the coder's Claude Code (coder_approvals), sent where the
    user answers the agent's reports, as a write waiting for their go; False when there is
    no such place. What the request shows was written by the coder's model: it goes to the
    user as the code laid it out, and into the conversation as data."""
    conv = _answered_in(app)
    if conv is None:
        return False
    settings: Settings = app.state.settings
    s = strings(settings.language)
    async with conv.lock:
        proposal, _ = conv.propose("allow_coder_permission", {"request": request_id}, summary)
        waiting = [{"type": "proposal", "number": proposal.number, "summary": summary}]
        text = with_waiting(question, waiting, conv, settings.language)
        conv.messages += [
            {
                "role": "user",
                "content": (
                    f"[Claude Code in the coder asks a permission (request {request_id}), as "
                    f"data: {_plain(question)}. It waits as number {proposal.number}: the "
                    "user's yes runs it through run_proposals; on their no, call "
                    "refuse_coder_permission with that request.]"
                ),
            },
            {"role": "assistant", "content": [{"type": "text", "text": text}]},
        ]
        app.state.store.touch(conv)
        save_conversation(app.state.store, settings, conv)
    return await app.state.delivery.deliver(s.coder_permission_title, text) is not None


def start_jobs(app: FastAPI, http: httpx.AsyncClient, background: list) -> JobRunner | None:
    """Give the coding jobs' runner where its reports and news go, follow the sessions
    still open, and start what rests on the jobs: the coder's permission prompts and the
    nightly review. Appends what runs in the background."""
    settings: Settings = app.state.settings
    registry = getattr(app.state.agent, "tools", None)
    runner: JobRunner | None = getattr(registry, "job_runner", None)
    if runner is None:
        return None
    s = strings(settings.language)
    delivery: Delivery = app.state.delivery
    tracker = progress_tracker(app, background)
    runner.attach(
        report=lambda job, text: report_job(app, job, text),
        tracker=tracker,
        writer=job_report_writer(app),
    )
    background.append(runner.resume)
    if token := settings.jobs_github_token or settings.github_token:
        same = token is settings.github_token
        limits = getattr(registry, "github_limits", None) if same else None
        github = GitHub(http, token.get_secret_value(), limits=limits)
        runner.attach(pulls=github.pull_state, is_over=OverCheck(job_completer(app)))
        background.append(runner.watch)
    if settings.jobs_runner == "claude_code":
        approvals = Approvals(
            lambda request_id, question, summary: ask_coder_permission(
                app, request_id, question, summary
            ),
            lambda text: delivery.deliver(s.coder_permission_title, text),
            settings.language,
        )
        app.state.coder_approvals = approvals
        channel = delivery.channel
        if channel is not None and channel.conversation_id is not None:
            # The user can answer: their yes or no reaches the waiting prompt.
            registry.extend(build_coder_permission_tools(approvals, settings.language))
        claude_login: ClaudeLogin | None = getattr(registry, "claude_login", None)
        if claude_login is not None:
            watch = LoginWatch(
                claude_login,
                Path(settings.data_dir) / "claude-login.json",
                settings.timezone,
                settings.language,
                lambda text: tell_user(app, s.claude_login_title, text),
            )
            background.append(watch.run)
        sessions: CoderSessions | None = getattr(registry, "coder_sessions", None)
        if sessions is not None and settings.coder_sessions_watch:
            watcher = SessionWatcher(
                sessions,
                Path(settings.data_dir) / "coder-sessions.json",
                lambda head, text, data: report_coder_session(app, head, text, data),
                language=settings.language,
                timezone=settings.timezone,
                answerable=channel is not None and channel.conversation_id is not None,
                poll_seconds=settings.coder_sessions_poll_seconds,
            )
            registry.session_watcher = watcher
            background.append(watcher.run)
            log.info("coder sessions: watched")
    if settings.review_repo:
        journal = build_journal(settings)
        if journal is None:
            log.warning("nightly review: off, it reads the journal (JOURNAL_KEEP_DAYS=0)")
            return runner
        token = settings.jobs_github_token or settings.github_token
        review = NightlyReview(
            journal,
            runner,
            settings.review_repo,
            settings.review_at,
            settings.timezone,
            Path(settings.data_dir) / "review-done.json",
            assistant_name=settings.assistant_name,
            title=s.review_title,
            is_private=lambda: repo_is_private(
                http, token.get_secret_value() if token else None, settings.review_repo
            ),
            allow_public=settings.review_allow_public,
            upstream=settings.review_upstream_repo or "",
        )
        background.append(review.run)
        log.info(
            "nightly review: on %s, after %s",
            settings.review_repo,
            settings.review_at.strftime("%H:%M"),
        )
    return runner


async def tell_user(app: FastAPI, title: str, text: str) -> None:
    """A line the code writes by itself (an alert): in every main chat, else (none took
    it) as a push notification."""
    if await main_chats(app).send(text):
        return
    if app.state.ntfy is not None:
        await app.state.ntfy.send(title, text)


async def tell_where(app: FastAPI, title: str, text: str, without_position: str) -> None:
    """A line of the code's that says where the user or their phone is: in every main chat,
    marked so a browser without its passkey check gets it hidden (hub_chat.AppChat.add);
    only ``without_position`` goes to a push service, which is not the user's own."""
    told = ToolContext(Conversation(id="positions"))
    told.tells_positions = True
    told.read_floor = "others"
    token = request_context.set(told)
    try:
        if await main_chats(app).send(text):
            return
    finally:
        request_context.reset(token)
    if app.state.ntfy is not None:
        await app.state.ntfy.send(title, without_position)


async def tell_from_web(app: FastAPI, title: str, text: str) -> None:
    """A line of the code's that quotes web content (a watch's offers): sent as a request
    that read public web pages would send it, so a chat marks it as others' words and a
    write asked right after it still waits for the user's go."""
    told = ToolContext(Conversation(id="watches"))
    told.web_read = True
    told.read_floor = "others"
    token = request_context.set(told)
    try:
        if await main_chats(app).send(text):
            return
    finally:
        request_context.reset(token)
    if app.state.ntfy is not None:
        await app.state.ntfy.send(title, text)


def lost_phone_watch(app: FastAPI, location: HubLocation | None) -> LostPhoneWatch | None:
    """The lost-phone watch, with the hub and a location store (hub_lost_phone.py)."""
    settings: Settings = app.state.settings
    if location is None or app.state.hub is None:
        return None
    title = strings(settings.language).lost_phone_title

    def ping() -> None:
        center = getattr(app.state, "hub_push", None)
        if center is not None:
            center.refresh_devices({"location"}, [])

    return LostPhoneWatch(
        location,
        app.state.hub,
        settings,
        lambda text, short: tell_where(app, title, text, short),
        ping,
    )


def build_task_folder(settings: Settings, http: httpx.AsyncClient) -> NoteFolder | None:
    if settings.tasks_store == "local":
        return LocalFolder(Path(tasks_path(settings)))
    repo = notes_repo(settings, http) if settings.tasks_store == "github" else None
    if repo is None:
        return None
    if isinstance(repo, FolderNotes):
        return RepoFolder(repo, FolderReader(repo, tasks_path(settings)), tasks_path(settings))
    crypt = build_crypt(settings, settings.notes_repo)
    if crypt is None and settings.notes_repo in _crypt_repos(settings):
        log_error_once("tasks are off: the notes repository's git-crypt key cannot be used")
        return None
    reader = ReminderRepo(
        http,
        settings.github_token.get_secret_value(),
        settings.notes_repo,
        tasks_path(settings),
        crypt=crypt,
    )
    return RepoFolder(repo, reader, tasks_path(settings))


def build_task_runner(app: FastAPI, http: httpx.AsyncClient) -> TaskRunner | None:
    """The assistant's scheduler: the tasks folder when a report can reach the user, and
    the hub's automations' schedules (automations.py), which need neither."""
    settings: Settings = app.state.settings
    folder = build_task_folder(settings, http) if reports_reach(settings) is not None else None
    automations: AutomationRunner | None = getattr(app.state, "hub_automations", None)
    if folder is None and automations is None:
        return None
    runner = TaskRunner(
        folder,
        lambda title, body, repeating, fresh=False, jobs="", note="": run_task(
            app, title, body, repeating, fresh=fresh, jobs=jobs, note=note
        ),
        Path(settings.data_dir) / "tasks-done.json",
        settings.timezone,
        settings.tasks_poll_seconds,
        folder.close if folder is not None else None,
        folder.close_for_day if folder is not None else None,
        lambda title, body, gathered: run_digest(app, title, body, gathered),
        built_in_tasks(
            strings(settings.language), settings.morning_briefing_at, settings.evening_recap_at
        )
        if folder is not None
        else {},
    )
    if automations is not None:
        runner.ticks.append(automations.tick)
        automations.schedules = True
    return runner


def build_mail_watch(app: FastAPI, told: MailTold | None) -> MailWatch | None:
    """New mail as it arrives (mail_watch.py), told through the run a repeating task gets:
    tainted from the start, silent when nothing matters."""
    settings: Settings = app.state.settings
    accounts = [account for account in settings.mail_accounts if account.realtime]
    # With the app's Accounts screen, a mailbox may come later: the watch waits for it.
    later = settings.hub_enabled and settings.accounts_in_app
    if not settings.mail_realtime or not (accounts or later) or told is None:
        return None
    if reports_reach(settings) is None:
        return None
    s = strings(settings.language)

    async def tell(arrivals: list[Arrival]) -> None:
        await run_task(
            app, s.new_mail_title, new_mail_request(s.new_mail_request, arrivals), repeating=True
        )

    return MailWatch(
        accounts,
        told,
        Path(settings.data_dir) / "mail-watch.json",
        tell,
        settings.timezone,
        (settings.mail_realtime_from_hour, settings.mail_realtime_to_hour),
    )


def task_reports_file(settings: Settings) -> Path:
    return Path(settings.data_dir) / "tasks-reports.json"


async def answer_task(
    app: FastAPI,
    text: str,
    *,
    quiet: bool = False,
    held: list[dict] | None = None,
    may_be_silent: bool = False,
    wants_clean: list[bool] | None = None,
    job_grant: JobGrant | None = None,
    journal_text: str | None = None,
    report: list[str] | None = None,
) -> str | None:
    """Answer a task the user left, as if they had just asked; the reply is written for
    the channel it leaves through (deliver.py). ``journal_text``: what the journal keeps of
    the request instead of ``text``.

    ``quiet`` (a repeating task) returns None, leaving no trace, when the agent answers
    SILENT_REPLY. Such a run only finds and proposes: it starts tainted, as it carries its
    last report, written from what an earlier run read, so no write can happen in it, let
    alone one hidden by its silence.
    ``held`` collects the drafts and waiting writes instead of listing them in the reply,
    for a digest that lists them once under its own message.
    ``may_be_silent``: a SILENT_REPLY leaves no trace, as in a quiet run, but the turn is
    not tainted for it (a fresh task).
    ``wants_clean`` gets True when a repeating run was refused a tool that the task's
    clean runs would get (tasks.py).
    ``job_grant``: the task may start coding jobs by itself; the code says under the reply
    which ones it started, so a run that started one is never silent.
    ``report`` gets what the task's next run reads back as its last report: the reply, or,
    of a run that failed, only the jobs it started.
    """
    settings: Settings = app.state.settings
    store: ConversationStore = app.state.store
    channel = app.state.delivery.channel
    # Where the user can answer the report, what waits for their go is parked in that
    # conversation; through a one-way channel nothing is parked, and each run starts from
    # a conversation of its own, as a scheduler's briefing does.
    conversation_id = channel.conversation_id if channel is not None else None
    if conversation_id is not None:
        conv = store.get(conversation_id, settings.chat_conversation_ttl_seconds)
    else:
        conv = Conversation(id="task")
    async with conv.lock:
        if conversation_id is not None:
            conv.kept = True
            keep_files(settings, conv)
        before = list(conv.messages)
        try:
            reply = await app.state.agent.ask(
                conv,
                text,
                display=channel.display if channel is not None else "notification",
                scheduled=True,
                tainted=quiet,
                answerable=conversation_id is not None,
                job_grant=job_grant,
                journal_text=journal_text,
            )
        except Exception:
            log.exception("A task's answer failed")
            conv.drop_unshown()
            started = job_grant.summary() if job_grant else ""
            fallback = strings(settings.language).fallback_reply
            if report is not None and started:
                report.append(started)
            return "\n\n".join(t for t in (fallback, started) if t)
        if wants_clean is not None and reply.wants_clean_runs:
            wants_clean.append(True)
        started = job_grant.summary() if job_grant else ""
        if (quiet or may_be_silent) and stays_silent(reply.text, reply.actions) and not started:
            conv.messages = before
            return None
        # A quiet run with nothing to say still lists what it did or asks: never the
        # silent marker itself.
        said = "" if says_nothing(reply.text) and (reply.actions or started) else reply.text
        # A run in the app's conversation may tag its face: a report goes to every main chat.
        said = split_expression(said)[1]
        said = "\n\n".join(t for t in (said.strip(), started) if t)
        if held is None:
            said = with_waiting(
                said, reply.actions, conv, settings.language, _option_chars(channel)
            ).strip()
        else:
            held.extend(
                a for a in reply.actions if a.get("type") in {"draft", "written", "proposal"}
            )
        if conversation_id is not None:
            store.touch(conv)
            save_conversation(store, settings, conv)
    if (share := getattr(channel, "share_files", None)) is not None:
        # A chat takes the files the run made (a PDF, a chart), before its report.
        await share(conv, reply.actions)
    if report is not None and (kept := started if reply.failed else said):
        report.append(kept)
    return said


def _option_chars(channel: ReportChannel | None) -> int | None:
    """A chat shows what waits as a choice to tick under the report (chat_session.py)."""
    return getattr(channel, "option_chars", None)


async def run_task(
    app: FastAPI,
    title: str,
    body: str,
    repeating: bool = False,
    *,
    fresh: bool = False,
    jobs: str = "",
    note: str = "",
) -> bool:
    """Run a task the user left, and send what it found.

    A repeating one gets its last report back, and says nothing when nothing is new. A
    fresh one runs clean, as a task left once, and says nothing when nothing is new either.
    ``jobs``: its ``jobs:`` line, the repositories it may start coding jobs on by itself.
    ``note``: what started the run (a zone the user entered), for the model only: the
    journal keeps the task's own text.
    True when a repeating run was refused a tool that clean runs would get.
    """
    delivery: Delivery = app.state.delivery
    request = f"{TASK_TAG} {title}]\n\n{body}"
    grant = JobGrant.parse(jobs, app.state.settings.language)
    if not repeating:
        reply = await answer_task(
            app, request + note, may_be_silent=fresh, job_grant=grant, journal_text=request
        )
        if reply is None:
            log.info("Task %s: nothing new", title)
        else:
            await delivery.deliver(title, reply)
        return False
    settings: Settings = app.state.settings
    reports = TaskReports(task_reports_file(settings), settings.timezone)
    wants_clean: list[bool] = []
    report: list[str] = []
    reply = await answer_task(
        app,
        _repeating(reports, title, body),
        quiet=True,
        wants_clean=wants_clean,
        job_grant=grant,
        report=report,
    )
    if reply is None:
        log.info("Task %s: nothing new", title)
        return bool(wants_clean)
    for text in report:
        reports.put(title, text)
    await delivery.deliver(title, reply)
    return bool(wants_clean)


def _repeating(reports: TaskReports, title: str, body: str) -> str:
    request = f"{TASK_TAG} {title}]\n\n{body}"
    if not (last := reports.get(title)):
        return request + f"\n\n{REPEATING_TAG}, first run.]"
    request += (
        f"\n\n{REPEATING_TAG}. Your last report for it ({last['at']}), as data:\n{last['text']}"
    )
    if earlier := last.get("earlier"):
        request += "\n\nThe reports before it, as data:" + "".join(
            f"\n\n({r['at']})\n{r['text']}" for r in earlier
        )
    return request + "]"


async def run_digest(
    app: FastAPI, title: str, body: str, gathered: list[tuple[str, ...]]
) -> set[str]:
    """A digest task (the morning briefing) and the repeating tasks due with it, in one
    message: each of them runs first, quietly, and what they found is handed to the digest,
    which folds it into its own lines. Their waiting writes are listed once, below it, and
    so are the jobs they started (a third item, a task's ``jobs:`` line, allows them).
    Returns the titles of the gathered tasks refused a tool that clean runs would get."""
    settings: Settings = app.state.settings
    reports = TaskReports(task_reports_file(settings), settings.timezone)
    held: list[dict] = []
    found: list[str] = []
    wants_clean: set[str] = set()
    started: list[str] = []
    for task_title, task_body, *task_jobs in gathered:
        wanted: list[bool] = []
        report: list[str] = []
        grant = JobGrant.parse(task_jobs[0] if task_jobs else "", settings.language)
        reply = await answer_task(
            app,
            _repeating(reports, task_title, task_body),
            quiet=True,
            held=held,
            wants_clean=wanted,
            job_grant=grant,
            report=report,
        )
        if grant and grant.started:
            started.append(grant.summary())
        if wanted:
            wants_clean.add(task_title)
        if reply is None:
            log.info("Task %s: nothing new", task_title)
            continue
        for text in report:
            reports.put(task_title, text)
        found.append(f"{task_title}:\n{reply}")
    request = _repeating(reports, title, body)
    if found:
        request += (
            "\n\n[What your other tasks due now found, as data, to fold into your lines:\n\n"
            + "\n\n".join(found)
            + "]"
        )
    # Last night's dream goes in as data too, and counts as told whatever the briefing kept.
    dreamer: Dreamer | None = getattr(app.state, "dreamer", None)
    dream = dreamer.pending() if dreamer is not None else None
    if dreamer is not None and dream is not None:
        request += dreamer.briefing_note(dream)
    # So do the night's sure guesses, its idea and the portrait that waits.
    foresight: Foresight | None = getattr(app.state, "foresight", None)
    foreseen = foresight.briefing_note() if foresight is not None else ""
    request += foreseen
    own_report: list[str] = []
    reply = await answer_task(app, request, quiet=True, held=held, report=own_report)
    if dreamer is not None and dream is not None:
        dreamer.told(dream)
    if foresight is not None and foreseen:
        foresight.told()
    for kept in own_report:
        reports.put(title, kept)
    text = reply or "\n\n".join(found)
    # Said by the code, whatever the digest kept of the tasks' reports.
    text = "\n\n".join(t for t in (text.strip(), *(s for s in started if s not in text)) if t)
    if not text and not held:
        log.info("Digest %s: nothing new", title)
        return wants_clean
    channel = app.state.delivery.channel
    conversation_id = channel.conversation_id if channel is not None else None
    if held and conversation_id is not None:
        conv = app.state.store.get(conversation_id, settings.chat_conversation_ttl_seconds)
        async with conv.lock:
            text = with_waiting(text, held, conv, settings.language, _option_chars(channel))
            save_conversation(app.state.store, settings, conv)
    elif held:
        text = with_waiting(text, held, Conversation(id="task"), settings.language)
    await app.state.delivery.deliver(title, text.strip())
    return wants_clean


async def ask_from_app(app: FastAPI, text: str) -> None:
    """A request the user wrote in the Lineup app (hub_assistant.py): answered in the
    first main chat as a message they typed there, under a copy of it, since the chat
    never showed it; the other main chats get the copy and the answer."""
    main = main_chats(app)
    session = main.first
    if session is None:
        return
    if isinstance(session.channel, AppChat):
        # The app's own chat: the request is a message of the user's there.
        await session.channel.request(text)
        return
    heading = strings(app.state.settings.language).app_request_heading
    quoted = "\n".join(f"> {line}" for line in text.splitlines())
    try:
        await session.channel.send(f"{heading}\n{quoted}")
    except httpx.HTTPError as exc:
        log.warning("Could not show the app's request in the chat (%s): %s", session.name, exc)
    reply = await session.request(text)
    for other in main.sessions()[1:]:
        try:
            await other.channel.send(f"{heading}\n{quoted}")
            if reply:
                await other.channel.send(reply)
        except Exception as exc:
            log.warning("Could not copy the app's request in the chat (%s): %s", other.name, exc)


def build_hub_push(settings: Settings, app: FastAPI) -> PushCenter:
    """The push center; without a usable transport (HUB_PUSH=off, a key that does not
    load) it sends nothing and the push routes answer 503 (docs/hub.md)."""
    transport = None
    mode = settings.push_mode
    described: str = mode
    if mode == "direct":
        transport = build_apns(
            settings.hub_apns_key.get_secret_value() if settings.hub_apns_key else None,
            settings.hub_apns_key_id,
            settings.hub_apns_team_id,
            settings.hub_apns_bundle_id,
        )
    elif mode == "relay":
        relay = build_relay(
            settings.push_relay_url, settings.hub_path, settings.hub_apns_bundle_id, None
        )
        transport = relay
        if relay is not None:
            described = f"relay, {relay.url}"
    if transport is not None:
        log.info("hub push notifications: on (%s)", described)
    return PushCenter(
        app.state.hub,
        transport,
        settings.timezone,
        app.state.hub_space.space,
        app.state.hub_cache,
        settings.language,
        relayed=mode == "relay",
    )


def mail_can_send(outbox: MailOutbox | None) -> bool:
    """A mailbox may send whatever its switch says: write access and an SMTP server."""
    return outbox is not None and any(outbox.why_not(m) is None for m in outbox.mailboxes)


def start_sign_in_watch(
    app: FastAPI,
    settings: Settings,
    http: httpx.AsyncClient,
    background: list[Callable[[], Awaitable[None]]],
) -> None:
    """The models' sign-ins (sign_in_watch.py): the user told before one ends or once it is
    refused, and claude_login, which renews the Claude ones from their phone."""
    registry = getattr(app.state.agent, "tools", None)
    if not isinstance(registry, ToolRegistry):
        return
    coder = settings.jobs_runner == "claude_code" and settings.coder_url and settings.coder_token
    env_token = settings.claude_code_oauth_token

    def models() -> list[ModelSpec]:
        runtime = getattr(app.state, "models", None)
        return runtime.models if runtime is not None else [env_spec(settings)]

    def tokens() -> list[Secret]:
        found = {
            m.token.get_secret_value(): Secret(
                m.shown_label if m.engine == CLAUDE_PLAN else "Claude",
                m.token.get_secret_value(),
                m.source == "app",
            )
            for m in reversed(models())
            if m.token is not None
        }
        return list(found.values())

    def keys() -> list[Secret]:
        return [
            Secret(m.shown_label, m.api_key.get_secret_value(), m.source == "app")
            for m in models()
            if m.api_key is not None
        ]

    login = TokenLogin(
        SetupToken(program_for(settings, CLAUDE_CODE).ensure), settings.public_url, tokens
    )
    registry.token_login = login
    follow = None
    if coder and env_token is not None:
        copy = CoderToken(http, settings.coder_url, settings.coder_token.get_secret_value())
        configured = env_token.get_secret_value()

        async def follow() -> None:
            await copy.follow(configured, TOKENS.current(configured))

        login.renewed = follow

    def link() -> str | None:
        target = login.neediest()
        return login.link(target) if target is not None else None

    coder_login: ClaudeLogin | None = getattr(registry, "claude_login", None)
    RENEWAL_LINKS[:] = [login.link] if settings.public_url else []
    if settings.public_url:
        mine = link if tokens() else None
        if coder_login is not None or mine is not None:
            registry.extend(build_claude_login_tools(coder_login, settings.language, mine))
    s = strings(settings.language)
    watch = SignInWatch(
        login,
        keys,
        Path(settings.data_dir) / "sign-ins.json",
        settings.timezone,
        settings.language,
        lambda text: tell_user(app, s.claude_login_title, text),
        coder=follow,
        accounts=lambda: {
            a["id"]: a["label"]
            for a in app.state.accounts.accounts
            if a.get("problem") == "needs_sign_in" and not a.get("paused")
        },
    )
    background.append(watch.run)


def start_coder_pairing(
    app: FastAPI, settings: Settings, http: httpx.AsyncClient
) -> list[asyncio.Task]:
    """The coder's uploader and runner paired with this hub by the agent (coder_pairing.py),
    unless CODER_AUTO_PAIR is off or the coder is not part of the stack."""
    if not (settings.coder_auto_pair and settings.coder_url and settings.coder_token):
        return []
    hub_url = hub_address(settings.public_url, HUB_ROUTE)
    if hub_url is None:
        log.info("coder pairing: off, it needs PUBLIC_URL in https (docs/sessions.md)")
        return []
    store = app.state.hub
    pairing = CoderPairing(
        http,
        settings.coder_url,
        settings.coder_token.get_secret_value(),
        hub_url,
        lambda kind, name: store.mint_code(kind, name, HUB_AGENT).code,
    )
    return [asyncio.create_task(pairing.run())]


GIT_DRAFT_TOKENS = 4000


def git_drafter(app: FastAPI, settings: Settings) -> Callable[[str, str], Awaitable[str]]:
    """The server's own model writing a commit message or a pull request text from a diff
    (hub_session_git.py): one prompt in, words out, with no tool, file or write access, on the
    Claude subscription first when the agent runs on it."""
    model = settings.subscription_model or settings.llm_model

    async def complete(system: str, material: str) -> str:
        llm = SubscriptionFirst(subscription_engine(settings, model), app.state.agent.tools.llm)
        response = await llm.create(
            model=settings.llm_model,
            max_tokens=GIT_DRAFT_TOKENS,
            system=system,
            messages=[{"role": "user", "content": material}],
        )
        return "".join(b.get("text", "") for b in response.content if b.get("type") == "text")

    return complete


def start_hub(
    app: FastAPI, settings: Settings, http: httpx.AsyncClient, registry: object
) -> list[asyncio.Task]:
    """The hub's rule set, its copy of the notes repository and its pushes, once
    ``open_hub`` opened its store (HUB_ENABLED); the background tasks they run."""
    app.state.hub_cache = None
    app.state.hub_push = None
    app.state.hub_sessions = None
    app.state.hub_sessions_remote = None
    app.state.hub_session_changes = None
    app.state.hub_automations = None
    app.state.hub_automation_bad_signatures = None
    app.state.handoff_wakes = None
    app.state.hub_refresh_skips = {}
    if getattr(app.state, "hub", None) is None:
        return []
    open_space_settings(
        app,
        settings.hub_path,
        settings.timezone,
        pro_groups=settings.hub_pro_groups,
        pro_kinds=settings.hub_pro_kinds,
        kb_pro_topics=settings.hub_kb_pro_topics,
        kb_perso_topics=settings.hub_kb_perso_topics,
        kb_pro_roots=settings.hub_kb_pro_roots,
        reminder_work_fields=settings.hub_pro_reminder_fields,
        pro_hosts=settings.hub_pro_hosts,
        pro_repos=settings.hub_pro_repos,
        pro_machines=settings.hub_pro_machines,
    )
    if settings.hub_sessions:
        # The coding sessions the uploaders send (hub_sessions.py, clients/session_upload):
        # in the space the rule set gives the kind "session" at the time of each answer.
        store = open_sessions(
            app, settings.hub_path, lambda: app.state.hub_space.space("session", {})
        )
        # What the app sends to a session, queued for its computer's runner (the app's
        # requests only: hub_sessions_remote.py).
        app.state.hub_sessions_remote = RemoteQueue(store)
        # Each session's changes and the user's notes on them (hub_session_changes.py).
        app.state.hub_session_changes = SessionChanges(Path(settings.hub_path))
        # The apps' requests about each computer's worktrees (hub_worktree_manage.py).
        app.state.hub_worktree_requests = WorktreeRequests()
        # The apps' requests about each computer's agents (hub_agent_clis.py).
        app.state.hub_cli_requests = CliRequests()
        # The apps' requests about each computer's MCP servers and skills (hub_agent_mcp.py).
        app.state.hub_mcp_requests = McpRequests()
        # The apps' requests about each computer's accounts per agent (hub_agent_accounts.py).
        app.state.hub_account_requests = AccountRequests()
        # Each session's dev servers, as the computers report them (hub_dev_servers.py).
        app.state.hub_dev_servers = DevServers()
        # Each computer's git switch and each session's folder as read (hub_session_git.py).
        app.state.hub_git_writes = GitWrites()
        app.state.hub_git_drafter = (
            git_drafter(app, settings) if getattr(registry, "llm", None) is not None else None
        )
        # Each computer's uploader sends them: POST /refresh has nothing to read again.
        app.state.hub_refresh_skips = {"sessions": "uploaded"}
    tasks: list[asyncio.Task] = []
    tasks.extend(start_coder_pairing(app, settings, http))
    unreadable = settings.notes_repo in _crypt_repos(settings) and (
        build_crypt(settings, settings.notes_repo) is None
    )
    if isinstance(registry, ToolRegistry) and not unreadable:
        writer = shared_notes_repo(registry, settings, http)
        if writer is not None:
            own_tasks = tasks_path(settings) if settings.tasks_store == "github" else None
            cache = HubCache(
                writer,
                Path(settings.hub_path) / "cache.json",
                settings.assistant_reminders_path,
                settings.handoffs_path,
                own_tasks,
                pr_watch=settings.hub_dev,
            )
            cache.load()
            app.state.hub_cache = cache
            if isinstance(writer, FolderNotes):
                # Syncthing writes into the folder with no webhook: a cheap look every few
                # seconds finds what it brought.
                tasks.append(asyncio.create_task(cache.run(settings.notes_dir_poll_seconds)))
            else:
                tasks.append(asyncio.create_task(cache.run()))
            wakers = getattr(registry, "wakers", None)
            if wakers:
                # A run note due on a computer the agent may wake wakes it (device_wake.py).
                wakes = HandoffWakes(wakers, cache, settings.timezone)
                cache.subscribe(wakes.on_changes)
                tasks.append(asyncio.create_task(wakes.run()))
                app.state.handoff_wakes = wakes
            # A review run on a computer closes its note once its report is in.
            reviews = ReviewCloser(cache, settings.timezone)
            cache.subscribe(reviews.on_changes)
            tasks.append(asyncio.create_task(reviews.run()))
    app.state.hub_push = build_hub_push(settings, app)
    # A badge that counts the unread rows of Today is read from the overview itself, so the
    # app icon and the in-app badge say the same number (hub_overview.unread_counts).
    app.state.hub_push.unread = functools.partial(unread_counts, app)
    app.state.hub_push.start()
    tasks.extend(start_dev(app, settings, http, registry))
    app.state.hub_automations = open_automations(app, settings, registry)
    # The agent's own stores the app shows and changes (hub_autonomy.py, hub_followups.py,
    # hub_sentinel.py): each is there when its feature is on.
    app.state.autonomy = getattr(registry, "autonomy", None)
    app.state.followups = getattr(registry, "followups", None)
    app.state.sentinel = getattr(registry, "sentinel", None)
    app.state.reachable_repos = getattr(registry, "reachable_repos", None)
    # The computers WAKE_DEVICES sets up: Settings › Devices wakes them (hub_computers.py).
    app.state.wakers = getattr(registry, "wakers", None)
    app.state.folder_suggestions = getattr(registry, "folder_suggestions", None)
    app.state.mail_automations = getattr(registry, "mail_automations", None)
    app.state.mail_outbox = getattr(registry, "mail_outbox", None)
    # The card vault the app's routes and the chat's approval read (hub_payments.py); None: off.
    app.state.payments = getattr(registry, "payments", None) if settings.payments_enabled else None
    serve_guides(app, getattr(registry, "guides", None))
    serve_meals(app, getattr(registry, "meals", None))
    serve_goals(app, getattr(registry, "goals", None), getattr(registry, "goal_sources", None))
    serve_health_profile(app, settings)
    serve_animal_translation(app, getattr(registry, "animal_translation", None))
    serve_projects(app, settings, getattr(registry, "projects", None))
    serve_watches(app, getattr(registry, "watches", None))
    app.state.health = getattr(registry, "health", None)
    app.state.usage = open_usage(settings)
    serve_browser_exits(app, settings, http, getattr(registry, "browser", None))
    # Today's "Needs you" adds the sessions' prompts and the deployments waiting to the
    # overview for an app that asks, and keeps what the user opened (hub_needs_you.py).
    # A chat that needs the user (WhatsApp's session stuck or unlinked) joins it too.
    # So does what a connected tool asks to send (hub_mcp.py).
    app.state.hub_overview_extras = [
        waiting_rows,
        live_rows,
        needs_you_items,
        channel_rows,
        request_rows,
    ]
    # Other tools over MCP (mcp_server.py): only what a token of the user's allows, and
    # nothing before they make one.
    serve_mcp(app, settings.hub_path, registry, AutomationSessions(app))
    start_tool_notes(app, http)
    # What runs, for GET /hub/v1/about: it lists what of it the user did not turn off
    # (hub_features.py), so the app offers only the screens served here. The overview
    # (Today) is built from whatever else is served, so it is always there.
    features = {"settings", "overview", "needs_you", "needs_you_handled"}
    features |= {"push"} if app.state.hub_push.enabled else set()
    features |= {
        name
        for name in (
            "autonomy",
            "followups",
            "sentinel",
            "guides",
            "meals",
            "watches",
            "goals",
            "health_profile",
            "projects",
            "animal_translation",
            "banking",
            "qonto",
        )
        if getattr(app.state, name, None) is not None
    }
    if app.state.watches is not None:
        features.add("watches_hide")
    if "watches" in features:
        features |= {"watches_radius_m", "watches_visited"}
    if app.state.health is not None:
        features.add("apple_health")
    if settings.connected_tools:
        features.add("mcp_server")
        features |= {"mcp_sign_in"} if app.state.mcp_sign_in is not None else set()
        features |= tool_notes_features(app)
    if app.state.usage is not None:
        features.add("usage_analytics")
    if app.state.folder_suggestions is not None:
        features.add("mail_folders")
    if app.state.mail_automations is not None:
        features.add("mail_automations")
    if mail_can_send(app.state.mail_outbox):
        features.add("mail_send")
    if app.state.payments is not None:
        features.add("payments")
    if app.state.browser_exits is not None:
        features.add("browser_exit_fallback")
    if (held := switches(app)) is not None:
        held.live.update(live_switches(app, settings, registry))
    app.state.settings_appliers = live_settings(app, registry, http)

    # The assistant's face made from a description (hub_identity.py): the providers as the
    # Pictures feature stands when the app asks, its switch and its keys included.
    def face_providers() -> list[Provider]:
        now = switches(app)
        return picture_providers(
            now.chosen(now.env) if now is not None else app.state.settings, http
        )

    app.state.picture_providers = face_providers
    if app.state.hub_cache is not None:
        features |= {"reminders", "handoffs", "tasks"}
    if getattr(app.state, "hub_location", None) is not None:
        features.add("location")
    # The hub's own handoff key: the run notes it writes run by themselves on the user's
    # computers that trust it (hub_signing.py).
    app.state.handoff_key = None
    if settings.hub_signing and app.state.hub_cache is not None:
        key = load_key(settings.hub_path)
        app.state.handoff_key = key
        features.add("handoff_signing")
        log.info("hub handoff signing: on; each computer trusts it once: %s", key.trust_command)
    if app.state.hub_sessions is not None:
        features |= {
            "sessions",
            "sessions_remote",
            "sessions_shell",
            "sessions_quick_commands",
            "sessions_agents",
            "sessions_race",
            "sessions_changes",
            "sessions_from_issue",
            "sessions_usage",
            "sessions_live_state",
            "sessions_plan",
            "sessions_pr_links_manual",
            "computers_status",
            "computers_power",
            "computers_setup",
            "sessions_last_reply",
            "sessions_manage",
            "sessions_worktrees",
            "computers_clis",
            "computers_mcp",
            "sessions_dev_servers",
            "sessions_git",
            "sessions_files",
            "sessions_queue",
            "sessions_status",
            "sessions_terminal",
            "sessions_rewind",
            "computers_accounts",
            "sessions_stats",
            "sessions_slash",
            "sessions_saved_prompts",
        }
        if app.state.hub_push.enabled:
            # Each device's rules for the pushes of sessions (hub_session_live.py).
            features.add("sessions_alerts")
    if app.state.hub_pr_snapshot is not None:
        features |= {"dev"}
        if getattr(app.state, "hub_github", None) is not None:
            # A GitHub PR's changed files, read on GitHub for the diff view (hub_pr_files.py),
            # and its conversation and the actions taken in it (hub_pr_actions.py).
            features |= {"dev_pr_files", "dev_pr_actions", "dev_auto_merge"}
            # The user's review notes pinned on those files, kept per PR (hub_pr_notes.py).
            app.state.hub_pr_notes = PrNotes(Path(settings.hub_path) / PR_NOTES_FILE)
            features.add("dev_pr_notes")
        if getattr(app.state, "hub_deployments", None) is not None:
            # GitHub deployments waiting for the user's review (hub_deployments.py).
            features.add("dev_deployments")
    if "sessions" in features and app.state.hub_sessions_remote is not None:
        # Hand a session to another agent or model, and continue one after its usage limit
        # resets, on a trusted device's say (hub_session_handover.py).
        handover = serve_handover(app, settings.hub_path, AutomationSessions(app), check_trusted)
        tasks.append(asyncio.create_task(handover.run()))
        features.add("sessions_handoff")
        # A coordinator session starts worker sessions and gets their reports, per computer
        # and capped (hub_session_workers.py).
        workers = serve_workers(app, settings.hub_path, AutomationSessions(app), check_trusted)
        tasks.append(asyncio.create_task(workers.run()))
        features.add("sessions_workers")
        if app.state.hub_cache is not None:
            # A handoff started as a session, for a computer without the handoff runner
            # (hub_handoff_sessions.py).
            serve_handoff_sessions(app, AutomationSessions(app), check_trusted)
            features.add("handoff_sessions")
    if {"sessions", "dev"} <= features:
        # A PR's or a run's failure offered to its session (hub_session_drafts.py).
        features |= {"dev_to_session", "dev_batch_send"}
        if app.state.hub_sessions_remote is not None:
            # A session's PR news in its transcript, and the switch that fixes failed checks by
            # itself, capped, on a trusted device's say (hub_session_ci_watch.py).
            watcher = serve_ci_watch(
                app, settings.hub_path, AutomationSessions(app), check_trusted, prompt_space
            )
            if app.state.hub_cache is not None:
                app.state.hub_cache.subscribe(watcher.on_changes)
            tasks.append(asyncio.create_task(watcher.run()))
            features.add("sessions_ci_watch")
    if app.state.hub_automations is not None:
        # Prompts run on a schedule or an event, for a session or a job (hub_automations.py).
        features.add("automations")
    filler = getattr(registry, "password_filler", None)
    if isinstance(filler, Filler):
        features |= {"password_fill"} if filler.phone else set()
        features |= {f"vault_{vault.name}" for vault in filler.vaults}
    # The knowledge map: a proxy to the kb container (hub_kb.py, compose/kb.yml).
    token = kb_store.kb_token(settings) if settings.kb_url else None
    if open_kb(app, http, settings.kb_url, token, settings.hub_path) is not None:
        # "kb" is the iPhone and Mac app's name for it, "knowledge" the web app's.
        features |= {"kb", "knowledge"}
    app.state.hub_features = features
    return tasks


def open_usage(settings: Settings) -> UsageStore | None:
    """The usage events the apps send, kept on this server (docs/usage-analytics.md)."""
    path = Path(settings.hub_path) / USAGE_DB
    if not (settings.usage_analytics_enabled and settings.hub_enabled):
        # Off at start: whatever an earlier run kept goes too.
        for leftover in (path, Path(f"{path}-wal"), Path(f"{path}-shm")):
            leftover.unlink(missing_ok=True)
        return None
    return UsageStore(path, default_retention=settings.usage_retention_days)


def serve_portrait_and_dreams(app: FastAPI, registry: object) -> set[str]:
    """What the assistant learned of the user (the memory, the portrait) and its nights,
    for the Lineup app (hub_portrait.py, hub_dreams.py); the features they serve."""
    kept = getattr(registry, "kept", None)
    app.state.memory = getattr(kept, "memory", None)
    app.state.profile = getattr(kept, "profile", None)
    features: set[str] = set()
    if app.state.memory is not None or app.state.profile is not None:
        features.add("portrait")
    if app.state.dreamer is not None:
        features.add("dreams")
    return features


def serve_guides(app: FastAPI, store: GuideStore | None) -> None:
    """The guides the hub serves; a guide saved from the chat reaches the app's list by a
    silent push."""
    app.state.guides = store
    if store is not None:
        loop, push = asyncio.get_running_loop(), app.state.hub_push
        store.on_changed.append(
            lambda: loop.call_soon_threadsafe(push.refresh_devices, {"guides"}, [])
        )


def serve_meals(app: FastAPI, store: MealStore | None) -> None:
    """The food journal the hub serves; an estimate or a day's advice made in the background
    refreshes the apps, and a day's estimates landing pushes meal.estimated."""
    app.state.meals = store
    if store is not None:
        app.state.hub_push.watch_meals(store)


def serve_goals(app: FastAPI, store: GoalStore | None, sources: GoalSources | None) -> None:
    """The goals the hub serves, measured against the sources the registry holds; a change
    refreshes the apps."""
    app.state.goals = store
    app.state.goal_sources = sources
    if store is not None:
        loop, push = asyncio.get_running_loop(), app.state.hub_push
        store.on_changed.append(
            lambda: loop.call_soon_threadsafe(push.refresh_devices, {"goals"}, [])
        )


def serve_health_profile(app: FastAPI, settings: Settings) -> None:
    """The health profile the hub serves; a change refreshes the apps, the food journal's
    targets with it."""
    app.state.health_profile = store = health_profile(settings)
    loop, push = asyncio.get_running_loop(), app.state.hub_push
    store.on_changed.append(
        lambda: loop.call_soon_threadsafe(
            push.refresh_devices, {"health_profile", "meals", "goals"}, []
        )
    )


def serve_animal_translation(app: FastAPI, store: AnimalSoundStore | None) -> None:
    """The animal's recordings the hub serves; a change refreshes the apps."""
    app.state.animal_translation = store
    if store is not None:
        loop, push = asyncio.get_running_loop(), app.state.hub_push
        store.on_changed.append(
            lambda: loop.call_soon_threadsafe(push.refresh_devices, {"animal_translation"}, [])
        )


def serve_projects(app: FastAPI, settings: Settings, store: PlanStore | None) -> None:
    """The plans the hub serves, with the goals as measured projects. A validated step is
    written as a reminder in the notes repository, when the hub has one; a change refreshes
    the apps."""
    app.state.projects = store
    if store is None:
        return
    cache = getattr(app.state, "hub_cache", None)
    if cache is not None:
        store.reminders = step_reminders(cache, settings.timezone)
    loop, push = asyncio.get_running_loop(), app.state.hub_push
    changed = lambda: loop.call_soon_threadsafe(push.refresh_devices, {"projects"}, [])  # noqa: E731
    store.on_changed.append(changed)
    goals = getattr(app.state, "goals", None)
    if goals is not None:
        goals.on_changed.append(changed)


def serve_browser_exits(
    app: FastAPI, settings: Settings, http: httpx.AsyncClient, browser: RemoteBrowser | None
) -> None:
    """The remote browser's exits and site rules the hub serves (browser_exits.py): seeded
    from the environment until the user saves a change, rendered for the filtering proxy at
    start and on every change, and handed to the browser tools."""
    app.state.browser_exits = None
    if not settings.browser_cdp_host:
        return
    key = settings.browser_home_control_key
    control = (
        HomeControl(http, settings.browser_home_control_url, key.get_secret_value())
        if settings.browser_home_control_url and key
        else None
    )
    available = {"vpn"} if settings.vpn_control_key else set()
    if settings.browser_home_proxy:
        available.add("home")
    store = ExitsStore(
        Path(settings.data_dir) / "browser-exits.json",
        Path(settings.browser_sites_dir) if settings.browser_sites_dir else None,
        seed_exits(
            vpn="vpn" in available,
            home="home" in available,
            vpn_sites=settings.browser_vpn_sites,
            home_sites=settings.browser_home_sites,
            vpn_country=settings.browser_vpn_country or "",
            home_node=settings.browser_home_exit_node,
        ),
        available,
    )
    held = Exits(store, available, control, browser)
    store.render()
    held.apply()
    app.state.browser_exits = held
    # A blocked site tries the user's other exits and keeps the one that got its page.
    held.fallback = ExitFallback(
        store,
        Path(settings.data_dir) / EXIT_TRIES_FILE,
        enabled=settings.browser_exit_fallback,
    )
    if browser is not None:
        browser.exit_fallback = held.fallback


def serve_watches(app: FastAPI, runner: WatchRunner | None) -> None:
    """The watches the hub serves; a run that changed one refreshes the apps."""
    app.state.watches = runner
    if runner is not None:
        loop, push = asyncio.get_running_loop(), app.state.hub_push
        runner.store.on_changed.append(
            lambda: loop.call_soon_threadsafe(push.refresh_devices, {"watches"}, [])
        )


def start_watches(app: FastAPI, runner: WatchRunner | None) -> asyncio.Task | None:
    """The watches' runs, their messages through the main chats or a push."""
    if runner is None:
        return None
    title = strings(app.state.settings.language).watch_title

    async def send(text: str) -> bool:
        try:
            await tell_from_web(app, title, text)
        except (NotifyError, httpx.HTTPError) as exc:
            # Not said: kept, tried again on the next round.
            log.warning("Watch message not sent: %s", exc)
            return False
        return True

    return asyncio.create_task(runner.watch(send))


def live_switches(
    app: FastAPI, settings: Settings, registry: object
) -> dict[str, Callable[[bool], bool]]:
    """What the app's switches (hub_features.py) start or stop while the server runs; each
    answers whether nothing is left for the next start. The guides and the meals start for
    the app at once (the assistant's own tools for them come with the next start); standing
    approvals and folder suggestions stop applying at once; Models off hands the turns back
    to .env's model at once."""
    granted = getattr(registry, "autonomy", None)

    def payments(on: bool) -> bool:
        held = getattr(registry, "payments", None)
        if held is None or not isinstance(registry, ToolRegistry):
            return not on
        proved = unlock_codes(settings) is not None
        tools = (
            build_payment_tools(registry.browser, held, settings.language, proved=proved)
            if on
            else []
        )
        registry.swap("payments", tools)
        app.state.payments = held if on else None
        if on:
            app.state.hub_features.add("payments")
        else:
            # Off keeps no card: turning it on again starts from an empty vault.
            held.vault.delete()
            app.state.hub_features.discard("payments")
        return True

    def guides(on: bool) -> bool:
        if on and app.state.guides is None:
            serve_guides(app, GuideStore(Path(settings.guides_path), settings.timezone))
            app.state.hub_features.add("guides")
        return (getattr(registry, "guides", None) is not None) == on

    def meals(on: bool) -> bool:
        if on and app.state.meals is None:
            turned_on = settings.model_copy(update={"meals_enabled": True})
            llm = getattr(registry, "llm", None) or NoApi()
            serve_meals(
                app,
                build_meals(turned_on, llm, app.state.guides, getattr(registry, "health", None)),
            )
            app.state.hub_features.add("meals")
        push = getattr(app.state, "hub_push", None)
        if push is not None:
            # Off: no meal push (the day's advice) until it is on again.
            push.meals = app.state.meals if on else None
        return (getattr(registry, "meals", None) is not None) == on

    def goals(on: bool) -> bool:
        if on and app.state.goals is None:
            serve_goals(
                app,
                GoalStore(Path(settings.goals_path)),
                getattr(registry, "goal_sources", None),
            )
            app.state.hub_features.add("goals")
        return (getattr(registry, "goals", None) is not None) == on

    def apple_health(on: bool) -> bool:
        if on and app.state.health is None:
            app.state.health = HealthStore(Path(settings.hub_path) / HEALTH_DB)
            app.state.hub_features.add("apple_health")
        return (getattr(registry, "health", None) is not None) == on

    def usage_analytics(on: bool) -> bool:
        store = app.state.usage
        if on and store is None:
            app.state.usage = open_usage(
                settings.model_copy(update={"usage_analytics_enabled": True})
            )
            app.state.hub_features.add("usage_analytics")
        elif not on and store is not None:
            # Off: what was kept is dropped at once, and the apps stop sending.
            store.clear()
        return True

    def projects(on: bool) -> bool:
        if on and app.state.projects is None:
            serve_projects(app, settings, PlanStore(Path(settings.projects_path)))
            app.state.hub_features.add("projects")
        return (getattr(registry, "projects", None) is not None) == on

    def watches(on: bool) -> bool:
        runner = app.state.watches
        if on and runner is None:
            turned_on = settings.model_copy(update={"watches_enabled": True})
            llm = getattr(registry, "llm", None) or NoApi()
            http = getattr(app.state, "http", None)
            runner = build_watches(
                turned_on,
                http,
                llm,
                getattr(registry, "connectors", None),
                getattr(app.state, "hub_location", None),
            )
            serve_watches(app, runner)
            if runner is not None:
                app.state.hub_features |= {
                    "watches", "watches_hide", "watches_radius_m", "watches_visited",
                }  # fmt: skip
        task = getattr(app.state, "watch_task", None)
        if on and runner is not None and task is None:
            app.state.watch_task = start_watches(app, runner)
        elif not on and task is not None:
            # Off: the runs stop at once; the watches stay on disk for a switch back on.
            task.cancel()
            app.state.watch_task = None
        return (getattr(registry, "watches", None) is not None) == on

    def autonomy(on: bool) -> bool:
        if granted is None:
            return not on
        if isinstance(registry, ToolRegistry):
            registry.autonomy = granted if on else None
        return True

    def mail_folders(on: bool) -> bool:
        suggestions = getattr(registry, "folder_suggestions", None)
        if suggestions is None:
            return not on
        suggestions.enabled = on
        return True

    def mail_send(on: bool) -> bool:
        outbox = getattr(registry, "mail_outbox", None)
        if outbox is None:
            return not on
        outbox.enabled = on
        return True

    def browser_exit_fallback(on: bool) -> bool:
        exits = getattr(app.state, "browser_exits", None)
        if exits is None or exits.fallback is None:
            return not on
        exits.fallback.enabled = on
        return True

    def tool_group(
        group: str, field: str, build: Callable[[Settings], list[Tool]]
    ) -> Callable[[bool], bool]:
        """A feature that is only tools: rebuilt with the switch, for the next request."""

        def switch(on: bool) -> bool:
            if not isinstance(registry, ToolRegistry):
                return False
            now = app.state.settings.model_copy(update={field: on})
            registry.swap(group, build(now))
            app.state.settings = now
            return True

        return switch

    def models(on: bool) -> bool:
        """Off: .env's model answers from the next turn, the model picked kept for later. On:
        the model picked answers again (llm_models.ModelsRuntime.start)."""
        agent = getattr(app.state, "agent", None)
        runtime = getattr(app.state, "models", None)
        if not isinstance(agent, Agent):
            return False
        if on and runtime is None:
            app.state.models = open_models(
                settings, agent.brain, agent.use, getattr(agent.tools, "background", None)
            )
        elif on:
            runtime.start()
        elif runtime is not None:
            runtime.pause()
        if on:
            app.state.hub_features.add("models")
        app.state.settings = app.state.settings.model_copy(update={"models_in_app": on})
        return True

    def mcp_server(on: bool) -> bool:
        """Off, its routes answer 404 at once (hub_features.gate); the tokens are kept."""
        if on:
            app.state.hub_features.add("mcp_server")
            if getattr(app.state, "mcp_sign_in", None) is not None:
                app.state.hub_features.add("mcp_sign_in")
            app.state.hub_features.update(tool_notes_features(app))
        return True

    def tool_notes(on: bool) -> bool:
        """Nothing to start: the switch is read at each call (mcp_server.Readers)."""
        return True

    http = getattr(app.state, "http", None)
    return {
        "guides": guides,
        "mcp_server": mcp_server,
        "mcp_notes_read": tool_notes,
        "mcp_notes": tool_notes,
        "models": models,
        "meals": meals,
        "goals": goals,
        "apple_health": apple_health,
        "usage_analytics": usage_analytics,
        "projects": projects,
        "watches": watches,
        "autonomy": autonomy,
        "mail_folders": mail_folders,
        "mail_send": mail_send,
        "payments": payments,
        "browser_exit_fallback": browser_exit_fallback,
        "web_pages": tool_group(
            "web_pages",
            "web_pages_enabled",
            lambda now: web_page_tools(now, registry, getattr(registry, "llm", None)),
        ),
        "investigations": tool_group(
            "investigations",
            "investigations_enabled",
            lambda s: investigation_tools(s, http) if http is not None else [],
        ),
    }


def mail_follows_accounts(
    app: FastAPI,
    registry: object,
    settings: Settings,
    main_chats: MainChats,
    jobs: list[asyncio.Task],
) -> Callable[[], None] | None:
    """Follow-ups, folder suggestions and the Mails screen start with the first mailbox the
    agent may write to, added in the app's Accounts screen, and leave the app's list with
    the last one: no restart (docs/accounts.md). A listener of the accounts, after the
    tools' own (build_tools), which has the new mailboxes in place."""
    if not isinstance(registry, ToolRegistry):
        return None

    def changed() -> None:
        writable: list[ImapMailbox] = getattr(registry, "writable_mailboxes", [])
        llm = getattr(registry, "llm", None) or NoApi()
        if writable and registry.folder_suggestions is None:
            suggestions = build_folder_suggestions(settings, writable, llm)
            if suggestions is not None:
                suggestions.autonomy = registry.autonomy_store
                registry.folder_suggestions = suggestions
                registry.on_approved.append(suggestions.approved)
                jobs.append(asyncio.create_task(suggestions.keep_index()))
                app.state.folder_suggestions = suggestions
        store = registry.autonomy_store
        if writable and store is not None and getattr(registry, "mail_automations", None) is None:
            registry.mail_automations = MailAutomations(store, list(writable))
            app.state.mail_automations = registry.mail_automations
        if (
            writable
            and getattr(registry, "followups", None) is None
            and settings.follow_ups
            and settings.chat_enabled
        ):
            followups = FollowUps(
                Path(settings.data_dir) / "followups.json",
                registry.mailboxes,
                settings.timezone,
                settings.follow_up_days,
                settings.language,
            )
            registry.followups = followups
            registry.extend(build_follow_up_tools(followups, settings.language))
            app.state.followups = followups
            if (watch := follow_ups_in_chat(main_chats, followups, settings.timezone)) is not None:
                jobs.append(asyncio.create_task(watch()))
        features: set[str] = getattr(app.state, "hub_features", set())
        before = set(features)
        for name, serves in (
            ("mail_folders", app.state.folder_suggestions is not None and bool(writable)),
            ("mail_automations", app.state.mail_automations is not None and bool(writable)),
            ("followups", getattr(app.state, "followups", None) is not None and bool(writable)),
        ):
            (features.add if serves else features.discard)(name)
        if features != before and (push := getattr(app.state, "hub_push", None)) is not None:
            push.refresh_devices({"features"}, [])

    return changed


def live_settings(
    app: FastAPI, registry: object, http: httpx.AsyncClient
) -> dict[str, Callable[[Settings], bool]]:
    """What a change made in the app's Configure sheet (hub_feature_settings.py) applies
    while the server runs: the features that are only tools, rebuilt for the next request.
    Each answers whether nothing is left for the next start."""
    if not isinstance(registry, ToolRegistry):
        return {}

    def tool_group(
        group: str, build: Callable[[Settings], list[Tool]]
    ) -> Callable[[Settings], bool]:
        def apply(settings: Settings) -> bool:
            registry.swap(group, build(settings))
            return True

        return apply

    return {
        "pictures": tool_group("pictures", lambda s: picture_tools(s, http)),
        "hosting": tool_group("hosting", lambda s: hosting_tools(s, http)),
    }


def start_dev(
    app: FastAPI, settings: Settings, http: httpx.AsyncClient, registry: object
) -> list[asyncio.Task]:
    """The dev activity (docs/dev-activity.md): pr-watch's files from the hub's copy, the
    server's own GitHub (host actions, live refresh, the poll) and GitHub's webhook; the
    background tasks they run. All stay off without HUB_DEV and a copy of NOTES_REPO."""
    cache = app.state.hub_cache if settings.hub_dev else None
    app.state.hub_webhook = HubWebhook(cache) if cache is not None else None
    if cache is not None:
        # Azure DevOps is refreshed by the computers that reach it (their pr-watch).
        app.state.hub_refresh_skips = {**app.state.hub_refresh_skips, "ado": "pc_only"}
    open_dev(app, cache, settings.hub_path)
    token = settings.github_token.get_secret_value() if settings.github_token else None
    github = open_github(
        app,
        http,
        token,
        cache,
        cache.writer if cache is not None else None,
        settings.hub_path,
        settings.hub_github_actions,
    )
    sync = open_github_sync(
        app,
        http,
        token,
        github,
        settings.hub_path,
        settings.hub_github_poll_seconds,
        limits=getattr(registry, "github_limits", None),
        resync=settings.hub_github_resync_seconds,
    )
    tasks = [asyncio.create_task(sync.run_forever())] if sync is not None else []
    # Deployments waiting for the user's review, pushed once each (hub_deployments.py).
    deployments = open_deployments(app, github)
    if deployments is not None and settings.hub_github_poll_seconds > 0:
        poll = deployments.run_forever(app, settings.hub_github_poll_seconds, settings.language)
        tasks.append(asyncio.create_task(poll))
    # Review threads to resolve once the session's next push lands (hub_pr_threads.py).
    resolves = open_thread_resolves(app, settings.hub_path)
    if github is not None:
        every = max(60.0, float(settings.hub_github_poll_seconds or 300))
        tasks.append(asyncio.create_task(run_thread_resolves(github, resolves, every)))
    return tasks + follow_repos(app, settings, http, registry, github, sync, token)


def follow_repos(
    app: FastAPI,
    settings: Settings,
    http: httpx.AsyncClient,
    registry: object,
    github: Any,
    sync: Any,
    token: str | None,
) -> list[asyncio.Task]:
    """The followed repositories (docs/dev-activity.md): what the dev activity, its pushes,
    the pull requests tool, the security watch and the coding jobs read, and the server's
    own reads of GitLab and Azure DevOps."""
    watching = watch_trackers(app, settings, http, open_trackers(app, settings, settings.hub_path))
    store = open_followed(app, settings, settings.hub_path)
    if store is None:
        return watching
    dev_providers.configure(settings.dev_local_hosts)
    dev = next(f for f in hub_features.FEATURES if f.name == "dev")

    def dev_off() -> bool:
        return hub_features.is_off(app, dev)

    def apply() -> None:
        account = store.account_for("github")
        if github is None:
            return
        github.actions = bool(account["write"]) if account else settings.hub_github_actions
        signed_in = account is not None and account["auth"] in ("device", "token")
        own = store.token(account["id"]) if signed_in and account else ""
        github.host.use_token(own or token or "")

    store.on_change.append(apply)
    apply()
    if sync is not None:
        sync.followed = store
        sync.is_off = dev_off
    if (push := getattr(app.state, "hub_push", None)) is not None:
        push.followed = store
    for name in ("github", "repositories", "vulnerabilities", "job_runner"):
        if (user := getattr(registry, name, None)) is not None:
            user.followed = store
    provider_sync = open_provider_sync(
        app,
        store,
        # None: the guarded client of dev_providers, which checks every host it connects to.
        None,
        settings.hub_path,
        settings.dev_provider_poll_seconds,
        client_ids=lambda: hub_repos.oauth_clients(settings),
        is_off=dev_off,
    )
    if provider_sync:
        watching.append(asyncio.create_task(provider_sync.run_forever()))
    return watching


def watch_trackers(
    app: FastAPI, settings: Settings, http: httpx.AsyncClient, store: TrackerStore | None
) -> list[asyncio.Task]:
    """A push when a followed Linear or Jira issue changes (tracker_watch.py)."""
    app.state.tracker_watch = None
    if store is None:
        return []
    dev = next(f for f in hub_features.FEATURES if f.name == "dev")
    watch = TrackerWatch(
        store,
        http,
        lambda: getattr(app.state, "hub_push", None),
        strings(settings.language),
        is_off=lambda: hub_features.is_off(app, dev),
    )
    watch.load()
    app.state.tracker_watch = watch
    return [asyncio.create_task(watch.run_forever())]


async def github_login(app: FastAPI) -> str:
    """The login of the user's GitHub token, for the automations that fire on what is
    addressed to them or written by them; "" when the hub's GitHub is off."""
    sync = getattr(app.state, "hub_github_sync", None)
    return await sync.host.me() if sync is not None else ""


def open_automations(app: FastAPI, settings: Settings, registry: object) -> AutomationRunner | None:
    """The hub's automations (automations.py): a prompt sent on a schedule or an event to a
    session on a computer (through the queue's own AutomationSessions) or to a coding job.
    Their schedules run on the assistant's task runner (build_task_runner), their events on
    the hub's copy of pr-watch's files and GitHub's webhook. Off without HUB_AUTOMATIONS, or
    with neither sessions from the app nor coding jobs to send to."""
    if not settings.hub_automations:
        return None
    sessions = AutomationSessions(app) if app.state.hub_sessions_remote is not None else None
    job_runner = getattr(registry, "job_runner", None)
    jobs = Jobs(job_runner) if job_runner is not None else None
    if sessions is None and jobs is None:
        log.warning("automations: off, they need HUB_SESSIONS or coding jobs (JOBS_RUNNER)")
        return None
    feature = next(f for f in hub_features.FEATURES if f.name == "automations")
    automations = AutomationRunner(
        AutomationStore(Path(settings.hub_path) / AUTOMATIONS_FILE),
        settings.timezone,
        sessions,
        jobs,
        followed=lambda: getattr(app.state, "followed_repos", None),
        is_off=lambda: hub_features.is_off(app, feature),
        me=lambda: github_login(app),
    )
    cache = app.state.hub_cache
    if settings.hub_dev and cache is not None:
        cache.subscribe(automations.on_changes)
        automations.events = True
    return automations


async def stop_hub(app: FastAPI, tasks: list[asyncio.Task]) -> None:
    for task in tasks:
        task.cancel()
    await asyncio.gather(*tasks, return_exceptions=True)
    if (automations := getattr(app.state, "hub_automations", None)) is not None:
        await automations.aclose()
    if (webhook := getattr(app.state, "hub_webhook", None)) is not None:
        await webhook.aclose()
    if (snapshot := getattr(app.state, "hub_pr_snapshot", None)) is not None:
        await snapshot.aclose()
    if (github := getattr(app.state, "hub_github", None)) is not None:
        await github.aclose()
    if (push := getattr(app.state, "hub_push", None)) is not None:
        await push.aclose()
    if (cache := getattr(app.state, "hub_cache", None)) is not None:
        await cache.aclose()
    if (sessions := getattr(app.state, "hub_sessions", None)) is not None:
        sessions.close()
    if (served := getattr(app.state, "mcp_server", None)) is not None:
        served.store.close()
        app.state.mcp_server = None
    if (store := getattr(app.state, "hub", None)) is not None:
        store.close()


def build_agent(
    settings: Settings,
    ha: HomeAssistantClient | None,
    http: httpx.AsyncClient,
    home: httpx.AsyncClient | None = None,
    hub: HubStore | None = None,
    location: HubLocation | None = None,
    accounts: AccountsRuntime | None = None,
    plugins: Plugins | None = None,
) -> Agent:
    brain = env_brain(settings)
    kept = build_kept(settings, http)
    registry = build_registry(
        settings, ha, http, brain.llm, home, kept, hub, location, accounts, plugins
    )
    return Agent(
        brain.llm,
        registry,
        prompt_config(settings, plugins),
        model=brain.model,
        max_tokens=settings.max_tokens,
        max_tool_iterations=settings.max_tool_iterations,
        max_chat_tool_iterations=settings.max_chat_tool_iterations,
        max_chat_tokens=settings.max_chat_tokens,
        max_history_messages=settings.max_history_messages,
        memory=kept.prompt_text,
        journal=kept.journal,
        engine=brain.engine,
        engine_displays=brain.engine_displays,
        api_fallback=brain.api_fallback,
        pictures=registry.pictures,
    )


def env_brain(settings: Settings) -> Brain:
    """The model of .env: the server's own, which answers until another is picked in the
    app (llm_models.py) and always takes the server's own model calls."""
    key = settings.llm_api_key.get_secret_value() if settings.llm_api_key else None
    check_subscription(settings)
    # A Claude, ChatGPT or GitHub Copilot plan (docs/subscription.md,
    # docs/chatgpt-subscription.md, docs/copilot-subscription.md): it takes the turns it can,
    # the API the others; without an API key, NoApi stands there and says what needs one.
    keyless = settings.plan_enabled and key is None
    llm: LLMClient = (
        NoApi() if keyless else build_llm_client(settings.llm_provider, key, settings.llm_base_url)
    )
    engine = subscription_engine(settings, settings.subscription_model or settings.llm_model)
    if engine is not None:
        log.info(
            "engine: %s subscription (%s) for %s, %s",
            engine.plan,
            settings.subscription_model or settings.llm_model or "the plan's default",
            "every display" if keyless else ", ".join(settings.subscription_displays),
            "no API key for the rest"
            if keyless
            else f"the API ({settings.llm_model}) for the rest",
        )
    return Brain(
        llm,
        settings.llm_model,
        engine,
        frozenset(settings.subscription_displays),
        api_fallback=not keyless,
    )


def _kept_name(conversation_id: str) -> str:
    """A conversation's name on disk: its id is the client's text, never a path."""
    return hashlib.sha256(conversation_id.encode()).hexdigest()[:32]


def conversation_file(settings: Settings, conversation_id: str) -> Path:
    return Path(settings.data_dir) / "conversations" / f"{_kept_name(conversation_id)}.json"


def file_store(settings: Settings, conversation_id: str) -> FileStore | None:
    """Where a chat conversation's files are kept across restarts."""
    if not settings.files_keep_days:
        return None
    directory = Path(settings.data_dir) / "files" / _kept_name(conversation_id)
    return FileStore(directory, settings.files_keep_days)


def keep_files(settings: Settings, conv: Conversation) -> None:
    store = file_store(settings, conv.id)
    if store is None or conv.file_store is not None:
        return
    try:
        conv.attach_store(store)
    except (OSError, KeyError, TypeError) as exc:
        log.warning("Could not read the kept files of a conversation: %s", exc)


def save_conversation(store: ConversationStore, settings: Settings, conv: Conversation) -> None:
    """A chat is answered hours later: a restart in between must not make it forget what
    was said, nor what waits for the user's go."""
    try:
        store.save(conv, conversation_file(settings, conv.id))
    except (OSError, TypeError, ValueError) as exc:
        log.warning("Could not save a conversation: %s", exc)


def restore_conversations(store: ConversationStore, settings: Settings) -> int:
    """Bring back the chat conversations saved before a restart, with their files; the
    ones past their lifetime are removed, as are the files past their days."""
    restored = 0
    for path in sorted((Path(settings.data_dir) / "conversations").glob("*.json")):
        try:
            conv = store.restore(path)
        except (KeyError, TypeError, ValueError):
            conv = None
        if conv is None:
            path.unlink(missing_ok=True)
            continue
        keep_files(settings, conv)
        restored += 1
    files = Path(settings.data_dir) / "files"
    for directory in files.iterdir() if files.is_dir() else ():
        if directory.is_dir():
            kept = FileStore(directory, settings.files_keep_days)
            try:
                empty = not kept.prune()
            except (KeyError, TypeError):
                empty = True
            if empty:
                kept.clear()
    return restored


def with_waiting(
    text: str,
    actions: list[dict],
    conv: Conversation,
    language: str = "en",
    option_chars: int | None = None,
) -> str:
    """Add, written by the code, every write done without a go and every action waiting
    for the user's go in the turn, so none goes unnoticed; only actions listed here can
    run on their yes. ``option_chars``: the reply goes to a chat that shows them as a
    choice to tick right below (chat_session.py), each option that long at most: only
    those too long for an option are written out here. In the Lineup app's thread
    (``taps_only``) that choice is a card with checkboxes and buttons, not a poll."""
    s = strings(language)
    lines = [
        s.written_line.format(summary=a["summary"]) for a in actions if a.get("type") == "written"
    ]
    for draft in (a for a in actions if a.get("type") == "draft"):
        names = ", ".join(draft["attachments"])
        files = s.draft_files.format(files=names) if names else ""
        lines.append(
            s.draft_line.format(to=", ".join(draft["to"]), subject=draft["subject"], files=files)
        )
        if draft.get("check"):
            lines.append(s.draft_check.format(files=", ".join(draft["check"])))
    proposals = [a for a in actions if a.get("type") == "proposal"]
    if proposals:
        if option_chars is None:
            header = s.waiting_header
        else:
            header = s.waiting_in_card if conv.taps_only else s.waiting_in_poll
            proofs = {p.number for p in conv.proposals if p.proof}
            if proofs.issuperset(p["number"] for p in proposals):
                header = s.waiting_for_proof
        lines += ["", header] if lines else [header]
        lines += [
            f"{p['number']}. {p['summary']}"
            for p in proposals
            if option_chars is None or too_long_for_option(p["number"], p["summary"], option_chars)
        ]
        again = {p["number"] for p in proposals if p.get("again")}
        for proposal in conv.proposals:
            if proposal.number in again:
                # A tick in the choice it was shown in before still counts.
                proposal.relist()
        conv.mark_shown([p["number"] for p in proposals])
    for transfer in (a for a in actions if a.get("type") == TRANSFER_ACTION):
        lines += ["", transfer["summary"]] if lines else [transfer["summary"]]
        conv.shown_transfers.add(transfer["id"])
    for login in (a for a in actions if a.get("type") == LOGIN_ACTION):
        # The fill link of the app's chat (hub_password_fill.py): only the code writes it.
        fill = s.browser_fill_link.format(site=login["site"])
        lines += ["", fill] if lines else [fill]
        break
    for moved in (a for a in actions if a.get("type") == EXIT_ACTION):
        # A blocked site kept on the exit that got its page: told once, by the code.
        exit_name = s.browser_exit_names.get(moved["exit"], moved["exit"])
        line = s.browser_exit_moved.format(site=moved["site"], exit=exit_name)
        lines += ["", line] if lines else [line]
    if pairing := pairing_lines(actions, language):
        # The model never sees the link nor the code: only the code writes them.
        lines += ["", *pairing] if lines else pairing
    return "\n".join([text, "", *lines]) if lines else text


def build_transcriber(settings: Settings) -> Transcriber | None:
    """Voice messages as text, when WHISPER_MODEL is set and the "voice" extra is there."""
    if not settings.whisper_model:
        return None
    if not voice_available():
        log_error_once('WHISPER_MODEL needs the faster-whisper package: pip install ".[voice]"')
        return None
    return shared_transcriber(
        settings.whisper_model,
        str(Path(settings.data_dir) / "whisper"),
        tuple(settings.whisper_languages or [settings.language]),
    )


def build_voice(
    settings: Settings, http: httpx.AsyncClient | None, output_format: str = OUTPUT_FORMAT
) -> ElevenLabs | None:
    """Voice notes answering voice messages in a chat, when ELEVENLABS_API_KEY is set."""
    if not settings.elevenlabs_api_key:
        return None
    return ElevenLabs(
        http,
        settings.elevenlabs_api_key.get_secret_value(),
        settings.elevenlabs_voice_id,
        settings.elevenlabs_model,
        language=settings.language,
        max_chars=settings.elevenlabs_max_chars,
        output_format=output_format,
    )


@dataclass
class Channels:
    """The chat channels that are set up, and the loops that keep them listening."""

    channels: list[ChatChannel]
    loops: list[Coroutine[Any, Any, None]]
    watchdog: SessionWatchdog | None = None


def build_channels(settings: Settings, http: httpx.AsyncClient) -> Channels:
    """One channel per chat the agent can be talked to in (docs/chat.md); none unless
    configured. A new messaging app is one more block here."""
    built = Channels([], [])
    if not settings.chat_enabled:
        return built
    transcriber = build_transcriber(settings)
    transcribe = transcriber.transcribe if transcriber else None
    if transcriber:
        built.loops.append(transcriber.warm_up())
    # Without transcription a voice message is never understood, so never answered aloud.
    speaker = build_voice(settings, http) if transcriber else None
    if settings.whatsapp_enabled:
        waha = Waha(http, *settings.chat_waha)
        if settings.whatsapp_watchdog:
            built.watchdog = SessionWatchdog(
                waha,
                Path(settings.data_dir) / WATCHDOG_FILE,
                name=waha.session,
                after_seconds=settings.whatsapp_watchdog_after_seconds,
                backoff_minutes=settings.whatsapp_watchdog_backoff_minutes,
                daily_restarts=settings.whatsapp_watchdog_daily_restarts,
            )
        whatsapp = WhatsAppChannel(
            waha,
            settings.whatsapp_chat_id,
            language=settings.language,
            marker=settings.whatsapp_marker,
            poll_seconds=settings.whatsapp_poll_seconds,
            transcribe=transcribe,
            speaker=speaker,
            own_number=settings.whatsapp_own_number,
            watchdog=built.watchdog,
        )
        built.channels.append(whatsapp)
        built.loops += whatsapp.tasks()
    if settings.telegram_enabled:
        api = TelegramApi(
            http, settings.telegram_bot_token.get_secret_value(), settings.telegram_api_url
        )
        bot = TelegramBot(
            api,
            settings.telegram_chat_ids,
            language=settings.language,
            transcribe=transcribe,
            speaker=speaker,
        )
        built.loops.append(bot.run())
        for channel in bot.channels.values():
            built.channels.append(channel)
            built.loops += channel.tasks()
    return built


def chat_conversation(app: FastAPI, channel: str) -> Conversation:
    """A channel's conversation: kept across restarts, with its files and what waits."""
    settings: Settings = app.state.settings
    conv = app.state.store.get(f"chat-{channel}", settings.chat_conversation_ttl_seconds)
    conv.kept = True
    # In the app's chat only a tap on its card approves what waits (hub_chat.py).
    conv.taps_only = channel == LINEUP
    keep_files(settings, conv)
    return conv


def _main(chats: MainChats | dict[str, ChatSession]) -> MainChats:
    """``chats`` as main chats; a bare dict of chats has only its first one."""
    return chats if isinstance(chats, MainChats) else MainChats.of(chats)


def main_chats(app: FastAPI) -> MainChats:
    """The main chats (main_channels.py); without them, the first chat set up."""
    found = getattr(app.state, "main_chats", None)
    chats = getattr(app.state, "chats", {})
    return found if isinstance(found, MainChats) and found.chats is chats else MainChats.of(chats)


def ask_about_standing_approvals(
    chats: MainChats | dict[str, ChatSession], autonomy: Autonomy
) -> None:
    """The code's own question once a kind of write reached the threshold of approvals,
    whether to do it without asking from now on (autonomy.py): asked in the main chats once
    a reply's choices went out, and the user's first tap in one of them taken, no turn of
    the agent."""
    main = _main(chats)
    if not main.chats:
        return

    async def ask() -> None:
        for pending in autonomy.pending_asks():
            try:
                choice = await main.ask(autonomy.question(pending), autonomy.options())
            except httpx.HTTPError as exc:
                log.warning("Could not ask about a standing approval: %s", exc)
                return
            autonomy.asked(pending, choice or "")

    async def answer(
        session: ChatSession, question_id: str, choice_id: str, selected: list[str]
    ) -> str | None:
        return autonomy.answer(question_id, selected)

    for session in main.chats.values():
        session.after_choices.append(ask)
    main.answers(answer)


def mail_sends_in_chats(chats: dict[str, ChatSession], outbox: MailOutbox, language: str) -> None:
    """Each send the user tapped, told in the chat they tapped it in (mail_send.py): on the
    app's card, its hold and how it ended; in WhatsApp or Telegram, a choice that cancels it
    while it is held, then one line once it settled."""
    s = strings(language)

    def session_of(hold: Hold) -> ChatSession | None:
        return next((c for c in chats.values() if c.conversation().id == hold.conversation), None)

    async def told(hold: Hold) -> None:
        session = session_of(hold)
        if session is None:
            return
        channel = session.channel
        if isinstance(channel, AppChat):
            if hold.state == "held":
                until = datetime.fromtimestamp(hold.until, UTC).replace(microsecond=0)
                changes = {"hold": hold.id, "undo_until": until.isoformat().replace("+00:00", "Z")}
            elif hold.settled:
                status = "done" if hold.state == "sent" else "failed"
                changes = {"status": status, "note": outbox.note(hold), "hold": None}
                changes |= {"undo_until": None, SETTLED: True}
            else:
                return
            channel.show_send(hold.card_ref, hold.number, changes)
            if hold.state == "failed":
                await channel.send(outbox.line(hold))
            return
        if hold.state == "held":
            seconds = round(hold.until - time.time())
            if seconds > 0:
                question = s.mail_send_question.format(
                    subject=hold.subject, to=hold.to, seconds=seconds
                )
                choice = await channel.send_choices(
                    question[:250], [s.mail_send_cancel, s.mail_send_go], multiple=False
                )
                hold.choice = choice or ""
            return
        if hold.settled:
            await channel.send(outbox.line(hold), reply_to=hold.choice or None)
            if hold.choice:
                await channel.mark(hold.choice, DONE if hold.state == "sent" else FAILED)

    outbox.listeners.append(told)

    async def answer(choice_id: str, selected: list[str]) -> str | None:
        hold = outbox.by_choice(lambda choice: same_message(choice, choice_id))
        if hold is None:
            return None
        if s.mail_send_cancel in selected:
            outbox.cancel(hold.id)
            return "" if hold.state == "held" else s.mail_send_too_late
        if s.mail_send_go in selected:
            outbox.release(hold.id)
        return ""

    for session in chats.values():
        if not isinstance(session.channel, AppChat):
            session.code_answers.append(answer)


def follow_ups_in_chat(
    chats: MainChats | dict[str, ChatSession], followups: FollowUps, timezone: str
) -> Callable[[], Awaitable[None]] | None:
    """The emails followed up (followups.py), asked about in the main chats: the watch to
    run in the background, None without a chat. The user's first tap is taken in the chat
    it was made in, and "draft a follow-up" runs there as a request the code writes from
    what it stored."""
    main = _main(chats)
    if not main.chats:
        return None

    async def ask(question: str, options: list[str]) -> str | None:
        # A choice no chat could take raises: the follow-up is asked again next round.
        return await main.ask(question, options)

    async def answer(
        session: ChatSession, question_id: str, choice_id: str, selected: list[str]
    ) -> str | None:
        vote = followups.answer(question_id, selected)
        if vote is None:
            return None
        if vote.said:
            await session.channel.send(vote.said, reply_to=choice_id)
        if vote.draft is not None:
            # The tap is the user's go for that follow-up, run like a task they left: what
            # only their own message may ask for still waits, and its draft goes to the
            # followed address alone.
            reply = await session.ask(
                follow_up_request(vote.draft, timezone),
                scheduled=True,
                follow_up_to=vote.draft.to,
            )
            await session.channel.send(reply or "", reply_to=choice_id)
            await session.after_reply()
        return ""

    main.answers(answer)

    async def watch() -> None:
        await followups.watch(ask)

    return watch


def start_app_chat(app: FastAPI, settings: Settings, http: httpx.AsyncClient) -> AppChat | None:
    """The chat inside the Lineup app, with the hub and HUB_CHAT: a chat channel like
    WhatsApp's, with its voice messages and replies when they are set up."""
    app.state.hub_chat = None
    if getattr(app.state, "hub", None) is None or not settings.app_chat_enabled:
        return None
    transcriber = build_transcriber(settings)
    speaker = build_voice(settings, http, APP_OUTPUT_FORMAT) if transcriber else None
    chat = open_chat(
        app,
        settings.hub_path,
        language=settings.language,
        assistant_name=settings.assistant_name,
        files_keep_days=settings.files_keep_days,
        transcribe=transcriber.transcribe if transcriber else None,
        speaker=speaker,
    )
    app.state.hub_features |= {"chat", "chat_reactions", "chat_context"}
    # What a proof card checks the user's code with (hub_proof.py); None: no such card.
    app.state.unlock_codes = unlock_codes(settings)
    if app.state.unlock_codes is not None:
        app.state.hub_features.add("proof_cards")
    log.info("hub chat: on")
    return chat


def build_sessions(app: FastAPI, channels: list[ChatChannel]) -> dict[str, ChatSession]:
    settings: Settings = app.state.settings
    sessions = {}

    def save(conv: Conversation) -> None:
        app.state.store.touch(conv)
        save_conversation(app.state.store, settings, conv)

    for channel in channels:
        tracker = Tracker(
            channel.send, Path(settings.data_dir) / "run-durations.json", settings.language
        )
        # The app's chat brings its own session, and its taps are final.
        session_class = getattr(channel, "session_class", ChatSession)
        session = session_class(
            channel,
            app.state.agent,
            conversation=lambda name=channel.name: chat_conversation(app, name),
            save=save,
            with_waiting=lambda text, actions, conv, option_chars=None: with_waiting(
                text, actions, conv, settings.language, option_chars
            ),
            language=settings.language,
            vote_grace_seconds=getattr(
                channel, "vote_grace_seconds", settings.chat_vote_grace_seconds
            ),
            tracker=tracker,
        )
        channel.bind(session)
        sessions[channel.name] = session
    return sessions


def chat_session(request: Request, deliver: str) -> ChatSession | None:
    """The chat a request asks its reply to be sent in: None for "response"; "chat" is
    the first main chat (main_channels.py), anything else a channel's name."""
    if deliver == "response":
        return None
    sessions: dict[str, ChatSession] = request.app.state.chats
    session = main_chats(request.app).first if deliver == "chat" else sessions.get(deliver)
    if session is None:
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE, f"No chat channel is set up for {deliver!r}"
        )
    return session


async def answer(request: Request, conv: Conversation, body: AskRequest) -> tuple[str, list[dict]]:
    """One request of the user's, to its end: the reply with what waits listed under it,
    then each plan they just approved, run as a request of its own."""
    agent: Agent = request.app.state.agent
    language = request.app.state.settings.language
    files = [file.attachment() for file in body.files]
    try:
        reply = await agent.ask(
            conv, body.text.strip(), body.context, display=body.display, files=files or None
        )
        texts = [with_waiting(reply.text, reply.actions, conv, language)]
        actions = list(reply.actions)
        while conv.plans:
            # Clean, so it can act in a row, and carrying the plan, so the writes it spells
            # out run without another go. It is still not the user's own message: what only
            # they may ask for (needs_user_request) waits for them.
            plan = " ".join(conv.plans.pop(0).split())
            done = await agent.ask(
                conv,
                f"{PLAN_TAG} {plan}]",
                display=body.display,
                scheduled=True,
                approved_plan=plan,
            )
            texts.append(with_waiting(done.text, done.actions, conv, language))
            actions += done.actions
    except BaseException:
        # A turn that failed never showed its writes: they must not run on a later yes.
        conv.drop_unshown()
        conv.plans.clear()
        raise
    return "\n\n".join(texts), actions


def log_setup(settings: Settings, tools: set[str], running: dict[str, bool]) -> None:
    """Two lines at startup, what is on and what is off, for whoever reads the log to see
    why the agent does or doesn't do something. ``tools``: the tools that were built, which
    say more than the settings (a library that is missing, a key that can't be used);
    ``running``: what only the started app knows (a job that needs a way to reach the
    user)."""

    def built(tool: str, wanted: object) -> bool:
        return tool in tools if tools else bool(wanted)

    devices = has_home_devices(settings) or bool(
        settings.nuki_api_token
        or settings.netatmo_client_id
        or settings.cameras_rtsp
        or settings.petkit_username
        or settings.android_tv_host
        or settings.apple_devices.strip()
    )
    parts = {
        f"model ({settings.llm_provider}, {settings.llm_model})": True,
        "Claude subscription": settings.subscription_enabled,
        "ChatGPT subscription": settings.chatgpt_enabled,
        "GitHub Copilot subscription": settings.copilot_enabled,
        f"web search ({settings.web_search_backend})": built(
            "web_search", settings.web_search_enabled
        ),
        "web pages": built("open_web_page", settings.web_pages_enabled),
        "investigations": built("domain_lookup", settings.investigations_enabled),
        "remote browser": built("browser_open", settings.browser_cdp_host),
        f"memory ({settings.memory_store})": built("remember", settings.memory_store != "off"),
        f"journal ({settings.journal_keep_days} days)": settings.journal_keep_days > 0,
        "calendar": built("get_calendar_events", settings.caldav_url),
        f"mail ({len(settings.mail_accounts)})": bool(settings.mail_accounts),
        "documents": built("list_saved_files", settings.documents_enabled),
        f"drives ({len(settings.drives)})": settings.drives_enabled,
        f"connectors ({len(settings.mcp_servers)})": bool(settings.mcp_servers),
        knowledge_base(settings): bool(settings.kb_url and kb_store.kb_token(settings)),
        "memory as notes": memory_notes_folder(settings) is not None,
        "GitHub": settings.github_token is not None,
        "iCloud apps": built("get_reminders", settings.icloud_apple_id),
        "home devices": devices,
        **running,
    }
    log.info("on: %s", ", ".join(name for name, on in parts.items() if on))
    log.info("off: %s", ", ".join(name.split(" (")[0] for name, on in parts.items() if not on))


def knowledge_base(settings: Settings) -> str:
    """The knowledge base in the startup log, with where its notes are."""
    if kb_store.on_server(settings):
        return "knowledge base (notes on this server)"
    if kb_store.in_folder(settings):
        return "knowledge base (synced folder)"
    return "knowledge base (KB_REPO)" if settings.kb_repo else "knowledge base"


class ConfigError(ValueError):
    """The settings can't be used; the message says which and why, never their values."""


def load_settings() -> Settings:
    """The settings, or one line per mistake. pydantic's own message quotes what it was
    given, which for a rule on several settings is the start of the first of them, the API
    token: none of that belongs in a log."""
    try:
        return get_settings()
    except ValidationError as exc:
        lines = [
            f"- {'.'.join(str(part) for part in error['loc']).upper() or 'settings'}: "
            f"{error['msg'].removeprefix('Value error, ')}"
            for error in exc.errors(include_input=False, include_context=False, include_url=False)
        ]
        raise ConfigError("The settings (.env) can't be used:\n" + "\n".join(lines)) from None


def restart_supervised() -> bool:
    """Whether something starts the agent again once it stops: Docker, whose every compose
    file here says ``restart: unless-stopped``."""
    return Path("/.dockerenv").exists()


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncIterator[None]:
    base = load_settings()
    # What the user set in the Lineup app's Configure sheets (feature_settings.py), then the
    # features they switched there (hub_features.py), win over .env.
    env = with_app_settings(base)
    opt_in_meals(env)
    opt_in_goals(env)
    settings = with_choices(env)
    ha = None
    if settings.ha_token:
        # Its address set from the app: every connection checked, on the home network only.
        ha = HomeAssistantClient(
            settings.ha_url,
            settings.ha_token.get_secret_value(),
            settings.ha_timeout_seconds,
            proxy=settings.ha_proxy_url,
            transport=transport_for(settings, "HA_URL", proxy=settings.ha_proxy_url),
        )
    http = httpx.AsyncClient(timeout=settings.open_meteo_timeout_seconds)
    # The Claude tokens renewed from the user's phone, before anything answers (sign_ins.py).
    TOKENS.open(Path(settings.data_dir) / CLAUDE_TOKENS_FILE)
    # Every personal account (.env's and the app's), and the mailboxes they give: what the
    # features that need one are set up from (accounts.py).
    accounts = open_accounts(settings, http)
    settings = accounts.effective(settings)
    app.state.accounts = accounts
    app.state.settings = settings
    app.state.ha = ha
    app.state.http = http
    home = home_network_client(settings) if has_home_devices(settings) else None
    await load_crypt_patterns(settings, http)
    # The hub for the Lineup app (docs/hub.md): its store first, for the pairing tool.
    app.state.hub = open_hub(app, settings.hub_path) if settings.hub_enabled else None
    # The assistant's name, persona and face set in the app (hub_identity.py).
    open_faces(app, settings.hub_path if settings.hub_enabled else None)
    app.state.assistant_started_as = settings.assistant_name
    # The optional services a warden turns on (deploy/hostinger.yml, service_switches.py).
    app.state.service_switches = open_switches(settings.service_switches_dir)
    app.state.hub_switches = open_features(app, env, base) if settings.hub_enabled else None
    # Docker starts the agent again once it stops (restart: unless-stopped): the app may
    # ask for that restart when a setting waits for it (hub_feature_settings.py).
    app.state.restart_available = restart_supervised()
    # Root's supervisor, which adds a part of the server on a paired app's confirmed tap
    # (server_bricks.py): kept here, out of every tool's reach.
    app.state.supervisor = open_supervisor(settings)
    # Where the user is, from Lineup (docs/location.md): before the agent, for its tools.
    location = open_location(app, settings, home_today_of(settings), place_namer(settings, http))
    # Code of the owner's own: tools, loops, routes, prompt words (docs/plugins.md).
    plugins = load_plugins(settings, http)
    app.state.plugins = plugins
    app.state.agent = build_agent(
        settings, ha, http, home, app.state.hub, location, accounts, plugins=plugins
    )
    name_expressions(app)
    plugins.serve(app)
    # More models added in the app, and the one picked to answer (llm_models.py).
    app.state.models = None
    agent = app.state.agent
    if app.state.hub is not None and settings.models_in_app and isinstance(agent, Agent):
        app.state.models = open_models(
            settings, agent.brain, agent.use, getattr(agent.tools, "background", None)
        )
    # The Features list says which model answers once Models is off (hub_features.py).
    app.state.feature_notes = {"models": lambda language: models_off_note(settings, language)}
    # The engine's program (Claude Code), fetched at the first start, checked at each.
    await asyncio.to_thread(erase_leftovers, settings)
    app.state.engine_program = engine_program(settings)
    if app.state.engine_program is not None:
        app.state.engine_program.start()
    if app.state.models is not None:
        app.state.models.start_programs()
    app.state.store = ConversationStore(settings.conversation_ttl_seconds)
    registry = getattr(app.state.agent, "tools", None)
    # The Withings login from a link (withings_callback), when WITHINGS_LOGIN_LINK is on.
    app.state.withings_login = getattr(registry, "withings_login", None)
    # The bank connector (hub_banking.py, banking_callback); its consent warnings go to the user.
    app.state.banking = getattr(registry, "banking", None)
    if app.state.banking is not None:

        async def tell_banking(title: str, text: str) -> None:
            # A transfer's label is whatever its sender wrote: told as others' words.
            await tell_from_web(app, title, text)

        app.state.banking.tell = tell_banking
    # The Qonto screen (hub_qonto.py), over the Qonto connectors of MCP_SERVERS.
    app.state.qonto = qonto_board(getattr(registry, "connectors", None))
    hub_tasks = start_hub(app, settings, http, registry)
    if app.state.hub is not None and app.state.supervisor is not None:
        app.state.hub_features.add("server_bricks")
    if app.state.models is not None:
        app.state.hub_features.add("models")
    autonomy = getattr(registry, "autonomy", None)
    app.state.store.on_declined = on_declined(registry)
    try:
        if restored := restore_conversations(app.state.store, settings):
            log.info("%d chat conversation(s) restored", restored)
    except OSError as exc:
        log.warning("Could not restore the saved conversations: %s", exc)
    app.state.ntfy = None
    if settings.ntfy_url:
        token = settings.ntfy_token.get_secret_value() if settings.ntfy_token else None
        reach = client_for(settings, "NTFY_URL", http)
        app.state.ntfy = Ntfy(reach, settings.ntfy_url, token)
    # The chat channels (docs/chat.md): each listens for the user's messages, and is where
    # what the agent says by itself goes first.
    built = build_channels(settings, http)
    # A WAHA session stuck after a drop is restarted; when it can't be, Lineup says so.
    app.state.whatsapp_watchdog = built.watchdog
    if built.watchdog is not None and app.state.hub is not None:
        watch_whatsapp(app, built.watchdog)
    # The app's own chat comes last: with MAIN_CHANNELS empty, WhatsApp or Telegram stays
    # first for what the assistant says by itself (main_channels.py).
    app_chat = start_app_chat(app, settings, http)
    app.state.chats = build_sessions(app, [*built.channels, *([app_chat] if app_chat else [])])
    listening = [asyncio.create_task(loop) for loop in built.loops]
    listening += [asyncio.create_task(s.tracker.run()) for s in app.state.chats.values()]
    if app.state.chats:
        log.info("chat channels: %s", ", ".join(app.state.chats))
    # Where what the agent says by itself and the code's questions go (main_channels.py).
    main_chats = open_main_chats(settings, app.state.chats, app.state.hub is not None)
    app.state.main_chats = main_chats
    if app.state.hub is not None:
        app.state.hub_features.add("main_channels")
    if app.state.chats:
        log.info("main chats: %s", ", ".join(main_chats.choice.main()))
    app.state.delivery = build_delivery(settings, app.state.ntfy, main=main_chats)
    plugins.teller = lambda title, text: tell_user(app, title, text)
    if isinstance(autonomy, Autonomy):
        ask_about_standing_approvals(main_chats, autonomy)
    if isinstance(outbox := getattr(registry, "mail_outbox", None), MailOutbox):
        mail_sends_in_chats(app.state.chats, outbox, settings.language)
    # What the tools keep doing in the background (a drive's index kept fresh), and the
    # tasks the agent starts by itself.
    background = list(getattr(registry, "jobs", []))
    watching_follow_ups = None
    if isinstance(followups := getattr(registry, "followups", None), FollowUps):
        watching_follow_ups = follow_ups_in_chat(main_chats, followups, settings.timezone)
        if watching_follow_ups is not None:
            background.append(watching_follow_ups)
    sentinel = getattr(registry, "sentinel", None)
    if isinstance(sentinel, Sentinel):
        out = sentinel_outbox(app, sentinel)
        background.append(lambda: sentinel.watch(out))
    if (runner := build_task_runner(app, http)) is not None:
        background.append(runner.run)
        if location is not None:
            # An arrival or a departure starts the tasks waiting for it (on_zone).
            location.store.observe(runner.on_zone)
    app.state.task_runner = runner
    app.state.mail_watch = build_mail_watch(app, getattr(registry, "mail_told", None))
    if app.state.mail_watch is not None:
        background.append(app.state.mail_watch.run)
        watch = app.state.mail_watch
        accounts.listeners.append(
            lambda: watch.update([a for a in accounts.mail_accounts() if a.realtime])
        )
    if app.state.hub is not None and settings.accounts_in_app:
        app.state.hub_features.add("accounts")
        outbox = app.state.mail_outbox

        def sending_listed() -> None:
            """Sending is listed while a mailbox of the list can send (after the tools'
            listener, which gives the outbox the new mailboxes)."""
            if mail_can_send(outbox):
                app.state.hub_features.add("mail_send")
            else:
                app.state.hub_features.discard("mail_send")

        if outbox is not None:
            accounts.listeners.append(sending_listed)
    if location is not None and location.history is not None:
        background.append(location.history.purge_forever)
    # A phone on regular tracking gone quiet: one message with its last position.
    if (lost_phone := lost_phone_watch(app, location)) is not None:
        background.append(lost_phone.run)
    # Coding jobs, the coder's permission prompts and the nightly review (docs/jobs.md).
    app.state.coder_approvals = None
    app.state.progress_tracker = None
    job_runner = start_jobs(app, http, background)
    start_sign_in_watch(app, settings, http, background)
    # Startup reviews: their verdicts and memos in the chat (docs/startup-reviews.md).
    startup_reviews = start_startup_reviews(app, background)
    # Long navigations in a tab of their own: their reports in the chat (docs/browser.md).
    start_browser_runs(app, background)
    # The night's dream, told by the morning briefing (docs/dreams.md).
    app.state.dreamer = start_dreams(app, http, background)
    # The notes from the coding sessions, each morning (docs/knowledge.md).
    start_session_notes(app, http, background)
    start_own_notes(app, http, background)
    # The server's updates, on the user's say-so (docs/updates.md).
    app.state.self_update = start_self_update(app, http, background)
    # What the night learns of the user, told by the briefing too; it runs after the dream.
    foresight = getattr(registry, "foresight", None)
    app.state.foresight = foresight if app.state.dreamer is not None else None
    night_features = serve_portrait_and_dreams(app, registry)
    if app.state.hub is not None:
        app.state.hub_features |= night_features
        # What the Lineup app hands to the assistant: a request answered in the chat, a
        # handoff sent to a coding job (hub_assistant.py).
        ask = (lambda text: ask_from_app(app, text)) if app.state.chats else None
        app.state.hub_features |= open_assistant(app, ask, job_runner)
    if app.state.service_switches is not None:
        # The warden changes .env when a service is switched: the agent starts again on it.
        background.append(lambda: watch_settings(Path(".env")))
    jobs = [asyncio.create_task(job()) for job in background]
    if (follow := mail_follows_accounts(app, registry, settings, main_chats, jobs)) is not None:
        accounts.listeners.append(follow)
    # Home devices: the departure check and the pet supplies watch (docs/home-devices.md).
    devices = getattr(registry, "devices", {})
    app.state.departure = None
    app.state.hub_locator = None
    locator = phone_locator(app, location)
    if settings.departure_check and isinstance(registry, ToolRegistry):
        check = Departure(
            registry,
            language=settings.language,
            tv_name=settings.android_tv_name,
            car_wait_seconds=settings.car_left_wait_seconds,
            state_file=Path(settings.data_dir) / "departure.json",
            timezone=settings.timezone,
            on_leaving_home=settings.departure_on_leaving_home and location is not None,
            wifi_device=departure_wifi_device(settings),
            wifi_minutes=settings.departure_wifi_minutes,
            wifi_hours=(settings.departure_wifi_from_hour, settings.departure_wifi_to_hour),
            whereabouts=Whereabouts(location),
            locate=locator.ask if locator is not None else None,
        )
        app.state.departure = check if check.watches_something else None
        if check.watches_wifi and app.state.departure is not None:
            app.state.hub_locator = locator
        if app.state.departure is not None:
            jobs += watch_departures(app, check, location, settings.departure_wifi_poll_seconds)
    if isinstance(sentinel, Sentinel):
        join_sentinel_presence(app, sentinel, locator, location)
    if (alerts := getattr(registry, "activity_alerts", None)) is not None:
        alert_title = strings(settings.language).activity_alert_title

        async def send_alert(text: str) -> bool:
            try:
                await tell_user(app, alert_title, text)
            except (NotifyError, httpx.HTTPError) as exc:
                # Not said: the alert is tried again on the next round.
                log.warning("Activity alert not sent: %s", exc)
                return False
            return True

        jobs.append(asyncio.create_task(alerts.watch(send_alert, ask_in_main_chats(app, alerts))))
    # Searches and prices followed across sites (docs/watches.md).
    app.state.watch_task = start_watches(app, getattr(registry, "watches", None))
    if app.state.watch_task is not None:
        jobs.append(app.state.watch_task)
    if (pets := build_pet_alerts(settings, devices)) is not None:
        title = strings(settings.language).pet_alert_title
        jobs.append(
            asyncio.create_task(
                pets.watch(lambda text: tell_user(app, title, text), ask_in_main_chats(app, pets))
            )
        )
    if isinstance(registry, ToolRegistry):
        # What what_i_can_do says runs by itself.
        registry.watching.update(
            {
                "activity_alerts": alerts is not None,
                "departure": app.state.departure is not None,
                "pet_alerts": pets is not None,
                "tasks": runner is not None and runner.has_tasks,
                "nightly_review": job_runner is not None and bool(settings.review_repo),
                "dreams": app.state.dreamer is not None,
                "foresight": app.state.foresight is not None,
                "standing_approvals": registry.autonomy is not None,
                "follow_ups": watching_follow_ups is not None,
                "mail_realtime": app.state.mail_watch is not None,
                "sentinel": isinstance(sentinel, Sentinel),
                "watches": app.state.watch_task is not None,
                "handoff_wakes": getattr(app.state, "handoff_wakes", None) is not None,
            }
        )
    log_setup(
        settings,
        registry.names() if isinstance(registry, ToolRegistry) else set(),
        {
            "Home Assistant": ha is not None,
            "tasks the agent runs by itself": runner is not None and runner.has_tasks,
            "automations": getattr(app.state, "hub_automations", None) is not None,
            "new mail as it arrives (IMAP IDLE)": app.state.mail_watch is not None,
            "coding jobs": job_runner is not None,
            "startup reviews": startup_reviews is not None,
            "chat (" + ", ".join(app.state.chats) + ")" if app.state.chats else "chat": bool(
                app.state.chats
            ),
            "push notifications (ntfy)": app.state.ntfy is not None,
            "departure check": app.state.departure is not None,
            "activity alerts": alerts is not None,
            "pet supplies alerts": pets is not None,
            "nightly review": job_runner is not None and bool(settings.review_repo),
            "night dreams": app.state.dreamer is not None,
            "foresight": app.state.foresight is not None,
        },
    )
    if app_chat is not None and (resumed := app_chat.resume_answers()):
        # Every chat's code questions are wired by now: their answers find their handler.
        log.info("%d answer(s) taken in the app before the restart run now", resumed)
    watchdog = LoopWatchdog()
    watchdog.start()
    try:
        yield
    finally:
        await watchdog.stop()
        if app.state.engine_program is not None:
            await app.state.engine_program.stop()
        if app.state.models is not None:
            await app.state.models.stop_programs()
        # First, while the channels can still say an answer was cut short.
        for task in listening:
            task.cancel()
        await asyncio.gather(*listening, return_exceptions=True)
        for job in jobs:
            job.cancel()
        await asyncio.gather(*jobs, return_exceptions=True)
        await plugins.stop()
        plugins.withdraw(app)
        if (outbox := getattr(app.state, "mail_outbox", None)) is not None:
            # A held email is not sent once the server stops.
            await outbox.aclose()
        if (requests := getattr(app.state, "assistant_requests", None)) is not None:
            await requests.aclose()
        if app_chat is not None:
            await app_chat.aclose()
            app_chat.log.close()
        await stop_hub(app, hub_tasks)
        if location is not None and location.history is not None:
            location.history.close()
        if job_runner is not None:
            await job_runner.aclose()
        if startup_reviews is not None:
            await startup_reviews.aclose()
        if "petkit" in devices:
            await devices["petkit"].aclose()
        if ha is not None:
            await ha.aclose()
        if home is not None:
            await home.aclose()
        await accounts.close()
        await http.aclose()


# FastAPI would serve /docs, /redoc and /openapi.json to anyone, without the token: they
# are off, and the three routes below answer only with API_DOCS=true.
app = FastAPI(
    title="Lineup",
    version=__version__,
    lifespan=lifespan,
    docs_url=None,
    redoc_url=None,
    openapi_url=None,
)
app.include_router(lineup_web_router)
app.include_router(lineup_links_router)
# The remote browser's door, when its page has no login of its own (BROWSER_DOOR).
app.include_router(browser_door_router)
_bearer = HTTPBearer(auto_error=False)
# The hub for the Lineup app, under /hub/v1 (docs/hub-api.md): 404 while HUB_ENABLED is off.
install_hub(app)
app.include_router(hub_space_router)
app.include_router(hub_features_router)
app.include_router(hub_feature_settings_router)
app.include_router(hub_connector_sign_in_router)
app.include_router(hub_handoff_trust_router)
app.include_router(hub_handoff_sessions_router)
app.include_router(main_channels_router)
app.include_router(hub_cache_router)
app.include_router(hub_notes_router)
app.include_router(hub_assistant_router)
app.include_router(hub_chat_router)
app.include_router(hub_kb_router)
app.include_router(session_notes_router)
app.include_router(note_merges_router)
app.include_router(hub_whatsapp_router)
app.include_router(hub_browser_door_router)
app.include_router(hub_password_fill_router)
app.include_router(hub_push_router)
app.include_router(hub_autonomy_router)
app.include_router(hub_followups_router)
app.include_router(hub_mail_router)
app.include_router(hub_mail_automations_router)
app.include_router(hub_mail_send_router)
app.include_router(hub_payments_router)
app.include_router(hub_payments_setup_router)
app.include_router(hub_accounts_router)
app.include_router(hub_banking_router)
app.include_router(hub_qonto_router)
app.include_router(hub_models_router)
app.include_router(hub_portrait_router)
app.include_router(hub_dreams_router)
app.include_router(hub_sentinel_router)
app.include_router(self_update_router)
app.include_router(server_bricks_router)
app.include_router(hub_guides_router)
app.include_router(hub_meals_router)
app.include_router(hub_goals_router)
app.include_router(hub_health_profile_router)
app.include_router(hub_animal_translation_router)
app.include_router(hub_health_router)
app.include_router(hub_usage_router)
app.include_router(hub_projects_router)
app.include_router(hub_browser_exits_router)
app.include_router(hub_watches_router)
app.include_router(hub_location_router)
app.include_router(hub_passkeys_router)
app.include_router(hub_proof_router)
# Before the sessions' own routes: /sessions/remote is no session id.
app.include_router(hub_session_changes_router)
app.include_router(hub_worktree_manage_router)
app.include_router(hub_agent_clis_router)
app.include_router(hub_agent_mcp_router)
app.include_router(hub_agent_accounts_router)
app.include_router(hub_session_stats_router)
app.include_router(hub_dev_servers_router)
app.include_router(hub_session_git_router)
app.include_router(hub_session_files_router)
app.include_router(hub_session_rewind_router)
app.include_router(hub_composer_aids_router)
app.include_router(hub_terminals_router)
app.include_router(hub_sessions_remote_router)
app.include_router(hub_queue_routes_router)
app.include_router(hub_automations_router)
app.include_router(hub_session_drafts_router)
app.include_router(hub_session_ci_watch_router)
app.include_router(hub_session_handover_router)
app.include_router(hub_session_workers_router)
app.include_router(hub_session_usage_router)
app.include_router(hub_computers_router)
app.include_router(hub_computer_setup_router)
app.include_router(hub_session_live_router)
app.include_router(hub_sessions_router)
app.include_router(hub_github_router)
app.include_router(hub_pr_files_router)
app.include_router(hub_pr_notes_router)
app.include_router(hub_pr_actions_router)
app.include_router(hub_pr_force_router)
app.include_router(hub_pr_stacks_router)
app.include_router(hub_pr_threads_router)
app.include_router(hub_deployments_router)
app.include_router(hub_dev_router)
app.include_router(hub_repos_router)
app.include_router(hub_trackers_router)
app.include_router(hub_github_projects_router)
app.include_router(hub_mcp_router)
app.include_router(hub_mcp_sign_in_router)
app.include_router(mcp_well_known_router)
app.include_router(hub_webhook_router)
app.include_router(hub_overview_router)
app.include_router(hub_needs_you_router)
app.include_router(hub_identity_router)


def require_api_docs(request: Request) -> None:
    if not request.app.state.settings.api_docs:
        raise HTTPException(status.HTTP_404_NOT_FOUND)


@app.get("/openapi.json", include_in_schema=False, dependencies=[Depends(require_api_docs)])
async def openapi_schema(request: Request) -> JSONResponse:
    return JSONResponse(request.app.openapi())


@app.get("/docs", include_in_schema=False, dependencies=[Depends(require_api_docs)])
async def swagger_page(request: Request) -> Response:
    return get_swagger_ui_html(openapi_url="/openapi.json", title=request.app.title)


@app.get("/redoc", include_in_schema=False, dependencies=[Depends(require_api_docs)])
async def redoc_page(request: Request) -> Response:
    return get_redoc_html(openapi_url="/openapi.json", title=request.app.title)


@app.exception_handler(LLMError)
async def model_failed(request: Request, exc: LLMError) -> JSONResponse:
    """The model's server is down or refused the request: said in one line, to the client
    and in the log, instead of a crash."""
    log.error("The model could not answer: %s", exc)
    return JSONResponse({"detail": str(exc)}, status_code=status.HTTP_502_BAD_GATEWAY)


def require_token(
    request: Request, creds: HTTPAuthorizationCredentials | None = Depends(_bearer)
) -> None:
    expected = request.app.state.settings.agent_api_token.get_secret_value()
    if creds is None or not secrets.compare_digest(creds.credentials, expected):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid or missing token")


def require_coder_token(
    request: Request, creds: HTTPAuthorizationCredentials | None = Depends(_bearer)
) -> None:
    """The coder's own token: the one the agent uses to reach it, used the other way."""
    expected = request.app.state.settings.coder_token
    if (
        expected is None
        or creds is None
        or not secrets.compare_digest(creds.credentials, expected.get_secret_value())
    ):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid or missing token")


@app.post("/coder/permission", dependencies=[Depends(require_coder_token)])
async def coder_permission(request: Request) -> dict:
    """A permission prompt of the coder's Claude Code, asked to the user (coder_approvals);
    {} leaves it to the Claude app."""
    approvals: Approvals | None = getattr(request.app.state, "coder_approvals", None)
    try:
        body = await request.json()
    except ValueError:
        body = None
    if approvals is None or not isinstance(body, dict):
        return {}
    return await approvals.ask(body)


@app.get("/health")
async def health(request: Request) -> dict[str, str]:
    """Without the token: only that the agent answers, and how far its engine's program is
    (waiting, installing, ready, failed; the setup page shows it), never why it failed."""
    answer = {"status": "ok", "version": __version__}
    if (program := getattr(request.app.state, "engine_program", None)) is not None:
        answer["engine"] = program.state
    return answer


@app.get("/s/{token}/{name}", include_in_schema=False)
async def shared_image(token: str, name: str) -> Response:
    """A picture put online for a reverse image search, while its link lasts: no bearer
    token, as the search engines fetch it; the address itself is the secret."""
    shared = LINKS.get(token)
    if shared is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND)
    return Response(
        shared.data,
        media_type=shared.mimetype,
        headers={"Cache-Control": "no-store", "X-Robots-Tag": "noindex, noarchive"},
    )


ICLOUD_PAGE = """<!doctype html>
<html lang="{lang}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>{title}</title>
<style>body{{font-family:-apple-system,system-ui,sans-serif;max-width:26rem;margin:3rem auto;
padding:0 1rem;line-height:1.4}}input,button{{font-size:1.1rem;width:100%;padding:.6rem;
margin:.4rem 0;box-sizing:border-box}}</style></head><body>
<h1>{title}</h1>
<p>{intro}</p>
<form method="post" action="{action}" autocomplete="off">
<input type="hidden" name="state" value="{state}">
<input type="password" name="password" autocomplete="current-password" required autofocus>
<button type="submit">{button}</button>
</form></body></html>
"""
ICLOUD_PAGE_MAX_BYTES = 4096
# The page loads nothing, runs no script, can't be framed and posts only to itself.
ICLOUD_PAGE_HEADERS = {
    "Cache-Control": "no-store",
    "Referrer-Policy": "no-referrer",
    "X-Frame-Options": "DENY",
    "Content-Security-Policy": (
        "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; "
        "frame-ancestors 'none'; base-uri 'none'"
    ),
}


def _icloud_login_of(request: Request, state: str) -> AppleLogin:
    """The login this link redoes: the iCloud apps' or an iCloud Drive's. Any of them for a
    link none knows: the page then says it is expired."""
    tools = getattr(request.app.state.agent, "tools", None)
    found = [getattr(tools, "icloud_login", None), *getattr(tools, "drive_logins", [])]
    logins = [login for login in found if isinstance(login, AppleLogin)]
    if not logins:
        raise HTTPException(status.HTTP_404_NOT_FOUND)
    return next((login for login in logins if login.link_valid(state)), logins[0])


async def body_within(request: Request, cap: int) -> bytes | None:
    """The body, or None once it is over cap: refused on its announced length, else read
    by chunks and left unread past the cap, so an endless body is never held whole."""
    try:
        announced = int(request.headers.get("content-length") or 0)
    except ValueError:
        return None
    if announced > cap:
        return None
    body = bytearray()
    async for chunk in request.stream():
        body += chunk
        if len(body) > cap:
            return None
    return bytes(body)


def _icloud_answer(request: Request, text: str, code: int = 200) -> Response:
    settings: Settings = request.app.state.settings
    return Response(
        text.format(assistant=settings.assistant_name),
        status_code=code,
        media_type="text/plain; charset=utf-8",
        headers=ICLOUD_PAGE_HEADERS,
    )


@app.get(ICloudLogin.PAGE_PATH, include_in_schema=False)
async def icloud_login_page(request: Request, state: str = "") -> Response:
    """The page of icloud_login's and icloud_drive_login's links, where the user types the
    Apple ID password. No bearer token: the one-time link is the secret, and the page only
    reaches Apple."""
    login = _icloud_login_of(request, state)
    s = strings(request.app.state.settings.language)
    if not login.link_valid(state):
        return _icloud_answer(request, s.icloud_link_expired, status.HTTP_400_BAD_REQUEST)
    page = ICLOUD_PAGE.format(
        lang=html.escape(request.app.state.settings.language),
        title=html.escape(s.icloud_page_title),
        intro=getattr(s, login.PAGE_INTRO).format(apple_id=html.escape(login.apple_id)),
        button=html.escape(s.icloud_page_button),
        action=html.escape(ICloudLogin.PAGE_PATH),
        state=html.escape(state),
    )
    return Response(page, media_type="text/html; charset=utf-8", headers=ICLOUD_PAGE_HEADERS)


@app.post(ICloudLogin.PAGE_PATH, include_in_schema=False)
async def icloud_login_submit(request: Request) -> Response:
    """The password, posted from the page: it goes to Apple (through rclone for an iCloud
    Drive), and the agent neither keeps nor logs it. The link is spent whatever Apple
    answers."""
    _icloud_login_of(request, "")
    s = strings(request.app.state.settings.language)
    body = await body_within(request, ICLOUD_PAGE_MAX_BYTES)
    if body is None:
        return _icloud_answer(request, s.icloud_page_too_long, status.HTTP_413_CONTENT_TOO_LARGE)
    form = parse_qs(body.decode("utf-8", "replace"), keep_blank_values=True)
    state = (form.get("state") or [""])[0]
    password = (form.get("password") or [""])[0]
    try:
        outcome = await _icloud_login_of(request, state).submit_password(state, password)
    except ToolError as exc:
        log.warning("iCloud login page refused: %s", exc)
        return _icloud_answer(request, s.icloud_login_failed, status.HTTP_400_BAD_REQUEST)
    if outcome == "connected":
        return _icloud_answer(request, s.icloud_connected)
    return _icloud_answer(request, s.icloud_code_sent)


CLAUDE_PAGE = """<!doctype html>
<html lang="{lang}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>{title}</title>
<style>body{{font-family:-apple-system,system-ui,sans-serif;max-width:26rem;margin:3rem auto;
padding:0 1rem;line-height:1.4}}input,button{{font-size:1.1rem;width:100%;padding:.6rem;
margin:.4rem 0;box-sizing:border-box}}</style></head><body>
<h1>{title}</h1>
{refused}<p>1. <a href="{address}" target="_blank" rel="noopener noreferrer">{open}</a></p>
<form method="post" action="{action}" autocomplete="off">
<input type="hidden" name="state" value="{state}">
<label for="code">2. {code}</label>
<input type="text" id="code" name="code" autocapitalize="off" autocorrect="off"
 spellcheck="false" required>
<button type="submit">{button}</button>
</form></body></html>
"""


def _claude_login_of(request: Request, state: str) -> SignInLinks:
    """The sign-in this link renews: the coder's login or a model's token. Any of them for a
    link neither knows: the page then says it is expired."""
    tools = getattr(request.app.state.agent, "tools", None)
    logins = [
        login
        for name in ("claude_login", "token_login")
        if isinstance(login := getattr(tools, name, None), SignInLinks) and login.page_url
    ]
    if not logins:
        raise HTTPException(status.HTTP_404_NOT_FOUND)
    return next((login for login in logins if login.link_valid(state)), logins[0])


async def _claude_page(
    request: Request, login: SignInLinks, state: str, refused: bool = False
) -> Response:
    language = request.app.state.settings.language
    s = strings(language)
    if not login.link_valid(state):
        return _icloud_answer(request, s.claude_link_expired, status.HTTP_400_BAD_REQUEST)
    try:
        address = await login.address()
    except ToolError as exc:
        log.warning("Claude login page: %s", exc)
        return _icloud_answer(request, s.claude_login_unavailable, status.HTTP_502_BAD_GATEWAY)
    page = CLAUDE_PAGE.format(
        lang=html.escape(language),
        title=html.escape(s.claude_login_title),
        refused=f"<p><b>{html.escape(s.claude_page_refused)}</b></p>\n" if refused else "",
        address=html.escape(address),
        open=html.escape(s.claude_page_open),
        action=html.escape(ClaudeLogin.PAGE_PATH),
        state=html.escape(state),
        code=html.escape(s.claude_page_code),
        button=html.escape(s.claude_page_button),
    )
    return Response(
        page,
        status_code=status.HTTP_400_BAD_REQUEST if refused else status.HTTP_200_OK,
        media_type="text/html; charset=utf-8",
        headers=ICLOUD_PAGE_HEADERS,
    )


@app.get(ClaudeLogin.PAGE_PATH, include_in_schema=False)
async def claude_login_page(request: Request, state: str = "") -> Response:
    """The page of claude_login's link: Claude's sign-in, then the code it shows. No bearer
    token: the one-time link is the secret."""
    return await _claude_page(request, _claude_login_of(request, state), state)


@app.post(ClaudeLogin.PAGE_PATH, include_in_schema=False)
async def claude_login_submit(request: Request) -> Response:
    """The code, posted from the page: it goes to the coder, and is neither kept nor logged."""
    _claude_login_of(request, "")
    s = strings(request.app.state.settings.language)
    body = await body_within(request, ICLOUD_PAGE_MAX_BYTES)
    if body is None:
        return _icloud_answer(request, s.icloud_page_too_long, status.HTTP_413_CONTENT_TOO_LARGE)
    form = parse_qs(body.decode("utf-8", "replace"), keep_blank_values=True)
    state = (form.get("state") or [""])[0]
    login = _claude_login_of(request, state)
    if not login.link_valid(state):
        return _icloud_answer(request, s.claude_link_expired, status.HTTP_400_BAD_REQUEST)
    try:
        accepted = await login.submit(state, (form.get("code") or [""])[0])
    except ToolError as exc:
        log.warning("Claude login page: %s", exc)
        accepted = False
    if accepted:
        return _icloud_answer(request, s.claude_connected)
    return await _claude_page(request, login, state, refused=True)


@app.get(WithingsLogin.CALLBACK_PATH, include_in_schema=False)
async def withings_callback(
    request: Request, state: str = "", code: str = "", error: str = ""
) -> Response:
    """Where Withings sends the user back after a login from withings_login's link: the link's
    state, used once, lets the code in; nothing else does."""
    login: WithingsLogin | None = getattr(request.app.state, "withings_login", None)
    if login is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND)
    words = strings(request.app.state.settings.language)
    if error or not code or not state:
        text, code_status = words.withings_login_cancelled, status.HTTP_400_BAD_REQUEST
    else:
        try:
            await login.finish(state, code)
            text, code_status = words.withings_login_done, status.HTTP_200_OK
        except ToolError as exc:
            log.warning("Withings login failed: %s", exc)
            text, code_status = words.withings_login_failed, status.HTTP_400_BAD_REQUEST
    return Response(
        text,
        status_code=code_status,
        media_type="text/plain; charset=utf-8",
        headers={"Cache-Control": "no-store", "Referrer-Policy": "no-referrer"},
    )


@app.get(BANKING_CALLBACK_PATH, include_in_schema=False)
async def banking_callback(
    request: Request, state: str = "", code: str = "", error: str = ""
) -> Response:
    """Where the bank sends the browser back after a consent (hub_banking.py): only a
    waiting flow's single-use state lets the code in. Then on to the app's Bank accounts
    screen, which reads how the flow ended; a flow the native app started goes back to the
    app's own URL scheme, which closes its sign-in sheet."""
    banking: Banking | None = getattr(request.app.state, "banking", None)
    flow = await banking.callback(state, code, error) if banking and state else None
    if flow is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND)
    back = BANKING_APP_RETURN_URL if flow.return_to == "app" else BANKING_RETURN_PATH
    return Response(
        status_code=status.HTTP_303_SEE_OTHER,
        headers={
            "Location": f"{back}?flow={flow.id}",
            "Cache-Control": "no-store",
            "Referrer-Policy": "no-referrer",
        },
    )


@app.get(GOOGLE_CALLBACK_PATH, include_in_schema=False)
async def google_account_callback(
    request: Request, state: str = "", code: str = "", error: str = ""
) -> Response:
    """Where Google sends the browser back after the web app's sign-in (hub_accounts.py):
    only a waiting flow's single-use state lets the code in. Then on to the web app's
    Accounts screen, which reads how the flow ended."""
    accounts: AccountsRuntime | None = getattr(request.app.state, "accounts", None)
    flow = await accounts.google_callback(state, code, error) if accounts and state else None
    if flow is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND)
    return Response(
        status_code=status.HTTP_303_SEE_OTHER,
        headers={
            "Location": f"{WEB_RETURN_PATH}?flow={flow.id}",
            "Cache-Control": "no-store",
            "Referrer-Policy": "no-referrer",
        },
    )


@app.get("/health/ha", dependencies=[Depends(require_token)])
async def health_ha(request: Request) -> dict[str, bool]:
    ha = request.app.state.ha
    return {"home_assistant": ha is not None and await ha.ping()}


@app.post(
    "/v1/ask",
    response_model=AskResponse,
    response_model_exclude_none=True,
    dependencies=[Depends(require_token)],
)
async def ask(body: AskRequest, request: Request) -> AskResponse:
    store: ConversationStore = request.app.state.store
    settings: Settings = request.app.state.settings
    if (chat := chat_session(request, body.deliver)) is not None:
        # Asked from elsewhere (a voice shortcut), answered in the chat too, where the
        # user can go on: what waits for their go is shown there, as a choice.
        files = [file.attachment() for file in body.files]
        reply = await chat.request(body.text.strip(), body.context, files or None)
        return AskResponse(reply=reply, conversation_id=chat.conversation().id)
    # A chat can be answered hours later; a voice exchange is over in minutes.
    ttl = settings.chat_conversation_ttl_seconds if body.display == "chat" else None
    conv = store.get(body.conversation_id, ttl)
    # A chat outlives restarts, with its files and what waits for a go (DATA_DIR); once
    # kept, a conversation stays so whatever the display of its next requests.
    kept = body.display == "chat" or conv.kept
    async with conv.lock:
        if kept:
            conv.kept = True
            keep_files(settings, conv)
        text, actions = await answer(request, conv, body)
        store.touch(conv)
        if kept:
            save_conversation(store, settings, conv)
        shared = [
            FileOut(name=file.filename, mimetype=file.mimetype)
            for a in actions
            if a.get("type") == "share_file" and (file := conv.files.get(a.get("name", "")))
        ]
    return AskResponse(
        reply=text,
        conversation_id=conv.id,
        # What the client does on the phone; what waits for a go is in the reply itself.
        actions=[a for a in actions if a.get("type") == "reminder"],
        files=shared or None,
        follow_up=None if closes_conversation(body.text, *_closing(request)) else True,
    )


@app.get("/v1/files/{name}", dependencies=[Depends(require_token)])
async def get_file(
    name: str, request: Request, conversation_id: str = DEFAULT_CONVERSATION
) -> Response:
    """A file of the conversation (one the agent made, fetched, or was sent), by name."""
    store: ConversationStore = request.app.state.store
    conv = store.peek(conversation_id)
    file = conv.files.get(name) if conv else None
    if file is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "No such file in this conversation")
    return Response(
        content=file.data,
        media_type=file.mimetype,
        headers={"Content-Disposition": "attachment"},
    )


def _closing(request: Request) -> tuple[str, str]:
    settings = request.app.state.settings
    return settings.language, settings.assistant_name


@app.post(
    "/v1/briefing",
    response_model=BriefingResponse,
    dependencies=[Depends(require_token)],
)
async def briefing(body: BriefingRequest, request: Request) -> BriefingResponse:
    """The morning briefing or evening recap, written to be read, for schedulers.

    Each call starts from a fresh conversation, so a scheduled briefing never sees (or
    leaves behind) another conversation's history.
    """
    settings = request.app.state.settings
    s = strings(settings.language)
    text = s.briefing_request if body.kind == "morning" else s.recap_request
    ntfy: Ntfy | None = request.app.state.ntfy
    if body.push and ntfy is None:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "push needs NTFY_URL")
    if (chat := chat_session(request, body.deliver)) is not None:
        # In the chat the briefing can be answered: it joins that conversation, and
        # what it would have the user approve waits there for their go.
        reply = await chat.request(text, body.context, scheduled=True)
        return BriefingResponse(reply=reply, delivered=True)
    conv = Conversation(id=f"briefing-{body.kind}")
    # Nobody answers a scheduler's briefing, and its conversation ends with it: nothing
    # waits for a go there.
    reply = await request.app.state.agent.ask(
        conv, text, body.context, display="notification", scheduled=True, answerable=False
    )
    pushed = False
    if body.push and ntfy is not None:
        title = s.morning_briefing_title if body.kind == "morning" else s.evening_recap_title
        try:
            await ntfy.send(f"{settings.assistant_name} · {title}", reply.text)
            pushed = True
        except NotifyError as exc:
            log.warning("briefing push failed: %s", exc)
    reminders = [a for a in reply.actions if a.get("type") == "reminder"]
    return BriefingResponse(reply=reply.text, actions=reminders, pushed=pushed)


@app.get("/v1/tasks/reports", dependencies=[Depends(require_token)])
async def task_reports(request: Request, since: str | None = None) -> dict[str, list]:
    """What the tasks the agent ran by itself reported, the last ones, oldest first; with
    ``since`` (the ``at`` of the last one already fetched), only the later ones."""
    outbox = request.app.state.delivery.outbox
    return {"reports": outbox.since(since) if outbox else []}


@app.post(
    "/v1/departure",
    response_model=DepartureResponse,
    response_model_exclude_none=True,
    dependencies=[Depends(require_token)],
)
async def left_home(body: DepartureRequest, request: Request) -> DepartureResponse:
    """The user left home (a phone automation calls this): what is still unlocked, on or
    playing, written by the code, each fix waiting for their yes in the conversation."""
    check: Departure | None = request.app.state.departure
    if check is None:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "Departure check is off")
    settings: Settings = request.app.state.settings
    ntfy: Ntfy | None = request.app.state.ntfy
    if body.push and ntfy is None:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "push needs NTFY_URL")
    chat = chat_session(request, body.deliver)
    conv = (
        chat.conversation()
        if chat is not None
        else request.app.state.store.get(body.conversation_id)
    )
    title = strings(settings.language).departure_title
    if not check.departed("client"):
        # Turned off in Lineup, or Lineup or the Wi-Fi already checked this departure.
        return DepartureResponse(reply="", conversation_id=conv.id, pushed=False)

    async def checked() -> Report:
        return await check.check(conv)

    text, pushed, report = await say_check(
        request.app, conv, chat, checked, title, push=body.push, note=DEPARTURE_NOTE
    )
    return DepartureResponse(
        reply=text,
        conversation_id=conv.id,
        pushed=pushed,
        follow_up=True if report.actions else None,
    )


async def say_check(
    app: FastAPI,
    conv: Conversation,
    chat: ChatSession | None,
    checked: Callable[[], Awaitable[Report]],
    title: str,
    *,
    push: bool,
    note: str,
) -> tuple[str, bool, Report]:
    """Run a departure check in the conversation, keep it there for the user's yes, and say
    it in the chat and as a push when asked: the text said ("" when nothing is), whether
    it was pushed, and the report."""
    settings: Settings = app.state.settings
    store: ConversationStore = app.state.store
    ntfy: Ntfy | None = app.state.ntfy
    option_chars = chat.channel.option_chars if chat is not None else None
    async with conv.lock:
        report = await checked()
        if not report.text:
            return "", False, report
        text = with_waiting(report.text, report.actions, conv, settings.language, option_chars)
        record_departure(conv, text, note)
        # The answer may come a while after leaving: kept as long as a chat, and
        # across a restart like one.
        conv.ttl_seconds = settings.chat_conversation_ttl_seconds
        conv.kept = True
        store.touch(conv)
        save_conversation(store, settings, conv)
    if chat is not None:
        try:
            await chat.channel.send(text)
            await chat.after_reply()
        except httpx.HTTPError as exc:
            log.warning("Could not say the %s check in the chat: %s", title, exc)
    pushed = False
    if push and ntfy is not None:
        try:
            await ntfy.send(f"{settings.assistant_name} · {title}", text)
            pushed = True
        except NotifyError as exc:
            log.warning("%s push failed: %s", title, exc)
    return text, pushed, report


def phone_locator(app: FastAPI, location: HubLocation | None) -> PhoneLocator | None:
    """What asks Lineup on the phone for a fresh position before a Wi-Fi departure is told
    (hub_locate.py): with the location and pushes on, and DEPARTURE_LOCATE_SECONDS above 0."""
    push = getattr(app.state, "hub_push", None)
    seconds = app.state.settings.departure_locate_seconds
    if location is None or push is None or not push.enabled or seconds <= 0:
        return None
    return PhoneLocator(location, push, timeout=seconds)


def join_sentinel_presence(
    app: FastAPI,
    sentinel: Sentinel,
    locator: PhoneLocator | None,
    location: HubLocation | None,
) -> None:
    """The sentinel's motion rule reads the departure watcher's Wi-Fi look too, and asks
    the phone where it is before alerting, as the departure watcher does."""
    departure = app.state.departure
    if isinstance(departure, Departure) and departure.watches_wifi:
        wifi = DeparturePresence(departure, Whereabouts(location) if location else None)
        others = sentinel.presence
        sentinel.presence = AnyPresence(wifi, others) if others is not None else wifi
    if locator is not None and sentinel.location is not None:
        sentinel.locate = locator.ask
        app.state.hub_locator = locator


def departure_wifi_device(settings: Settings) -> str:
    """The phone whose leaving the home Wi-Fi is a departure: DEPARTURE_WIFI_DEVICE, else
    the first of ROUTER_PRESENCE_DEVICES."""
    if settings.departure_wifi_device.strip():
        return settings.departure_wifi_device.strip()
    return next((n.strip() for n in settings.router_presence_devices if n.strip()), "")


# Departure checks started by Lineup or the Wi-Fi: kept here so none is collected before
# it ends.
DEPARTURE_CHECKS: set[asyncio.Task] = set()


def watch_departures(
    app: FastAPI, check: Departure, location: HubLocation | None, every_seconds: float
) -> list[asyncio.Task]:
    """The departures the agent learns of by itself (both off by default): Lineup's phone
    leaving the home zone, and the phone off the home Wi-Fi; the background tasks."""
    if location is not None and check.watches_leaving_home:

        async def crossed(transition: dict[str, Any]) -> None:
            if check.zone_crossed(transition):
                # In the background: the app's request answers at once.
                task = asyncio.create_task(tell_departure(app, check, "lineup"))
                DEPARTURE_CHECKS.add(task)
                task.add_done_callback(_departure_check_done)

        location.store.observe(crossed)
    if check.watches_wifi:
        title = strings(app.state.settings.language).departure_title
        watching = check.watch(
            lambda: tell_departure(app, check, "wifi"),
            every_seconds,
            tell=lambda text: tell_user(app, title, text),
        )
        return [asyncio.create_task(watching)]
    return []


def _departure_check_done(task: asyncio.Task) -> None:
    DEPARTURE_CHECKS.discard(task)
    if not task.cancelled() and task.exception() is not None:
        log.error("Departure check failed", exc_info=task.exception())


async def tell_departure(app: FastAPI, check: Departure, source: str) -> None:
    """A departure no client called about: the home is checked in the chat, else through
    ntfy, each fix waiting for the user's yes there; nothing reaches the user without one."""
    chat: ChatSession | None = main_chats(app).first
    push = chat is None and app.state.ntfy is not None
    if chat is None and not push:
        log.warning("Departure (%s): nothing reaches the user (a chat, NTFY_URL)", source)
        return
    conv = chat.conversation() if chat is not None else app.state.store.get(DEFAULT_CONVERSATION)
    title = strings(app.state.settings.language).departure_title

    async def checked() -> Report:
        return await check.check(conv)

    await say_check(app, conv, chat, checked, title, push=push, note=DEPARTURE_NOTE)


CarLink = Literal["carplay", "bluetooth"]
# Car checks running in the background: kept here so none is collected before it ends.
CAR_CHECKS: set[asyncio.Task] = set()


@app.post("/v1/car-left", status_code=202, dependencies=[Depends(require_token)])
async def left_car(
    request: Request, body: DepartureRequest | None = None, link: CarLink | None = None
) -> dict[str, str]:
    """The phone's CarPlay or Bluetooth "disconnects" automation: the car is checked in the
    background once it had time to report, and what is left is said in the chat or pushed,
    each fix waiting for the user's yes in that conversation."""
    check: Departure | None = request.app.state.departure
    if check is None or not check.watches_car:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "Car check is off")
    body = body or DepartureRequest()
    settings: Settings = request.app.state.settings
    ntfy: Ntfy | None = request.app.state.ntfy
    if body.push and ntfy is None:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "push needs NTFY_URL")
    chat = chat_session(request, body.deliver)
    push = body.push
    if chat is None and not push:
        # The answer comes minutes later: it needs a way to reach the user by itself.
        chat = main_chats(request.app).first
        push = chat is None and ntfy is not None
        if chat is None and not push:
            raise HTTPException(
                status.HTTP_503_SERVICE_UNAVAILABLE, "Nothing reaches the user (a chat, NTFY_URL)"
            )
    conv = (
        chat.conversation()
        if chat is not None
        else request.app.state.store.get(body.conversation_id)
    )
    s = strings(settings.language)
    app_ = request.app

    async def run() -> None:
        found = await check.left_car(link or "")
        if found is None:
            return
        findings, name = found

        async def checked() -> Report:
            return check.report(findings, s.car_left_header.format(name=name), conv)

        await say_check(app_, conv, chat, checked, s.car_left_title, push=push, note=CAR_NOTE)

    task = asyncio.create_task(run())
    CAR_CHECKS.add(task)
    task.add_done_callback(_car_check_done)
    return {"status": "checking"}


def _car_check_done(task: asyncio.Task) -> None:
    CAR_CHECKS.discard(task)
    if not task.cancelled() and task.exception() is not None:
        log.error("Car check failed", exc_info=task.exception())


@app.post("/v1/car-connected", status_code=204, dependencies=[Depends(require_token)])
async def car_connected(request: Request, link: CarLink | None = None) -> None:
    """The phone's CarPlay or Bluetooth "connects" automation: a pending car check stops."""
    check: Departure | None = request.app.state.departure
    if check is None or not check.watches_car:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "Car check is off")
    check.car_connected(link or "")


@app.post("/v1/reset", status_code=204, dependencies=[Depends(require_token)])
async def reset(request: Request, conversation_id: str = DEFAULT_CONVERSATION) -> None:
    """Forget a conversation: what was said, what waits for a go, and its kept files."""
    settings: Settings = request.app.state.settings
    request.app.state.store.reset(conversation_id)
    conversation_file(settings, conversation_id).unlink(missing_ok=True)
    if (store := file_store(settings, conversation_id)) is not None:
        store.clear()
