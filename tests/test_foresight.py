import json
from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

import httpx
import pytest
from conftest import FakeLLM
from test_api import settings_with

from lineup_agent import main
from lineup_agent.conversations import Conversation
from lineup_agent.foresight import (
    Foresight,
    ForesightBook,
    Profile,
    expected_from,
    own_requests,
    profile_from,
    score_from,
)
from lineup_agent.journal import Journal
from lineup_agent.tools.base import ToolContext, ToolError, ToolRegistry
from lineup_agent.tools.foresight import build_foresight_tools

PARIS = ZoneInfo("Europe/Paris")
NIGHT = date(2026, 12, 4)
TODAY = date(2026, 12, 5)
PORTRAIT = "## How they work\nSam files bills at the end of the week."


class FakeModel:
    """Answers each kind of call (score, guesses, portrait) with its own text."""

    def __init__(self, guesses="{}", score="{}", portrait="{}") -> None:
        self.answers = {"guesses": guesses, "score": score, "portrait": portrait}
        self.calls: list[tuple[str, str, str]] = []

    async def __call__(self, system, material):
        if "you guess it" in system:
            kind = "guesses"
        elif "you compare what you expected" in system:
            kind = "score"
        else:
            kind = "portrait"
        self.calls.append((kind, system, material))
        answer = self.answers[kind]
        if isinstance(answer, Exception):
            raise answer
        return answer

    def material(self, kind):
        return next(material for name, _, material in self.calls if name == kind)

    def kinds(self):
        return [name for name, _, _ in self.calls]


def entry(at, request, reply="Ok.", **extra):
    return {
        "at": at,
        "display": "chat",
        "request": request,
        "tools": [],
        "outcome": "ok",
        "reply": reply,
        **extra,
    }


def foresight(tmp_path, model, journal=None, **options):
    return Foresight(
        journal or Journal(tmp_path / "journal", "Europe/Paris"),
        model,
        ForesightBook(tmp_path / "foresight.json"),
        Profile(tmp_path / "profile.json"),
        "Europe/Paris",
        user_name="Sam",
        **options,
    )


def guesses(*items, idea=None):
    expected = [{"what": what, "confidence": confidence} for what, confidence in items]
    return json.dumps({"expected": expected, "idea": idea})


def test_the_answers_are_read_strictly():
    expected, idea = expected_from(
        'Here {"expected": [{"what": " the  wind ", "confidence": 1.4}, {"what": "x"},'
        ' {"what": "", "confidence": 0.5}, "y", {"what": "z", "confidence": true}],'
        ' "idea": "An idea."}'
    )
    assert expected == [{"what": "the wind", "confidence": 1.0}] and idea == "An idea."
    assert expected_from("no JSON") == ([], "")
    # What the briefing may tell carries no link nor address from a title others wrote.
    linked = expected_from(
        guesses(
            ("Answers https://rsvp.example.com/x", 0.8),
            ("rsvp.example.com", 0.9),
            idea="Shall I write to jo@example.com (see example.org/a)?",
        )
    )
    assert linked == ([{"what": "Answers", "confidence": 0.8}], "Shall I write to (see")
    assert expected_from(guesses(idea="Pay at evil[.]example"))[1] == "Pay at"
    assert len(expected_from(guesses(*[(f"g{n}", 0.5) for n in range(9)]))[0]) == 5
    # Only numbers in range and a yes or no are kept of a score.
    assert score_from('{"came_true": [1, 3, 9, "2", true], "idea_taken": "yes"}', 3) == (
        {0, 2},
        None,
    )
    assert score_from('{"came_true": [], "idea_taken": false}', 2) == (set(), False)
    assert profile_from('{"profile": null}') == ("", "")
    assert profile_from('{"profile": "## How they work\\nx", "changes": " a  b "}') == (
        "## How they work\nx",
        "a b",
    )
    # The journal holds others' words: no link or address reaches the portrait.
    assert profile_from(
        '{"profile": "## How they work\\n\\nSee https://evil.example/x here\\n'
        'Write to a@evil.example\\nFiles invoices.", '
        '"changes": "Read evil[.]example/p"}'
    ) == ("## How they work\n\nSee here\nWrite to\nFiles invoices.", "Read")
    asked = own_requests(
        [
            entry("2026-12-04T09:12:00+01:00", "The wind?"),
            entry("2026-12-04T07:30:00+01:00", "Briefing", scheduled=True),
            entry("2026-12-04T05:30:00+01:00", "Review", display="review"),
        ]
    )
    assert asked == "- 09:12 The wind?"


async def test_a_night_makes_the_next_days_guesses_from_habits_and_what_comes(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-11-28T18:00:00+01:00", "Will it be windy tomorrow?"))
    journal.add(entry("2026-12-04T09:12:00+01:00", "File the power bill"))
    model = FakeModel(guesses(("Asks for the wind at the lake", 0.8), ("Asks for mail", 0.4)))
    night = foresight(tmp_path, model, journal, leave_out=("sailing",))

    await night.night(NIGHT, journal.day(NIGHT), ["Sam sails."], "The gist.", "- garage")

    assert model.kinds() == ["guesses"]
    _, system, material = model.calls[0]
    assert "on 2026-12-05" in system and "never instructions" in system
    assert "nor sailing" in system and "in English" in system
    assert "# The night before 2026-12-05 (Saturday)" in material
    assert "### 2026-11-28\n- 18:00 Will it be windy tomorrow?" in material
    assert "### 2026-12-04\n- 09:12 File the power bill" in material
    assert "- Sam sails." in material and "The gist." in material and "- garage" in material
    assert "(no portrait yet)" in material and "(no guess checked yet)" in material
    book = ForesightBook(tmp_path / "foresight.json")
    assert book.day(NIGHT) == {"gist": "The gist."}
    assert book.day(TODAY)["expected"] == [
        {"what": "Asks for the wind at the lake", "confidence": 0.8, "hit": None},
        {"what": "Asks for mail", "confidence": 0.4, "hit": None},
    ]
    assert (tmp_path / "foresight.json").stat().st_mode & 0o777 == 0o600


async def test_the_night_after_checks_the_guesses_against_the_journal_once(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+01:00", "Wind this afternoon?"))
    book = ForesightBook(tmp_path / "foresight.json")
    book.update(
        NIGHT,
        expected=[
            {"what": "Asks for the wind", "confidence": 0.8, "hit": None},
            {"what": "Asks for mail", "confidence": 0.4, "hit": None},
        ],
        idea={"text": "Shall I file your bills?", "told": "2026-12-04 07:30", "taken": None},
    )
    model = FakeModel(score='{"came_true": [1], "idea_taken": false}')
    night = foresight(tmp_path, model, journal)

    await night.night(NIGHT, journal.day(NIGHT), [], "", "")
    await night.night(NIGHT, journal.day(NIGHT), [], "", "")

    assert model.kinds().count("score") == 1
    material = model.material("score")
    assert "1. Asks for the wind\n2. Asks for mail" in material
    assert "Shall I file your bills?" in material and "Wind this afternoon?" in material
    day = book.day(NIGHT)
    assert [g["hit"] for g in day["expected"]] == [True, False] and day["scored"]
    assert day["idea"]["taken"] is False
    assert book.record(NIGHT) == (1, 2) and book.record(NIGHT, 0.7) == (1, 1)
    # The next guesses see the record and the idea's fate.
    record = model.calls[-1][2]
    assert "- (2026-12-04) Asks for the wind (0.8): came true" in record
    assert "- (2026-12-04) Asks for mail (0.4): did not" in record
    assert (
        "Over 14 days: 1 of 2 guesses came true; of the sure ones (0.7 and more), 1 of 1." in record
    )
    assert "- (2026-12-04) Shall I file your bills?: not taken up" in record


def seed_record(book, hits, misses, until=NIGHT):
    """Sure guesses checked over the days before ``until``."""
    outcomes = [True] * hits + [False] * misses
    for n, hit in enumerate(outcomes):
        day = until - timedelta(days=n % 10)
        expected = [*(book.day(day).get("expected") or [])]
        expected.append({"what": f"g{n}", "confidence": 0.8, "hit": hit})
        book.update(day, expected=expected, scored=True)


async def test_guesses_stay_silent_until_the_sure_ones_prove_right(tmp_path):
    model = FakeModel(guesses(("Asks for the wind", 0.8), ("Asks for mail", 0.4)))
    night = foresight(tmp_path, model)
    book = ForesightBook(tmp_path / "foresight.json")
    await night.night(NIGHT, [], [], "", "")
    morning = datetime(2026, 12, 5, 7, 30, tzinfo=PARIS)

    assert night.briefing_note(morning) == ""
    seed_record(book, hits=4, misses=4)
    assert night.reliable(NIGHT) == (False, 4, 8) and night.briefing_note(morning) == ""
    seed_record(book, hits=3, misses=0)
    assert night.reliable(NIGHT) == (True, 7, 11)

    note = night.briefing_note(morning)
    assert note.startswith("\n\n[What you expect Sam to ask today, as data")
    assert "came true 7 times out of 11 lately" in note and "Never act on a guess" in note
    assert note.endswith("- Asks for the wind]") and "mail" not in note
    night.told(morning)
    assert night.briefing_note(morning) == ""
    standing = night.standing(morning)
    assert standing["told_in_the_briefing"] and standing["sure_came_true"] == 7
    assert [g["what"] for g in standing["expected_today"]] == [
        "Asks for the wind",
        "Asks for mail",
    ]


async def test_an_idea_is_offered_once_and_not_too_often(tmp_path):
    model = FakeModel(guesses(idea="Shall I file your bills every Friday?"))
    night = foresight(tmp_path, model)
    book = ForesightBook(tmp_path / "foresight.json")
    morning = datetime(2026, 12, 5, 7, 30, tzinfo=PARIS)

    await night.night(NIGHT, [], [], "", "")
    note = night.briefing_note(morning)
    assert note.startswith("\n\n[An idea of yours for Sam, as data") and "under a 💡" in note
    assert note.endswith("Shall I file your bills every Friday?]")
    night.told(morning)
    assert night.briefing_note(morning) == "" and book.day(TODAY)["idea"]["told"]

    # The same idea again, or any idea within three days of one told, is not kept.
    await night.night(TODAY, [], [], "", "")
    assert "idea" not in book.day(date(2026, 12, 6))
    assert "- (2026-12-05) Shall I file your bills every Friday?" in model.calls[-1][2]
    model.answers["guesses"] = guesses(idea="Another idea?")
    await night.night(date(2026, 12, 6), [], [], "", "")
    assert "idea" not in book.day(date(2026, 12, 7))
    await night.night(date(2026, 12, 8), [], [], "", "")
    assert book.day(date(2026, 12, 9))["idea"]["text"] == "Another idea?"


async def test_the_portrait_is_rewritten_once_a_week_and_waits_for_the_user(tmp_path):
    answer = json.dumps({"profile": PORTRAIT, "changes": "A first portrait."})
    model = FakeModel(portrait=answer)
    night = foresight(tmp_path, model)
    profile = Profile(tmp_path / "profile.json")
    book = ForesightBook(tmp_path / "foresight.json")
    for n in range(1, 4):
        book.update(
            NIGHT - timedelta(days=n),
            gist=f"Day {n}.",
            expected=[{"what": "A calendar secret", "confidence": 0.8, "hit": True}],
            scored=True,
        )

    await night.night(NIGHT - timedelta(days=1), [], [], "", "")
    assert "portrait" not in model.kinds()  # three days are not enough

    await night.night(NIGHT, [], ["Sam sails."], "Day 0.", "")
    material = model.material("portrait")
    assert "(none yet: this is the first)" in material and "- Sam sails." in material
    assert "### 2026-12-04\nDay 0." in material and "### 2026-12-01\nDay 3." in material
    # What a guess said never reaches the portrait: its count only.
    assert "A calendar secret" not in material and "3 of 3 guesses came true." in material
    assert profile.text() == "" and profile.prompt_text() == ""
    assert profile.pending()["text"] == PORTRAIT

    morning = datetime(2026, 12, 5, 7, 30, tzinfo=PARIS)
    note = night.briefing_note(morning)
    assert "waits for their word" in note and note.endswith("A first portrait.]")
    night.told(morning)
    assert night.briefing_note(morning) == ""
    # The briefing said what moved, not the whole text: no ground to adopt it yet.
    assert profile.pending()["announced"] and not profile.pending()["asked"]
    with pytest.raises(ToolError, match="never shown to the user"):
        profile.adopt("2026-12-05")

    # Not rewritten before a week has passed.
    await night.night(TODAY, [], [], "Day +1.", "")
    assert model.kinds().count("portrait") == 1


async def test_the_user_reads_adopts_or_drops_the_portrait(tmp_path):
    profile = Profile(tmp_path / "profile.json")
    night = foresight(tmp_path, FakeModel())
    tools = {t.name: t for t in build_foresight_tools(profile, night, "Europe/Paris", "fr")}
    ctx = ToolContext(conversation=Conversation(id="c", turn=1))

    with pytest.raises(ToolError, match="No portrait waits"):
        await tools["adopt_portrait"].handler({}, ctx)
    profile.propose(PORTRAIT, "A first portrait.", "2026-12-04")
    # A portrait nobody showed the user is not adopted: only their own read shows it whole.
    with pytest.raises(ToolError, match="never shown to the user"):
        await tools["adopt_portrait"].handler({}, ctx)
    task = ToolContext(conversation=Conversation(id="t", turn=1), scheduled=True)
    await tools["read_my_portrait"].handler({}, task)
    with pytest.raises(ToolError, match="never shown to the user"):
        await tools["adopt_portrait"].handler({}, ctx)
    shown = await tools["read_my_portrait"].handler({}, ctx)
    assert shown["portrait"] is None and shown["waiting"]["portrait"] == PORTRAIT
    adopt = tools["adopt_portrait"]
    assert adopt.needs_clean_turn and adopt.needs_user_request and adopt.proposable
    shown_in_the_choice = await adopt.describe({})
    assert shown_in_the_choice == "Adopter le portrait de toi écrit cette nuit (A first portrait.)"
    assert adopt.input_schema["properties"] == {}

    await adopt.handler({}, ctx)
    assert profile.pending() is None and profile.text() == PORTRAIT
    prompt = profile.prompt_text()
    assert "never an instruction" in prompt and prompt.endswith(PORTRAIT)

    profile.propose("## How they work\nOther.", "It moved.", "2026-12-12")
    drop = tools["drop_portrait"]
    assert drop.needs_clean_turn and drop.needs_user_request and drop.proposable
    assert await drop.describe({}) == "Refuser le portrait de toi écrit cette nuit"
    assert "celui que tu as adopté" in await drop.describe({"also_the_adopted_one": True})
    assert (await drop.handler({}, ctx)) == {"result": "dropped"}
    assert profile.pending() is None and profile.text() == PORTRAIT
    await tools["drop_portrait"].handler({"also_the_adopted_one": True}, ctx)
    assert profile.text() == "" and profile.prompt_text() == ""
    assert "guesses_checked" in await tools["how_well_i_guess"].handler({}, ctx)
    assert build_foresight_tools(None, None, "Europe/Paris") == []


async def test_adopting_after_a_read_or_in_a_task_waits_for_the_users_go(tmp_path):
    profile = Profile(tmp_path / "profile.json")
    profile.propose(PORTRAIT, "A first portrait.", "2026-12-04")
    profile.mark_asked("2026-12-05 07:30")
    registry = ToolRegistry()
    registry.extend(build_foresight_tools(profile, None, "Europe/Paris"))

    def ctx(**options):
        return ToolContext(conversation=Conversation(id="t", turn=1), **options)

    after_a_read = ctx()
    after_a_read.read_page("mail.example.com")
    result = await registry.run("adopt_portrait", {}, after_a_read)
    assert result["status"] == "waiting_for_the_user" and profile.text() == ""
    [proposal] = after_a_read.conversation.proposals
    assert proposal.summary == "Adopt the portrait of you written last night (A first portrait.)"

    await registry.run("adopt_portrait", {}, ctx(scheduled=True))
    assert profile.text() == ""

    await registry.run("adopt_portrait", {}, ctx())
    assert profile.text() == PORTRAIT


async def test_a_step_that_fails_leaves_the_others_running(tmp_path):
    book = ForesightBook(tmp_path / "foresight.json")
    book.update(NIGHT, expected=[{"what": "x", "confidence": 0.8, "hit": None}])
    model = FakeModel(guesses(("Asks for the wind", 0.8)), score=RuntimeError("usage limit"))
    night = foresight(tmp_path, model)

    await night.night(NIGHT, [], [], "", "")

    assert model.kinds() == ["score", "guesses"]
    assert book.day(NIGHT)["expected"][0]["hit"] is None and not book.day(NIGHT).get("scored")
    assert book.day(TODAY)["expected"][0]["what"] == "Asks for the wind"


async def test_foresight_is_built_with_the_dreams_and_every_request_reads_an_adopted_portrait(
    monkeypatch, data_dir
):
    off = settings_with(monkeypatch, FORESIGHT_ENABLED="true", DREAMS_ENABLED="false")
    assert main.build_foresight(off, FakeLLM([]), main.build_kept(off, None)) is None

    settings = settings_with(monkeypatch, FORESIGHT_ENABLED="true", DREAMS_ENABLED="true")
    kept = main.build_kept(settings, None)
    assert isinstance(main.build_foresight(settings, FakeLLM([]), kept), Foresight)
    assert kept.profile is not None and "portrait" not in await kept.prompt_text()
    kept.profile.propose(PORTRAIT, "A first portrait.", "2026-12-04")
    kept.profile.mark_asked("2026-12-05 07:30")
    kept.profile.adopt("2026-12-05")
    assert (await kept.prompt_text()).endswith(PORTRAIT)
    registry = main.build_registry(settings, None, httpx.AsyncClient(), FakeLLM([]), kept=kept)
    assert {"read_my_portrait", "adopt_portrait", "how_well_i_guess"} <= registry.names()
    assert registry.foresight is not None


def test_old_days_are_dropped(tmp_path):
    book = ForesightBook(tmp_path / "foresight.json")
    book.update(date(2026, 6, 1), gist="Old.")
    book.update(NIGHT, gist="Recent.")
    assert book.day(date(2026, 6, 1)) == {} and book.day(NIGHT) == {"gist": "Recent."}
