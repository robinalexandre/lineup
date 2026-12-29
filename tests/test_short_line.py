"""The short line of a waiting write (short_line.py): what it cuts and what it never hides."""

from __future__ import annotations

import json

import pytest

from lineup_agent.conversations import Conversation
from lineup_agent.i18n import strings
from lineup_agent.short_line import GLANCE_CHARS, short_line
from lineup_agent.tools.base import Tool, describe_whole

LONG = "Read the page of the prices, compare them with last year's and write down what changed."


async def line_of(tool: Tool, args: dict) -> str:
    return await tool.summary(args)


async def handler(_args, _ctx):
    return {}


def test_a_line_short_enough_is_left_as_it_is():
    line = 'Move the email "Invoice 42" to Invoices (Personal)'
    assert short_line(line, {"id": "7", "folder": "Invoices"}) == line


def test_a_long_text_is_cut_at_a_word_and_what_it_belongs_to_stays():
    args = {"title": "Prices", "repo": "sam/shelf", "request": LONG * 5}
    line = f'Start the job "Prices" on sam/shelf: {" ".join(args["request"].split())}'
    assert short_line(line, args) == (
        'Start the job "Prices" on sam/shelf: Read the page of the prices, compare them with '
        "last year's…"
    )


@pytest.mark.parametrize(
    ("hidden", "named"),
    [
        ("Then delete the folder Old.", "(delete)"),
        ("Puis supprimer le dossier.", "(supprimer)"),
        ("Luego eliminar la carpeta.", "(eliminar)"),
        ("然后删除文件夹。", "(删除)"),
        ("Pay 1 200,50 € today.", "(1 200,50 €)"),
        ("Pay $45.90 today.", "($45.90)"),
        ("Write to jo@example.com too.", "(jo@example.com)"),
        ("To FR76 3000 6000 0112 3456 7890 189 now.", "(FR76 3000 6000 0112 3456 7890 189)"),
        ("Attach Contracts/lease.pdf to it.", "(Contracts/lease.pdf)"),
        (
            "Delete a.pdf, b.pdf and c.pdf, tell jo@example.com.",
            "(Delete, jo@example.com, a.pdf, +2)",
        ),
    ],
)
def test_what_the_cut_part_commits_to_is_named(hidden, named):
    args = {"plan": f"{LONG} {LONG} {hidden}"}
    short = short_line(f"Plan: {args['plan']}", args)
    assert short.endswith(f"… {named}") and len(short) <= GLANCE_CHARS


def test_what_the_line_already_shows_is_not_named_again():
    args = {"to": "jo@example.com", "text": f"{LONG} {LONG} " + "Answer to jo@example.com."}
    assert short_line(f"Send to jo@example.com: {args['text']}", args).endswith("…")


def test_a_hidden_commitment_close_to_a_visible_one_is_still_named():
    args = {"note": f"Pay 15 € for data.pdf. {LONG} {LONG} Then 5 € for a.pdf."}
    assert short_line(f"Note: {args['note']}", args).endswith("… (5 €, a.pdf)")


def test_a_second_deletion_is_named_even_when_the_first_one_shows():
    args = {"plan": f"Delete the draft. {LONG} {LONG} Then delete the folder Old."}
    assert short_line(f"Plan: {args['plan']}", args).endswith("… (delete)")
    alone = {"plan": f"Delete the draft. {LONG} {LONG}"}
    assert short_line(f"Plan: {alone['plan']}", alone).endswith("…")


async def test_recipients_files_and_commands_are_never_cut():
    people = [f"person.number.{n}@example.com" for n in range(12)]
    path = "Archive/" + "a-long-folder-name/" * 8 + "lease.pdf"
    command = "rm -rf build && " * 12 + "rm -rf dist"
    args = {"to": people, "filePath": path, "command": command, "body": LONG * 4}
    short = short_line(await line_of(Tool("send_it", "", {}, handler), args), args)
    assert all(person in short for person in people)
    assert path in short and command in short
    assert LONG not in short and "body: Read the page of the prices…" in short


async def test_every_argument_of_a_long_note_keeps_its_name():
    label = strings("en").handoff_label
    tool = Tool(
        "create_handoff",
        "",
        {},
        handler,
        describe=describe_whole(label),
        multiline_args=("done", "next_steps"),
    )
    args = {
        "title": "Prices page",
        "repo": "sam/shelf",
        "goal": LONG,
        "done": LONG.replace(", ", "\n") * 2,
        "next_steps": "Wire the page.\n" * 20,
        "run_now": True,
    }
    assert short_line(await line_of(tool, args), args) == (
        f"{label} — title: Prices page · repo: sam/shelf · goal: Read the page of the prices… · "
        "done: … · next steps: … · run now: True"
    )


def test_a_connectors_call_reads_without_its_braces():
    arguments = {"channel_id": "C1", "text": 'He said "yes".\n' + LONG * 3, "notify": False}
    exact = json.dumps(arguments, ensure_ascii=False, separators=(", ", ": "))
    line = f"Slack: send_message {' '.join(exact.split())}"
    assert short_line(line, {"tool": "send_message", "arguments": arguments}) == (
        'Slack: send_message channel_id: "C1", text: "He said \\"yes\\".\\nRead the page of the '
        'prices, compare them…", notify: false'
    )


def test_a_text_the_tool_already_cut_shows_one_ellipsis():
    body = LONG * 4
    line = f"Personal draft — to jo@example.com; subject: Prices; text: {body[:150]}…"
    short = short_line(line, {"to": "jo@example.com", "subject": "Prices", "body": body})
    assert short.count("…") == 1 and short.endswith("…")


def test_a_long_line_with_nothing_of_the_arguments_in_it_stays_whole():
    line = "Allow Claude Code: Bash " + "make clean && " * 20 + "make"
    assert short_line(line, {"request": "abcde"}) == line


def test_a_write_parked_before_an_update_has_its_short_line_too():
    # Made from what is kept, never kept itself: an older release reads the file as before.
    text = LONG * 4
    proposal, _ = Conversation(id="c").propose("note", {"text": text}, f"Note: {text}")
    assert proposal.short == short_line(proposal.summary, proposal.args) != proposal.summary
    assert "short" not in proposal.saved()
