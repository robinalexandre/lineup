# Knowledge base

| | |
|---|---|
| **What it does** | Searches your own Markdown notes (by text, by meaning, by links) before the agent says it doesn't know. On by default. |
| **What you need** | Docker and `compose/kb.yml`. The notes are kept on your server; a GitHub repository is optional. About 500 MB of disk for the search model, about 0.6 GB of memory at rest. |
| **Settings** | None by default. `KB_REPO`, `KB_GITHUB_TOKEN` to sync with a notes repository; `KB_SESSION_NOTES`, `KB_CHAT_NOTES`, `KB_MERGE_NOTES`, `KB_PICTURES` to turn off what it writes by itself, `KB_SAVE_NOTES` what it writes when asked; `KB_URL`, `KB_STORE_DIR` are set by the Compose file; the wizard's `knowledge` item. |
| **Check it works** | `scripts/dc logs -f kb` shows `index ready` and `recall` is in the startup log's tools; ask what it knows about something it remembered. |
| **Verified** | The notes on the server: started with `docker compose` on a Mac (agent and kb built there), a remembered fact found by kb's search, the backup and the export read back. A notes repository: switched to one and cloned. Not run on Hostinger, whose image comes with the next release. |

<img src="images/knowledge-map-dark.webp" width="720" alt="The knowledge map in the Lineup web app: notes as dots grouped by topic, the groups listed beside it.">
<img src="images/knowledge-search.webp" width="720" alt="The Lineup web app's search: a note and a coding session found by one word.">

The agent can search your own notes before it says it doesn't know: what you decided, how
your projects, servers and tools are set up, people and companies, lessons from your coding
sessions, and what it remembers about you ([memory-notes.md](memory-notes.md)).

```
the notes (a git repository on your server) ──pulled every 5 min──► kb container
you ─► agent ─ recall / related_notes / read_note ──────────────────► its index
                                                            (text, meaning, links)
```

The index is the `kb` tool of the public
[claude-code-kit](https://github.com/robinalexandre/claude-code-kit/tree/main/skills/kb),
built from that repository by `compose/kb.yml`. It indexes the notes three ways: full text
with accents folded, multilingual embeddings computed locally (nothing is sent to a model
provider), and the graph of `[[links]]` between notes.

## Where the notes are

**On your server**, by default, with nothing to set up: a git repository in a volume of its
own (`kb_store`), so every change keeps its history. The agent makes it at its first start
and writes to it; the kb container reads it (read-only) and pulls it every few minutes, as
it would a GitHub repository. Nothing leaves the server.

```
kb_store volume
├── notes.git      the notes' repository: knowledge/ (your notes), assistant/facts/ (what it remembers)
└── kb-token       the secret between the agent and kb, made at the first start
```

**In a folder your computers share**, if you want the same notes here and there: Syncthing
keeps claude-code-kit's `~/.claude-sync` in step with the server, in seconds and with no git
host (`compose/syncthing.yml`, [tasks.md](tasks.md#the-notes-folder)). kb then reads that
folder, and everything the assistant writes goes there too: its memory notes, the pictures
and the lessons of the nightly review. The store above is left as it was, unread.

**In a notes repository**, if you want them on GitHub (or any git host): set `KB_REPO`
(below). kb then clones that repository instead, as it always did; the store stays as it
was. Any repository with a `knowledge/` folder of Markdown notes works:

- **By hand**: one file per note, with a short front matter.

  ```markdown
  ---
  title: Where the backups go
  type: fact          # fact, decision, howto, reference, event, person, project, feedback, user
  trust: user         # user: you said it. agent: an assistant concluded it. third-party: someone else wrote it.
  topics: [backups, nas]
  ---

  Nightly to the NAS, weekly to the cloud bucket. See [[restore-procedure]].
  ```

- **With claude-code-kit**, whichever coding agent you use: its `kb` writes notes on the
  computer from your coding sessions ([below](#when-the-sessions-stay-on-the-computer)).
  Point `KB_REPO` at the repository that holds them and the agent knows what they say.

## Notes from your coding sessions

When your computers send their coding sessions to the server ([sessions.md](sessions.md)), the
server writes the notes itself, with nothing to install on the computers:

- **Each morning**, after 05:00 (`KB_SESSION_NOTES_AT`, your time zone), it reads the sessions of
  each finished day it has not read yet, up to a week back, so a server that was off catches
  up. A session that arrives late is read the next morning. Nothing is read twice.
- **Limits you can change** in the Knowledge screen: the time (it then wins over
  `KB_SESSION_NOTES_AT`), the days it looks back (1 to 30) and the model calls of a run (2 to
  100). They count from the next run. On a server that comes from 1.28, looking farther back
  than two weeks leaves out, for those older days, the sessions it had already written from. "Back to the defaults" returns to the server's own.
- **Read now**, in the same place, does not wait for the morning: after raising the calls or
  letting professional sessions in, for instance. It does the morning's work once, with as many
  calls again; what fails or does not fit waits for the morning, or for the next tap.
- **Whatever the agent**: Claude Code, Codex, Cursor, Gemini CLI, GitHub Copilot or OpenCode,
  read by the background model you chose in Lineup ([models.md](models.md)), whoever its
  provider is.
- **What it costs**: a full day of work is a few calls, and a morning makes ten answered calls at
  most unless you change that; the rest waits for the next. More calls use more of your plan or
  API key. With very few, a long session is cut in its middle to fit. Each call carries the list of your notes and up to 90,000
  characters in all; once that list passes 60,000 characters (some 700 notes), a call grows
  with it and holds 30,000 characters of sessions, so the same day takes more calls.
- **What is kept**: a decision and its reasons, a lasting fact, a rule you stated, a lesson that
  cost time; not the routine edits. The rules are claude-code-kit's: at most 15 new notes
  a day, an existing note completed rather than doubled, `trust: user` only for what you said.
  `knowledge/.curator/<day>-server.md` lists what each day gave.
- **What is read**: your messages, the agent's replies and the names of its tools, never their
  output. The model has no tool. Keys and tokens are replaced before the call, and a note that
  would hold one is not written. An archived, deleted or scripted session is not read, nor
  the messages you rewound.
- **Whose word it is**: a session you drive from the Lineup app is read too. What you typed there
  is your word; what Lineup sent itself (a failed check, a worker's report, an automation) or a
  message that quotes something is shown as "Sent through Lineup", and a note made from such
  messages alone is `trust: agent` and never changes a note of yours.
- **Professional sessions are left out** (the Pro rules of [hub.md](hub.md): a kind, a host, a
  repository, a computer), judged on all the session ever said, once and for all when it is
  Pro: their content would go to your model and to your notes. A switch
  in the Knowledge screen lets them in, those left out in the days looked back included, from the
  next run; the background model then reads them, their notes are marked `space: pro`, and
  nothing of them goes to a personal note.
- **They go** where the chat's pictures go ([below](#pictures-you-send-the-assistant)): the
  server's notes, the shared folder or a private repository.
- **A computer that already writes its own notes is left to it**, so nothing is done twice. Its
  uploader says so as soon as claude-code-kit's `kb` is installed there and not turned off
  (`KB_CURATE=off`), even before its first morning. With an older uploader, the server knows it from the notes, which name the
  sessions they come from. The Knowledge screen lists the computers, and you can choose there:
  the server, or the computer.
- It is on by default with the knowledge base and the sessions. The app's Features list turns it
  off, or `KB_SESSION_NOTES=false`. The Knowledge screen says the last day read, what was
  written and the last error; a day that failed is tried again an hour later, then the next
  mornings. After two mornings, it no longer holds the days after it, and the screen says so.

It was run for real once on made-up sessions of four agents, with a runner calling Codex; the
other providers and a whole server were only tested with simulated answers.

### When the sessions stay on the computer

If you do not send your sessions to the server, write the notes on the computer: the knowledge
still ends up in Lineup, usable everywhere.

1. Install the `kb` of
   [claude-code-kit](https://github.com/robinalexandre/claude-code-kit/tree/main/skills/kb#readme)
   on the computer. Its `kb curate` reads the day's sessions of the coding agents it finds
   there and asks one of them, or an API, to write the notes (every agent from version 1.10;
   Claude Code only before).
2. Bring the notes to Lineup, one way or the other:
   - **Syncthing** shares the folder with the server in seconds, with no git host
     ([tasks.md](tasks.md#the-notes-folder));
   - **a git repository** holds them, and `KB_REPO` names it ([Setup](#setup));
   - **by hand**: any Markdown note put in the `knowledge/` folder of either is read.

## Notes you ask the assistant to save

Tell your assistant to keep something in your notes, or that you will go on elsewhere: it writes
what it is about, where things stand, what was decided and why, and what comes next. Another
conversation finds it, and so do your coding agents and, if you allow it, claude.ai
([mcp.md](mcp.md#go-on-elsewhere-with-what-you-started)).

- The note is marked as saved by the assistant, never as your word. It can go on with a note it
  saved before, adding a dated part; it changes nobody else's.
- After reading an email or a web page, it shows you the text and waits for your go.
- `KB_SAVE_NOTES=false`, or its switch in Settings → Features, takes this away.

## Notes from your conversations with the assistant

Each morning after 05:20 (`KB_CHAT_NOTES_AT`), what you said to the assistant the day before goes
through the same curator as the coding sessions: a decision and its reason, a lasting fact, a rule
you stated. Small talk leaves nothing, and a day with next to nothing said costs no call.

- It reads the assistant's journal (`JOURNAL_KEEP_DAYS`), which never holds what the assistant
  answered after reading an email, a page or a file. A message that quotes somebody does not count
  as your word, and the assistant's own scheduled tasks are not read.
- What names confidential work or a topic you leave out (`DREAMS_LEAVE_OUT`) is not read, and a
  note about it is not kept.
- `KB_CHAT_NOTES=false`, or its switch in Settings → Features, turns it off.

## Notes on the same subject brought together

Notes now come from several places, and two may say the same thing. Each night after 05:40
(`KB_MERGE_NOTES_AT`), when the assistant or a connected tool saved notes since the last night,
the background model looks for others on the very same subject and writes one note with all that
they said. Nothing saved, nothing asked.

- **Never yours.** Only notes made by an assistant change, as their `source` says. A note you
  wrote, with or without a `trust` line, the mirror of the assistant's memory, a note with
  pictures or one that another note links to is never taken away. Pro and personal notes never
  meet.
- **Every merge can be undone** for 30 days, in the app's Knowledge screen, as long as the note
  was not changed since. Notes you put apart are never merged with one another again.
- `KB_MERGE_NOTES=false`, or its switch in Settings → Features, turns it off.

The model may still judge badly: a merge is its reading of your notes. The morning's notes and the
night's merges ran once with a real model (Claude Sonnet) on made-up notes; none of the three has
run on a real server yet.

## Pictures and videos

A note can hold pictures and short videos: a diagram, a photo of a label, a screen worth
keeping. The files sit in a `media/` folder beside the notes, and a note names them:

```markdown
---
title: Rack plan of the homelab
type: reference
trust: user
media: [media/rack.png]
---

The NAS stays in U4, the switch above it, the UPS at the bottom.
```

- **Found by what they show.** The search reads the note's text, so the text says what is in
  the picture. The kit writes it for you: `kb add rack.png` (or asking your coding agent to
  keep an image) has a model look at the picture, or at a few frames of the video, and write
  the title, the description, the text it reads in it and the subjects. That sends the picture
  to the agent or the API the kit is set to use; nothing else does.
- **Curated like the rest.** The kit's morning curation (`kb curate`) gives a note to a file
  dropped in `media/` without one, and keeps the useful images of your coding sessions,
  with no limit on how many. `KB_CURATE_MEDIA=off` turns this off.
- **Seen on the map.** In the Lineup apps and the web app, a note with a picture has a small
  frame on the map and a mark in the list; open it to see the picture full screen or play the
  video. A filter keeps only those notes. The kit's own map (`kb site`) shows them too.
- PNG, JPEG, GIF, WebP, MP4, MOV and WebM, 25 MB at most each (`KB_MEDIA_MAX_MB`): a git
  repository keeps every version, so keep videos short. Describing a video needs `ffmpeg` on
  the computer that runs the kit.

### Pictures you send the assistant

A picture you send in a chat (the app, Telegram, WhatsApp) is kept too when it will be useful
again, without asking for it:

- **Each night**, after 04:15 (`KB_PICTURES_AT`), your assistant's model looks at the pictures
  you sent since the night before. It keeps what will still serve in months and words cannot
  replace (a device's label, some wiring, a plan, a whiteboard, where a thing is), each with a
  note that says what it shows, and drops the rest (a meal, an error on a screen, a photo that
  is about a person). There is no limit on how many it keeps.
- **At once** when you ask: "keep this picture". It answers with the note's title, or says why
  it was not kept.
- **Never** a picture that shows a password, a key, a payment card or an identity document.
  That is the model's eye, not a guarantee: `knowledge/.curator/<day>-chat-pictures.md` lists
  what each night did.
- What is kept has no metadata left (a phone writes where a photo was taken), and is at most
  2560 pixels wide. Until the night, the pictures wait on your server only. They reach the
  model that already read them in your message, a second time.
- A message sent from a locked phone, and a scheduled task, keep nothing. Videos sent in a chat
  are not kept.
- They go to the notes on your server; with `KB_REPO`, to `REVIEW_LESSONS_REPO`, or to that
  repository when it is also `NOTES_REPO` or `MEMORY_REPO`. With the
  [notes folder](tasks.md#the-notes-folder) Syncthing keeps in step (`NOTES_DIR`), they go
  there, once `NOTES_WRITE=true`. A repository must be private; the folder too, by the same
  rule as the memory's notes, or by a private `NOTES_REPO`.
- It is on by default. The app's Features list turns it off, or `KB_PICTURES=false`.

It was tested with simulated answers of the model only, never yet on a real server.

## Setup

The setup page and the wizard (`scripts/setup.py`) turn it on by default, with Docker, in
"What it learns from you". By hand, add the file to `.env`:

```bash
COMPOSE_PATH_SEPARATOR=:
COMPOSE_FILE=docker-compose.yml:compose/kb.yml      # after the files you already have
```

Then `scripts/dc up -d --build`. The first start makes the notes' repository and downloads
the embedding model (about 500 MB, kept on kb's volume); `scripts/dc logs -f kb` shows
`index ready`.

To share the folder with your computers through Syncthing, pick `syncthing` in the wizard, or
by hand add `compose/syncthing.yml` after `compose/kb.yml`, with `NOTES_WRITE=true`, and
`NOTES_DIR_PRIVATE=true` when the folder never goes to a git host. Leave `KB_REPO` empty. The
notes already on the server are copied into the folder once, files already there left alone:

```bash
scripts/dc exec agent sh -c 'python -m lineup_agent.kb_store export |
  tar -xzf - -C "$NOTES_DIR" --strip-components=1 --skip-old-files --exclude=notes/README.md'
```

To sync with a notes repository instead, the setup page's "Sync with a Git repository"
(under the item), the wizard's question, or by hand:

```bash
KB_REPO=you/your-notes                               # owner/repo, or a git URL
KB_GITHUB_TOKEN=github_pat_...                       # fine-grained, Contents: read on that repository
```

then `scripts/dc up -d`. kb clones it again (its clone is a copy, nothing is lost). On a
Hostinger deploy, set them in Docker Manager's environment of the project.

## Searching it from a computer

A computer with the synced folder (or a clone of the notes repository) has its own index and
needs no server. One that cannot run the search model, or has no notes yet, can ask the
server: the hub answers `GET /hub/v1/kb/search` and `GET /hub/v1/kb/notes/<name>` to a paired
device ([hub-api §14](hub-api.md#14-knowledge-base)), and the kit's `kb` calls them by itself.

1. Get a pairing code ([hub.md](hub.md)), then trade it for the computer's own token, the
   `token` of the answer:

   ```bash
   curl -X POST -H "Content-Type: application/json" \
     -d '{"code": "ABCDE-FGHJK", "name": "kb on my laptop", "platform": "linux"}' \
     https://agent.example.com/hub/v1/devices/pair
   ```

2. Run the kit's `skills/kb/setup.sh` on the computer and give it
   `https://agent.example.com/hub/v1` and the token; `pro` keeps your personal notes out of
   what `kb` asks for. By hand: `KB_REMOTE_URL`, `KB_REMOTE_TOKEN_FILE`, `KB_REMOTE_SPACE` and
   `KB_REMOTE_MODE` (`fallback`, or `always`) in `~/.claude/kb/kb.env`.

The token is the one an app gets: it opens the whole hub, not only the notes. Keep it in a
file only you can read, and revoke the computer in the app's list of devices when it goes.

## Moving the notes to a repository later

The store's history goes to an **empty** repository in one command, run in the agent's
container with a token that can write to it:

```bash
scripts/dc exec -e KB_PUSH_TOKEN=github_pat_... agent python -m lineup_agent.kb_store push you/your-notes
```

Then set `KB_REPO` and `KB_GITHUB_TOKEN` as above. Every commit is sent, without the
assistant's memory notes: they hold what `memory.md` holds, so they go to a repository only
in a folder it encrypts, through `NOTES_REPO` ([memory-notes.md](memory-notes.md)). The
folders left out of every commit are `assistant/facts`, the `MEMORY_NOTES_PATH` the agent
reads (from `.env` too), every folder the agent ever wrote its memory notes to (a past
`MEMORY_NOTES_PATH` included), and any you add with `--leave-out <folder>`. When a commit
would still hold a file shaped like one of those notes (`assistant-….md` with
`source: assistant`) elsewhere, nothing is pushed and the command names it, for
`--leave-out`. A repository that already has a history of its own refuses the push; nothing
is overwritten.

## Backups and export

The hub's backup ([hub.md](hub.md#backing-it-up)) carries the notes' repository, history
included, under `kb-store/`. To take the notes out as plain files:

```bash
scripts/dc exec -T agent python -m lineup_agent.kb_store export > notes.tar.gz
```

The archive holds each note under `notes/`, as it is now. kb's own volume (`kb_data`) is a
cache: removing it loses nothing but a few minutes of rebuild and the model's download.
Without Docker, run `kb serve` from the kit yourself and set `KB_URL` and `KB_TOKEN`.

## Trust

- The agent's tools only read notes. They are written by you, by your tools, or by the
  agent's memory mirror, and reach kb through the repository.
- `recall` leaves `trust: third-party` notes out unless asked for them, and then the
  request counts as having read someone else's content, like after an email: home control
  and web search are off for the rest of it.
- A note written by the curator (the server's or the kit's) is shown to the agent as `written_by: curator`: a
  model's reading of a coding session, to be weighed, not your word.
- A note a connected tool saved ([mcp.md](mcp.md#save-notes-from-a-conversation)) is shown as
  `written_by: connected tool: <name>`: that tool's word, to be weighed as the curator's.
- kb has none of the agent's secrets: it reads the notes' volume read-only, and with a
  notes repository it gets its own GitHub token, read-only. The agent reaches it with its
  token on an internal network with no way out.
