import base64
import email
import json
import unicodedata
import zipfile
from email.policy import default as default_policy
from io import BytesIO
from urllib.parse import unquote

import httpx
import pytest
import respx

from lineup_agent.agent import file_blocks
from lineup_agent.conversations import Attachment
from lineup_agent.mail_send import email_card
from lineup_agent.telegram import TelegramApi
from lineup_agent.tools import (
    RcloneDrive,
    ToolError,
    ToolRegistry,
    archives,
    build_archive_tools,
    build_document_tools,
    build_draft_tools,
    build_drive_tools,
)
from lineup_agent.tools.archives import portable
from lineup_agent.tools.proposals import build_proposal_tools
from lineup_agent.whatsapp import Waha

URL = "http://drive.test:5572"
MB = 1024 * 1024
NFD_CAFE = unicodedata.normalize("NFD", "Café")


def keep(ctx, name: str, data: bytes = b"data", origin: str = "user") -> Attachment:
    file = Attachment(name, "application/pdf", data, origin)
    ctx.conversation.files[file.filename] = file
    return file


def drive(http, name="docs", **kwargs) -> RcloneDrive:
    return RcloneDrive(http, URL, "agent", "pw", name, f"{name}:", **kwargs)


def zip_tool(*drives):
    return build_archive_tools(list(drives))[0]


def opened(ctx, name: str) -> dict[str, bytes]:
    with zipfile.ZipFile(BytesIO(ctx.conversation.files[name].data)) as archive:
        assert archive.testzip() is None
        return {info.filename: archive.read(info) for info in archive.infolist()}


def file(path, size=4):
    return {"Path": path, "Name": path.rsplit("/", 1)[-1], "IsDir": False, "Size": size}


def folder(path):
    return {"Path": path, "Name": path.rsplit("/", 1)[-1], "IsDir": True}


def drive_holding(top, *items):
    """A drive whose folder ``top`` holds these; each file's content is its own path."""

    def stat(request):
        asked = json.loads(request.content)["remote"]
        return httpx.Response(200, json={"item": folder(top) if asked == top else None})

    def listing(request):
        asked = json.loads(request.content)
        found = items if asked["remote"] == top else [folder(top)]
        return httpx.Response(200, json={"list": list(found)})

    def content(request):
        return httpx.Response(200, content=unquote(request.url.path).split("]/", 1)[1].encode())

    respx.post(f"{URL}/operations/stat").mock(side_effect=stat)
    listed = respx.post(f"{URL}/operations/list").mock(side_effect=listing)
    read = respx.get(url__startswith=f"{URL}/[").mock(side_effect=content)
    return listed, read


async def test_kept_files_go_into_a_zip_named_by_the_call(ctx):
    original = keep(ctx, "ID card.pdf", b"id" * 500)
    keep(ctx, "Payslip.pdf", b"pay", origin="agent")

    result = await zip_tool().handler(
        {
            "file_names": ["ID card.pdf", "Payslip.pdf", "ID card.pdf"],
            "output_name": "Dossier été",
            "send": True,
        },
        ctx,
    )

    assert result == {
        "created": "Dossier été.zip",
        "size_kb": 0,
        "files": 2,
        "contents": ["ID card.pdf", "Payslip.pdf"],
    }
    made = ctx.conversation.files["Dossier été.zip"]
    assert (made.mimetype, made.origin) == ("application/zip", "agent")
    assert opened(ctx, "Dossier été.zip") == {"ID card.pdf": b"id" * 500, "Payslip.pdf": b"pay"}
    assert ctx.conversation.files["ID card.pdf"] is original
    assert ctx.actions == [{"type": "share_file", "name": "Dossier été.zip"}]
    assert not ctx.tainted  # the user's and the agent's own files: nothing of others' read


async def test_accents_are_composed_and_flagged_utf8(ctx):
    keep(ctx, f"{NFD_CAFE} reçu.pdf")

    await zip_tool().handler({"file_names": ["Café reçu.pdf"], "output_name": "a.zip"}, ctx)

    with zipfile.ZipFile(BytesIO(ctx.conversation.files["a.zip"].data)) as archive:
        (info,) = archive.infolist()
    assert info.filename == "Café reçu.pdf"
    assert info.flag_bits & 0x800


def test_a_name_is_made_one_that_windows_accepts():
    assert portable("Quote 12:30?.pdf") == "Quote 12_30_.pdf"
    assert portable("Draft. ") == "Draft"
    assert portable("con.txt") == "_con.txt"
    assert portable("Contract.pdf") == "Contract.pdf"
    assert portable("..") == portable("") == "_"
    assert portable("..\\..\\x") == ".._.._x"


async def test_files_of_the_same_name_both_go_in(ctx):
    keep(ctx, "Quote.pdf", b"one")
    keep(ctx, "quote.PDF", b"two")

    result = await zip_tool().handler(
        {"file_names": ["Quote.pdf", "quote.PDF"], "output_name": "Quotes"}, ctx
    )

    assert result["contents"] == ["Quote.pdf", "quote_2.PDF"]
    assert opened(ctx, "Quotes.zip") == {"Quote.pdf": b"one", "quote_2.PDF": b"two"}


@respx.mock
async def test_a_drive_folder_goes_in_with_its_subfolders(ctx):
    top = f"Documents/{NFD_CAFE}"
    listed, _ = drive_holding(
        top,
        folder(f"{top}/2026"),
        folder(f"{top}/2026/Plans"),
        folder(f"{top}/Empty"),
        file(f"{top}/Lease.pdf"),
        file(f"{top}/2026/Lease.pdf"),
        # A service's own document gives no size.
        file(f"{top}/2026/Plans/Site.docx", -1),
    )
    keep(ctx, "Cover letter.pdf", b"hello")
    async with httpx.AsyncClient() as http:
        result = await zip_tool(drive(http)).handler(
            {
                "file_names": ["Cover letter.pdf"],
                "folders": [{"path": top}],
                "output_name": "Papers",
            },
            ctx,
        )

    assert result["files"] == 4
    assert opened(ctx, "Papers.zip") == {
        "Cover letter.pdf": b"hello",
        "Café/Lease.pdf": f"{top}/Lease.pdf".encode(),
        "Café/2026/Lease.pdf": f"{top}/2026/Lease.pdf".encode(),
        "Café/2026/Plans/Site.docx": f"{top}/2026/Plans/Site.docx".encode(),
        "Café/Empty/": b"",
    }
    assert json.loads(listed.calls[-1].request.content)["opt"]["recurse"] is True
    # The drive's content is others': the rest of the request is held back, and the zip
    # stays theirs for later ones.
    assert ctx.private_read
    assert ctx.conversation.files["Papers.zip"].origin == "drive"


@respx.mock
async def test_names_in_a_drive_never_overwrite_each_other(ctx):
    drive_holding(
        "Mix",
        file("Mix/a:b.txt"),
        file("Mix/a?b.txt"),
        # A bucket can hold both a file and a folder called notes.
        file("Mix/notes"),
        file("Mix/notes/x.txt"),
    )
    async with httpx.AsyncClient() as http:
        docs, nas = drive(http), drive(http, "nas", label="Home NAS")
        result = await zip_tool(docs, nas).handler(
            {
                "folders": [{"drive": "docs", "path": "Mix"}, {"drive": "Home NAS", "path": "Mix"}],
                "output_name": "Mix",
            },
            ctx,
        )

    one = ["a_b.txt", "a_b_2.txt", "notes_2", "notes/x.txt"]
    assert result["contents"] == [f"Mix/{n}" for n in one] + [f"Mix_2/{n}" for n in one]
    assert set(opened(ctx, "Mix.zip")) == set(result["contents"])


@respx.mock
async def test_a_path_never_leaves_the_shared_folders(ctx):
    listed, read = drive_holding("Mix", file("Mix/a.txt"))
    async with httpx.AsyncClient() as http:
        run = zip_tool(drive(http)).handler
        for path, refusal in (
            ("../secret", "can't go up"),
            ("Mix/../../secret", "can't go up"),
            ("", "top of the drive"),
            ("Nowhere", "not a folder"),
        ):
            with pytest.raises(ToolError, match=refusal):
                await run({"folders": [{"path": path}], "output_name": "o"}, ctx)
        with pytest.raises(ToolError, match="No drive named other"):
            await run({"folders": [{"drive": "other", "path": "Mix"}], "output_name": "o"}, ctx)

        drive_holding("Odd", file("Odd/a.txt"), file("Odd/../[nas:]/secret.txt"))
        with pytest.raises(ToolError, match="Odd file name"):
            await run({"folders": [{"path": "Odd"}], "output_name": "o"}, ctx)

    assert not read.called
    assert ctx.conversation.files == {}


@respx.mock
async def test_too_much_is_refused_before_anything_is_downloaded(ctx):
    _, read = drive_holding("Big", file("Big/film.mov", 48 * MB), file("Big/a.pdf", 3 * MB))
    async with httpx.AsyncClient() as http:
        run = zip_tool(drive(http)).handler
        with pytest.raises(ToolError, match=r"51\.0 MB.*at most 50 MB.*Big/film\.mov \(48\.0 MB"):
            await run({"folders": [{"path": "Big"}], "output_name": "o"}, ctx)
        drive_holding("Many", *(file(f"Many/{n}.txt") for n in range(201)))
        with pytest.raises(ToolError, match="201 files.*at most 200"):
            await run({"folders": [{"path": "Many"}], "output_name": "o"}, ctx)

    assert not read.called
    assert ctx.conversation.files == {}


@respx.mock
async def test_a_file_without_a_size_cant_pass_the_limit(ctx, monkeypatch):
    monkeypatch.setattr(archives, "MAX_BYTES", 20)
    drive_holding("Docs", file("Docs/a file of unknown size.docx", -1))
    async with httpx.AsyncClient() as http:
        with pytest.raises(ToolError, match="more than 50 MB.*no size"):
            await zip_tool(drive(http)).handler(
                {"folders": [{"path": "Docs"}], "output_name": "o"}, ctx
            )
    assert ctx.conversation.files == {}


async def test_a_zip_too_big_for_an_email_says_so(ctx, monkeypatch):
    keep(ctx, "a.pdf")
    make = zip_tool().handler
    small = await make({"file_names": ["a.pdf"], "output_name": "small"}, ctx)
    monkeypatch.setattr(archives, "EMAIL_MB", 0)
    big = await make({"file_names": ["a.pdf"], "output_name": "big"}, ctx)

    assert "email" not in small
    assert "many mailboxes refuse it" in big["email"]


async def test_a_long_list_of_contents_is_cut(ctx):
    names = [keep(ctx, f"{n}.txt").filename for n in range(60)]
    result = await zip_tool().handler({"file_names": names, "output_name": "o"}, ctx)
    assert (result["files"], len(result["contents"]), result["not_listed"]) == (60, 50, 10)


async def test_what_it_cant_make_is_refused(ctx):
    keep(ctx, "old.zip")
    run = zip_tool().handler
    for args, refusal in (
        ({"file_names": ["old.zip"]}, "output_name"),
        ({"output_name": "o"}, "what goes in the zip"),
        ({"file_names": ["nope.pdf"], "output_name": "o"}, "No saved file named nope.pdf"),
        ({"file_names": ["/etc/passwd"], "output_name": "o"}, "No saved file"),
        ({"file_names": ["old.zip"], "output_name": "old"}, "another name"),
        ({"file_names": "old.zip", "output_name": "o"}, "are lists"),
        ({"folders": ["Mix"], "output_name": "o"}, "needs a path"),
        ({"folders": [{"path": "Mix"}] * 11, "output_name": "o"}, "At most 10 folders"),
        ({"folders": [{"path": "Mix"}], "output_name": "o"}, "No drive is set up"),
    ):
        with pytest.raises(ToolError, match=refusal):
            await run(args, ctx)
    assert list(ctx.conversation.files) == ["old.zip"]


def test_folders_are_offered_only_with_drives():
    one, two = drive(None), drive(None, "nas")
    assert "folders" not in zip_tool().input_schema["properties"]
    item = zip_tool(one).input_schema["properties"]["folders"]["items"]
    assert item["required"] == ["path"]
    item = zip_tool(one, two).input_schema["properties"]["folders"]["items"]
    assert item["required"] == ["drive", "path"]
    assert item["properties"]["drive"]["enum"] == ["docs", "nas"]


@respx.mock
async def test_saving_the_zip_to_a_drive_waits_after_a_drive_was_read(ctx):
    drive_holding("Papers", file("Papers/a.txt"))
    upload = respx.post(f"{URL}/operations/uploadfile").mock(
        return_value=httpx.Response(200, json={})
    )
    save = {"file_name": "Papers.zip", "to_folder": "Papers"}
    async with httpx.AsyncClient() as http:
        docs = drive(http)
        registry = ToolRegistry([*build_archive_tools([docs]), *build_drive_tools([docs])])
        registry.extend(build_proposal_tools(registry))
        await registry.run(
            "create_zip", {"folders": [{"path": "Papers"}], "output_name": "Papers"}, ctx
        )
        parked = await registry.run("save_file_to_drive", save, ctx)
        assert parked["status"] == "waiting_for_the_user" and not upload.called

        ctx.conversation.mark_shown([1])
        ctx.conversation.turn += 1
        later = type(ctx)(conversation=ctx.conversation)
        await registry.run("run_proposals", {"numbers": [1]}, later)

    assert upload.call_count == 1
    assert b'filename="Papers.zip"' in upload.calls[0].request.content
    assert b"application/zip" in upload.calls[0].request.content


@respx.mock
async def test_a_zip_of_the_users_own_files_is_saved_to_a_drive_at_once(ctx):
    drive_holding("Papers")
    upload = respx.post(f"{URL}/operations/uploadfile").mock(
        return_value=httpx.Response(200, json={})
    )
    keep(ctx, "a.pdf")
    async with httpx.AsyncClient() as http:
        docs = drive(http)
        registry = ToolRegistry([*build_archive_tools([docs]), *build_drive_tools([docs])])
        await registry.run("create_zip", {"file_names": ["a.pdf"], "output_name": "o"}, ctx)
        saved = await registry.run(
            "save_file_to_drive", {"file_name": "o.zip", "to_folder": "Papers"}, ctx
        )
    assert saved == {"drive": "docs", "saved_to": "Papers/o.zip"} and upload.called


async def test_a_zip_of_others_files_still_counts_as_theirs_later(ctx):
    keep(ctx, "invoice.pdf", origin="email")
    await zip_tool().handler({"file_names": ["invoice.pdf"], "output_name": "o"}, ctx)
    assert ctx.conversation.files["o.zip"].origin == "email"

    tools = {t.name: t for t in build_document_tools()}
    later = type(ctx)(conversation=ctx.conversation)
    del ctx.conversation.files["invoice.pdf"]
    await tools["list_saved_files"].handler({}, later)
    assert later.tainted


async def test_a_zip_can_be_attached_to_a_draft_and_sent_in_the_chat(ctx):
    class Drafts:
        name, address = "Work", "work@example.com"
        saved: bytes = b""

        async def save_draft(self, message: bytes) -> None:
            self.saved = message

    keep(ctx, "a.pdf")
    await zip_tool().handler({"file_names": ["a.pdf"], "output_name": "Dossier été"}, ctx)
    data = ctx.conversation.files["Dossier été.zip"].data

    box = Drafts()
    draft = {t.name: t for t in build_draft_tools([box])}["save_email_draft"]  # type: ignore[list-item]
    await draft.handler(
        {
            "to": ["jo@example.com"],
            "subject": "Papers",
            "body": "Here they are.",
            "attachments": ["Dossier été.zip"],
        },
        ctx,
    )
    message = email.message_from_bytes(box.saved, policy=default_policy)
    (part,) = message.iter_attachments()
    assert (part.get_content_type(), part.get_filename()) == ("application/zip", "Dossier été.zip")
    assert part.get_content() == data
    (shown,) = email_card("Work", box.saved)["attachments"]
    assert shown == {"name": "Dossier été.zip", "type": "application/zip", "size": len(data)}

    send = {t.name: t for t in build_document_tools()}["send_saved_file"]
    await send.handler({"file_name": "Dossier été.zip"}, ctx)
    assert {"type": "share_file", "name": "Dossier été.zip"} in ctx.actions
    (block,) = file_blocks(ctx.conversation.files["Dossier été.zip"])
    assert "it can be attached" in block["text"]


@respx.mock
async def test_the_chats_send_a_zip_as_a_document():
    file = Attachment("Papers.zip", "application/zip", b"PK-data", "agent")
    whatsapp = respx.post("http://waha.test/api/sendFile").mock(
        return_value=httpx.Response(201, json={"id": "f1"})
    )
    telegram = respx.post(url__regex=r".*/sendDocument$").mock(
        return_value=httpx.Response(200, json={"ok": True, "result": {"message_id": 9}})
    )
    async with httpx.AsyncClient() as http:
        await Waha(http, "http://waha.test", "key", "me").send_file("chat", file, "Papers.zip")
        await TelegramApi(http, "123:token").send_file(1, file, "Papers.zip")

    assert json.loads(whatsapp.calls[0].request.content)["file"] == {
        "mimetype": "application/zip",
        "filename": "Papers.zip",
        "data": base64.b64encode(b"PK-data").decode(),
    }
    assert b"application/zip" in telegram.calls[0].request.content
