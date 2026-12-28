"""The routes of the connected tools' OAuth sign-in (docs/hub-api.md §39.3, over mcp_sign_in.py).

Three kinds: what a client reads and calls (the two metadata documents at the root, ``register``
and ``token``), the page its user's browser waits on (``authorize``), and the app's, where the
user opens the sign-in, types the code of that page and picks the rights. The first two answer
``404`` while nobody may sign in and no connection lives.
"""

from __future__ import annotations

import html
import json
import logging
from typing import Any
from urllib.parse import parse_qsl, urlsplit

from fastapi import APIRouter, Request, Response
from fastapi.responses import HTMLResponse, RedirectResponse

from lineup_agent import mcp_server, mcp_sign_in
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    RateLimiter,
    _budget_key,
    _client,
    choice_field,
    invalid,
    no_content,
    not_found,
    read_json,
    request_language,
    respond,
    text_field,
    too_large,
)
from lineup_agent.hub_features import listed
from lineup_agent.hub_mcp import PATH as MCP
from lineup_agent.hub_mcp import (
    RESOURCE_METADATA,
    _scopes,
    _server,
    _token_days,
    _trusted,
    check_address,
    public_base,
)
from lineup_agent.mcp_sign_in import OAuthError, SignIns

log = logging.getLogger(__name__)
router = APIRouter(prefix=ROUTE, include_in_schema=False)
well_known = APIRouter(include_in_schema=False)

SERVER_METADATA = "/.well-known/oauth-authorization-server"
FORM_LIMIT = 16 * 1024
CALLS_PER_MINUTE = 30
# The page asks again by itself this often; the limit leaves room for it.
REFRESH_SECONDS = 3
PAGE_CALLS_PER_MINUTE = 60
_NO_STORE = {"Cache-Control": "no-store", "Pragma": "no-cache"}
PAGE_HEADERS = {
    "Cache-Control": "no-store",
    "Referrer-Policy": "no-referrer",
    "X-Frame-Options": "DENY",
    "X-Content-Type-Options": "nosniff",
    "Content-Security-Policy": (
        "default-src 'none'; style-src 'unsafe-inline'; form-action 'none'; "
        "frame-ancestors 'none'; base-uri 'none'"
    ),
}

_WORDS: dict[str, dict[str, str]] = {
    "en": {
        "title": "Connect to Lineup",
        "asks": "{client} asks to connect to your Lineup.",
        "back": "The answer goes back to {host}.",
        "type": "In Lineup, open Settings, Connected tools, and type this code:",
        "wait": "This page goes on by itself once you have answered. The code lasts 10 minutes.",
        "yours": "Only type it if you started this connection yourself.",
        "unnamed": "A tool",
        "closed": "Lineup is not taking new connections. In Settings, Connected tools, tap "
        "“Connect with a code”, then start again.",
        "wrong": "This connection can't be started: the tool's request is not valid.",
        "over": "This connection is over: you can close this page.",
        "busy": "Too many tries. Wait a minute, then start again.",
    },
    "fr": {
        "title": "Se connecter à Lineup",
        "asks": "{client} demande à se connecter à votre Lineup.",
        "back": "La réponse repart vers {host}.",
        "type": "Dans Lineup, ouvrez Réglages, Outils connectés, et tapez ce code :",
        "wait": "Cette page continue toute seule après votre réponse. Le code dure 10 minutes.",
        "yours": "Ne le tapez que si vous avez lancé cette connexion vous-même.",
        "unnamed": "Un outil",
        "closed": "Lineup n'accepte pas de nouvelle connexion. Dans Réglages, Outils connectés, "
        "touchez « Connecter par code », puis recommencez.",
        "wrong": "Cette connexion ne peut pas démarrer : la demande de l'outil n'est pas valable.",
        "over": "Cette connexion est terminée : vous pouvez fermer cette page.",
        "busy": "Trop d'essais. Attendez une minute, puis recommencez.",
    },
    "es": {
        "title": "Conectarse a Lineup",
        "asks": "{client} pide conectarse a tu Lineup.",
        "back": "La respuesta vuelve a {host}.",
        "type": "En Lineup, abre Ajustes, Herramientas conectadas, y escribe este código:",
        "wait": "Esta página sigue sola cuando respondas. El código dura 10 minutos.",
        "yours": "Escríbelo solo si has iniciado tú esta conexión.",
        "unnamed": "Una herramienta",
        "closed": "Lineup no acepta conexiones nuevas. En Ajustes, Herramientas conectadas, toca "
        "«Conectar con un código» y vuelve a empezar.",
        "wrong": "Esta conexión no puede empezar: la petición de la herramienta no es válida.",
        "over": "Esta conexión ha terminado: puedes cerrar esta página.",
        "busy": "Demasiados intentos. Espera un minuto y vuelve a empezar.",
    },
    "zh": {
        "title": "连接到 Lineup",
        "asks": "{client} 请求连接到你的 Lineup。",
        "back": "结果将返回到 {host}。",
        "type": "在 Lineup 中打开“设置”、“已连接的工具”，然后输入此代码：",
        "wait": "你答复后，此页面会自动继续。代码 10 分钟内有效。",
        "yours": "只有当你自己发起了此连接时才输入。",
        "unnamed": "某个工具",
        "closed": "Lineup 目前不接受新连接。请在“设置”、“已连接的工具”中"
        "轻点“用代码连接”，然后重新开始。",
        "wrong": "无法开始此连接：该工具的请求无效。",
        "over": "此连接已结束：你可以关闭此页面。",
        "busy": "尝试次数过多。请等待一分钟后重新开始。",
    },
}
_PAGE = """<!doctype html>
<html lang="{lang}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>{title}</title><style>
:root {{ color-scheme: light dark; }}
body {{ font: 17px/1.5 -apple-system, system-ui, sans-serif; max-width: 30rem;
  margin: 12vh auto; padding: 0 1.25rem; }}
h1 {{ font-size: 1.4rem; }}
.code {{ font: 600 2rem/1.2 ui-monospace, monospace; letter-spacing: .12em; margin: 1.25rem 0;
  user-select: all; }}
</style></head><body><main><h1>{title}</h1>
{body}
</main></body></html>
"""


def _page(request: Request, lines: list[str], status: int = 200, code: str = "") -> Response:
    language = request_language(request)
    words = _WORDS.get(language, _WORDS["en"])
    body = [f"<p>{html.escape(line)}</p>" for line in lines]
    if code:
        shown = f"{code[:4]} {code[4:]}"
        body.insert(3, f'<p class="code">{html.escape(shown)}</p>')
    text = _PAGE.format(lang=language, title=html.escape(words["title"]), body="\n".join(body))
    headers = dict(PAGE_HEADERS)
    if code:
        headers["Refresh"] = str(REFRESH_SECONDS)
    return HTMLResponse(text, status, headers=headers)


def _say(request: Request, word: str, status: int) -> Response:
    return _page(
        request, [_WORDS.get(request_language(request), _WORDS["en"])[word]], status=status
    )


def _oauth_error(request: Request, exc: OAuthError) -> Response:
    status = 401 if exc.code == "invalid_client" else 400
    return respond(
        request, {"error": exc.code, "error_description": exc.detail}, status, headers=_NO_STORE
    )


def _limited(request: Request, what: str, limit: int = CALLS_PER_MINUTE) -> int:
    """Seconds this caller waits, by address: these routes know nobody yet."""
    limiters: dict[str, RateLimiter] = request.app.state.mcp_sign_in_limits
    limiter = limiters.setdefault(what, RateLimiter(limit, 60.0))
    return limiter.wait(_budget_key(_client(request)))


def _refuse_flood(request: Request, what: str) -> None:
    if wait := _limited(request, what):
        raise HubError(
            429, "rate_limited", "Too many calls: wait.", headers={"Retry-After": str(wait)}
        )


def _sign_ins(request: Request) -> SignIns:
    """The sign-in, where the server has an https address of its own."""
    _server(request)
    found: SignIns | None = getattr(request.app.state, "mcp_sign_in", None)
    if found is None or not {mcp_server.FEATURE, mcp_sign_in.FEATURE} <= listed(request.app):
        raise not_found("This server takes no sign-in from a tool.")
    return found


def _serving(request: Request) -> SignIns:
    signs = _sign_ins(request)
    check_address(request)
    if not signs.serving():
        raise not_found("No tool may sign in to this server now.")
    return signs


def _endpoint(request: Request) -> str:
    return f"{public_base(request)}{ROUTE}{MCP}"


# --- What a client reads and calls ------------------------------------------------------------


@well_known.get(RESOURCE_METADATA)
@well_known.get(f"{RESOURCE_METADATA}{ROUTE}{MCP}")
async def resource_metadata(request: Request) -> Response:
    """RFC 9728: what the MCP endpoint is, and who gives its tokens."""
    _serving(request)
    return respond(
        request,
        {
            "resource": _endpoint(request),
            "authorization_servers": [public_base(request)],
            "scopes_supported": list(mcp_server.SCOPES),
            "bearer_methods_supported": ["header"],
            "resource_name": "Lineup",
        },
    )


@well_known.get(SERVER_METADATA)
async def server_metadata(request: Request) -> Response:
    """RFC 8414."""
    _serving(request)
    base = _endpoint(request)
    return respond(
        request,
        {
            "issuer": public_base(request),
            "authorization_endpoint": f"{base}/authorize",
            "token_endpoint": f"{base}/token",
            "registration_endpoint": f"{base}/register",
            "scopes_supported": list(mcp_server.SCOPES),
            "response_types_supported": ["code"],
            "response_modes_supported": ["query"],
            "grant_types_supported": ["authorization_code", "refresh_token"],
            "token_endpoint_auth_methods_supported": ["none"],
            "code_challenge_methods_supported": ["S256"],
            "authorization_response_iss_parameter_supported": True,
        },
    )


@router.post("/mcp/register")
async def register(request: Request) -> Response:
    """RFC 7591, while the user opened the sign-in; it keeps nothing."""
    signs = _serving(request)
    _refuse_flood(request, "register")
    if signs.open_until() is None:
        closed = OAuthError("invalid_client_metadata", "Open the sign-in in Lineup first.")
        return _oauth_error(request, closed)
    try:
        client = signs.register(await read_json(request, FORM_LIMIT))
    except OAuthError as exc:
        return _oauth_error(request, exc)
    return respond(
        request,
        {
            "client_id": client.id,
            "client_name": client.name,
            "redirect_uris": list(client.redirects),
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
        },
        201,
        headers=_NO_STORE,
    )


async def _form(request: Request) -> dict[str, str]:
    kind = request.headers.get("content-type", "").partition(";")[0].strip().lower()
    if kind != "application/x-www-form-urlencoded":
        raise OAuthError("invalid_request", "The body is application/x-www-form-urlencoded.")
    raw = bytearray()
    async for chunk in request.stream():
        raw += chunk
        if len(raw) > FORM_LIMIT:
            raise too_large(FORM_LIMIT)
    try:
        pairs = parse_qsl(raw.decode("ascii"), keep_blank_values=True, max_num_fields=30)
    except ValueError:
        raise OAuthError("invalid_request", "The body does not read as a form.") from None
    if len({key for key, _ in pairs}) != len(pairs):
        raise OAuthError("invalid_request", "A parameter is given twice.")
    return dict(pairs)


@router.post("/mcp/token")
async def token(request: Request) -> Response:
    signs = _serving(request)
    _refuse_flood(request, "token")
    try:
        given = signs.exchange(await _form(request), _endpoint(request))
    except OAuthError as exc:
        return _oauth_error(request, exc)
    return respond(request, given, headers=_NO_STORE)


# --- The browser's page -------------------------------------------------------------------------


@router.get("/mcp/authorize")
async def authorize(request: Request) -> Response:
    """Checks the request and moves the browser to a page of its own, which shows the code."""
    signs = _sign_ins(request)
    check_address(request)
    if _limited(request, "authorize"):
        return _say(request, "busy", 429)
    if signs.open_until() is None:
        return _say(request, "closed", 403)
    pairs = request.query_params.multi_items()
    params = dict(pairs)
    client = signs.client(params.get("client_id"))
    redirect = params.get("redirect_uri", "")
    if client is None or redirect not in client.redirects or len(params) != len(pairs):
        # Never sent to an address the client did not register.
        return _say(request, "wrong", 400)
    try:
        flow_id = signs.start(client, redirect, params, _endpoint(request))
    except OAuthError as exc:
        back = {"error": exc.code, "state": params.get("state"), "iss": public_base(request)}
        return RedirectResponse(mcp_sign_in.with_params(redirect, back), 302, headers=PAGE_HEADERS)
    return RedirectResponse(f"{_endpoint(request)}/authorize/{flow_id}", 302, headers=PAGE_HEADERS)


@router.get("/mcp/authorize/{flow_id}")
async def waiting(flow_id: str, request: Request) -> Response:
    signs = _sign_ins(request)
    check_address(request)
    if _limited(request, "page", PAGE_CALLS_PER_MINUTE):
        return _say(request, "busy", 429)
    flow = signs.flow(flow_id)
    if flow is None or flow.status == "done":
        return _say(request, "over", 410)
    if flow.status == "pending":
        words = _WORDS.get(request_language(request), _WORDS["en"])
        lines = [
            words["asks"].format(client=flow.client.name or words["unnamed"]),
            words["back"].format(host=mcp_sign_in.redirect_host(flow.redirect)),
            words["type"],
            words["wait"],
            words["yours"],
        ]
        return _page(request, lines, code=flow.code)
    target = signs.finish(flow, public_base(request))
    if target is None:
        return _say(request, "over", 410)
    return RedirectResponse(target, 302, headers=PAGE_HEADERS)


# --- The app's routes ----------------------------------------------------------------------------


def _state_json(request: Request, signs: SignIns) -> dict[str, Any]:
    until = signs.open_until()
    return {
        "endpoint": _endpoint(request),
        "open_until": mcp_sign_in.iso(until) if until is not None else None,
    }


@router.get("/mcp/sign-in")
async def sign_in_state(request: Request, _: AppDevice) -> Response:
    return respond(request, _state_json(request, _sign_ins(request)))


@router.post("/mcp/sign-in")
async def open_sign_in(request: Request, me: AppDevice) -> Response:
    """Lets a tool ask, for a while. A trusted device's, as making a token is."""
    signs = _sign_ins(request)
    _trusted(request, me)
    signs.open()
    log.info("MCP sign-in opened by %s", me.id)
    return respond(request, _state_json(request, signs))


@router.delete("/mcp/sign-in")
async def close_sign_in(request: Request, _: AppDevice) -> Response:
    _sign_ins(request).close()
    return no_content()


async def _flow(request: Request, signs: SignIns) -> tuple[mcp_sign_in.Flow, dict[str, Any]]:
    body = await read_json(request)
    flow = signs.by_code(body.get("code"))
    if flow is None:
        raise invalid("code", "No connection waits with this code.")
    return flow, body


@router.post("/mcp/sign-in/code")
async def read_code(request: Request, me: AppDevice) -> Response:
    """Who shows this code, before the user answers."""
    signs = _sign_ins(request)
    _trusted(request, me)
    _refuse_flood(request, "code")
    flow, _ = await _flow(request, signs)
    return respond(
        request,
        {
            "client": flow.client.name,
            "redirect_host": mcp_sign_in.redirect_host(flow.redirect),
            "local": urlsplit(flow.redirect).scheme == "http",
            "expires_at": mcp_sign_in.iso(flow.ends),
        },
    )


@router.post("/mcp/sign-in/answer")
async def answer_code(request: Request, me: AppDevice) -> Response:
    """``allow`` with a name, rights and an end, as a token is made; or ``deny``."""
    signs = _sign_ins(request)
    _trusted(request, me)
    _refuse_flood(request, "code")
    flow, body = await _flow(request, signs)
    if choice_field(body, "decision", ("allow", "deny")) == "deny":
        done = signs.answer(flow, False, me.id)
    else:
        if isinstance(body.get("name"), str):
            body["name"] = mcp_server.plain_text(body["name"])
        name = text_field(body, "name", mcp_server.NAME_LIMIT, required=True) or ""
        scopes, days = _scopes(body), _token_days(body)
        if len(signs.store.tokens()) >= mcp_server.MAX_TOKENS:
            raise HubError(409, "too_many", f"At most {mcp_server.MAX_TOKENS} connected tools.")
        done = signs.answer(flow, True, me.id, name, scopes, days)
    if not done:
        raise HubError(409, "answered", "This connection was already answered.")
    log.info("MCP sign-in %s by %s", json.dumps(flow.status), me.id)
    return respond(request, {"state": flow.status})
