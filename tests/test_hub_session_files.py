"""A session's files seen from the apps (hub_session_files.py, docs/hub-api.md §8.16): the tree,
a file opened read-only and a file added from a trusted device, all through the session's own
computer, checked again on the way in and out, and kept nowhere."""

from __future__ import annotations

import base64
import threading
import time

import pytest
import test_hub_sessions_remote as base
from test_hub_sessions_remote import BASE, bearer, code_of, poll, web_and_untrusted

client, app_token, runner = base.client, base.app_token, base.runner
env, uploader = base.env, base.uploader

SESSION = "11111111-2222-3333-4444-555555555555"
STRANGER = "99999999-2222-3333-4444-555555555555"
ROUTE = f"/sessions/{SESSION}/files"
PNG = b"\x89PNG\r\n\x1a\n" + b"\0" * 16
SECRET = "ghp_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"


@pytest.fixture(autouse=True)
def the_session(client, uploader):
    base.a_session(client, uploader, SESSION)


def beat(client, runner, files="on", upload="on", version="1.22"):
    extra = {"files": files, "files_upload": upload, "version": version}
    return poll(client, runner, **extra)["file_requests"]


def ask(client, token, runner, method, path, body=None, answer=None, headers=None):
    """The app's request in a thread, the runner taking it and answering ``answer`` (a dict,
    or None to leave it unanswered). Returns the app's response and what the runner was given."""
    got: dict = {}

    def app():
        send = client.get if method == "GET" else client.post
        kwargs = {"json": body or {}} if method == "POST" else {}
        got["response"] = send(
            f"{BASE}{path}", headers={**bearer(token), **(headers or {})}, **kwargs
        )

    thread = threading.Thread(target=app)
    thread.start()
    taken: list = []
    for _ in range(100):
        taken = poll(client, runner, files="on", files_upload="on", version="1.22")["file_requests"]
        if taken or not thread.is_alive():
            break
        time.sleep(0.05)
    if taken and answer is not None:
        done = client.post(
            f"{BASE}/sessions/remote/runner/file-requests/{taken[0]['id']}",
            json={"machine": "mac", **answer},
            headers=bearer(runner),
        )
        assert done.status_code == 200, done.text
    thread.join(timeout=60)
    return got["response"], (taken[0] if taken else None)


def test_the_feature_is_listed(client, app_token):
    answer = client.get(f"{BASE}/about", headers=bearer(app_token))
    assert "sessions_files" in answer.json()["features"]


def test_the_tree_is_asked_of_the_runner_and_checked_again(client, app_token, runner):
    beat(client, runner)
    listed = {
        "files": [
            {"path": "README.md", "size": 10},
            {"path": "src/app.py", "size": 20},
            {"path": ".env", "size": 5},
            {"path": "deploy/id_rsa", "size": 5},
            {"path": ".git/config", "size": 5},
            {"path": "../etc/passwd", "size": 5},
            {"path": "/abs", "size": 5},
            {"path": "ok.txt", "size": "big"},
            "no",
        ],
        "truncated": False,
        "branch": "main",
        "name": "widgets",
    }
    response, taken = ask(
        client,
        app_token,
        runner,
        "GET",
        ROUTE + "?q=app",
        answer={"result": "done", "data": listed},
    )
    assert taken["op"] == "tree" and taken["q"] == "app" and taken["session_id"] == SESSION
    assert response.status_code == 200, response.text
    found = response.json()
    assert [f["path"] for f in found["files"]] == ["README.md", "src/app.py", "ok.txt"]
    assert found["files"][2]["size"] == 0
    assert found["branch"] == "main" and found["name"] == "widgets"


def test_a_text_file_is_redacted_again_and_an_image_is_checked_by_its_bytes(
    client, app_token, runner
):
    beat(client, runner)
    text = {"kind": "text", "text": f"token {SECRET}\n", "size": 40, "truncated": True}
    response, taken = ask(
        client,
        app_token,
        runner,
        "GET",
        ROUTE + "/content?path=src/app.py",
        answer={"result": "done", "data": text},
    )
    assert taken["op"] == "read" and taken["path"] == "src/app.py"
    shown = response.json()
    assert SECRET not in response.text and shown["kind"] == "text"
    assert shown["redacted"] is True and shown["truncated"] is True
    image = {"kind": "image", "data": base64.b64encode(PNG).decode(), "size": len(PNG)}
    response, _ = ask(
        client,
        app_token,
        runner,
        "GET",
        ROUTE + "/content?path=logo.png",
        answer={"result": "done", "data": image},
    )
    assert response.json()["kind"] == "image" and response.json()["type"] == "image/png"
    for liar in (
        {"kind": "image", "data": base64.b64encode(b"<script>").decode()},
        {"kind": "pdf", "data": base64.b64encode(b"not a pdf").decode()},
        {"kind": "image", "data": "not base64!"},
        {"kind": "weird", "text": "x"},
    ):
        response, _ = ask(
            client,
            app_token,
            runner,
            "GET",
            ROUTE + "/content?path=a.bin",
            answer={"result": "done", "data": liar},
        )
        assert response.json()["kind"] == "binary" and response.json()["data"] is None


def test_a_secret_or_odd_path_never_reaches_the_runner(client, app_token, runner):
    beat(client, runner)
    for path in (".env", "a/.env.local", "keys/id_ed25519", "x/.git/config", "k.pem"):
        assert (
            client.get(f"{BASE}{ROUTE}/content?path={path}", headers=bearer(app_token)).status_code
            == 403
        )
    for path in ("../x", "/etc/passwd", "a//b", "a/./b", "a%5Cb", "", " x"):
        found = client.get(f"{BASE}{ROUTE}/content?path={path}", headers=bearer(app_token))
        assert found.status_code == 422, path
    assert client.get(f"{BASE}{ROUTE}/content", headers=bearer(app_token)).status_code == 422
    assert beat(client, runner) == []


def test_the_runners_refusals_become_the_apps_errors(client, app_token, runner):
    beat(client, runner)
    cases = {"not_found": 404, "secret": 403, "not_git": 409, "not_allowed": 409, "failed": 502}
    for code, status in cases.items():
        response, _ = ask(
            client,
            app_token,
            runner,
            "GET",
            ROUTE + "/content?path=a.txt",
            answer={"result": "refused", "code": code},
        )
        assert response.status_code == status, code


def test_nothing_is_asked_while_the_computers_switch_is_off(client, app_token, runner):
    beat(client, runner, files="off")
    assert code_of(client.get(f"{BASE}{ROUTE}", headers=bearer(app_token)), 409) == "files_off"
    assert (
        code_of(client.get(f"{BASE}{ROUTE}/content?path=a", headers=bearer(app_token)), 409)
        == "files_off"
    )
    assert beat(client, runner, files="off") == []


def test_a_runner_that_is_too_old_or_silent_is_not_asked(client, app_token, runner):
    stranger = f"/sessions/{STRANGER}/files"
    assert client.get(f"{BASE}{stranger}", headers=bearer(app_token)).status_code == 404
    beat(client, runner, version="1.20")
    assert code_of(client.get(f"{BASE}{ROUTE}", headers=bearer(app_token)), 409) == "runner_too_old"


def test_a_request_nobody_answers_times_out(client, app_token, runner, monkeypatch):
    from lineup_agent import hub_session_files as hub_files

    monkeypatch.setattr(hub_files, "APP_WAIT", 1)
    beat(client, runner)
    response, taken = ask(client, app_token, runner, "GET", ROUTE, answer=None)
    assert taken is not None and code_of(response, 504) == "runner_timeout"


def upload_body(**extra):
    return {
        "dir": "src",
        "name": "photo.png",
        "data": base64.b64encode(PNG).decode(),
        "confirmed": True,
        **extra,
    }


def test_an_upload_needs_a_trusted_device_a_confirmation_and_the_upload_switch(
    client, app_token, runner
):
    beat(client, runner)
    path = ROUTE + "/upload"
    web, untrusted = web_and_untrusted(client)
    for token in (web, untrusted):
        found = client.post(f"{BASE}{path}", json=upload_body(), headers=bearer(token))
        assert found.status_code == 403
    unconfirmed = client.post(
        f"{BASE}{path}", json=upload_body(confirmed=False), headers=bearer(app_token)
    )
    assert code_of(unconfirmed, 422) == "invalid"
    assert beat(client, runner) == []
    beat(client, runner, upload="off")
    off = client.post(f"{BASE}{path}", json=upload_body(), headers=bearer(app_token))
    assert code_of(off, 409) == "upload_off"
    assert beat(client, runner, upload="off") == []


def test_an_upload_is_checked_before_it_is_queued(client, app_token, runner):
    beat(client, runner)
    path = f"{BASE}{ROUTE}/upload"
    for extra, status in (
        ({"name": ".env"}, 403),
        ({"dir": ".git", "name": "hook"}, 403),
        ({"name": "id_rsa"}, 403),
        ({"name": "../a"}, 422),
        ({"name": "a/b"}, 422),
        ({"name": ""}, 422),
        ({"dir": ".."}, 422),
        ({"dir": "/etc"}, 422),
        ({"data": "not base64!"}, 422),
        ({"data": ""}, 422),
        ({"data": base64.b64encode(b"x" * 4_000_001).decode()}, 422),
    ):
        found = client.post(path, json=upload_body(**extra), headers=bearer(app_token))
        assert found.status_code == status, extra
    assert beat(client, runner) == []


def test_an_upload_goes_to_the_runner_once_and_its_bytes_are_not_kept(client, app_token, runner):
    beat(client, runner)
    response, taken = ask(
        client,
        app_token,
        runner,
        "POST",
        ROUTE + "/upload",
        body=upload_body(),
        answer={"result": "done", "data": {"path": "src/photo.png", "size": len(PNG)}},
    )
    assert response.status_code == 201, response.text
    assert response.json() == {"path": "src/photo.png", "size": len(PNG)}
    assert taken["op"] == "upload" and taken["dir"] == "src" and taken["name"] == "photo.png"
    assert base64.b64decode(taken["data"]) == PNG
    assert beat(client, runner) == []
    state = client.app.state.hub_file_requests
    assert state.requests == {}


def test_an_existing_file_is_never_replaced(client, app_token, runner):
    beat(client, runner)
    response, _ = ask(
        client,
        app_token,
        runner,
        "POST",
        ROUTE + "/upload",
        body=upload_body(),
        answer={"result": "refused", "code": "exists"},
    )
    assert code_of(response, 409) == "exists"


def test_one_runner_cannot_answer_for_another_computer_or_with_junk(client, app_token, runner):
    beat(client, runner)
    other = client.post(
        f"{BASE}/sessions/remote/runner/file-requests/fl_{'0' * 16}",
        json={"machine": "pc", "result": "done"},
        headers=bearer(runner),
    )
    assert other.status_code == 422
    bad = client.post(
        f"{BASE}/sessions/remote/runner/file-requests/fl_{'0' * 16}",
        json={"machine": "mac", "result": "maybe"},
        headers=bearer(runner),
    )
    assert bad.status_code == 422
    unknown = client.post(
        f"{BASE}/sessions/remote/runner/file-requests/nope",
        json={"machine": "mac", "result": "done"},
        headers=bearer(runner),
    )
    assert unknown.status_code == 404
