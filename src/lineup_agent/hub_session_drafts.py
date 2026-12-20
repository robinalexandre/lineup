"""What the app sends a coding session about a pull request or a pipeline run
(docs/hub-api.md §8.5): a failed check with its log's tail, a review comment with its file
and lines, a conflict with the base branch, a question about one hunk of its diff, the
user's unresolved review notes on its diff (hub_pr_notes.py); and the session that works on
it.

The server writes the message from what the dev activity already holds (``hub_dev``), with
the rules of the handoff drafts (``hub_notes``): the lines it vouches for name only what it
derived and checked, and every text someone else wrote is quoted under a line saying it is
data. It finds the session whose branch and repository match on a computer the app may
drive, or where a new one can start. It queues nothing: the app shows the message and only
the user's tap sends it, through ``POST /sessions/remote/send`` or ``/start``
(hub_sessions_remote.py, the one module that writes the queue).
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any

from fastapi import APIRouter, Request, Response
from starlette.concurrency import run_in_threadpool

from lineup_agent import hub_dev, hub_pr_files, hub_pr_notes, hub_prs, hub_session_prs, redaction
from lineup_agent.hub import (
    ROUTE,
    AppDevice,
    HubError,
    choice_field,
    hub_store,
    invalid,
    not_found,
    read_json,
    respond,
)
from lineup_agent.hub_github import HostDown, HostRefused, HubGitHub, pull_ref, run_ref
from lineup_agent.hub_notes import pr_link, run_link, safe_line, safe_ref
from lineup_agent.hub_passkeys import positions_refusal
from lineup_agent.hub_sessions import Filters, SessionStore
from lineup_agent.i18n import strings
from lineup_agent.session_titles import title_text
from lineup_agent.tools.assistant_notes import REDACTED

router = APIRouter(prefix=ROUTE, include_in_schema=False)

KINDS = ("pr", "build")
TOPICS = ("ci", "comment", "conflict", "hunk", "notes", "batch")
# Several items of one pull request in one message: how many, which topics, and the characters
# of others' words (logs, comments) they share, so the message stays under what a send takes.
BATCH_ITEMS = 12
BATCH_TOPICS = ("ci", "comment", "conflict")
BATCH_CHARS = 12_000
BATCH_SHARE_MIN = 600
# A question about a hunk: the user's own words, and the hunk's code a message quotes.
QUESTION_CHARS = 2000
HUNK_LINES = 200
HUNK_CHARS = 12_000
# Review notes (hub_pr_notes.py): how many go in one message, the user's words they hold at
# most, and the code quoted for them all (each note at least NOTE_CODE_MIN). The rest wait
# for the next send; a message stays under the 20 000 characters a send takes.
NOTES_PER_MESSAGE = 30
NOTES_CHARS = 8000
NOTES_CODE_CHARS = 8000
NOTE_CODE_MIN = 240
# A question runs in plan mode: Claude may read, never edit (§8.4's permission_mode).
ASK_MODE = "plan"
# The tail of a failed step's log a message carries, and a comment's words.
LOG_LINES = 80
LOG_CHARS = 8000
COMMENT_CHARS = 4000
QUOTE_CHARS = 400
FAILED_STEPS = 6
STEP_ERRORS = 4
# Sessions looked at: those on the branch, and the latest ones for the folders of a repo.
BRANCH_SESSIONS = 50
RECENT_SESSIONS = 200
# A run that went wrong, in pr-watch's words.
FAILED_RUNS = frozenset({"failed", "partially succeeded"})
FAILED_STEP_STATES = frozenset({"failed", "issues", "canceled"})
_REF_NAME = re.compile(r"[A-Za-z0-9_.-]{1,40}")
_BUILD_NUMBER = re.compile(r"[A-Za-z0-9_.-]{1,40}")


@dataclass
class Message:
    """A message for a session: its text's parts, the repository and the branch."""

    head: str
    ask: str
    facts: list[str]
    fields: list[str] = field(default_factory=list)
    quoted: str = ""
    log: str = ""
    note: str = ""
    repo: str | None = None
    owner_repo: str | None = None
    branch: str | None = None
    pr_url: str | None = None
    # The user's own question, said before what others wrote.
    question: str = ""
    permission_mode: str | None = None
    # The short title a session started with this message shows: "#12 Fix the importer".
    title: str | None = None

    def text(self, data_head: str) -> str:
        return self.body(data_head, [f"{self.head} {self.ask}"])

    def body(
        self,
        data_head: str,
        lead: list[str] | None = None,
        skip_facts: int = 0,
        skip_fields: int = 0,
    ) -> str:
        """The message after its head, without the first ``skip_facts`` facts and
        ``skip_fields`` fields (the pull request's own, said once for a batch)."""
        parts = [*(lead or []), "\n".join(f"- {fact}" for fact in self.facts[skip_facts:])]
        if self.question:
            parts.append(self.question)
        data = [f"> {line}" for line in self.fields[skip_fields:] if line]
        if self.quoted:
            data += [f"> {line}" for line in self.quoted.split("\n")]
        if data or self.log:
            parts.append(data_head)
        if data:
            parts.append("\n".join(data))
        if self.log:
            parts.append(self.log)
        if self.note:
            parts.append(self.note)
        return "\n\n".join(part for part in parts if part)


def nothing_to_send(detail: str) -> HubError:
    return HubError(409, "nothing_to_send", detail)


def _quote(value: Any, limit: int = QUOTE_CHARS) -> str:
    return safe_line(value, limit)


def _block(text: str, limit: int) -> str:
    """Lines someone else wrote, kept as lines: no backtick (nothing closes a fence or opens
    code), cut at ``limit``."""
    text = text.replace("`", "'").strip()
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def _ref(repo: str, number: int, words: dict[str, str]) -> str:
    name = repo if _REF_NAME.fullmatch(repo) else None
    if number:
        return f"{name or 'PR'} #{number}"
    return name or words["the_pr"]


def _on(branch: str | None, words: dict[str, str]) -> str:
    return words["on_branch"].format(branch=branch) if branch else ""


def _log_block(details: dict[str, Any], words: dict[str, str], limit: int = LOG_CHARS) -> str:
    """The tail of the failed step's log, redacted on GitHub's read (``log_excerpt``), in a
    fence nothing inside can close."""
    log = details.get("log") if isinstance(details.get("log"), dict) else None
    text = log.get("text") if log else None
    if not isinstance(text, str) or not text.strip():
        return ""
    lines = text.replace("`", "'").split("\n")[-LOG_LINES:]
    while len("\n".join(lines)) > limit and len(lines) > 1:
        lines.pop(0)
    kept = "\n".join(lines)[-limit:]
    head = words["log_head"].format(lines=len(kept.split("\n")))
    return f"{head}\n\n```text\n{kept}\n```"


# --- A pull request ----------------------------------------------------------------------


def _pr_base(pr: dict[str, Any], d_words: dict[str, str]) -> Message:
    url = pr_link(pr["url"])
    branch, target = safe_ref(pr["source"]), safe_ref(pr["target"])
    host = "GitHub" if pr["host"] == "github" else "Azure DevOps"
    facts = [d_words["pr_fact"].format(host=host, url=url) if url else d_words["pr_unchecked"]]
    if branch and target:
        facts.append(d_words["branch_into"].format(branch=branch, target=target))
    ref = pull_ref(pr["url"])
    return Message(
        head="",
        ask="",
        facts=facts,
        fields=[f"{d_words['pr_title']}{_quote(pr['title'])}"],
        repo=pr["repo"] or None,
        owner_repo=f"{ref.owner}/{ref.repo}" if ref is not None else None,
        branch=branch,
        pr_url=url,
        title=_pr_title(pr),
    )


def _pr_title(pr: dict[str, Any]) -> str | None:
    """The pull request as a session's title: its number and its title."""
    number = f"#{pr['number']}" if pr.get("number") else ""
    return title_text(" ".join(p for p in (number, title_text(pr.get("title"))) if p)) or None


async def _ci(
    request: Request,
    view: hub_dev.DevView,
    ctx: hub_dev.Context,
    pr: dict[str, Any],
    name: Any,
    language: str,
    limit: int = LOG_CHARS,
) -> Message:
    words, d_words = strings(language).session_words, strings(language).draft_words
    failed = [check for check in pr["checks"] if check["state"] in hub_prs.FAILED]
    if name is not None:
        if not isinstance(name, str):
            raise invalid("check", "check is a check's name, as GET /dev gives it.")
        check = next((c for c in pr["checks"] if c["name"] == name), None)
        if check is None:
            raise not_found("No such check on this PR.")
        if check not in failed:
            raise nothing_to_send("This check did not fail.")
    elif failed:
        check = failed[0]
    else:
        raise nothing_to_send("No check of this PR failed.")
    message = _pr_base(pr, d_words)
    message.head = words["ci_head"].format(
        ref=_ref(pr["repo"], pr["number"], d_words), on=_on(message.branch, words)
    )
    message.ask = words["fix_ask"]
    message.fields.append(f"{words['check']}{_quote(check['name'])}")
    details: dict[str, Any] = {}
    if pr["host"] == "github":
        try:
            _, details = await hub_dev.check_job(request, view, ctx, pr["id"], check["name"])
        except HubError:
            details = {}
    job = details.get("job") if isinstance(details.get("job"), dict) else {}
    link = run_link(job.get("url") or check.get("link"))
    if link:
        message.facts.append(words["job_fact"].format(url=link))
    number = details.get("failed_step")
    steps = [s for s in details.get("steps") or [] if isinstance(s, dict)]
    step = next((s for s in steps if s.get("number") == number), None)
    if step is not None:
        message.fields.append(f"{words['step']}{_quote(step.get('name'))}")
    message.log = _log_block(details, words, limit)
    if not message.log:
        message.note = words["no_log"]
    return message


async def ci_message(
    request: Request,
    view: hub_dev.DevView,
    ctx: hub_dev.Context,
    pr_id: str,
    check: str,
    language: str,
) -> str:
    """The text of a failed check's message, as the draft shows it, for the one send the hub
    makes by itself (hub_session_ci_watch.py)."""
    message = await _ci(request, view, ctx, view.pr(pr_id, ctx), check, language)
    return message.text(strings(language).draft_words["data_head"])


def _seen_comment(
    view: hub_dev.DevView, ctx: hub_dev.Context, pr_id: str, change: dict[str, Any]
) -> tuple[str, dict[str, Any]]:
    """The PR's comment an unread line names, read or not since: same author, file and
    words (the line's excerpt, cut where the line was)."""
    state = view.status["states"].get(pr_id)
    entry = view.watch.records.get(pr_id) or view.watch.done.get(pr_id)
    if state is None and entry is not None:
        state = hub_prs.pr_state(pr_id, entry, view.watch, set(), set(), ctx.today)
    comments = state.seen.get("comments") if state is not None else None
    wanted = (change["excerpt"] or "").removesuffix("…")
    for key, comment in (comments if isinstance(comments, dict) else {}).items():
        if not isinstance(comment, dict):
            continue
        text = " ".join(str(comment.get("text") or "").split())
        same = (
            hub_prs.plain(comment.get("author"), 80) == (change["author"] or "")
            and (hub_prs.plain(comment["file"], 300) if comment.get("file") else None)
            == change["file"]
            and hub_prs.plain(text, hub_prs.EXCERPT).removesuffix("…").startswith(wanted)
        )
        if same:
            return str(key), comment
    return "", {}


async def _comment(
    request: Request,
    view: hub_dev.DevView,
    ctx: hub_dev.Context,
    pr: dict[str, Any],
    line: Any,
    language: str,
    limit: int = COMMENT_CHARS,
) -> Message:
    words, d_words = strings(language).session_words, strings(language).draft_words
    if not isinstance(line, str) or not line or len(line) > 1000:
        raise invalid("comment", "comment is a comment's text, as GET /dev gives it.")
    listed = next((c for c in pr["changes"] if c["kind"] == "comment" and c["text"] == line), None)
    # The app reads a PR it shows: its lines are gone by the tap, its comments are not.
    change = listed or hub_prs.pr_change(line)
    key, comment = ("", {})
    if change["kind"] == "comment" and change["author"]:
        key, comment = _seen_comment(view, ctx, pr["id"], change)
    if listed is None and not key:
        raise not_found("No such comment on this PR.")
    message = _pr_base(pr, d_words)
    message.head = words["comment_head"].format(
        ref=_ref(pr["repo"], pr["number"], d_words), on=_on(message.branch, words)
    )
    message.ask = words["comment_ask"]
    found: dict[str, Any] = {}
    ref = pull_ref(pr["url"])
    github: HubGitHub | None = getattr(request.app.state, "hub_github", None)
    kind, _, number = key.partition("/")
    if kind == "review" and number.isdigit() and ref is not None and github is not None:
        try:
            found = await github.review_comment(ref, int(number))
        except (HostDown, HostRefused):
            found = {}
    line_no, start = found.get("line"), found.get("start_line")
    if isinstance(line_no, int) and isinstance(start, int):
        message.facts.append(words["lines_fact"].format(start=start, line=line_no))
    elif isinstance(line_no, int):
        message.facts.append(words["line_fact"].format(line=line_no))
    if found.get("url"):
        message.facts.append(words["comment_fact"].format(url=found["url"]))
    # Only the server's own copies are quoted, never the line the app sent.
    source = comment if key else listed or {}
    author = comment.get("author") if key else source.get("author")
    message.fields.append(f"{words['author']}{_quote(author)}")
    path = found.get("file") or source.get("file")
    if path:
        message.fields.append(f"{words['file']}{_quote(path, 300)}")
    said = found.get("text") or (comment.get("text") if key else source.get("excerpt")) or ""
    message.quoted = _block(str(said), limit)
    return message


def _conflict(pr: dict[str, Any], language: str) -> Message:
    words, d_words = strings(language).session_words, strings(language).draft_words
    if not pr["conflicts"]:
        raise nothing_to_send("This PR has no conflict with its base branch.")
    message = _pr_base(pr, d_words)
    target = safe_ref(pr["target"])
    shown = f"`{target}`" if target else d_words["target_branch"]
    message.head = words["conflict_head"].format(
        ref=_ref(pr["repo"], pr["number"], d_words), target=shown, on=_on(message.branch, words)
    )
    message.ask = words["conflict_ask"].format(target=shown)
    notices = [c["text"] for c in pr["changes"] if c["kind"] == "conflict"]
    message.fields += [_quote(text) for text in notices[-2:]]
    return message


def _hunk_request(body: dict[str, Any]) -> tuple[str, int, str, str]:
    """The hunk the app shows (its file, its place in that file, the head commit the files
    were read at) and the user's question, "" to have it explained."""
    hunk = body.get("hunk")
    if not isinstance(hunk, dict):
        raise invalid("hunk", 'hunk is {"path", "index", "head"}, as the PR\'s files give them.')
    path, index, head = hunk.get("path"), hunk.get("index"), hunk.get("head")
    if not isinstance(path, str) or not path or len(path) > 1000:
        raise invalid("hunk", "hunk.path is a file's path, as GET /dev/prs/{id}/files gives it.")
    if not isinstance(index, int) or isinstance(index, bool) or not 0 <= index < 100_000:
        raise invalid("hunk", "hunk.index is the hunk's index in its file.")
    if not isinstance(head, str) or not hub_pr_files.HEAD.fullmatch(head):
        raise invalid("hunk", "hunk.head is the head commit the files were read at.")
    question = body.get("question")
    if question is not None and not isinstance(question, str):
        raise invalid("question", "question is the user's question, at most 2000 characters.")
    question = hub_prs.plain_lines(question or "", QUESTION_CHARS + 1).strip()
    if len(question) > QUESTION_CHARS:
        raise invalid("question", "question is the user's question, at most 2000 characters.")
    return path, index, head, question


def _code_block(lines: list[str], words: dict[str, str]) -> str:
    """The hunk as written, redacted whole, in a fence nothing inside can close."""
    kept = lines[:HUNK_LINES]
    text = redaction.redact(redaction.bounded("\n".join(kept), HUNK_CHARS), REDACTED)
    text = text.replace("`", "'")
    head = words["hunk_code_head"].format(lines=len(text.split("\n")))
    more = f"\n\n{words['hunk_cut']}" if len(lines) > len(kept) else ""
    return f"{head}\n\n```diff\n{text}\n```{more}"


async def _hunk(
    request: Request, pr: dict[str, Any], body: dict[str, Any], language: str
) -> Message:
    words, d_words = strings(language).session_words, strings(language).draft_words
    path, index, head, question = _hunk_request(body)
    files = await hub_pr_files.pr_files(request, pr)
    if files.head != head:
        raise HubError(
            409, "head_moved", "The PR's head moved since its files were read: read them again."
        )
    shown = next((f for f in files.files if f["path"] == path), None)
    hunk = shown["hunks"][index] if shown and index < len(shown["hunks"]) else None
    if hunk is None:
        raise not_found("No such hunk in this PR's files.")
    message = _pr_base(pr, d_words)
    message.head = words["hunk_head"].format(
        ref=_ref(pr["repo"], pr["number"], d_words), on=_on(message.branch, words)
    )
    message.ask = words["hunk_ask"]
    start = hunk["new_start"]
    end = start + max(hunk["new_lines"] - 1, 0)
    message.facts.append(words["hunk_fact"].format(start=start, end=end, head=head[:12]))
    message.fields.append(f"{words['file']}{_quote(path, 300)}")
    if hunk["section"]:
        message.fields.append(f"{words['section']}{_quote(hunk['section'], 200)}")
    message.question = (
        f"{words['question_head']}\n\n{question}" if question else words["explain_ask"]
    )
    message.log = _code_block(hunk["lines"], words)
    message.permission_mode = ASK_MODE
    return message


def _note_place(note: dict[str, Any], words: dict[str, str]) -> str:
    start, end = note["start_line"], note["end_line"]
    old = note["side"] == "LEFT"
    if start == end:
        place = words["note_old_line" if old else "note_line"].format(line=start)
    else:
        place = words["note_old_lines" if old else "note_lines"].format(start=start, end=end)
    if note["outdated"]:
        place += words["note_outdated"].format(head=note["head"][:12])
    return place


def _note_code(code: list[str], budget: int) -> tuple[str, bool]:
    """A note's lines as written, redacted whole, at most ``budget`` characters."""
    kept: list[str] = []
    used = 0
    for line in code:
        if kept and used + len(line) + 1 > budget:
            break
        kept.append(line)
        used += len(line) + 1
    text = redaction.redact(redaction.bounded("\n".join(kept), budget), REDACTED)
    return text.replace("`", "'"), len(kept) < len(code)


async def _notes(request: Request, pr: dict[str, Any], language: str) -> tuple[Message, list[str]]:
    """The PR's unresolved notes in one message, placed on its files now; the notes it holds.
    The user's words come first, numbered, then each note's file and code as data."""
    words, d_words = strings(language).session_words, strings(language).draft_words
    store = hub_pr_notes.store_of(request)
    notes, head = await hub_pr_notes.placed(request, pr, store, strict=True)
    waiting = sorted(
        (hub_pr_notes.shown(n) for n in notes if n.get("resolved_at") is None),
        key=lambda n: (n["path"], n["side"] != "RIGHT", n["start_line"]),
    )
    if not waiting:
        raise nothing_to_send("This PR has no unresolved note.")
    taken: list[dict[str, Any]] = []
    said = 0
    for note in waiting:
        if taken and (len(taken) >= NOTES_PER_MESSAGE or said + len(note["text"]) > NOTES_CHARS):
            break
        taken.append(note)
        said += len(note["text"])
    message = _pr_base(pr, d_words)
    message.head = words["notes_head"].format(
        ref=_ref(pr["repo"], pr["number"], d_words), on=_on(message.branch, words)
    )
    message.ask = words["notes_ask"]
    if message.title:
        message.title = title_text(words["notes_title"].format(pr=message.title))
    message.facts.append(words["notes_fact"].format(count=len(taken), head=(head or "")[:12]))
    listed = []
    for number, note in enumerate(taken, 1):
        lines = note["text"].split("\n")
        body = "\n".join([lines[0], *(f"   {line}" for line in lines[1:])])
        place = _note_place(note, words)
        listed.append(words["note_item"].format(number=number, place=place, text=body))
    left = len(waiting) - len(taken)
    more = f"\n\n{words['notes_left'].format(count=left)}" if left else ""
    message.question = f"{words['notes_heading']}\n\n" + "\n".join(listed) + more
    budget = max(NOTE_CODE_MIN, NOTES_CODE_CHARS // len(taken))
    blocks = []
    for number, note in enumerate(taken, 1):
        code, cut = _note_code(note["code"], budget)
        head_line = words["note_code_head"].format(number=number)
        block = f"{head_line}\n> {words['file']}{_quote(note['path'], 300)}\n\n```diff\n{code}\n```"
        blocks.append(block + (f"\n\n{words['hunk_cut']}" if cut else ""))
    message.log = "\n\n".join(blocks)
    return message, [note["id"] for note in taken]


def _batch_items(body: dict[str, Any]) -> list[dict[str, Any]]:
    """The items the app selected: each a topic and what names it (a check, a comment's
    text), none twice."""
    items = body.get("items")
    if not isinstance(items, list) or not 2 <= len(items) <= BATCH_ITEMS:
        raise invalid("items", f"items are 2 to {BATCH_ITEMS} items of the pull request.")
    seen: set[tuple[str, str]] = set()
    for item in items:
        if not isinstance(item, dict):
            raise invalid("items", "An item is {topic, check} or {topic, comment} or {topic}.")
        topic = choice_field(item, "topic", BATCH_TOPICS)
        named = {"ci": "check", "comment": "comment"}.get(topic)
        name = item.get(named) if named else ""
        if not isinstance(name, str) or (named and not name):
            raise invalid("items", f"An item of topic {topic} names its {named}.")
        if (topic, name) in seen:
            raise invalid("items", "An item is sent once.")
        seen.add((topic, name))
    return items


async def _batch(
    request: Request,
    view: hub_dev.DevView,
    ctx: hub_dev.Context,
    pr: dict[str, Any],
    body: dict[str, Any],
    language: str,
) -> Message:
    """Several of the PR's failed checks, review comments and its conflict as one message,
    each item numbered with its own facts and others' words quoted as data. Every item is
    built as when sent alone, so one the PR no longer has refuses the whole message."""
    words, d_words = strings(language).session_words, strings(language).draft_words
    items = _batch_items(body)
    share = max(BATCH_SHARE_MIN, BATCH_CHARS // len(items))
    base = _pr_base(pr, d_words)
    target = safe_ref(pr["target"])
    shown = f"`{target}`" if target else d_words["target_branch"]
    sections = []
    for number, item in enumerate(items, 1):
        if item["topic"] == "ci":
            message = await _ci(
                request, view, ctx, pr, item["check"], language, min(share, LOG_CHARS)
            )
            label = words["batch_ci"].format(check=_quote(item["check"], 80))
        elif item["topic"] == "comment":
            message = await _comment(
                request, view, ctx, pr, item["comment"], language, min(share, COMMENT_CHARS)
            )
            label = words["batch_comment"]
        else:
            message = _conflict(pr, language)
            label = words["batch_conflict"].format(target=shown)
        item_head = words["batch_item"].format(number=number, label=label)
        sections.append(
            message.body(
                d_words["data_head"],
                [item_head],
                skip_facts=len(base.facts),
                skip_fields=len(base.fields),
            )
        )
    base.head = words["batch_head"].format(
        ref=_ref(pr["repo"], pr["number"], d_words), on=_on(base.branch, words)
    )
    base.ask = words["batch_ask"]
    base.facts.append(words["batch_fact"].format(count=len(items)))
    base.question = "\n\n".join(sections)
    return base


# --- A pipeline run ----------------------------------------------------------------------


async def _run(request: Request, view: hub_dev.DevView, build_id: str, language: str) -> Message:
    words, d_words = strings(language).session_words, strings(language).draft_words
    row = view.row("builds", build_id)
    build = next(b for b in view.builds if b["id"] == build_id)
    if build["status"] not in FAILED_RUNS:
        raise nothing_to_send("This run did not fail.")
    branch = safe_ref(build["branch"]) if build["branch"] else None
    number = build["number"] if _BUILD_NUMBER.fullmatch(build["number"] or "") else None
    on = _on(branch, words)
    head = (
        words["run_head"].format(number=number, on=on)
        if number
        else words["run_head_plain"].format(on=on)
    )
    url = run_link(build["url"])
    facts = [d_words["run_fact"].format(url=url) if url else d_words["run_unlinked"]]
    facts.append(d_words["status"].format(status=build["status"]))
    if branch:
        facts.append(d_words["branch"].format(branch=branch))
    fields = [
        f"{d_words['pipeline']}{_quote(build['pipeline'], 80)}",
        f"{d_words['commit']}{_quote(build['commit'], 160)}" if build["commit"] else "",
    ]
    steps, _, _ = await hub_dev.build_steps(request, row)
    failed = [s for s in steps if s["state"] in FAILED_STEP_STATES][:FAILED_STEPS]
    for step in failed:
        where = " › ".join(part for part in (step["job"], step["name"]) if part)
        fields.append(f"{words['step']}{_quote(where)}")
        fields += [f"{words['error']}{_quote(error)}" for error in step["errors"][:STEP_ERRORS]]
    ref = run_ref(build["url"])
    return Message(
        head=head,
        ask=words["fix_ask"],
        facts=facts,
        fields=fields,
        note="" if failed else words["no_steps"],
        repo=build["repo"] or None,
        owner_repo=f"{ref.owner}/{ref.repo}" if ref is not None else None,
        branch=branch,
    )


# --- The session -------------------------------------------------------------------------


def _runners(request: Request) -> set[str]:
    return {
        device.machine
        for device in hub_store(request).devices()
        if device.kind == "runner" and device.revoked_at is None and device.machine
    }


def _folders(recent: list[dict[str, Any]], repo: str | None, owner_repo: str | None) -> set[str]:
    """The folder names a repository is worked in: its own name, and the folders of the
    sessions that opened a pull request on it (a clone under another name, a worktree)."""
    folders = {repo.casefold()} if repo else set()
    wanted = owner_repo.casefold() if owner_repo else None
    for session in recent:
        linked = any(
            isinstance(p, dict) and str(p.get("repo") or "").casefold() == wanted
            for p in session.get("prs") or []
        )
        if wanted and linked and session.get("repo"):
            folders.add(session["repo"].casefold())
    return folders


def _same_repo(session: dict[str, Any], folders: set[str], message: Message) -> bool:
    if (session.get("repo") or "").casefold() in folders:
        return True
    wanted = message.owner_repo.casefold() if message.owner_repo else None
    for linked in session.get("prs") or []:
        if not isinstance(linked, dict):
            continue
        if message.pr_url and linked.get("url") == message.pr_url:
            return True
        if wanted and str(linked.get("repo") or "").casefold() == wanted:
            return True
    return False


def find_target(
    store: SessionStore, machines: list[dict[str, Any]], message: Message
) -> dict[str, Any]:
    """The newest session on the branch, in the repository, on a computer the app may drive;
    else a computer that offers a folder of that repository to start one in; else why not."""
    ready = [m for m in machines if m.get("ready")]
    names = {m["machine"] for m in ready}
    recent, _ = store.summaries(Filters(kind="all"), RECENT_SESSIONS)
    folders = _folders(recent, message.repo, message.owner_repo)
    if message.branch and folders:
        on_branch, _ = store.summaries(Filters(kind="all", branch=message.branch), BRANCH_SESSIONS)
        for session in on_branch:
            if session["machine"] in names and _same_repo(session, folders, message):
                return {"session": session, "start": None, "reason": None}
    if not ready:
        return {"session": None, "start": None, "reason": "no_computer"}
    if not message.branch:
        return {"session": None, "start": None, "reason": "no_branch"}
    for machine in ready:
        for offered in machine.get("repos") or []:
            folder = offered.get("id") if isinstance(offered, dict) else None
            if isinstance(folder, str) and folder.casefold() in folders:
                # The default branch is the folder's own checkout: no worktree for it.
                branch = None if message.branch in hub_prs.MAIN_BRANCHES else message.branch
                start = {"machine": machine["machine"], "repo": folder, "branch": branch}
                return {"session": None, "start": start, "reason": None}
    return {"session": None, "start": None, "reason": "no_folder"}


# --- The route ---------------------------------------------------------------------------


@router.post("/sessions/remote/draft")
async def session_draft(request: Request, device: AppDevice) -> Response:
    """The message the app offers to send a session about a PR or a run, and where it would
    go; nothing is queued."""
    state = request.app.state
    store: SessionStore | None = getattr(state, "hub_sessions", None)
    queue = getattr(state, "hub_sessions_remote", None)
    if store is None or queue is None:
        raise not_found("This server serves no coding sessions.")
    if getattr(state, "hub_pr_snapshot", None) is None:
        raise not_found("This server follows no pull requests nor pipeline runs.")
    body = await read_json(request)
    about = body.get("about")
    if not isinstance(about, dict):
        raise invalid("about", 'about is {"kind", "id"}.')
    kind = choice_field(about, "kind", KINDS)
    item_id = about.get("id")
    if not isinstance(item_id, str) or not item_id or len(item_id) > 200:
        raise invalid("about", "about.id is the item's id, as GET /dev gives it.")
    topic = choice_field(body, "topic", TOPICS)
    if kind == "build" and topic != "ci":
        raise invalid("topic", "A pipeline run takes the topic ci only.")
    language = getattr(getattr(state, "settings", None), "language", "en")
    ctx = hub_dev.context_of(request)
    view = await hub_dev.dev_view(request, ctx)
    sent_notes: list[str] | None = None
    if kind == "build":
        message = await _run(request, view, item_id, language)
    else:
        pr = view.pr(item_id, ctx)
        if topic == "ci":
            message = await _ci(request, view, ctx, pr, body.get("check"), language)
        elif topic == "comment":
            message = await _comment(request, view, ctx, pr, body.get("comment"), language)
        elif topic == "hunk":
            message = await _hunk(request, pr, body, language)
        elif topic == "notes":
            message, sent_notes = await _notes(request, pr, language)
        elif topic == "batch":
            message = await _batch(request, view, ctx, pr, body, language)
        else:
            message = _conflict(pr, language)
    machines = await run_in_threadpool(
        queue.machines, _runners(request), {row["machine"] for row in store.uploads()}
    )
    target = await run_in_threadpool(find_target, store, machines, message)
    if target["session"] is not None:
        index = hub_session_prs.index_of(view.watch, view.status["states"])
        await run_in_threadpool(hub_session_prs.enrich, store, [target["session"]], index)
    refusal = positions_refusal(request, device)
    text = message.text(strings(language).draft_words["data_head"])
    if message.title:
        # An app that sends the text as it is to /start gets the title without passing it.
        queue.offer_title(text, message.title)
    content = {
        "about": {"kind": kind, "id": item_id},
        "topic": topic,
        "text": text,
        "title": message.title,
        "repo": message.repo,
        "branch": message.branch,
        **target,
        "can_send": refusal is None,
        "refusal": refusal.code if refusal is not None else None,
    }
    if message.permission_mode is not None:
        content["permission_mode"] = message.permission_mode
    if sent_notes is not None:
        content["notes"] = sent_notes
    return respond(request, content)
