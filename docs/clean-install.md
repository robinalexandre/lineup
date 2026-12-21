# The quick start, run on a clean machine

**Tested on a clean Ubuntu 24.04 on 2026-12-07**, following the
[README's quick start](../README.md#quick-start) and [setup.md](setup.md) as written, as
a newcomer would, with placeholder credentials only.

What was exercised: installing Docker, the wizard (Docker path, Claude chosen with a
placeholder key, a town looked up, no Home Assistant, this machine only, no channel, no
optional feature), building the image, starting it, the health checks of step 6, Lineup on
the web answering at `/lineup/`, a request refused without the token, and one `/v1/ask`
answered end to end through a stub model server on the same machine (an OpenAI-compatible
stand-in that answers one fixed sentence). The path without Docker (step 1) was run too,
up to the same `/v1/ask`.

What was not: any call to a model provider (the Anthropic key was a placeholder, and the
agent was never asked anything with it), Home Assistant, every chat channel, every way of
reaching the agent other than "this machine only", the optional features, a real
Ubuntu Server's systemd (see the machine below).

## The machine

Ubuntu 24.04.5 LTS (`ubuntu:24.04`, arm64) in a privileged Docker container on a Mac, the
packages an Ubuntu Server install ships with added (`sudo curl git python3
ca-certificates tzdata`), and a user `sam` with sudo. Docker ran inside it
(Docker-in-Docker); with no systemd there, `dockerd` was started by hand where a server's
systemd starts it. Everything below ran as `sam`. The clone took the branch that fixed
what the first run met (listed at the end), before it was merged. The run came just
before the project's rename: the wizard's first line said `intelligent-home-agent setup`
and the module was `intelligent_home_agent`, `lineup_agent` today (the uvicorn line
below is written with today's name).

## The run

Docker, from its convenience script (setup.md, step 1):

```
$ curl -fsSL https://get.docker.com -o get-docker.sh
$ sudo sh get-docker.sh
$ docker compose version
Docker Compose version v5.8.1
$ docker ps
permission denied while trying to connect to the docker API at unix:///var/run/docker.sock
$ sudo usermod -aG docker $USER
# log out and back in
$ id -nG
sam sudo docker
```

The quick start:

```
$ git clone https://github.com/robinalexandre/lineup.git
$ cd lineup
$ python3 scripts/setup.py
intelligent-home-agent setup. Press Enter to keep the value in brackets.

# 1. Where it runs
Will the agent run with Docker Compose (no: straight with Python)? [Y/n]:

# The assistant
Assistant name (what you call it) [Assistant]:
Your first name, as it should call you (empty: no name): Sam
Language: en, fr, es, zh [en]:
Time zone (IANA name) [Etc/UTC]: Europe/Paris

# 2. The model: who answers?
  1. anthropic: Claude, with an Anthropic API key
  ...
Provider (number or name) [anthropic]:
API key (hidden, empty to skip): (a placeholder)
Model [claude-sonnet-5-6]:

# 3. The home: where you live (weather, travel time, local search results)
Nearest town or city (empty to skip): Lyon
Look up its coordinates with Open-Meteo (sends the city name)? [Y/n]:
  Found Lyon, France: 45.749, 4.848
Use it? [Y/n]:

# 3. The home: controlling it
Control the home through Home Assistant? [Y/n]: n

# 4. Reaching the agent: where will clients (phone, speaker) call it from?
Access (number or name) [local]:

# 5. Talking to it: how will you talk to the assistant?
Channels (numbers or names, comma-separated):

# What else do you want to set up now?
Set up now (empty: nothing more) (numbers or names, comma-separated):
  Not offered here: browser (needs the agent reached through Caddy, Traefik or Tailscale).
  Not offered here: jobs (needs a chat or a push, so that reports can reach you).
  Not offered here: night (needs a chat or a push, so that reports can reach you).

Wrote .env (readable by you only):
  AGENT_API_TOKEN = (set)
  LLM_PROVIDER = anthropic
  LLM_API_KEY = (set)
  LLM_MODEL = claude-sonnet-5-6
  ...

Next steps:
  Start: scripts/dc up -d --build (the first build takes a few minutes)
  The agent will answer at http://127.0.0.1:8000 (/health once it has started)
  Check: docs/setup.md, step 6. Clients authenticate with AGENT_API_TOKEN from .env.
  ...
$ ls -l .env
-rw------- ... .env
$ scripts/dc up -d --build
 Image intelligent-home-agent-agent Built
 Container intelligent-home-agent-agent-1 Started
$ curl -s --retry 10 --retry-all-errors --retry-delay 2 localhost:8000/health
{"status":"ok","version":"0.1.0"}
```

Step 6, the checks:

```
$ scripts/dc ps
agent Up 2 seconds (health: starting)
$ scripts/dc logs agent | grep tools:
... tools: get_current_datetime, create_reminder, get_weather, get_travel_time, web_search, ...
... on: model (anthropic, claude-sonnet-5-6), web search (native), web pages, memory (local), journal (365 days), documents
... off: Claude subscription, investigations, remote browser, calendar, mail, drives, ...
$ TOKEN=$(grep '^AGENT_API_TOKEN=' .env | cut -d= -f2)
$ curl -s localhost:8000/health/ha -H "Authorization: Bearer $TOKEN"
{"home_assistant":false}
$ curl -s -o /dev/null -w "%{http_code}\n" localhost:8000/lineup/
200
$ curl -s -o /dev/null -w "%{http_code}\n" localhost:8000/v1/ask -H "Content-Type: application/json" -d '{"text": "hi"}'
401
```

A request answered, with no model provider called: a stub OpenAI-compatible server on
the machine (port 8089), and the wizard run again, choosing **replace**, then
`openai-compatible`, `http://host.docker.internal:8089/v1`, no key, model `stub-model`:

```
$ scripts/dc up -d --build
$ curl -s localhost:8000/v1/ask -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"text": "What can you do?"}'
{"reply":"Hello Sam, the stub model answers.","conversation_id":"default","actions":[],"follow_up":true}
# the stub received one chat completion for stub-model, with the agent's 30 tools
```

Without Docker (step 1), in a second clone, the same wizard answering `n` to Docker:

```
$ python3 -m venv .venv
The virtual environment was not created successfully because ensurepip is not
available.  On Debian/Ubuntu systems, you need to install the python3-venv
package using the following command.
$ sudo apt install python3-venv
$ python3 -m venv .venv && . .venv/bin/activate
$ pip install ".[documents]"
$ python scripts/setup.py
$ uvicorn lineup_agent.main:app --host 127.0.0.1 --port 8000
$ curl -s localhost:8000/health
{"status":"ok","version":"0.1.0"}
$ curl -s localhost:8000/v1/ask ...
{"reply":"Hello Sam, the stub model answers.","conversation_id":"default","actions":[],"follow_up":true}
```

Without Pango installed, the log says `create_pdf is off: WeasyPrint needs Pango on this
system`, and the rest runs: setup.md now names the package.

## What stopped the first run

Each was fixed in the docs or the code before the run above:

- **The agent did not start.** The default image (and a plain `pip install`) crashed on
  `No module named 'androidtvremote2'`: the cameras' code took a helper from the TV's
  module, which needs that optional library. The helper now lives on its own, and a test
  imports the app with every optional library missing.
- **`permission denied while trying to connect to the docker API`** on every
  `scripts/dc` command: Docker's install leaves it to root. setup.md, step 1, now says
  `sudo usermod -aG docker $USER`.
- **`python3 -m venv` fails on Ubuntu** without `python3-venv`, and PDFs need Pango:
  setup.md and deployment.md now name both packages.
- **The health check printed nothing** right after `up -d`: the agent takes a few
  seconds to start, and `curl -s` is silent on a refused connection. The quick start now
  retries.
- What the quick start needs before it starts (git, Python 3) is now said, and the wizard
  names `scripts/dc` like the docs.
