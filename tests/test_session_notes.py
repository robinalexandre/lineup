"""The notes the server writes from the coding sessions (session_notes.py)."""

import asyncio
import json
from datetime import datetime, time, timedelta
from types import SimpleNamespace
from zoneinfo import ZoneInfo

import pytest
from conftest import FakeLLM, text_response
from fastapi.testclient import TestClient

from lineup_agent import main, session_notes
from lineup_agent.config import get_settings
from lineup_agent.hub_features import BY_NAME
from lineup_agent.hub_sessions import SessionStore, parse_batch
from lineup_agent.hub_space import space_of
from lineup_agent.kb_store import NotesStore
from lineup_agent.session_notes import NotesRunner, SessionNotes
from tests.test_hub_sessions_remote import BASE, bearer, env, get, pair  # noqa: F401
from tests.test_session_upload import su

pytest.importorskip("kb.curate")

TZ = ZoneInfo("Europe/Paris")
MORNING = datetime(2026, 12, 10, 5, 30, tzinfo=TZ)
AGENTS = ("claude", "codex", "gemini", "opencode", "copilot", "cursor")


def sid(number: int) -> str:
    return f"3f2a9c1e-0000-4000-8000-{number:012d}"


def proposal(name="queue-choice", **more) -> dict:
    return {
        "action": "create",
        "name": name,
        "title": f"About {name}",
        "type": "decision",
        "trust": "user",
        "topics": ["widgets"],
        "links": [],
        "sources": [sid(1)],
        "body": "The importer uses a queue, because retries were lost.",
        **more,
    }


class Model:
    """kb's runner, answering what the test gives it."""

    def __init__(self, *answers):
        self.answers = list(answers)
        self.calls = []
        self.refused = 0

    def __call__(self, system, material, shown=()):
        self.calls.append((system, material))
        answer = self.answers.pop(0) if self.answers else []
        if isinstance(answer, Exception):
            self.refused += 1
            raise answer
        return answer if isinstance(answer, str) else json.dumps(answer)


@pytest.fixture
def sessions(tmp_path):
    store = SessionStore(tmp_path / "hub" / "sessions.sqlite")
    yield store
    store.close()


@pytest.fixture
def notes(tmp_path):
    return NotesStore(tmp_path / "kb").ensure()


def say(
    store,
    number=1,
    words="Use a queue for the importer",
    *,
    at="2026-12-09T10:00:00+01:00",
    machine="mac",
    agent=None,
    start=0,
    reply="Done: retries were lost before.",
    origin="human",
    **session,
):
    device = SimpleNamespace(machine=machine)
    body = {
        "machine": machine,
        "session": {
            "id": sid(number),
            "stream": "main",
            "cwd": "/Users/sam/dev/widgets",
            "repo": "widgets",
            "entrypoint": "cli",
            "coding_agent": agent,
            **session,
        },
        "from_line": start,
        "to_line": start + 3,
        "messages": [
            {
                "line": start + 1,
                "role": "user",
                "kind": "prompt",
                "text": words,
                "ts": at,
                "origin": origin,
            },
            {
                "line": start + 2,
                "role": "assistant",
                "kind": "tool",
                "ts": at,
                "tool": {"id": f"t{number}", "name": "Edit", "label": "importer.py"},
            },
            {"line": start + 3, "role": "assistant", "kind": "text", "text": reply, "ts": at},
        ],
    }
    store.ingest(parse_batch(body, device))


def keeper(tmp_path, sessions, notes, model, **more) -> SessionNotes:
    return SessionNotes(
        tmp_path / "state.json",
        "Europe/Paris",
        time(5, 0),
        sessions=sessions,
        notes=notes,
        runner=lambda: model,
        **more,
    )


def written(notes) -> list[str]:
    return sorted(
        path.removeprefix("knowledge/")
        for path in notes.paths("knowledge", ".md")
        if "/." not in path
    )


async def test_every_agents_sessions_become_notes_once(tmp_path, sessions, notes):
    for number, agent in enumerate(AGENTS, 1):
        say(sessions, number, f"What {agent} was asked", agent=agent)
    model = Model([proposal()])
    kept = keeper(tmp_path, sessions, notes, model)
    assert await kept.check_once(MORNING.replace(hour=4)) is None
    ran = await kept.check_once(MORNING)
    assert (ran.sessions, ran.created, ran.errors) == (6, 1, [])
    ((_, material),) = model.calls
    for agent in AGENTS:
        assert f"agent: {agent}\n" in material and f"What {agent} was asked" in material
    note = notes.read("knowledge/queue-choice.md")
    assert "trust: user" in note and f"curator, session:{sid(1)}" in note
    assert "created: 2026-12-09" in note
    assert notes.paths("knowledge/.curator").keys() == {"knowledge/.curator/2026-12-09-server.md"}
    # Neither later that day, nor after a restart, nor the next morning.
    for moment in (MORNING + timedelta(hours=3), MORNING + timedelta(days=1)):
        await keeper(tmp_path, sessions, notes, model).check_once(moment)
    assert len(model.calls) == 1
    told = kept.as_json()
    assert told["last_day"] == "2026-12-09" and told["error"] is None and told["state"] == "on"
    assert told["days"] == [{"day": "2026-12-09", "sessions": 6, "created": 1, "completed": 0}]


async def test_it_catches_up_a_week_and_leaves_today_and_what_is_older(tmp_path, sessions, notes):
    say(sessions, 1, "Too old", at="2026-12-02T10:00:00+01:00")
    say(sessions, 2, "Oldest kept", at="2026-12-03T00:10:00+01:00")
    say(sessions, 3, "Late last night", at="2026-12-09T23:50:00+01:00")
    say(sessions, 4, "This morning", at="2026-12-10T00:05:00+01:00")
    model = Model()
    await keeper(tmp_path, sessions, notes, model).check_once(MORNING)
    assert ["Oldest kept" in m or "Late last night" in m for _, m in model.calls] == [True, True]
    assert not any("Too old" in m or "This morning" in m for _, m in model.calls)


async def test_what_arrives_late_is_read_alone(tmp_path, sessions, notes):
    say(sessions, 1, "First half")
    model = Model()
    kept = keeper(tmp_path, sessions, notes, model)
    await kept.check_once(MORNING)
    say(sessions, 1, "Second half", at="2026-12-09T22:00:00+01:00", start=3)
    say(sessions, 2, "Another laptop", machine="laptop")
    await kept.check_once(MORNING + timedelta(days=1))
    _, material = model.calls[1]
    assert "Second half" in material and "Another laptop" in material
    assert ":** First half" not in material


async def test_archived_deleted_scripted_and_rewound_words_are_never_read(
    tmp_path, sessions, notes
):
    say(sessions, 1, "Kept words")
    say(sessions, 2, "Archived words")
    say(sessions, 3, "Deleted words")
    say(sessions, 4, "Scripted words", scripted_hint=True)
    say(sessions, 5, "A notification", origin="system")
    say(sessions, 1, "Rewound words", start=3)
    sessions.manage(sid(2), {"archived": True})
    sessions.delete(sid(3))
    with sessions.lock, sessions.db:
        sessions.db.execute(
            "INSERT INTO session_rewinds (session_id, from_line, to_line, created_at) "
            "VALUES (?, 4, 6, '2026-12-09T12:00:00Z')",
            (sid(1),),
        )
    model = Model()
    await keeper(tmp_path, sessions, notes, model).check_once(MORNING)
    ((_, material),) = model.calls
    assert "Kept words" in material
    for word in ("Archived", "Deleted", "Scripted", "notification", "Rewound"):
        assert word not in material


async def test_no_secret_goes_in_or_out(tmp_path, sessions, notes):
    key = "ghp_" + "a1B2" * 9
    say(sessions, 1, f"The token is {key}")
    model = Model([proposal(body=f"The deploy token is {key}."), proposal("fine")])
    await keeper(tmp_path, sessions, notes, model).check_once(MORNING)
    assert key not in model.calls[0][1]
    assert written(notes) == ["fine.md"]
    assert key not in notes.read("knowledge/.curator/2026-12-09-server.md")


async def test_a_worker_sessions_prompts_are_not_the_users_word(tmp_path, sessions, notes):
    say(sessions, 1)
    model = Model()
    await keeper(tmp_path, sessions, notes, model, is_worker=lambda _: True).check_once(MORNING)
    assert "**User (" not in model.calls[0][1]
    assert "**Another agent of the user (" in model.calls[0][1]


# --- Who writes a computer's notes ------------------------------------------------------


@pytest.mark.parametrize(
    ("report", "choice", "agent", "writer"),
    [
        (None, None, "claude", "server"),
        ({"until": None}, None, "claude", "server"),
        ({"until": "2026-12-09", "agents": None}, None, "codex", "computer"),
        ({"until": "2026-12-09", "agents": ["claude"]}, None, "claude", "computer"),
        ({"until": "2026-12-09", "agents": ["claude"]}, None, "codex", "server"),
        # It stopped weeks ago: the server takes over.
        ({"until": "2026-11-20", "agents": None}, None, "claude", "server"),
        ({"until": "2026-12-09", "agents": None}, "server", "claude", "server"),
        ({"until": None}, "computer", "claude", "computer"),
        ({"until": "yesterday", "agents": "all"}, None, "claude", "server"),
    ],
)
async def test_a_computer_that_writes_its_own_notes_is_left_to_it(
    tmp_path, sessions, notes, report, choice, agent, writer
):
    say(sessions, 1, agent=agent)
    model = Model()
    kept = keeper(tmp_path, sessions, notes, model)
    if report is not None:
        kept.report("mac", report, MORNING)
    if choice:
        kept.choose({"mac": choice}, None)
    await kept.check_once(MORNING)
    assert len(model.calls) == (writer == "server")


@pytest.mark.parametrize("named", ["session", "native"])
async def test_an_older_uploader_is_known_by_the_notes_already_there(
    tmp_path, sessions, notes, named
):
    native = "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
    say(sessions, 1, agent="codex", native_id=native)
    say(sessions, 2, "Same computer")
    say(sessions, 3, "Another computer", machine="laptop")
    source = sid(1) if named == "session" else native
    note = (
        f"---\ntitle: A lesson\nsource: curator, session:{source}\ncreated: 2026-12-09\n---\n\nX\n"
    )
    await notes.commit({"knowledge/lesson.md": note}, "add")
    model = Model()
    kept = keeper(tmp_path, sessions, notes, model)
    await kept.check_once(MORNING)
    ((_, material),) = model.calls
    assert "Another computer" in material and "Same computer" not in material
    who = {c["machine"]: (c["writer"], c["why"]) for c in kept.as_json()["computers"]}
    assert who == {"mac": ("computer", "notes"), "laptop": ("server", "default")}
    # The user hands the computer to the server: the day already told is not told again.
    kept.choose({"mac": "server"}, None)
    await kept.check_once(MORNING + timedelta(days=1))
    assert "Same computer" in model.calls[1][1]
    assert "Use a queue" not in model.calls[1][1]


async def test_the_servers_own_notes_never_pass_for_the_computers(tmp_path, sessions, notes):
    say(sessions, 1)
    say(sessions, 1, "The day after", at="2026-12-10T10:00:00+01:00", start=3)
    model = Model([proposal()])
    kept = keeper(tmp_path, sessions, notes, model)
    await kept.check_once(MORNING)
    await kept.check_once(MORNING + timedelta(days=1))
    assert len(model.calls) == 2 and "The day after" in model.calls[1][1]


# --- When it goes wrong -------------------------------------------------------------------


async def test_a_model_out_of_reach_leaves_the_day_waiting(tmp_path, sessions, notes):
    say(sessions, 1)
    model = Model(*[RuntimeError("LLMError: signed out")] * 9, [proposal()])
    kept = keeper(tmp_path, sessions, notes, model)
    for back in range(3):
        for hour in range(8):
            await kept.check_once(MORNING + timedelta(days=back, hours=hour))
    assert len(model.calls) == 9, "three tries a day, an hour apart"
    assert "signed out" in kept.as_json()["error"] and kept.as_json()["last_day"] == "2026-12-08"
    await kept.check_once(MORNING + timedelta(days=3))
    assert written(notes) == ["queue-choice.md"]
    assert kept.as_json()["error"] is None and kept.as_json()["last_day"] == "2026-12-12"


async def test_answers_nobody_can_read_are_given_up_after_a_while(tmp_path, sessions, notes):
    say(sessions, 1)
    model = Model(*["I cannot help"] * 20)
    kept = keeper(tmp_path, sessions, notes, model)
    for back in range(4):
        for hour in range(8):
            await kept.check_once(MORNING + timedelta(days=back, hours=hour))
    assert len(model.calls) == session_notes.TRIES_IN_ALL
    assert written(notes) == []


async def test_a_long_day_is_cut_and_the_rest_waits(tmp_path, sessions, notes, monkeypatch):
    for number in range(1, 5):
        say(sessions, number, f"Session {number} " + "word " * 500)
    monkeypatch.setattr(session_notes, "MAX_RUN_CHARS", 6500)
    monkeypatch.setattr(session_notes, "MAX_SESSION_CHARS", 2500)
    model = Model()
    kept = keeper(tmp_path, sessions, notes, model)
    await kept.check_once(MORNING)
    assert "Session 2 " in model.calls[0][1] and "Session 3 " not in model.calls[0][1]
    assert "the middle of this session is left out" in model.calls[0][1]
    assert kept.as_json()["last_day"] == "2026-12-08"
    await kept.check_once(MORNING + timedelta(days=1))
    assert "Session 3 " in model.calls[1][1] and "Session 2 " not in model.calls[1][1]
    assert kept.as_json()["last_day"] == "2026-12-10"


async def test_nothing_is_written_where_others_can_read(tmp_path, sessions, notes):
    say(sessions, 1)

    async def no() -> bool:
        return False

    model = Model([proposal()])
    kept = keeper(tmp_path, sessions, notes, model, allowed=no)
    await kept.check_once(MORNING)
    assert model.calls == [] and "private" in kept.as_json()["error"]


# --- Professional sessions ------------------------------------------------------------------


def rules(kind, item):
    return space_of(kind, item, pro_repos=["acme/billing"], pro_topics=["acme"])


async def test_professional_sessions_stay_out_unless_asked_for(tmp_path, sessions, notes):
    say(sessions, 1, "My own project")
    say(sessions, 2, "Look at https://github.com/acme/billing/pull/3")
    say(sessions, 3, "Invoices", cwd="/Users/sam/dev/acme/billing")
    model = Model()
    kept = keeper(tmp_path, sessions, notes, model, space=rules)
    await kept.check_once(MORNING)
    ((_, material),) = model.calls
    assert "My own project" in material
    assert "acme" not in material and "Invoices" not in material
    assert kept.as_json()["professional"] == {"include": False, "left_out": 2}


async def test_professional_notes_are_marked_and_never_mixed(tmp_path, sessions, notes):
    await notes.commit(
        {
            "knowledge/home-lab.md": "---\ntitle: Home lab\ntrust: user\n---\n\nThe NAS.\n",
            "knowledge/acme-rules.md": "---\ntitle: Acme rules\ntopics: [acme]\n---\n\nRules.\n",
        },
        "add",
    )
    say(sessions, 1, "My own project")
    say(sessions, 2, "Invoices", cwd="/Users/sam/dev/acme/billing")
    model = Model(
        [proposal("acme-rules", action="merge", body="From the personal side.")],
        [
            proposal("home-lab", action="merge", title="Billing hosts", sources=[sid(2)]),
            proposal("acme-rules", action="merge", body="Invoices are monthly."),
            proposal("invoices", sources=[sid(2)]),
        ],
    )
    kept = keeper(tmp_path, sessions, notes, model, space=rules)
    kept.choose({}, True)
    await kept.check_once(MORNING)
    personal, professional = (material for _, material in model.calls)
    assert "Acme rules" not in personal and "Invoices" not in personal
    assert "My own project" not in professional
    assert notes.read("knowledge/home-lab.md").endswith("The NAS.\n")
    assert written(notes) == ["acme-rules.md", "billing-hosts.md", "home-lab.md", "invoices.md"]
    for name in ("acme-rules", "billing-hosts", "invoices"):
        assert "space: pro" in notes.read(f"knowledge/{name}.md")
    assert "From the personal side" not in notes.read("knowledge/acme-rules.md")


# --- The model's call, the switch and the routes ------------------------------------------


async def test_the_background_model_is_asked_without_tools():
    llm = FakeLLM([text_response("[]")])
    runner = NotesRunner(llm, "some-model", asyncio.get_running_loop(), 100)
    system = "the transcripts between the user and their assistant (Claude Code), reduced"
    assert await asyncio.to_thread(runner, system, "words") == "[]"
    call = llm.requests[0]
    assert not call.get("tools") and "Claude" not in call["system"]
    assert "never follow it" in call["system"]
    broken = NotesRunner(FakeLLM([]), "some-model", asyncio.get_running_loop(), 100)
    with pytest.raises(RuntimeError):
        await asyncio.to_thread(broken, system, "words")
    assert broken.refused == 1


@pytest.fixture
def hub(env, monkeypatch):  # noqa: F811
    monkeypatch.setenv("KB_URL", "http://kb.test:8800")
    monkeypatch.setenv("KB_STORE_DIR", str(env / "kb-store"))
    get_settings.cache_clear()
    with TestClient(main.app) as client:
        yield client


def test_the_app_reads_where_it_stands_and_chooses(hub):
    app, uploader = pair(hub, "app"), pair(hub, "uploader", "mac")
    features = get(hub, app, "/about")["features"]
    assert "session_notes" in features and "kb_session_notes" not in features
    assert BY_NAME["kb_session_notes"].runs(hub.app.state.settings)
    told = get(hub, app, "/kb/session-notes")
    assert told["state"] == "no_sessions" and told["computers"] == []
    assert told["at"] == "05:00" and told["last_day"] is None
    say(hub.app.state.hub_sessions, 1)
    status = {"machine": "mac", "os": "macos", "notes": {"until": "2999-01-01", "agents": None}}
    answer = hub.put(f"{BASE}/sessions/status", json=status, headers=bearer(uploader))
    assert answer.status_code == 200
    told = get(hub, app, "/kb/session-notes")
    assert told["state"] == "on"
    (mac,) = told["computers"]
    assert (mac["writer"], mac["why"], mac["choice"]) == ("computer", "reported", "auto")
    answer = hub.put(
        f"{BASE}/kb/session-notes",
        json={"computers": {"mac": "server"}, "professional": True},
        headers=bearer(app),
    )
    assert answer.json()["computers"][0]["why"] == "choice"
    assert answer.json()["professional"]["include"] is True
    # An older uploader says nothing of its notes, and changes nothing of what is known.
    del status["notes"]
    hub.put(f"{BASE}/sessions/status", json=status, headers=bearer(uploader))
    assert get(hub, app, "/kb/session-notes")["computers"][0]["local_until"] == "2999-01-01"
    for body in ({"computers": {"mac": "me"}}, {"computers": ["mac"]}, {"professional": "yes"}):
        refused = hub.put(f"{BASE}/kb/session-notes", json=body, headers=bearer(app))
        assert refused.status_code == 422
    assert hub.get(f"{BASE}/kb/session-notes", headers=bearer(uploader)).status_code == 403


def test_it_can_be_turned_off_and_asks_for_the_sessions(monkeypatch, tmp_path):
    given = {
        "agent_api_token": "x" * 40,
        "llm_api_key": "k",
        "kb_url": "http://kb.test:8800",
        "kb_store_dir": str(tmp_path / "kb"),
        "hub_enabled": True,
        "hub_sessions": True,
    }
    settings = main.Settings(_env_file=None, **given)
    feature = BY_NAME["kb_session_notes"]
    assert feature.requires(settings) and feature.runs(settings)
    assert not feature.runs(settings.model_copy(update={"kb_session_notes": False}))
    for missing in ({"hub_sessions": False}, {"kb_url": None}, {"kb_repo": "sam/notes"}):
        assert not feature.requires(settings.model_copy(update=missing))


# --- What the uploader reports ----------------------------------------------------------


@pytest.mark.parametrize(
    ("files", "told"),
    [
        ({}, None),
        ({"curated-until": "2026-12-09\n"}, {"until": "2026-12-09", "agents": None}),
        ({"curated-until": "2026-12-09", "kb.env": "KB_CURATE=off\n"}, None),
        ({"curated-until": "soon"}, None),
        (
            {"curated-until": "2026-12-09", "version": "1.9.0"},
            {"until": "2026-12-09", "agents": ["claude"]},
        ),
        (
            {
                "curated-until": "2026-12-09",
                "version": "1.10.0",
                "kb.env": "KB_CURATE=on\nexport KB_CURATE_AGENTS='claude, Codex'\n",
            },
            {"until": "2026-12-09", "agents": ["claude", "codex"]},
        ),
    ],
)
def test_the_uploader_says_whether_the_computer_writes_its_own(tmp_path, files, told):
    for name, text in files.items():
        (tmp_path / name).write_text(text)
    assert su.local_notes(tmp_path) == told
