# Knowledge base

| | |
|---|---|
| **What it does** | Searches your own Markdown notes (by text, by meaning, by links) before the agent says it doesn't know. On by default. |
| **What you need** | Docker and `compose/kb.yml`. The notes are kept on your server; a GitHub repository is optional. About 500 MB of disk for the search model, about 0.6 GB of memory at rest. |
| **Settings** | None by default. `KB_REPO`, `KB_GITHUB_TOKEN` to sync with a notes repository; `KB_URL`, `KB_STORE_DIR` are set by the Compose file; the wizard's `knowledge` item. |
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

- **With claude-code-kit**, if you use Claude Code: its config sync keeps a private
  repository of your settings and notes across your computers, and its `kb` skill curates
  notes from your coding sessions every morning (`kb curate`). Point `KB_REPO` at that
  repository and the agent knows what your coding assistant learned.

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
  the picture. The kit writes it for you: `kb add rack.png` (or asking Claude Code to keep an
  image) has Claude look at the picture, or at a few frames of the video, and write the title,
  the description, the text it reads in it and the subjects. That sends the picture to the
  Claude account the kit uses; nothing else does.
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
- A note written by the kit's curator is shown to the agent as `written_by: curator`: a
  model's reading of a coding session, to be weighed, not your word.
- kb has none of the agent's secrets: it reads the notes' volume read-only, and with a
  notes repository it gets its own GitHub token, read-only. The agent reaches it with its
  token on an internal network with no way out.
