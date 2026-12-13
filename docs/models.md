# Several models, switched in the app

| | |
|---|---|
| **What it does** | More models are added from the Lineup app (web, iPhone, iPad, Mac) beside the server's own: an API key, your Claude or ChatGPT plan, or a local server (Ollama, LM Studio, any OpenAI-compatible address). Each can be tested and removed, and the one that answers is picked in Settings or by the chat's composer, from the next message on. |
| **What you need** | The hub (`HUB_ENABLED`) and a paired app. For a Claude plan, the `subscription` extra on the server; for a ChatGPT plan, nothing more (Codex is downloaded at the first use). |
| **Settings** | `MODELS_IN_APP` (on). The server's own model stays in `.env` ([setup.md, step 2](setup.md#2-the-model)). |
| **Check it works** | Settings → Models lists the server's model first; add one, tap **Test**, then pick it: the next reply in the chat comes from it. |
| **Verified** | The routes, the switch from one turn to the next with the conversation carried on, the guard on typed addresses and the file kept on the server: the test suite only, with stand-ins for the providers. A real switch between two providers, a Claude plan and a ChatGPT plan added from the app: not run yet. |

## How it works

The model set in `.env` is the server's own. It is always listed first, marked **Server**,
answers until another is picked, and can't be removed from the app. A model added in the
app is a provider, a model name and how it answers:

- **API**: the provider's API with your key (Anthropic, OpenAI, Mistral, Gemini, Groq,
  OpenRouter), or a server of yours by its address (Ollama, LM Studio, any OpenAI-compatible
  server), with a key only if it wants one.
- **Claude plan**: Claude Code on your Claude plan, signed in with the token
  `claude setup-token` prints on a computer with a browser ([subscription.md](subscription.md)).
- **ChatGPT plan**: Codex on your ChatGPT plan ([chatgpt-subscription.md](chatgpt-subscription.md)).
  The app shows a sign-in address and a code once the model is added; the login is the
  server's, one for every ChatGPT model.

A plan's model may carry an API key as well: the API then takes what the plan can't (a file
to read, a usage limit, an error), as with `.env`. Without one, the plan answers everything
and says so when it can't. Where the plan answers when a key is there follows
`SUBSCRIPTION_DISPLAYS`, the same for every model.

**Test** sends one short question to the model and says whether it answered, before or
after it is saved.

## What switching changes, and what it doesn't

Picking a model changes who writes the replies, from the next message on; a reply already
under way ends on the model it started with. The conversations, the memory, the tools, the
connectors, the automations, the tasks and every feature are the server's and stay as they
are: the next model reads the same conversation.

The server's own model calls (a web search's answer, a scanned PDF to read, the night's
dream, the meals' estimates) stay on the model of `.env`, whatever is picked: their smaller
models are set there (`WEB_SEARCH_MODEL`, `DRIVE_OCR_MODEL`...).

The model picked is kept: after a restart it answers again. When it can't any more (the
`subscription` extra removed, an unreadable file), the server's own answers and the log
says why.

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
- Picking a model sends your conversations and the memory to that provider from then on:
  the same as choosing it in `.env`.

## The apps

The Models screen is in Settings, and a small switch sits by the chat's composer when more
than one model is listed. An app that finds no `models` in the server's features (an older
server, or `MODELS_IN_APP=false`) shows neither; an older app on a newer server simply
doesn't show them, and the server's model keeps answering. The routes are in
[hub-api.md §36](hub-api.md#36-models).
