---
source: docs/knowledge.md
source-sha256: 51f2c648aac9bae5679f5874a6ef1f77cf7fa56c04f6983d5e6aa2ded0377884
---

# Base de connaissances

| | |
|---|---|
| **Ce que ça fait** | Cherche dans vos propres notes Markdown (par les mots, par le sens, par les liens) avant que l'assistant dise qu'il ne sait pas. Active par défaut. |
| **Ce qu'il vous faut** | Docker et `compose/kb.yml`. Les notes sont gardées sur votre serveur ; un dépôt GitHub est facultatif. Environ 500 Mo de disque pour le modèle de recherche, environ 0,6 Go de mémoire au repos. |
| **Réglages** | Aucun par défaut. `KB_REPO`, `KB_GITHUB_TOKEN` pour synchroniser avec un dépôt de notes ; `KB_URL`, `KB_STORE_DIR` sont fixés par le fichier Compose ; l'élément `knowledge` de l'assistant d'installation. |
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

- **Avec claude-code-kit**, si vous utilisez Claude Code : sa synchronisation de
  configuration garde un dépôt privé de vos réglages et de vos notes sur tous vos
  ordinateurs, et son skill `kb` tire chaque matin des notes de vos sessions de code
  (`kb curate`). Pointez `KB_REPO` vers ce dépôt et l'assistant sait ce que votre
  assistant de code a appris.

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
  demander à Claude Code de garder une image) fait regarder l'image à Claude, ou quelques
  images de la vidéo, et écrit le titre, la description, le texte qu'on y lit et les sujets.
  L'image est alors envoyée au compte Claude que le kit utilise ; rien d'autre ne l'envoie.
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

Pour synchroniser plutôt avec un dépôt de notes : « Synchroniser avec un dépôt Git » sur la
page d'installation (sous l'élément), la question de l'assistant, ou à la main :

```bash
KB_REPO=you/your-notes                               # owner/repo, or a git URL
KB_GITHUB_TOKEN=github_pat_...                       # fine-grained, Contents: read on that repository
```

puis `scripts/dc up -d`. kb le clone à nouveau (sa copie n'est qu'une copie, rien n'est
perdu). Sur un déploiement Hostinger, réglez-les dans l'environnement du projet de Docker
Manager.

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
- Une note écrite par le curateur du kit est montrée à l'assistant avec
  `written_by: curator` : la lecture d'une session de code par un modèle, à peser, pas
  votre parole.
- kb n'a aucun des secrets de l'agent : il lit le volume des notes en lecture seule et, avec
  un dépôt de notes, il a son propre jeton GitHub, en lecture seule. L'agent le joint avec
  son jeton, sur un réseau interne sans aucune sortie.
