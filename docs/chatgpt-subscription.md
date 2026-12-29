# ChatGPT on your ChatGPT subscription

| | |
|---|---|
| **What it does** | ChatGPT answers on your own ChatGPT plan through Codex, OpenAI's command-line agent, instead of the API billed by use. |
| **What you need** | `LLM_PROVIDER=openai`, a ChatGPT plan that includes Codex, device code sign-in allowed in your ChatGPT security settings. The agent downloads Codex itself at its first start (some 300 MB of disk). An API key as well is optional. |
| **Settings** | `ENGINE=chatgpt-subscription`, `SUBSCRIPTION_MODEL`, `SUBSCRIPTION_DISPLAYS`; the wizard's "chatgpt-subscription" model choice, « Abonnement ChatGPT (Codex) » on the setup page. |
| **Check it works** | The startup log says who answers what, e.g. `engine: ChatGPT subscription (the plan's default) for every display, no API key for the rest`; your first message gets a sign-in address and code in reply. |
| **Verified** | The first start's install was run for real (Codex downloaded from its GitHub release, checked against its pin, `codex --version` from the data volume, in the image on Linux arm64 and on macOS arm64), and a real Codex was driven by the agent against a stand-in of OpenAI's API: it was offered the agent's tools only, ran one through the agent, and a shell call from the model was refused. The real ChatGPT sign-in was started from the image, up to the code OpenAI gives. Finishing it and answering on a real plan: not run yet, the test suite only, with a stand-in for Codex. Codex's hosted web search and the attached picture: the test suite only. The pictures made on the plan: read in Codex 0.174.0's source and in OpenAI's documentation, then the test suite only, with a stand-in for Codex; never run on a real plan. |

With `ENGINE=chatgpt-subscription`, replies are written by
[Codex](https://developers.openai.com/codex), running inside the agent, signed in to your own
ChatGPT plan: they draw on the plan you already pay for instead of API credit. It works
like [Claude on your Claude subscription](subscription.md): the same settings for where it
answers, the same API fallback, the same rules for the agent's tools.

It is off by default and only exists with `LLM_PROVIDER=openai`. Codex can also be the
coder of the [coding jobs](jobs.md#codex-in-the-coder), on the same plan, where it runs
commands freely inside its own container: a separate setting (`JOBS_ENGINE=codex`) and a
separate sign-in.

## What you gain and what you lose

| | API key | ChatGPT plan |
|---|---|---|
| Cost | per request | included in your plan, within its usage limits |
| Time before a reply starts | a second or two | a few seconds more: a Codex process starts for each turn |
| Good for | everything, voice included | a chat, a briefing; slow for a voice assistant |
| A file you send (PDF, photo) | read | read: a photo goes with Codex's message, a PDF as its text and its scanned pages |
| Web search | as set up | Codex's own hosted search, in a run that sees only the query; DuckDuckGo's results when it can't take it |
| A picture the server shows the model (a camera snapshot) | read | attached to Codex's message |
| Scans read by the model | as set up | by the plan, their pages as pictures |
| Code sandbox (`CODE_EXECUTION_ENABLED`) | no (Anthropic's API only) | no |
| Limits | your API credit | your plan's limits, shared with your own Codex use |

**Terms.** This is your own plan, used by your own agent, for yourself. OpenAI decides what a
plan may be used for and can change it; you are responsible for using yours as its terms
allow: read [OpenAI's Terms of Use](https://openai.com/policies/terms-of-use/), the
[Service Terms](https://openai.com/policies/service-terms/) and
[what your plan includes](https://help.openai.com/en/articles/20001275-chatgpt-work-and-codex).
Use an API key for anything you share with other people.

## Setting it up

1. In your ChatGPT account, allow **device code sign-in** (security settings; on a
   workspace, an admin allows it).
2. In `.env`, or with the wizard's "chatgpt-subscription" choice, or « Abonnement ChatGPT
   (Codex) » on the setup page:

   ```bash
   LLM_PROVIDER=openai
   ENGINE=chatgpt-subscription
   # Optional: an OpenAI API key, and the API model that takes over.
   LLM_API_KEY=
   LLM_MODEL=
   # Optional: the plan's model; empty, Codex picks the plan's own.
   SUBSCRIPTION_MODEL=
   ```

3. Start the agent. At its first start it downloads Codex (below).
4. Write to the assistant. The first reply is an address and a code: open the address on
   any device, sign in to ChatGPT and type the code (valid 15 minutes). Then ask again.

Nothing secret goes through the setup page, the wizard or `.env`: Codex writes the login
itself, in `DATA_DIR/codex/auth.json` on the server (mode 600), and refreshes it as it is
used. With an API key, the sign-in sentence still comes first, once: the plan is what you
chose. If Codex is ever signed out (a refresh that no longer works), the next message gets a
new code.

Which models a plan may use is OpenAI's list, and it changes: see
[Codex models](https://developers.openai.com/codex/models). Leave `SUBSCRIPTION_MODEL` empty
to let Codex pick.

## Settings

| Setting | Default | What it does |
|---|---|---|
| `ENGINE` | `api` | `chatgpt-subscription`: Codex on your ChatGPT plan answers. |
| `SUBSCRIPTION_MODEL` | `LLM_MODEL` | The model the plan answers with; with neither, Codex's own choice. |
| `SUBSCRIPTION_DISPLAYS` | `chat` | Where the plan answers, among `voice`, `notification` and `chat`; the API answers the others. Ignored without an API key. |
| `LLM_API_KEY`, `LLM_MODEL` | unset | Optional: the OpenAI API, for what the plan can't take. `LLM_MODEL` is then required. |

## With or without an API key

As with [the Claude subscription](subscription.md#with-or-without-an-api-key): with
`LLM_API_KEY`, the plan answers where `SUBSCRIPTION_DISPLAYS` says and the API takes over a
usage limit (the plan is left alone for half an hour) or an error (five
minutes); a turn is never done twice. Photos and PDFs go to the plan either way. Without a key, the plan answers every display and
says in one sentence what it can't do.

## Codex, downloaded at the first start

Codex is not in the image. The agent fetches it like Claude Code
([subscription.md](subscription.md#claude-code-downloaded-at-the-first-start)): one exact
version, pinned in `src/lineup_agent/engine_cli.py` with the SHA-256 of each platform's
release archive (GitHub's own digest of the asset) and of the program inside it; downloaded
from the `openai/codex` release on GitHub over HTTPS only (and GitHub's release storage it
redirects to), checked before it runs and at each start, refused on a mismatch, kept in
`DATA_DIR/engines/codex/<version>/`. Only the one program is taken out of the archive. Once
installed, nothing is downloaded again; a release of the agent that bumps the pin updates it.
Codex's own update check is off.

## What Codex may do here

Nothing that runs on your server. It is used as the model, with what Claude Code gets on
a Claude plan and nothing more (the whole comparison, the coder included:
[jobs.md](jobs.md#what-claude-and-codex-can-do-as-the-assistant-and-as-the-coder)):

- Every tool of its own is switched off by the configuration it starts with: shell and
  command execution, file edits and patches, images, web search, sub-agents, goals,
  plugins, apps, browser and computer use, skills and their instructions, project files
  (`AGENTS.md`) and MCP servers. Its sandbox is read-only and it starts in an empty folder
  made for the turn and removed after.
- Two runs of the server's own get the equivalent of Claude Code's: the agent's
  `web_search` runs Codex with its hosted web search on (OpenAI runs it; the run sees only
  the query, which the agent's rules already checked, and its answer counts as web
  content read, as with Claude); and a picture the server asks the model to describe (a
  camera snapshot) is attached to Codex's message. In that search run Codex may search,
  and open a page (or look inside one) only at an address the question holds, 20 at most,
  as Claude Code's WebFetch is held: Codex reports a page as it opens it at OpenAI, so
  another address stops the run there and the search goes to the fallback, and an action
  of another kind also turns the plan off. Its search is never given beside the agent's
  tools, and a web search in any other run still stops the turn and turns the plan off.
- Its code mode is off too. Codex's list of models now has them all reach their tools through
  code run by a program shipped beside Codex, which none of its reports show: the agent gives
  Codex the same list, renewed once a day (`DATA_DIR/codex/models-direct.json`), where each
  tool is offered directly and only the agent's are, and it refuses to start Codex where that
  program (`codex-code-mode-host`) is found.
- A PDF, sent in the chat, returned by a tool or found on a drive, is read by the agent, not
  by Codex: its text goes in the message, its pages without text as pictures
  (`pdf_reading.py`, in a process of its own bounded in size, pages, memory and time).
- The agent's tools reach it as the app-server's own client-side tools: each call comes back
  to the agent and runs through its tool registry, so every rule holds as on the API.
- It fails closed. Its approval policy is the one that sends every command to the agent
  (with Codex 0.174.0 even `ls`, `pwd` or `cat` asked), never to Codex's own auto-reviewer,
  and the agent declines each one: nothing runs. No MCP server is configured. A turn may hold
  only the user's message, Codex's words and reasoning, the agent's own tools and a squeezed
  history (and its searches, in a web search run); any other item (a command, a file
  change, a web or MCP call, a sub-agent, a kind a later Codex adds) stops the turn the
  moment it starts. Either way the plan is off until
  the agent restarts: it means Codex was offered something it must not have. Checked with
  the real Codex: with its shell turned back on on purpose, a command the model asked for
  was stopped before it ran.
- It runs with an environment that holds nothing of the agent's: no API key, no token, no
  setting. Only a ChatGPT sign-in is accepted (`forced_login_method`): if Codex reports an
  API key login, the plan is turned off until the agent restarts.
- Each turn is a fresh Codex app-server with an ephemeral thread that gets the conversation
  as text; nothing is kept between turns.

## Pictures on the plan

`GENERATION_CHATGPT_ENABLED=true` has the plan make the pictures of `generate_image`
([documents.md](documents.md#generated-pictures-and-clips)), with no API key and whatever
`ENGINE` and model answer in the chat: Claude can answer and ChatGPT draw. Clips are not
made this way.

- It is a run of its own, like the web search's: Codex starts with its image generation
  switched on and everything else off as above, without the agent's tools, and gets only
  the picture's description (checked like a search query) and the reference pictures you
  named, attached to its message. Chat turns and search runs keep image generation off.
- The run may hold Codex's words and its image generation, two tries at most. Anything else
  (a command, a file, a web or MCP call) stops it and turns the plan off until the agent
  restarts, and so does a picture made from a file Codex picked by itself. The run ends as
  soon as the picture is there; the copy Codex keeps in `DATA_DIR/codex` is erased.
- It uses the server's own ChatGPT sign-in (`DATA_DIR/codex`), the one the chat uses with
  `ENGINE=chatgpt-subscription`. The feature's sheet in the apps (Settings › Features) has
  the switch, says whether the server is signed in and starts the sign-in with a code;
  without one, the first picture asked for also gives you the address and the code, as
  above. The coder's Codex login is another one, in the coder's
  container: it is never read or copied.
- No sign-in, a Free plan, the plan's limit reached: the assistant says so and makes no
  picture. It never goes to a billed key by itself: in the same request the code refuses
  it, and a key is used only when you ask in a message of yours.
- What OpenAI documents: image generation is built into Codex with a ChatGPT sign-in, for
  Plus, Pro, Business, Edu and Enterprise plans (not Free), and counts in the same usage
  limits as the rest of Codex, three to five times a turn without a picture on average. In
  Codex 0.174.0 the tool is offered only with the ChatGPT sign-in, never with an API key,
  and the picture comes back in the app-server's `imageGeneration` item.

## When it doesn't answer

- `Codex is still being installed`: the first start's download is under way.
- `Codex could not be installed: ...` in the log: the reason follows; check the server
  reaches `https://github.com`.
- `I couldn't start the ChatGPT sign-in`: device code sign-in is not allowed on your account
  (step 1), or Codex could not reach OpenAI.
- `Engine unavailable, the API takes this turn: ...` in the log: the reason follows (a usage
  limit, an error). A sign-in that no longer works gets a new code in the reply.
- `Codex is signed in with apiKey, not a ChatGPT plan`: something put an API key login in
  `DATA_DIR/codex`; delete `auth.json` there and restart.
