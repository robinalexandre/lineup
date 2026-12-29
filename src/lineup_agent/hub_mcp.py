"""The MCP server's routes (docs/hub-api.md §39, over mcp_server.py): the one an MCP client
calls, ``POST /mcp``, with a token of its own kind; and the app's, where the user makes and
revokes those tokens, reads what each one did, and allows or refuses what it asked to send.

``POST /mcp`` answers ``404`` until a first token exists, or a tool may sign in
(hub_mcp_sign_in.py). It is called by programs, not by
web pages: a page of another site (``Origin``) and a name that is not this server's
(``Host``, a DNS rebinding) are refused before the token is read.
"""

from __future__ import annotations

import ipaddress
import logging
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

from fastapi import APIRouter, FastAPI, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import mcp_server
from lineup_agent.automations import TargetRefused
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    _bearer,
    choice_field,
    hub_store,
    invalid,
    no_content,
    not_found,
    read_json,
    respond,
    text_field,
    too_large,
    unauthorized,
)
from lineup_agent.hub_dev import Context
from lineup_agent.hub_features import listed
from lineup_agent.hub_overview import HANDOFF_WAITING, _item
from lineup_agent.hub_passkeys import positions_refusal
from lineup_agent.hub_push import Event
from lineup_agent.hub_sessions import clean_line
from lineup_agent.hub_store import Device
from lineup_agent.i18n import strings
from lineup_agent.mcp_notes import NoteMerged, NotesUnreachable, ToolNotes
from lineup_agent.mcp_sign_in import SignIns

log = logging.getLogger(__name__)
router = APIRouter(prefix=ROUTE, include_in_schema=False)

PATH = "/mcp"
RESOURCE_METADATA = "/.well-known/oauth-protected-resource"
# The row of "Needs you" and the push of a request waiting (hub_needs_you.FAMILIES).
ROW = "tool"
# Where a request's push leads: Connected tools, in every app.
LINK = "hub://tools"

_UNTRUSTED = {
    "untrusted_pairing": {
        "en": "This device was paired with a code from a browser: connect tools from the "
        "iPhone or Mac app.",
        "fr": "Cet appareil a été appairé avec un code venu d'un navigateur : connecte les "
        "outils depuis l'app iPhone ou Mac.",
        "es": "Este dispositivo se vinculó con un código de un navegador: conecta las "
        "herramientas desde la app de iPhone o Mac.",
        "zh": "此设备用浏览器生成的代码配对：请在 iPhone 或 Mac App 中连接工具。",
    },
    "no_passkey": {
        "en": "This browser has no passkey: connect tools from the iPhone or Mac app.",
        "fr": "Ce navigateur n'a pas de clé d'accès : connecte les outils depuis l'app iPhone "
        "ou Mac.",
        "es": "Este navegador no tiene llave de acceso: conecta las herramientas desde la app "
        "de iPhone o Mac.",
        "zh": "此浏览器没有通行密钥：请在 iPhone 或 Mac App 中连接工具。",
    },
    "passkey_required": {
        "en": "Connecting a tool, or allowing what it asks, needs a passkey check on this browser.",
        "fr": "Connecter un outil, ou accepter ce qu'il demande, exige une vérification par clé "
        "d'accès sur ce navigateur.",
        "es": "Conectar una herramienta, o permitir lo que pide, requiere una comprobación con "
        "llave de acceso en este navegador.",
        "zh": "连接工具或允许其请求，需要在此浏览器上进行通行密钥验证。",
    },
}


def _trusted(request: Request, device: Device) -> None:
    """The bar of everything that drives a computer (hub_passkeys.positions_refusal): a
    stolen web session alone makes no token and allows nothing."""
    refusal = positions_refusal(request, device)
    if refusal is not None:
        words = _UNTRUSTED.get(refusal.code, {"en": refusal.detail})
        raise HubError(403, refusal.code, words["en"], words=words)


def _server(request: Request) -> mcp_server.McpServer:
    hub_store(request)
    found: mcp_server.McpServer | None = getattr(request.app.state, "mcp_server", None)
    if found is None:
        raise not_found("This server has no MCP server.")
    return found


# --- The MCP route --------------------------------------------------------------------------


def _host_name(netloc: str) -> str:
    try:
        return (urlsplit(f"//{netloc}").hostname or "").rstrip(".").lower()
    except ValueError:
        return ""


def _is_address(name: str) -> bool:
    try:
        ipaddress.ip_address(name)
    except ValueError:
        return False
    return True


def check_address(request: Request) -> None:
    """Refuses a page of another site, and a name that is not this server's: PUBLIC_URL's, or
    an address or ``localhost``, which no rebound DNS name can be."""
    public = request.app.state.settings.public_url
    known = {"localhost", *({_host_name(urlsplit(public).netloc)} if public else ())} - {""}

    def ours(name: str) -> bool:
        return name in known or _is_address(name)

    hosts = request.headers.getlist("host")
    if len(hosts) != 1 or not ours(_host_name(hosts[0])):
        raise HubError(403, "forbidden", "This server is not reached under that name here.")
    for origin in request.headers.getlist("origin"):
        # "null" (a sandboxed page, a file) has no host, so it is refused too.
        if _host_name(urlsplit(origin).netloc) != _host_name(hosts[0]):
            raise HubError(403, "forbidden", "A web page of another site may not call this.")


def _rpc(request: Request, content: dict[str, Any], status: int = 200) -> Response:
    return respond(request, content, status)


@router.post(PATH)
async def mcp_endpoint(request: Request) -> Response:
    server = _server(request)
    check_address(request)
    token = server.authenticate(_bearer(request))
    if token is None:
        signs = getattr(request.app.state, "mcp_sign_in", None)
        if signs is not None and signs.serving():
            # Where a client that signs in starts (RFC 9728 §5.1).
            pointer = f'Bearer resource_metadata="{resource_metadata_url(request)}"'
            raise HubError(
                401,
                "unauthorized",
                "Missing, unknown or revoked token.",
                headers={"WWW-Authenticate": pointer},
            )
        if not server.enabled():
            raise not_found("No tool is connected to this server.")
        raise unauthorized()
    if wait := server.limiter.wait(token.id):
        raise HubError(
            429, "rate_limited", "Too many calls: wait.", headers={"Retry-After": str(wait)}
        )
    with server.slot(token) as free:
        if not free:
            raise HubError(
                429, "rate_limited", "Too many calls at once.", headers={"Retry-After": "1"}
            )
        return await _answer(request, server, token)


async def _answer(
    request: Request, server: mcp_server.McpServer, token: mcp_server.Token
) -> Response:
    kind = request.headers.get("content-type", "").partition(";")[0].strip().lower()
    if kind != "application/json":
        raise HubError(415, "bad_request", "A message is sent as application/json.")
    version = request.headers.get("mcp-protocol-version")
    if version is not None and version not in mcp_server.PROTOCOL_HEADERS:
        error = mcp_server.rpc_error(
            mcp_server.INVALID_REQUEST, "This server does not speak that version of MCP."
        )
        return _rpc(request, error, 400)
    try:
        message = await read_json(request, mcp_server.BODY_LIMIT)
    except HubError as exc:
        if exc.status == 413:
            raise too_large(mcp_server.BODY_LIMIT) from None
        # JSON that is no object (a batch, which MCP no longer has) is a wrong request; the
        # rest does not read as JSON.
        wrong = "must be a JSON object" in exc.detail
        code = mcp_server.INVALID_REQUEST if wrong else mcp_server.PARSE_ERROR
        return _rpc(request, mcp_server.rpc_error(code, exc.detail), 400)
    try:
        answer = await server.handle(token, message)
    except mcp_server.RpcError as exc:
        return _rpc(request, mcp_server.rpc_error(exc.code, exc.message), 400)
    if answer is None:
        response = no_content()
        response.status_code = 202
        return response
    return _rpc(request, answer)


# --- The app's routes: tokens ---------------------------------------------------------------


def _token_json(server: mcp_server.McpServer, token: mcp_server.Token) -> dict[str, Any]:
    return token.as_json(server.state_of(token))


def public_base(request: Request) -> str:
    public = request.app.state.settings.public_url
    return public.rstrip("/") if public else f"{request.url.scheme}://{request.url.netloc}"


def _endpoint(request: Request) -> str:
    return f"{public_base(request)}{ROUTE}{PATH}"


def resource_metadata_url(request: Request) -> str:
    return f"{public_base(request)}{RESOURCE_METADATA}{ROUTE}{PATH}"


async def _request_json(server: mcp_server.McpServer, found: dict[str, Any]) -> dict[str, Any]:
    """A request as the app shows it: the exact text, who asks, and the session it is for by
    the title it has now (``null`` once no tool may reach it)."""
    session = await server.readers.session(found["session_id"])
    return {
        "id": found["id"],
        "token_id": found["token_id"],
        "name": found["name"],
        "tool": found["tool"],
        "session": {
            "id": found["session_id"],
            "title": session["title"] if session else None,
            "machine": session["machine"] if session else None,
        },
        "text": found["text"],
        "digest": found["digest"],
        "state": found["state"],
        "detail": found["detail"],
        "created_at": found["created_at"],
        "expires_at": found["expires_at"],
        "answered_at": found["answered_at"],
    }


@router.get("/mcp/tokens")
async def list_tokens(request: Request, _: AppDevice) -> Response:
    """The connected tools, the scopes a new one may have, and the address to give it."""
    server = _server(request)
    return respond(
        request,
        {
            "endpoint": _endpoint(request),
            "tokens": [_token_json(server, token) for token in server.store.tokens()],
            "scopes": [
                {
                    "name": scope,
                    "writes": scope in mcp_server.WRITE_SCOPES,
                    "available": server.readers.available(scope),
                }
                for scope in mcp_server.SCOPES
            ],
            "days": {"default": mcp_server.DEFAULT_DAYS, "max": mcp_server.MAX_DAYS},
        },
    )


def _scopes(body: dict[str, Any]) -> tuple[str, ...]:
    asked = body.get("scopes")
    if (
        not isinstance(asked, list)
        or not asked
        or not all(isinstance(s, str) and s in mcp_server.SCOPES for s in asked)
    ):
        raise invalid("scopes", f"scopes lists at least one of: {', '.join(mcp_server.SCOPES)}.")
    return tuple(scope for scope in mcp_server.SCOPES if scope in asked)


def _token_days(body: dict[str, Any]) -> int:
    days = body.get("expires_in_days", mcp_server.DEFAULT_DAYS)
    if type(days) is not int or not 1 <= days <= mcp_server.MAX_DAYS:
        raise invalid("expires_in_days", f"expires_in_days is 1 to {mcp_server.MAX_DAYS}.")
    return days


@router.post("/mcp/tokens")
async def create_token(request: Request, me: AppDevice) -> Response:
    """A trusted device's. ``secret`` is in this answer only, so no ``Idempotency-Key``: a
    replay would have to keep it."""
    server = _server(request)
    _trusted(request, me)
    body = await read_json(request)
    if isinstance(body.get("name"), str):
        # It stands in the confirmation and in what the session is told.
        body["name"] = mcp_server.plain_text(body["name"])
    name = text_field(body, "name", mcp_server.NAME_LIMIT, required=True) or ""
    scopes, days = _scopes(body), _token_days(body)
    try:
        token, secret = server.store.create(name, scopes, days, me.id)
    except mcp_server.TooMany:
        raise HubError(
            409, "too_many", f"At most {mcp_server.MAX_TOKENS} connected tools."
        ) from None
    log.info("MCP token %s created by %s: %s", token.id, me.id, ", ".join(scopes))
    return respond(request, {"token": _token_json(server, token), "secret": secret}, 201)


@router.delete("/mcp/tokens/{token_id}")
async def revoke_token(token_id: str, request: Request, me: AppDevice) -> Response:
    """Any paired app's, as turning a computer off is: it only ever takes a right away."""
    server = _server(request)
    waiting = [r["id"] for r in server.store.requests(pending=True) if r["token_id"] == token_id]
    if not mcp_server.TOKEN_ID.fullmatch(token_id) or not server.store.revoke(token_id):
        raise not_found("No such connected tool.")
    log.info("MCP token %s revoked by %s", token_id, me.id)
    _settled(request.app, waiting)
    return no_content()


@router.get("/mcp/tokens/{token_id}/calls")
async def token_calls(token_id: str, request: Request, _: AppDevice) -> Response:
    """Its latest calls: the tool, the time and how it went, never what was asked or read."""
    server = _server(request)
    if not mcp_server.TOKEN_ID.fullmatch(token_id) or server.store.token(token_id) is None:
        raise not_found("No such connected tool.")
    return respond(request, {"calls": server.store.calls(token_id)})


# --- The app's routes: the notes tools saved ---------------------------------------------------


def _notes(request: Request) -> ToolNotes:
    _server(request)
    found: ToolNotes | None = getattr(request.app.state, "mcp_notes", None)
    if found is None:
        raise not_found("No tool may save a note on this server.")
    return found


@router.get("/mcp/notes")
async def list_notes(request: Request, _: AppDevice) -> Response:
    """The latest first, those of a tool since disconnected too."""
    return respond(request, {"notes": _notes(request).listed()})


@router.delete("/mcp/notes/{note_id}")
async def delete_note(note_id: str, request: Request, me: AppDevice) -> Response:
    try:
        known = await _notes(request).delete(note_id)
    except NotesUnreachable:
        raise HubError(502, "unavailable", "The notes can't be reached now.") from None
    except NoteMerged:
        raise HubError(
            409, "merged", "This note was brought together with others: put them apart first."
        ) from None
    if not known:
        raise not_found("No such note.")
    log.info("MCP note %s deleted by %s", note_id, me.id)
    return no_content()


# --- The app's routes: what a tool asks -------------------------------------------------------


@router.get("/mcp/requests")
async def list_requests(request: Request, _: AppDevice) -> Response:
    """What waits for the user first, then what was answered lately."""
    server = _server(request)
    found = [await _request_json(server, r) for r in server.store.requests()]
    return respond(request, {"requests": found})


@router.post("/mcp/requests/{request_id}/answer")
async def answer_request(request_id: str, request: Request, me: AppDevice) -> Response:
    """``allow``, from a trusted device that gives back the ``digest`` of the very request it
    showed, or ``deny``, from any. The first answer counts; the text then goes once."""
    server = _server(request)
    found = (
        server.store.request(request_id) if mcp_server.REQUEST_ID.fullmatch(request_id) else None
    )
    if found is None:
        raise not_found("No such request.")
    body = await read_json(request)
    decision = choice_field(body, "decision", ("allow", "deny"))
    if decision == "allow":
        _trusted(request, me)
        if body.get("digest") != found["digest"]:
            raise invalid("digest", "digest is the request's own: the text shown.")
    if found["state"] != "pending":
        raise _over(found["state"])
    if decision == "deny":
        if not server.store.settle(request_id, "denied", me.id):
            raise _over("answered")
        answered = server.store.request(request_id) or found
    else:
        try:
            answered = await server.confirm(request_id, me.id)
        except TargetRefused as refused:
            raise HubError(409, refused.code, refused.detail) from None
    log.info("MCP request %s: %s by %s", request_id, answered["state"], me.id)
    _settled(request.app, [request_id])
    return respond(request, {"request": await _request_json(server, answered)})


def _over(state: str) -> HubError:
    if state in ("expired", "canceled"):
        return HubError(409, state, "This request expired or was canceled.")
    return HubError(409, "answered", "This request was already answered or expired.")


# --- Today and the pushes ---------------------------------------------------------------------


def _settled(app: FastAPI, request_ids: list[str]) -> None:
    """Answered on one device, a request leaves Today and the Notification Center on all."""
    center = getattr(app.state, "hub_push", None)
    if request_ids and center is not None and center.enabled:
        cleared = center.store.clear_notifications([(ROW, r) for r in request_ids])
        center.refresh_devices({"overview"}, cleared)


def _push(app: FastAPI, found: dict[str, Any]) -> None:
    """One push per request. It names the tool only: what it asks is read in the app."""
    center = getattr(app.state, "hub_push", None)
    if center is None or not center.enabled:
        return
    s = strings(app.state.settings.language)
    center.notify(
        Event(
            kind="tool.request",
            item_id=found["id"],
            space=center.space("chat", {"title": found["name"]}),
            title=s.hub_push_tool_request_title.format(name=found["name"]),
            body=s.hub_push_tool_request_body,
            thread="tools",
            url=LINK,
            occurrence=found["id"],
        )
    )


async def request_rows(request: Request, ctx: Context) -> dict[str, list[dict[str, Any]]]:
    """The overview's requests waiting, for an app that asked for the whole "Needs you"."""
    server: mcp_server.McpServer | None = getattr(request.app.state, "mcp_server", None)
    if server is None or request.query_params.get("needs_you") not in ("1", "true"):
        return {}
    if mcp_server.FEATURE not in listed(request.app):
        return {}
    rows = []
    for found in await run_in_threadpool(server.store.requests, pending=True):
        row = _item(
            ROW,
            found["id"],
            ctx.space("chat", {"title": found["name"]}),
            clean_line(found["name"], mcp_server.NAME_LIMIT),
            "tool_request",
            "attention",
            severity=HANDOFF_WAITING,
            at=found["created_at"],
            unread=True,
            needs_answer=True,
        )
        row["expires_at"] = found["expires_at"]
        rows.append(row)
    return {"attention": rows}


# --- Wiring -----------------------------------------------------------------------------------


def serve_mcp(app: FastAPI, hub_dir: str, registry: object, sender: Any) -> None:
    """Opens the store: the route itself answers 404 until a first token exists."""
    server = mcp_server.McpServer(
        app,
        mcp_server.McpStore(Path(hub_dir) / mcp_server.DB_FILE),
        registry,
        sender,
        lambda found: _push(app, found),
    )
    app.state.mcp_server = server
    app.state.mcp_notes = None
    # A client that signs in is given addresses it can check: PUBLIC_URL's, at its root.
    public = urlsplit(app.state.settings.public_url or "")
    signs = public.scheme == "https" and public.path in ("", "/")
    app.state.mcp_sign_in = SignIns(server) if signs else None
    app.state.mcp_sign_in_limits = {}
