"""The knowledge map routes against the real kb server, the pinned package's own, on a
temporary index of invented notes (the hash embedder, no model). The fake kb of
test_hub_kb.py says what the hub does; this says that kb really answers that way.

What kb gained with the knowledge map (its ``/graph`` route, ``root`` and ``extra`` on a
note, a hit and a related note, the marks of a hit) is checked when the pinned kb has it:
before the pin moves, those checks are skipped and the rest still runs."""

import base64
import threading
from pathlib import Path
from typing import Any

import httpx
import pytest
from fastapi import FastAPI

from lineup_agent import hub_kb
from lineup_agent.hub import install
from lineup_agent.hub_kb import GRAPH_FILE, KnowledgeMap
from lineup_agent.hub_space import SpaceSettings
from lineup_agent.hub_store import HubStore
from tests.test_hub import BASE, bearer

kb_embed = pytest.importorskip("kb.embed")
kb_server = pytest.importorskip("kb.server")

KB_TOKEN = "kb-token-of-the-contract-tests"
HAS_GRAPH = hasattr(kb_server.Knowledge, "refresh_graph")
HAS_MEDIA = hasattr(kb_server.Knowledge, "media")
needs_media = pytest.mark.skipif(not HAS_MEDIA, reason="the pinned kb predates pictures in notes")
needs_graph = pytest.mark.skipif(not HAS_GRAPH, reason="the pinned kb predates the knowledge map")

NOTES = {
    "knowledge/acme-deploy-window.md": (
        "name: acme-deploy-window\ntitle: Acme deploys only on Tuesdays\ntype: decision\n"
        "trust: user\ntopics: [acme, release]\nvalid_until: 2099-01-01",
        "Deploys of the widgets go out on Tuesdays. See [[acme-rollback]] and [[old-runbook]].",
    ),
    "knowledge/home-router.md": (
        "name: home-router\ntitle: The router at the office\nspace: pro\ntopics: [home]",
        "The router of the office sits by the window.",
    ),
    "knowledge/garden-plan.md": (
        "name: garden-plan\ntitle: Garden plan\ntopics: [garden]\nmedia: [media/garden-plan.png]",
        "- [ ] widgets for the shed\n- [x] array[0] of seeds",
    ),
    "knowledge/old-offer.md": (
        "name: old-offer\ntitle: An old Acme offer\ntopics: [acme]\nvalid_until: 2020-01-01",
        "Acme offered a discount once.",
    ),
    "memory/wing-gear.md": (
        "name: wing-gear\ntitle: Wing gear\nspace: perso\ntopics: [acme]",
        "The wing and the board.",
    ),
    "memory-repos/github.com/acme/widgets/acme-rollback.md": (
        "name: acme-rollback\ntitle: Acme rollback\ntype: howto",
        "Roll the widgets back with the previous tag.",
    ),
    "memory-folders/Portal/acme-rollback.md": (
        "name: acme-rollback\ntitle: A namesake in another root",
        "Another file of the same name.",
    ),
}
# The smallest PNG: one transparent pixel.
PIXEL = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
)
ROOTS = ("knowledge", "memory", "memory-repos", "memory-folders")


@pytest.fixture
def kb_url(tmp_path: Path):
    for rel, (front, body) in NOTES.items():
        path = tmp_path / "notes" / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"---\n{front}\n---\n{body}\n", encoding="utf-8")
    picture = tmp_path / "notes" / "knowledge" / "media" / "garden-plan.png"
    picture.parent.mkdir()
    picture.write_bytes(PIXEL)
    roots = [tmp_path / "notes" / root for root in ROOTS]
    knowledge = kb_server.Knowledge(tmp_path / "kb" / "idx.sqlite", kb_embed.HashEmbedder(), roots)
    knowledge.refresh()
    httpd = kb_server.make_server(knowledge, KB_TOKEN, "127.0.0.1", 0)
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    yield f"http://127.0.0.1:{httpd.server_address[1]}"
    httpd.shutdown()
    httpd.server_close()


@pytest.fixture
async def hub(tmp_path: Path, kb_url: str):
    http = httpx.AsyncClient()
    app = FastAPI()
    install(app)
    app.include_router(hub_kb.router)
    store = HubStore(tmp_path / "hub" / "hub.sqlite")
    app.state.hub = store
    app.state.hub_space = SpaceSettings(
        tmp_path / "hub" / "settings.json",
        "Europe/Paris",
        kb_pro_topics=["acme", "release"],
        kb_perso_topics=["wingfoil", "home", "garden"],
    )
    app.state.hub_kb = KnowledgeMap(http, kb_url, KB_TOKEN, tmp_path / "hub" / GRAPH_FILE)
    minted = store.mint_code("app", None, "agent")
    _, token = store.pair(minted.code, None, "ios", None, None, "iPhone")
    yield app, token, tmp_path
    await http.aclose()


async def call(hub: Any, path: str) -> httpx.Response:
    app, token, _ = hub
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://hub") as client:
        return await client.get(f"{BASE}{path}", headers=bearer(token))


async def test_a_fiche_from_the_real_kb(hub):
    answer = await call(hub, "/kb/notes/acme-deploy-window")
    assert answer.status_code == 200, answer.text
    body = answer.json()
    note = body["note"]
    assert note["title"] == "Acme deploys only on Tuesdays" and note["type"] == "decision"
    assert note["space"] == "pro" and note["trust"] == "user" and note["expired"] is False
    assert note["body"].startswith("Deploys of the widgets") and len(note["rev"]) == 12
    assert [r["id"] for r in body["links"]["out"]] == ["acme-rollback"]
    assert body["links"]["missing"] == ["old-runbook"]
    acme = next(group for group in body["same_topic"] if group["topic"] == "acme")
    assert {r["id"] for r in acme["notes"]} == {"old-offer", "wing-gear"}
    assert str(hub[2]) not in answer.text


async def test_an_unknown_fiche_is_404(hub):
    assert (await call(hub, "/kb/notes/nobody-wrote-this")).status_code == 404


async def test_search_through_the_real_kb(hub):
    answer = await call(hub, "/kb/search?q=widgets&mode=text")
    assert answer.status_code == 200, answer.text
    hits = {h["id"]: h for h in answer.json()["hits"]}
    assert {"acme-deploy-window", "garden-plan", "acme-rollback"} <= set(hits)
    assert hits["garden-plan"]["space"] == "perso"
    assert hits["acme-deploy-window"]["trust"] == "user"
    assert str(hub[2]) not in answer.text


@needs_graph
async def test_a_fiche_of_another_space_is_404_with_the_real_kb(hub):
    assert (await call(hub, "/kb/notes/wing-gear?space=pro")).status_code == 404
    assert (await call(hub, "/kb/notes/wing-gear?space=perso")).status_code == 200


async def test_the_freshness_comes_from_kbs_stats(hub):
    answer = await call(hub, "/kb/graph")
    if not HAS_GRAPH:
        assert answer.status_code == 502
        assert "no /graph route" in answer.json()["detail"]
        return
    kb = answer.json()["sources"]["kb"]
    assert kb["refreshed_by"] == "kb" and kb["stale"] is False and kb["errors"] == []


@needs_graph
async def test_the_graph_from_the_real_kb(hub):
    answer = await call(hub, "/kb/graph")
    assert answer.status_code == 200, answer.text
    graph = answer.json()["graph"]
    spaces = {n["id"]: n["space"] for n in graph["nodes"]}
    assert spaces == {
        "acme-deploy-window": "pro",
        "home-router": "pro",
        "garden-plan": "perso",
        "old-offer": "pro",
        "wing-gear": "perso",
        "acme-rollback": "pro",
    }
    nodes = {n["id"]: n for n in graph["nodes"]}
    assert nodes["acme-rollback"]["root"] == "memory-repos"
    assert nodes["acme-rollback"]["folder"] == "github.com/acme/widgets"
    assert nodes["acme-rollback"]["project"] == "widgets"
    assert nodes["old-offer"]["expired"] is True
    assert all(n["pos"] is not None and len(n["pos"]) == 3 for n in graph["nodes"])
    assert graph["counts"]["skipped"] == 1 and graph["layout"]["status"] == "ready"
    names = [n["id"] for n in graph["nodes"]]
    assert [names.index("acme-deploy-window"), names.index("acme-rollback")] in graph["links"]
    assert str(hub[2]) not in answer.text and "rel_path" not in answer.text
    again = await call_with(hub, "/kb/graph", {"If-None-Match": answer.headers["ETag"]})
    assert again.status_code == 304


async def call_with(hub: Any, path: str, headers: dict[str, str]) -> httpx.Response:
    app, token, _ = hub
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://hub") as client:
        return await client.get(f"{BASE}{path}", headers={**bearer(token), **headers})


@needs_graph
@pytest.mark.parametrize(
    ("name", "space"),
    [("home-router", "pro"), ("wing-gear", "perso"), ("acme-rollback", "pro")],
)
async def test_a_fiches_space_follows_its_front_matter_and_root(hub, name, space):
    note = (await call(hub, f"/kb/notes/{name}")).json()["note"]
    assert note["space"] == space


@needs_graph
async def test_a_shared_name_is_the_first_roots_file(hub):
    body = (await call(hub, "/kb/notes/acme-rollback")).json()
    assert body["note"]["title"] == "Acme rollback" and body["note"]["root"] == "memory-repos"


@needs_graph
async def test_search_marks_and_spaces_from_the_real_kb(hub):
    hits = (await call(hub, "/kb/search?q=widgets&mode=text&space=pro")).json()["hits"]
    assert "acme-rollback" in {h["id"] for h in hits}
    perso = (await call(hub, "/kb/search?q=widgets&mode=text&space=perso")).json()["hits"]
    garden = next(h for h in perso if h["id"] == "garden-plan")
    assert "«widgets»" in garden["snippet"] and "[ ]" in garden["snippet"]
    assert "«" not in garden["snippet"].replace("«widgets»", "")


@needs_graph
async def test_expiry_of_a_ref_comes_from_kbs_related_nodes(hub):
    body = (await call(hub, "/kb/notes/wing-gear")).json()
    refs = {r["id"]: r for group in body["same_topic"] for r in group["notes"]}
    assert refs["old-offer"]["expired"] is True


@needs_media
async def test_a_picture_from_the_real_kb(hub):
    note = (await call(hub, "/kb/notes/garden-plan")).json()["note"]
    (picture,) = note["media"]
    assert picture["kind"] == "image" and picture["mime"] == "image/png"
    assert picture["name"] == "garden-plan.png" and picture["bytes"] == len(PIXEL)
    answer = await call(hub, f"/kb/notes/garden-plan/media/{picture['n']}")
    assert answer.status_code == 200, answer.text
    assert answer.content == PIXEL and answer.headers["Content-Type"] == "image/png"
    assert (await call(hub, "/kb/notes/garden-plan/media/0?space=pro")).status_code == 404
    assert (await call(hub, "/kb/notes/garden-plan/media/1")).status_code == 404
    assert (await call(hub, "/kb/notes/old-offer/media/0")).status_code == 404


@needs_media
async def test_the_map_and_the_search_say_which_notes_have_pictures(hub):
    nodes = (await call(hub, "/kb/graph")).json()["graph"]["nodes"]
    assert {n["id"]: n["media"] for n in nodes if n["media"]} == {"garden-plan": ["image"]}
    hits = (await call(hub, "/kb/search?q=widgets&mode=text")).json()["hits"]
    assert {h["id"] for h in hits if h["media"]} == {"garden-plan"}
