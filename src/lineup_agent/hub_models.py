"""The Models screen of the Lineup app (docs/hub-api.md §36, over llm_models.py): the models
the assistant may answer with, added with an API key, a plan's sign-in or a local server's
address, tested, removed (.env's turned off and on again), and the one that answers picked,
applied from the next turn.

An API key or a token comes in once and stays on the server; no answer holds one. An app
that finds no ``models`` in ``GET /about`` shows no Models screen and no switch by the
chat's composer; an older app never calls these routes.
"""

from __future__ import annotations

import logging
import re
from typing import Any

from fastapi import APIRouter, Request, Response

from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    idempotent,
    invalid,
    no_content,
    not_found,
    read_json,
    request_language,
    respond,
)
from lineup_agent.hub_messages import localize
from lineup_agent.llm_models import SERVER, ModelError, ModelSpec, ModelsRuntime

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

_MODEL_ID = re.compile(r"\A(server|mdl_[0-9a-f]{8})\Z")
SECRET_FIELDS = ("api_key", "token")


def _models(request: Request) -> ModelsRuntime:
    found: ModelsRuntime | None = getattr(request.app.state, "models", None)
    settings = getattr(request.app.state, "settings", None)
    if found is None or (settings is not None and not settings.models_in_app):
        raise not_found("The Models screen is off on this server (MODELS_IN_APP).")
    return found


def _error(exc: ModelError) -> HubError:
    return HubError(exc.status, exc.code, exc.detail, field=exc.field)


async def _tested(request: Request, models: ModelsRuntime, spec: ModelSpec) -> dict[str, Any]:
    """What the test found, its reason in the app's language."""
    found = await models.test(spec)
    if detail := found.get("detail"):
        found["detail"] = localize(detail, request_language(request, fallback="en"))
    return found


def _model_id(model_id: str) -> str:
    if not _MODEL_ID.fullmatch(model_id):
        raise not_found("No such model.")
    return model_id


@router.get("/models")
async def list_models(request: Request, _me: AppDevice) -> Response:
    return respond(request, _models(request).list_json())


@router.post("/models")
async def add_model(request: Request, me: AppDevice) -> Response:
    models = _models(request)
    body = await read_json(request)

    async def create() -> tuple[int, object]:
        try:
            spec = await models.add(body)
        except ModelError as exc:
            raise _error(exc) from None
        log.info("Model %s added by %s", spec.id, me.id)
        return 201, {"model": models.model_json(spec)}

    # The key and the token are no part of what the idempotency record keeps a hash of.
    kept = {k: v for k, v in body.items() if k not in SECRET_FIELDS}
    return await idempotent(request, me.id, create, kept)


@router.post("/models/test")
async def test_new_model(request: Request, _me: AppDevice) -> Response:
    models = _models(request)
    body = await read_json(request)
    try:
        spec = await models.parse(body)
    except ModelError as exc:
        raise _error(exc) from None
    return respond(request, {"test": await _tested(request, models, spec)})


@router.put("/models/active")
async def pick_model(request: Request, me: AppDevice) -> Response:
    models = _models(request)
    body = await read_json(request)
    model_id = body.get("id")
    if not isinstance(model_id, str) or not _MODEL_ID.fullmatch(model_id):
        raise not_found("No such model.")
    try:
        await models.pick(model_id)
    except ModelError as exc:
        raise _error(exc) from None
    log.info("Model %s picked by %s", model_id, me.id)
    return respond(request, models.list_json())


@router.put("/models/roles")
async def set_roles(request: Request, me: AppDevice) -> Response:
    """Who does what: ``{"background": "<id>"}`` gives the server's own model calls a model
    of the list, ``{"background": null}`` makes them follow the chat's again."""
    models = _models(request)
    body = await read_json(request)
    if "background" not in body:
        raise invalid("background", "background is a model's id, or null to follow the chat.")
    model_id = body["background"]
    if model_id is not None and (
        not isinstance(model_id, str) or not _MODEL_ID.fullmatch(model_id)
    ):
        raise not_found("No such model.")
    try:
        await models.set_background(model_id)
    except ModelError as exc:
        raise _error(exc) from None
    log.info("Background work given to %s by %s", model_id or "the chat's model", me.id)
    return respond(request, models.list_json())


@router.post("/models/{model_id}/test")
async def test_model(model_id: str, request: Request, _me: AppDevice) -> Response:
    models = _models(request)
    spec = models.find(_model_id(model_id))
    if spec is None:
        raise not_found("No such model.")
    return respond(request, {"test": await _tested(request, models, spec)})


@router.post("/models/{model_id}/sign-in")
async def sign_in(model_id: str, request: Request, _me: AppDevice) -> Response:
    models = _models(request)
    try:
        found = await models.sign_in(_model_id(model_id))
    except ModelError as exc:
        raise _error(exc) from None
    return respond(request, {"sign_in": found})


@router.put("/models/server")
async def turn_server_model(request: Request, me: AppDevice) -> Response:
    """.env's model turned off (``{"on": false}``) or on again: its settings live on the
    server, so the app never removes it. Off, it is not offered; never while it answers."""
    models = _models(request)
    body = await read_json(request)
    on = body.get("on")
    if not isinstance(on, bool):
        raise invalid("on", "on must be true or false.")
    try:
        await models.turn_server(on)
    except ModelError as exc:
        raise _error(exc) from None
    log.info(".env's model turned %s by %s", "on" if on else "off", me.id)
    return respond(request, models.list_json())


@router.delete("/models/{model_id}")
async def remove_model(model_id: str, request: Request, me: AppDevice) -> Response:
    """A model added in the app removed; ``server`` is turned off instead."""
    models = _models(request)
    if _MODEL_ID.fullmatch(model_id):
        try:
            await models.remove(model_id)
        except ModelError as exc:
            raise _error(exc) from None
        log.info("Model %s %s by %s", model_id, "off" if model_id == SERVER else "removed", me.id)
    return no_content()
