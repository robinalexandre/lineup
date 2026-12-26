# Several models, switched in the app

| | |
|---|---|
| **What it does** | More models are added from the Lineup app (web, iPhone, iPad, Mac) beside the server's own: an API key, your Claude, ChatGPT or GitHub Copilot plan, or a local server (Ollama, LM Studio, any OpenAI-compatible address). Each can be tested and removed (the server's own turned off), and the one that answers is picked in Settings or by the chat's composer, from the next message on. Every model call follows it, background work included, unless you give the background its own model. |
| **What you need** | The hub (`HUB_ENABLED`) and a paired app. For a Claude or GitHub Copilot plan, the `subscription` extra on the server; for a ChatGPT plan, nothing more. The program of a plan is downloaded at its first use. |
| **Settings** | `MODELS_IN_APP` (on). The server's own model stays in `.env` ([setup.md, step 2](setup.md#2-the-model)). |
| **Check it works** | Settings → Models lists the server's model first; add one, tap **Test**, then pick it: the next reply in the chat comes from it. Under **Background work**, pick another model: the log names it when one of its calls falls back to the server's model. |
| **Verified** | The routes, the switch from one turn to the next with the conversation carried on, the background calls following their model and falling back, the guard on typed addresses and the file kept on the server: the test suite only, with stand-ins for the providers. A real switch between two providers, a Claude, ChatGPT or GitHub Copilot plan added from the app, an answer from OpenCode: not run yet. OpenCode's address and its refusals were checked without a key. |

## How it works

The model set in `.env` is the server's own. It is listed first, like the others, and
answers until another is picked. Its settings live in the server's settings (`.env` or
Doppler), so the app can't remove it: **Turn off** takes it out of the choices (it stays
listed, marked **Off**, with **Turn on**), and it can't be turned off while it answers: pick
another model first. A model added in the app is a provider, a model name and how it
answers:

- **API**: the provider's API with your key (Anthropic, OpenAI, Mistral, Gemini, Groq,
  OpenRouter, [OpenCode](#opencode)), or a server of yours by its address (Ollama, LM Studio, any OpenAI-compatible
  server), with a key only if it wants one.
- **Claude plan**: Claude Code on your Claude plan, signed in with the token
  `claude setup-token` prints on a computer with a browser ([subscription.md](subscription.md)).
- **ChatGPT plan**: Codex on your ChatGPT plan ([chatgpt-subscription.md](chatgpt-subscription.md)).
  The app shows a sign-in address and a code once the model is added; the login is the
  server's, one for every ChatGPT model. Codex offers no long-lived token like
  `claude setup-token` that we could find (its sign-in is the device code, or an API key,
  which is the API and not the plan), so the device code is the only way for now.
- **Copilot plan**: the models of your GitHub Copilot plan
  ([copilot-subscription.md](copilot-subscription.md)), signed in the same way, on GitHub.
  Every reply and every background call uses the plan's allowance, and on an individual plan
  GitHub may train its models on your exchanges unless you
  [turn it off](https://github.com/settings/copilot). It takes no API key.

Two sign-ins can't be used:

- **Gemini CLI**: Google no longer serves personal logins there and forbids other software to
  use them. Take Google Gemini with a free key from [Google AI Studio](https://aistudio.google.com).
- **Cursor**: it has no API for its models. Take any API key above, or Ollama.

A Claude or ChatGPT plan's model may carry an API key as well: the API then takes what the plan
can't (a file to read, a usage limit, an error), as with `.env`. Without one, the plan answers everything
and says so when it can't. Where the plan answers when a key is there follows
`SUBSCRIPTION_DISPLAYS`, the same for every model.

**Test** sends one short question to the model and says whether it answered, before or
after it is saved.

## OpenCode

[OpenCode](https://opencode.ai/docs/console/harnesses/) sells many makers' models behind one
key, paid from the credits of your account: make the key in its
[console](https://opencode.ai/console) (API keys), and copy a model's name from its
[list](https://opencode.ai/inference/v1/models), such as `kimi-k3`.

- **Which models.** OpenCode says it serves every paid text model in the Chat Completions
  format Lineup speaks, translating for those whose maker uses another one. What isn't a text
  model (pictures, video, speech, embeddings) can't answer, and the free ones only work in
  OpenCode itself: the test then says what OpenCode answered, such as `Model is unavailable.`
  or `Free models work in OpenCode…`. Pick one that calls tools.
- **Not the Go subscription.** Its [rules](https://opencode.ai/docs/console/go/) keep it to a
  coding agent's usual traffic, which an assistant is not. Lineup never calls its address:
  only the pay-as-you-go one.

## What switching changes, and what it doesn't

Picking a model changes who writes the replies, from the next message on; a reply already
under way ends on the model it started with. The conversations, the memory, the tools, the
connectors, the automations, the tasks and every feature are the server's and stay as they
are: the next model reads the same conversation.

The model picked is kept: after a restart it answers again. When it can't any more (the
`subscription` extra removed, an unreadable file), the server's own answers, even turned
off, and the log says why.

## Who does what

Two roles share the models:

- **Chat**: the conversation, and the tasks and briefings the assistant runs as turns of it.
- **Background work**: every other model call the assistant makes by itself: a web
  search's answer, a scanned PDF or a picture to read, the night's dream, the meals'
  estimates, the notes' topics, a coder's report rewritten, a mail folder suggested.

By default the background follows the model picked for the chat, so everything uses the
model you pick. Under **Background work** in the Models screen you can give it another
model of the list (a cheaper or a local one), or set it back to **Same as chat**. The
change counts from the next call; a call under way ends on its model.

The model of `.env` is the fallback. When the background model can't answer (signed out, a
usage limit, unreachable, an error), the call goes to `.env`'s model and the log says so.
The same goes for what only `.env`'s provider can take: a search with Anthropic's own
search tool when the background model is another provider's API, a file already uploaded
to `.env`'s account, code run in Anthropic's sandbox, a PDF for a provider that doesn't
read PDFs. A search or a picture that needs a plan's own tools goes to the background
model when it is on a plan, else to `.env`'s plan. The startup reviews and the TV
navigator stay on `.env`'s model. While the background follows `.env`'s model, the smaller
models set there for each job (`WEB_SEARCH_MODEL`, `DRIVE_OCR_MODEL`, `DREAMS_MODEL`...)
are used as before; on another model, that model does every job.

Removing the model that does the background work, or turning the server's model off while
it does, sets the background back to **Same as chat**. With Models turned off, everything
goes to `.env`'s model.

## When a sign-in ends

Your assistant tells you, in your main chats or by push, between 9:00 and 21:00 and once per
trouble. These messages are written by the code: a model signed out could not write them.

| | When you hear of it | How to renew it |
|---|---|---|
| **Claude plan** (`claude setup-token`, a year) | A month before its end; three months before when its real age is unknown (a token made elsewhere: the year is counted from the day the server first saw it) | "Renew your Claude sign-in" in the chat, with `PUBLIC_URL`; else `claude setup-token` on a computer |
| **ChatGPT or GitHub Copilot plan** (no known end) | Once it is signed out | Settings, Models: sign in again |
| **API key**, any provider | Once the provider refused it twice in a row (401) | Settings, Models: remove the model and add it with a new key; `LLM_API_KEY` for the server's own |
| **Google or Microsoft account** | Once the provider refused its sign-in | Settings, Accounts |

**Claude, from your phone.** The link leads to a page of the server, valid ten minutes: sign
in to Claude from there, then paste the code Claude shows on that page, never in the chat. The
server runs `claude setup-token` itself, asks one short question with the new token, and only
then uses it. If Claude already refuses the old token and no API key takes over, any message
you write gets that link in reply.

The new token never goes into `.env` or Doppler: it is kept in `DATA_DIR/claude-tokens.json`
(mode 600, not in the hub's backup) and stands for the one it replaced, for every model that
used it and for the coder, which keeps its own copy in its volume. Change
`CLAUDE_CODE_OAUTH_TOKEN` in your settings and yours is used again.

An agent that made this token by itself, in a browser signed in to your account, was left out
on purpose: it would need the right to approve a year of access alone, which a hostile page
could turn to its own use.

Verified with Claude Code 2.1.355: the address, a refused code, an invalid token turned down.
A whole renewal with an accepted code has only run against a stand-in.

## Turning Models off

Turned off (`MODELS_IN_APP=false`, or the Models switch in the app's Features list), the
server's own model, the one of `.env`, answers from the next message on, at once, whatever
was picked; the Features list names it on the Models row ("When off, the server's model
answers: Anthropic (Claude) claude-sonnet-5-6."). The models added and the one picked stay
in `models.json`: turned on again, the model picked answers again.

## Keys and addresses

- A key or a token goes one way: sent once from the app, kept in `DATA_DIR/models.json`
  (mode 600, readable by the agent's user only), never sent back to an app, never written to
  the log. `models.json` is not in the hub's backup: after a restore, add the keys again.
- Only a paired app may add, remove or pick a model.
- A named provider is called at its own address only. An address typed for a local server
  is called over http or https, on a public address or one of your home network, never the
  server's own (loopback), a link-local one (the cloud's metadata service) or a multicast
  one; it is checked again at every connection, redirects are not followed, and what such a
  server answers on an error is never repeated to the app.
- The agent runs in a container, so `localhost` is the container itself and is refused. For
  a model server in another container of the same Compose project, type its service name
  (`http://ollama:11434`); for one on the server's host, `http://host.docker.internal:11434`
  (docker-compose.yml maps that name on Linux too); for another machine, its LAN address
  (`http://192.168.1.50:11434`).
- The address of the server's own model (`LLM_BASE_URL`) reaches the apps without a login, a
  query or a fragment.
- Picking a model sends your conversations and the memory to that provider from then on:
  the same as choosing it in `.env`.

## The apps

The Models screen is in Settings, and a small switch sits by the chat's composer when more
than one model is listed. The **Background work** picker shows only when the server sends
the roles (an older server doesn't); an older app on a newer server leaves the background
on **Same as chat**. An app that finds no `models` in the server's features (an older
server, or `MODELS_IN_APP=false`) shows neither; an older app on a newer server simply
doesn't show them, and the server's model keeps answering. An app older than the Copilot plan
lists GitHub Copilot as an API: added there without a key, it is the plan all the same, its
way of answering shown as "Other", and the first message in the chat gives the sign-in code.
The routes are in
[hub-api.md §36](hub-api.md#36-models).
