# GitHub Copilot on your Copilot subscription

| | |
|---|---|
| **What it does** | The models of your own GitHub Copilot plan answer, through GitHub's Copilot CLI: the chat, the server's own calls and the scheduled tasks, with no other key. |
| **What you need** | A GitHub Copilot plan and the `subscription` extra (in the published image). The agent downloads the Copilot CLI itself at its first start: some 600 MB of disk once unpacked. |
| **Settings** | `LLM_PROVIDER=github-copilot`, `ENGINE=copilot-subscription`, `SUBSCRIPTION_MODEL`; the wizard's "github-copilot" model choice, « Abonnement GitHub Copilot » on the setup page, or "GitHub Copilot" under Add a model in the app. |
| **Check it works** | The startup log says `engine: GitHub Copilot subscription (the plan's default) for every display, no API key for the rest`; your first message gets a sign-in address and code in reply. |
| **Verified** | The real Copilot CLI 1.0.129 driven by the agent's own engine on macOS arm64 and in a Debian container on Linux arm64, without an account, against a stand-in model on the same machine: every request offered the agent's tools and no other, the system prompt was the agent's alone, a picture arrived, `bash`, `create` and `web_fetch` asked for by the model did not run, each `bash` asked for ended its turn at once, and the third paused the plan. The program of each platform was downloaded and checked against GitHub's published checksums. The GitHub sign-in and an answer from a real plan: not run yet, the test suite only, with a stand-in for the CLI. |

With `ENGINE=copilot-subscription`, replies are written by a model of your GitHub Copilot plan.
The [Copilot CLI](https://docs.github.com/en/copilot/concepts/copilot-surfaces/copilot-cli) runs
inside the agent, signed in to your GitHub account and driven through GitHub's own
[Copilot SDK](https://docs.github.com/en/copilot/how-tos/copilot-sdk/setup). It works like
[ChatGPT on a ChatGPT plan](chatgpt-subscription.md): the same sign-in from the chat, the same
rules for the agent's tools.

It is off by default. GitHub Copilot has no API of its own to call with a key, so
`LLM_PROVIDER=github-copilot` goes with `ENGINE=copilot-subscription` only, and nothing takes
over when the plan can't answer.

## What to know before choosing it

- **Your exchanges may train GitHub's models.** On an individual plan, GitHub's
  [terms](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service) let it use
  what you send and what comes back to train its models **unless you opt out** in your account:
  [github.com/settings/copilot](https://github.com/settings/copilot). Your assistant reads your
  mail, your calendar and your files: opt out before you sign in. A plan given by an
  organization follows that organization's agreement instead.
- **Everything uses the plan's allowance.** Each turn of the chat does, and each call the server
  makes by itself: a search's answer, a scan to read, the night's dream, a scheduled task. What a
  request costs depends on your plan and the model. To spend less, pick a smaller model, or give
  the background work another one ([models.md](models.md#who-does-what)).
- **It is your own plan**, used by your own agent, for yourself: use it as GitHub's terms and
  your organization allow, and an API key for anything you share with other people.

| | API key | GitHub Copilot plan |
|---|---|---|
| Cost | per request | your plan's allowance |
| Time before a reply starts | a second or two | a few seconds more: a Copilot process starts for each turn |
| Good for | everything, voice included | a chat, a briefing; slow for a voice assistant |
| A file you send (PDF, photo) | read | read: a photo goes with the message, a PDF as its text and its scanned pages |
| Web search | as set up | DuckDuckGo by default, or the engine you set ([web.md](web.md#search)): Copilot's own search is off |
| Scans and pictures read by the server | as set up | by the plan, when its model sees pictures |
| Code sandbox (`CODE_EXECUTION_ENABLED`) | no (Anthropic's API only) | no |

## Setting it up

1. Opt out of training if you want to (above).
2. In `.env`, or with the wizard's "github-copilot" choice, or « Abonnement GitHub Copilot » on
   the setup page:

   ```bash
   LLM_PROVIDER=github-copilot
   ENGINE=copilot-subscription
   # When you build the image yourself; the published one has it.
   EXTRAS=documents,subscription
   # Optional: a model of your plan; empty, Copilot picks one.
   SUBSCRIPTION_MODEL=
   ```

   `LLM_API_KEY` and `LLM_BASE_URL` must be empty: there is no API to give them to.
3. Start the agent. At its first start it downloads the Copilot CLI (below).
4. Write to the assistant. The first reply is an address and a code: open the address on any
   device, sign in to GitHub and type the code (valid 15 minutes). Then ask again.

Or keep the model you have and add this one from the app: Settings, Models, **Add a model**,
**GitHub Copilot**, then sign in with the code it shows ([models.md](models.md)).

Nothing secret goes through the setup page, the wizard or `.env`. The CLI writes the login
itself, in `DATA_DIR/copilot/config.json` on the server (mode 600, in a folder only the agent's
user can open). It is in clear there: a server has no keyring, and without one the CLI keeps
nothing unless told to. To sign out, delete `DATA_DIR/copilot` and remove "GitHub Copilot CLI"
from the authorized apps of your GitHub account.

Which models a plan may use is GitHub's list, and it changes. Leave `SUBSCRIPTION_MODEL` empty
to let Copilot pick.

## Settings

| Setting | Default | What it does |
|---|---|---|
| `ENGINE` | `api` | `copilot-subscription`: your GitHub Copilot plan answers. |
| `LLM_PROVIDER` | `anthropic` | `github-copilot`, which goes with that engine only. |
| `SUBSCRIPTION_MODEL` | `LLM_MODEL` | The model the plan answers with; with neither, Copilot's own choice. |

`SUBSCRIPTION_DISPLAYS` doesn't apply: with no API behind it, the plan answers everywhere.

## The Copilot CLI, downloaded at the first start

The SDK is in the image (one Python package, some 8 MB); the program it drives is not. The
agent fetches it like Claude Code
([subscription.md](subscription.md#claude-code-downloaded-at-the-first-start)): one exact
version, pinned in `src/lineup_agent/engine_cli.py` with the SHA-256 of each platform's release
archive (the one GitHub publishes in `SHA256SUMS.txt`) and of the program inside it; downloaded
from the `github/copilot-cli` release on GitHub over HTTPS only, checked before it runs and at
each start, refused on a mismatch, kept in `DATA_DIR/engines/copilot/<version>/`. It then
unpacks itself once in `DATA_DIR/copilot/cache/`. The SDK and the CLI are pinned together, and a
release of the agent that bumps them updates both. The CLI's own update is off.

## What Copilot may do here

Nothing that runs on your server. It is the model, and nothing more:

- The SDK starts it in its "empty" mode: no tool of its own, no instruction file, no skill, no
  memory, no hook, no plugin, no sub-agent, no MCP server. The session is then given the agent's
  tools, and only those are available to it (`custom:*`). Each call comes back to the agent and
  runs through its tool registry, so every rule holds as on the API, one call at a time.
- It fails closed, in three ways. Once the session is up and before a word is sent, the tools it
  lists must be exactly the agent's. During the turn, a permission it asks for, a tool of an MCP
  server, or any other sign that it acts by itself (a hook, a sub-agent, a skill, a command, a
  search made at the provider) kills the process at once. And a tool that ended well without the
  agent having run it counts as such. Each time the plan is off until the agent restarts, for
  every model on it and for the app's Test too, and the log says why. GitHub's servers could offer a signed-in plan a tool that no test without an
  account shows: this is what stops it.
- A model sometimes asks by mistake for a tool it was never given. The process is killed at once
  there too and the turn ends, but the plan stays on: the assistant says so and you ask again.
  What its own tools had already done in that turn stays done, and the conversation keeps it, so
  that asking again doesn't do it twice. Three such turns within an hour look like someone's text
  trying to make it act: the plan is then left alone for half an hour, never longer, so that a page
  it read can't take your only model away.
- It runs with an environment that holds nothing of the agent's: no API key, no `GITHUB_TOKEN`
  or `GH_TOKEN`, no setting. Only the GitHub sign-in of `DATA_DIR/copilot` is accepted: any other
  credential turns the plan off until the agent restarts. A model provider or an MCP server
  written in that folder is erased before each run.
- Each turn is a fresh process, in an empty folder of its own, that gets the conversation as
  text; it is killed when the turn ends, is cancelled or takes too long, and the session and logs
  it wrote are erased (after a crash, when the agent next starts). Its telemetry is off. The conversation itself goes to GitHub, and to the
  company whose model your plan runs.

The CLI adds the current date and time in front of each message it sends to the model.

## When it doesn't answer

- `GitHub Copilot is still being installed`: the first start's download is under way.
- `GitHub Copilot could not be installed: ...` in the log: the reason follows; check the server
  reaches `https://github.com` and has the disk for it.
- `I couldn't start the GitHub Copilot sign-in`: the reason follows; the server must reach
  `https://github.com`.
- `Your GitHub Copilot subscription has reached its usage limit`: the plan is left alone as long
  as GitHub says, and the reply says until when; half an hour otherwise.
- `Your GitHub Copilot subscription can't answer right now`: an error (the plan is left alone for
  five minutes), or an organization that doesn't allow the Copilot CLI. The log has GitHub's own
  words. GitHub not confirming the sign-in counts as such once; still so five minutes later, the
  assistant asks you to sign in again.
- `The model of your GitHub Copilot plan asked for a tool it doesn't have`: ask again. The log has
  the tool's name.
- `Copilot acted by itself (...)`: what is described above; the plan is off until the agent
  restarts. Please report it, with the name in brackets.
- `Copilot is signed in with ..., not with the GitHub account chosen here`: delete
  `DATA_DIR/copilot` and restart.
