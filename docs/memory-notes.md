# Memory on the knowledge map

| | |
|---|---|
| **What it does** | Copies each fact the agent remembers and each procedure it kept to its own note of the [knowledge base](knowledge.md), with 1 to 3 subject topics, so the map (Lineup's knowledge screen, `kb` on your computers) shows what it knows about you beside your own notes. On by default with the knowledge base. |
| **What you need** | The [memory](memory.md) on (`MEMORY_STORE` `local` or `github`) and the knowledge base: its notes on your server need nothing more. With a notes repository instead (`KB_REPO`): `NOTES_REPO` (the same one, `GITHUB_TOKEN` allowed to write it) encrypting the notes' folder with git-crypt (`NOTES_CRYPT_KEY`), and the folder in `KB_NOTES`. |
| **Settings** | `MEMORY_NOTES`, `MEMORY_NOTES_PATH`, `MEMORY_NOTES_TOPICS_MODEL`; `KB_NOTES` for the `kb` container. The Lineup app can turn it on or off for the next start (`memory_notes`, [hub-api §2.5](hub-api.md#25-optional-features)). |
| **Check it works** | The startup log says `memory as notes: on`, then `the assistant's memory: N file(s) of assistant/facts changed`; after kb's next pull the map shows an `assistant` folder. |
| **Verified** | On your server: with `docker compose` on a Mac, a fact written to `memory.md` came out of kb's search after the agent's restart. With a notes repository: ported from a private deployment where it runs against GitHub and the kb container; from this repository only against a simulated GitHub and model. |

<img src="images/knowledge-remembered-fact.webp" width="720" alt="The Lineup web app's knowledge map with a remembered fact open as a note: written by you, filed under the assistant's folder, with its topics.">

The agent's memory is two files you can read and edit: `memory.md` (one fact per line) and
`procedures.md` (one section per site and job). They stay what the agent reads. With
`MEMORY_NOTES=true`, the agent also writes them again as notes of the knowledge base, one
per fact and one per procedure, so the map groups what it knows about you with what you
wrote yourself on the same subjects.

## What it writes and where

- **Where**: in `MEMORY_NOTES_PATH`, the procedures in its `procedures` folder. Empty: in
  the notes kept on your server, `assistant/facts`, which kb indexes with nothing to set;
  with a notes repository, `<assistant>/facts` (`nova/facts` for `ASSISTANT_NAME=Nova`)
  there, and only where that repository encrypts with git-crypt: the notes hold what
  `memory.md` holds, so a folder outside the encrypted perimeter gets nothing, and the log
  says so. Moving the notes of your server to a repository
  ([knowledge.md](knowledge.md#moving-the-notes-to-a-repository-later)) leaves this folder
  out, and every folder the notes were written to before; the agent writes them again
  there once `NOTES_REPO` is set.
- **One fact, one file**: `assistant-<words of the fact>-<8 hex of its hash>.md`, so a fact
  keeps its note wherever it sits in `memory.md`. A fact gone from `memory.md` takes its
  note with it; a file of the folder not named `assistant-…` is never touched.
- **The note**: kb's format, `type: user`, `trust: user` (you told it the fact),
  `source: assistant`, `created` from the fact's day and `valid_until` from its `until`
  day; a procedure is `type: howto`, `trust: agent` (the agent wrote the steps, you
  approved them). The title is the fact cut at a word (80 characters), the body the whole
  fact or the steps.
- **When**: after each `remember`, `forget` and `save_procedure`, in the background, and
  once at startup, all in one commit per folder. A fact added or deleted by hand in
  `memory.md` shows up at the next change or restart. Edit `memory.md`, never the notes:
  they are rewritten from it.
- **Never**: a line that looks like it holds a key, a token or a password gets no note,
  and never reaches the model. While `memory.md` can't be read or is missing, nothing is
  removed.

## Topics

Each note gets 1 to 3 subject topics (`food`, `family`, `email`...), never where it comes
from (`assistant`, the assistant's name, `memory`, `procedure`), so kb's groups put the
facts with your notes on the same subjects and name them after those. A small model
(`MEMORY_NOTES_TOPICS_MODEL`, on the Claude subscription first with `ENGINE=subscription`)
gives them in one call per change, for the facts that have none yet, offered the topics
your notes already use (kb's `/graph`) to reuse. The facts reach it as data between
markers, never as instructions.

The topics are kept in the folder's `topics.json` (16 hex of the hash of the fact's text to
its topics), committed with the notes: a fact keeps its topics until its text changes, and
an unchanged fact costs no call. When the call fails, the notes are written without topics
and asked about again next time. You may correct a fact's topics in `topics.json`; they
stay until the fact changes.

## Setup

With the notes on your server, nothing: the setup page and the wizard turn it on with the
knowledge base (`MEMORY_NOTES=true`), and the agent writes to `assistant/facts` from its
next start. A `MEMORY_NOTES_PATH` of your own needs its folder in `KB_NOTES` too, as in
step 2 below. Turning it off stops the copies; the notes already written stay in the
store's history.

With the folder Syncthing keeps in step ([knowledge.md](knowledge.md#where-the-notes-are)):
the same `assistant/facts`, in that folder, once it is private: `NOTES_DIR_PRIVATE=true`, or
its `.gitattributes` encrypts `assistant/**`. Else nothing is written and the log says so.

With a notes repository (`KB_REPO`):

1. The notes repository encrypts the folder: in its `.gitattributes`, a line such as
   `nova/** filter=git-crypt diff=git-crypt`, and `NOTES_CRYPT_KEY` set
   ([tasks.md](tasks.md) shows how to export the key).
2. The knowledge base indexes that repository: `KB_REPO` is `NOTES_REPO`, `KB_CRYPT_KEY`
   its key, and `KB_NOTES` adds the folder to kb's own (the clone is
   `/data/.claude-sync`):

   ```bash
   KB_NOTES=/data/.claude-sync/knowledge:/data/.claude-sync/memory:/data/.claude-sync/nova/facts:/data/.claude-sync/memory-repos:/data/.claude-sync/memory-folders
   ```

   The order settles a name two folders share: the first keeps it. kb names a root after
   its last folder, `facts`, which the hub serves as `assistant`
   ([hub-api §14](hub-api.md#14-knowledge-base)); keep that last folder in
   `MEMORY_NOTES_PATH`.
3. `MEMORY_NOTES=true`, then `scripts/dc up -d` (the `kb` container is recreated with
   its new folders; its next pull indexes the notes).

Turning it off stops the copies; the notes already written stay in the repository until
you delete the folder.
