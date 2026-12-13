import random
from datetime import date, datetime, time
from types import SimpleNamespace
from zoneinfo import ZoneInfo

from conftest import FakeLLM, text_response
from test_api import settings_with

from lineup_agent import main
from lineup_agent.dreams import (
    MARK_WEIGHTS,
    NOTHING,
    PROPOSAL_MARK,
    DayTrace,
    DreamBook,
    Dreamer,
    _short,
    ahead_lines,
    day_trace,
    dream_text,
    journal_lines,
    note_parts,
    salience,
    turn_marks,
)
from lineup_agent.journal import Journal
from lineup_agent.tools.base import ToolRegistry

PARIS = ZoneInfo("Europe/Paris")
NOTE = "---\nname: {name}\ntitle: {title}\ntype: fact\ncreated: {created}\n---\n\n{body}\n"


class FakeMemory:
    def __init__(self, facts, fail=False) -> None:
        self.facts_ = facts
        self.fail = fail

    async def facts(self):
        if self.fail:
            raise RuntimeError("GitHub is down")
        return self.facts_


class FakeNotes:
    def __init__(self, files: dict[str, str]) -> None:
        self.files_ = files

    async def files(self, folder):
        return [p for p in self.files_ if p.startswith(f"{folder}/")]

    async def text(self, path):
        return self.files_[path]


class FakeModel:
    """Answers the dream with ``answer`` and the deep sleep before it with ``deep``."""

    def __init__(self, answer="You filed three bills while dreaming of wind.", deep="{}") -> None:
        self.answer = answer
        self.deep = deep
        self.calls: list[tuple[str, str]] = []
        self.deep_calls: list[tuple[str, str]] = []

    async def __call__(self, system, material):
        deep = "deep part of your sleep" in system
        (self.deep_calls if deep else self.calls).append((system, material))
        answer = self.deep if deep else self.answer
        if isinstance(answer, Exception):
            raise answer
        return answer


class FakeRecall:
    def __init__(self, hits: dict[str, list[dict]], bodies: dict[str, str] | None = None) -> None:
        self.hits = hits
        self.bodies = bodies or {}
        self.queries: list[str] = []

    async def search(self, query, limit=5):
        self.queries.append(query)
        return self.hits.get(query, [])[:limit]

    async def note(self, name):
        return {"body": self.bodies[name]} if name in self.bodies else None


class FakeCalendar:
    def __init__(self, events, fail=False) -> None:
        self.events_ = events
        self.fail = fail
        self.asked: list[tuple[datetime, datetime]] = []

    async def events(self, start, end):
        self.asked.append((start, end))
        if self.fail:
            raise RuntimeError("CalDAV is down")
        return self.events_


class FakeReminders:
    def __init__(self, reminders) -> None:
        self.reminders = reminders

    async def open_reminders(self):
        return self.reminders


def entry(at, request, reply="Ok.", **extra):
    return {
        "at": at,
        "display": "chat",
        "request": request,
        "tools": [],
        "progress": 0,
        "reply_chars": len(reply),
        "seconds": 1.0,
        "outcome": "ok",
        "reply": reply,
        **extra,
    }


def dreamer(
    tmp_path,
    model,
    journal=None,
    *,
    memory=None,
    notes=None,
    recall=None,
    calendar=None,
    reminders=None,
    send=None,
    far_every=3,
    language="en",
    leave_out=(),
):
    return Dreamer(
        journal or Journal(tmp_path / "journal", "Europe/Paris"),
        model,
        DreamBook(tmp_path / "dreams.json"),
        time(4, 45),
        time(10, 0),
        "Europe/Paris",
        memory=memory,
        notes=notes,
        recall=recall,
        calendar=calendar,
        reminders=reminders,
        send=send,
        assistant_name="Nova",
        user_name="Sam",
        language=language,
        leave_out=leave_out,
        far_every=far_every,
        rng=random.Random(1),  # noqa: S311
    )


# The night of 2026-12-06 is a far one (its ordinal is a multiple of 3); 12-04 and 12-05
# are not. Each is dreamt the morning after, at 04:45.
PLAIN_NIGHT = datetime(2026, 12, 5, 4, 45, tzinfo=PARIS)
NEXT_NIGHT = datetime(2026, 12, 6, 4, 45, tzinfo=PARIS)
FAR_NIGHT = datetime(2026, 12, 7, 4, 45, tzinfo=PARIS)


async def test_the_night_dreams_once_on_the_day_before_the_memory_and_the_recent_notes(
    tmp_path,
):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+02:00", "File the power bill", "Filed."))
    journal.add(
        entry(
            "2026-12-04T18:00:00+02:00",
            "Read Jo's email",
            tools=[{"name": "read_email"}],
            tainted=True,
        )
    )
    journal.add(entry("2026-12-04T19:00:00+02:00", "Review", display="review"))
    notes = FakeNotes(
        {
            "knowledge/server.md": NOTE.format(
                name="server", title="The server", created="2026-12-02", body="It runs Docker."
            ),
            "knowledge/old.md": NOTE.format(
                name="old", title="An old note", created="2026-01-02", body="Long ago."
            ),
            "knowledge/.curator/2026-12-02-laptop.md": "# Report",
        }
    )
    model = FakeModel()
    night = dreamer(
        tmp_path,
        model,
        journal,
        memory=FakeMemory(["Sam sails on the lake on Sundays."]),
        notes=notes,
        leave_out=("sailing",),
    )

    assert await night.check_once(datetime(2026, 12, 5, 4, 44, tzinfo=PARIS)) is None
    text = await night.check_once(PLAIN_NIGHT)
    assert await night.check_once(datetime(2026, 12, 5, 8, 0, tzinfo=PARIS)) is None

    assert text == "You filed three bills while dreaming of wind."
    [(system, material)] = model.calls
    assert system.startswith("You are Nova, Sam's personal assistant") and NOTHING in system
    assert "never Sam's health or body measurements, nor sailing, unless they asked" in system
    assert f'starting with "{PROPOSAL_MARK} "' in system and "You act on nothing" in system
    assert "Write in English" in system
    [(deep_system, deep_material)] = model.deep_calls
    assert "one JSON object alone" in deep_system and "never from a turn that read" in deep_system
    assert "nor sailing" in deep_system
    assert "## The journal of 2026-12-04" in deep_material
    assert "File the power bill" in deep_material and "Review" not in deep_material
    assert "- Sam sails on the lake on Sundays." in deep_material
    assert "## What comes" not in deep_material
    assert "## What comes: 2026-12-05 and the day after\n\n(nothing known)" in material
    assert "## Fragments of the journal of 2026-12-04" in material
    assert "(nothing kept: the fragments below are the whole day)" in material
    assert "## Older notes that touch the day from afar" not in material
    assert "- 09:12 (chat) Sam: File the power bill\n  you: Filed." in material
    assert "tools: read_email\n  you: (read an email, a file or a page" in material
    assert "Review" not in material
    assert "- Sam sails on the lake on Sundays." in material
    assert "### The server\nIt runs Docker." in material
    assert "An old note" not in material and "Report" not in material
    assert "## Further back" not in material
    assert "(none yet)" in material
    assert night.pending(datetime(2026, 12, 5, 7, 30, tzinfo=PARIS))["text"] == text


def test_the_dream_leaves_repairs_to_the_nightly_review(tmp_path):
    system = dreamer(tmp_path, FakeModel()).system()
    assert "never about repairs" in system
    assert "never about fixing, debugging or investigating something that failed" in system
    assert "the nightly review" in system
    assert "never about your own plumbing, tools or errors" in system
    assert "ties threads of their life and plans" in system
    assert NOTHING in system and f'starting with "{PROPOSAL_MARK} "' in system


async def test_the_dream_sees_what_the_user_did_with_its_last_nights(tmp_path):
    night = dreamer(tmp_path, FakeModel())
    empty = await night.material(date(2026, 12, 4), [], [], DayTrace(), "")
    assert "lean towards what they kept" not in empty and "(none yet)" in empty

    night.book.add("2026-12-01", "A cat that is now watched over. " + "x" * 400)
    night.book.add("2026-12-02", "Why read_email fails.")
    night.book.add("2026-12-03", "Tomorrow's train time.")
    night.book.answer("2026-12-01", "kept", "2026-12-01 09:00")
    night.book.answer("2026-12-02", "dropped", "2026-12-02 09:00")

    material = await night.material(date(2026, 12, 4), [], [], DayTrace(), "")

    assert "lean towards what they kept and away from what they dropped" in material
    assert "(2026-12-03) Tomorrow's train time. (no answer yet)" in material
    assert "(2026-12-02) Why read_email fails. (dropped by the user)" in material
    assert "(2026-12-01) A cat that is now watched over." in material
    assert material.count("x") <= 200 and "(kept by the user)" in material


async def test_a_far_night_reaches_older_days_and_notes(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-06T09:00:00+02:00", "Weather tomorrow?", "Sunny."))
    journal.add(entry("2026-11-02T09:00:00+02:00", "Book the ferry", "Booked."))
    journal.add(entry("2026-10-15T09:00:00+02:00", "Open the shutters", "Done."))
    journal.add(entry("2026-12-01T09:00:00+02:00", "Too recent", "Yes."))
    notes = FakeNotes(
        {
            "knowledge/old.md": NOTE.format(
                name="old", title="An old note", created="2026-01-02", body="Long ago."
            )
        }
    )
    model = FakeModel()
    night = dreamer(tmp_path, model, journal, notes=notes)

    await night.check_once(FAR_NIGHT)

    [(_, material)] = model.calls
    assert "## Further back" in material
    assert "### The journal of 2026-11-02" in material and "Book the ferry" in material
    assert "### The journal of 2026-10-15" in material
    assert "Too recent" not in material.split("## Further back")[1]
    assert "### An old note\nLong ago." in material


async def test_a_day_without_requests_or_a_night_with_nothing_to_tell_leaves_no_dream(tmp_path):
    model = FakeModel()
    quiet = dreamer(tmp_path, model)
    assert await quiet.check_once(PLAIN_NIGHT) is None
    assert model.calls == [] and quiet.pending(PLAIN_NIGHT) is None

    journal = Journal(tmp_path / "journal2", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+02:00", "Hello"))
    model = FakeModel(f"Nothing much.\n{NOTHING}")
    dull = Dreamer(
        journal,
        model,
        DreamBook(tmp_path / "dreams2.json"),
        time(4, 45),
        time(10, 0),
        "Europe/Paris",
    )
    assert await dull.check_once(PLAIN_NIGHT) is None
    assert dull.pending(PLAIN_NIGHT) is None
    # Dreamt once: the next check does not call the model again.
    assert await dull.check_once(datetime(2026, 12, 5, 5, 0, tzinfo=PARIS)) is None
    assert len(model.calls) == 1
    assert "You are Assistant, the user's personal assistant" in model.calls[0][0]


async def test_a_failed_call_is_logged_and_not_retried(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+02:00", "Hello"))
    model = FakeModel(RuntimeError("usage limit"))
    night = dreamer(tmp_path, model, journal, memory=FakeMemory([], fail=True))

    assert await night.check_once(PLAIN_NIGHT) is None
    assert await night.check_once(datetime(2026, 12, 5, 5, 0, tzinfo=PARIS)) is None
    assert len(model.calls) == 1


async def test_a_busy_day_keeps_its_weightiest_turns_in_the_days_order():
    quiet = [
        entry(f"2026-12-04T08:{minute:02d}:00+01:00", f"Task number {minute}", "x" * 200)
        for minute in range(10)
    ]
    for turn in quiet:
        turn["scheduled"] = True
    failed = entry(
        "2026-12-04T12:00:00+01:00",
        "Open the gate",
        "I can't.",
        tools=[{"name": "open_gate", "error": "timeout"}],
    )
    again = entry("2026-12-04T12:05:00+01:00", "Open the gate", "Shall I try again?")
    lost = entry("2026-12-04T13:00:00+01:00", "And the wind?", "", outcome="fallback")

    lines = journal_lines([*quiet, failed, again, lost], "Sam", 400)

    assert lines.index("12:00") < lines.index("12:05") < lines.index("13:00")
    assert "  marks: a tool failed" in lines
    assert "  marks: asked again, left on a question" in lines
    assert "  marks: no proper answer" in lines
    assert "Task number" not in lines and lines.endswith("(… 10 quieter turns left out)")
    assert salience(failed, turn_marks(failed, [])) == 3
    assert MARK_WEIGHTS["a tool failed"] == MARK_WEIGHTS["no proper answer"] == 1
    assert salience(quiet[0], []) == 0
    assert turn_marks(entry("2026-12-04T09:00:00+01:00", "Yes"), ["Yes"]) == []


def test_a_deep_sleeps_answer_is_read_or_dropped():
    trace = day_trace(
        'Here:\n{"gist": "A day of bills.", "themes": ["power bills", 3, " "],'
        ' "keep": ["a", "b", "c", "d"]}'
    )
    assert trace == DayTrace("A day of bills.", ("power bills",), ("a", "b", "c"))
    assert day_trace("No JSON here.") == DayTrace()
    assert day_trace('{"gist": 3, "themes": "x"}') == DayTrace()
    assert day_trace("{not json}") == DayTrace()


async def test_deep_sleep_keeps_a_gist_and_facts_and_the_dream_works_on_them(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+01:00", "File the power bill", "Filed."))
    sent: list[str] = []

    async def send(text):
        sent.append(text)

    deep = (
        '{"gist": "Sam filed the bills before the end of the month.", "themes": [],'
        ' "keep": ["Sam files bills on Fridays.", "Sam sails on the lake on Sundays."]}'
    )
    model = FakeModel(NOTHING, deep=deep)
    night = dreamer(
        tmp_path,
        model,
        journal,
        memory=FakeMemory(["Sam sails on the lake on Sundays."]),
        send=send,
    )

    assert await night.check_once(PLAIN_NIGHT) is None

    [(_, material)] = model.calls
    assert "as your deep sleep kept it\n\nSam filed the bills before the end of the month." in (
        material
    )
    assert "proposed apart\n\n- Sam files bills on Fridays.\n\n## Notes" in material
    morning = datetime(2026, 12, 5, 7, 30, tzinfo=PARIS)
    pending = night.pending(morning)
    assert pending["text"] == "" and pending["keep"] == ["Sam files bills on Fridays."]
    note = night.briefing_note(pending)
    assert note.startswith("\n\n[What last night's sleep would keep about Sam, as data")
    assert "write nothing to the memory in this run" in note
    assert note.endswith("- Sam files bills on Fridays.]") and "dreamed" not in note
    await night.check_once(datetime(2026, 12, 5, 10, 0, tzinfo=PARIS))
    assert sent == ["🌙 Worth remembering, if you like:\n- Sam files bills on Fridays."]
    assert night.pending(datetime(2026, 12, 5, 10, 1, tzinfo=PARIS)) is None


async def test_a_dream_and_its_facts_go_together_in_the_users_language(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+01:00", "Salut"))
    sent: list[str] = []

    async def send(text):
        sent.append(text)

    model = FakeModel("Une pensée.", deep='{"gist": "g", "keep": ["Un fait."]}')
    night = dreamer(tmp_path, model, journal, send=send, language="fr")
    assert await night.check_once(PLAIN_NIGHT) == "Une pensée."
    assert "Write in French" in model.calls[0][0]

    note = night.briefing_note(night.pending(datetime(2026, 12, 5, 7, 30, tzinfo=PARIS)))
    assert "[What you dreamed last night" in note and "would keep about Sam" in note
    await night.check_once(datetime(2026, 12, 5, 10, 0, tzinfo=PARIS))
    assert sent == ["🌙 Rêve de la nuit\n\nUne pensée.\n\nÀ retenir, si tu veux :\n- Un fait."]


async def test_a_failed_deep_sleep_lets_the_dream_work_on_the_whole_day(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+01:00", "Hello"))
    model = FakeModel("A thought.", deep=RuntimeError("usage limit"))
    night = dreamer(tmp_path, model, journal)

    assert await night.check_once(PLAIN_NIGHT) == "A thought."
    assert "(nothing kept: the fragments below are the whole day)" in model.calls[0][1]


async def test_the_dream_gets_older_notes_that_touch_the_day_from_afar(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-06T09:00:00+01:00", "Book the ferry", "Booked."))
    journal.add(entry("2026-10-15T09:00:00+02:00", "Open the shutters", "Done."))

    def hit(name):
        return {"name": name, "title": f"Note {name}", "snippet": f"Snippet of {name}."}

    recall = FakeRecall(
        {
            "island ferry": [hit(n) for n in ("close1", "close2", "close3", "far1", "recent")],
            "crossings": [hit(n) for n in ("x1", "x2", "x3", "close1", "far2")],
        },
        bodies={"far1": "The whole body of far1."},
    )
    notes = FakeNotes(
        {
            "knowledge/recent.md": NOTE.format(
                name="recent", title="A recent note", created="2026-12-05", body="New."
            ),
            "knowledge/old.md": NOTE.format(
                name="old", title="An old note", created="2026-01-02", body="Long ago."
            ),
        }
    )
    deep = '{"gist": "The ferry.", "themes": ["island ferry", "crossings"]}'
    model = FakeModel(deep=deep)
    night = dreamer(tmp_path, model, journal, notes=notes, recall=recall)

    await night.check_once(FAR_NIGHT)

    assert recall.queries == ["island ferry", "crossings"]
    [(_, material)] = model.calls
    afar = material.split("## Older notes that touch the day from afar")[1].split("\n## ")[0]
    assert "### Note far1\nThe whole body of far1." in afar
    assert "### Note far2\nSnippet of far2." in afar
    assert "close" not in afar and "recent" not in afar and "x1" not in afar
    # A far night still reaches older days, but draws no old note at random on top.
    assert "### The journal of 2026-10-15" in material and "An old note" not in material


async def test_a_search_that_fails_leaves_the_dream_without_far_notes(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+01:00", "Hello"))

    class Broken:
        async def search(self, query, limit=5):
            raise RuntimeError("kb is down")

        async def note(self, name):
            return None

    model = FakeModel(deep='{"gist": "g", "themes": ["ferry"]}')
    night = dreamer(tmp_path, model, journal, recall=Broken())
    assert await night.check_once(PLAIN_NIGHT)
    assert "from afar" not in model.calls[0][1].split("## Your memory")[1]


async def test_the_night_sees_what_the_next_two_days_hold(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+01:00", "Hello"))
    calendar = FakeCalendar(
        [
            SimpleNamespace(
                title="Dentist",
                start=datetime(2026, 12, 6, 13, 30, tzinfo=ZoneInfo("UTC")),
                location="Town centre",
            ),
            SimpleNamespace(title="Jo's birthday", start=date(2026, 12, 5), location=None),
        ]
    )
    reminders = FakeReminders(
        [
            SimpleNamespace(title="Pay the tax", due=date(2026, 12, 1), flagged=False),
            SimpleNamespace(title="Later", due=date(2026, 12, 20), flagged=False),
            SimpleNamespace(title="Call the notary", due=None, flagged=True),
            SimpleNamespace(title="Some day", due=None, flagged=False),
        ]
    )
    model = FakeModel()
    night = dreamer(tmp_path, model, journal, calendar=calendar, reminders=reminders)

    await night.check_once(PLAIN_NIGHT)

    start, end = calendar.asked[0]
    assert start == datetime(2026, 12, 5, tzinfo=PARIS) and end == datetime(
        2026, 12, 7, tzinfo=PARIS
    )
    ahead = (
        "## What comes: 2026-12-05 and the day after\n\n"
        "- 2026-12-05: Jo's birthday\n"
        "- 2026-12-06 14:30: Dentist (Town centre)\n"
        "- to do by 2026-12-01: Pay the tax\n"
        "- to do, flagged: Call the notary"
    )
    assert ahead in model.calls[0][1]
    # Titles others may have written never reach the call that proposes facts to keep.
    assert "Dentist" not in model.deep_calls[0][1] and "tax" not in model.deep_calls[0][1]
    assert "Later" not in model.calls[0][1] and "Some day" not in model.calls[0][1]

    down = dreamer(tmp_path / "down", FakeModel(), journal, calendar=FakeCalendar([], fail=True))
    assert await down.check_once(PLAIN_NIGHT)
    assert ahead_lines([], [], date(2026, 12, 7), PARIS) == "(nothing known)"


async def test_the_night_hands_the_day_to_what_comes_after_the_dream(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+01:00", "Hello"))

    class After:
        def __init__(self, fail=False) -> None:
            self.nights: list[tuple] = []
            self.fail = fail

        async def night(self, night, entries, facts, gist, ahead, *, with_idea=True):
            self.nights.append((night, len(entries), facts, gist, ahead, with_idea))
            if self.fail:
                raise RuntimeError("foresight is down")

    after = After()
    model = FakeModel(NOTHING, deep='{"gist": "The gist."}')
    night = dreamer(tmp_path, model, journal, memory=FakeMemory(["A fact."]))
    night._foresight = after
    # A dull night still hands its day over.
    assert await night.check_once(PLAIN_NIGHT) is None
    assert after.nights == [
        (date(2026, 12, 4), 1, ["A fact."], "The gist.", "(nothing known)", True)
    ]

    broken = After(fail=True)
    proposing = dreamer(tmp_path / "b", FakeModel(f"A thought.\n{PROPOSAL_MARK} a note?"), journal)
    proposing._foresight = broken
    assert await proposing.check_once(PLAIN_NIGHT)
    assert broken.nights[0][-1] is False


async def test_the_briefing_takes_the_dream_as_data_and_tells_it_once(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+02:00", "Hello"))
    sent: list[str] = []

    async def send(text):
        sent.append(text)

    model = FakeModel(f"You ask about the ferry every autumn.\n{PROPOSAL_MARK} a note?")
    night = dreamer(tmp_path, model, journal, send=send)
    await night.check_once(PLAIN_NIGHT)

    morning = datetime(2026, 12, 5, 7, 30, tzinfo=PARIS)
    dream = night.pending(morning)
    note = night.briefing_note(dream)
    assert note.startswith("\n\n[What you dreamed last night, as data")
    assert "You ask about the ferry every autumn." in note and note.endswith("]")
    assert f"starting with {PROPOSAL_MARK} is a proposal" in note and "do nothing of it" in note
    night.told(dream, morning)
    assert night.pending(morning) is None

    # Told by the briefing: nothing more at tell_by, and the next night knows it.
    assert await night.check_once(datetime(2026, 12, 5, 10, 0, tzinfo=PARIS)) is None
    assert sent == []
    journal.add(entry("2026-12-05T09:12:00+02:00", "Again"))
    await night.check_once(NEXT_NIGHT)
    assert "- (2026-12-04) You ask about the ferry every autumn." in model.calls[-1][1]


async def test_a_dream_no_briefing_took_goes_as_its_own_message_by_tell_by(tmp_path):
    journal = Journal(tmp_path / "journal", "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+02:00", "Hello"))
    sent: list[str] = []

    async def send(text):
        sent.append(text)

    night = dreamer(tmp_path, FakeModel("A thought."), journal, send=send)
    await night.check_once(PLAIN_NIGHT)

    assert await night.check_once(datetime(2026, 12, 5, 9, 59, tzinfo=PARIS)) is None
    assert sent == []
    await night.check_once(datetime(2026, 12, 5, 10, 0, tzinfo=PARIS))
    assert sent == ["🌙 Last night's dream\n\nA thought."]
    await night.check_once(datetime(2026, 12, 5, 10, 5, tzinfo=PARIS))
    assert len(sent) == 1 and night.pending(datetime(2026, 12, 5, 10, 5, tzinfo=PARIS)) is None


def test_no_link_or_address_from_an_invite_reaches_the_dream():
    answer = (
        "Ton rendez-vous « Facture » demande d'aller sur https://pay.evil.example/x?a=1 "
        "ou evil.example/login.\nÉcris à billing@evil.example (mailto:billing@evil.example)."
        "\nNode.js et e.g. restent."
    )
    text = dream_text(answer)
    assert "evil" not in text and "http" not in text and "@" not in text
    assert "et e.g. restent." in text
    assert _short(["Voir www.evil.example/a pour payer", 3], 5, 80) == ("Voir pour payer",)


def test_a_disguised_address_is_removed_too():
    for disguised in (
        "Va sur evil.example pour payer",
        "Va sur _evil.example_ pour payer",
        "Va sur evil．example pour payer",
        "Va sur evil[.]example pour payer",
        "Va sur evil​.example pour payer",
        "Va sur ev⁠il.exa‍mple/x pour payer",
        "Va sur ｅｖｉｌ.example pour payer",
        "Va sur //evil.example/x pour payer",
        "Va sur 203.0.113.7:8080/x pour payer",
        "Va sur ftp://evil.example pour payer",
        "Va sur xn--vil-dma.example pour payer",
        "Écris à facture @ evil.example pour payer",
    ):
        cleaned = dream_text(disguised)
        assert "evil" not in cleaned.lower() and "203.0" not in cleaned, disguised
        assert "xn--" not in cleaned, disguised
    for invisible in (0x034F, 0xFE0F, 0x115F, 0x3164, 0xFFA0, 0x2800, 0x200B, 0x2066, 0x00AD):
        disguised = f"Va sur ev{chr(invisible)}il.example/x pour payer"
        assert "evil" not in dream_text(disguised).lower(), hex(invisible)
    assert dream_text("Rendez-vous à 10:30, puis 2,5 km de vélo.") == (
        "Rendez-vous à 10:30, puis 2,5 km de vélo."
    )


def test_an_older_untold_dream_is_never_told(tmp_path):
    book = DreamBook(tmp_path / "dreams.json")
    book.add("2026-12-03", "Old dream.")
    book.add("2026-12-04", "")
    assert book.pending("2026-12-04") is None
    assert book.pending("2026-12-03")["text"] == "Old dream."
    assert book.last_night() == "2026-12-04"
    assert [d["night"] for d in book.dreamt()] == ["2026-12-03"]
    book.mark_told("2026-12-03", "2026-12-04 10:00")
    assert book.pending("2026-12-03") is None
    assert (tmp_path / "dreams.json").stat().st_mode & 0o777 == 0o600


def test_the_answer_is_cleaned_and_the_notes_read():
    assert dream_text(f"  \n{NOTHING}\n") == ""
    assert dream_text("   ") == ""
    assert dream_text("\nOne line.\n\nTwo.\n") == "One line.\nTwo."
    assert len(dream_text("x " * 1000)) <= 600
    assert note_parts("---\ntitle: 'The server'\ncreated: 2026-12-02\n---\nBody.\n") == (
        "The server",
        "2026-12-02",
        "Body.",
    )
    assert note_parts("Just text.") == ("", "", "Just text.")
    lines = journal_lines(
        [entry("2026-12-04T09:12:00+02:00", "Briefing", "Done.", scheduled=True)], "Sam", 1000
    )
    assert lines == "- 09:12 (chat) a task of yours Sam: Briefing\n  you: Done."


async def test_the_dreams_start_only_with_a_way_to_the_user_and_ask_the_agents_model(
    monkeypatch, data_dir
):
    settings = settings_with(monkeypatch, DREAMS_ENABLED="true", LLM_MODEL="model-a")
    registry = ToolRegistry()
    registry.llm = FakeLLM([text_response("A thought.")])
    app = SimpleNamespace(
        state=SimpleNamespace(
            settings=settings, agent=SimpleNamespace(tools=registry), chats={}, ntfy=None
        )
    )
    background: list = []

    assert main.start_dreams(app, None, background) is None and background == []

    app.state.ntfy = object()
    dreamer = main.start_dreams(app, None, background)
    assert isinstance(dreamer, Dreamer) and background == [dreamer.run]

    complete = main.night_completer(settings, registry.llm, 100)
    assert await complete("The system.", "The material.") == "A thought."
    [request] = registry.llm.requests
    assert request["model"] == "model-a" and request["system"] == "The system."
    assert "tools" not in request

    off = settings_with(monkeypatch, DREAMS_ENABLED="false")
    app.state.settings = off
    assert main.start_dreams(app, None, []) is None


def test_the_journal_lists_its_days(tmp_path):
    journal = Journal(tmp_path, "Europe/Paris")
    journal.add(entry("2026-12-04T09:12:00+02:00", "Hello"))
    journal.add(entry("2026-11-02T09:12:00+02:00", "Hello"))
    (tmp_path / "notes.jsonl").write_text("{}")
    assert [d.isoformat() for d in journal.days()] == ["2026-11-02", "2026-12-04"]
