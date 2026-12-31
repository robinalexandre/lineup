"""The assistant's own name, character and face, set from the Lineup app (docs/hub-api.md §44).

The name and the persona are settings like the others set in the app (feature_settings.py):
kept in ``HUB_DIR/server-settings.json``, they win over ``.env``'s ``ASSISTANT_NAME`` and
``PERSONA_FILE`` from then on, and a server where nobody changed them keeps what it had. The
first rename pins ``ASSISTANT_FOLDER`` to the folder the memory, the tasks and the notes
already live in, so a new name never moves them.

Neither widens what the assistant may do. The name is one short line of letters; the persona
reaches the prompt where ``PERSONA_FILE``'s does, under the sentence that keeps the rules
first (prompts.py), and the rules themselves are flags the code enforces (tools/base.py).

The face is a picture the user imports, or one made from a description by the image provider
the server already has (tools/generation.py), then changed by small requests that each start
from a version and add a new one. Every picture is a version; only the one the user chooses
is the face. A generation is billed by its provider: it leaves on the app's own request,
never by itself, a few per device at most.

A version may carry expressions (``EXPRESSIONS``): the same portrait smiling, surprised,
focused, winking..., each made from the version by the image provider, one per request of the
app's. The chosen face's are named in ``GET /about``; the apps draw the one the assistant
gives with a reply (``<face>`` in chat.py, taken out of its words by hub_chat.py) or the one
its activity calls for. A face without them stays the one picture it was.

The assistant may add expressions of its own (``grow_face``), only once the user switched
that on (off by default: each one is billed): when none it has fits a reply, it names a new
one, says what it looks like and how it moves (``MOTIONS``), and the picture is made from the
chosen face in the background, a few a day at most, never in a request that read what others
wrote. What it asked for is kept (``custom``), so a name is drawn once per face and used
again; switching it off keeps what was made. On another face the names stay and their
pictures are made again on the user's press, or when the assistant next asks for one.

Kept in ``HUB_DIR``: ``assistant-face.json`` (the versions, their expressions, the
expressions the assistant added, that switch and the version chosen) and
``assistant-faces/`` (each picture as a JPEG named by its hash, re-encoded from its pixels:
no metadata of the file sent survives).
"""

from __future__ import annotations

import asyncio
import base64
import binascii
import hashlib
import json
import logging
import os
import re
import secrets
import tempfile
import threading
from collections.abc import Callable
from datetime import UTC, datetime
from io import BytesIO
from pathlib import Path
from typing import Any

import httpx
from fastapi import APIRouter, FastAPI, Request, Response

from lineup_agent import feature_settings
from lineup_agent.config import Settings
from lineup_agent.conversations import Attachment
from lineup_agent.feature_settings import SettingError
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    RateLimiter,
    invalid,
    not_found,
    read_json,
    respond,
    text_field,
    visible,
)
from lineup_agent.hub_features import FeatureSwitches, switches
from lineup_agent.hub_guides import image_response
from lineup_agent.plugins import read_persona
from lineup_agent.prompts import FACE_MOTIONS
from lineup_agent.tools.generation import GenerationError, Provider
from lineup_agent.tools.memory import folder_name

log = logging.getLogger(__name__)

router = APIRouter(prefix=ROUTE, include_in_schema=False)

STATE_FILE = "assistant-face.json"
FACES_DIR = "assistant-faces"
NAME_LIMIT = 40
NAME_WORDS = 3
# Enough for a character and a tone; the home's details belong in the memory or PERSONA_FILE.
PERSONA_LIMIT = 8_000
DESCRIPTION_LIMIT = 500
# A name is a few words of letters and digits and the marks names carry: no line break, no
# sentence, as it is written into the first line of the prompt.
_NAME = re.compile(r"^[^\W_](?:[^\W_]|[ '’.-](?=[^\W_]))*\.?$")
FACE_SIDE = 768
MAX_UPLOAD_BYTES = 12 * 1024 * 1024
# The body is the picture as a data URL: a third more than its bytes.
MAX_BODY_BYTES = MAX_UPLOAD_BYTES * 4 // 3 + 4096
MAX_PIXELS = 50_000_000
FORMATS = ("JPEG", "PNG", "WEBP")
# The oldest versions leave first, the chosen one never.
MAX_VERSIONS = 12
SOURCES = ("upload", "generated", "refined")
_DATA_URL = re.compile(r"^data:image/(?:jpeg|png|webp);base64,", re.IGNORECASE)
_IMAGE = re.compile(r"^[0-9a-f]{64}\.jpg$")
_ID = re.compile(r"^[0-9a-f]{16}$")
# What a face shows beside the picture itself, which is its neutral look: one portrait each.
NEUTRAL = "neutral"
EXPRESSIONS = ("smile", "amused", "surprised", "caring", "focused", "wink")
# How an expression moves as it shows, played by the apps; one they do not know stays still.
STILL = "still"
MOTIONS = FACE_MOTIONS
_MOTIONS = {"wink": "wink"}
# The expressions the assistant added itself: one word, and a few plain words on the look,
# which go to the image provider and into the prompt.
MAX_CUSTOM = 12
LOOK_LIMIT = 120
_CUSTOM_NAME = re.compile(r"^[^\W\d_]{3,24}$")
_LOOK = re.compile(r"^[^\W\d_](?:[^\W\d_]|[ ,'’-])*$")
_LOOKS = {
    "smile": "a warm, friendly smile",
    "amused": "amused, laughing lightly, the eyes bright",
    "surprised": "surprised, the eyebrows raised, the eyes wide, the mouth slightly open",
    "caring": "attentive and caring, listening closely, with a slightly concerned look",
    "focused": "focused and thoughtful, concentrating, the eyes slightly narrowed",
    "wink": "winking with one eye closed, a playful, knowing half-smile",
}

WRITES = RateLimiter(30, 60.0)
UPLOADS = RateLimiter(10, 60.0)
# Each one is billed: a handful in ten minutes is a person refining, more is a loop.
GENERATIONS = RateLimiter(8, 600.0)
# Two whole sets in ten minutes: every expression is a picture billed.
EXPRESSION_RUNS = RateLimiter(2 * len(EXPRESSIONS), 600.0)
# Those the assistant adds by itself: a few a day, one at a time.
AUTO_RUNS = RateLimiter(3, 86_400.0)
_growing = asyncio.Lock()
_decodes = asyncio.Semaphore(2)

_NO_PROVIDER = {
    "en": (
        "No image provider is set up on this server: add a Google AI Studio or an OpenAI key "
        "under Features, Pictures. Importing a picture works without one."
    ),
    "fr": (
        "Aucun fournisseur d'images n'est configuré sur ce serveur : ajoute une clé Google AI "
        "Studio ou OpenAI dans Fonctionnalités, Images. L'import d'une image fonctionne sans."
    ),
    "es": (
        "No hay ningún proveedor de imágenes configurado en este servidor: añade una clave de "
        "Google AI Studio o de OpenAI en Funciones, Imágenes. Importar una imagen funciona sin "
        "ella."
    ),
    "zh": (
        "此服务器未配置图像服务商：请在“功能 → 图片”中添加 Google AI Studio 或 OpenAI 密钥。"
        "无需密钥也可以导入图片。"
    ),
}
_NEW = (
    "A portrait to be used as the profile picture of a personal assistant called {name}: "
    "{description}. Square, the subject centred and filling the frame, no text, no logo, no "
    "watermark."
)
_CHANGE = (
    "Change this profile picture as asked and keep everything else as it is: {description}. "
    "Square, the subject centred, no text, no logo, no watermark."
)
_EXPRESSION = (
    "Make this exact profile picture again with one change, the facial expression: {look}. "
    "The same character, face, hair, clothes, style, colours, light, background and framing. "
    "Square, the subject centred, no text, no logo, no watermark."
)


class FaceError(Exception):
    """A picture that cannot be a face: its reason, for the app."""


def face_jpeg(data: bytes) -> bytes:
    """The picture as a square JPEG of ``FACE_SIDE``, cut around its centre, turned upright;
    written again from its pixels, so nothing of the file's metadata (EXIF, position, the
    camera, a text chunk, a colour profile) is kept."""
    from PIL import Image, ImageOps

    try:
        with Image.open(BytesIO(data), formats=FORMATS) as picture:
            width, height = picture.size
            if width * height > MAX_PIXELS:
                raise Image.DecompressionBombError(f"{picture.size} is too many pixels.")
            picture = ImageOps.exif_transpose(picture).convert("RGBA")
    # A damaged file can fail anywhere in Pillow's decoders, with any error.
    except Exception as exc:
        raise FaceError("The picture could not be read: send a JPEG, a PNG or a WebP.") from exc
    flat = Image.new("RGB", picture.size, "white")
    flat.paste(picture, mask=picture.getchannel("A"))
    square = ImageOps.fit(flat, (FACE_SIDE, FACE_SIDE), Image.Resampling.LANCZOS)
    out = BytesIO()
    square.save(out, "JPEG", quality=90, optimize=True)
    return out.getvalue()


def _picture(body: dict[str, Any]) -> bytes:
    url = body.get("image")
    if not isinstance(url, str) or not _DATA_URL.match(url):
        raise invalid("image", "image must be a JPEG, PNG or WebP data URL.")
    try:
        data = base64.b64decode(url.split(",", 1)[1], validate=True)
    except (binascii.Error, ValueError):
        raise invalid("image", "image is not valid base64.") from None
    if not data or len(data) > MAX_UPLOAD_BYTES:
        raise invalid("image", f"image must be at most {MAX_UPLOAD_BYTES // (1024 * 1024)} MB.")
    return data


class Faces:
    """The versions of the assistant's face in ``folder`` (``HUB_DIR``), and the one chosen."""

    def __init__(self, folder: Path | str, now: Callable[[], datetime] | None = None) -> None:
        self.folder = Path(folder)
        self.now = now or (lambda: datetime.now(UTC))
        self._lock = threading.Lock()

    @property
    def _file(self) -> Path:
        return self.folder / STATE_FILE

    def _read(self) -> dict[str, Any]:
        try:
            data = json.loads(self._file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            data = {}
        versions = data.get("versions") if isinstance(data, dict) else None
        custom = self._custom(data.get("custom") if isinstance(data, dict) else None)
        kept = [
            {**v, "expressions": self._expressions(v.get("expressions"), custom)}
            for v in (versions if isinstance(versions, list) else [])
            if isinstance(v, dict)
            and _ID.match(str(v.get("id")))
            and _IMAGE.match(str(v.get("image")))
            and (self.folder / FACES_DIR / v["image"]).is_file()
        ]
        current = data.get("current") if isinstance(data, dict) else None
        ids = {v["id"] for v in kept}
        return {
            "current": current if current in ids else None,
            "versions": kept,
            "custom": custom,
            "auto": isinstance(data, dict) and data.get("auto") is True,
        }

    @staticmethod
    def _custom(raw: Any) -> dict[str, dict[str, str]]:
        """The expressions the assistant added, as they were checked when kept."""
        return {
            name: {
                "look": about["look"],
                "motion": about.get("motion") if about.get("motion") in MOTIONS else STILL,
                "created_at": str(about.get("created_at") or ""),
            }
            for name, about in (raw.items() if isinstance(raw, dict) else ())
            if isinstance(about, dict)
            and name not in EXPRESSIONS
            and _CUSTOM_NAME.match(str(name))
            and isinstance(about.get("look"), str)
            and _LOOK.match(about["look"])
        }

    def _expressions(self, raw: Any, custom: dict[str, Any]) -> dict[str, str]:
        return {
            name: raw[name]
            for name in (*EXPRESSIONS, *custom)
            if isinstance(raw, dict)
            and _IMAGE.match(str(raw.get(name)))
            and (self.folder / FACES_DIR / raw[name]).is_file()
        }

    def _write(self, state: dict[str, Any]) -> None:
        self.folder.mkdir(parents=True, exist_ok=True)
        handle, temporary = tempfile.mkstemp(dir=self.folder, prefix=".assistant-face-")
        try:
            with os.fdopen(handle, "w", encoding="utf-8") as file:
                json.dump(state, file, ensure_ascii=False, indent=1)
                file.write("\n")
            os.chmod(temporary, 0o600)
            os.replace(temporary, self._file)
        except BaseException:
            Path(temporary).unlink(missing_ok=True)
            raise
        used = {v["image"] for v in state["versions"]}
        used.update(image for v in state["versions"] for image in v["expressions"].values())
        for path in (self.folder / FACES_DIR).glob("*.jpg"):
            if path.name not in used:
                path.unlink(missing_ok=True)

    def state(self) -> dict[str, Any]:
        with self._lock:
            return self._read()

    def version(self, version_id: str) -> dict[str, Any] | None:
        return next((v for v in self.state()["versions"] if v["id"] == version_id), None)

    def image(self, name: str) -> Path | None:
        if not _IMAGE.match(name):
            return None
        path = self.folder / FACES_DIR / name
        return path if path.is_file() else None

    def add(
        self, jpeg: bytes, source: str, *, parent: str | None = None, description: str = ""
    ) -> dict[str, Any]:
        """A new version, never the face by itself: the user chooses it (``choose``)."""
        name = f"{hashlib.sha256(jpeg).hexdigest()}.jpg"
        folder = self.folder / FACES_DIR
        with self._lock:
            state = self._read()
            folder.mkdir(parents=True, exist_ok=True)
            path = folder / name
            if not path.exists():
                path.write_bytes(jpeg)
                os.chmod(path, 0o600)
            version = {
                "id": secrets.token_hex(8),
                "image": name,
                "source": source,
                "from": parent,
                "description": description,
                "created_at": self.now().isoformat(timespec="seconds").replace("+00:00", "Z"),
                "expressions": {},
            }
            versions = [*state["versions"], version]
            while len(versions) > MAX_VERSIONS:
                oldest = next(v for v in versions if v["id"] != state["current"])
                versions.remove(oldest)
            self._write({**state, "versions": versions})
        return version

    def choose(self, version_id: str | None) -> bool:
        """Makes a version the face, or with None takes the face off (the versions stay)."""
        with self._lock:
            state = self._read()
            if version_id is not None and all(v["id"] != version_id for v in state["versions"]):
                return False
            self._write({**state, "current": version_id})
        return True

    def drop(self, version_id: str) -> str:
        """``dropped``, ``missing``, or ``chosen`` for the face itself, which is not dropped."""
        with self._lock:
            state = self._read()
            if all(v["id"] != version_id for v in state["versions"]):
                return "missing"
            if state["current"] == version_id:
                return "chosen"
            versions = [v for v in state["versions"] if v["id"] != version_id]
            self._write({**state, "versions": versions})
        return "dropped"

    def set_expression(self, version_id: str, name: str, jpeg: bytes) -> dict[str, Any] | None:
        """A version's portrait for one expression, in place of the one it had; None when the
        version left meanwhile."""
        image = f"{hashlib.sha256(jpeg).hexdigest()}.jpg"
        folder = self.folder / FACES_DIR
        with self._lock:
            state = self._read()
            version = next((v for v in state["versions"] if v["id"] == version_id), None)
            if version is None:
                return None
            folder.mkdir(parents=True, exist_ok=True)
            path = folder / image
            if not path.exists():
                path.write_bytes(jpeg)
                os.chmod(path, 0o600)
            version["expressions"] = {**version["expressions"], name: image}
            self._write(state)
        return version

    def clear_expressions(self, version_id: str) -> dict[str, Any] | None:
        with self._lock:
            state = self._read()
            version = next((v for v in state["versions"] if v["id"] == version_id), None)
            if version is None:
                return None
            version["expressions"] = {}
            self._write(state)
        return version

    def set_auto(self, enabled: bool) -> None:
        """Whether the assistant may add expressions by itself; those made stay either way."""
        with self._lock:
            self._write({**self._read(), "auto": enabled})

    def add_custom(self, name: str, look: str, motion: str) -> bool:
        """Keeps an expression the assistant asked for; False once ``MAX_CUSTOM`` are kept."""
        with self._lock:
            state = self._read()
            if name not in state["custom"]:
                if len(state["custom"]) >= MAX_CUSTOM:
                    return False
                made = self.now().isoformat(timespec="seconds").replace("+00:00", "Z")
                state["custom"][name] = {"look": look, "motion": motion, "created_at": made}
                self._write(state)
        return True

    def forget_custom(self, name: str) -> bool:
        """Drops an expression the assistant added, and its picture on every version."""
        with self._lock:
            state = self._read()
            if state["custom"].pop(name, None) is None:
                return False
            for version in state["versions"]:
                version["expressions"].pop(name, None)
            self._write(state)
        return True

    def _current(self) -> dict[str, Any] | None:
        state = self.state()
        return next((v for v in state["versions"] if v["id"] == state["current"]), None)

    def current_image(self) -> str | None:
        version = self._current()
        return version["image"] if version else None

    def current_expressions(self) -> dict[str, str]:
        version = self._current()
        return dict(version["expressions"]) if version else {}


def motions_of(state: dict[str, Any], names: Any) -> dict[str, str]:
    """How each of ``names`` moves, for those that do."""
    moves = {**_MOTIONS, **{name: about["motion"] for name, about in state["custom"].items()}}
    return {name: moves[name] for name in names if moves.get(name, STILL) != STILL}


def faces(app: FastAPI) -> Faces | None:
    return getattr(app.state, "assistant_faces", None)


def open_faces(app: FastAPI, hub_dir: str | None) -> None:
    app.state.assistant_faces = Faces(hub_dir) if hub_dir else None


def face_of(app: FastAPI) -> str | None:
    """The chosen face's picture, as ``GET /about`` names it to a paired app."""
    store = faces(app)
    return store.current_image() if store is not None else None


def expressions_of(app: FastAPI) -> dict[str, str]:
    """The chosen face's expressions, each one's picture, as ``GET /about`` names them."""
    store = faces(app)
    return store.current_expressions() if store is not None else {}


def motions_in_about(app: FastAPI) -> dict[str, str]:
    """How the chosen face's expressions move, for those that do, as ``GET /about`` says it."""
    store = faces(app)
    if store is None:
        return {}
    return motions_of(store.state(), store.current_expressions())


def looks_for_prompt(app: FastAPI) -> dict[str, str]:
    """The expressions the chosen face has now, each with what it looks like when the
    assistant added it itself (a base one's name says it)."""
    store = faces(app)
    if store is None:
        return {}
    custom = store.state()["custom"]
    return {name: custom.get(name, {}).get("look", "") for name in store.current_expressions()}


def grows(app: FastAPI) -> bool:
    """Whether the assistant may ask for a new expression now: the user switched it on, a
    face is chosen and an image provider can draw."""
    store = faces(app)
    if store is None:
        return False
    state = store.state()
    return state["auto"] and state["current"] is not None and bool(_providers(app))


def is_expression(app: FastAPI, name: str) -> bool:
    """Whether ``name`` is an expression a reply may carry: the plain face, a base one or
    one the assistant added."""
    store = faces(app)
    custom = store.state()["custom"] if store is not None else {}
    return name == NEUTRAL or name in EXPRESSIONS or name in custom


def name_expressions(app: FastAPI) -> None:
    """Has the prompt of the app's chat name the expressions the face has now, and whether
    it may add one, read at each turn: with neither the model is told nothing of a face
    (prompts.py)."""
    prompt = getattr(getattr(app.state, "agent", None), "_prompt", None)
    if prompt is not None:
        prompt.face_expressions = lambda: looks_for_prompt(app)
        prompt.face_grows = lambda: grows(app)


async def grow_face(app: FastAPI, asked: dict[str, str]) -> str:
    """Adds the expression the assistant asked for (chat.new_expression) to the chosen face,
    in the background of its reply, and says how it went. Only once the user switched it on;
    a name already drawn for this face costs nothing, one kept from another face is drawn
    again as it was described then. Billed by the provider: ``AUTO_RUNS`` a day, one at a
    time, ``MAX_CUSTOM`` names in all."""
    store = faces(app)
    if store is None or not grows(app):
        return "off"
    state = store.state()
    name = asked.get("name", "").strip().lower()
    look = " ".join(asked.get("look", "").split())
    motion = asked.get("motion", "").strip().lower()
    if name == NEUTRAL or name in EXPRESSIONS:
        # The base ones are made on the user's own press.
        return "refused"
    if known := state["custom"].get(name):
        look, motion = known["look"], known["motion"]
    elif not _CUSTOM_NAME.match(name) or not _LOOK.match(look) or len(look) > LOOK_LIMIT:
        return "refused"
    elif len(state["custom"]) >= MAX_CUSTOM:
        return "full"
    version = next((v for v in state["versions"] if v["id"] == state["current"]), None)
    if version is None:
        return "off"
    if name in version["expressions"]:
        return "known"
    if _growing.locked():
        return "busy"
    async with _growing:
        if AUTO_RUNS.wait("auto"):
            return "limited"
        provider = _providers(app)[0]
        data = (store.folder / FACES_DIR / version["image"]).read_bytes()
        reference = Attachment("face.jpg", "image/jpeg", data, origin="agent")
        try:
            made, _ = await provider.image(_EXPRESSION.format(look=look), "1:1", [reference])
            jpeg = await asyncio.to_thread(face_jpeg, made)
        except (GenerationError, httpx.HTTPError, FaceError) as exc:
            log.warning("The assistant's new %s face could not be made: %s", name, exc)
            return "failed"
        motion = motion if motion in MOTIONS else STILL
        if not store.add_custom(name, look, motion):
            return "full"
        if store.set_expression(version["id"], name, jpeg) is None:
            return "failed"
    log.info("The assistant added the %s face, made by %s", name, provider.name)
    if store.state()["current"] == version["id"]:
        _tell_devices(app)
    return "made"


# --- The name and the persona ---------------------------------------------------------------


def checked_name(raw: Any) -> str:
    if not isinstance(raw, str):
        raise SettingError("name", "invalid")
    name = raw.strip()
    if not name:
        raise SettingError("name", "required")
    words = name.split(" ")
    if len(name) > NAME_LIMIT or len(words) > NAME_WORDS or not _NAME.match(name):
        raise SettingError("name", "invalid")
    return name


def checked_persona(raw: Any) -> str:
    if not isinstance(raw, str):
        raise SettingError("persona", "invalid")
    text = "\n".join(visible(line).rstrip() for line in raw.replace("\r\n", "\n").split("\n"))
    text = text.strip()
    if len(text) > PERSONA_LIMIT:
        raise SettingError("persona", "invalid")
    return text


def changes_of(
    body: dict[str, Any], base: Settings, set_in_app: set[str]
) -> tuple[dict[str, Any], list[str]]:
    """What ``PUT /assistant/identity`` keeps, as settings, and those it gives back to
    ``.env`` (``null``). The first name set here pins the folder the old name gave."""
    changes: dict[str, Any] = {}
    forgotten: list[str] = []
    if body.get("name") is not None:
        changes["assistant_name"] = checked_name(body["name"])
        if "ASSISTANT_FOLDER" not in set_in_app and not base.assistant_folder:
            changes["assistant_folder"] = folder_name(base.assistant_name)
    elif "name" in body:
        forgotten.append("assistant_name")
    if body.get("persona") is not None:
        changes["assistant_persona"] = checked_persona(body["persona"])
    elif "persona" in body:
        forgotten.append("assistant_persona")
    return changes, forgotten


def apply_live(app: FastAPI, env: Settings) -> None:
    """What follows a change at once: the prompt of every next turn, ``GET /about``, the
    app's chat and what reads the settings as it runs. The reports the server writes by
    itself (dreams, coding jobs, reviews) were built with the name at startup."""
    update = {
        "assistant_name": env.assistant_name,
        "assistant_persona": env.assistant_persona,
        "assistant_folder": env.assistant_folder,
    }
    if (settings := getattr(app.state, "settings", None)) is not None:
        app.state.settings = settings.model_copy(update=update)
    prompt = getattr(getattr(app.state, "agent", None), "_prompt", None)
    if prompt is not None:
        prompt.assistant_name = env.assistant_name
        prompt.persona = read_persona(env)
    if (chat := getattr(app.state, "hub_chat", None)) is not None:
        chat.assistant_name = env.assistant_name


def _held(request: Request) -> FeatureSwitches:
    held = switches(request.app)
    if held is None:
        raise not_found("The hub is off on this server (HUB_ENABLED).")
    return held


def _faces(request: Request) -> Faces:
    store = faces(request.app)
    if store is None:
        raise not_found("The hub is off on this server (HUB_ENABLED).")
    return store


def _limited(limiter: RateLimiter, key: str) -> None:
    if wait := limiter.wait(key):
        raise HubError(
            429,
            "rate_limited",
            "Too many attempts: wait a little.",
            headers={"Retry-After": str(wait)},
        )


def _providers(app: FastAPI) -> list[Provider]:
    build = getattr(app.state, "picture_providers", None)
    return [p for p in (build() if build else []) if p.image_model]


def identity(request: Request) -> dict[str, Any]:
    held = _held(request)
    env, set_in_app = held.env, held.settings.keys()
    started = getattr(request.app.state, "assistant_started_as", env.assistant_name)
    state = _faces(request).state()
    persona = read_persona(env)
    providers = _providers(request.app)
    return {
        "name": env.assistant_name,
        "name_set_here": "ASSISTANT_NAME" in set_in_app,
        "name_limit": NAME_LIMIT,
        "persona": persona,
        # "app": written here; "file": PERSONA_FILE's, shown until the user changes it.
        "persona_source": "app" if env.assistant_persona is not None else "file",
        "persona_limit": PERSONA_LIMIT,
        "face": state["current"],
        "versions": state["versions"],
        "generation": {
            "available": bool(providers),
            **({"provider": providers[0].name} if providers else {}),
            "description_limit": DESCRIPTION_LIMIT,
        },
        # Each one is a picture to make from a version, on the user's own request.
        "expressions": {
            "names": [*EXPRESSIONS, *state["custom"]],
            "available": bool(providers),
            "motions": motions_of(state, (*EXPRESSIONS, *state["custom"])),
            # Those the assistant added itself, and whether it may add more.
            "custom": [{"name": name, **about} for name, about in state["custom"].items()],
            "auto": {"enabled": state["auto"], "limit": MAX_CUSTOM},
        },
        "restart_needed": env.assistant_name != started,
    }


def _answer(request: Request, status: int = 200, **more: Any) -> Response:
    return respond(request, {"identity": identity(request), **more}, status)


@router.get("/assistant/identity")
async def read_identity(request: Request, me: AppDevice) -> Response:
    return _answer(request)


@router.put("/assistant/identity")
async def change_identity(request: Request, me: AppDevice) -> Response:
    """Sets the name, the persona or both; ``null`` gives one back to ``.env``. Checked
    whole before anything is kept."""
    held = _held(request)
    _limited(WRITES, me.id)
    body = await read_json(request)
    try:
        changes, forgotten = changes_of(body, held.base, held.settings.keys())
    except SettingError as exc:
        words = {lang: exc.text(lang) for lang in ("en", "fr", "es", "zh")}
        raise HubError(422, "invalid", words["en"], field=exc.key, words=words) from None
    if changes or forgotten:
        overrides = {**held.settings.overrides(), **changes}
        for attr in forgotten:
            overrides.pop(attr, None)
        env, refused = feature_settings.validated(held.base, overrides)
        if refused is not None:
            raise invalid("name", "This name or persona does not fit the server's settings.")
        held.settings.update(changes, me.id, forgotten)
        held.env = env
        apply_live(request.app, env)
        log.info(
            "The assistant's identity changed by %s: %s",
            me.id,
            ", ".join(sorted(attr.upper() for attr in [*changes, *forgotten])),
        )
        _tell_devices(request.app)
    return _answer(request)


def _tell_devices(app: FastAPI) -> None:
    if (push := getattr(app.state, "hub_push", None)) is not None:
        push.refresh_devices({"about"}, [])


# --- The face -------------------------------------------------------------------------------


@router.get("/assistant/faces/{name}")
async def face_image(name: str, request: Request, me: AppDevice) -> Response:
    return image_response(request, _faces(request).image(name), "image/jpeg")


async def _jpeg(data: bytes) -> bytes:
    async with _decodes:
        try:
            return await asyncio.to_thread(face_jpeg, data)
        except FaceError as exc:
            raise invalid("image", str(exc)) from None


@router.post("/assistant/face/versions")
async def import_face(request: Request, me: AppDevice) -> Response:
    """A picture of the user's own as a new version: its type and size checked, cut square,
    its metadata dropped. It is not the face until chosen."""
    store = _faces(request)
    _limited(UPLOADS, me.id)
    body = await read_json(request, MAX_BODY_BYTES)
    version = store.add(await _jpeg(_picture(body)), "upload")
    return _answer(request, 201, version=version)


@router.post("/assistant/face/generate")
async def generate_face(request: Request, me: AppDevice) -> Response:
    """A version made by the image provider from a description, or with ``from`` a version
    changed as asked. Billed by the provider: only ever on this request of the app's."""
    store = _faces(request)
    body = await read_json(request)
    description = text_field(body, "description", DESCRIPTION_LIMIT, required=True)
    parent = body.get("from")
    base = store.version(parent) if isinstance(parent, str) else None
    if parent is not None and base is None:
        raise invalid("from", "No such version to start from.")
    providers = _providers(request.app)
    if not providers:
        raise HubError(409, "not_available", _NO_PROVIDER["en"], words=_NO_PROVIDER)
    _limited(GENERATIONS, me.id)
    provider = providers[0]
    references: list[Attachment] = []
    if base is not None:
        data = (store.folder / FACES_DIR / base["image"]).read_bytes()
        references = [Attachment("face.jpg", "image/jpeg", data, origin="agent")]
    name = _held(request).env.assistant_name
    template = _CHANGE if base is not None else _NEW
    prompt = template.format(name=name, description=description)
    try:
        made, _ = await provider.image(prompt, "1:1", references)
    except GenerationError as exc:
        raise HubError(502, "upstream", str(exc)) from None
    except httpx.HTTPError as exc:
        raise HubError(
            502, "upstream", f"The image provider did not answer ({type(exc).__name__})."
        ) from None
    log.info("A face of the assistant made by %s for %s", provider.name, me.id)
    version = store.add(
        await _jpeg(made),
        "refined" if base is not None else "generated",
        parent=base["id"] if base is not None else None,
        description=description,
    )
    return _answer(request, 201, version=version)


@router.post("/assistant/face/expressions")
async def make_expression(request: Request, me: AppDevice) -> Response:
    """One expression of a version, made from it by the image provider, in place of the one
    it had. Billed by the provider: one per request, only ever on this request of the app's."""
    store = _faces(request)
    body = await read_json(request)
    base = store.version(body["version"]) if isinstance(body.get("version"), str) else None
    if base is None:
        raise invalid("version", "No such version to make an expression of.")
    name = body.get("expression")
    custom = store.state()["custom"]
    if name not in EXPRESSIONS and name not in custom:
        known = ", ".join((*EXPRESSIONS, *custom))
        raise invalid("expression", f"expression is one of: {known}.")
    look = _LOOKS.get(name) or custom[name]["look"]
    providers = _providers(request.app)
    if not providers:
        raise HubError(409, "not_available", _NO_PROVIDER["en"], words=_NO_PROVIDER)
    _limited(EXPRESSION_RUNS, me.id)
    provider = providers[0]
    data = (store.folder / FACES_DIR / base["image"]).read_bytes()
    reference = Attachment("face.jpg", "image/jpeg", data, origin="agent")
    try:
        made, _ = await provider.image(_EXPRESSION.format(look=look), "1:1", [reference])
    except GenerationError as exc:
        raise HubError(502, "upstream", str(exc)) from None
    except httpx.HTTPError as exc:
        raise HubError(
            502, "upstream", f"The image provider did not answer ({type(exc).__name__})."
        ) from None
    log.info("The assistant's %s face made by %s for %s", name, provider.name, me.id)
    version = store.set_expression(base["id"], name, await _jpeg(made))
    if version is None:
        raise not_found("No such version.")
    if store.state()["current"] == version["id"]:
        _tell_devices(request.app)
    return _answer(request, 201, version=version)


@router.delete("/assistant/face/versions/{version_id}/expressions")
async def drop_expressions(version_id: str, request: Request, me: AppDevice) -> Response:
    """Takes a version's expressions off: it is the one picture again."""
    store = _faces(request)
    _limited(WRITES, me.id)
    version = store.clear_expressions(version_id)
    if version is None:
        raise not_found("No such version.")
    if store.state()["current"] == version_id:
        _tell_devices(request.app)
    return _answer(request, version=version)


@router.put("/assistant/face/expressions/auto")
async def set_auto_expressions(request: Request, me: AppDevice) -> Response:
    """Lets the assistant add expressions by itself, or not; those it made stay."""
    store = _faces(request)
    _limited(WRITES, me.id)
    enabled = (await read_json(request)).get("enabled")
    if not isinstance(enabled, bool):
        raise invalid("enabled", "enabled is true or false.")
    store.set_auto(enabled)
    log.info("The assistant's own expressions switched %s by %s", "on" if enabled else "off", me.id)
    return _answer(request)


@router.delete("/assistant/face/expressions/{name}")
async def forget_expression(name: str, request: Request, me: AppDevice) -> Response:
    """Forgets an expression the assistant added: its name and its pictures."""
    store = _faces(request)
    _limited(WRITES, me.id)
    if not store.forget_custom(name):
        raise not_found("No such expression added by the assistant.")
    _tell_devices(request.app)
    return _answer(request)


@router.put("/assistant/face")
async def choose_face(request: Request, me: AppDevice) -> Response:
    """Makes a version the face; ``{"version": null}`` takes the face off, the initial back."""
    store = _faces(request)
    _limited(WRITES, me.id)
    body = await read_json(request)
    chosen = body.get("version")
    if chosen is not None and not isinstance(chosen, str):
        raise invalid("version", "version must be a version's id, or null.")
    if not store.choose(chosen):
        raise not_found("No such version.")
    _tell_devices(request.app)
    return _answer(request)


@router.delete("/assistant/face/versions/{version_id}")
async def drop_version(version_id: str, request: Request, me: AppDevice) -> Response:
    store = _faces(request)
    _limited(WRITES, me.id)
    outcome = store.drop(version_id)
    if outcome == "missing":
        raise not_found("No such version.")
    if outcome == "chosen":
        raise HubError(409, "conflict", "This version is the face: choose another one first.")
    return _answer(request)
