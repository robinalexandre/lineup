#!/usr/bin/env python3
"""The setup page: the questions of scripts/setup.py in a browser, for a server set up with
no terminal (docs/install.md, "The setup page").

    python3 scripts/setup_web.py --state /var/lib/lineup/setup --address 203.0.113.5

It runs until setup is done, then exits for good. The answers go through the terminal
wizard's own functions (ask_identity, ask_model, ask_home, ask_channels...), driven by
what the page sent, and the result is the same .env, written by the same render and
write_private. What it does is offered in the ten groups of lineup_agent.feature_groups:
what needs no secret is turned on at once, what needs an account, a key or a login is
kept in WANTED_FEATURES for the app to list as still to connect (wizard.apply_items).

The page is locked by a setup secret, checked against its SHA-256 in the state folder:
either made in the user's browser (the site's cloud config carries only its hash and the
browser opens /setup#<secret>), or made here at the first start and shown only on the
server (its log, the root-only file setup-code). Wrong tries slow an address down (five
a minute, then a growing wait, twenty in all), many from everywhere pause the page for ten
minutes; none deletes the secret, so nobody outside can burn the owner's setup. An hour to
use it; it opens one session, once. Every write needs the
session's cookie and its CSRF token; no request is logged, and nothing typed is ever
printed.

Standard library only, like scripts/setup.py: it runs in a bare Python container while
the agent's image is still being built.
"""

from __future__ import annotations

import argparse
import hashlib
import hmac
import importlib.util
import ipaddress
import json
import os
import re
import secrets
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import deque
from collections.abc import Callable, Collection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
ASSETS = HERE / "setup_web"
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / "src"))

from setup_qr import qr_svg  # noqa: E402

from lineup_agent import feature_groups  # noqa: E402
from lineup_agent.i18n import SUPPORTED_LANGUAGES  # noqa: E402


def _load_wizard():
    spec = importlib.util.spec_from_file_location("lineup_setup_wizard", HERE / "setup.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules["lineup_setup_wizard"] = module
    spec.loader.exec_module(module)
    return module


wizard = _load_wizard()

# The pairing code's alphabet (hub_store.CODE_ALPHABET): no 0/O, 1/I/L, U/V to mix up.
ALPHABET = "23456789ABCDEFGHJKMNPQRSTWXYZ"
CODE_LENGTH = 15  # about 73 bits, typed from a log
WINDOW = 3600  # seconds to unlock it after the first start
TRIES_PER_MINUTE = 5  # per address
TRIES_PER_ADDRESS = 20  # then that address waits for the next opening
MAX_BACKOFF = 120  # seconds between two tries of one address, at most
GLOBAL_TRIES = 100  # wrong tries from everywhere within GLOBAL_SPAN...
GLOBAL_SPAN = 600
GLOBAL_LOCK = 600  # ...lock the page that long, the secret kept
SESSION_TTL = 3600  # the one session the secret opens, from the moment it opens it
PAIRING_TTL = 30 * 60  # after setup is applied, to pair the app
MAX_BODY = 64 * 1024
COOKIE = "__Host-lineup-setup"
# Over plain HTTP (a home server whose owner chose no HTTPS, compose/deploy-http.yml) a
# browser drops a "Secure" cookie, and "__Host-" needs one: this name, without it.
PLAIN_COOKIE = "lineup-setup"
PAIR_LINK = r"hub://pair\?host=[A-Za-z0-9.:%\[\]-]+&code=[A-Z0-9-]+(&scheme=http)?"
# What the page offers: the wizard's providers, minus LM Studio (a desktop app, never on a
# server). A test keeps this in step with setup.MODELS.
PROVIDERS = [
    "anthropic",
    wizard.SUBSCRIPTION,
    "openai",
    wizard.CHATGPT,
    wizard.COPILOT,
    "mistral",
    "gemini",
    "groq",
    "openrouter",
    "opencode",
    "ollama",
    "openai-compatible",
]
# A Compose-only deploy (deploy/hostinger.yml) runs the published image and nothing else:
# the agent fetches Claude Code at its first start (the subscription), but no Ollama runs
# next to it.
COMPOSE_ONLY_PROVIDERS = [p for p in PROVIDERS if p != "ollama"]
# Nor the parts of the image it was not built with: the speech model (the "voice" extra).
# Nor a notes repository for the knowledge base ("kb_git"): its kb service reads only the
# Compose file's own settings, never the agent's .env.
COMPOSE_ONLY_UNAVAILABLE = ("voice", "voice_replies", "kb_git")
# A notes repository's name on GitHub.
KB_REPO = re.compile(r"[A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100}")
STATIC = {
    "/setup": ("index.html", "text/html; charset=utf-8"),
    "/setup/": ("index.html", "text/html; charset=utf-8"),
    "/setup/setup.js": ("setup.js", "text/javascript; charset=utf-8"),
    "/setup/setup.css": ("setup.css", "text/css; charset=utf-8"),
    "/setup/strings.json": ("strings.json", "application/json"),
}
HEADERS = {
    "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; "
    "img-src 'self'; connect-src 'self'; form-action 'self'; base-uri 'none'; "
    "frame-ancestors 'none'",
    "X-Frame-Options": "DENY",
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "Cross-Origin-Opener-Policy": "same-origin",
    "Cross-Origin-Resource-Policy": "same-origin",
    "Cache-Control": "no-store",
}


def normalize(secret: str) -> str:
    """The secret as compared: capitals, separators and spaces dropped."""
    return "".join(c for c in secret.upper() if c in ALPHABET)


def bucket(address: str) -> str:
    """Whom the wrong tries count against: an IPv4 address, or an IPv6 address's /64 (one
    home or one server gets a whole /64, and could otherwise try from each address in it)."""
    try:
        ip = ipaddress.ip_address(address.strip().split("%", 1)[0])
    except ValueError:
        return address
    if ip.version == 4:
        return str(ip)
    if ip.ipv4_mapped is not None:
        return str(ip.ipv4_mapped)
    return str(ipaddress.ip_network(f"{ip}/64", strict=False))


def hash_secret(secret: str) -> str:
    return hashlib.sha256(normalize(secret).encode()).hexdigest()


def new_code() -> str:
    raw = "".join(secrets.choice(ALPHABET) for _ in range(CODE_LENGTH))
    return "-".join(raw[i : i + 5] for i in range(0, CODE_LENGTH, 5))


def say(text: str) -> None:
    """The only lines this writes: what happens, never a value typed in the page."""
    print(f"setup: {text}", flush=True)


class BadAnswer(ValueError):
    """An answer the wizard would ask again for: the page shows it on its field."""

    def __init__(self, field: str) -> None:
        super().__init__(field)
        self.field = field


class Drift(RuntimeError):
    """The terminal wizard asks something else than this page answers: a change to
    scripts/setup.py that this file must follow (tests/test_setup_web.py catches it)."""


class Script:
    """The answers to one wizard function, in the order it asks them, each with the kind
    of question it must be (ask, yes, pick, choose, secret)."""

    def __init__(self, answers: list[tuple[str, object]], field: str) -> None:
        self.answers = deque(answers)
        self.field = field

    def _next(self, kind: str, prompt: str) -> object:
        if not self.answers:
            # The wizard asks again: the last answer was refused.
            raise BadAnswer(self.field)
        expected, value = self.answers.popleft()
        asked = (
            "yes"
            if re.search(r"\[[yY]/[nN]\]: $", prompt)
            else "choose"
            if "(numbers or names, comma-separated)" in prompt
            else "pick"
            if "(number or name)" in prompt
            else kind
        )
        if expected != asked:
            raise Drift(f"{self.field}: the wizard asked {asked} ({prompt!r}), not {expected}")
        return value

    def read(self, prompt: str) -> str:
        value = self._next("ask", prompt)
        if isinstance(value, bool):
            return "y" if value else "n"
        if isinstance(value, list):
            return ",".join(value)
        return str(value)

    def read_secret(self, prompt: str) -> str:
        return str(self._next("secret", prompt))

    def run(self, step: Callable[..., object], *args: object, **kwargs: object) -> object:
        p = wizard.Prompter(read=self.read, read_secret=self.read_secret, write=lambda _: None)
        result = step(p, *args, **kwargs)
        if self.answers:
            raise Drift(f"{self.field}: {len(self.answers)} answer(s) left unasked")
        return result


def _text(value: object, field: str, *, limit: int = 300) -> str:
    """A one-line answer. A line break would write a second line into .env, and "$", a
    backtick, a double quote, a backslash or "#" mean something there: deploy/setup_drop.py
    refuses them all, so they are sent back here, on their field."""
    if value is None:
        return ""
    if not isinstance(value, str) or len(value) > limit:
        raise BadAnswer(field)
    value = value.strip()
    # isprintable() is false for every character str.splitlines() breaks on (\x0b, \x0c,
    # \x1c-\x1e, \x85,  ,  ), not only \n and \r.
    if not value.isprintable() or re.search(r"[\"`\\$#]", value) or value.startswith("'"):
        raise BadAnswer(field)
    return value


def build_env(
    answers: dict,
    *,
    address: str,
    providers: list[str] = PROVIDERS,
    unavailable: Collection[str] = (),
) -> dict[str, str]:
    """The .env settings for these answers, through the terminal wizard's own steps."""
    if not isinstance(answers, dict):
        raise BadAnswer("answers")
    env: dict[str, str] = {"AGENT_API_TOKEN": secrets.token_urlsafe(32)}

    language = _text(answers.get("language"), "language") or "en"
    timezone = _text(answers.get("timezone"), "timezone") or "UTC"
    Script(
        [
            ("ask", _text(answers.get("assistant_name"), "assistant_name", limit=60)),
            ("ask", _text(answers.get("user_name"), "user_name", limit=60)),
            ("ask", language),
            ("ask", timezone),
        ],
        "identity",
    ).run(wizard.ask_identity, env)

    model = answers.get("model") or {}
    if not isinstance(model, dict):
        raise BadAnswer("model")
    provider = _text(model.get("provider"), "provider")
    if provider not in providers:
        raise BadAnswer("provider")
    name = _text(model.get("model"), "model_name", limit=120)
    steps: list[tuple[str, object]] = [("pick", provider)]
    if provider == wizard.SUBSCRIPTION:
        token = _text(model.get("subscription_token"), "subscription_token", limit=500)
        if not token:
            raise BadAnswer("subscription_token")
        extra_key = _text(model.get("api_key"), "api_key", limit=500)
        steps += [("secret", token), ("secret", extra_key)]
        if extra_key:
            steps.append(("choose", ["chat"]))
        steps.append(("ask", name))
    elif provider == wizard.CHATGPT:
        # Nothing secret here: the assistant gives the ChatGPT sign-in code in the chat.
        extra_key = _text(model.get("api_key"), "api_key", limit=500)
        steps.append(("secret", extra_key))
        if extra_key:
            # The page has one model field: with a key, the API takes the same model.
            if not name:
                raise BadAnswer("model_name")
            steps += [("choose", ["chat"]), ("ask", name)]
        steps.append(("ask", name))
    elif provider == wizard.COPILOT:
        # Nor here: the GitHub sign-in code comes in the chat, and there is no key to give.
        steps.append(("ask", name))
    else:
        if provider == "openai-compatible":
            url = _text(model.get("base_url"), "base_url", limit=300)
            if not re.match(r"^https?://\S+$", url):
                raise BadAnswer("base_url")
            steps.append(("ask", url))
        elif provider == "ollama":
            steps.append(("yes", True))  # Ollama in Docker, next to the agent
        key = _text(model.get("api_key"), "api_key", limit=500)
        if not key and provider not in wizard.KEYLESS:
            raise BadAnswer("api_key")
        steps += [("secret", key), ("ask", name)]
    Script(steps, "model_name").run(wizard.ask_model, env, docker=True)

    home = answers.get("home") or {}
    if not isinstance(home, dict):
        raise BadAnswer("city")
    city = _text(home.get("city"), "city", limit=120)
    found = None
    if city and home.get("latitude") is not None:
        try:
            found = {
                "name": city,
                "latitude": float(home["latitude"]),
                "longitude": float(home["longitude"]),
                "country_code": _text(home.get("country_code"), "city", limit=2).upper(),
            }
        except (KeyError, TypeError, ValueError) as error:
            raise BadAnswer("city") from error
        if not (-90 <= found["latitude"] <= 90 and -180 <= found["longitude"] <= 180):
            raise BadAnswer("city")
        if not re.fullmatch(r"[A-Z]{2}|", found["country_code"]):
            raise BadAnswer("city")
    home_steps: list[tuple[str, object]] = [("ask", city)]
    if city:
        home_steps += [("yes", True), ("yes", True)] if found else [("yes", False)] * 2
    Script(home_steps, "city").run(wizard.ask_home, env, lambda _city, _language: found)

    # How the agent is reached is the server's: Caddy for its address (compose/deploy.yml).
    env["AGENT_DOMAIN"] = address
    wizard.add_file(env, "deploy")

    chosen = _features(answers.get("features"), unavailable)
    telegram = answers.get("telegram") or {}
    if not isinstance(telegram, dict):
        raise BadAnswer("telegram_token")
    bot = _text(telegram.get("token"), "telegram_token", limit=200)
    chat = _text(telegram.get("chat_id"), "telegram_chat", limit=30)
    if bot and not re.fullmatch(r"\d+:[A-Za-z0-9_-]+", bot):
        raise BadAnswer("telegram_token")
    if chat and not re.fullmatch(r"-?\d+", chat):
        raise BadAnswer("telegram_chat")
    if bot:
        chosen.append("telegram")
    voice = "voice" in feature_groups.with_requirements(chosen)
    channel_steps: list[tuple[str, object]] = [
        ("choose", ["lineup", "telegram"] if bot else ["lineup"]),
        # The hub's pushes: through the published app's relay, at its default address,
        # unless the page's "push" item was turned off.
        *([("pick", "relay"), ("ask", "")] if "push" in chosen else [("pick", "off")]),
    ]
    if bot:
        channel_steps += [("secret", bot), ("ask", "")]
        channel_steps += [("yes", True)] if chat else [("ask", "")]
    channel_steps.append(("yes", voice))  # voice messages: a speech model on the server
    if voice:
        channel_steps.append(("secret", ""))  # spoken replies: their key comes later

    def find_chat(_token: str) -> tuple[int, str] | None:
        return (int(chat), "") if chat else None

    Script(channel_steps, "channels").run(
        wizard.ask_channels, env, docker=True, find_chat=find_chat
    )
    # The rest of the groups: on at once, or kept to connect later (WANTED_FEATURES).
    wizard.apply_items(env, chosen)
    _knowledge(answers.get("kb_git"), env, chosen, unavailable)
    wizard.finish(env, docker=True)
    return env


def _knowledge(
    value: object, env: dict[str, str], chosen: list[str], unavailable: Collection[str]
) -> None:
    """The knowledge base's notes on this server, or synced with a Git repository when the
    page's detail names one."""
    if value is None:
        value = {}
    if not isinstance(value, dict):
        raise BadAnswer("kb_repo")
    repo = _text(value.get("repo"), "kb_repo", limit=201)
    token = _text(value.get("token"), "kb_token", limit=500)
    if repo and ("kb" not in chosen or "kb_git" in unavailable or not KB_REPO.fullmatch(repo)):
        raise BadAnswer("kb_repo")
    if "kb" not in chosen:
        return
    steps: list[tuple[str, object]] = [("pick", "git" if repo else "server")]
    if repo:
        steps += [("ask", repo), ("secret", token)]
    Script(steps, "kb_repo").run(wizard.ask_knowledge, env)


def _features(value: object, unavailable: Collection[str]) -> list[str]:
    """The items the page sent as chosen (feature_groups.ITEMS); none sent: the defaults.
    The app's chat is always there: the page pairs the app."""
    if value is None:
        chosen = feature_groups.defaults()
    elif isinstance(value, list) and len(value) <= len(feature_groups.ITEMS):
        chosen = [key for key in value if isinstance(key, str)]
        if len(chosen) != len(value) or not set(chosen) <= set(feature_groups.ITEMS):
            raise BadAnswer("features")
    else:
        raise BadAnswer("features")
    chosen = feature_groups.with_requirements([*chosen, "lineup"])
    if set(chosen) & set(unavailable):
        raise BadAnswer("features")
    return chosen


def groups_offered(unavailable: Collection[str] = ()) -> list[dict]:
    """The groups as the page draws them; their words are in strings.json."""
    return [
        {
            "key": group.key,
            "emoji": group.emoji,
            "items": [
                {
                    "key": item.key,
                    "default": item.default,
                    "connect": bool(item.connect),
                    "requires": [r for r in item.requires if r not in unavailable],
                    "fixed": item.fixed,
                }
                for item in group.items
                if item.key not in unavailable
            ],
        }
        for group in feature_groups.GROUPS
    ]


class Setup:
    """The page's state: the secret, the tries, the sessions, what was applied. Kept in
    the state folder so that a restart neither resets the tries nor reopens a done setup."""

    def __init__(
        self,
        state: Path,
        *,
        address: str,
        agent_url: str = "http://agent:8000",
        env_out: Path | None = None,
        status: Path | None = None,
        given_hash: Path | None = None,
        # The proxy's addresses whose X-Forwarded-For is taken (True: any, for tests).
        trust_proxy: bool | frozenset[str] = False,
        clock: Callable[[], float] = time.time,
        lookup: Callable[[str, str], dict | None] = wizard.geocode,
        find_chat: Callable[[str], tuple[int, str] | None] = wizard.telegram_chat,
        open_url: Callable[..., object] = urllib.request.urlopen,
        providers: list[str] = PROVIDERS,
        unavailable: Collection[str] = (),
        plain_http: bool = False,
    ) -> None:
        if not re.match(r"^https?://", agent_url):
            raise ValueError("the agent's address is an http(s) URL")
        self.providers = providers
        self.unavailable = tuple(unavailable)
        self.plain_http = plain_http
        self.dir = state
        self.address = address
        self.agent_url = agent_url.rstrip("/")
        self.env_out = env_out
        # Root's folder, read-only here: how deploy/lineup's apply goes, the hash it was given.
        self.status = status or state
        self.given_hash = given_hash
        self.trust_proxy = trust_proxy
        self.clock = clock
        self.lookup = lookup
        self.find_chat = find_chat
        self.open_url = open_url
        self.lock = threading.RLock()
        self.sessions: dict[str, dict] = {}
        self.failures: dict[str, dict] = {}
        self.everyone: deque[float] = deque()
        self.locked_until = 0.0
        self.token: str | None = None  # AGENT_API_TOKEN, once applied
        self.pair_shown: dict | None = None
        self.pair_requested = 0.0
        self.pair_link: str | None = None
        self.stop = threading.Event()
        self.dir.mkdir(parents=True, exist_ok=True)
        self.state = self._read_state()

    # --- the state folder ---------------------------------------------------------------

    def _path(self, name: str) -> Path:
        return self.dir / name

    def _read_state(self) -> dict:
        try:
            return json.loads(self._path("state.json").read_text())
        except (OSError, ValueError):
            return {}

    def _save(self) -> None:
        tmp = self._path("state.json.tmp")
        wizard.write_private(tmp, json.dumps(self.state))
        os.replace(tmp, self._path("state.json"))

    def _forget_secret(self) -> None:
        for name in ("secret.sha256", "setup-code"):
            self._path(name).unlink(missing_ok=True)

    def open(self) -> str | None:
        """Called once at start. Returns a code made here, to show on the server, or None
        when the secret's hash was given (made in the user's browser)."""
        with self.lock:
            if self.state.get("done"):
                return None
            code = None
            if not self.state:
                self.state = {"opened_at": self.clock(), "failures": 0}
                given = ""
                if self.given_hash:
                    try:
                        given = self.given_hash.read_text().strip()
                    except OSError:
                        given = ""
                if re.fullmatch(r"[0-9a-f]{64}", given):
                    wizard.write_private(self._path("secret.sha256"), given + "\n")
                elif not self._path("secret.sha256").exists():
                    code = new_code()
                    wizard.write_private(self._path("setup-code"), code + "\n")
                    wizard.write_private(self._path("secret.sha256"), hash_secret(code) + "\n")
                self._save()
            return code

    def reopen_if_unused(self) -> bool:
        """A new opening when the last one ended without answers (its hour passed, or its
        one session ended unfinished): for a deploy whose only console is the container's
        log, where restarting the container is the owner's way to a new code. Never once
        answers were taken."""
        with self.lock:
            if not self.state or self.state.get("applied_at") or self.state.get("done"):
                return False
            if self.closed() not in {"expired", "used", "no_secret"}:
                return False
            self._forget_secret()
            self._path("state.json").unlink(missing_ok=True)
            self.state = {}
            return True

    def closed(self) -> str | None:
        """Why the page takes no secret any more, or None while it does."""
        state = self.state
        if state.get("done"):
            return "done"
        if state.get("applied_at"):
            return "applied"
        if state.get("unlocked_at"):
            # The secret opened one session and is gone: nobody else gets in with it.
            return "used"
        if not self._path("secret.sha256").exists():
            return "no_secret"
        if self.clock() - state.get("opened_at", 0) > WINDOW:
            return "expired"
        return None

    def over(self) -> bool:
        """Nothing more can happen here: the page closes for good (until the owner opens it
        again from the server, with a new code)."""
        with self.lock:
            now = self.clock()
            if self.state.get("applied_at"):
                return now - self.state["applied_at"] > PAIRING_TTL
            if self.state.get("unlocked_at"):
                return not any(e["expires"] >= now for e in self.sessions.values())
            return self.closed() in {"expired", "no_secret"}

    # --- the secret ---------------------------------------------------------------------

    def _wait(self, address: str, now: float) -> int:
        """Seconds before this address may try again; 0 when it may. Wrong tries slow an
        address down and stop it, but never delete the secret: nobody can burn the owner's
        setup from outside."""
        entry = self.failures.get(address)
        if not entry:
            return 0
        recent = entry["recent"]
        while recent and now - recent[0] > 60:
            recent.popleft()
        if entry["count"] >= TRIES_PER_ADDRESS:
            # This address is done for this opening (the owner opens a new one on the server).
            return max(int(self.state.get("opened_at", now) + WINDOW - now), 0) + 1
        if len(recent) >= TRIES_PER_MINUTE:
            return int(60 - (now - recent[0])) + 1
        backoff = (
            0
            if entry["count"] < TRIES_PER_MINUTE
            else min(2 ** (entry["count"] - TRIES_PER_MINUTE), MAX_BACKOFF)
        )
        return max(int(entry["last"] + backoff - now + 0.999), 0)

    def _failed(self, address: str, now: float) -> int:
        entry = self.failures.setdefault(address, {"count": 0, "last": 0.0, "recent": deque()})
        entry["count"] += 1
        entry["last"] = now
        entry["recent"].append(now)
        everyone = self.everyone
        everyone.append(now)
        while everyone and now - everyone[0] > GLOBAL_SPAN:
            everyone.popleft()
        if len(everyone) >= GLOBAL_TRIES:
            # Many addresses guessing: a pause for everyone, the secret kept.
            self.locked_until = now + GLOBAL_LOCK
            everyone.clear()
            say("many wrong setup secrets from many addresses: the page waits 10 minutes")
        return max(TRIES_PER_ADDRESS - entry["count"], 0)

    def unlock(self, secret: str, address: str) -> tuple[int, dict]:
        with self.lock:
            reason = self.closed()
            if reason:
                return 410, {"error": "closed", "reason": reason}
            now = self.clock()
            address = bucket(address)
            wait = self._wait(address, now)
            if wait:
                return 429, {"error": "slow_down", "retry": wait}
            try:
                stored = self._path("secret.sha256").read_text().strip()
            except OSError:
                return 410, {"error": "closed", "reason": "no_secret"}
            given = hash_secret(secret) if isinstance(secret, str) and len(secret) < 200 else ""
            if not given or not normalize(secret) or not hmac.compare_digest(given, stored):
                locked = now < self.locked_until
                left = self._failed(address, now)
                self.state["failures"] = self.state.get("failures", 0) + 1
                self._save()
                if locked:
                    # Many guessing from everywhere: wrong tries wait; the right one never does.
                    return 429, {"error": "slow_down", "retry": int(self.locked_until - now) + 1}
                return 401, {"error": "wrong", "left": left}
            # Single use: the secret is spent on the first session it opens.
            self._forget_secret()
            self.state["unlocked_at"] = now
            self._save()
            sid = secrets.token_urlsafe(32)
            csrf = secrets.token_urlsafe(32)
            self.sessions[sid] = {"csrf": csrf, "expires": now + SESSION_TTL}
            say("unlocked")
            return 200, {"csrf": csrf, "sid": sid}

    def session(self, sid: str | None, csrf: str | None, *, write: bool) -> bool:
        with self.lock:
            entry = self.sessions.get(sid or "")
            if not entry or entry["expires"] < self.clock():
                return False
            if write and not hmac.compare_digest(entry["csrf"], csrf or ""):
                return False
            return True

    def csrf_of(self, sid: str | None) -> str | None:
        """The session's CSRF token again, for the page reloaded in the same browser."""
        with self.lock:
            if not self.session(sid, None, write=False):
                return None
            return self.sessions[sid]["csrf"]

    # --- the answers --------------------------------------------------------------------

    def defaults(self) -> dict:
        return {
            "providers": self.providers,
            "subscription": wizard.SUBSCRIPTION,
            "chatgpt": wizard.CHATGPT,
            "copilot": wizard.COPILOT,
            "keyless": sorted(wizard.KEYLESS),
            "address": self.address,
            "groups": groups_offered(self.unavailable),
            # The knowledge base's "Sync with a Git repository" detail.
            "kb_git": "kb_git" not in self.unavailable,
            # The page warns that nothing typed here is encrypted.
            "plain_http": self.plain_http,
        }

    def apply(self, answers: dict) -> tuple[int, dict]:
        with self.lock:
            if self.state.get("applied_at"):
                return 409, {"error": "applied"}
            try:
                env = build_env(
                    answers,
                    address=self.address,
                    providers=self.providers,
                    unavailable=self.unavailable,
                )
            except BadAnswer as error:
                return 400, {"error": "answer", "field": error.field}
            if self.env_out:
                wizard.write_private(self.env_out, wizard.render(env))
                self.token = env["AGENT_API_TOKEN"]
            else:
                # Root takes it once (deploy/setup_drop.py), makes the agent's token itself
                # and mints the pairing code: the page never holds that token.
                del env["AGENT_API_TOKEN"]
                tmp = self._path("apply.env.tmp")
                wizard.write_private(tmp, wizard.render(env))
                os.replace(tmp, self._path("apply.env"))
            self._forget_secret()
            self.state["applied_at"] = self.clock()
            self._save()
            for entry in self.sessions.values():
                entry["expires"] = min(entry["expires"], self.clock() + PAIRING_TTL)
            say("answers applied: the agent is being built and started")
            return 200, {"ok": True}

    def progress(self) -> dict:
        """Where the agent's start is: from deploy/lineup's apply-status, then its health."""
        if not self.state.get("applied_at"):
            return {"stage": "answers"}
        try:
            stage = (self.status / "apply-status").read_text().strip() or "waiting"
        except OSError:
            stage = "ready" if self.env_out else "waiting"
        if stage == "failed":
            return {"stage": "failed"}
        if not self.env_out:
            # Root says "ready" once the agent answers and its pairing code is minted.
            ready = stage == "ready" and (
                self.pair_shown is not None or (self.status / "pair.json").exists()
            )
            if ready:
                return {"stage": "ready", **self._engine()}
            return {"stage": stage if stage != "ready" else "starting"}
        health = self._health()
        if health is None:
            return {"stage": stage if stage != "ready" else "starting"}
        return {"stage": "ready", **self._engine(health)}

    def _health(self) -> dict | None:
        """The agent's /health, or None while it doesn't answer."""
        try:
            with self.open_url(f"{self.agent_url}/health", timeout=3) as response:
                if response.status != 200:
                    return None
                try:
                    answer = json.loads(response.read(4096))
                except ValueError:
                    answer = {}
        except (OSError, ValueError):
            return None
        return answer if isinstance(answer, dict) else {}

    def _engine(self, health: dict | None = None) -> dict:
        """How far the engine's program (Claude Code) is, fetched at the agent's first
        start: {"engine": "installing"}, or nothing once ready or without one."""
        if health is None:
            health = self._health() or {}
        state = health.get("engine")
        return {"engine": state} if state in {"waiting", "installing", "failed"} else {}

    def diagnostic(self) -> bytes | None:
        """The diagnostic root wrote when the start failed (scripts/diagnose.py, through
        deploy/lineup): secret-free by construction, for the user to share."""
        try:
            data = (self.status / "diagnostic.txt").read_bytes()
        except OSError:
            return None
        return data[: 512 * 1024] or None

    def _shown_pair(self, link: str, expires_at: object) -> tuple[int, dict]:
        if not re.fullmatch(PAIR_LINK, link):
            return 503, {"error": "agent"}
        with self.lock:
            self.pair_link = link
        scheme = "http" if self.plain_http else "https"
        return 200, {
            "link": link,
            "web_link": f"{scheme}://{self.address}/lineup/pair?{link.split('?', 1)[1]}",
            "expires_at": expires_at,
        }

    def pair(self, new: bool = False) -> tuple[int, dict]:
        """A pairing code (ten minutes, once): its link for the app, and the same for
        Lineup on the web. On a server, root mints it into status/pair.json; ``new`` asks
        root for another one (drop/pair-request) and answers 202 until it is there."""
        if not self.env_out:
            if not self.state.get("applied_at"):
                return 409, {"error": "not_applied"}
            pair_file = self.status / "pair.json"
            with self.lock:
                if new:
                    self.pair_requested = self.clock()
                    self.pair_shown = None
                    wizard.write_private(self._path("pair-request"), "")
                    return 202, {"pending": True}
                if self.pair_shown:
                    return 200, self.pair_shown
            try:
                minted_at = pair_file.stat().st_mtime
                minted = json.loads(pair_file.read_text())
            except (OSError, ValueError):
                return 202, {"pending": True}
            if minted_at < self.pair_requested:
                return 202, {"pending": True}
            status, data = self._shown_pair(str(minted.get("link", "")), minted.get("expires_at"))
            if status == 200:
                with self.lock:
                    self.pair_shown = data
                    # Shown: root deletes its file (deploy/lineup apply), the page keeps it.
                    wizard.write_private(self._path("pair-seen"), "")
            return status, data
        if not self.token:
            return 409, {"error": "not_applied"}
        request = urllib.request.Request(  # noqa: S310 (agent_url is checked http(s) at start)
            f"{self.agent_url}/hub/v1/pairing-codes",
            data=json.dumps({"kind": "app"}).encode(),
            headers={"Authorization": f"Bearer {self.token}", "Content-Type": "application/json"},
            method="POST",
        )
        try:
            with self.open_url(request, timeout=10) as response:
                minted = json.load(response)
        except (OSError, ValueError):
            return 503, {"error": "agent"}
        return self._shown_pair(str(minted.get("pair_url", "")), minted.get("expires_at"))

    def done(self) -> None:
        with self.lock:
            self._forget_secret()
            self.state["done"] = True
            self._save()
            self.sessions.clear()
            self.token = None
            self.pair_link = None
            self.pair_shown = None
            self._path("done").write_text("")
            say("setup done: the setup page is closed for good")
            self.stop.set()


class Handler(BaseHTTPRequestHandler):
    server_version = "lineup-setup"
    sys_version = ""
    app: Setup  # set on the class made per server

    def log_message(self, format: str, *args: object) -> None:  # noqa: A002
        """No access log: a path or a header could carry what was typed."""

    def _client(self) -> str:
        """Whom the tries count against. X-Forwarded-For only from the proxy's own address
        (Caddy's, fixed in the Compose file), which sets it to the caller's address and
        nothing else: from anyone else, the header is whatever they wrote."""
        peer = self.client_address[0]
        proxy = self.app.trust_proxy
        if proxy and (proxy is True or peer in proxy):
            forwarded = self.headers.get("X-Forwarded-For", "")
            if forwarded:
                return forwarded.split(",")[-1].strip()
        return peer

    def _send(
        self, status: int, body: bytes, kind: str, extra: dict[str, str] | None = None
    ) -> None:
        self.send_response(status)
        for name, value in {**HEADERS, **(extra or {})}.items():
            self.send_header(name, value)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _json(self, status: int, data: dict, extra: dict[str, str] | None = None) -> None:
        self._send(status, json.dumps(data).encode(), "application/json", extra)

    def _cookie(self) -> str | None:
        for part in self.headers.get("Cookie", "").split(";"):
            name, _, value = part.strip().partition("=")
            if name == (PLAIN_COOKIE if self.app.plain_http else COOKIE):
                return value
        return None

    def _same_origin(self) -> bool:
        """Every write comes from this page: JSON (a form from elsewhere can't send it
        without asking first), and, when the browser says where from, from here."""
        if self.headers.get("Content-Type", "").split(";")[0].strip() != "application/json":
            return False
        site = self.headers.get("Sec-Fetch-Site")
        if site and site not in {"same-origin", "none"}:
            return False
        origin = self.headers.get("Origin")
        if origin:
            return urllib.parse.urlsplit(origin).netloc == self.headers.get("Host", "")
        return True

    def _body(self) -> dict | None:
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return None
        if not 0 < length <= MAX_BODY:
            return None
        try:
            data = json.loads(self.rfile.read(length))
        except ValueError:
            return None
        return data if isinstance(data, dict) else None

    def _gone(self) -> bool:
        app = self.app
        if app.state.get("done") or (app.state.get("unlocked_at") and app.over()):
            self._send(404, b"", "text/plain")
            return True
        return False

    def do_HEAD(self) -> None:  # noqa: N802
        self.do_GET()

    def do_GET(self) -> None:  # noqa: N802
        if self._gone():
            return
        path = urllib.parse.urlsplit(self.path).path
        if path in STATIC:
            name, kind = STATIC[path]
            self._send(200, (ASSETS / name).read_bytes(), kind)
            return
        if path == "/setup/api/info":
            reason = self.app.closed()
            self._json(200, {"open": reason is None, "reason": reason, **self._made_here()})
            return
        if path == "/setup/api/session":
            # The same browser after a reload: its cookie gets its CSRF token back.
            csrf = self.app.csrf_of(self._cookie())
            if csrf is None:
                self._json(200, {"session": False})
            else:
                self._json(200, {"csrf": csrf, **self.app.defaults()})
            return
        if path not in {"/setup/api/progress", "/setup/api/pair.svg", "/setup/api/diagnostic"}:
            self._send(404, b"", "text/plain")
            return
        if not self.app.session(self._cookie(), None, write=False):
            self._json(403, {"error": "locked"})
            return
        if path == "/setup/api/progress":
            self._json(200, self.app.progress())
        elif path == "/setup/api/pair.svg" and self.app.pair_link:
            self._send(200, qr_svg(self.app.pair_link).encode(), "image/svg+xml")
        elif path == "/setup/api/diagnostic" and (diagnostic := self.app.diagnostic()):
            self._send(
                200,
                diagnostic,
                "text/plain; charset=utf-8",
                {"Content-Disposition": 'attachment; filename="lineup-diagnostic.txt"'},
            )
        else:
            self._send(404, b"", "text/plain")

    def _made_here(self) -> dict:
        return {
            "code_on_server": self.app._path("setup-code").exists(),
            "plain_http": self.app.plain_http,
        }

    def do_POST(self) -> None:  # noqa: N802
        if self._gone():
            return
        path = urllib.parse.urlsplit(self.path).path
        if not path.startswith("/setup/api/"):
            self._send(404, b"", "text/plain")
            return
        if not self._same_origin():
            self._json(403, {"error": "origin"})
            return
        body = self._body()
        if body is None:
            self._json(400, {"error": "body"})
            return
        if path == "/setup/api/unlock":
            status, data = self.app.unlock(body.get("secret", ""), self._client())
            if status != 200:
                self._json(status, data)
                return
            if self.app.plain_http:
                cookie = (
                    f"{PLAIN_COOKIE}={data['sid']}; Path=/; Max-Age={SESSION_TTL}; HttpOnly; "
                    "SameSite=Strict"
                )
            else:
                cookie = (
                    f"{COOKIE}={data['sid']}; Path=/; Max-Age={SESSION_TTL}; Secure; HttpOnly; "
                    "SameSite=Strict"
                )
            self._json(
                200,
                {"csrf": data["csrf"], **self.app.defaults()},
                {"Set-Cookie": cookie},
            )
            return
        if not self.app.session(self._cookie(), self.headers.get("X-Setup-CSRF"), write=True):
            self._json(403, {"error": "locked"})
            return
        if path == "/setup/api/city":
            name = body.get("name")
            if not isinstance(name, str) or not 0 < len(name) <= 120:
                self._json(400, {"error": "answer", "field": "city"})
                return
            language = body.get("language") if body.get("language") in SUPPORTED_LANGUAGES else "en"
            try:
                found = self.app.lookup(name, language)
            except (OSError, ValueError):
                self._json(502, {"error": "lookup"})
                return
            keep = ("name", "country", "admin1", "latitude", "longitude", "country_code")
            self._json(200, {"found": {k: found.get(k) for k in keep} if found else None})
        elif path == "/setup/api/telegram":
            token = body.get("token")
            if not isinstance(token, str) or not re.fullmatch(r"\d+:[A-Za-z0-9_-]+", token):
                self._json(400, {"error": "answer", "field": "telegram_token"})
                return
            found = self.app.find_chat(token)
            self._json(200, {"chat": {"id": found[0], "name": found[1]} if found else None})
        elif path == "/setup/api/finish":
            status, data = self.app.apply(body.get("answers"))
            self._json(status, data)
        elif path == "/setup/api/pair":
            status, data = self.app.pair(new=body.get("new") is True)
            self._json(status, data)
        elif path == "/setup/api/done":
            self.app.done()
            self._json(200, {"ok": True})
        else:
            self._send(404, b"", "text/plain")


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request: object, client_address: object) -> None:
        """One line, never the request: the default prints its traceback to stderr."""
        error = sys.exc_info()[1]
        say(f"a request failed: {type(error).__name__}")


def serve(setup: Setup, host: str, port: int) -> ThreadingHTTPServer:
    handler = type("SetupHandler", (Handler,), {"app": setup})
    server = Server((host, port), handler)
    server.daemon_threads = True
    return server


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--state", type=Path, required=True, help="the state folder")
    parser.add_argument("--address", help="the server's address (name or IP)")
    parser.add_argument("--host", default="0.0.0.0")  # noqa: S104 (inside its container)
    parser.add_argument("--port", type=int, default=8090)
    parser.add_argument("--agent-url", default="http://agent:8000")
    parser.add_argument("--env-out", type=Path, help="write .env here instead of apply.env")
    parser.add_argument("--status", type=Path, help="root's folder: apply-status (read-only)")
    parser.add_argument("--given-hash", type=Path, help="a secret's SHA-256 made elsewhere")
    parser.add_argument(
        "--trust-proxy",
        action="append",
        metavar="ADDRESS",
        help="the proxy's own address (Caddy's, fixed): X-Forwarded-For is taken from it only",
    )
    parser.add_argument(
        "--compose-only",
        action="store_true",
        help="deploy/hostinger.yml: only the models the published image runs by itself (no "
        "Ollama); a restart of this container is the owner's way to a new code",
    )
    parser.add_argument("--address-file", type=Path, help="read the address from this file")
    parser.add_argument(
        "--plain-http",
        action="store_true",
        default=os.environ.get("LINEUP_SETUP_PLAIN_HTTP") == "1",
        help="served without HTTPS on the home network (compose/deploy-http.yml): a cookie a "
        "browser keeps over HTTP, and a warning on the page",
    )
    args = parser.parse_args(argv)
    address = args.address
    if args.address_file:
        address = args.address_file.read_text().strip()
    if not address:
        parser.error("--address or --address-file is needed")
    setup = Setup(
        args.state,
        address=address,
        agent_url=args.agent_url,
        env_out=args.env_out,
        status=args.status,
        given_hash=args.given_hash,
        trust_proxy=frozenset(args.trust_proxy or ()),
        providers=COMPOSE_ONLY_PROVIDERS if args.compose_only else PROVIDERS,
        unavailable=COMPOSE_ONLY_UNAVAILABLE if args.compose_only else (),
        plain_http=args.plain_http,
    )
    again = "restart this container" if args.compose_only else "sudo lineup setup --new-code"
    if setup.state.get("done") or (setup.status / "closed").exists():
        say("setup is done: nothing to serve.")
        return 0
    if args.compose_only and setup.reopen_if_unused():
        say("the last setup code expired or was used without finishing: a new one follows")
    code = setup.open()
    reason = setup.closed()
    if reason:
        # Started again after its secret was used, spent or out of time: a session lives
        # in memory only, so nobody could get in. Only the owner opens it again.
        say(f"closed ({reason}): {again} opens it again")
        return 0
    else:
        scheme = "http" if args.plain_http else "https"
        say(f"the setup page is open for an hour: {scheme}://{address}/setup")
        if code:
            # Shown here on purpose, to whoever reads the server's log: the design's way
            # in when no browser made the secret. Spent once setup is applied.
            say(f"setup code: {code}")
    server = serve(setup, args.host, args.port)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    while not setup.stop.wait(1):
        if setup._path("done").exists():
            break
        if setup.over():
            if setup.state.get("applied_at"):
                say("the time to pair the app is over: the setup page is closed for good")
                setup.done()
            else:
                # The hour passed or the one session ended unfinished: only the owner opens
                # it again, from the server (sudo lineup setup --new-code) or by a restart.
                say(f"closed ({setup.closed()}): {again} opens it again")
                break
    time.sleep(1)  # the last answer reaches the page
    server.shutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())
