"""The knowledge base's notes kept on this server (kb_store.py, docs/knowledge.md): the git
repository made at the first start, the agent's notes written there and read through kb,
the move to a remote, the export and the backup. Every fact here is invented."""

import gzip
import io
import re
import shutil
import subprocess
import tarfile
from pathlib import Path
from types import SimpleNamespace

import httpx
import pytest
import yaml
from conftest import FakeLLM
from dulwich.object_store import iter_tree_contents
from dulwich.repo import Repo
from test_api import settings_with

from lineup_agent import hub_backup, kb_store, main
from lineup_agent.hub_features import BY_NAME
from lineup_agent.jobs import Job
from lineup_agent.kb_store import MEMORY_FOLDER, NotesStore
from lineup_agent.notes_folder import FolderNotes
from lineup_agent.tools.base import ToolError, ToolRegistry
from lineup_agent.tools.memory import LocalFile, Memory
from lineup_agent.tools.memory_notes import build_memory_mirrors, fact_notes

ROOT = Path(__file__).resolve().parent.parent
MEMORY = (
    "# Nova — long-term memory\n\n"
    "- The gate code changes every spring (2026-11-02)\n"
    "- Sam prefers tea to coffee (2026-11-03)\n"
)
GIT = shutil.which("git")


@pytest.fixture
def store(tmp_path) -> NotesStore:
    return NotesStore(tmp_path / "kb-store", "nova").ensure()


@pytest.fixture(autouse=True)
def no_kb_settings(monkeypatch):
    for name in ("KB_URL", "KB_TOKEN", "KB_REPO", "KB_STORE_DIR", "NOTES_REPO"):
        monkeypatch.delenv(name, raising=False)
    kb_store._opened.cache_clear()
    yield
    kb_store._opened.cache_clear()


def commits(path: Path) -> list[bytes]:
    with Repo(str(path)) as repo:
        return [entry.commit.id for entry in repo.get_walker()]


# --- The store ------------------------------------------------------------------------------


def test_the_first_start_makes_a_repository_with_one_commit_and_nothing_else(tmp_path, store):
    assert (store.path / "HEAD").is_file() and store.head()
    assert store.paths("") == {"README.md": store.paths("")["README.md"]}
    assert "knowledge/" in store.read("README.md")
    # No scratch folder left behind; made again, the same repository stays.
    assert sorted(p.name for p in store.root.iterdir()) == ["notes.git"]
    head = store.head()
    assert NotesStore(store.root).ensure().head() == head


@pytest.mark.skipif(GIT is None, reason="needs git, as the kb container has it")
def test_kb_clones_and_pulls_it_as_any_repository(tmp_path, store):
    def git(*args: str) -> None:
        done = subprocess.run([GIT, *args], capture_output=True, text=True, check=False)  # noqa: S603 - git from PATH, fixed arguments
        assert done.returncode == 0, done.stdout + done.stderr

    clone = tmp_path / "clone"
    # As kb clones it (claude-code-kit's kb serve): a shallow clone of a file:// URL.
    git("clone", "--quiet", "--depth", "50", f"file://{store.path}", str(clone))
    assert (clone / "README.md").is_file()
    store.write({"knowledge/boiler.md": "# The boiler\n\nServiced every October.\n"}, "add")
    git("-C", str(clone), "pull", "--quiet", "--ff-only")
    assert (clone / "knowledge" / "boiler.md").read_text().startswith("# The boiler")
    git("--git-dir", str(store.path), "fsck", "--strict")


async def test_a_commit_writes_and_removes_and_an_unchanged_one_is_no_commit(store):
    first = await store.commit({"knowledge/a.md": "A\n", "knowledge/sub/b.md": "B\n"}, "add")
    assert await store.list_paths("knowledge", ".md") == {
        "knowledge/a.md": store.blob_sha("knowledge/a.md", "A\n"),
        "knowledge/sub/b.md": store.blob_sha("knowledge/sub/b.md", "B\n"),
    }
    assert list(await store.list_paths("knowledge", ".md", recursive=False)) == ["knowledge/a.md"]
    assert await store.text("knowledge/sub/b.md") == "B\n"
    assert await store.commit({"knowledge/a.md": "A\n"}, "again") == first
    await store.commit({"knowledge/a.md": None, "knowledge/gone.md": None}, "remove")
    assert await store.files("knowledge") == ["knowledge/sub/b.md"]
    assert len(commits(store.path)) == 3
    assert await store.list_paths("nowhere") == {}
    with pytest.raises(ToolError, match="no knowledge/a.md"):
        await store.text("knowledge/a.md")


async def test_a_key_or_a_strange_path_is_never_written(store):
    head = store.head()
    with pytest.raises(ToolError):
        await store.commit({"knowledge/k.md": "token ghp_" + "a" * 36}, "add")
    for path in ("", "../x.md", "a//b.md", "/abs.md"):
        with pytest.raises(ToolError, match="Not a path"):
            await store.commit({path: "x"}, "add")
    assert store.head() == head


def test_the_token_is_made_once_readable_by_its_owner_only(store):
    token = store.token()
    assert len(token) >= 32 and store.token() == token
    path = store.root / kb_store.TOKEN_FILE
    assert path.stat().st_mode & 0o777 == 0o600


# --- The agent writes its notes there, and reads them through kb ----------------------------


async def test_the_memory_is_mirrored_into_the_store(tmp_path, store):
    memory = Memory(LocalFile(tmp_path / "memory.md"), "UTC", "Nova")
    (tmp_path / "memory.md").write_text(MEMORY)
    (facts,) = build_memory_mirrors(store, memory, None, MEMORY_FOLDER)
    assert await facts.sync() == 2
    # Recorded before its first write, so a push leaves it out whatever the settings say.
    assert store.private_folders() == [MEMORY_FOLDER]
    notes = {p: store.read(p) for p in store.paths(MEMORY_FOLDER, ".md")}
    assert notes == {f"{MEMORY_FOLDER}/{name}": text for name, text in fact_notes(MEMORY).items()}
    assert await facts.sync() == 0
    await memory.forget("tea")
    await facts.sync()
    assert len(store.paths(MEMORY_FOLDER, ".md")) == 1


def kb_env(monkeypatch, tmp_path, **env):
    return settings_with(
        monkeypatch,
        ASSISTANT_NAME="Nova",
        KB_URL="http://kb:8800",
        KB_STORE_DIR=str(tmp_path / "kb-store"),
        **env,
    )


def test_with_the_kb_service_the_notes_and_the_memory_notes_are_on_this_server(
    monkeypatch, tmp_path, data_dir
):
    settings = kb_env(monkeypatch, tmp_path, MEMORY_NOTES="true")
    assert kb_store.on_server(settings)
    assert main.memory_notes_folder(settings) == MEMORY_FOLDER
    assert BY_NAME["memory_notes"].requires(settings)
    registry = main.build_registry(settings, ha=None, http=httpx.AsyncClient(), llm=FakeLLM([]))
    assert (tmp_path / "kb-store" / "notes.git" / "HEAD").is_file()
    assert [m.folder for m in registry.memory_mirrors] == [
        MEMORY_FOLDER,
        f"{MEMORY_FOLDER}/procedures",
    ]
    assert {"recall", "related_notes", "read_note"} <= registry.names()
    # No GitHub involved: the notes repository's encryption is not asked for.
    assert main.build_crypt(settings, None) is None


def test_with_a_notes_repository_it_works_as_before(monkeypatch, tmp_path, data_dir):
    settings = kb_env(monkeypatch, tmp_path, KB_REPO="me/notes", MEMORY_NOTES="true")
    assert not kb_store.on_server(settings)
    assert main.memory_notes_folder(settings) is None  # no NOTES_REPO
    main.build_registry(settings, ha=None, http=httpx.AsyncClient(), llm=FakeLLM([]))
    assert not (tmp_path / "kb-store" / "notes.git").exists()
    # The token still comes from the shared volume when .env has none.
    assert kb_store.kb_token(settings) == NotesStore(tmp_path / "kb-store").token()
    given = kb_env(monkeypatch, tmp_path, KB_TOKEN="t" * 20)
    assert kb_store.kb_token(given) == "t" * 20
    for name in ("KB_TOKEN", "KB_STORE_DIR"):
        monkeypatch.delenv(name)
    assert kb_store.kb_token(settings_with(monkeypatch)) is None


def synced_env(monkeypatch, tmp_path, **env):
    """compose/kb.yml with compose/syncthing.yml: kb reads NOTES_DIR, and the store's volume
    only carries the token."""
    (tmp_path / "notes").mkdir(exist_ok=True)
    env = {"NOTES_DIR": str(tmp_path / "notes"), "NOTES_WRITE": "true", **env}
    return kb_env(monkeypatch, tmp_path, **env)


async def test_with_a_synced_folder_the_memory_notes_go_there(monkeypatch, tmp_path, data_dir):
    settings = synced_env(monkeypatch, tmp_path, MEMORY_NOTES="true", NOTES_DIR_PRIVATE="true")
    assert not kb_store.on_server(settings) and kb_store.in_folder(settings)
    assert main.knowledge_base(settings) == "knowledge base (synced folder)"
    assert main.memory_notes_folder(settings) == MEMORY_FOLDER  # as compose/syncthing.yml reads
    assert BY_NAME["memory_notes"].requires(settings)
    async with httpx.AsyncClient() as http:
        registry = main.build_registry(settings, ha=None, http=http, llm=FakeLLM([]))
    assert {type(m._writer) for m in registry.memory_mirrors} == {FolderNotes}
    assert not (tmp_path / "kb-store" / "notes.git").exists()
    assert (tmp_path / "kb-store" / "kb-token").is_file()


def test_the_synced_folder_has_an_index_without_the_notes_of_before():
    compose = Path(__file__).parents[1] / "compose"
    before = yaml.safe_load((compose / "kb.yml").read_text())["services"]["kb"]
    synced = yaml.safe_load((compose / "syncthing.yml").read_text())["services"]["kb"]
    assert "KB_DB" not in before["environment"]
    assert synced["environment"]["KB_DB"].startswith("/data/")
    assert "kb_data:/data" in before["volumes"]


def test_a_notes_repository_kb_reads_wins_over_the_folder(monkeypatch, tmp_path):
    settings = synced_env(monkeypatch, tmp_path, KB_REPO="me/notes")
    assert not kb_store.in_folder(settings) and not kb_store.on_server(settings)


async def test_the_dreams_and_the_lessons_use_the_synced_folder(monkeypatch, tmp_path, data_dir):
    async def curate(notes, runner, day, material, folder):
        await notes.put(f"{folder}/review-lesson.md", "# A lesson\n", "curate")

    monkeypatch.setattr(main.curation, "available", lambda: True)
    monkeypatch.setattr(main.curation, "curate_lessons", curate)
    settings = synced_env(monkeypatch, tmp_path, DREAMS_ENABLED="true")
    registry = ToolRegistry()
    registry.llm = FakeLLM([])
    app = SimpleNamespace(
        state=SimpleNamespace(
            settings=settings,
            http=None,
            agent=SimpleNamespace(tools=registry),
            chats={},
            ntfy=object(),
        )
    )
    dreamer = main.start_dreams(app, None, [])
    assert isinstance(dreamer._notes, FolderNotes) and dreamer._notes.root == tmp_path / "notes"

    job = Job("r1", "Review", "Nightly review of Nova's requests of 2026-12-07.", "s", "me/a")
    lesson = tmp_path / "notes" / "knowledge" / "review-lesson.md"
    app.state.settings = synced_env(monkeypatch, tmp_path, NOTES_WRITE="false")
    await main.curate_review(app, job, "All fine.\n\nLessons:\n- Ask before filing.\n")
    assert not lesson.exists()
    app.state.settings = settings
    await main.curate_review(app, job, "All fine.\n\nLessons:\n- Ask before filing.\n")
    assert lesson.read_text() == "# A lesson\n"
    assert not (tmp_path / "kb-store" / "notes.git").exists()


async def test_the_agent_asks_kb_with_the_token_of_the_store(monkeypatch, tmp_path, data_dir, ctx):
    settings = kb_env(monkeypatch, tmp_path)
    seen = []

    def kb(request: httpx.Request) -> httpx.Response:
        seen.append(request.headers["authorization"])
        hit = {"name": "boiler", "title": "The boiler", "type": "fact", "trust": "user"}
        return httpx.Response(200, json={"hits": [hit]})

    async with httpx.AsyncClient(transport=httpx.MockTransport(kb)) as http:
        registry = main.build_registry(settings, ha=None, http=http, llm=FakeLLM([]))
        found = await registry.get("recall").handler({"query": "boiler"}, ctx)
    assert "boiler" in str(found)
    token = (tmp_path / "kb-store" / "kb-token").read_text().strip()
    assert seen == [f"Bearer {token}"]


def test_a_volume_the_agent_cannot_write_turns_the_store_off_not_the_agent(
    monkeypatch, tmp_path, data_dir, caplog
):
    locked = tmp_path / "locked"
    locked.mkdir()
    locked.chmod(0o500)
    try:
        settings = settings_with(monkeypatch, KB_STORE_DIR=str(locked / "store"))
        assert kb_store.server_store(settings) is None
        assert "cannot be kept" in caplog.text
    finally:
        locked.chmod(0o700)


def test_the_dreams_read_the_notes_on_this_server_without_github(monkeypatch, tmp_path, data_dir):
    settings = kb_env(monkeypatch, tmp_path, DREAMS_ENABLED="true")
    registry = ToolRegistry()
    registry.llm = FakeLLM([])
    app = SimpleNamespace(
        state=SimpleNamespace(
            settings=settings, agent=SimpleNamespace(tools=registry), chats={}, ntfy=object()
        )
    )
    dreamer = main.start_dreams(app, None, [])
    assert dreamer._notes is kb_store.server_store(settings)
    # A notes repository named for them keeps them there (without a token: none at all).
    elsewhere = kb_env(monkeypatch, tmp_path, DREAMS_ENABLED="true", DREAMS_NOTES_REPO="me/n")
    app.state.settings = elsewhere
    assert main.start_dreams(app, None, [])._notes is None


async def test_the_reviews_lessons_are_curated_into_the_notes_on_this_server(
    monkeypatch, tmp_path, data_dir
):
    settings = kb_env(monkeypatch, tmp_path)
    taken = []

    async def curate(notes, runner, day, material, folder):
        taken.append((notes, day.isoformat(), folder))
        await notes.put(f"{folder}/review-lesson.md", "# A lesson\n", "curate")

    monkeypatch.setattr(main.curation, "available", lambda: True)
    monkeypatch.setattr(main.curation, "curate_lessons", curate)
    registry = SimpleNamespace(llm=FakeLLM([]))
    app = SimpleNamespace(
        state=SimpleNamespace(settings=settings, http=None, agent=SimpleNamespace(tools=registry))
    )
    job = Job("r1", "Review", "Nightly review of Nova's requests of 2026-12-07.", "s", "me/a")
    await main.curate_review(app, job, "All fine.\n\nLessons:\n- Ask before filing.\n")
    store = kb_store.server_store(settings)
    assert [(n is store, d, f) for n, d, f in taken] == [(True, "2026-12-07", "knowledge")]
    assert store.read("knowledge/review-lesson.md") == "# A lesson\n"
    # Without lessons, nothing is curated.
    await main.curate_review(app, job, "All fine.")
    assert len(taken) == 1


# --- Out of the server ----------------------------------------------------------------------


async def test_the_history_moves_to_a_remote_without_the_memory_notes(tmp_path, store):
    await store.commit({"knowledge/boiler.md": "# The boiler\n"}, "add")
    await store.commit({f"{MEMORY_FOLDER}/assistant-tea-1.md": "Sam prefers tea\n"}, "mirror")
    await store.commit({"knowledge/bike.md": "# The bike\n"}, "add")
    remote = tmp_path / "remote.git"
    Repo.init_bare(str(remote), mkdir=True, default_branch=b"main").close()

    sent = store.push(str(remote))

    with Repo(str(remote)) as repo:
        head = repo.refs[b"refs/heads/main"]
        assert head.decode() == sent
        files = {e.path.decode() for e in iter_tree_contents(repo.object_store, repo[head].tree)}
        messages = b"".join(repo[c].message for c in commits(remote))
    assert files == {"README.md", "knowledge/boiler.md", "knowledge/bike.md"}
    # Every commit is there, the memory's taken out of its own.
    assert len(commits(remote)) == len(commits(store.path)) == 4 and b"mirror" in messages
    assert not any(b"Sam" in blob for blob in _all_blobs(remote))
    # The store keeps its own history whole, and the export ref is gone.
    assert store.paths(MEMORY_FOLDER) and "refs/lineup" not in str(list(store.path.rglob("*")))
    # Sent again unchanged: the remote is already there.
    assert store.push(str(remote)) == sent


def _all_blobs(path: Path) -> list[bytes]:
    with Repo(str(path)) as repo:
        return [repo[sha].data for sha in repo.object_store if repo[sha].type_name == b"blob"]


async def test_a_remote_with_its_own_history_is_not_overwritten(tmp_path, store):
    other = NotesStore(tmp_path / "other", "someone").ensure()
    await other.commit({"knowledge/theirs.md": "theirs\n"}, "add")
    with pytest.raises(Exception):  # noqa: B017 - dulwich's own refusal
        store.push(str(other.path))
    assert other.paths("knowledge") == {
        "knowledge/theirs.md": other.blob_sha("knowledge/theirs.md", "theirs\n")
    }


def test_owner_repo_is_github_and_anything_else_is_as_given():
    assert kb_store.remote_url("me/notes") == "https://github.com/me/notes.git"
    for given in ("https://git.example.com/me/notes.git", "/srv/notes.git", "git@host:me/n"):
        assert kb_store.remote_url(given) == given


async def test_the_export_is_the_notes_as_files(store):
    await store.commit({"knowledge/boiler.md": "# The boiler\n"}, "add")
    out = io.BytesIO()
    assert store.export(out) == 2
    with tarfile.open(fileobj=io.BytesIO(out.getvalue()), mode="r:gz") as archive:
        names = archive.getnames()
        boiler = archive.extractfile("notes/knowledge/boiler.md").read()
    assert sorted(names) == ["notes/README.md", "notes/knowledge/boiler.md"]
    assert boiler == b"# The boiler\n"


def test_the_command_pushes_to_a_path_and_needs_a_token_for_github(
    monkeypatch, tmp_path, store, capsys
):
    monkeypatch.chdir(tmp_path)
    settings_with(monkeypatch)
    remote = empty_remote(tmp_path)
    assert kb_store.main(["--store", str(store.root), "push", str(remote)]) == 0
    assert f"without {MEMORY_FOLDER}." in capsys.readouterr().out
    assert kb_store.main(["--store", str(store.root), "push", "me/notes"]) == 2
    assert "KB_PUSH_TOKEN" in capsys.readouterr().err
    assert kb_store.main(["--store", str(tmp_path / "none"), "export"]) == 1


def test_the_command_refuses_without_the_agents_settings(monkeypatch, tmp_path, store, capsys):
    monkeypatch.chdir(tmp_path)
    settings_with(monkeypatch)
    monkeypatch.delenv("AGENT_API_TOKEN")
    remote = empty_remote(tmp_path)
    assert kb_store.main(["--store", str(store.root), "push", str(remote)]) == 1
    assert "AGENT_API_TOKEN" in capsys.readouterr().err
    assert remote_files(remote) is None


# --- The memory's notes never leave, wherever they were written -----------------------------


def empty_remote(tmp_path: Path) -> Path:
    remote = tmp_path / "remote.git"
    Repo.init_bare(str(remote), mkdir=True, default_branch=b"main").close()
    return remote


def remote_files(remote: Path) -> set[str] | None:
    """The files of every commit of the remote's main; None when nothing was pushed."""
    with Repo(str(remote)) as repo:
        try:
            head = repo.refs[b"refs/heads/main"]
        except KeyError:
            return None
        return {
            e.path.decode()
            for entry in repo.get_walker(include=[head])
            for e in iter_tree_contents(repo.object_store, entry.commit.tree)
        }


def mirrored(folder: str) -> dict[str, str]:
    return {f"{folder}/{name}": text for name, text in fact_notes(MEMORY).items()}


async def test_a_renamed_folder_is_left_out_with_the_one_before(tmp_path, store):
    memory = Memory(LocalFile(tmp_path / "memory.md"), "UTC", "Nova")
    (tmp_path / "memory.md").write_text(MEMORY)
    (before,) = build_memory_mirrors(store, memory, None, MEMORY_FOLDER)
    await before.sync()
    # MEMORY_NOTES_PATH set later: the mirror writes there, the old notes stay in the history.
    (after,) = build_memory_mirrors(store, memory, None, "mine/facts")
    await after.sync()
    await store.commit({"knowledge/boiler.md": "# The boiler\n"}, "add")
    assert store.private_folders() == ["assistant/facts", "mine/facts"]
    remote = empty_remote(tmp_path)

    store.push(str(remote), leave_out=())

    assert remote_files(remote) == {"README.md", "knowledge/boiler.md"}
    assert not any(b"Sam" in blob for blob in _all_blobs(remote))


def test_a_store_written_before_the_record_names_its_folders_in_its_commits(store):
    store.write(mirrored("past/facts"), "mirror the memory in past/facts")
    assert store.private_folders() == []
    assert store.left_out(["mine/facts", "mine/facts/procedures"]) == ["mine/facts", "past/facts"]


async def test_the_folder_comes_from_the_settings_the_agent_reads_not_the_environment(
    monkeypatch, tmp_path, store, capsys
):
    # Written by hand, so neither the record nor the commits name the folder: only .env does.
    await store.commit({"elsewhere/facts/topics.json": '{"ab": ["tea"]}\n'}, "add")
    await store.commit(mirrored("elsewhere/facts"), "add")
    monkeypatch.chdir(tmp_path)
    settings_with(monkeypatch)
    monkeypatch.delenv("MEMORY_NOTES_PATH", raising=False)
    remote = empty_remote(tmp_path)

    # Without it, the notes are found by their shape and nothing is pushed.
    assert kb_store.main(["--store", str(store.root), "push", str(remote)]) == 1
    assert "Nothing was pushed" in capsys.readouterr().err
    assert remote_files(remote) is None

    (tmp_path / ".env").write_text("MEMORY_NOTES_PATH=elsewhere/facts\n")
    assert kb_store.main(["--store", str(store.root), "push", str(remote)]) == 0
    assert "elsewhere/facts" in capsys.readouterr().out
    assert remote_files(remote) == {"README.md"}


async def test_a_note_of_the_memory_left_anywhere_refuses_the_push(tmp_path, store):
    await store.commit({"knowledge/boiler.md": "# The boiler\n"}, "add")
    await store.commit(mirrored("old/facts"), "add")
    # Gone from main since: still in a commit that would be sent.
    await store.commit(dict.fromkeys(mirrored("old/facts")), "remove")
    remote = empty_remote(tmp_path)

    with pytest.raises(kb_store.PushRefused, match="old/facts/assistant-"):
        store.push(str(remote))
    assert remote_files(remote) is None
    assert "refs/lineup" not in str(list(store.path.rglob("*")))

    store.push(str(remote), leave_out=["old/facts"])
    assert remote_files(remote) == {"README.md", "knowledge/boiler.md"}


async def test_a_note_merely_named_like_one_of_the_memory_is_sent(tmp_path, store):
    await store.commit({"knowledge/assistant-setup.md": "# How I set the assistant up\n"}, "add")
    remote = empty_remote(tmp_path)
    store.push(str(remote))
    assert remote_files(remote) == {"README.md", "knowledge/assistant-setup.md"}


async def test_a_record_that_cannot_be_read_mirrors_nothing_and_pushes_nothing(tmp_path, store):
    (store.path / kb_store.PRIVATE_FILE).write_text("not json")
    memory = Memory(LocalFile(tmp_path / "memory.md"), "UTC", "Nova")
    (tmp_path / "memory.md").write_text(MEMORY)
    (facts,) = build_memory_mirrors(store, memory, None, MEMORY_FOLDER)
    assert await facts.sync() == 0 and store.paths(MEMORY_FOLDER) == {}
    with pytest.raises(ToolError, match="cannot be read"):
        store.push(str(empty_remote(tmp_path)))


# --- The backup ------------------------------------------------------------------------------


async def test_the_backup_carries_the_notes_refs_first_and_a_restore_is_a_repository(
    tmp_path, store
):
    await store.commit({"knowledge/boiler.md": "# The boiler\n"}, "add")
    store.token()
    hub = tmp_path / "hub"
    hub.mkdir()
    out = io.BytesIO()

    kept = hub_backup.backup(hub, out, notes=store.root)

    assert kept == ["kb-store/notes.git"]
    with tarfile.open(fileobj=io.BytesIO(out.getvalue()), mode="r:gz") as archive:
        names = archive.getnames()
        archive.extractall(tmp_path / "restored", filter="data")
    files = [n for n in names if n.startswith("kb-store/notes.git/")]
    first_object = next(i for i, n in enumerate(files) if "/objects/" in n)
    assert all("/objects/" not in n for n in files[:first_object])
    assert "kb-store/notes.git/refs/heads/main" in files[:first_object]
    assert not any(n.endswith(kb_store.TOKEN_FILE) for n in names)
    assert store.token().encode() not in gzip.decompress(out.getvalue())
    restored = NotesStore(tmp_path / "restored" / "kb-store")
    assert restored.head() == store.head()
    assert restored.read("knowledge/boiler.md") == "# The boiler\n"


def test_without_a_store_the_backup_is_the_hub_alone(tmp_path):
    hub = tmp_path / "hub"
    hub.mkdir()
    assert hub_backup.backup(hub, io.BytesIO(), notes=tmp_path / "nothing") == []


# --- How it is deployed ------------------------------------------------------------------------


def kb_start(path: str) -> str:
    services = yaml.safe_load((ROOT / path).read_text())["services"]
    return services["kb"]["command"][-1]


def test_both_deploys_start_kb_the_same_way():
    start = kb_start("compose/kb.yml")
    assert start == kb_start("deploy/hostinger.yml")
    assert 'KB_REPO="file://$$store"' in start and "/store/kb-token" in start
    assert "assistant/facts" in start


def test_the_published_kb_image_is_built_from_what_compose_builds():
    built = yaml.safe_load((ROOT / "compose/kb.yml").read_text())["services"]["kb"]["build"]
    workflow = (ROOT / ".github/workflows/images.yml").read_text()
    assert re.search(rf"context: {re.escape(built)}\s", workflow)
    assert "lineup-kb" in workflow


def test_the_agent_and_kb_share_the_store_kb_read_only():
    compose = yaml.safe_load((ROOT / "compose/kb.yml").read_text())
    agent, kb = compose["services"]["agent"], compose["services"]["kb"]
    assert "kb_store:/app/kb-store" in agent["volumes"]
    assert agent["environment"]["KB_STORE_DIR"] == "/app/kb-store"
    assert "kb_store:/store:ro" in kb["volumes"]
    dockerfile = (ROOT / "Dockerfile").read_text()
    assert "/app/kb-store" in dockerfile
