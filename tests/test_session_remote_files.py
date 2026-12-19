"""A session's files on the runner (clients/session_upload/session_remote.py, docs/hub-api.md
§8.16): listed and opened read-only in a folder offered to the app, only with this computer's own
switches, never an ignored file, a link or a ``.env``-like file, text redacted, every size capped,
and a file added only with the upload switch and never over an existing one."""

from __future__ import annotations

import base64
import os
import threading
from pathlib import Path

import pytest
import test_session_remote as base
from test_session_remote import GIT_ID, SECRET, runner, sr

paired, hub, files, repo = base.paired, base.hub, base.files, base.repo
SID = "3f2a9c1e-0000-4000-8000-000000000001"
PNG = b"\x89PNG\r\n\x1a\n" + b"\0" * 16


def git(folder: Path | str, *args: str) -> None:
    base._git(Path(folder), *args)


@pytest.fixture
def tree(paired, repo):
    base._git(repo, "init", "-q", "-b", "main")
    Path(repo, ".gitignore").write_text("dist/\n.env\n*.key\n")
    Path(repo, "README.md").write_text("# Title\n")
    Path(repo, "src").mkdir()
    Path(repo, "src", "app.py").write_text(f"print('a')\nTOKEN = '{SECRET}'\n")
    Path(repo, "logo.png").write_bytes(PNG)
    Path(repo, "doc.pdf").write_bytes(b"%PDF-1.4\n%%EOF\n")
    Path(repo, "blob.bin").write_bytes(b"a\0b")
    Path(repo, ".env.example").write_text("KEY=1\n")
    Path(repo, "deploy.pem").write_text("-----BEGIN-----\n")
    git(repo, "add", ".")
    git(repo, *GIT_ID, "commit", "-q", "-m", "init")
    Path(repo, "new.txt").write_text("not committed\n")
    Path(repo, ".env").write_text(f"KEY={SECRET}\n")
    Path(repo, "dist").mkdir()
    Path(repo, "dist", "out.js").write_text("x\n")
    Path(repo, "secret.key").write_text("k\n")
    return sr.load_config(paired), str(repo)


def switched(paired, *args):
    assert sr.main(["files", *args], paired) == 0
    return runner(paired)


def test_the_tree_is_what_git_shows_and_never_a_secret_file(tree):
    config, root = tree
    found = sr.file_tree(root, None)
    names = [f["path"] for f in found["files"]]
    assert names == sorted(names)
    assert "README.md" in names and "src/app.py" in names and "new.txt" in names
    for hidden in (".env", ".env.example", "deploy.pem", "secret.key", "dist/out.js"):
        assert hidden not in names
    assert not any(n.startswith(".git/") for n in names)
    assert found["branch"] == "main" and found["truncated"] is False


def test_the_tree_is_searched_by_name_and_capped(tree, monkeypatch):
    _, root = tree
    assert [f["path"] for f in sr.file_tree(root, "APP")["files"]] == ["src/app.py"]
    monkeypatch.setattr(sr, "FILE_LIST_MAX", 2)
    found = sr.file_tree(root, None)
    assert len(found["files"]) == 2 and found["truncated"] is True


def test_a_file_is_opened_redacted_and_cut(tree):
    _, root = tree
    found = sr.file_read(root, "src/app.py")
    assert found["kind"] == "text" and SECRET not in found["text"] and found["redacted"] is True
    assert sr.file_read(root, "README.md")["redacted"] is False
    Path(root, "big.txt").write_text("x" * (sr.FILE_TEXT_BYTES + 10))
    big = sr.file_read(root, "big.txt")
    assert big["truncated"] is True and len(big["text"]) == sr.FILE_TEXT_BYTES


def test_images_and_pdfs_go_whole_and_other_binaries_are_only_named(tree, monkeypatch):
    _, root = tree
    image = sr.file_read(root, "logo.png")
    assert image["kind"] == "image" and image["type"] == "image/png"
    assert base64.b64decode(image["data"]) == PNG
    assert sr.file_read(root, "doc.pdf")["kind"] == "pdf"
    assert sr.file_read(root, "blob.bin") == {
        "path": "blob.bin",
        "size": 3,
        "truncated": False,
        "redacted": False,
        "kind": "binary",
    }
    monkeypatch.setattr(sr, "FILE_IMAGE_BYTES", 10)
    assert sr.file_read(root, "logo.png")["kind"] == "too_large"


def test_secret_ignored_unlisted_and_odd_paths_are_never_read(tree):
    _, root = tree
    for path in (".env", ".env.example", "deploy.pem", ".git/config"):
        assert sr.file_read(root, path) == "secret"
    assert sr.file_read(root, "secret.key") == "secret"
    for path in ("dist/out.js", "missing.txt", "src"):
        assert sr.file_read(root, path) == "not_found"
    for path in ("../x", "/etc/passwd", "src/../README.md", "a\\b", "", None, 5, "a\0b", " x"):
        assert sr.file_read(root, path) == "invalid"


@pytest.mark.skipif(not hasattr(os, "symlink"), reason="no links")
def test_a_link_is_never_followed(tree, tmp_path):
    _, root = tree
    outside = tmp_path / "outside.txt"
    outside.write_text("private\n")
    os.symlink(outside, Path(root, "link.txt"))
    os.symlink(tmp_path, Path(root, "linked"))
    assert sr.file_read(root, "link.txt") == "not_found"
    assert sr.file_read(root, "linked/outside.txt") == "not_found"
    assert "link.txt" not in [f["path"] for f in sr.file_tree(root, None)["files"]]


def test_only_a_folder_offered_to_the_app_is_read(tree, tmp_path):
    config, root = tree
    assert sr.files_root(config, root) == (root, None)
    assert sr.files_root(config, None) == (None, "not_found")
    other = tmp_path / "elsewhere"
    other.mkdir()
    assert sr.files_root(config, str(other)) == (None, "not_allowed")
    assert sr.files_root(config, str(tmp_path / "gone")) == (None, "not_allowed")
    inner = Path(root, "src")
    assert sr.files_root(config, str(inner)) == (root, None)


def test_the_switches_are_this_computers_own_and_off_by_default(paired, tree):
    found = runner(paired)
    assert found.report(0)["files"] == "off" and found.report(0)["files_upload"] == "off"
    request = {"id": "fl_" + "0" * 16, "op": "tree", "session_id": SID}
    assert sr.file_answer(found, request, str(tree[1])) == {"result": "refused", "code": "off"}
    found = switched(paired, "allow")
    assert found.report(0)["files"] == "on" and found.report(0)["files_upload"] == "off"
    assert sr.file_answer(found, request, str(tree[1]))["result"] == "done"
    upload = {**request, "op": "upload", "dir": "", "name": "a.txt", "data": "YQ=="}
    assert sr.file_answer(found, upload, str(tree[1])) == {
        "result": "refused",
        "code": "upload_off",
    }
    found = switched(paired, "--upload", "allow")
    assert found.report(0)["files_upload"] == "on"
    assert sr.file_answer(found, upload, str(tree[1]))["result"] == "done"
    found = switched(paired, "deny")
    assert found.report(0)["files"] == "off" and found.report(0)["files_upload"] == "off"


def test_an_upload_adds_a_file_and_never_replaces_one(paired, tree):
    switched(paired, "allow", "--upload", "allow")
    config = sr.load_config(paired)
    _, root = tree
    data = base64.b64encode(PNG).decode()
    assert sr.file_upload(config, root, "src", "photo.png", data) == {
        "result": "done",
        "data": {"path": "src/photo.png", "size": len(PNG)},
    }
    assert Path(root, "src", "photo.png").read_bytes() == PNG
    again = sr.file_upload(config, root, "src", "photo.png", base64.b64encode(b"x").decode())
    assert again == {"result": "refused", "code": "exists"}
    assert Path(root, "src", "photo.png").read_bytes() == PNG
    assert sr.file_upload(config, root, "", "README.md", data)["code"] == "exists"


def test_an_upload_is_refused_outside_the_folder_for_a_secret_name_or_a_big_file(paired, tree):
    switched(paired, "allow", "--upload", "allow")
    config = sr.load_config(paired)
    _, root = tree
    data = base64.b64encode(b"hi").decode()
    for folder, name in (
        ("..", "a.txt"),
        ("/abs", "a.txt"),
        ("src/../..", "a.txt"),
        ("src", "../a"),
    ):
        assert sr.file_upload(config, root, folder, name, data)["code"] == "invalid"
    for name in ("a/b", "a\\b", ".", "..", "", "x" * 300, "tab\there"):
        assert sr.file_upload(config, root, "", name, data)["code"] == "invalid"
    for name in (".env", ".env.local", "id_rsa", "key.pem"):
        assert sr.file_upload(config, root, "", name, data)["code"] == "secret"
    assert sr.file_upload(config, root, ".git", "hook", data)["code"] == "secret"
    assert sr.file_upload(config, root, "nope", "a.txt", data)["code"] == "not_found"
    assert sr.file_upload(config, root, "", "a.txt", "not base64!")["code"] == "invalid"
    assert sr.file_upload(config, root, "", "a.txt", "")["code"] == "invalid"
    big = base64.b64encode(b"x" * (sr.FILE_UPLOAD_BYTES + 1)).decode()
    assert sr.file_upload(config, root, "", "big.bin", big)["code"] == "too_large"
    assert not Path(root, "a.txt").exists() and not Path(root, "big.bin").exists()


@pytest.mark.skipif(not hasattr(os, "symlink"), reason="no links")
def test_an_upload_never_goes_through_a_link(paired, tree, tmp_path):
    switched(paired, "allow", "--upload", "allow")
    config = sr.load_config(paired)
    _, root = tree
    os.symlink(tmp_path, Path(root, "linked"))
    os.symlink(tmp_path / "target.txt", Path(root, "dangling"))
    data = base64.b64encode(b"hi").decode()
    assert sr.file_upload(config, root, "linked", "a.txt", data)["code"] == "not_found"
    assert sr.file_upload(config, root, "", "dangling", data)["code"] == "exists"
    assert not (tmp_path / "a.txt").exists() and not (tmp_path / "target.txt").exists()


def test_the_runner_answers_each_request_in_its_own_thread(paired, tree, hub, monkeypatch):
    found = switched(paired, "allow")
    done = threading.Event()
    sent = []

    def call(method, path, body=None, seconds=40.0):
        sent.append((method, path, body))
        done.set()

    monkeypatch.setattr(found.hub, "call", call)
    monkeypatch.setattr(sr, "latest_cwd", lambda paths, session_id: tree[1])
    good = {"id": "fl_" + "a" * 16, "session_id": SID, "op": "read", "path": "README.md"}
    junk = [
        "no",
        {**good, "id": "x"},
        {**good, "op": "rm"},
        {**good, "session_id": "../x"},
    ]
    found.files_requested([*junk, good])
    assert done.wait(10)
    ((method, path, body),) = sent
    assert method == "POST" and path == "/sessions/remote/runner/file-requests/" + good["id"]
    assert body["result"] == "done" and body["data"]["text"] == "# Title\n"
