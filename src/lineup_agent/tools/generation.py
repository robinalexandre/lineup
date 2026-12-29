"""Pictures and videos made by an AI model, on any subject.

A language model writes no pictures (draw_image renders the SVG it writes): photo-like
images and real video clips come from an image or video model, billed on that provider's
account, through its REST API. Two providers are known: Google (Gemini image, Veo) and
OpenAI (gpt-image, Sora), or any server that speaks OpenAI's images API at another
address. Each is used for what it has a model for: one with no video model makes no video.
Another provider is a class with the same two methods (see Provider). A third one needs no
key: ChatGPTPlan has Codex make the picture on the user's ChatGPT plan, within the plan's
usage limits (docs/chatgpt-subscription.md); it makes no video. When the plan can't make a
picture (no sign-in yet, its limit reached), the user is told, and no billed provider makes
it in its place in the same request.

What goes out is the model's prompt and, when asked, kept images the user sent or the agent
made: the prompt is checked like a web search's query, so it can't carry out what the
request read. A few generations per request at most, so a loop can't run up the bill.
"""

from __future__ import annotations

import asyncio
import base64
import time
import weakref
from collections.abc import Sequence
from io import BytesIO
from typing import Any, Protocol
from urllib.parse import urlsplit

import httpx
from PIL import Image, UnidentifiedImageError

from lineup_agent.conversations import Attachment
from lineup_agent.engine import (
    EngineNeedsLogin,
    EngineNotReady,
    PlanLimit,
    SubscriptionUnavailable,
)
from lineup_agent.i18n import strings
from lineup_agent.tools.base import Tool, ToolContext, ToolError
from lineup_agent.tools.documents import IMAGE_TYPES

GEMINI_URL = "https://generativelanguage.googleapis.com/v1beta"
OPENAI_URL = "https://api.openai.com/v1"
ASPECTS = ("1:1", "16:9", "9:16", "4:3", "3:4")
MAX_PROMPT_CHARS = 4_000
MAX_REFERENCES = 3
# A clip takes one to a few minutes; past this the request gives up and says so.
VIDEO_DEADLINE_SECONDS = 600.0
POLL_SECONDS = 10.0
IMAGE_TIMEOUT = 180.0
VEO_SECONDS = (4, 6, 8)
SORA_SECONDS = (4, 8, 12)
# gpt-image's sizes for each shape asked.
OPENAI_SIZES = {
    "1:1": "1024x1024",
    "16:9": "1536x1024",
    "4:3": "1536x1024",
    "9:16": "1024x1536",
    "3:4": "1024x1536",
}


class GenerationError(Exception):
    """The provider refused or failed: its reason, meant for the model."""


class PlanRefused(GenerationError):
    """The user's plan made no picture. No billed provider makes it in the same request."""


class Provider(Protocol):
    name: str
    # Empty: this provider makes no picture, or no video.
    image_model: str
    video_model: str

    async def image(
        self, prompt: str, aspect: str, references: list[Attachment]
    ) -> tuple[bytes, str]: ...

    async def video(
        self, prompt: str, seconds: int, portrait: bool, start: Attachment | None
    ) -> bytes: ...


def _nearest(seconds: int, allowed: tuple[int, ...]) -> int:
    return min(allowed, key=lambda a: (abs(a - seconds), a))


def _reason(resp: httpx.Response) -> str:
    try:
        error = resp.json().get("error") or {}
        message = error.get("message") if isinstance(error, dict) else str(error)
    except ValueError:
        message = ""
    return (message or resp.reason_phrase or "error")[:300]


async def _checked(resp: httpx.Response, provider: str) -> httpx.Response:
    if resp.status_code >= 400:
        if resp.status_code in (401, 403):
            raise GenerationError(f"{provider} refused the API key ({resp.status_code}).")
        raise GenerationError(f"{provider}: {_reason(resp)} ({resp.status_code})")
    return resp


class Gemini:
    """Gemini's image model and Veo, with an AI Studio key."""

    name = "gemini"

    def __init__(
        self,
        http: httpx.AsyncClient,
        api_key: str,
        image_model: str,
        video_model: str,
        base_url: str = GEMINI_URL,
        poll_seconds: float = POLL_SECONDS,
    ) -> None:
        self._http = http
        self._headers = {"x-goog-api-key": api_key}
        self.image_model = image_model
        self.video_model = video_model
        self._base = base_url.rstrip("/")
        self._poll = poll_seconds

    async def image(
        self, prompt: str, aspect: str, references: list[Attachment]
    ) -> tuple[bytes, str]:
        parts: list[dict[str, Any]] = [{"text": prompt}]
        parts += [
            {"inlineData": {"mimeType": f.mimetype, "data": base64.b64encode(f.data).decode()}}
            for f in references
        ]
        resp = await self._http.post(
            f"{self._base}/models/{self.image_model}:generateContent",
            headers=self._headers,
            json={
                "contents": [{"role": "user", "parts": parts}],
                "generationConfig": {
                    "responseModalities": ["IMAGE"],
                    "imageConfig": {"aspectRatio": aspect},
                },
            },
            timeout=IMAGE_TIMEOUT,
        )
        data = (await _checked(resp, "Gemini")).json()
        for candidate in data.get("candidates") or []:
            for part in (candidate.get("content") or {}).get("parts") or []:
                inline = part.get("inlineData") or part.get("inline_data")
                if inline and inline.get("data"):
                    mimetype = inline.get("mimeType") or inline.get("mime_type") or "image/png"
                    return base64.b64decode(inline["data"]), mimetype
        blocked = (data.get("promptFeedback") or {}).get("blockReason")
        finish = next((c.get("finishReason") for c in data.get("candidates") or []), None)
        raise GenerationError(
            f"Gemini made no image ({blocked or finish or 'no reason given'}): reword the "
            "prompt, or try the other provider."
        )

    async def video(
        self, prompt: str, seconds: int, portrait: bool, start: Attachment | None
    ) -> bytes:
        instance: dict[str, Any] = {"prompt": prompt}
        if start is not None:
            instance["image"] = {
                "bytesBase64Encoded": base64.b64encode(start.data).decode(),
                "mimeType": start.mimetype,
            }
        resp = await self._http.post(
            f"{self._base}/models/{self.video_model}:predictLongRunning",
            headers=self._headers,
            json={
                "instances": [instance],
                "parameters": {
                    "aspectRatio": "9:16" if portrait else "16:9",
                    "durationSeconds": _nearest(seconds, VEO_SECONDS),
                },
            },
            timeout=60,
        )
        operation = (await _checked(resp, "Veo")).json()
        name = str(operation.get("name") or "")
        if not name.startswith("models/"):
            raise GenerationError("Veo did not start the video.")
        deadline = time.monotonic() + VIDEO_DEADLINE_SECONDS
        while not operation.get("done"):
            if time.monotonic() > deadline:
                raise GenerationError("Veo took too long: ask again later.")
            await asyncio.sleep(self._poll)
            resp = await self._http.get(f"{self._base}/{name}", headers=self._headers, timeout=60)
            operation = (await _checked(resp, "Veo")).json()
        if operation.get("error"):
            raise GenerationError(f"Veo: {str(operation['error'].get('message'))[:300]}")
        result = (operation.get("response") or {}).get("generateVideoResponse") or {}
        samples = result.get("generatedSamples") or []
        uri = str(((samples[0] if samples else {}).get("video") or {}).get("uri") or "")
        if not uri:
            reasons = "; ".join(map(str, result.get("raiMediaFilteredReasons") or []))
            raise GenerationError(f"Veo made no video ({reasons or 'filtered'}): reword it.")
        # The key goes only to Google's own address.
        if urlsplit(uri).hostname != urlsplit(self._base).hostname:
            raise GenerationError("Veo gave its video at an unexpected address.")
        resp = await self._http.get(uri, headers=self._headers, timeout=120, follow_redirects=True)
        return (await _checked(resp, "Veo")).content


class OpenAI:
    """gpt-image and Sora with an OpenAI API key, or another server that speaks the same
    images API (``base_url``)."""

    name = "openai"

    def __init__(
        self,
        http: httpx.AsyncClient,
        api_key: str,
        image_model: str,
        video_model: str,
        base_url: str = OPENAI_URL,
        poll_seconds: float = POLL_SECONDS,
    ) -> None:
        self._http = http
        # A local server needs no key.
        self._headers = {"Authorization": f"Bearer {api_key}"} if api_key else {}
        self.image_model = image_model
        self.video_model = video_model
        self._base = base_url.rstrip("/")
        self._poll = poll_seconds

    async def image(
        self, prompt: str, aspect: str, references: list[Attachment]
    ) -> tuple[bytes, str]:
        fields = {
            "model": self.image_model,
            "prompt": prompt,
            "size": OPENAI_SIZES.get(aspect, "1024x1024"),
            "quality": "medium",
            "output_format": "png",
            "n": 1,
        }
        if references:
            resp = await self._http.post(
                f"{self._base}/images/edits",
                headers=self._headers,
                data={k: str(v) for k, v in fields.items()},
                files=[("image[]", (f.filename, f.data, f.mimetype)) for f in references],
                timeout=IMAGE_TIMEOUT,
            )
        else:
            resp = await self._http.post(
                f"{self._base}/images/generations",
                headers=self._headers,
                json=fields,
                timeout=IMAGE_TIMEOUT,
            )
        data = (await _checked(resp, "OpenAI")).json()
        images = data.get("data") or []
        b64 = images[0].get("b64_json") if images else None
        if not b64:
            raise GenerationError("OpenAI made no image: reword the prompt.")
        return base64.b64decode(b64), "image/png"

    async def video(
        self, prompt: str, seconds: int, portrait: bool, start: Attachment | None
    ) -> bytes:
        size = "720x1280" if portrait else "1280x720"
        fields = {
            "model": self.video_model,
            "prompt": prompt,
            "seconds": str(_nearest(seconds, SORA_SECONDS)),
            "size": size,
        }
        if start is not None:
            # Sora wants the first frame at the clip's own size.
            reference = _fitted(start, size)
            resp = await self._http.post(
                f"{self._base}/videos",
                headers=self._headers,
                data=fields,
                files={"input_reference": ("start.jpg", reference, "image/jpeg")},
                timeout=60,
            )
        else:
            resp = await self._http.post(
                f"{self._base}/videos", headers=self._headers, json=fields, timeout=60
            )
        video = (await _checked(resp, "Sora")).json()
        video_id = str(video.get("id") or "")
        if not video_id or "/" in video_id:
            raise GenerationError("Sora did not start the video.")
        deadline = time.monotonic() + VIDEO_DEADLINE_SECONDS
        while video.get("status") not in ("completed", "failed"):
            if time.monotonic() > deadline:
                raise GenerationError("Sora took too long: ask again later.")
            await asyncio.sleep(self._poll)
            resp = await self._http.get(
                f"{self._base}/videos/{video_id}", headers=self._headers, timeout=60
            )
            video = (await _checked(resp, "Sora")).json()
        if video["status"] == "failed":
            message = (video.get("error") or {}).get("message") or "failed"
            raise GenerationError(f"Sora: {str(message)[:300]}")
        resp = await self._http.get(
            f"{self._base}/videos/{video_id}/content", headers=self._headers, timeout=120
        )
        return (await _checked(resp, "Sora")).content


class PictureEngine(Protocol):
    """What ChatGPTPlan asks of the plan's engine (engine_codex.CodexEngine)."""

    async def picture(
        self, description: str, references: Sequence[tuple[str, bytes]] = ()
    ) -> tuple[bytes, str]: ...


REFERENCE_NAMES = {
    "image/png": "reference.png",
    "image/jpeg": "reference.jpg",
    "image/gif": "reference.gif",
    "image/webp": "reference.webp",
}


class ChatGPTPlan:
    """Codex's own image generation on the user's ChatGPT plan, with the plan's sign-in and
    no API key: a run of Codex that has this one tool and sees only the prompt and the
    reference pictures (CodexEngine.picture). Counted in the plan's usage limits."""

    name = "chatgpt"
    # Codex's own choice (gpt-image-2 with Codex 0.174.0): not a setting here.
    image_model = "gpt-image"
    video_model = ""

    def __init__(self, engine: PictureEngine) -> None:
        self._engine = engine

    async def image(
        self, prompt: str, aspect: str, references: list[Attachment]
    ) -> tuple[bytes, str]:
        # A retouch keeps its picture's shape unless another one is asked for.
        keep_shape = bool(references) and aspect == "1:1"
        description = prompt if keep_shape else f"{prompt}\n\nAspect ratio: {aspect}."
        pictures = [(REFERENCE_NAMES[f.mimetype], f.data) for f in references]
        try:
            return await self._engine.picture(description, pictures)
        except EngineNeedsLogin as exc:
            if not exc.url:
                raise PlanRefused(
                    f"The ChatGPT sign-in could not start ({exc.error}): tell the user."
                ) from exc
            raise PlanRefused(
                "The ChatGPT plan is not signed in on this server yet. Tell the user to open "
                f"{exc.url} and type the code {exc.code} there (valid 15 minutes), then to "
                "ask for the picture again. Give the address and the code exactly."
            ) from exc
        except PlanLimit as exc:
            until = f" until {exc.ends:%Y-%m-%d %H:%M} UTC" if exc.ends else ""
            raise PlanRefused(
                f"The ChatGPT plan has reached its usage limit{until}: tell the user, who "
                "can ask again later."
            ) from exc
        except EngineNotReady as exc:
            if exc.failed:
                raise PlanRefused(f"{exc}: tell the user.") from exc
            raise PlanRefused(
                "Codex, which makes the picture on the ChatGPT plan, is being installed on "
                "the server: tell the user to ask again in a minute."
            ) from exc
        except SubscriptionUnavailable as exc:
            raise PlanRefused(f"The ChatGPT plan made no picture ({exc}).") from exc


def _fitted(file: Attachment, size: str) -> bytes:
    width, height = (int(n) for n in size.split("x"))
    with Image.open(BytesIO(file.data)) as image:
        frame = image.convert("RGB")
    scale = max(width / frame.width, height / frame.height)
    frame = frame.resize((round(frame.width * scale), round(frame.height * scale)))
    left, top = (frame.width - width) // 2, (frame.height - height) // 2
    out = BytesIO()
    frame.crop((left, top, left + width, top + height)).save(out, "JPEG", quality=92)
    return out.getvalue()


def _name(raw: Any, default: str, extension: str) -> str:
    name = str(raw or "").strip() or default
    known = (".png", ".jpg", ".jpeg", ".webp", ".mp4")
    stem = name.rsplit(".", 1)[0] if name.lower().endswith(known) else name
    return f"{stem}.{extension}"


def build_generation_tools(
    providers: list[Provider],
    max_images: int = 6,
    max_videos: int = 2,
    *,
    language: str = "en",
) -> list[Tool]:
    """generate_image when a provider has an image model, generate_video when one has a
    video model; the first provider listed is the default for each."""
    for_images = {p.name: p for p in providers if p.image_model}
    for_videos = {p.name: p for p in providers if p.video_model}
    s = strings(language)
    used: weakref.WeakKeyDictionary[ToolContext, dict[str, int]] = weakref.WeakKeyDictionary()
    on_plan = [name for name, p in for_images.items() if isinstance(p, ChatGPTPlan)]
    billed = [name for name in for_images if name not in on_plan]
    # The requests where the plan made no picture: no billed provider in its place.
    refused: weakref.WeakSet[ToolContext] = weakref.WeakSet()

    def provider_for(args: dict[str, Any], by_name: dict[str, Provider]) -> Provider:
        asked = str(args.get("provider") or "").lower()
        if asked and asked not in by_name:
            raise ToolError(f"Not configured: {asked}. Available: {', '.join(by_name)}.")
        return by_name.get(asked) or next(iter(by_name.values()))

    def checked_prompt(args: dict[str, Any], ctx: ToolContext) -> str:
        prompt = str(args.get("prompt") or "").strip()
        if not prompt:
            raise ToolError("prompt is required: describe the picture in detail.")
        if len(prompt) > MAX_PROMPT_CHARS:
            raise ToolError("This prompt is too long: describe it in fewer words.")
        if what := ctx.leaks.found(prompt):
            raise ToolError(
                f"This prompt repeats {what} from what this request holds (memory, earlier "
                "replies, what was read): it can't go to an outside model. Describe the "
                "picture in the user's own words."
            )
        return prompt

    def count(ctx: ToolContext, kind: str, limit: int) -> None:
        done = used.setdefault(ctx, {})
        if done.get(kind, 0) >= limit:
            raise ToolError(f"Already {limit} {kind}s made for this request: that's the limit.")
        done[kind] = done.get(kind, 0) + 1

    def kept_image(ctx: ToolContext, name: str) -> Attachment:
        file = ctx.conversation.files.get(name)
        if file is None or file.mimetype not in IMAGE_TYPES:
            raise ToolError(f"No kept image named {name!r} (see list_saved_files).")
        # Others' files (an email's, a web page's) don't go to an outside model.
        if file.origin not in ("user", "agent"):
            raise ToolError(
                f"{name} came from {file.origin}: only images the user sent or "
                "you made can be given to the model."
            )
        try:
            with Image.open(BytesIO(file.data)) as image:
                image.verify()
        except (UnidentifiedImageError, OSError) as exc:
            raise ToolError(f"{name} can't be read as an image.") from exc
        return file

    def keep(ctx: ToolContext, file: Attachment, send: bool) -> str:
        kept = ctx.conversation.keep_file(file)
        if send:
            ctx.actions.append({"type": "share_file", "name": kept.filename})
        return kept.filename

    async def generate_image(args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        prompt = checked_prompt(args, ctx)
        provider = provider_for(args, for_images)
        if ctx in refused and provider.name in billed:
            raise ToolError(
                f"The user's plan made no picture in this request, and {provider.name} is "
                "billed per picture: say what happened and ask the user first. With their "
                "yes, make it in their next message."
            )
        aspect = str(args.get("aspect_ratio") or "1:1")
        if aspect not in ASPECTS:
            raise ToolError(f"aspect_ratio is one of {', '.join(ASPECTS)}.")
        names = args.get("reference_images") or []
        if not isinstance(names, list) or len(names) > MAX_REFERENCES:
            raise ToolError(f"At most {MAX_REFERENCES} reference images, by kept name.")
        references = [kept_image(ctx, str(n)) for n in names]
        count(ctx, "image", max_images)
        try:
            data, mimetype = await provider.image(prompt, aspect, references)
        except PlanRefused as exc:
            refused.add(ctx)
            other = (
                f" Don't make it with {' or '.join(billed)} instead without the user's yes: "
                "that is billed per picture."
                if billed
                else ""
            )
            raise ToolError(f"{exc}{other}") from exc
        except GenerationError as exc:
            raise ToolError(str(exc)) from exc
        except httpx.HTTPError as exc:
            raise ToolError(f"{provider.name} can't be reached right now.") from exc
        extension = {"image/jpeg": "jpg", "image/webp": "webp", "image/gif": "gif"}.get(
            mimetype, "png"
        )
        send = args.get("send", True) is not False
        name = _name(args.get("file_name"), s.image_name, extension)
        file = Attachment(name, mimetype, data, "agent")
        return {
            "created": keep(ctx, file, send),
            "by": provider.name,
            "sent": send,
            "check": "read_saved_file shows it: look before relying on it (hands, text and "
            "anatomy can be wrong); generate again with a better prompt if needed.",
        }

    async def generate_video(args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        prompt = checked_prompt(args, ctx)
        provider = provider_for(args, for_videos)
        start_name = str(args.get("start_image") or "").strip()
        start = kept_image(ctx, start_name) if start_name else None
        try:
            seconds = int(args.get("seconds") or 8)
        except (TypeError, ValueError) as exc:
            raise ToolError("seconds is a number, 4 to 12.") from exc
        count(ctx, "video", max_videos)
        try:
            data = await provider.video(prompt, seconds, args.get("portrait") is True, start)
        except GenerationError as exc:
            raise ToolError(str(exc)) from exc
        except httpx.HTTPError as exc:
            raise ToolError(f"{provider.name} can't be reached right now.") from exc
        send = args.get("send", True) is not False
        name = _name(args.get("file_name"), s.video_name, "mp4")
        file = Attachment(name, "video/mp4", data, "agent")
        return {
            "created": keep(ctx, file, send),
            "by": provider.name,
            "size_kb": round(len(data) / 1024),
            "sent": send,
        }

    def choice(by_name: dict[str, Provider]) -> dict[str, Any]:
        return {
            "type": "string",
            "enum": list(by_name),
            "description": f"Default {next(iter(by_name))}.",
        }

    send = {"type": "boolean", "description": "Send it to the user now (default true)."}
    if not on_plan:
        cost = "Billed per picture"
    elif billed:
        cost = (
            f"With {on_plan[0]} it is made on the user's ChatGPT plan, within its usage "
            f"limits; {' and '.join(billed)} are billed per picture, so only when the user "
            "asks for them"
        )
    else:
        cost = "Made on the user's ChatGPT plan, within its usage limits"
    tools = []
    if for_images:
        tools.append(
            Tool(
                name="generate_image",
                description=(
                    "Have an AI image model make a picture from a description: a photo-like "
                    "scene, an illustration, a logo idea, a room redone, a product shot... "
                    f"{cost}: only when the user wants a generated picture, not "
                    "for a diagram or a chart (draw_image, when you have it, does those "
                    "exactly and for free). Write a detailed prompt in English (subject, "
                    "setting, style, framing, light). reference_images (kept images the "
                    "user sent or you made) are edited or followed: 'this photo of my "
                    "living room, with green walls'. To retouch a picture step by step (a "
                    "portrait: the hair, then the light), give the latest version as the "
                    "reference each time and say only what changes and what must stay as "
                    "it is. The picture is kept with the "
                    "conversation's files, for a PDF or to send to the user."
                ),
                input_schema={
                    "type": "object",
                    "properties": {
                        "prompt": {"type": "string"},
                        "aspect_ratio": {"type": "string", "enum": list(ASPECTS)},
                        "reference_images": {"type": "array", "items": {"type": "string"}},
                        "provider": choice(for_images),
                        "file_name": {"type": "string"},
                        "send": send,
                    },
                    "required": ["prompt"],
                },
                handler=generate_image,
                keeps=True,
            )
        )
    if for_videos:
        tools.append(
            Tool(
                name="generate_video",
                description=(
                    "Have an AI video model make a short clip (4 to 12 s) from a "
                    "description, optionally starting from a kept image (start_image): a "
                    "movement shown by a person, a scene, an animated photo. Takes one to a "
                    "few minutes and is billed per second: only when the user asks for a "
                    "generated video (make_animation, when you have it, turns pictures into "
                    "an animation for free). Write the prompt in English: subject, action, "
                    "camera, setting."
                ),
                input_schema={
                    "type": "object",
                    "properties": {
                        "prompt": {"type": "string"},
                        "seconds": {"type": "integer", "description": "4 to 12; default 8."},
                        "portrait": {"type": "boolean", "description": "Vertical, for a phone."},
                        "start_image": {"type": "string"},
                        "provider": choice(for_videos),
                        "file_name": {"type": "string"},
                        "send": send,
                    },
                    "required": ["prompt"],
                },
                handler=generate_video,
                keeps=True,
            )
        )
    return tools
