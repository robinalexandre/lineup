"""The Hub's animal translation, beta (docs/hub-api.md §40): the recordings of one animal
tagged with their context (``AnimalSoundStore``), where the training stands, and the
guess for a new recording once enough is learned.

Decoding and describing a recording is CPU work of a few hundred milliseconds: it runs off
the event loop, one at a time.
"""

from __future__ import annotations

import asyncio
from typing import Any

from fastapi import APIRouter, Request, Response

from lineup_agent.animal_translation import (
    AnimalError,
    AnimalSoundStore,
    AudioError,
    NotTrained,
    clean_animal,
    clean_context,
    clean_name,
    read_audio,
)
from lineup_agent.hub import (
    HEADERS,
    ROUTE,
    AppDevice,
    HubError,
    idempotent,
    invalid,
    no_content,
    not_found,
    read_json,
    respond,
)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

# A recording as a base64 data URL, inflated: a little over the store's own limit.
BODY_LIMIT = 17 * 1024 * 1024
_describing = asyncio.Lock()


def _store(request: Request) -> AnimalSoundStore:
    store: AnimalSoundStore | None = getattr(request.app.state, "animal_translation", None)
    if store is None:
        raise not_found("Animal translation is off on this server (ANIMAL_TRANSLATION_ENABLED).")
    return store


def _invalid(exc: AnimalError) -> HubError:
    return invalid(exc.field, str(exc))


async def _off_loop(work: Any) -> Any:
    async with _describing:
        return await asyncio.to_thread(work)


@router.get("/animal-translation")
async def animal_translation(request: Request, me: AppDevice) -> Response:
    return respond(request, _store(request).state())


@router.put("/animal-translation")
async def name_animal(request: Request, me: AppDevice) -> Response:
    store = _store(request)
    body = await read_json(request)
    try:
        store.set_animal(clean_animal(body.get("animal")))
    except AnimalError as exc:
        raise _invalid(exc) from exc
    return respond(request, store.state())


@router.post("/animal-translation/recordings")
async def add_recording(request: Request, me: AppDevice) -> Response:
    store = _store(request)
    body = await read_json(request, BODY_LIMIT)

    async def create() -> tuple[int, Any]:
        try:
            context = clean_context(body.get("context"))
            audio, kind = read_audio(body)
            name = clean_name(body.get("name"))
            recording = await _off_loop(lambda: store.add(context, audio, kind, name))
        except AnimalError as exc:
            raise _invalid(exc) from exc
        state = store.state()
        return 201, {"recording": store.public(recording), "training": state["training"]}

    # The body is hashed for the idempotency check without the audio: the key is enough.
    return await idempotent(request, me.id, create, {k: v for k, v in body.items() if k != "audio"})


@router.put("/animal-translation/recordings/{recording_id}")
async def relabel_recording(recording_id: str, request: Request, me: AppDevice) -> Response:
    store = _store(request)
    body = await read_json(request)
    try:
        recording = store.relabel(recording_id, clean_context(body.get("context")))
    except AnimalError as exc:
        raise _invalid(exc) from exc
    if recording is None:
        raise not_found("No such recording.")
    training = store.state()["training"]
    return respond(request, {"recording": store.public(recording), "training": training})


@router.delete("/animal-translation/recordings/{recording_id}")
async def delete_recording(recording_id: str, request: Request, me: AppDevice) -> Response:
    if not _store(request).delete(recording_id):
        raise not_found("No such recording.")
    return no_content()


@router.get("/animal-translation/recordings/{recording_id}/audio")
async def recording_audio(recording_id: str, request: Request, me: AppDevice) -> Response:
    found = _store(request).audio(recording_id)
    if found is None:
        raise not_found("No such recording.")
    path, media_type = found
    headers = {**HEADERS, "Cache-Control": "private, max-age=3600"}
    return Response(path.read_bytes(), media_type=media_type, headers=headers)


@router.post("/animal-translation/interpret")
async def interpret(request: Request, me: AppDevice) -> Response:
    """The likeliest context for a recording not kept, as a guess with its confidence."""
    store = _store(request)
    body = await read_json(request, BODY_LIMIT)
    try:
        audio, _kind = read_audio(body)
        result = await _off_loop(lambda: store.interpret(audio))
    except NotTrained as exc:
        raise HubError(
            409,
            "not_trained",
            "Not trained yet: add recordings of at least two contexts, three each, first.",
            extra={"training": store.state()["training"]},
        ) from exc
    except AudioError as exc:
        raise _invalid(exc) from exc
    return respond(request, result)
