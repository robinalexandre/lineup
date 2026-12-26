"""Where OpenCode reaches its model (coder/opencode.py): a small proxy on the loopback, open
for one turn, that adds the provider's key to each request and sends it to that provider and
nowhere else.

OpenCode, the commands its model runs and the code of the repository it works on share one
user in this container: whatever OpenCode is given, they can read. So it is given this
address and a key made up for the turn, good here only. A command may spend the plan's
credit through it while the turn runs, as it could by asking the model; it can't take the
key away."""

from __future__ import annotations

import asyncio
import contextlib
import re
import secrets
import socket
from collections.abc import AsyncIterator, Iterator
from dataclasses import dataclass

import httpx
import uvicorn
from fastapi import FastAPI, Request, Response
from starlette.background import BackgroundTask
from starlette.responses import StreamingResponse

# What a model is asked through (the Chat Completions, Messages and Responses APIs), and the
# list of models: a key may open much more (files, batches, an organisation's settings).
ASKED = frozenset({"/chat/completions", "/messages", "/responses"})
MODELS = re.compile(r"/models(/(?!\.{1,2}(?:/|$))[\w.:@-]+){0,3}")
MAX_BODY = 32 * 1024 * 1024
TIMEOUT = httpx.Timeout(600.0, connect=30.0)
# The headers providers take a key in: OpenCode's made-up one is dropped, whichever it uses.
KEY_HEADERS = frozenset({"authorization", "x-api-key", "x-goog-api-key", "api-key"})
NOT_SENT = KEY_HEADERS | {
    "host",
    "content-length",
    "connection",
    "keep-alive",
    "proxy-authorization",
    "proxy-connection",
    "transfer-encoding",
    "te",
    "trailer",
    "upgrade",
    "cookie",
    "forwarded",
}
NOT_RETURNED = frozenset(
    {"connection", "keep-alive", "transfer-encoding", "set-cookie", "location", "upgrade"}
)


@dataclass(frozen=True)
class Upstream:
    base_url: str
    key: str
    header: str = "authorization"

    @property
    def auth(self) -> dict[str, str]:
        if not self.key:
            return {}
        bearer = self.header == "authorization"
        return {self.header: f"Bearer {self.key}" if bearer else self.key}


def build(upstream: Upstream, given: str, http: httpx.AsyncClient) -> FastAPI:
    """given: the key OpenCode was handed for this turn."""
    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)

    @app.api_route("/{path:path}", methods=["GET", "POST"])
    async def forward(path: str, request: Request) -> Response:
        shown = [request.headers.get(name, "") for name in KEY_HEADERS]
        if not any(secrets.compare_digest(s.removeprefix("Bearer "), given) for s in shown if s):
            return Response(status_code=401)
        raw = request.scope["raw_path"].decode("ascii")
        asks = request.method == "POST" and raw in ASKED
        if not asks and not (request.method == "GET" and MODELS.fullmatch(raw)):
            return Response(status_code=403)
        body = bytearray()
        async for part in request.stream():
            body += part
            if len(body) > MAX_BODY:
                return Response(status_code=413)
        query = f"?{request.url.query}" if request.url.query else ""
        sent = http.build_request(
            request.method,
            f"{upstream.base_url.rstrip('/')}{raw}{query}",
            headers={
                **{k: v for k, v in request.headers.items() if k not in NOT_SENT},
                **upstream.auth,
            },
            content=bytes(body),
        )
        try:
            answer = await http.send(sent, stream=True)
        except httpx.HTTPError as exc:
            reason = f"The model's provider can't be reached: {type(exc).__name__}"
            return Response(reason, status_code=502)
        headers = {k: v for k, v in answer.headers.items() if k not in NOT_RETURNED}
        return StreamingResponse(
            answer.aiter_raw(),
            status_code=answer.status_code,
            headers=headers,
            background=BackgroundTask(answer.aclose),
        )

    return app


class _Server(uvicorn.Server):
    @contextlib.contextmanager
    def capture_signals(self) -> Iterator[None]:
        # The coder's own server handles the signals.
        yield


@contextlib.asynccontextmanager
async def opened(upstream: Upstream) -> AsyncIterator[tuple[str, str]]:
    """The address and the key to give OpenCode, for as long as the block runs."""
    given = secrets.token_urlsafe(32)
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        # No redirect followed: one would carry the key to another address.
        async with httpx.AsyncClient(timeout=TIMEOUT, follow_redirects=False) as http:
            config = uvicorn.Config(
                build(upstream, given, http),
                log_level="warning",
                access_log=False,
                lifespan="off",
                timeout_graceful_shutdown=2,
            )
            server = _Server(config)
            serving = asyncio.create_task(server.serve(sockets=[listener]))
            try:
                while not server.started and not serving.done():  # noqa: ASYNC110
                    await asyncio.sleep(0.01)
                yield f"http://127.0.0.1:{port}", given
            finally:
                server.should_exit = True
                with contextlib.suppress(TimeoutError):
                    await asyncio.wait_for(serving, 10)
