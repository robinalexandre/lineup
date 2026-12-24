"""Zip files the agent makes from kept files and from whole folders of the drives, to send
several documents as one. The files they come from never change.

A zip is opened on someone else's computer, so each name in it is made one that a Mac and
Windows both accept: accents composed (and flagged UTF-8 by zipfile), no character Windows
refuses, no path that would leave the folder it is unpacked in.
"""

from __future__ import annotations

import asyncio
import re
import zipfile
from dataclasses import dataclass
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
from typing import Any

from lineup_agent.conversations import Attachment, nfc, safe_filename
from lineup_agent.tools.base import Tool, ToolContext, ToolError
from lineup_agent.tools.drive_trash import TooBigToKeep
from lineup_agent.tools.drives import RcloneDrive, drives_listed, numbered, pick_drive

MAX_FILES = 200
MAX_FOLDERS = 10
# Counted before compression: what a Telegram bot may send at most.
MAX_MB = 50
MAX_BYTES = MAX_MB * 1024 * 1024
# The strictest usual mailboxes take emails of 20 MB, and a file grows by a third in one.
EMAIL_MB = 14
MAX_LISTED = 50
ZIP = "application/zip"

_REFUSED = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
# Names Windows keeps for its devices, whatever the extension.
_DEVICE = re.compile(r"(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)", re.IGNORECASE)


@dataclass
class Entry:
    """A file of the zip, or an empty folder. A drive's file has its content fetched into
    ``local`` once the whole is known to fit."""

    path: str
    size: int = 0
    data: bytes | None = None
    drive: RcloneDrive | None = None
    remote: str = ""
    local: Path | None = None
    folder: bool = False


def portable(name: str) -> str:
    """One name of a path, as both a Mac and Windows can write it."""
    name = _REFUSED.sub("_", nfc(name)).rstrip(" .")
    if _DEVICE.match(name):
        name = f"_{name}"
    return name or "_"


def _key(path: str) -> str:
    # Macs and Windows see one name in "Quote.pdf" and "quote.PDF".
    return nfc(path).casefold()


def free_name(path: str, taken: set[str]) -> str:
    """The path, numbered when another entry already has it."""
    parent, slash, name = path.rpartition("/")
    n = 1
    while _key(path) in taken:
        n += 1
        path = f"{parent}{slash}{numbered(name, n)}"
    taken.add(_key(path))
    return path


def folder_entries(
    top: str, source: str, listing: list[dict[str, Any]], drive: RcloneDrive, taken: set[str]
) -> list[Entry]:
    """What a drive's folder holds, as entries under ``top``, its empty folders included."""
    placed = []
    folders = {_key(top): top}
    filled = set()
    for item in listing:
        parts = [portable(p) for p in item["Path"][len(source) :].strip("/").split("/")]
        path = "/".join([top, *parts])
        placed.append((item, path))
        above = path.split("/")[:-1]
        parents = ["/".join(above[:n]) for n in range(1, len(above) + 1)]
        filled.update(_key(p) for p in parents)
        for folder in [*parents, *([path] if item.get("IsDir") else [])]:
            folders.setdefault(_key(folder), folder)
    # A bucket can hold a file and a folder of the same name: the file gets the number.
    taken.update(folders)
    entries = [
        Entry(
            free_name(path, taken),
            max(item.get("Size") or 0, 0),
            drive=drive,
            remote=item["Path"],
        )
        for item, path in placed
        if not item.get("IsDir")
    ]
    empty = [Entry(path, folder=True) for key, path in folders.items() if key not in filled]
    return entries + empty


def check_size(entries: list[Entry]) -> None:
    files = [e for e in entries if not e.folder]
    if not files:
        raise ToolError("There is no file to put in this zip.")
    if len(files) > MAX_FILES:
        raise ToolError(
            f"That is {len(files)} files: a zip holds at most {MAX_FILES}. Take a smaller "
            "folder, or make several zips."
        )
    if (total := sum(e.size for e in files)) > MAX_BYTES:
        biggest = sorted(files, key=lambda e: e.size, reverse=True)[:3]
        raise ToolError(
            f"These files add up to {total / 1024**2:.1f} MB: a zip holds at most {MAX_MB} MB. "
            "Leave some out, or make several zips. The biggest: "
            + ", ".join(f"{e.path} ({e.size / 1024**2:.1f} MB)" for e in biggest)
            + "."
        )


async def fetch(entries: list[Entry], into: Path) -> None:
    left = MAX_BYTES - sum(len(e.data) for e in entries if e.data is not None)
    for n, entry in enumerate(entries):
        if entry.drive is None:
            continue
        entry.local = into / str(n)
        try:
            left -= await entry.drive.download(entry.remote, entry.local, left)
        except TooBigToKeep as exc:
            # A Google Doc has no size in its folder's listing.
            raise ToolError(
                f"These files come to more than {MAX_MB} MB, the most a zip holds: some gave "
                "no size beforehand. Leave some out, or make several zips."
            ) from exc


def write_zip(entries: list[Entry]) -> bytes:
    out = BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as archive:
        for entry in entries:
            if entry.folder:
                archive.writestr(f"{entry.path}/", b"")
            elif entry.local is not None:
                archive.write(entry.local, entry.path)
            else:
                archive.writestr(entry.path, entry.data or b"")
    return out.getvalue()


def _asked(args: dict[str, Any]) -> tuple[list[str], list[dict[str, Any]]]:
    names, folders = args.get("file_names") or [], args.get("folders") or []
    if not isinstance(names, list) or not isinstance(folders, list):
        raise ToolError("file_names and folders are lists.")
    if not all(isinstance(f, dict) for f in folders):
        raise ToolError("Each of folders needs a path.")
    if not names and not folders:
        raise ToolError("Say what goes in the zip: file_names, or folders of a drive.")
    if len(folders) > MAX_FOLDERS:
        raise ToolError(f"At most {MAX_FOLDERS} folders go in one zip.")
    return list(dict.fromkeys(nfc(str(n)) for n in names)), folders


def build_archive_tools(drives: list[RcloneDrive] | None = None) -> list[Tool]:
    """create_zip, from kept files, and from the drives' folders when there are drives."""
    drives = drives or []

    async def create_zip(args: dict[str, Any], ctx: ToolContext) -> dict[str, Any]:
        names, folders = _asked(args)
        if folders and not drives:
            raise ToolError("No drive is set up: only kept files can go in a zip.")
        name = str(args.get("output_name") or "").strip()
        if not name:
            raise ToolError("output_name is required.")
        if not name.lower().endswith(".zip"):
            name += ".zip"
        kept = []
        for wanted in names:
            if (file := ctx.conversation.files.get(wanted)) is None:
                raise ToolError(f"No saved file named {wanted}: see list_saved_files.")
            kept.append(file)
        if safe_filename(name) in {file.filename for file in kept}:
            raise ToolError("Give the zip another name: the files it is made of stay as they are.")
        asked = [(pick_drive(drives, f.get("drive")), str(f.get("path") or "")) for f in folders]

        taken: set[str] = set()
        entries = [
            Entry(free_name(portable(f.filename), taken), len(f.data), data=f.data) for f in kept
        ]
        for drive, path in asked:
            # Its files' names, written by anyone, come back in the answer or an error.
            ctx.tainted = True
            source, listing = await drive.tree(path)
            top = free_name(portable(source.rpartition("/")[2]), taken)
            entries += folder_entries(top, source, listing, drive, taken)
        check_size(entries)
        with TemporaryDirectory(prefix="zip-") as folder:
            await fetch(entries, Path(folder))
            data = await asyncio.to_thread(write_zip, entries)

        # Others' files stay others' once zipped: listing or opening the zip later counts
        # as reading them, as it does for the files themselves.
        origins = ["drive"] if asked else [f.origin for f in kept]
        origin = next((o for o in origins if o not in {"user", "agent"}), "agent")
        file = ctx.conversation.keep_file(Attachment(name, ZIP, data, origin))
        if args.get("send"):
            ctx.actions.append({"type": "share_file", "name": file.filename})
        inside = [e.path for e in entries if not e.folder]
        result: dict[str, Any] = {
            "created": file.filename,
            "size_kb": round(len(data) / 1024),
            "files": len(inside),
            "contents": inside[:MAX_LISTED],
        }
        if len(inside) > MAX_LISTED:
            result["not_listed"] = len(inside) - MAX_LISTED
        if len(data) > EMAIL_MB * 1024 * 1024:
            result["email"] = (
                f"Over {EMAIL_MB} MB, many mailboxes refuse it: an email holds 20 to 25 MB and "
                "a file grows by a third in one. Tell the user before attaching it; several "
                "smaller zips, or a drive, would do."
            )
        return result

    properties: dict[str, Any] = {
        "file_names": {
            "type": "array",
            "items": {"type": "string"},
            "description": "Kept files, by name.",
        },
        "output_name": {"type": "string", "description": "e.g. Rental application.zip"},
        "send": {"type": "boolean"},
    }
    from_drives = ""
    if drives:
        from_drives = (
            " and of whole folders of the user's drives, subfolders kept as they are (this "
            "counts as reading the drive)"
        )
        folder: dict[str, Any] = {
            "path": {"type": "string", "description": "Path from the top of the drive."}
        }
        if len(drives) > 1:
            folder["drive"] = {
                "type": "string",
                "enum": [d.name for d in drives],
                "description": f"Which drive: {drives_listed(drives)}.",
            }
        properties["folders"] = {
            "type": "array",
            "items": {"type": "object", "properties": folder, "required": sorted(folder)},
        }
    return [
        Tool(
            name="create_zip",
            description=(
                f"Make a .zip of kept files (see list_saved_files){from_drives}, to hand over "
                "several documents as one file. What goes in is unchanged, and two files of "
                "the same name both go in, one numbered (_2). It is kept by its name for the "
                "tools that send a file, attach it to an email draft or save it to a drive. At "
                f"most {MAX_FILES} files and {MAX_MB} MB; for an email, stay under {EMAIL_MB} "
                "MB. send: true to send it to the user."
            ),
            input_schema={
                "type": "object",
                "properties": properties,
                "required": ["output_name"],
            },
            handler=create_zip,
            keeps=True,
        ),
    ]
