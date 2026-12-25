"""The pictures the user sends the assistant, kept in the knowledge base when they will be
useful again (docs/knowledge.md, "Pictures and videos").

A picture sent in a chat is set aside (``DATA_DIR/kb-pictures``), without its metadata (a
phone writes where a photo was taken). Each night, once ``at`` has passed, the model looks at
all of them with the rule of claude-code-kit's kb (``kb.look.curate_sent``): most only served
the request of the moment and are dropped, the others get a note that says what they show,
or join the note they illustrate, with no limit on how many. kb refuses one that shows a
password, a key, a payment card or an identity document. A picture the user asks to keep
(the ``keep_picture`` tool) is filed at once.

Nothing is set aside from a scheduled task, nor from a locked device. The files go where the
review's lessons go: the notes on this server, or a notes repository GitHub says is private
(or that encrypts the folder). A run that fails is tried again the next nights, MAX_TRIES in
all; what it had already written is recognised by its content and not written twice.

Needs the ``curation`` extra (the kit's kb package), which the Docker image always has.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import tempfile
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from datetime import date, datetime, time
from io import BytesIO
from pathlib import Path
from typing import Any, Protocol
from zoneinfo import ZoneInfo

from PIL import Image, ImageOps, UnidentifiedImageError

from lineup_agent import curation
from lineup_agent.config import Settings
from lineup_agent.conversations import Attachment
from lineup_agent.engine import ClaudeCodeEngine, subscription_first
from lineup_agent.llm import LLMClient
from lineup_agent.tools.assistant_notes import holds_secret
from lineup_agent.tools.base import Tool, ToolContext, ToolError

log = logging.getLogger(__name__)

CHECK_SECONDS = 300
MAX_TRIES = 3
MAX_TOKENS = 16_000
MAX_WORDS = 1000
MAX_PIXELS = 80_000_000
# What kb shows a model without ffmpeg, which the server's image does not have.
MAX_BYTES = 3_500_000
MAX_SIDE = 2560
MEDIA = "media"
REPORTS = ".curator"
FORMATS = {"JPEG": ".jpg", "PNG": ".png", "WEBP": ".webp", "GIF": ".gif"}
MIMETYPES = frozenset({"image/jpeg", "image/png", "image/webp", "image/gif"})


class NotesWriter(Protocol):
    async def files(self, folder: str) -> list[str]: ...

    async def list_paths(self, folder: str) -> dict[str, str]: ...

    async def text(self, path: str) -> str: ...

    async def commit(self, changes: dict[str, str | bytes | None], why: str) -> str: ...

    def blob_sha(self, path: str, text: str | bytes) -> str: ...


def prepared(data: bytes) -> tuple[bytes, str] | None:
    """The picture as it is kept, and its extension: upright, without its metadata, light
    enough to be shown to a model. None when it is not one that can be kept."""
    try:
        with Image.open(BytesIO(data), formats=tuple(FORMATS)) as picture:
            kind = picture.format or ""
            if picture.width * picture.height > MAX_PIXELS:
                return None
            if kind == "GIF":  # An animation stays one; a GIF holds no position.
                return (data, FORMATS[kind]) if len(data) <= MAX_BYTES else None
            upright = ImageOps.exif_transpose(picture)
            upright.thumbnail((MAX_SIDE, MAX_SIDE))
            if kind == "PNG":
                clean = _saved(upright, "PNG")
                if len(clean) <= MAX_BYTES:
                    return clean, FORMATS[kind]
            for quality in (90, 75, 50):
                clean = _saved(_opaque(upright), "JPEG", quality=quality)
                if len(clean) <= MAX_BYTES:
                    return clean, FORMATS["JPEG"]
    except (OSError, ValueError, SyntaxError, Image.DecompressionBombError, UnidentifiedImageError):
        pass
    return None


def _opaque(picture: Image.Image) -> Image.Image:
    """On white where it is transparent: a diagram's black lines stay readable."""
    if not picture.has_transparency_data:
        return picture.convert("RGB")
    layer = picture.convert("RGBA")
    return Image.alpha_composite(Image.new("RGBA", layer.size, "white"), layer).convert("RGB")


def _saved(picture: Image.Image, kind: str, **options: Any) -> bytes:
    out = BytesIO()
    # Pillow writes back some of the metadata it finds there: only the colours' stay.
    picture.info = {k: v for k, v in picture.info.items() if k in ("transparency", "icc_profile")}
    picture.save(out, kind, **options)
    return out.getvalue()


@dataclass
class Sent:
    """A picture set aside, and what is known of it."""

    path: Path
    at: str
    words: str = ""
    forwarded: bool = False
    asked: bool = False
    tries: int = 0

    @property
    def about(self) -> str:
        """The line the model reads beside the picture."""
        line = f"Sent on {self.at[:16].replace('T', ' ')}."
        if self.forwarded:
            line += " The user forwarded it: someone else wrote or took it."
        if self.asked:
            line += " The user asked to keep it."
        return f"{line} Their message: {self.words or '(none)'}"


class PictureInbox:
    """The pictures waiting for the night, each with a JSON file beside it."""

    def __init__(self, directory: Path, timezone: str) -> None:
        self._dir = directory
        self._tz = ZoneInfo(timezone)

    def add(
        self, file: Attachment, words: str = "", *, forwarded: bool = False, asked: bool = False
    ) -> Sent | None:
        """Set ``file`` aside, once; None when it is not a picture that can be kept."""
        if file.origin != "user" or file.mimetype not in MIMETYPES:
            return None
        kept = prepared(file.data)
        if kept is None:
            return None
        data, suffix = kept
        path = self._dir / f"{hashlib.sha256(data).hexdigest()}{suffix}"
        sent = self._read(path) if path.is_file() else None
        if sent is None:
            at = datetime.now(self._tz).isoformat(timespec="seconds")
            sent = Sent(path, at, " ".join(words.split())[:MAX_WORDS], forwarded, asked)
            self._dir.mkdir(parents=True, exist_ok=True, mode=0o700)
            _write(path, data)
        sent.asked = sent.asked or asked
        self.save(sent)
        return sent

    def save(self, sent: Sent) -> None:
        kept = {k: v for k, v in vars(sent).items() if k != "path"}
        _write(sent.path.with_suffix(".json"), json.dumps(kept, ensure_ascii=False).encode())

    def waiting(self) -> list[Sent]:
        """The pictures set aside, the oldest first."""
        found = [
            self._read(path) for path in self._dir.glob("*") if path.suffix in FORMATS.values()
        ]
        return sorted((sent for sent in found if sent is not None), key=lambda sent: sent.at)

    def _read(self, path: Path) -> Sent | None:
        try:
            kept = json.loads(path.with_suffix(".json").read_text(encoding="utf-8"))
            return Sent(path, **kept)
        except (OSError, ValueError, TypeError):
            return None

    def forget(self, sent: Sent) -> None:
        sent.path.unlink(missing_ok=True)
        sent.path.with_suffix(".json").unlink(missing_ok=True)

    def clear(self) -> None:
        for path in self._dir.glob("*"):
            path.unlink(missing_ok=True)


def _write(path: Path, data: bytes) -> None:
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_bytes(data)
    os.chmod(tmp, 0o600)
    tmp.replace(path)


class PictureRunner:
    """kb's runner on the agent's model, for calls that show pictures: the user's plan first
    (it reads them as files), the API for what the plan can't take."""

    def __init__(
        self,
        llm: LLMClient,
        engine: ClaudeCodeEngine | None,
        model: str,
        loop: asyncio.AbstractEventLoop,
    ) -> None:
        self._llm, self._engine, self._model = llm, engine, model
        # The server's event loop: kb calls the runner from a worker thread.
        self._loop = loop

    def __call__(self, system: str, material: str, shown: Any = ()) -> str:
        return asyncio.run_coroutine_threadsafe(
            self._ask(system, material, shown), self._loop
        ).result()

    async def _ask(self, system: str, material: str, shown: Any) -> str:
        from kb.curate import content_blocks

        async def on_api() -> str:
            response = await self._llm.create(
                model=self._model,
                max_tokens=MAX_TOKENS,
                system=system,
                messages=[{"role": "user", "content": content_blocks(material, shown)}],
            )
            return "".join(b.get("text", "") for b in response.content if b.get("type") == "text")

        async def on_plan(engine: ClaudeCodeEngine) -> str:
            files = {
                f"picture-{n}.{still.mime.rpartition('/')[2]}": still.data
                for n, (_, stills) in enumerate(shown, 1)
                for still in stills
            }
            told = "Picture N is the file picture-N: read them all, then answer.\n\n"
            return await engine.complete(
                system, told + material, builtin=["Read"], files=files, max_turns=len(files) + 3
            )

        try:
            return await subscription_first(self._engine, on_plan, on_api)
        except RuntimeError:
            raise
        except Exception as exc:  # A client's own error, in the shape kb reports.
            raise RuntimeError(f"{type(exc).__name__}: {exc}") from exc


class PictureKeeper:
    """What the assistant does with the pictures it is sent: set aside, then filed."""

    def __init__(
        self,
        inbox: PictureInbox,
        notes: NotesWriter,
        runner: Callable[[], Any],
        at: time,
        timezone: str,
        done_file: Path,
        *,
        folder: str = curation.NOTES_FOLDER,
        # Whether the notes may hold private pictures (a repository anyone can read may not).
        allowed: Callable[[], Awaitable[bool]] | None = None,
        check_seconds: float = CHECK_SECONDS,
    ) -> None:
        self.inbox = inbox
        self._notes = notes
        self._runner = runner
        self._at = at
        self._tz = ZoneInfo(timezone)
        self._done_file = done_file
        self._folder = folder.strip("/")
        self._allowed = allowed
        self._check_seconds = check_seconds
        self._lock = asyncio.Lock()

    def sent(self, files: list[Attachment], words: str, *, forwarded: bool = False) -> None:
        """The pictures of a message the user just wrote. Never in the way of the reply."""
        for file in files:
            try:
                self.inbox.add(file, words, forwarded=forwarded)
            except OSError as exc:
                log.warning("A picture could not be set aside for the notes: %s", exc)

    async def keep_now(self, file: Attachment, words: str) -> dict[str, str]:
        """File one picture the user asked to keep, for the ``keep_picture`` tool."""
        sent = await asyncio.to_thread(self.inbox.add, file, words, asked=True)
        if sent is None:
            raise ToolError("Only a JPEG, PNG, WebP or GIF picture the user sent can be kept.")
        report = await self.file([sent])
        if report is None:
            return {"status": "not yet: it will be tried again tonight"}
        if report.created or report.merged:
            return {"status": "kept", "note": [*report.created, *report.merged][0]}
        if report.dropped:
            return {"status": "not kept", "why": report.dropped[0].partition(": ")[2]}
        return {"status": "already in the notes"}

    async def file(self, pictures: list[Sent]) -> Any | None:
        """kb's report on ``pictures``, once its notes are written; None when nothing could
        be decided. What was decided leaves the inbox."""
        async with self._lock:
            try:
                if self._allowed is not None and not await self._allowed():
                    log.warning(
                        "Pictures not kept: the notes repository could not be checked to be private"
                    )
                    raise ToolError("the notes are not private")
                report, failed = await self._file(pictures)
            except Exception as exc:
                log.warning("The pictures sent could not be filed: %s", exc)
                report, failed = None, pictures
            again = {sent.path for sent in failed}
            for sent in pictures:
                sent.tries += 1
                if sent.path in again and sent.tries < MAX_TRIES:
                    self.inbox.save(sent)
                else:
                    self.inbox.forget(sent)
            return None if len(again) == len(pictures) else report

    async def _file(self, pictures: list[Sent]) -> tuple[Any, list[Sent]]:
        folder = self._folder
        before = {
            path.removeprefix(f"{folder}/"): await self._notes.text(path)
            for path in await self._notes.files(folder)
        }
        media = await self._notes.list_paths(f"{folder}/{MEDIA}")
        # The ones a run that stopped halfway already wrote, or sent again since.
        held = set(media.values())
        new = [
            sent
            for sent in pictures
            if self._notes.blob_sha(f"{folder}/{MEDIA}/{sent.path.name}", sent.path.read_bytes())
            not in held
        ]
        names = [path.removeprefix(f"{folder}/") for path in media]
        day = datetime.now(self._tz).date()
        runner = self._runner()
        report, failed, after = await asyncio.to_thread(_curate, before, names, new, day, runner)
        for relative, (text, shown) in sorted(after.items()):
            if before.get(relative) == text:
                continue
            if holds_secret(text):
                log.warning("A picture's note holds what looks like a key: not kept")
                report.dropped.append(f"{relative}: not kept, it shows a key or a token")
                stem = Path(relative).stem
                for made in (report.created, report.merged):
                    made[:] = [line for line in made if line.partition(":")[0] != stem]
                continue
            path = f"{folder}/{relative}"
            if relative in before and await self._notes.text(path) != before[relative]:
                raise ToolError(f"{path} changed meanwhile")
            changes: dict[str, str | bytes | None] = {
                f"{folder}/{name}": data for name, data in shown.items()
            }
            why = "picture in" if relative in before else "add"
            await self._notes.commit({**changes, path: text}, f"{why} {path}")
        log.info(
            "Pictures sent: %d seen, %d note(s) created, %d completed, %d refused, %d to retry",
            len(new),
            len(report.created),
            len(report.merged),
            len(report.dropped),
            len(failed),
        )
        return report, failed

    async def check_once(self, now: datetime | None = None) -> None:
        now = now or datetime.now(self._tz)
        if now.time() < self._at or self._last() >= now.date().isoformat():
            return
        _write(self._done_file, json.dumps({"day": now.date().isoformat()}).encode())
        pictures = await asyncio.to_thread(self.inbox.waiting)
        if not pictures:
            return
        report = await self.file(pictures)
        if report is not None and (report.created or report.merged or report.dropped):
            path = f"{self._folder}/{REPORTS}/{now.date().isoformat()}-chat-pictures.md"
            text = report.markdown()
            if not holds_secret(text):
                await self._notes.commit({path: text}, f"add {path}")

    def _last(self) -> str:
        try:
            return str(json.loads(self._done_file.read_text()).get("day", ""))
        except (OSError, ValueError, AttributeError):
            return ""

    async def run(self) -> None:
        while True:
            try:
                await self.check_once()
            except Exception:
                log.exception("The night's pictures failed")
            await asyncio.sleep(self._check_seconds)


def _curate(
    notes: dict[str, str], media: list[str], pictures: list[Sent], day: date, runner: Any
) -> tuple[Any, list[Sent], dict[str, tuple[str, dict[str, bytes]]]]:
    """kb's curator on a copy of the notes: its report, the pictures to try again, and every
    note there once it is done with the new pictures it names."""
    from kb.look import Item, curate_sent
    from kb.media import resolve
    from kb.notes import load_note

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "notes"
        root.mkdir()
        for relative, text in notes.items():
            target = root / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding="utf-8")
        # The pictures already there hold their names, so a new one never takes one.
        for relative in media:
            (root / relative).parent.mkdir(parents=True, exist_ok=True)
            (root / relative).touch()
        items = {
            sent.path: Item(
                sent.path,
                [f"chat:{sent.at[:10]}"],
                sent.about,
                fixed={"trust": "third-party"} if sent.forwarded else {},
            )
            for sent in pictures
        }
        report, failed = curate_sent(list(items.values()), root, runner, day)
        again = {item.path for item in failed}
        old = {(root / relative).resolve() for relative in media}
        base = root.resolve()
        after = {}
        for file in root.rglob("*.md"):
            relative = file.relative_to(root).as_posix()
            text = file.read_text(encoding="utf-8")
            shown = {}
            if notes.get(relative) != text:
                for ref in load_note(file).media:
                    found = resolve(ref, file, root)
                    if found is not None and found not in old:
                        shown[found.relative_to(base).as_posix()] = found.read_bytes()
            after[relative] = (text, shown)
    return report, [sent for sent in pictures if sent.path in again], after


def pictures_in_folder(settings: Settings) -> bool:
    """The pictures' notes go to the notes folder (NOTES_DIR), which kb then reads in place of
    the notes on this server (compose/syncthing.yml)."""
    return bool(settings.notes_dir and not settings.review_lessons_repo and not settings.kb_repo)


def pictures_repo(settings: Settings) -> str | None:
    """The repository the pictures' notes go to: the lessons', else the one kb indexes when the
    assistant already writes to it."""
    if settings.review_lessons_repo:
        return settings.review_lessons_repo
    own = {settings.notes_repo, settings.memory_repo}
    return settings.kb_repo if settings.kb_repo in own else None


def build_picture_tools(keeper: PictureKeeper | None) -> list[Tool]:
    if keeper is None:
        return []

    async def keep_picture(args: dict[str, Any], ctx: ToolContext) -> dict[str, str]:
        name = str(args.get("file") or "").strip()
        file = ctx.conversation.files.get(name)
        if file is None:
            pictures = [f.filename for f in ctx.conversation.files.values() if _keepable(f)]
            raise ToolError(
                f"No file {name!r} here. Pictures sent: {', '.join(pictures) or 'none'}."
            )
        return await keeper.keep_now(file, "" if ctx.position_words else ctx.own_words)

    return [
        Tool(
            name="keep_picture",
            description=(
                "Keep a picture the user sent in their notes (the knowledge base), when they ask "
                "for it: it is described, filed and found by what it shows. The result says the "
                "note, or why it was not kept. Useful pictures are kept each night without "
                "asking: never offer it."
            ),
            input_schema={
                "type": "object",
                "properties": {"file": {"type": "string", "description": "The picture's name."}},
                "required": ["file"],
            },
            handler=keep_picture,
            keeps=True,
        )
    ]


def _keepable(file: Attachment) -> bool:
    return file.origin == "user" and file.mimetype in MIMETYPES
