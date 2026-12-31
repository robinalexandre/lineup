"""A chat with the agent in a messaging app: what a channel must do, whichever app it is.

A channel is one conversation with the user in one app (their WhatsApp chat through a
WAHA gateway, a Telegram bot...). It brings the user's messages, with the files they
carry and the message they reply to, and sends the agent's words, files and choices.
``chat_session.ChatSession`` sits on top of it and is the same for every channel: it runs
the agent, lists what waits for the user's go, sends the choices and runs what the user
picked. To add an app, write a class with the methods of ``ChatChannel`` and build it in
``main.build_channels``; ``whatsapp.py`` and ``telegram.py`` are the two examples.

What a channel promises:

- Only the user reaches the agent through it. A message, a vote or a tap from anyone else
  is dropped before the handler hears of it.
- Its own messages are never taken for the user's.
- A message that replies to (or forwards) another comes with that one quoted as data,
  and says whose it was: "own" for one of the agent's, "other" for anything else. Others'
  words may be in there, so the session makes writes wait for the user's go.
- Sending fails with ``httpx.HTTPError``; hints (typing, marks) never raise.

With a voice (a ``Speaker``, speech.py), a voice message of the user's is answered by
one: the agent is asked to put what is to be heard between ``<voice>`` tags and to leave
outside them what reads better than it sounds (a list, a link, figures to copy), which
follows in writing. When no voice note can be had, the whole answer goes in writing, as
for a typed message. A channel that can send a voice note calls ``send_answer``.
"""

from __future__ import annotations

import logging
import re
from collections.abc import Awaitable, Callable, Coroutine
from contextlib import AbstractAsyncContextManager
from typing import Any, Protocol

import httpx

from lineup_agent.conversations import Attachment, inert_quote
from lineup_agent.hub_store import hide_pairing_codes

log = logging.getLogger(__name__)

# What a mark on a message says (a reaction, where the app has them): the agent waits for
# the user's answer there, acted on it, or failed to.
WAITING, DONE, FAILED = "waiting", "done", "failed"

# For the model: a file sent with no words, and what comes before a voice message's text.
NO_CAPTION = "(file sent without a message)"
VOICE_NOTE = "[Voice message from the user, transcribed automatically: words may be misheard]"
MAX_QUOTE_CHARS = 1500
# For the model, after VOICE_NOTE, when its answer can go back as a voice note.
SPOKEN_NOTE = (
    "[Your answer goes back as a voice message. Put what is to be heard between <voice> "
    "and </voice>: plain spoken sentences, two or three, at most {max_chars} characters, "
    "no formatting, emoji, link or list, times and figures as they are said. Anything that "
    "reads better than it sounds (a list, a link, a poll's options, figures or a code to "
    "copy, a command) goes after </voice>, in writing, and the voice only points to it. "
    "That written part is optional and as short as any chat message, five lines at most: "
    "never what the voice said again, nor details they didn't ask for. "
    "Nothing to say aloud: no voice tags.]"
)
# The file name a voice note is sent under.
VOICE_FILENAME = "reply.ogg"
VOICE_MIMETYPE = "audio/ogg; codecs=opus"
_VOICE = re.compile(r"<voice>(.*?)</voice>", re.DOTALL | re.IGNORECASE)
_VOICE_TAG = re.compile(r"</?voice>", re.IGNORECASE)
_BEFORE_MAX, _AFTER_MAX = SPOKEN_NOTE.split("{max_chars}")
_VOICE_HEAD = re.compile(
    rf"{re.escape(VOICE_NOTE)}\n(?:{re.escape(_BEFORE_MAX)}\d+{re.escape(_AFTER_MAX)}\n)?"
)
_PAIRING_LINK = re.compile(r"hub://pair\?\S+")
# A thanks or a feeling put on a message that asked nothing: there is nothing to answer.
THANKS_EMOJIS = frozenset(
    {"🙏", "❤️", "❤", "😍", "🥰", "😊", "😘", "🤩", "👏", "💪", "🎉", "🔥", "😂", "🤣", "💯"}
)

# How the agent reacts to the message it answers, in a chat that shows it (hub_chat.py).
_REACT = re.compile(r"<react>([^<]*)</react>\s*", re.IGNORECASE)
_REACT_TAG = re.compile(r"</?react>", re.IGNORECASE)
# The expression the agent gives its face with an answer, in the app's chat (prompts.py).
_FACE = re.compile(r"[ \t]*<face>\s*([\w-]{1,24})\s*</face>", re.IGNORECASE)
_FACE_TAG = re.compile(r"</?face>", re.IGNORECASE)
# An expression the agent asks to add to its face (hub_identity.grow_face): what it looks
# like between the tags, its name and how it moves as attributes.
_NEW_FACE = re.compile(r"[ \t]*<newface\b([^<>]*)>([^<]*)</newface>", re.IGNORECASE)
_NEW_FACE_TAG = re.compile(r"</?newface\b[^<>]*>", re.IGNORECASE)
_ATTRIBUTE = re.compile(r"""(\w+)\s*=\s*["']([^"']*)["']""")
_PICTOGRAPH = "[\u2190-\u21ff\u2300-\u27bf\u2b00-\u2bff\U0001f000-\U0001f3fa\U0001f400-\U0001faff]"
_ONE_PICTOGRAPH = rf"{_PICTOGRAPH}\ufe0f?[\U0001f3fb-\U0001f3ff]?"
# One emoji, those joined into one (a family, a heart on fire) included.
_EMOJI = re.compile(rf"{_ONE_PICTOGRAPH}(?:\u200d{_ONE_PICTOGRAPH}){{0,4}}")

Transcribe = Callable[[bytes], Awaitable[str]]
# Sends a voice note (the Speaker's audio), quoting ``reply_to`` when given; ``said`` is its text,
# for the channel to remember. Returns the new message's id.
SendVoice = Callable[[bytes, str | None, str], Awaitable[str | None]]
Send = Callable[[str, str | None], Awaitable[str | None]]


class Speaker(Protocol):
    """What turns a reply into a voice note (speech.ElevenLabs)."""

    # The longest spoken part it takes; a longer one goes in writing.
    max_chars: int

    async def speak(self, text: str) -> bytes | None:
        """Audio saying text, in the format the channel plays (Ogg Opus in the messaging
        apps, MP3 in the Lineup app), or None when there is none to be had."""
        ...


class ChatHandler(Protocol):
    """What a channel calls; ``ChatSession`` is the one implementation."""

    async def answer(self, text: str, files: list[Attachment] | None, quoted: str) -> str:
        """The agent's reply to a message of the user's. ``quoted``: "" for their own
        words alone, "own" when it quotes one of the agent's messages, "user" when it
        quotes a text the user typed themselves in this chat (their own words, so not
        quoted), "forwarded" when the message itself is a forward (someone else's words:
        the turn is tainted, so it approves nothing), "other" when it quotes anything else."""
        ...

    async def after_reply(self) -> None:
        """Called once the reply went out: the choices it announced are sent now."""
        ...

    async def chose(self, choice_id: str, selected: list[str]) -> None:
        """The options now picked in a choice the channel sent (``send_choices``), each
        time they change: every ticked option for a choice that takes several, the one
        tapped (or none, when taken back) for a single choice."""
        ...


class ChatChannel(Protocol):
    # Used in settings, logs and the conversation's id ("whatsapp", "telegram").
    name: str
    # How many options one choice can hold, and how long an option can be.
    max_options: int
    option_chars: int

    def bind(self, handler: ChatHandler) -> None:
        """Who answers; called once, before the tasks start."""
        ...

    def tasks(self) -> list[Coroutine[Any, Any, None]]:
        """The loops that receive (messages, votes), run for as long as the agent does."""
        ...

    async def send(self, text: str, reply_to: str | None = None) -> str | None:
        """Send text, quoting the message ``reply_to`` when given; the new message's id."""
        ...

    async def send_file(self, file: Attachment) -> None: ...

    async def send_choices(
        self, question: str, options: list[str], multiple: bool = True
    ) -> str | None:
        """A question the user answers by tapping (a poll, buttons); its id, which
        ``ChatHandler.chose`` gets back. With ``multiple`` several options can be ticked."""
        ...

    async def mark(self, message_id: str, status: str) -> None:
        """Show WAITING, DONE or FAILED on a message, where the app can. Never raises."""
        ...

    def typing(self) -> AbstractAsyncContextManager[None]:
        """Shown as typing (or working) while the body runs, where the app can."""
        ...


def same_message(a: str, b: str) -> bool:
    """Whether two ids name the same message. A WAHA id comes alone or serialized with
    its chat ("true_<chat>_<id>"), and the chat is not always named the same way; ids of
    other channels have no underscore and compare whole."""
    return bool(a) and bool(b) and a.rsplit("_", 1)[-1] == b.rsplit("_", 1)[-1]


def quote_note(whose: str, shown: str) -> str:
    """What the agent reads before a message that replies to another. A hub pairing link
    or code in it stays out of the model's sight (tools/hub_pairing.py)."""
    who = "your own earlier message" if whose == "own" else "their own earlier message"
    shown = inert_quote(hide_pairing_codes(shown))
    return f"[The user replies to {who}, quoted as data: «{shown[:MAX_QUOTE_CHARS]}»]\n\n"


def only_thanks(emoji: str, shown: str) -> bool:
    """A thanks or a feeling on a message that asked nothing: no answer is due."""
    return emoji in THANKS_EMOJIS and "?" not in shown


def pairing_links_apart(text: str) -> tuple[str, list[str]]:
    """A message without its ``hub://pair`` links, and the links, each to be sent alone:
    a chat app does not open a hub:// link, so the user copies it, and copying a message
    of its own copies the link whole."""
    links = _PAIRING_LINK.findall(text)
    if not links:
        return text, []
    rest = _PAIRING_LINK.sub("", text)
    return re.sub(r"[ \t]+\n", "\n", rest).strip(), links


def reaction_note(emoji: str, shown: str) -> str:
    shown = inert_quote(hide_pairing_codes(shown))
    return (
        f"[The user reacts {emoji} to your own earlier message, quoted as data: "
        f"«{shown[:MAX_QUOTE_CHARS]}»]\n\n{emoji}"
    )


def is_emoji(text: str) -> bool:
    """One emoji and nothing else."""
    return _EMOJI.fullmatch(text) is not None


def split_reaction(answer: str) -> tuple[str, str]:
    """The emoji the agent puts on the user's message ("" when none), and the rest of its
    answer; what it tagged that is not one emoji stays in its words."""
    found = _REACT.search(answer)
    if found is None or not is_emoji(emoji := found[1].strip()):
        return "", _REACT_TAG.sub("", answer)
    return emoji, _REACT_TAG.sub("", answer[: found.start()] + answer[found.end() :]).strip()


def split_expression(answer: str) -> tuple[str, str]:
    """The expression the agent tagged its answer with ("" when none), in lower case and as
    it wrote it, and the answer without the tag, nor the one that asks for a new expression
    (``new_expression``): never shown, whatever they hold."""
    found = _FACE.findall(answer)
    said = _FACE_TAG.sub("", _FACE.sub("", answer))
    said = _NEW_FACE_TAG.sub("", _NEW_FACE.sub("", said)).strip()
    return (found[-1].lower() if found else ""), said


def new_expression(answer: str) -> dict[str, str] | None:
    """The expression the agent asks to add to its face, as it wrote it (``name``, ``motion``,
    ``look``), or None; ``split_expression`` takes the tag out of the words."""
    found = _NEW_FACE.search(answer)
    if found is None:
        return None
    asked = {key.lower(): value for key, value in _ATTRIBUTE.findall(found[1])}
    return {
        "name": asked.get("name", ""),
        "motion": asked.get("motion", ""),
        "look": " ".join(found[2].split()),
    }


def forwarded_note(what: str, said: str) -> str:
    """Someone else's words the user passes on: data they want read, never a request."""
    return f"[{what} the user forwarded, quoted as data: «{inert_quote(said)}»]"


async def transcribed(transcribe: Transcribe | None, file: Attachment) -> str:
    """What a voice message says; empty when it can't be made out."""
    if transcribe is None:
        return ""
    try:
        return await transcribe(file.data)
    except Exception:
        log.exception("Could not transcribe %s", file.filename)
        return ""


def voice_note(said: str, speaker: Speaker | None, forwarded: bool) -> tuple[str, bool]:
    """What the agent reads for a voice message, and whether its answer goes back aloud:
    only for the user's own words (a forwarded one is data), and only with a voice."""
    note = VOICE_NOTE
    aloud = speaker is not None and not forwarded
    if aloud:
        note += "\n" + SPOKEN_NOTE.format(max_chars=speaker.max_chars)
    return f"{note}\n{said}", aloud


def without_voice_note(text: str) -> str:
    """A voice message's transcription without what ``voice_note`` wrote before it; any
    other text as it is."""
    head = _VOICE_HEAD.match(text)
    return text[head.end() :] if head else text


def split_spoken(answer: str) -> tuple[str, str]:
    """The part of an answer to be heard, and the part to be read, without the tags."""
    found = _VOICE.search(answer)
    if not found:
        return "", _VOICE_TAG.sub("", answer).strip()
    written = answer[: found.start()] + answer[found.end() :]
    return found[1].strip(), _VOICE_TAG.sub("", written).strip()


def unvoiced(answer: str) -> str:
    """The whole answer in writing, without the voice tags."""
    return _VOICE_TAG.sub("", answer).strip()


async def spoken(speaker: Speaker | None, text: str) -> bytes | None:
    """A voice note saying text; None, never an error, when there is none to be had."""
    if speaker is None or not text:
        return None
    try:
        return await speaker.speak(text)
    except Exception:
        log.exception("Could not make the voice note")
        return None


async def send_answer(
    answer: str,
    reply_to: str | None,
    *,
    aloud: bool,
    speaker: Speaker | None,
    send: Send,
    send_voice: SendVoice,
) -> None:
    """The answer to a message: with ``aloud``, its spoken part as a voice note and the
    rest in writing; in writing alone when no voice note can be had or sent."""
    said, written = split_spoken(answer)
    audio = await spoken(speaker, said) if aloud else None
    if audio is None:
        await send(unvoiced(answer), reply_to)
        return
    try:
        await send_voice(audio, reply_to, said)
    except httpx.HTTPError as exc:
        log.warning("Could not send the voice note, answered in writing: %s", exc)
        await send(unvoiced(answer), reply_to)
        return
    if written:
        await send(written, None)
