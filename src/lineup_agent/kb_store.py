"""The knowledge base's notes kept on this server (docs/knowledge.md, "Where the notes
are"): a git repository in a volume of its own, with its history and no remote needed.

compose/kb.yml (deploy/hostinger.yml too) mounts that volume in the agent at
``KB_STORE_DIR``, read and written, and in the kb container read-only. In it:

- ``notes.git``: a bare repository, made with a first commit at the agent's first start.
  The agent commits the notes it writes there (its memory as notes, tools/memory_notes.py)
  through dulwich, so its image needs no git. kb clones it (``file://``) and pulls it every
  few minutes, as it would a GitHub repository.
- ``kb-token``: the secret kb asks of every request, made at the first start unless
  ``KB_TOKEN`` is set; kb reads it there too.

With ``KB_REPO`` set, kb indexes that repository instead, as before this store existed, and
the agent writes nothing to ``notes.git``.

    python -m lineup_agent.kb_store export > notes.tar.gz     # the notes, as files
    python -m lineup_agent.kb_store push owner/repo           # the history, to a remote

``push`` copies the history to an empty repository, to move the notes there (then
``KB_REPO``). The assistant's memory notes are left out of every commit it sends: they hold
what memory.md holds, and only a folder the remote encrypts may get them
(docs/memory-notes.md). The folders left out are the one the agent's settings name
(MEMORY_NOTES_PATH, read as the agent reads it), every folder the memory's mirror ever
wrote to (recorded in ``notes.git/lineup-private-folders.json`` before its first write,
and named by its commits), and any given with ``--leave-out``. A history that still holds
one of the mirror's notes after that is not pushed at all.
"""

from __future__ import annotations

import argparse
import asyncio
import getpass
import hashlib
import io
import json
import logging
import os
import re
import secrets
import shutil
import sys
import tarfile
import tempfile
import threading
import time
from collections.abc import Iterable
from functools import lru_cache
from pathlib import Path
from typing import BinaryIO

from dulwich import porcelain
from dulwich.object_store import commit_tree_changes, iter_tree_contents, tree_lookup_path
from dulwich.objects import Blob, Commit, Tree
from dulwich.repo import Repo
from pydantic import ValidationError

from lineup_agent.config import Settings
from lineup_agent.tools.assistant_notes import AUTHOR, refuse_secrets
from lineup_agent.tools.base import ToolError
from lineup_agent.tools.memory import folder_name
from lineup_agent.tools.memory_notes import PREFIX as MIRROR_PREFIX
from lineup_agent.tools.memory_notes import SOURCE as MIRROR_SOURCE

log = logging.getLogger(__name__)

REPO = "notes.git"
TOKEN_FILE = "kb-token"  # noqa: S105 - the file's name, not a token
BRANCH = b"refs/heads/main"
# A ref of the store's own for the history ``push`` sends; kb's clone never fetches it.
EXPORT = b"refs/lineup/export"
# The memory's notes in the store when MEMORY_NOTES_PATH is empty. kb names a root after
# its last folder: "facts", which the hub serves as "assistant" (hub_kb.py). Not named
# after the assistant, so that compose/kb.yml can list it without knowing the name.
MEMORY_FOLDER = "assistant/facts"
# The folders the memory's mirror writes to, which ``push`` leaves out: kept inside the bare
# repository, so the hub's backup carries it and kb's clone never sees it.
PRIVATE_FILE = "lineup-private-folders.json"
# The message of a mirror's commit (tools/memory_notes.NotesMirror.sync, _commit_in).
MIRROR_COMMIT = re.compile(r"^chore\(sync\): mirror the \w+ in (.+) from \S+$")
# The folder of the user's own notes, as in a notes repository of claude-code-kit.
KNOWLEDGE_FOLDER = "knowledge"
MAX_ATTEMPTS = 5
FILE_MODE = 0o100644
README = """# Notes

The knowledge base's notes, kept on this server by Lineup (docs/knowledge.md).

- `knowledge/`: your own notes, one Markdown file each.
- `assistant/facts/`: what the assistant remembers, one note per fact, written again from
  its memory after each change (docs/memory-notes.md). Edit the memory, not these.

The kb service indexes this repository; nothing here leaves the server unless you push it
to a remote yourself (`python -m lineup_agent.kb_store push`).
"""


def blob_sha(data: bytes) -> str:
    """The sha git gives a file holding ``data``."""
    return hashlib.sha1(b"blob %d\0" % len(data) + data, usedforsecurity=False).hexdigest()


def _checked_path(path: str) -> bytes:
    if not path or any(part in ("", ".", "..") for part in path.split("/")):
        raise ToolError(f"Not a path of the notes: {path!r}")
    return path.encode()


def _exists(repo: Repo, tree: bytes, path: bytes) -> bool:
    try:
        tree_lookup_path(repo.__getitem__, tree, path)
    except KeyError:
        return False
    return True


def _empty_tree(repo: Repo) -> bytes:
    tree = Tree()
    repo.object_store.add_object(tree)
    return tree.id


def _signature(author: str) -> bytes:
    return f"{author} <{author}@localhost>".encode()


def _outermost(folders: Iterable[str]) -> list[str]:
    """The folders cleaned and sorted, without one inside another of them."""
    cleaned = sorted({f.strip("/") for f in folders if f.strip("/")})
    return [f for f in cleaned if not any(f.startswith(o + "/") for o in cleaned if o != f)]


def _mirror_note(name: str, data: bytes) -> bool:
    """Whether a file looks like one of the memory's notes, wherever it sits: its name and
    the ``source`` its front matter gives (tools/memory_notes.note_text)."""
    if not (name.startswith(MIRROR_PREFIX) and name.endswith(".md") and data.startswith(b"---\n")):
        return False
    front = data[4:].split(b"\n---", 1)[0]
    return f"source: {MIRROR_SOURCE}".encode() in front.splitlines()


class PushRefused(ToolError):
    """The history to push still holds a note of the memory: nothing was sent."""


class NotesStore:
    """The bare repository of the notes and the kb token, in ``root``. Its writes take the
    shape of tools/assistant_notes.NotesRepo's, so the memory's mirror writes here or to
    GitHub alike."""

    def __init__(self, root: str | Path, author: str = AUTHOR) -> None:
        self.root = Path(root)
        self.path = self.root / REPO
        self.author = author
        self._lock = threading.Lock()
        self._private_lock = threading.Lock()

    # --- Made at the first start -------------------------------------------------------

    def ensure(self) -> NotesStore:
        """The repository, made with a first commit when it is not there yet. Made in a
        scratch folder and renamed into place, so kb never clones one half made."""
        if (self.path / "HEAD").is_file():
            return self
        self.root.mkdir(parents=True, exist_ok=True)
        scratch = Path(tempfile.mkdtemp(prefix=".notes-", dir=self.root))
        try:
            made = scratch / REPO
            with Repo.init_bare(str(made), mkdir=True, default_branch=b"main") as repo:
                self._commit_in(repo, {"README.md": README}, "start the notes")
            try:
                made.rename(self.path)
            except OSError:
                # Made meanwhile by another start: that one stays.
                if not (self.path / "HEAD").is_file():
                    raise
            else:
                log.info("knowledge base: notes kept on this server, in %s", self.path)
        finally:
            shutil.rmtree(scratch, ignore_errors=True)
        return self

    # --- What the memory's mirror calls (tools/memory_notes.NotesWriter) --------------

    def keeps_private(self, folder: str) -> bool:
        """Records ``folder`` among those ``push``, the only way the notes leave this
        server, leaves out of every commit; False when it cannot be recorded, and then the
        mirror writes nothing there."""
        try:
            self.record_private(folder)
        except (OSError, ToolError) as exc:
            log.error("knowledge base: %s not recorded as private (%s)", folder, exc)
            return False
        return True

    def blob_sha(self, path: str, text: str | bytes) -> str:
        return blob_sha(text.encode() if isinstance(text, str) else text)

    async def list_paths(
        self, folder: str, suffix: str | tuple[str, ...] = "", recursive: bool = True
    ) -> dict[str, str]:
        return await asyncio.to_thread(self.paths, folder, suffix, recursive)

    async def files(self, folder: str, recursive: bool = True) -> list[str]:
        return list(await self.list_paths(folder, ".md", recursive))

    async def text(self, path: str) -> str:
        return await asyncio.to_thread(self.read, path)

    async def commit(
        self, changes: dict[str, str | bytes | None], why: str, *, check_secrets: bool = True
    ) -> str:
        """Writes the files of ``changes`` (a picture as bytes) and removes those mapped to
        None, in one commit; refused whole when one text holds a key or token, as on GitHub."""
        for path, text in changes.items():
            _checked_path(path)
            if isinstance(text, str) and check_secrets:
                refuse_secrets(text)
        return await asyncio.to_thread(self.write, changes, why)

    async def put(self, path: str, text: str, why: str) -> None:
        """One file written, as curation.py writes a note it made or completed."""
        await self.commit({path: text}, f"{why} {path}")

    # --- The same, blocking ------------------------------------------------------------

    def head(self) -> str | None:
        with Repo(str(self.path)) as repo:
            try:
                return repo.refs[BRANCH].decode()
            except KeyError:
                return None

    def paths(
        self, folder: str, suffix: str | tuple[str, ...] = "", recursive: bool = True
    ) -> dict[str, str]:
        """The files of ``folder`` (and of its sub-folders) whose name ends with ``suffix``,
        each with its blob sha; {} when there is no such folder."""
        folder = folder.strip("/")
        with Repo(str(self.path)) as repo:
            try:
                root = repo[repo.refs[BRANCH]].tree
                mode, tree = (
                    tree_lookup_path(repo.__getitem__, root, folder.encode())
                    if folder
                    else (0o040000, root)
                )
            except KeyError:
                return {}
            if not isinstance(repo[tree], Tree):
                return {}
            prefix = f"{folder}/" if folder else ""
            found: dict[str, str] = {}
            if recursive:
                entries = [
                    (e.path, e.mode, e.sha) for e in iter_tree_contents(repo.object_store, tree)
                ]
            else:
                entries = [(i.path, i.mode, i.sha) for i in repo[tree].items()]
            for name, entry_mode, sha in entries:
                path = prefix + name.decode()
                if entry_mode & 0o170000 == 0o100000 and path.endswith(suffix):
                    found[path] = sha.decode()
            return found

    def read(self, path: str) -> str:
        with Repo(str(self.path)) as repo:
            try:
                root = repo[repo.refs[BRANCH]].tree
                _, sha = tree_lookup_path(repo.__getitem__, root, _checked_path(path))
                blob = repo[sha]
            except KeyError as exc:
                raise ToolError(f"There is no {path} in the notes.") from exc
            if not isinstance(blob, Blob):
                raise ToolError(f"{path} is a folder of the notes.")
            return blob.data.decode("utf-8", "replace")

    def write(self, changes: dict[str, str | bytes | None], why: str) -> str:
        with self._lock, Repo(str(self.path)) as repo:
            return self._commit_in(repo, changes, why).decode()

    def _commit_in(self, repo: Repo, changes: dict[str, str | bytes | None], why: str) -> bytes:
        """One commit on main with ``changes``; the same head when nothing changes. Made
        again on the new head when another writer moved it meanwhile."""
        for _ in range(MAX_ATTEMPTS):
            try:
                parent: bytes | None = repo.refs[BRANCH]
            except KeyError:
                parent = None
            base = repo[parent].tree if parent else _empty_tree(repo)
            items: list[tuple[bytes, int | None, bytes | None]] = []
            for path, text in sorted(changes.items()):
                name = _checked_path(path)
                if text is None:
                    if _exists(repo, base, name):
                        items.append((name, None, None))
                    continue
                blob = Blob.from_string(text.encode() if isinstance(text, str) else text)
                repo.object_store.add_object(blob)
                items.append((name, FILE_MODE, blob.id))
            tree = commit_tree_changes(repo.object_store, base, items) if items else base
            if parent is not None and tree == base:
                return parent
            commit = Commit()
            commit.tree = tree
            commit.parents = [parent] if parent else []
            commit.author = commit.committer = _signature(self.author)
            commit.author_time = commit.commit_time = int(time.time())
            commit.author_timezone = commit.commit_timezone = 0
            commit.encoding = b"UTF-8"
            commit.message = f"chore(sync): {why} from {self.author}\n".encode()
            repo.object_store.add_object(commit)
            moved = (
                repo.refs.set_if_equals(BRANCH, parent, commit.id)
                if parent
                else repo.refs.add_if_new(BRANCH, commit.id)
            )
            if moved:
                return commit.id
        raise ToolError("The notes keep changing: the commit was not made.")

    # --- The kb token --------------------------------------------------------------------

    def token(self) -> str:
        """The secret shared with kb, made once (the agent and kb run as the same user)."""
        path = self.root / TOKEN_FILE
        try:
            token = path.read_text().strip()
        except FileNotFoundError:
            token = ""
        if len(token) >= 16:
            return token
        self.root.mkdir(parents=True, exist_ok=True)
        token = secrets.token_urlsafe(32)
        fd, scratch = tempfile.mkstemp(prefix=".kb-token-", dir=self.root)
        try:
            with os.fdopen(fd, "w") as out:
                out.write(token + "\n")
            os.chmod(scratch, 0o600)
            os.replace(scratch, path)
        except BaseException:
            Path(scratch).unlink(missing_ok=True)
            raise
        return token

    # --- The folders that never leave ----------------------------------------------------

    def private_folders(self) -> list[str]:
        """The folders recorded by ``record_private``; a record that cannot be read is an
        error, never an empty list."""
        try:
            raw = json.loads((self.path / PRIVATE_FILE).read_text())
        except FileNotFoundError:
            return []
        except ValueError as exc:
            raise ToolError(f"{PRIVATE_FILE} cannot be read: {exc}") from exc
        if not isinstance(raw, list) or not all(isinstance(f, str) for f in raw):
            raise ToolError(f"{PRIVATE_FILE} is not a list of folders.")
        return raw

    def record_private(self, folder: str) -> None:
        folder = _checked_path(folder.strip("/")).decode()
        with self._private_lock:
            known = self.private_folders()
            if folder in known:
                return
            fd, scratch = tempfile.mkstemp(prefix=".private-", dir=self.path)
            try:
                with os.fdopen(fd, "w") as out:
                    json.dump(sorted([*known, folder]), out, indent=2)
                    out.write("\n")
                os.replace(scratch, self.path / PRIVATE_FILE)
            except BaseException:
                Path(scratch).unlink(missing_ok=True)
                raise

    def left_out(self, also: Iterable[str] = ()) -> list[str]:
        """The folders ``push`` takes out of every commit: ``also``, those recorded, and
        those the mirror's commits name (a store written before the record existed)."""
        folders = [*also, *self.private_folders()]
        with Repo(str(self.path)) as repo:
            try:
                head = repo.refs[BRANCH]
            except KeyError:
                return _outermost(folders)
            for entry in repo.get_walker(include=[head]):
                message = entry.commit.message.decode("utf-8", "replace").strip()
                found = MIRROR_COMMIT.match(message)
                if found:
                    folders.append(found.group(1))
        return _outermost(folders)

    # --- Out of the server -----------------------------------------------------------------

    def export(self, out: BinaryIO) -> int:
        """The notes as they are now, as a gzipped tar of plain files under ``notes/``;
        returns how many files."""
        count = 0
        with Repo(str(self.path)) as repo, tarfile.open(fileobj=out, mode="w:gz") as archive:
            head = repo[repo.refs[BRANCH]]
            for entry in iter_tree_contents(repo.object_store, head.tree):
                data = repo[entry.sha].data
                info = tarfile.TarInfo(f"notes/{entry.path.decode()}")
                info.size, info.mode, info.mtime = len(data), 0o644, head.commit_time
                archive.addfile(info, io.BytesIO(data))
                count += 1
        return count

    def push(
        self,
        remote: str,
        *,
        leave_out: Iterable[str] = (MEMORY_FOLDER,),
        username: str | None = None,
        password: str | None = None,
    ) -> str:
        """Sends the history to ``remote``'s main branch, each commit without the folders of
        ``left_out(leave_out)``; returns the sha sent. PushRefused, with nothing sent, when
        a commit would still hold one of the memory's notes. Refused by the remote unless
        main is empty there or already this history."""
        names = self.left_out(leave_out)
        folders = [f.encode() for f in names]
        with self._lock, Repo(str(self.path)) as repo:
            sent = self._without(repo, repo.refs[BRANCH], folders)
            leak = _first_leak(repo, sent, names)
            if leak is not None:
                commit, path = leak
                raise PushRefused(
                    f"commit {commit[:12]} would still send {path}, a note of the assistant's "
                    "memory. Nothing was pushed: give its folder with --leave-out."
                )
            repo.refs[EXPORT] = sent
            try:
                porcelain.push(
                    repo,
                    remote,
                    [EXPORT + b":" + BRANCH],
                    outstream=io.BytesIO(),
                    errstream=io.BytesIO(),
                    username=username,
                    password=password,
                )
            finally:
                del repo.refs[EXPORT]
        return sent.decode()

    def _without(self, repo: Repo, head: bytes, folders: list[bytes]) -> bytes:
        """``head``'s history with ``folders`` taken out of every commit; a commit with none
        of them keeps its sha."""
        mapped: dict[bytes, bytes] = {}
        stack = [head]
        while stack:
            sha = stack[-1]
            if sha in mapped:
                stack.pop()
                continue
            commit = repo[sha]
            waiting = [p for p in commit.parents if p not in mapped]
            if waiting:
                stack.extend(waiting)
                continue
            stack.pop()
            tree = commit.tree
            gone = [(f, None, None) for f in folders if _exists(repo, tree, f)]
            if gone:
                tree = commit_tree_changes(repo.object_store, tree, gone)
            parents = [mapped[p] for p in commit.parents]
            if tree == commit.tree and parents == commit.parents:
                mapped[sha] = sha
                continue
            copy = Commit()
            copy.tree, copy.parents = tree, parents
            copy.author, copy.committer = commit.author, commit.committer
            copy.author_time, copy.commit_time = commit.author_time, commit.commit_time
            copy.author_timezone = commit.author_timezone
            copy.commit_timezone = commit.commit_timezone
            copy.encoding, copy.message = commit.encoding, commit.message
            repo.object_store.add_object(copy)
            mapped[sha] = copy.id
        return mapped[head]


def _first_leak(repo: Repo, head: bytes, folders: list[str]) -> tuple[str, str] | None:
    """The first commit of ``head``'s history, with the path, still holding a file of
    ``folders`` or one that looks like a note of the memory wherever it sits; None when
    none does. A tree already looked at, at the same place, is not looked at again."""
    seen: set[tuple[str, bytes]] = set()

    def leak_in(tree: bytes, prefix: str) -> str | None:
        if (prefix, tree) in seen:
            return None
        seen.add((prefix, tree))
        for item in repo[tree].items():
            name = item.path.decode("utf-8", "replace")
            path = prefix + name
            if any(path == f or path.startswith(f + "/") for f in folders):
                return path
            if item.mode & 0o170000 == 0o040000:
                found = leak_in(item.sha, path + "/")
                if found is not None:
                    return found
            elif (
                item.mode & 0o170000 == 0o100000
                and name.startswith(MIRROR_PREFIX)
                and _mirror_note(name, repo[item.sha].data)
            ):
                return path
        return None

    for entry in repo.get_walker(include=[head]):
        found = leak_in(entry.commit.tree, "")
        if found is not None:
            return entry.commit.id.decode(), found
    return None


def memory_folder(settings: Settings) -> str:
    """The folder of the memory's notes in the store, as the agent writes it."""
    return settings.memory_notes_path.strip("/") or MEMORY_FOLDER


def on_server(settings: Settings) -> bool:
    """Whether the notes are kept on this server: the volume compose/kb.yml shares with kb,
    and no notes repository (KB_REPO) nor synced folder (NOTES_DIR) in its place."""
    return bool(settings.kb_store_dir and not settings.kb_repo and not settings.notes_dir)


def in_folder(settings: Settings) -> bool:
    """Whether kb reads the notes folder (NOTES_DIR) Syncthing keeps in step, as
    compose/syncthing.yml sets it up."""
    return bool(settings.kb_url and settings.notes_dir and not settings.kb_repo)


@lru_cache
def _opened(root: str, author: str) -> NotesStore | None:
    try:
        return NotesStore(root, author).ensure()
    except (OSError, ValueError) as exc:
        log.error(
            "knowledge base: the notes cannot be kept in %s (%s); is the volume the "
            "agent's to write?",
            root,
            exc,
        )
        return None


def server_store(settings: Settings) -> NotesStore | None:
    """The notes on this server, made at the first call; None when they are elsewhere."""
    if not on_server(settings):
        return None
    return _opened(settings.kb_store_dir, folder_name(settings.assistant_name))


def kb_token(settings: Settings) -> str | None:
    """The secret kb asks for: KB_TOKEN, else the one kept in the volume shared with kb,
    made at the first call (a notes repository in KB_REPO uses it too)."""
    if settings.kb_token is not None:
        return settings.kb_token.get_secret_value()
    if not settings.kb_store_dir:
        return None
    try:
        return NotesStore(settings.kb_store_dir).token()
    except OSError as exc:
        log.error("knowledge base: no token in %s (%s)", settings.kb_store_dir, exc)
        return None


def remote_url(remote: str) -> str:
    """``owner/repo`` as its GitHub address; a URL or a path as it is."""
    if "://" in remote or remote.startswith(("/", ".", "git@")) or remote.count("/") != 1:
        return remote
    return f"https://github.com/{remote}.git"


def default_root() -> str:
    """``KB_STORE_DIR``, as compose/kb.yml sets it for the agent."""
    return os.environ.get("KB_STORE_DIR") or "/app/kb-store"


def _settings() -> Settings | None:
    """The agent's own settings (.env and the environment), so ``push`` leaves out the
    folder the agent writes the memory's notes to; None, told, when they can't be read."""
    try:
        return Settings()  # type: ignore[call-arg]
    except ValidationError as exc:
        names = sorted(
            {
                ".".join(str(part) for part in error["loc"]).upper() or "settings"
                for error in exc.errors(include_input=False, include_context=False)
            }
        )
        print(
            f"Not pushed: the settings (.env) can't be read ({', '.join(names)}), so the "
            "folder of the memory's notes is not known.",
            file=sys.stderr,
        )
        return None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="python -m lineup_agent.kb_store",
        description="The knowledge base's notes kept on this server (docs/knowledge.md).",
    )
    parser.add_argument("--store", default=default_root(), help="the store's folder")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("export", help="write the notes as a tar.gz to standard output")
    push = sub.add_parser("push", help="send the history to an empty remote repository")
    push.add_argument("remote", help="owner/repo on GitHub, or a git URL")
    push.add_argument(
        "--leave-out",
        action="append",
        default=[],
        metavar="FOLDER",
        help="one more folder to leave out of every commit (repeatable)",
    )
    args = parser.parse_args(argv)
    store = NotesStore(args.store)
    if not (store.path / "HEAD").is_file():
        print(f"No notes kept at {store.path}.", file=sys.stderr)
        return 1
    if args.command == "export":
        if sys.stdout.isatty():
            print("Redirect the output to a file: ... > notes.tar.gz", file=sys.stderr)
            return 2
        count = store.export(sys.stdout.buffer)
        sys.stdout.buffer.flush()
        print(f"Exported {count} file(s).", file=sys.stderr)
        return 0
    settings = _settings()
    if settings is None:
        return 1
    try:
        leave_out = store.left_out([memory_folder(settings), MEMORY_FOLDER, *args.leave_out])
    except ToolError as exc:
        print(f"Not pushed: {exc}", file=sys.stderr)
        return 1
    url = remote_url(args.remote)
    username = password = None
    if url.startswith("https://"):
        password = os.environ.get("KB_PUSH_TOKEN") or (
            getpass.getpass("Token that can write to it: ") if sys.stdin.isatty() else ""
        )
        if not password:
            print("Set KB_PUSH_TOKEN, a token that can write to it.", file=sys.stderr)
            return 2
        username = "x-access-token"
    try:
        sent = store.push(url, leave_out=leave_out, username=username, password=password)
    except PushRefused as exc:
        print(f"Not pushed: {exc}", file=sys.stderr)
        return 1
    except Exception as exc:  # noqa: BLE001 - told, never with the token
        print(f"Not pushed: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 1
    print(f"Pushed {sent[:12]} to {args.remote}, without {', '.join(leave_out)}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
