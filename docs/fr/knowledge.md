---
source: docs/knowledge.md
source-sha256: 21a0c171a2a110d8c7ffe841ac0a9ecd89d285b2f7bd56b56052d60200365a7a
---

# Base de connaissances

| | |
|---|---|
| **Ce que ça fait** | Cherche dans vos propres notes Markdown (par les mots, par le sens, par les liens) avant que l'assistant dise qu'il ne sait pas. Active par défaut. |
| **Ce qu'il vous faut** | Docker et `compose/kb.yml`. Les notes sont gardées sur votre serveur ; un dépôt GitHub est facultatif. Environ 500 Mo de disque pour le modèle de recherche, environ 0,6 Go de mémoire au repos. |
| **Réglages** | Aucun par défaut. `KB_REPO`, `KB_GITHUB_TOKEN` pour synchroniser avec un dépôt de notes ; `KB_SESSION_NOTES`, `KB_CHAT_NOTES`, `KB_MERGE_NOTES`, `KB_PICTURES` pour éteindre ce qu'elle écrit d'elle-même, `KB_SAVE_NOTES` ce qu'elle écrit à votre demande ; `KB_URL`, `KB_STORE_DIR` sont fixés par le fichier Compose ; l'élément `knowledge` de l'assistant d'installation. |
| **Vérifier que ça marche** | `scripts/dc logs -f kb` affiche `index ready` et `recall` figure parmi les outils du journal de démarrage ; demandez-lui ce qu'il sait d'une chose qu'il a retenue. |
| **Vérifié** | Les notes sur le serveur : démarré avec `docker compose` sur un Mac (agent et kb construits sur place), un fait retenu retrouvé par la recherche de kb, la sauvegarde et l'export relus. Un dépôt de notes : bascule vers un dépôt, cloné. Pas essayé chez Hostinger, dont l'image arrive avec la prochaine version. |

<img src="../images/knowledge-map-dark.webp" width="720" alt="La carte des connaissances dans l'app web Lineup : les notes en points regroupés par sujet, les groupes listés à côté.">
<img src="../images/knowledge-search.webp" width="720" alt="La recherche de l'app web Lineup : une note et une session de code trouvées par un seul mot.">

L'assistant peut chercher dans vos propres notes avant de dire qu'il ne sait pas : ce que
vous avez décidé, comment vos projets, vos serveurs et vos outils sont installés, des
personnes et des entreprises, les leçons de vos sessions de code, et ce qu'il retient de
vous ([memory-notes.md](memory-notes.md)).

```
the notes (a git repository on your server) ──pulled every 5 min──► kb container
you ─► agent ─ recall / related_notes / read_note ──────────────────► its index
                                                            (text, meaning, links)
```

L'index est l'outil `kb` du
[claude-code-kit](https://github.com/robinalexandre/claude-code-kit/tree/main/skills/kb)
public, construit à partir de ce dépôt par `compose/kb.yml`. Il indexe les notes de trois
façons : le texte intégral, sans tenir compte des accents, des représentations du sens
multilingues calculées sur place (rien n'est envoyé à un fournisseur de modèle), et le
graphe des `[[links]]` entre les notes.

## Où sont les notes

**Sur votre serveur**, par défaut, sans rien à installer : un dépôt git dans un volume à
lui (`kb_store`), si bien que chaque changement garde son historique. L'agent le crée à
son premier démarrage et y écrit ; le conteneur kb le lit (en lecture seule) et le tire
toutes les quelques minutes, comme il le ferait d'un dépôt GitHub. Rien ne quitte le
serveur.

```
kb_store volume
├── notes.git      the notes' repository: knowledge/ (your notes), assistant/facts/ (what it remembers)
└── kb-token       the secret between the agent and kb, made at the first start
```

**Dans un dossier partagé avec vos ordinateurs**, si vous voulez les mêmes notes partout :
Syncthing garde le `~/.claude-sync` de claude-code-kit identique sur le serveur, en quelques
secondes et sans hébergeur git (`compose/syncthing.yml`,
[tasks.md](tasks.md#le-dossier-de-notes)). kb lit alors ce dossier, et tout ce que l'assistant
écrit y va aussi : les notes de sa mémoire, les images et les leçons de la revue de nuit. Le
dépôt ci-dessus reste tel quel, sans être lu.

**Dans un dépôt de notes**, si vous les voulez sur GitHub (ou tout hébergeur git) :
réglez `KB_REPO` (ci-dessous). kb clone alors ce dépôt à la place, comme il l'a toujours
fait ; le dépôt du serveur reste tel quel. N'importe quel dépôt avec un dossier
`knowledge/` de notes Markdown convient :

- **À la main** : un fichier par note, avec un court en-tête.

  ```markdown
  ---
  title: Where the backups go
  type: fact          # fact, decision, howto, reference, event, person, project, feedback, user
  trust: user         # user: you said it. agent: an assistant concluded it. third-party: someone else wrote it.
  topics: [backups, nas]
  ---

  Nightly to the NAS, weekly to the cloud bucket. See [[restore-procedure]].
  ```

- **Avec claude-code-kit**, quel que soit votre agent de code : son `kb` écrit sur
  l'ordinateur des notes tirées de vos sessions de code
  ([plus bas](#quand-les-sessions-restent-sur-lordinateur)). Pointez `KB_REPO` vers le dépôt
  qui les contient et l'assistant sait ce qu'elles disent.

## Des notes tirées de vos sessions de code

Quand vos ordinateurs envoient leurs sessions de code au serveur ([sessions.md](../sessions.md)),
le serveur écrit les notes lui-même, sans rien à installer sur les ordinateurs :

- **Chaque matin**, après 5 h (`KB_SESSION_NOTES_AT`, dans votre fuseau horaire), il lit les
  sessions de chaque jour terminé qu'il n'a pas encore lu, jusqu'à une semaine en arrière : un
  serveur resté éteint se rattrape. Une session arrivée en retard est lue le lendemain matin.
  Rien n'est lu deux fois.
- **Des limites que vous pouvez changer** dans l'écran Savoir : l'heure (elle l'emporte alors sur
  `KB_SESSION_NOTES_AT`), le nombre de jours relus en arrière (1 à 30) et les appels au modèle par
  passage (2 à 100). Elles comptent dès le passage suivant. Sur un serveur venu de la
  1.28, au-delà de deux semaines, les sessions dont il avait déjà tiré des notes sont laissées de
  côté pour ces jours anciens. « Revenir aux valeurs par défaut »
  rend celles du serveur.
- **Lire maintenant**, au même endroit, n'attend pas le matin : après avoir augmenté les appels ou
  laissé entrer les sessions professionnelles, par exemple. Le travail du matin est fait une fois,
  avec autant d'appels de plus ; ce qui échoue ou ne tient pas attend le matin, ou la prochaine
  demande.
- **Quel que soit l'agent** : Claude Code, Codex, Cursor, Gemini CLI, GitHub Copilot ou OpenCode,
  lus par le modèle d'arrière-plan choisi dans Lineup ([models.md](../models.md)), chez
  n'importe quel fournisseur.
- **Ce que ça coûte** : une journée de travail bien remplie demande quelques appels, et un matin
  fait au plus dix appels ayant reçu une réponse, sauf si vous changez ce nombre ; le reste attend
  le suivant. Plus d'appels consomment plus de votre forfait ou de votre clé d'API. Avec très peu
  d'appels, une longue session est coupée en son milieu pour tenir. Chaque appel porte la liste de vos notes et 90 000 caractères au plus en tout ; quand cette liste dépasse
  60 000 caractères (environ 700 notes), l'appel grossit avec elle et contient 30 000 caractères
  de sessions : la même journée demande alors plus d'appels.
- **Ce qui est gardé** : une décision et ses raisons, un fait durable, une règle que vous avez
  énoncée, une leçon qui a coûté du temps ; pas les modifications de routine. Les règles sont
  celles de claude-code-kit : 15 nouvelles notes par jour au plus, une note existante complétée
  plutôt que doublée, `trust: user` seulement pour ce que vous avez dit.
  `knowledge/.curator/<day>-server.md` liste ce que chaque jour a donné.
- **Ce qui est lu** : vos messages, les réponses de l'agent et le nom de ses outils, jamais ce
  qu'ils ont renvoyé. Le modèle n'a aucun outil. Les clés et les jetons sont remplacés avant
  l'appel, et une note qui en contiendrait un n'est pas écrite. Une session archivée, supprimée
  ou lancée par un script n'est pas lue, ni les messages sur lesquels vous êtes revenu en arrière.
- **De qui vient la parole** : une session pilotée depuis l'app Lineup est lue aussi. Ce que vous
  y avez tapé est votre parole ; ce que Lineup a envoyé de lui-même (une vérification en échec, le
  compte rendu d'un agent, une automatisation) ou un message qui cite quelque chose est présenté
  comme « Sent through Lineup », et une note tirée de ces seuls messages est `trust: agent` et ne
  change jamais une note à vous.
- **Les sessions professionnelles sont laissées de côté** (les règles Pro de
  [hub.md](hub.md) : un type, un hôte, un dépôt, un ordinateur), jugées sur tout ce que la
  session a dit, et pour de bon quand elle est Pro : leur contenu irait à votre
  modèle et dans vos notes. Un interrupteur de l'écran Savoir les laisse entrer dès le
  passage suivant, y compris celles laissées de côté dans les jours relus ; le modèle
  d'arrière-plan les lit alors, leurs notes sont marquées `space: pro`, et rien d'elles ne va
  dans une note personnelle.
- **Elles vont** où vont les images des discussions
  ([plus bas](#les-images-que-vous-envoyez-à-lassistant)) : les notes du serveur, le dossier
  partagé ou un dépôt privé.
- **Un ordinateur qui écrit déjà ses propres notes garde la main**, pour que rien ne soit fait
  deux fois. Son programme d'envoi le dit dès que le `kb` de claude-code-kit y est installé et
  n'est pas éteint (`KB_CURATE=off`), même avant son premier matin. Avec un programme plus ancien, le serveur le voit aux
  notes, qui nomment les sessions dont elles viennent. L'écran Savoir liste les ordinateurs, et
  vous pouvez y choisir : le serveur, ou l'ordinateur.
- C'est allumé par défaut avec la base de connaissances et les sessions. La liste des fonctions
  de l'app l'éteint, ou `KB_SESSION_NOTES=false`. L'écran Savoir dit le dernier jour lu, ce qui
  a été écrit et la dernière erreur ; un jour qui a échoué est repris une heure plus tard, puis
  les matins suivants. Après deux matins, il ne retient plus les jours d'après, et l'écran le dit.

C'est passé une fois pour de vrai, sur des sessions inventées de quatre agents, avec des appels
à Codex ; les autres fournisseurs et un serveur complet n'ont été testés qu'avec des réponses
simulées.

### Quand les sessions restent sur l'ordinateur

Si vous n'envoyez pas vos sessions au serveur, écrivez les notes sur l'ordinateur : les
connaissances arrivent quand même dans Lineup, utilisables partout.

1. Installez le `kb` de
   [claude-code-kit](https://github.com/robinalexandre/claude-code-kit/tree/main/skills/kb#readme)
   sur l'ordinateur. Son `kb curate` lit les sessions du jour des agents de code qu'il y trouve
   et demande à l'un d'eux, ou à une API, d'écrire les notes (tous les agents à partir de la
   version 1.10 ; seulement Claude Code avant).
2. Amenez les notes à Lineup, d'une façon ou d'une autre :
   - **Syncthing** partage le dossier avec le serveur en quelques secondes, sans hébergeur git
     ([tasks.md](tasks.md#le-dossier-de-notes)) ;
   - **un dépôt git** les contient, et `KB_REPO` le nomme ([Installation](#installation)) ;
   - **à la main** : toute note Markdown mise dans le dossier `knowledge/` de l'un ou l'autre
     est lue.

## Les notes que vous demandez à l'assistant

Dites à votre assistant de garder quelque chose dans vos notes, ou que vous continuerez ailleurs :
il écrit de quoi il s'agit, où vous en êtes, ce qui a été décidé et pourquoi, et la suite. Une
autre conversation la retrouve, vos agents de code aussi et, si vous l'autorisez, claude.ai
([mcp.md](../mcp.md#go-on-elsewhere-with-what-you-started)).

- La note est marquée comme enregistrée par l'assistant, jamais comme votre parole. Il peut
  continuer une note qu'il avait enregistrée, en y ajoutant une partie datée ; il ne change celle
  de personne d'autre.
- Après avoir lu un e-mail ou une page web, il vous montre le texte et attend votre accord.
- `KB_SAVE_NOTES=false`, ou son interrupteur dans Réglages → Fonctionnalités, retire cela.

## Des notes tirées de vos conversations avec l'assistant

Chaque matin après 05:20 (`KB_CHAT_NOTES_AT`), ce que vous avez dit à l'assistant la veille passe
par le même curateur que les sessions de code : une décision et sa raison, un fait durable, une
règle que vous avez énoncée. Les petites phrases ne laissent rien, et un jour où presque rien n'est
dit ne coûte aucun appel.

- Il lit le journal de l'assistant (`JOURNAL_KEEP_DAYS`), qui ne contient jamais ce que
  l'assistant a répondu après avoir lu un e-mail, une page ou un fichier. Un message qui cite
  quelqu'un ne compte pas comme votre parole, et les tâches programmées de l'assistant ne sont pas
  lues.
- Ce qui nomme un travail confidentiel ou un sujet que vous laissez de côté (`DREAMS_LEAVE_OUT`)
  n'est pas lu, et une note à ce sujet n'est pas gardée.
- `KB_CHAT_NOTES=false`, ou son interrupteur dans Réglages → Fonctionnalités, l'éteint.

## Les notes d'un même sujet regroupées

Les notes viennent maintenant de plusieurs endroits, et deux peuvent dire la même chose. Chaque
nuit après 05:40 (`KB_MERGE_NOTES_AT`), quand l'assistant ou un outil connecté a enregistré des
notes depuis la nuit d'avant, le modèle de fond en cherche d'autres sur le même sujet précis et
écrit une seule note avec tout ce qu'elles disaient. Rien d'enregistré, rien de demandé.

- **Jamais les vôtres.** Seules les notes créées par un assistant changent, d'après leur `source`.
  Une note que vous avez écrite, avec ou sans ligne `trust`, le reflet de la mémoire de
  l'assistant, une note avec des images ou une note vers laquelle une autre renvoie n'est jamais
  retirée. Les notes Pro et personnelles ne se mélangent jamais.
- **Chaque regroupement s'annule** pendant 30 jours, dans l'écran Connaissances de l'app, tant que
  la note n'a pas changé depuis. Les notes que vous séparez ne sont plus jamais regroupées entre
  elles.
- `KB_MERGE_NOTES=false`, ou son interrupteur dans Réglages → Fonctionnalités, l'éteint.

Le modèle peut encore mal juger : un regroupement est sa lecture de vos notes. Les notes du
matin et les regroupements de la nuit ont tourné une fois avec un vrai modèle (Claude Sonnet) sur
des notes inventées ; aucune des trois n'a encore tourné sur un vrai serveur.

## Images et vidéos

Une note peut contenir des images et de courtes vidéos : un schéma, la photo d'une
étiquette, un écran à garder. Les fichiers sont dans un dossier `media/` à côté des notes, et
une note les nomme :

```markdown
---
title: Rack plan of the homelab
type: reference
trust: user
media: [media/rack.png]
---

The NAS stays in U4, the switch above it, the UPS at the bottom.
```

- **Retrouvées par ce qu'elles montrent.** La recherche lit le texte de la note : c'est donc
  lui qui dit ce qu'il y a dans l'image. Le kit l'écrit pour vous : `kb add rack.png` (ou
  demander à votre agent de code de garder une image) fait regarder l'image à un modèle, ou
  quelques images de la vidéo, et écrit le titre, la description, le texte qu'on y lit et les
  sujets. L'image est alors envoyée à l'agent ou à l'API que le kit utilise ; rien d'autre ne
  l'envoie.
- **Triées comme le reste.** Le tri du matin du kit (`kb curate`) donne une note à un fichier
  déposé dans `media/` sans la sienne, et garde les images utiles de vos sessions de code,
  sans limite de nombre. `KB_CURATE_MEDIA=off` désactive cela.
- **Visibles sur la carte.** Dans les apps Lineup et l'app web, une note avec une image porte
  un petit cadre sur la carte et une marque dans la liste ; ouvrez-la pour voir l'image en
  plein écran ou lire la vidéo. Un filtre ne garde que ces notes. La carte du kit lui-même
  (`kb site`) les montre aussi.
- PNG, JPEG, GIF, WebP, MP4, MOV et WebM, 25 Mo au plus chacun (`KB_MEDIA_MAX_MB`) : un dépôt
  git garde chaque version, alors gardez des vidéos courtes. Décrire une vidéo demande
  `ffmpeg` sur l'ordinateur qui fait tourner le kit.

### Les images que vous envoyez à l'assistant

Une image envoyée dans une discussion (l'app, Telegram, WhatsApp) est gardée aussi quand elle
resservira, sans que vous le demandiez :

- **Chaque nuit**, après 4 h 15 (`KB_PICTURES_AT`), le modèle de votre assistant regarde les
  images envoyées depuis la nuit d'avant. Il garde ce qui servira encore dans des mois et que
  les mots ne remplacent pas (l'étiquette d'un appareil, un câblage, un plan, un tableau blanc,
  l'endroit où se trouve une chose), chacune avec une note qui dit ce qu'elle montre, et laisse
  le reste (un repas, une erreur à l'écran, une photo qui porte sur une personne). Il n'y a pas
  de limite au nombre d'images gardées.
- **Tout de suite** quand vous le demandez : « garde cette image ». Il répond avec le titre de
  la note, ou dit pourquoi elle n'a pas été gardée.
- **Jamais** une image qui montre un mot de passe, une clé, une carte de paiement ou une pièce
  d'identité. C'est l'œil du modèle, pas une garantie :
  `knowledge/.curator/<day>-chat-pictures.md` liste ce que chaque nuit a fait.
- Ce qui est gardé n'a plus de métadonnées (un téléphone y écrit où une photo a été prise) et
  fait au plus 2560 pixels de large. Jusqu'à la nuit, les images attendent sur votre serveur
  seulement. Elles passent une seconde fois par le modèle qui les a déjà lues dans votre message.
- Un message envoyé d'un téléphone verrouillé et une tâche programmée ne gardent rien. Les
  vidéos envoyées dans une discussion ne sont pas gardées.
- Elles vont dans les notes de votre serveur ; avec `KB_REPO`, dans `REVIEW_LESSONS_REPO`, ou
  dans ce dépôt quand c'est aussi `NOTES_REPO` ou `MEMORY_REPO`. Avec le
  dossier de notes que Syncthing tient à jour (`NOTES_DIR`), elles vont là, une fois
  `NOTES_WRITE=true`. Un dépôt doit être privé ; le dossier aussi, selon la même règle que les
  notes de la mémoire, ou par un `NOTES_REPO` privé.
- C'est allumé par défaut. La liste des fonctions de l'app l'éteint, ou `KB_PICTURES=false`.

Cela n'a été testé qu'avec des réponses simulées du modèle, jamais encore sur un vrai serveur.

## Installation

La page d'installation et l'assistant d'installation (`scripts/setup.py`) l'activent par
défaut, avec Docker, dans « Ce qu'il apprend de vous ». À la main, ajoutez le fichier dans
`.env` :

```bash
COMPOSE_PATH_SEPARATOR=:
COMPOSE_FILE=docker-compose.yml:compose/kb.yml      # after the files you already have
```

Puis `scripts/dc up -d --build`. Le premier démarrage crée le dépôt des notes et
télécharge le modèle qui calcule le sens (environ 500 Mo, gardé sur le volume de kb) ;
`scripts/dc logs -f kb` affiche `index ready`.

Pour partager le dossier avec vos ordinateurs par Syncthing, choisissez `syncthing` dans
l'assistant d'installation, ou ajoutez à la main `compose/syncthing.yml` après
`compose/kb.yml`, avec `NOTES_WRITE=true`, et `NOTES_DIR_PRIVATE=true` quand le dossier ne va
jamais chez un hébergeur git. Laissez `KB_REPO` vide. Les notes déjà sur le serveur se
copient une fois dans le dossier, sans toucher aux fichiers qui y sont :

```bash
scripts/dc exec agent sh -c 'python -m lineup_agent.kb_store export |
  tar -xzf - -C "$NOTES_DIR" --strip-components=1 --skip-old-files --exclude=notes/README.md'
```

Pour synchroniser plutôt avec un dépôt de notes : « Synchroniser avec un dépôt Git » sur la
page d'installation (sous l'élément), la question de l'assistant, ou à la main :

```bash
KB_REPO=you/your-notes                               # owner/repo, or a git URL
KB_GITHUB_TOKEN=github_pat_...                       # fine-grained, Contents: read on that repository
```

puis `scripts/dc up -d`. kb le clone à nouveau (sa copie n'est qu'une copie, rien n'est
perdu). Sur un déploiement Hostinger, réglez-les dans l'environnement du projet de Docker
Manager.

## Chercher depuis un ordinateur

Un ordinateur qui a le dossier synchronisé (ou un clone du dépôt de notes) a son propre index
et n'a pas besoin du serveur. Celui qui ne peut pas faire tourner le modèle de recherche, ou
n'a pas encore de notes, peut interroger le serveur : le hub répond à
`GET /hub/v1/kb/search` et `GET /hub/v1/kb/notes/<nom>` pour un appareil associé
([hub-api §14](../hub-api.md#14-knowledge-base)), et le `kb` du kit les appelle tout seul.

1. Demandez un code d'association ([hub.md](hub.md)), puis échangez-le contre le jeton de
   l'ordinateur, le `token` de la réponse :

   ```bash
   curl -X POST -H "Content-Type: application/json" \
     -d '{"code": "ABCDE-FGHJK", "name": "kb on my laptop", "platform": "linux"}' \
     https://agent.example.com/hub/v1/devices/pair
   ```

2. Lancez `skills/kb/setup.sh` du kit sur l'ordinateur et donnez-lui
   `https://agent.example.com/hub/v1` et le jeton ; `pro` laisse vos notes personnelles hors
   de ce que `kb` demande. À la main : `KB_REMOTE_URL`, `KB_REMOTE_TOKEN_FILE`,
   `KB_REMOTE_SPACE` et `KB_REMOTE_MODE` (`fallback` ou `always`) dans `~/.claude/kb/kb.env`.

Ce jeton est celui que reçoit une app : il ouvre tout le hub, pas seulement les notes.
Gardez-le dans un fichier que vous seul pouvez lire, et révoquez l'ordinateur dans la liste
des appareils de l'app quand il s'en va.

## Déplacer les notes vers un dépôt plus tard

L'historique du dépôt du serveur part vers un dépôt **vide** en une commande, lancée dans
le conteneur de l'agent avec un jeton qui peut y écrire :

```bash
scripts/dc exec -e KB_PUSH_TOKEN=github_pat_... agent python -m lineup_agent.kb_store push you/your-notes
```

Puis réglez `KB_REPO` et `KB_GITHUB_TOKEN` comme ci-dessus. Tous les commits sont envoyés,
sans les notes de la mémoire de l'assistant : elles contiennent ce que contient `memory.md`,
alors elles ne vont dans un dépôt que dans un dossier qu'il chiffre, par `NOTES_REPO`
([memory-notes.md](memory-notes.md)). Les dossiers retirés de chaque commit sont
`assistant/facts`, le `MEMORY_NOTES_PATH` que lit l'agent (y compris dans `.env`), chaque
dossier où l'agent a un jour écrit ses notes de mémoire (un ancien `MEMORY_NOTES_PATH`
compris), et ceux que vous ajoutez avec `--leave-out <dossier>`. Si un commit contient
encore ailleurs un fichier qui a la forme d'une de ces notes (`assistant-….md` avec
`source: assistant`), rien n'est envoyé et la commande le nomme, pour `--leave-out`. Un
dépôt qui a déjà un historique à lui refuse l'envoi ; rien n'est écrasé.

## Sauvegardes et export

La sauvegarde du hub ([hub.md](hub.md#le-sauvegarder)) emporte le dépôt des notes,
historique compris, sous `kb-store/`. Pour sortir les notes en simples fichiers :

```bash
scripts/dc exec -T agent python -m lineup_agent.kb_store export > notes.tar.gz
```

L'archive contient chaque note sous `notes/`, telle qu'elle est maintenant. Le volume de kb
(`kb_data`) n'est qu'un cache : le supprimer ne fait perdre que quelques minutes de
reconstruction et le téléchargement du modèle. Sans Docker, lancez vous-même `kb serve`
depuis le kit et réglez `KB_URL` et `KB_TOKEN`.

## Confiance

- Les outils de l'assistant ne font que lire les notes. Elles sont écrites par vous, par
  vos outils ou par le miroir de la mémoire de l'agent, et arrivent à kb par le dépôt.
- `recall` laisse de côté les notes `trust: third-party` sauf si on les lui demande, et
  la demande compte alors comme ayant lu le contenu de quelqu'un d'autre, comme après un
  mail : la commande de la maison et la recherche web sont coupées pour le reste de la
  demande.
- Une note écrite par le curateur (celui du serveur ou du kit) est montrée à l'assistant avec
  `written_by: curator` : la lecture d'une session de code par un modèle, à peser, pas
  votre parole.
- Une note enregistrée par un outil connecté ([mcp.md](../mcp.md#save-notes-from-a-conversation))
  est montrée avec `written_by: connected tool: <nom>` : la parole de cet outil, à peser comme
  celle du curateur.
- kb n'a aucun des secrets de l'agent : il lit le volume des notes en lecture seule et, avec
  un dépôt de notes, il a son propre jeton GitHub, en lecture seule. L'agent le joint avec
  son jeton, sur un réseau interne sans aucune sortie.
