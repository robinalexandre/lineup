# Frequently asked questions

- [Why the AGPL?](#why-the-agpl)
- [How does it compare with Home Assistant Assist?](#how-does-it-compare-with-home-assistant-assist)
- [What does the model cost?](#what-does-the-model-cost)
- [What leaves my server?](#what-leaves-my-server)
- [What hardware does it need?](#what-hardware-does-it-need)
- [Which platforms are supported?](#which-platforms-are-supported)

## Why the AGPL?

Lineup is free software under the [GNU AGPL v3](../LICENSE): use it, change it and host it
for yourself as you like. The AGPL adds one thing to the GPL: if you run a modified version
as a service for other people, you must offer them its source under the same license. An
assistant that reads people's mail and acts on their home is exactly the kind of software
that gets hosted for others, and its users should be able to see the rules it runs by,
improvements included. Running it for yourself and your household asks nothing of you.

Versions released before the change to the AGPL stay available under MIT.

## How does it compare with Home Assistant Assist?

They do different jobs and work together.

- **Assist** is Home Assistant's own voice pipeline: voice satellites, the companion apps,
  its intents. For plain device commands ("turn off the living room") it is instant and
  local, and that is where those commands belong.
- **Lineup** is for what needs reasoning across more than the house: your mail, calendar,
  files, the web, a morning briefing, tasks it runs on a schedule, a chat in WhatsApp or
  Telegram. It reaches Home Assistant through its REST API, sees only the entity domains you
  expose, and its safety rules (no action after reading others' content without your go,
  locks and alarms confirmed in a later message) are enforced in its code.

To use both from one microphone, Home Assistant hands a sentence to Lineup: a custom
sentence with a wildcard ("ask the agent ...") and an `intent_script` that calls Lineup's
`/v1/ask` through a `rest_command`, then speaks the reply. Everything else keeps going to
Assist's built-in intents. The configuration is in
[integrations.md](integrations.md#home-assistant-assist).

Be aware: that bridge has **not been run against a real Home Assistant** from this
repository yet. It was written from Home Assistant's documentation and needs a recent
version (`rest_command` responses, `stop` with a response variable). If you try it, an
issue saying what worked is welcome.

## What does the model cost?

It depends on the provider, the model and how much you use it, so there is no single
figure; the project publishes none it hasn't measured. What decides the bill:

- **An API key** (`ENGINE=api`, the default): every request is billed by the provider, per
  token. A request that uses tools is several model calls (one per round of tools), and
  long content read by a tool (an email, a page) counts as input.
- **Your Claude subscription** (`ENGINE=subscription`, Claude only): replies are written by
  Claude Code signed in to your own Pro or Max plan, within that plan's usage limits, which
  your own Claude Code sessions share. By default only the chat goes to the plan
  (`SUBSCRIPTION_DISPLAYS=chat`); voice and the briefing stay on the API, where the wait is
  shorter. With an API key as well, the API takes over for a file you send, during a usage
  limit (for half an hour) or after an error (for five minutes); without one, the plan
  reads the file, and during a limit or an error the agent says it can't answer that turn. The server's own model calls (a web search answer,
  reading a scanned PDF) also go to the plan first. Anthropic decides what a plan may be
  used for and asks products like this one to use an API key: don't count on the plan alone,
  read its terms, and use an API key for anything you share with others.
  Details: [subscription.md](subscription.md).
- **A local model** (Ollama, LM Studio, llama.cpp...): no bill per request, only your
  hardware and its power. Small local models call tools less reliably than large hosted
  ones ([setup.md](setup.md#2-the-model)).

Optional features add their own calls or services: the nightly dreams, foresight and
review, coding jobs (Claude Code on your plan, or Managed Agents on the API), the code
sandbox (Anthropic's API), generated pictures (Google or OpenAI), spoken replies
(ElevenLabs). Each is off until you turn it on, and its page says what it calls.

## What leaves my server?

Everything Lineup keeps (memory, journal, conversations, tasks, notes, the hub's data)
stays on your server. The project holds none of it: it runs no server that sees your
conversations, and the only thing it runs for you is the published app's push relay,
which sees no text (below). What goes out, and only when the feature is on:

- **The model provider** gets each conversation with what the tools returned in it (an
  email read, a page, a calendar event). With the subscription engine it goes to Anthropic
  through Claude Code, whose telemetry is switched off. With a local model nothing leaves.
- **The map service**, with place names on (`LOCATION_PLACE_NAMES=true`): each position of
  your phone outside your own places goes to the Nominatim server of `NOMINATIM_URL`
  (OpenStreetMap's public one by default, or one you run). Inside your places nothing is
  sent; off, nothing is sent at all ([location.md](location.md#place-names)). Travel times
  send the destination to OpenStreetMap's Nominatim and OSRM.
- **Pushes to the Lineup app.** Through the publisher's relay (`HUB_PUSH=relay`, the
  default without your own APNs key; `HUB_PUSH=off` turns pushes off), the relay only gets
  a device token, a generic text ("Something new for you"), the kind of event, a badge
  count and an opaque reference; the app fetches the real text from your
  hub, so the relay never sees a title, a body or an item. With your own APNs key
  (`HUB_PUSH=direct`), pushes go to Apple with their text, except where a device hides
  titles ([hub.md](hub.md#push-notifications)). ntfy pushes carry their text to the ntfy
  server you chose.
- **The services you connect** (mail, calendar, drives, Home Assistant, a chat app, a
  connector) get what the agent asks of them, and a web search sends its query.

The agent sends no telemetry or analytics of its own. The Lineup apps' usage summary (which
screens you use, names and counts only) stays on your server too, and you can switch it off
([usage-analytics.md](usage-analytics.md)). The full list, feature by feature:
[deployment.md](deployment.md#data-that-leaves-the-server).

## What hardware does it need?

Little, for the agent itself: one Python process, with the model running at the provider.

- **A small server, a mini PC, a NAS, a VPS or a Raspberry Pi 4 or 5** (64-bit system) with
  Docker is enough. A Pi that already runs Home Assistant may be short on memory for both.
- **Optional parts weigh more**: the remote browser some 700 MB of memory; the speech model
  and the knowledge base's embedding model about 500 MB of disk each; Claude Code (the
  subscription engine, the coding jobs) about 400 MB
  ([deployment.md](deployment.md#where-to-run-it)).
- **A local model** needs hardware for the model itself, usually a separate, stronger
  machine running Ollama or LM Studio that the agent reaches over the network
  ([setup.md](setup.md#2-the-model)).
- Lineup's Docker images are published ready-made for amd64 and arm64 with each release:
  nothing is built on your machine unless you ask
  ([deployment.md](deployment.md#the-images)).

## Which platforms are supported?

- **The server**: Linux with Docker and the Compose plugin is the main target, on amd64 or
  arm64. Without Docker, any system with Python 3.12 or later runs the agent itself, but
  the parts that are containers (the remote browser, the knowledge base, file drives,
  coding jobs) are yours to run; the remote browser needs Docker. On arm64, the remote
  browser uses a Chromium image, since Google builds Chrome for amd64 only
  ([browser.md](browser.md)). macOS works for trying it out. Windows is not covered by the
  docs or tested, except for the private bridge's computer side.
- **Ways to talk to it**: Siri Shortcuts, Home Assistant Assist, Google Home, Alexa, a
  WhatsApp or Telegram chat, ntfy pushes, and any HTTP client
  ([integrations.md](integrations.md)).
- **The Lineup app**: for iPhone, iPad and Mac, free
  [on the App Store](https://apps.apple.com/app/id6840442493), or built yourself from
  [apple/](../apple). On any other device, the hub serves the
  same screens as a web app at `/lineup/` ([lineup-web.md](lineup-web.md)).
