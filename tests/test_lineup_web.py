from pathlib import Path

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from lineup_agent import main
from lineup_agent.config import get_settings
from lineup_agent.lineup_web import CSP, router

INDEX = "<!doctype html><title>Lineup</title>"


@pytest.fixture(autouse=True)
def settings_env(monkeypatch):
    """The settings every app needs to start; the build folder is set per test."""
    monkeypatch.setenv("AGENT_API_TOKEN", "secret-token")
    monkeypatch.setenv("ANTHROPIC_API_KEY", "sk-test")
    get_settings.cache_clear()
    yield
    get_settings.cache_clear()


@pytest.fixture
def dist(tmp_path, monkeypatch) -> Path:
    folder = tmp_path / "dist"
    (folder / "assets").mkdir(parents=True)
    (folder / "icons").mkdir()
    (folder / "index.html").write_text(INDEX)
    (folder / "sw.js").write_text("self.addEventListener('fetch', () => {});")
    (folder / "manifest.webmanifest").write_text('{"name": "Lineup"}')
    (folder / "assets" / "index-abc123.js").write_text("console.log('app');")
    (folder / "assets" / "index-abc123.css").write_text("body{}")
    (folder / "icons" / "icon-192.png").write_bytes(b"\x89PNG\r\n\x1a\n")
    (tmp_path / "secret.txt").write_text("outside the build")
    monkeypatch.setenv("LINEUP_WEB_DIR", str(folder))
    get_settings.cache_clear()
    yield folder
    get_settings.cache_clear()


def client() -> TestClient:
    app = FastAPI()
    app.include_router(router)
    return TestClient(app)


def test_index_is_served_at_the_root_and_never_cached(dist):
    answer = client().get("/lineup/")
    assert answer.status_code == 200
    assert answer.text == INDEX
    assert answer.headers["content-type"] == "text/html; charset=utf-8"
    assert answer.headers["cache-control"] == "no-cache"


def test_the_bare_path_redirects_to_the_folder(dist):
    answer = client().get("/lineup", follow_redirects=False)
    assert answer.status_code == 308
    assert answer.headers["location"] == "/lineup/"


@pytest.mark.parametrize(
    "path",
    [
        "/lineup/today",
        "/lineup/pr/widgets-412-117f2240",
        "/lineup/session/3f2a9c1e-7b4d?m=4",
        "/lineup/meals/2026-11-26?new=photo",
        "/lineup/workout/g_1/0",
        "/lineup/note/kb.notes.v2",
        "/lineup/pair?host=example.com&code=ABCDE12345",
    ],
)
def test_client_routes_fall_back_to_the_index(dist, path):
    answer = client().get(path)
    assert answer.status_code == 200
    assert answer.text == INDEX
    assert answer.headers["cache-control"] == "no-cache"


def test_hashed_assets_are_cached_for_a_year(dist):
    script = client().get("/lineup/assets/index-abc123.js")
    assert script.status_code == 200
    assert script.headers["content-type"] == "text/javascript; charset=utf-8"
    assert script.headers["cache-control"] == "public, max-age=31536000, immutable"
    style = client().get("/lineup/assets/index-abc123.css")
    assert style.headers["content-type"] == "text/css; charset=utf-8"


def test_the_service_worker_and_the_manifest_are_revalidated(dist):
    worker = client().get("/lineup/sw.js")
    assert worker.headers["cache-control"] == "no-cache"
    assert worker.headers["content-type"] == "text/javascript; charset=utf-8"
    manifest = client().get("/lineup/manifest.webmanifest")
    assert manifest.headers["cache-control"] == "no-cache"
    assert manifest.headers["content-type"] == "application/manifest+json"


def test_other_files_are_cached_a_day(dist):
    icon = client().get("/lineup/icons/icon-192.png")
    assert icon.status_code == 200
    assert icon.headers["content-type"] == "image/png"
    assert icon.headers["cache-control"] == "public, max-age=86400"


@pytest.mark.parametrize(
    "path", ["/lineup/assets/index-old.js", "/lineup/icons/missing.png", "/lineup/favicon.ico"]
)
def test_a_missing_file_is_404_not_the_index(dist, path):
    answer = client().get(path)
    assert answer.status_code == 404
    assert INDEX not in answer.text


@pytest.mark.parametrize(
    "path", ["/lineup/../secret.txt", "/lineup/%2e%2e/secret.txt", "/lineup/..%2fsecret.txt"]
)
def test_nothing_outside_the_build_is_served(dist, path):
    answer = client().get(path)
    assert "outside the build" not in answer.text


def test_every_answer_carries_the_strict_csp(dist):
    for path in ["/lineup/", "/lineup/today", "/lineup/assets/index-abc123.js", "/lineup/nope.js"]:
        headers = client().get(path).headers
        assert headers["content-security-policy"] == CSP
        assert headers["x-frame-options"] == "DENY"
        assert headers["x-content-type-options"] == "nosniff"
        assert headers["referrer-policy"] == "no-referrer"
    assert "default-src 'self'" in CSP
    assert "connect-src 'self'" in CSP
    # The hub's images and videos are read with the token, then shown from blob: URLs.
    assert "img-src 'self' data: blob:;" in CSP and "media-src 'self' blob:;" in CSP
    assert "frame-ancestors 'none'" in CSP
    # A session's PDF preview (§8.21): a blob made by the app's own script, nothing else.
    assert "frame-src blob:" in CSP and "object-src 'none'" in CSP
    assert "unsafe-inline" not in CSP
    assert "unsafe-eval" not in CSP


def test_head_is_answered(dist):
    answer = client().head("/lineup/assets/index-abc123.js")
    assert answer.status_code == 200
    assert answer.headers["cache-control"].startswith("public")


def test_without_a_build_every_path_is_404(tmp_path, monkeypatch):
    monkeypatch.setenv("LINEUP_WEB_DIR", str(tmp_path / "no-dist"))
    get_settings.cache_clear()
    try:
        for path in ["/lineup/", "/lineup/today", "/lineup/assets/index-abc123.js"]:
            assert client().get(path).status_code == 404
    finally:
        get_settings.cache_clear()


def test_the_agent_serves_the_web_app(dist):
    agent = TestClient(main.app)
    assert agent.get("/lineup/pr/widgets-412-117f2240").text == INDEX
    assert agent.get("/lineup", follow_redirects=False).status_code == 308


def test_the_agent_answers_404_without_a_build(tmp_path, monkeypatch):
    monkeypatch.setenv("LINEUP_WEB_DIR", str(tmp_path / "no-dist"))
    get_settings.cache_clear()
    try:
        assert TestClient(main.app).get("/lineup/today").status_code == 404
    finally:
        get_settings.cache_clear()
