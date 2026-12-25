"""The pictures sent to the assistant, kept in the knowledge base (picture_notes.py)."""

import asyncio
import json
from datetime import datetime, time
from io import BytesIO
from zoneinfo import ZoneInfo

import httpx
import pytest
from conftest import FakeLLM, text_response
from PIL import Image

from lineup_agent.agent import Agent
from lineup_agent.config import Settings
from lineup_agent.conversations import Attachment, Conversation
from lineup_agent.hub_features import BY_NAME
from lineup_agent.kb_store import NotesStore
from lineup_agent.main import build_picture_keeper
from lineup_agent.picture_notes import (
    MAX_BYTES,
    PictureInbox,
    PictureKeeper,
    PictureRunner,
    build_picture_tools,
    pictures_repo,
    prepared,
)
from lineup_agent.prompts import PromptConfig
from lineup_agent.tools.base import ToolContext, ToolError, ToolRegistry

TZ = "Europe/Paris"
NIGHT = datetime(2026, 10, 23, 4, 30, tzinfo=ZoneInfo(TZ))
NOTE = (
    "---\nname: boiler\ntitle: The boiler\ntype: fact\ntrust: user\n---\n\nIt is in the cellar.\n"
)


def picture(color="red", kind="JPEG", size=(80, 40), **options) -> bytes:
    out = BytesIO()
    Image.new("RGB", size, color).save(out, kind, **options)
    return out.getvalue()


def photo(color="red", name="label.jpg", **more) -> Attachment:
    return Attachment(name, "image/jpeg", picture(color), **more)


def seen(number=1, **more) -> dict:
    return {
        "picture": number,
        "action": "create",
        "name": f"label-{number}",
        "title": "The boiler's label",
        "body": "The label of the boiler, with its model.",
        "visible_text": "Model B-12",
        "type": "reference",
        "trust": "agent",
        "topics": ["home"],
        "links": [],
        **more,
    }


class Eyes:
    """kb's runner, answering what the test gives it."""

    def __init__(self, *answers):
        self.answers = list(answers)
        self.calls = []

    def __call__(self, system, material, shown=()):
        self.calls.append((system, material, list(shown)))
        answer = self.answers.pop(0) if self.answers else []
        if isinstance(answer, Exception):
            raise answer
        return json.dumps(answer)


@pytest.fixture
def store(tmp_path) -> NotesStore:
    store = NotesStore(tmp_path / "store").ensure()
    store.write({"knowledge/boiler.md": NOTE}, "add")
    return store


def keeper(tmp_path, notes, eyes, **options) -> PictureKeeper:
    inbox = PictureInbox(tmp_path / "inbox", TZ)
    done = tmp_path / "done.json"
    return PictureKeeper(inbox, notes, lambda: eyes, time(4, 15), TZ, done, **options)


def blob(store: NotesStore, path: str) -> str:
    return store.paths("knowledge")[path]


# --- What is set aside ------------------------------------------------------------------


def test_a_picture_loses_its_metadata_and_stands_upright():
    exif = Image.Exif()
    exif[0x0112] = 6  # Turned a quarter
    exif[0x010F] = "Phone"
    exif.get_ifd(0x8825)[1] = "N"
    data, suffix = prepared(picture(exif=exif))
    with Image.open(BytesIO(data)) as kept:
        assert suffix == ".jpg" and kept.size == (40, 80) and not dict(kept.getexif())
        assert b"Phone" not in data


def test_a_heavy_picture_is_made_lighter_and_a_broken_one_refused():
    noise = Image.effect_noise((2400, 2400), 100).convert("RGB")
    out = BytesIO()
    noise.save(out, "PNG")
    assert len(out.getvalue()) > MAX_BYTES
    data, suffix = prepared(out.getvalue())
    assert len(data) <= MAX_BYTES and suffix == ".jpg"
    assert prepared(b"not a picture") is None
    assert prepared(picture()[:60]) is None


def test_what_is_transparent_stays_so_in_a_png():
    out = BytesIO()
    Image.new("RGBA", (10, 10), (0, 0, 0, 0)).save(out, "PNG")
    data, suffix = prepared(out.getvalue())
    with Image.open(BytesIO(data)) as kept:
        assert suffix == ".png" and kept.convert("RGBA").getpixel((0, 0))[3] == 0


def test_only_the_users_pictures_are_set_aside_and_once(tmp_path):
    inbox = PictureInbox(tmp_path / "inbox", TZ)
    assert inbox.add(Attachment("a.pdf", "application/pdf", b"%PDF")) is None
    assert inbox.add(photo(origin="mail")) is None
    inbox.add(photo(), "the label")
    inbox.add(photo(name="again.jpg"), "again", asked=True)
    [sent] = inbox.waiting()
    assert sent.words == "the label" and sent.asked
    assert sent.path.stat().st_mode & 0o077 == 0
    inbox.clear()
    assert inbox.waiting() == [] and not list((tmp_path / "inbox").iterdir())


# --- The night --------------------------------------------------------------------------


async def test_the_night_keeps_the_useful_ones_and_drops_the_rest(tmp_path, store):
    pytest.importorskip("kb.look")
    eyes = Eyes([seen(1), seen(2, action="merge", name="boiler"), seen(3, action="skip")])
    keep = keeper(tmp_path, store, eyes)
    for color in ("red", "green", "blue"):
        keep.sent([photo(color)], f"the {color} one")

    await keep.check_once(NIGHT.replace(hour=3))
    assert not eyes.calls, "not before the hour"
    await keep.check_once(NIGHT)
    [(system, material, shown)] = eyes.calls
    assert "personal assistant in a chat" in system and "the green one" in material
    assert len(shown) == 3

    files = store.paths("knowledge")
    assert set(files) == {
        "knowledge/boiler.md",
        "knowledge/label-1.md",
        "knowledge/media/boiler.jpg",
        "knowledge/media/label-1.jpg",
        "knowledge/.curator/2026-10-23-chat-pictures.md",
    }
    assert "media/label-1.jpg" in store.read("knowledge/label-1.md")
    assert "Model B-12" in store.read("knowledge/label-1.md")
    boiler = store.read("knowledge/boiler.md")
    assert "It is in the cellar." in boiler and "media/boiler.jpg" in boiler
    assert files["knowledge/media/boiler.jpg"] in {
        store.blob_sha("x", prepared(photo(c).data)[0]) for c in ("red", "green", "blue")
    }
    assert keep.inbox.waiting() == []

    await keep.check_once(NIGHT.replace(hour=5))
    assert len(eyes.calls) == 1, "once a night"


async def test_there_is_no_limit_on_how_many(tmp_path, store):
    pytest.importorskip("kb.look")
    calls = []

    def all_of_them(system, material, shown=()):
        calls.append(len(shown))
        told = range(1, len(shown) + 1)
        return json.dumps(
            [seen(n, name=f"n{len(calls)}-{n}", title=f"T{len(calls)} {n}") for n in told]
        )

    keep = keeper(tmp_path, store, all_of_them)
    keep.sent([photo((i * 6, 255 - i * 6, i)) for i in range(40)], "")
    await keep.check_once(NIGHT)
    assert sum(calls) == 40
    assert len([p for p in store.paths("knowledge/media")]) == 40


async def test_a_failed_night_is_tried_again_then_given_up(tmp_path, store):
    pytest.importorskip("kb.look")
    down = RuntimeError("no network")
    keep = keeper(tmp_path, store, Eyes(down, down, down))
    keep.sent([photo()], "")
    for day, left in ((23, 1), (24, 1), (25, 0)):
        await keep.check_once(NIGHT.replace(day=day))
        assert len(keep.inbox.waiting()) == left
    assert set(store.paths("knowledge")) == {"knowledge/boiler.md"}


async def test_a_picture_already_kept_is_not_looked_at_again(tmp_path, store):
    pytest.importorskip("kb.look")
    eyes = Eyes([seen(1)])
    keep = keeper(tmp_path, store, eyes)
    keep.sent([photo()], "")
    await keep.check_once(NIGHT)
    keep.sent([photo()], "")
    await keep.check_once(NIGHT.replace(day=24))
    assert len(eyes.calls) == 1 and keep.inbox.waiting() == []


async def test_a_new_picture_never_takes_the_name_of_another(tmp_path, store):
    pytest.importorskip("kb.look")
    store.write({"knowledge/media/label-1.jpg": b"another"}, "add")
    before = blob(store, "knowledge/media/label-1.jpg")
    keep = keeper(tmp_path, store, Eyes([seen(1)]))
    keep.sent([photo()], "")
    await keep.check_once(NIGHT)
    assert blob(store, "knowledge/media/label-1.jpg") == before
    assert "media/label-1-2.jpg" in store.read("knowledge/label-1.md")


async def test_a_note_that_shows_a_key_is_not_written(tmp_path, store):
    pytest.importorskip("kb.look")
    keep = keeper(tmp_path, store, Eyes([seen(1), seen(2, name="other", title="Other")]))
    keep.sent([photo("red"), photo("blue")], "")
    import lineup_agent.picture_notes as module

    def holds(text):
        return "name: label-1" in text

    with pytest.MonkeyPatch.context() as patch:
        patch.setattr(module, "holds_secret", holds)
        await keep.check_once(NIGHT)
    files = set(store.paths("knowledge"))
    assert "knowledge/other.md" in files and "knowledge/label-1.md" not in files
    assert "knowledge/media/label-1.jpg" not in files


async def test_nothing_goes_to_notes_anyone_can_read(tmp_path, store):
    eyes = Eyes([seen(1)])

    async def public() -> bool:
        return False

    keep = keeper(tmp_path, store, eyes, allowed=public)
    keep.sent([photo()], "")
    await keep.check_once(NIGHT)
    assert not eyes.calls and set(store.paths("knowledge")) == {"knowledge/boiler.md"}


async def test_a_forwarded_picture_is_someone_elses(tmp_path, store):
    pytest.importorskip("kb.look")
    eyes = Eyes([seen(1)])
    keep = keeper(tmp_path, store, eyes)
    keep.sent([photo()], "", forwarded=True)
    await keep.check_once(NIGHT)
    assert "someone else" in eyes.calls[0][1]
    assert "trust: third-party" in store.read("knowledge/label-1.md")


# --- Asked for --------------------------------------------------------------------------


async def test_keep_picture_files_it_at_once_or_says_why_not(tmp_path, store):
    pytest.importorskip("kb.look")
    refused = {"picture": 1, "action": "refuse", "why": "a payment card"}
    eyes = Eyes([seen(1)], [refused], RuntimeError("no network"))
    keep = keeper(tmp_path, store, eyes)
    [tool] = build_picture_tools(keep)
    ctx = ToolContext(Conversation(id="chat"))
    ctx.own_words = "Keep the boiler's label"
    for name, color in (("label.jpg", "red"), ("card.jpg", "blue"), ("late.jpg", "green")):
        ctx.conversation.add_file(photo(color, name))
    ctx.conversation.add_file(photo("white", "mail.jpg", origin="mail"))

    kept = await tool.handler({"file": "label.jpg"}, ctx)
    assert kept["status"] == "kept" and "The boiler's label" in kept["note"]
    assert "asked to keep it" in eyes.calls[0][1] and "Keep the boiler" in eyes.calls[0][1]
    assert await tool.handler({"file": "label.jpg"}, ctx) == {"status": "already in the notes"}
    no = await tool.handler({"file": "card.jpg"}, ctx)
    assert no["status"] == "not kept" and "a payment card" in no["why"]
    later = await tool.handler({"file": "late.jpg"}, ctx)
    assert "tonight" in later["status"] and len(keep.inbox.waiting()) == 1
    with pytest.raises(ToolError, match="Only a JPEG"):
        await tool.handler({"file": "mail.jpg"}, ctx)
    with pytest.raises(ToolError, match="Pictures sent: label.jpg"):
        await tool.handler({"file": "nope.jpg"}, ctx)
    assert tool.writes and build_picture_tools(None) == []


# --- From a message ---------------------------------------------------------------------


@pytest.mark.parametrize(
    ("options", "count"),
    [({}, 1), ({"scheduled": True}, 0), ({"locked": True}, 0), ({"quoted": "forwarded"}, 1)],
)
async def test_the_pictures_of_a_message_are_set_aside(tmp_path, store, options, count):
    keep = keeper(tmp_path, store, Eyes())
    agent = Agent(
        FakeLLM([text_response("A label.")]),
        ToolRegistry(),
        PromptConfig("Nova", "en", timezone=TZ),
        model="m",
        max_tokens=100,
        max_tool_iterations=2,
        max_history_messages=10,
        pictures=keep,
    )
    await agent.ask(
        Conversation(id="chat"), "What is it?", display="chat", files=[photo()], **options
    )
    waiting = keep.inbox.waiting()
    assert len(waiting) == count
    assert all(sent.forwarded == (options.get("quoted") == "forwarded") for sent in waiting)


# --- The model --------------------------------------------------------------------------


async def test_the_api_sees_the_pictures_and_the_plan_reads_them_as_files():
    media = pytest.importorskip("kb.media")
    shown = [("Picture 1:", [media.Picture("image/jpeg", b"one")])]
    llm = FakeLLM([text_response("[]")])
    runner = PictureRunner(llm, None, "some-model", asyncio.get_running_loop())
    assert await asyncio.to_thread(runner, "You look.", "Known.", shown) == "[]"
    [call] = llm.requests
    kinds = [block["type"] for block in call["messages"][0]["content"]]
    assert call["model"] == "some-model" and kinds == ["text", "image", "text"]

    class Plan:
        available = True

        async def complete(self, system, text, *, builtin, files, max_turns):
            assert builtin == ["Read"] and files == {"picture-1.jpeg": b"one"} and max_turns > 1
            assert text.endswith("Known.") and system == "You look."
            return "[1]"

    runner = PictureRunner(FakeLLM([]), Plan(), "m", asyncio.get_running_loop())
    assert await asyncio.to_thread(runner, "You look.", "Known.", shown) == "[1]"


def test_the_repository_is_one_the_assistant_already_writes_to():
    def repo(**given):
        return pictures_repo(
            Settings(_env_file=None, agent_api_token="t" * 32, llm_api_key="k", **given)
        )

    assert repo() is None
    assert repo(kb_repo="sam/notes") is None
    assert repo(kb_repo="sam/notes", notes_repo="sam/notes") == "sam/notes"
    assert repo(kb_repo="sam/notes", review_lessons_repo="sam/other") == "sam/other"


GITHUB = {"github_token": "t", "notes_repo": "sam/notes"}


def folder_settings(tmp_path, **given) -> Settings:
    """The settings of compose/kb.yml with compose/syncthing.yml: kb reads the folder, and
    the store on this server is there but unread."""
    return Settings(
        _env_file=None,
        agent_api_token="t" * 32,
        llm_api_key="k",
        data_dir=str(tmp_path / "data"),
        kb_url="http://kb:8800",
        **{
            "notes_dir": str(tmp_path / "notes"),
            "notes_write": True,
            "kb_store_dir": str(tmp_path / "kb-store"),
            **given,
        },
    )


@pytest.mark.parametrize(
    ("given", "encrypted", "public", "kept"),
    [
        ({}, True, False, True),
        ({}, False, False, False),
        ({"notes_dir_private": True}, False, False, True),
        (GITHUB, True, True, True),
        (GITHUB, False, True, False),
        (GITHUB, False, False, True),
        ({**GITHUB, "kb_store_dir": ""}, True, True, True),
    ],
)
async def test_the_notes_folder_kb_reads_gets_the_pictures(
    tmp_path, given, encrypted, public, kept
):
    pytest.importorskip("kb.look")
    root = tmp_path / "notes"
    (root / "knowledge").mkdir(parents=True)
    (root / "knowledge/boiler.md").write_text(NOTE)
    if encrypted:
        (root / ".gitattributes").write_text("knowledge/** filter=git-crypt diff=git-crypt\n")
    settings = folder_settings(tmp_path, **given)
    feature = BY_NAME["kb_pictures"]
    assert feature.requires(settings) and feature.runs(settings)

    def github(request):
        return httpx.Response(200, json={"private": not public})

    async with httpx.AsyncClient(transport=httpx.MockTransport(github)) as http:
        keep = build_picture_keeper(settings, http, FakeLLM([text_response(json.dumps([seen(1)]))]))
        keep.sent([photo()], "the label")
        await keep.check_once(NIGHT)
    assert (root / "knowledge/label-1.md").exists() == kept
    assert (root / "knowledge/media/label-1.jpg").exists() == kept
    assert not (tmp_path / "kb-store").exists()


async def test_a_folder_the_assistant_only_reads_gets_no_picture(tmp_path):
    settings = folder_settings(tmp_path, notes_write=False)
    assert not BY_NAME["kb_pictures"].requires(settings)
    async with httpx.AsyncClient() as http:
        assert build_picture_keeper(settings, http, FakeLLM([])) is None
