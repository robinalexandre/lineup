"""The OAuth sign-in in front of the connected tools' tokens (docs/hub-api.md §39.3), for the
clients that take no token by hand: claude.ai's connectors and the like. The routes are in
hub_mcp_sign_in.py; a connection made here is a token of mcp_server.py like any other, with its
rights, its end, its history and its Disconnect.

What holds it, on an address everyone can call:

- **Closed unless the user opened it.** From a trusted device, for OPEN_FOR; one connection
  closes it again. Outside, nobody registers nor asks.
- **The browser that asks and the user who allows are tied by a code.** The page shows it, the
  user types it in Lineup: no request is ever pushed to them, so none can be slipped in.
- **PKCE (S256), exact redirect addresses, a code that works once and for a minute.** A code or
  a refresh token used again ends the connection.
- **Registering writes nothing**: the client's id is its own registration, signed.
- What waits is held in memory only: a restart forgets it, and the user starts again.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import ipaddress
import json
import re
import secrets
import threading
from collections.abc import Mapping
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Any
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit

from lineup_agent.hub_store import digest, iso
from lineup_agent.mcp_server import (
    NAME_LIMIT,
    SCOPES,
    TOKEN,
    TOKEN_PREFIX,
    McpServer,
    Token,
    TooMany,
    plain_text,
)

FEATURE = "mcp_sign_in"
OPEN_FOR = timedelta(minutes=15)
FLOW_FOR = timedelta(minutes=10)
CODE_FOR = timedelta(minutes=1)
ACCESS_FOR = timedelta(hours=1)
# A refresh whose answer was lost on the way is asked again: later than this, it was stolen.
REFRESH_AGAIN = timedelta(minutes=2)
MAX_FLOWS = 20
MAX_REDIRECTS = 5
REDIRECT_LIMIT = 500
CLIENT_LIMIT = 4_000
STATE_LIMIT = 2_000
# No letter or digit read as another one.
_LETTERS = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
CODE_LENGTH = 8
_CHALLENGE = re.compile(r"[A-Za-z0-9_-]{43}")
_VERIFIER = re.compile(r"[A-Za-z0-9._~-]{43,128}")


class OAuthError(Exception):
    """An error as OAuth names it (RFC 6749 §5.2, RFC 7591 §3.2.2)."""

    def __init__(self, code: str, detail: str) -> None:
        super().__init__(detail)
        self.code = code
        self.detail = detail


@dataclass(frozen=True, slots=True)
class Client:
    id: str
    name: str
    redirects: tuple[str, ...]


@dataclass(slots=True)
class Flow:
    """One browser waiting for the user's answer."""

    client: Client
    redirect: str
    state: str | None
    challenge: str
    code: str
    ends: datetime
    status: str = "pending"  # pending, allowed, denied, done
    name: str = ""
    scopes: tuple[str, ...] = ()
    days: int = 0
    device: str = ""


@dataclass(slots=True)
class Grant:
    """A one-time code, and the connection it made once it was used."""

    flow: Flow
    ends: datetime
    token_id: str | None = None
    used: bool = False


def _b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def _unb64(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def redirect_host(uri: str) -> str:
    return urlsplit(uri).hostname or ""


def redirect_allowed(uri: Any) -> bool:
    """An https address, or this computer's own for a program that listens on it (RFC 8252)."""
    if not isinstance(uri, str) or len(uri) > REDIRECT_LIMIT or not uri.isascii():
        return False
    if any(ch.isspace() or not ch.isprintable() or ch in "\\<>\"'" for ch in uri):
        return False
    try:
        parts = urlsplit(uri)
        host, _ = parts.hostname, parts.port
    except ValueError:
        return False
    if not host or "#" in uri or parts.username is not None or parts.password is not None:
        return False
    if parts.scheme == "https":
        return True
    if parts.scheme != "http":
        return False
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return host == "localhost"


def with_params(uri: str, params: Mapping[str, str | None]) -> str:
    parts = urlsplit(uri)
    query = parse_qsl(parts.query, keep_blank_values=True)
    query += [(key, value) for key, value in params.items() if value is not None]
    return urlunsplit(parts._replace(query=urlencode(query)))


def same_resource(asked: str, endpoint: str) -> bool:
    """Whether ``asked`` names this endpoint (RFC 8707), whatever the case of its host."""

    def canonical(url: str) -> tuple[str, str, int | None, str, str]:
        parts = urlsplit(url)
        port = parts.port or {"https": 443, "http": 80}.get(parts.scheme.lower())
        path = parts.path.rstrip("/")
        return parts.scheme.lower(), (parts.hostname or "").lower(), port, path, parts.query

    try:
        return canonical(asked) == canonical(endpoint)
    except ValueError:
        return False


class SignIns:
    """The sign-ins of one server, over its store of tokens."""

    def __init__(self, server: McpServer) -> None:
        self.server = server
        self.store = server.store
        self._lock = threading.Lock()
        self._open_until: datetime | None = None
        self._flows: dict[str, Flow] = {}
        self._grants: dict[str, Grant] = {}

    # --- When it answers ---

    def open(self) -> datetime:
        with self._lock:
            self._open_until = self.store.now() + OPEN_FOR
            return self._open_until

    def close(self) -> None:
        with self._lock:
            self._open_until = None
            self._flows.clear()

    def open_until(self) -> datetime | None:
        until = self._open_until
        return until if until is not None and until > self.store.now() else None

    def serving(self) -> bool:
        """Someone may sign in now, one just allowed is on its way back with its code, or a
        connection made that way still renews its tokens."""
        if self.open_until() is not None or self._returning():
            return True
        signed = self.store.signed_in()
        return any(
            token.id in signed and self.server.state_of(token) == "live"
            for token in self.store.tokens()
        )

    def _returning(self) -> bool:
        with self._lock:
            now = self.store.now()
            self._forget(now)
            return any(flow.status == "allowed" for flow in self._flows.values()) or any(
                not grant.used and grant.ends > now for grant in self._grants.values()
            )

    # --- The client ---

    def register(self, body: Mapping[str, Any]) -> Client:
        """The client's id holds what it registered, signed: nothing is kept for it."""
        redirects = body.get("redirect_uris")
        if (
            not isinstance(redirects, list)
            or not 1 <= len(redirects) <= MAX_REDIRECTS
            or not all(redirect_allowed(uri) for uri in redirects)
        ):
            raise OAuthError(
                "invalid_redirect_uri", "redirect_uris lists 1 to 5 https or loopback addresses."
            )
        name = body.get("client_name")
        name = " ".join(plain_text(name).split())[:NAME_LIMIT] if isinstance(name, str) else ""
        held = json.dumps([name, redirects], ensure_ascii=False, separators=(",", ":")).encode()
        signed = f"{_b64(held)}.{_b64(self._mac(held))}"
        if len(signed) > CLIENT_LIMIT:
            raise OAuthError("invalid_client_metadata", "The registration is too long.")
        return Client(signed, name, tuple(redirects))

    def _mac(self, held: bytes) -> bytes:
        key = self.store.secret("client_key").encode()
        return hmac.new(key, held, hashlib.sha256).digest()

    def client(self, client_id: Any) -> Client | None:
        if not isinstance(client_id, str) or not 0 < len(client_id) <= CLIENT_LIMIT:
            return None
        held, _, mac = client_id.partition(".")
        try:
            raw = _unb64(held)
            if not hmac.compare_digest(self._mac(raw), _unb64(mac)):
                return None
            name, redirects = json.loads(raw)
        except ValueError:
            return None
        return Client(client_id, name, tuple(redirects))

    # --- The browser ---

    def start(self, client: Client, redirect: str, params: Mapping[str, str], endpoint: str) -> str:
        """The secret name of a new flow, known only to the browser that asks. The caller
        checked the client and its redirect address: an error here may go back there."""
        if params.get("response_type") != "code":
            raise OAuthError("unsupported_response_type", "response_type is code.")
        challenge = params.get("code_challenge", "")
        if params.get("code_challenge_method") != "S256" or not _CHALLENGE.fullmatch(challenge):
            raise OAuthError("invalid_request", "PKCE with S256 is required.")
        if "resource" in params and not same_resource(params["resource"], endpoint):
            raise OAuthError("invalid_target", "resource is not this server's address.")
        state = params.get("state")
        if state is not None and len(state) > STATE_LIMIT:
            raise OAuthError("invalid_request", "state is too long.")
        now = self.store.now()
        with self._lock:
            self._forget(now)
            if len(self._flows) >= MAX_FLOWS:
                raise OAuthError("temporarily_unavailable", "Too many sign-ins at once.")
            taken = {flow.code for flow in self._flows.values()}
            while (code := "".join(secrets.choice(_LETTERS) for _ in range(CODE_LENGTH))) in taken:
                pass
            flow_id = secrets.token_urlsafe(32)
            self._flows[digest(flow_id)] = Flow(
                client, redirect, state, challenge, code, now + FLOW_FOR
            )
        return flow_id

    def _forget(self, now: datetime) -> None:
        self._flows = {key: flow for key, flow in self._flows.items() if flow.ends > now}
        self._grants = {
            key: grant for key, grant in self._grants.items() if grant.ends + FLOW_FOR > now
        }

    def flow(self, flow_id: str) -> Flow | None:
        with self._lock:
            self._forget(self.store.now())
            return self._flows.get(digest(flow_id))

    def finish(self, flow: Flow, issuer: str) -> str | None:
        """Where the browser goes once the user answered; None the second time."""
        with self._lock:
            if flow.status not in ("allowed", "denied"):
                return None
            allowed, flow.status = flow.status == "allowed", "done"
            back: dict[str, str | None] = {"state": flow.state, "iss": issuer}
            if not allowed:
                return with_params(flow.redirect, {"error": "access_denied", **back})
            code = secrets.token_urlsafe(32)
            self._grants[digest(code)] = Grant(flow, self.store.now() + CODE_FOR)
            return with_params(flow.redirect, {"code": code, **back})

    # --- The user, in the app ---

    def by_code(self, code: Any) -> Flow | None:
        """The browser waiting that shows this code, however the user typed it."""
        typed = "".join(ch for ch in code.upper() if ch.isalnum()) if isinstance(code, str) else ""
        if len(typed) != CODE_LENGTH or not typed.isascii():
            return None
        with self._lock:
            self._forget(self.store.now())
            for flow in self._flows.values():
                if flow.status == "pending" and secrets.compare_digest(flow.code, typed):
                    return flow
        return None

    def answer(
        self,
        flow: Flow,
        allow: bool,
        device: str,
        name: str = "",
        scopes: tuple[str, ...] = (),
        days: int = 0,
    ) -> bool:
        """The first answer counts. An allowed one closes the sign-in to anybody else."""
        with self._lock:
            if flow.status != "pending":
                return False
            if allow:
                flow.name, flow.scopes, flow.days, flow.device = name, scopes, days, device
                self._open_until = None
            flow.status = "allowed" if allow else "denied"
        return True

    # --- The tokens ---

    def exchange(self, form: Mapping[str, str], endpoint: str) -> dict[str, Any]:
        client = self.client(form.get("client_id"))
        if client is None:
            raise OAuthError("invalid_client", "Unknown client: register again.")
        if "resource" in form and not same_resource(form["resource"], endpoint):
            raise OAuthError("invalid_target", "resource is not this server's address.")
        kind = form.get("grant_type")
        if kind == "authorization_code":
            return self._from_code(client, form)
        if kind == "refresh_token":
            return self._from_refresh(client, form)
        raise OAuthError("unsupported_grant_type", "authorization_code or refresh_token.")

    def _from_code(self, client: Client, form: Mapping[str, str]) -> dict[str, Any]:
        wrong = OAuthError("invalid_grant", "This code is unknown, used or expired.")
        with self._lock:
            grant = self._grants.get(digest(form.get("code", "")))
            if grant is None:
                raise wrong
            if grant.used:
                # Read by somebody else on its way: neither of the two keeps the connection.
                if grant.token_id is not None:
                    self.store.revoke(grant.token_id)
                raise wrong
            flow = grant.flow
            verifier = form.get("code_verifier", "")
            proof = _b64(hashlib.sha256(verifier.encode()).digest())
            grant.used = True
            if (
                grant.ends <= self.store.now()
                or flow.client.id != client.id
                or form.get("redirect_uri", flow.redirect) != flow.redirect
                or not _VERIFIER.fullmatch(verifier)
                or not hmac.compare_digest(proof, flow.challenge)
            ):
                raise wrong
            try:
                token, _ = self.store.create(flow.name, flow.scopes, flow.days, flow.device)
            except TooMany:
                raise wrong from None
            grant.token_id = token.id
        if self.server.state_of(token) != "live":
            self.store.revoke(token.id)
            raise wrong
        return self._issue(token, client)

    def _from_refresh(self, client: Client, form: Mapping[str, str]) -> dict[str, Any]:
        wrong = OAuthError("invalid_grant", "This connection ended: sign in again.")
        secret = form.get("refresh_token", "")
        if not TOKEN.fullmatch(secret):
            raise wrong
        token = self.store.renew(secret, digest(client.id), REFRESH_AGAIN)
        if token is None or self.server.state_of(token) != "live":
            raise wrong
        return self._issue(token, client)

    def _issue(self, token: Token, client: Client) -> dict[str, Any]:
        now = self.store.now()
        ends = datetime.fromisoformat(token.expires_at)
        access, refresh = (TOKEN_PREFIX + secrets.token_urlsafe(32) for _ in range(2))
        access_ends = min(ends, now + ACCESS_FOR)
        self.store.grant(token.id, digest(client.id), access, iso(access_ends), refresh, iso(ends))
        return {
            "access_token": access,
            "token_type": "Bearer",
            "expires_in": max(1, int((access_ends - now).total_seconds())),
            "refresh_token": refresh,
            "scope": " ".join(scope for scope in SCOPES if scope in token.scopes),
        }
