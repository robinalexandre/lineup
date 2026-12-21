---
source: docs/clean-install.md
source-sha256: c5706ca95d2e485ee6bf6dd3dbfbd045e91341d0dd46d4ade1fbd03f4cfd47fc
---

# Le démarrage rapide, sur une machine neuve

**Testé sur un Ubuntu 24.04 neuf le 2026-12-07**, en suivant le
[démarrage rapide du README](README.md#démarrage-rapide) et [setup.md](setup.md) à la lettre,
comme le ferait un nouveau venu, avec seulement des identifiants factices.

Ce qui a été essayé : l'installation de Docker, l'assistant d'installation (avec Docker,
Claude choisi avec une clé factice, une ville cherchée, sans Home Assistant, cette machine
seulement, aucune messagerie, aucune fonction en option), la construction de l'image, son
démarrage, les vérifications de l'étape 6, Lineup sur le web qui répond à `/lineup/`, une
requête refusée sans le jeton, et un `/v1/ask` traité de bout en bout par un faux serveur de
modèle sur la même machine (un remplaçant compatible OpenAI qui répond toujours la même
phrase). Le chemin sans Docker (étape 1) a aussi été suivi, jusqu'au même `/v1/ask`.

Ce qui ne l'a pas été : tout appel à un fournisseur de modèle (la clé Anthropic était
factice, et on n'a jamais rien demandé à l'agent avec elle), Home Assistant, toutes les
messageries, toutes les façons de joindre l'agent autres que « cette machine seulement »,
les fonctions en option, le systemd d'un vrai Ubuntu Server (voir la machine ci-dessous).

## La machine

Ubuntu 24.04.5 LTS (`ubuntu:24.04`, arm64) dans un conteneur Docker privilégié sur un Mac,
avec les paquets qu'installe Ubuntu Server (`sudo curl git python3
ca-certificates tzdata`), et un utilisateur `sam` avec sudo. Docker tournait à l'intérieur
(Docker-in-Docker) ; sans systemd, `dockerd` a été lancé à la main, là où le systemd d'un
serveur le lance. Tout ce qui suit a tourné en tant que `sam`. Le clone a pris la branche
qui corrigeait ce que le premier essai avait rencontré (listé à la fin), avant sa fusion.
L'essai a eu lieu juste avant que le projet change de nom : la première ligne de
l'assistant d'installation disait `intelligent-home-agent setup` et le module s'appelait
`intelligent_home_agent`, aujourd'hui `lineup_agent` (la ligne uvicorn ci-dessous est
écrite avec le nom d'aujourd'hui).

## L'essai

Docker, avec son script d'installation (setup.md, étape 1) :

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

Le démarrage rapide :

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

Étape 6, les vérifications :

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

Une requête traitée sans appeler aucun fournisseur de modèle : un faux serveur compatible
OpenAI sur la machine (port 8089), et l'assistant d'installation relancé, en choisissant
**replace**, puis `openai-compatible`, `http://host.docker.internal:8089/v1`, sans clé,
modèle `stub-model` :

```
$ scripts/dc up -d --build
$ curl -s localhost:8000/v1/ask -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" -d '{"text": "What can you do?"}'
{"reply":"Hello Sam, the stub model answers.","conversation_id":"default","actions":[],"follow_up":true}
# the stub received one chat completion for stub-model, with the agent's 30 tools
```

Sans Docker (étape 1), dans un deuxième clone, le même assistant d'installation en
répondant `n` à Docker :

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

Sans Pango installé, le journal affiche `create_pdf is off: WeasyPrint needs Pango on this
system`, et le reste tourne : setup.md donne maintenant le nom du paquet.

## Ce qui a bloqué le premier essai

Chaque point a été corrigé dans la documentation ou le code avant l'essai ci-dessus :

- **L'agent ne démarrait pas.** L'image par défaut (et un simple `pip install`) plantait
  sur `No module named 'androidtvremote2'` : le code des caméras empruntait une fonction au
  module de la télé, qui a besoin de cette bibliothèque en option. Cette fonction vit
  maintenant à part, et un test charge l'application sans aucune des bibliothèques en
  option.
- **`permission denied while trying to connect to the docker API`** à chaque commande
  `scripts/dc` : l'installation de Docker le réserve à root. setup.md, étape 1, indique
  maintenant `sudo usermod -aG docker $USER`.
- **`python3 -m venv` échoue sur Ubuntu** sans `python3-venv`, et les PDF ont besoin de
  Pango : setup.md et deployment.md citent maintenant les deux paquets.
- **La vérification de santé n'affichait rien** juste après `up -d` : l'agent met quelques
  secondes à démarrer, et `curl -s` ne dit rien quand la connexion est refusée. Le démarrage
  rapide réessaie maintenant.
- Ce qu'il faut avant de commencer le démarrage rapide (git, Python 3) est maintenant
  indiqué, et l'assistant d'installation parle de `scripts/dc` comme la documentation.
