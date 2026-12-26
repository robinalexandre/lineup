# Claude on your Claude subscription

| | |
|---|---|
| **What it does** | Claude answers on your own Claude plan (Pro, Max...) through Claude Code, instead of the API billed by use. |
| **What you need** | `LLM_PROVIDER=anthropic`, a token from `claude setup-token`, the `subscription` extra (the Agent SDK, under 1 MB; the agent downloads Claude Code itself at its first start, some 400 MB of disk). An API key as well is optional. |
| **Settings** | `ENGINE=subscription`, `CLAUDE_CODE_OAUTH_TOKEN`, `SUBSCRIPTION_MODEL`, `SUBSCRIPTION_DISPLAYS`; the wizard's "claude-subscription" model choice. |
| **Check it works** | The startup log says who answers what, e.g. `engine: Claude subscription (...) for chat, the API (...) for the rest`. |
| **Verified** | The first start's install was run for real: Claude Code downloaded from Anthropic, checked against its pin and run (`claude --version`) from the data volume, in the image on Linux arm64 and on macOS arm64, then started again without the network. Answering on a real plan: run on a Claude Max plan, in Docker on macOS arm64 with `DATA_DIR=data` as in `.env.example`; the rest of the engine is covered by the test suite, where the SDK is replaced by a scripted stand-in. |

Claude can answer in two ways. With an API key (`LLM_PROVIDER=anthropic` and
`LLM_API_KEY`), every reply is a request to Anthropic's API, billed by use. With
`ENGINE=subscription`, replies are written by [Claude Code](https://claude.com/claude-code)
running inside the agent, signed in to your own Claude plan (Pro, Max...): they draw on the
plan you already pay for instead of API credit.

It is off by default and only exists with `LLM_PROVIDER=anthropic`. The wizard offers it as
"claude-subscription" in its model question.

## What you gain and what you lose

| | API key | Subscription |
|---|---|---|
| Cost | per request | included in your plan, within its usage limits |
| Time before a reply starts | a second or two | a few seconds more: a Claude Code process starts for each turn |
| Good for | everything, voice included | a chat, a briefing; slow for a voice assistant |
| A file you send (PDF, photo) | read | read by the API when there is a key, else by Claude Code |
| Limits | your API credit | your plan's limits, shared with your own Claude Code sessions, by windows of a few hours |
| Code sandbox (`CODE_EXECUTION_ENABLED`) | yes | API only |

**Start with an API key; don't count on a Claude plan alone.** Anthropic asks products built
on the Agent SDK, as this engine is, to use API keys, and doesn't let other developers offer
the sign-in to a Claude plan or send requests through one for their users
([its rules](https://code.claude.com/docs/en/legal-and-compliance), read on 2026-12-23). They don't
say whether an agent you host yourself, for you alone, is allowed. Anthropic can refuse or
change it at any time, and you are responsible for using your plan as its terms allow: read
[Anthropic's Consumer Terms](https://www.anthropic.com/legal/consumer-terms)
and your plan's own, and use an API key for anything you share with other people. On a
ChatGPT plan instead: [chatgpt-subscription.md](chatgpt-subscription.md).

## Setting it up

1. On a computer with a browser, install Claude Code and run:

   ```bash
   claude setup-token
   ```

   It opens the browser to sign in to your Claude account and prints a long-lived token
   (valid a year). That token is a login to your plan: keep it like a password. Your
   assistant tells you before it ends and renews it from your phone
   ([models.md](models.md#when-a-sign-in-ends)).

2. In `.env`:

   ```bash
   LLM_PROVIDER=anthropic
   ENGINE=subscription
   CLAUDE_CODE_OAUTH_TOKEN=<the token>
   # Optional, see "With or without an API key" below.
   LLM_API_KEY=
   ```

3. Install Claude Code's SDK with the agent. It is an optional part (the `subscription`
   extra), already in the prebuilt image:

   - With Docker: `EXTRAS=documents,subscription` in `.env` (add it to what `EXTRAS`
     already lists), then `scripts/dc up -d --build`.
   - Without Docker: `pip install --no-binary=claude-agent-sdk ".[subscription]"` (the
     SDK's wheels carry a Claude Code of their own, some 190 MB, which the agent doesn't
     use).

   Without it the feature is simply absent: with an API key the agent starts, answers on
   the API and logs what to install; without a key it refuses to start and says the same.

The startup log says who answers what, e.g.
`engine: Claude subscription (claude-sonnet-5-6) for chat, the API (claude-sonnet-5-6) for the rest`.

## Claude Code, downloaded at the first start

Claude Code itself is not in the image: the agent fetches it the first time it starts with
`ENGINE=subscription`, into `DATA_DIR/engines/claude-code/<version>/` on its data volume
(some 400 MB of disk), and runs it from there. While it downloads, the subscription can't
answer: with an API key the API answers, without one the agent says that Claude Code is
still being installed. The setup page says so too, under the pairing code.

- **Pinned.** One exact version of Claude Code, the one the agent's pinned Agent SDK was
  released with, and the SHA-256 of each platform's build are written in the agent's code
  (`src/lineup_agent/engine_cli.py`), copied from that release's own manifest.
- **From Anthropic only.** The download is the release file on `downloads.claude.ai`, over
  HTTPS; a redirect to any other host, or to plain HTTP, is refused. No package manager or
  install script runs: the file downloaded is the program.
- **Checked before it runs.** A download whose size or checksum doesn't match the pin is
  deleted and refused, with `Claude Code could not be installed: ... doesn't match its
  pinned checksum` in the log; the agent doesn't try another source. The installed program
  is checked again at each start, and fetched again if it changed on disk.
- **Offline afterwards.** Once installed, nothing is downloaded again: the agent starts
  without the network. A download that failed (no network, the host down) is tried again
  when the subscription is next asked, every ten minutes at most.
- **Updated with the agent.** A release of the agent that bumps the pin installs the new
  Claude Code at its next start and deletes the old one. Nothing else updates it: the agent
  starts Claude Code with its auto-updater off.

`/health` says how far it is (`"engine": "installing"`, `"ready"` or `"failed"`), never why
it failed: the log says that.

## Settings

| Setting | Default | What it does |
|---|---|---|
| `ENGINE` | `api` | `subscription`: Claude Code on your plan answers. |
| `CLAUDE_CODE_OAUTH_TOKEN` | unset | The token of `claude setup-token`. Required with `ENGINE=subscription`. |
| `SUBSCRIPTION_MODEL` | `LLM_MODEL` | The model the subscription answers with, when it differs from the API's. Your plan decides which models it may use. |
| `SUBSCRIPTION_DISPLAYS` | `chat` | Where the subscription answers, among `voice`, `notification` (the briefing) and `chat`; the API answers the others. Ignored without an API key. |

A client chooses the display in its request (`"display": "chat"`); the Siri Shortcut and
Home Assistant Assist are `voice`, the briefing endpoint is `notification`. With the
default, spoken requests stay on the API, where the wait is short;
`SUBSCRIPTION_DISPLAYS=voice,notification,chat` moves everything to the plan if a few
seconds of silence before each answer are fine for you.

## With or without an API key

**With `LLM_API_KEY` as well** (recommended): the subscription answers where
`SUBSCRIPTION_DISPLAYS` says, and the API takes over whenever it can't:

- a message that comes with a file to read;
- a usage limit of your plan: the subscription is then left alone for half an hour;
- any error (Claude Code missing or failing): left alone for five minutes.

A turn is never done twice: if the subscription fails after one of the agent's tools
already ran, the reply says so rather than start again on the API, and the conversation keeps
what was done, so that asking again doesn't do it twice.

**Without an API key**: the subscription answers every display, and there is nothing to
take over. A photo or a PDF you send is read by Claude Code's Read, on that file only.
During a usage limit or an error, the agent replies with one sentence that says so, and
nothing is lost: a file is kept by name, the conversation goes on. Web search and scanned PDFs on a drive work through the subscription alone, and
fail with a clear message while it is unavailable. The code sandbox is not offered.

Web search (`WEB_SEARCH_BACKEND=native`, the default with Claude) and the reading of
scanned PDFs on a drive (`DRIVE_OCR=model`) also go to the subscription first once
`ENGINE=subscription` is set, on the small models they already use, and to the API when it
can't take them.

## What Claude Code may do here

Nothing of its own. It is used as the model and nothing more:

- Its own tools (shell, file edits, its agents) are all off. Its system prompt is the
  agent's. No settings file, memory file or project instruction is read.
- The agent's tools reach it through a private channel whose handlers are the agent's own
  tool registry, so every rule holds exactly as on the API: content written by others
  taints the request, writes after it wait for your go, sensitive actions need a later
  yes, and what leaves is checked against what the request holds.
- Each turn is a fresh run that receives the conversation as text. Claude Code keeps no
  memory between turns: what the agent drops after a reply (emails, pages) stays dropped.
- Three of Claude Code's tools are allowed in runs the server starts for itself, each held
  by a check in code. A web search run gets `WebSearch` and sees only the query. Reading
  a scan gets `Read`, limited to that one file in a folder made for the run and removed
  after. `WebFetch`, where a run is given it, only opens addresses already in that run
  (its prompt, its search results), a limited number of them. None of these runs has the
  agent's tools or the conversation.
- It can never bill an API key by accident: the run is started without one, and a run that
  reports another source of credentials than the login is refused and turns the
  subscription off until the agent restarts.

Claude Code's own files (its config and the transcripts of its runs) are kept in
`DATA_DIR/claude`, on the agent's data volume, never in your own Claude Code folder. Those
transcripts hold what the turns read: protect and back up that folder as you do the rest
of `DATA_DIR`.

## When it doesn't answer

- `ENGINE=subscription needs the Claude Agent SDK`: step 3 above.
- `Claude Code is still being installed`: the first start's download is under way (see
  [Claude Code, downloaded at the first start](#claude-code-downloaded-at-the-first-start)).
- `Claude Code could not be installed: ...` in the log: the reason follows. A download that
  failed is tried again by itself; a checksum that doesn't match is refused until the
  agent restarts. Check the server reaches `https://downloads.claude.ai`, and that the
  data volume has some 400 MB free.
- `Engine unavailable, the API takes this turn: ...` in the log: the reason follows (a
  usage limit, a sign-in that expired: run `claude setup-token` again).
- `Claude Code would bill an API key`: something in the agent's environment gives Claude
  Code other credentials; remove it and restart.
