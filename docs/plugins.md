# Plugins: code of your own, without a fork

| | |
|---|---|
| **What it does** | Loads Python code of your own at startup: tools for the model, loops that run in the background, routes (for the Lineup app or anything else), words for the assistant's instructions, and settings of its own. A persona file adds what you write about the assistant and your home. You keep your additions in your own repository and update Lineup as it is. |
| **What you need** | A Python module with a `setup(ctx)` function, where the agent can import it: a package installed in the image, a module on its path, or a folder mounted into the container. For people who code. |
| **Settings** | `PLUGINS` (modules, comma-separated), `PLUGINS_DIR` (a folder), `PERSONA_FILE` (a text file). Installed packages with a `lineup_agent.plugins` entry point load without a setting. |
| **Check it works** | The startup log has a `plugin <name>: … tool(s), … loop(s)…` line for each, and the plugin's tools in its `tools:` line; a plugin that failed is logged as `Plugin <name> left out` with its error. |
| **Verified** | Tested with the sample plugin of `tests/plugins/` (a tool, a loop, a plain route and an app route, prompt words, settings) through the real startup; no third-party plugin was run yet. |

A plugin runs inside the agent with everything the agent can reach: its settings, its
secrets, its files. Install only code you wrote or read.

## Where plugins are found

At each start, in this order, each name once:

1. **Entry points.** An installed package that declares one in its `pyproject.toml`:

   ```toml
   [project.entry-points."lineup_agent.plugins"]
   my_plugin = "my_package.plugin"
   ```

2. **`PLUGINS`**: module names, comma-separated (`my_package.plugin,other`), imported as
   usual.
3. **`PLUGINS_DIR`**: every `*.py` file and every package (a folder with `__init__.py`) of
   the folder, but names starting with `_` or `.`. They are imported as
   `lineup_plugins.<name>`, so they never clash with the agent's own modules.

The entry point or module is either the module holding `setup`, or `setup` itself. A
plugin that fails to import, has no `setup`, or raises in it is left out whole (nothing it
added is kept) and logged; the agent starts without it.

In Docker, the simplest is an image of your own built on the published one:

```dockerfile
FROM ghcr.io/robinalexandre/lineup:latest
COPY my-plugins /app/my-plugins
RUN pip install --no-cache-dir /app/my-plugins
```

or a folder mounted read-only, with `PLUGINS_DIR=/app/plugins`:

```yaml
services:
  agent:
    volumes:
      - ./plugins:/app/plugins:ro
```

## Writing one

```python
from fastapi import APIRouter
from pydantic_settings import BaseSettings, SettingsConfigDict

from lineup_agent.hub import ROUTE, AppDevice
from lineup_agent.plugins import PluginContext
from lineup_agent.tools.base import Tool, ToolContext


class GreeterSettings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="GREETER_", env_file=".env", extra="ignore")

    greeting: str = "Hello"


def setup(ctx: PluginContext) -> None:
    config = ctx.config(GreeterSettings)

    async def greet(args: dict, _: ToolContext) -> str:
        return f"{config.greeting}, {args['name']}"

    ctx.add_tools(
        Tool(
            name="greet",
            description="Greets someone by name.",
            input_schema={
                "type": "object",
                "properties": {"name": {"type": "string"}},
                "required": ["name"],
            },
            handler=greet,
        ),
        domain="greetings",
    )
    ctx.describe_domain("greetings", "Greetings", "says hello")
    ctx.prompt("When the user wants to greet someone, use greet.")

    router = APIRouter()

    @router.get(f"{ROUTE}/greeter")
    async def for_the_app(me: AppDevice) -> dict:
        return {"greeting": config.greeting}

    ctx.router(router)
```

`setup` is a plain function, called once at startup, before the agent's tools are put
together. It only declares: what it adds is started by the agent.

## What the context gives

| | |
|---|---|
| `ctx.name`, `ctx.settings`, `ctx.http`, `ctx.log` | The plugin's name, the agent's settings, its shared `httpx.AsyncClient` (closed by the agent), a logger named after the plugin. |
| `ctx.data_dir` | `DATA_DIR/plugins/<name>`, made on first use: what the plugin keeps across restarts. |
| `ctx.add_tools(*tools, domain=None)` | Tools for the model. They follow the agent's rules: the flags of `Tool` (`taints`, `needs_clean_turn`, `needs_user_request`…, see [AGENTS.md](../AGENTS.md#tool-flags)) decide what waits for your yes. A name the agent already has is left out and logged. `domain` groups them in `what_i_can_do`. |
| `ctx.describe_domain(key, label, summary)` | How `what_i_can_do` names a domain of the plugin's. |
| `ctx.background(loop, name=None, label="", does="")` | A coroutine function started with the agent and cancelled when it stops: a watcher, a schedule (loop and sleep inside). With `name`, `what_i_can_do` lists it among what runs by itself. |
| `ctx.router(router)` | A FastAPI `APIRouter` served by the agent. A route for the Lineup app goes under `/hub/v1` and takes `me: AppDevice` (`lineup_agent.hub`), so only a paired app reaches it; any other route checks its own caller. |
| `ctx.prompt(text_or_function)` | Words added to the assistant's instructions, after its own help on the tools: a text, or a function called at each request (an empty answer adds nothing; one that fails is logged and skipped). |
| `ctx.config(Model)` | The plugin's own settings: a pydantic-settings `BaseSettings` subclass read from the environment (and `.env` when its `model_config` says so). One that does not validate leaves the plugin out. |
| `await ctx.tell(text, title=None)` | A line for you, written by the plugin's code: in the main chats, else as a push notification. From a loop or a route, once the agent has started. |
| `ctx.live_wind_source(source)` | A source of wind measured now, joined to those of `LIVE_WIND_SOURCES` for `get_live_wind` and the activity alerts: an object with `name`, `max_age` and `async nearest(lat, lon, radius_km, now)` returning a `lineup_agent.tools.live_wind.Reading` or `None`. |
| `ctx.browser_pace(pace)` | A pace for the remote browser's requests to some sites (`lineup_agent.tools.browser.SitePace`): `applies(host)`, `request()` (an async context manager held around each page load and click), `block()`, `lift()` and `blocked_error()`. A 403 or a bot-protection block calls `block()`; the user passing the check (`request_login`) calls `lift()`. The plugin's own tools hold the same object, so one pace covers both. |
| `ctx.on_stop(cleanup)` | Called (awaited when async) when the agent stops. |

## A persona file

`PERSONA_FILE` names a text file (Markdown is fine) you write about the assistant, your
home and how to answer: the names you give your rooms and devices, the places you go, the
tone you like, examples in your language. Its text is added to the assistant's
instructions at startup, right after who it is, under "What your owner wrote about you".
The agent's own rules (what waits for your yes, what it never does with content written
by others) still come first: a persona cannot loosen them.

Keep it to what is true for long; what changes goes to the [memory](memory.md). Up to
40 000 characters are read; a file that cannot be read is logged and skipped. A change is
read at the next start.

## The name, the persona and the face from the app

The Lineup web app changes all three at any time, from the assistant's card (the chat's
title, then **Name, character and face**); the routes are in
[hub-api.md §44](hub-api.md#44-the-assistants-name-persona-and-face).

- **Nothing changes by itself.** A server keeps `ASSISTANT_NAME` and `PERSONA_FILE` until
  you save something there. What you save is kept with the other settings set in the app
  (`HUB_DIR/server-settings.json`) and wins over `.env` from then on; "Back to the server's"
  gives a field back to `.env`.
- **The name** is up to 40 characters and three words of letters and digits (`Iris`,
  `Jean-Luc`, `R2 D2`). The persona written in the app is up to 8 000 characters and
  replaces `PERSONA_FILE`'s text, which is not edited.
- **Applied at once** to the assistant's replies, the apps and the chat's notifications. The
  reports the server writes by itself (dreams, coding jobs, the nightly review, ntfy's
  titles) take a new name at the next start; the app says so.
- **Nothing moves.** With the memory or the tasks in a repository, their folder is named
  after the assistant: the first rename keeps that folder (`ASSISTANT_FOLDER`).
- **No rule loosens.** The name is checked to be a name, the persona reaches the
  instructions where `PERSONA_FILE`'s does, under the sentence that keeps the rules first,
  and what waits for your yes is enforced by the code, not by the instructions.
- **The face** is a picture you import (JPEG, PNG or WebP, 12 MB at most, cut square,
  written again from its pixels so that no metadata of the file is kept) or one made from
  a description by the image provider of the [Pictures](documents.md) feature, then changed
  by small requests ("shorter hair", "as a watercolour"), each starting from the version you
  pick. Every picture is a version, the last twelve are kept, and only the one you choose
  becomes the face; without one the initial stays.
- **A generated picture is billed** by its provider, on your account there: one leaves only
  when you press the button, eight per device in ten minutes at most. Without a provider
  the app says what is missing and importing still works. Your description and the version
  you start from go to that provider.

- **The face moves a little** in the chat's title with what the assistant does: a ring that
  widens while you record a voice message, a slow breath while it thinks, a turning arc
  while a tool runs, a nod when a reply arrives, a ring that fades when an action is done
  and a short shake when one fails. The app draws it from what the chat already knows, around
  any picture and around the initial alike: nothing is generated and nothing is billed. At
  rest nothing moves, and with the system's "Reduce motion" setting nothing moves at all (a
  still ring says the assistant is busy).
- **The face takes expressions**, once you asked for them: under the face, **Generate the
  expressions** makes six more portraits from it (smile, amusement, surprise, care, focus, wink),
  the picture itself staying its neutral look. Each one is a picture billed by your image
  provider, made only on that press, one after the other; those made are kept if one fails,
  and **Remove the expressions** gives the one picture back. In the chat the face then shows
  what the assistant does (attentive while you record, focused while it thinks or acts) and
  the look it gave its reply, for a few seconds, with a soft fade between the portraits. The
  assistant names that look with a short tag at the end of its reply, which the server takes
  out of the words: no model call is added. The face you start from goes to the provider.
  Without expressions the face stays the one picture and moves as above; with "Reduce
  motion" an expression changes at once, without a fade. An expression can come with a small
  move of the face, played once: the wink tilts it for a moment, then the face is back.
- **The assistant can add expressions of its own**, if you switch **Create new expressions**
  on under the face (it is off until you do: each one is a picture billed by your image
  provider). When none of its expressions fits a reply, it asks for a new one in a few
  words, with a name and a move; the reply is not delayed and shows the closest expression
  it has, the new portrait is drawn afterwards from the chosen face and is reused from then
  on. It keeps twelve at most and adds three a day at most, and only from a conversation in
  which it read nothing written by someone else. Switched off, those it added stay; each can
  be forgotten from the same screen. When you choose another face, their names and
  descriptions are kept and their portraits are missing until **Generate the missing ones**,
  or until the assistant asks for one again.
- **A larger portrait floats over the chat** when the assistant has a face: drag it anywhere
  over the thread (or move it with the arrow keys), hide it with its button and bring it
  back from the button beside the assistant's name. Where it sits and whether it is hidden
  are kept on the device. It never reaches the title or the message field, and only the
  round portrait itself takes the pointer; over a narrow window it does cover a corner of
  the thread, which is what moving and hiding it are for.

Never run against a real image provider, and the screen, the moving face, its expressions
and the floating portrait were only run in tests (no browser session against a real server):
how alike the portraits of one face come out depends on the provider and was never seen.
No model was seen asking for an expression of its own either: that ran with scripted replies.
The native iOS and macOS app has the
same screen, on the assistant's card, and shows the face in the chat's title and on the card,
from a server at API level 8. From level 9 it also makes the expressions, shows them in the
chat and floats the larger portrait over the thread (dragged, hidden and brought back from
the toolbar); the disc itself does not move there. From level 10 it plays an expression's
move (the wink), and has the switch for the expressions the assistant adds and the list of
those it added. None of it was run on a device, nor compiled, yet.

## What a plugin cannot do

- Replace or remove a tool, a route or a rule of the agent's own: it only adds.
- Run without the user's go what the tool flags say waits for it: the registry parks its
  tools' writes as it does the agent's own.
- Rely on anything but this page as a stable interface: the agent's other modules may
  change between releases.
