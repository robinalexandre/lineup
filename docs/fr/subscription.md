---
source: docs/subscription.md
source-sha256: 29340b306dfe843a94d182255f8dcd6cc262cfb4ceda5659c49f150339b2354c
---

# Claude avec votre abonnement Claude

| | |
|---|---|
| **Ce que ça fait** | Claude répond avec votre propre abonnement Claude (Pro, Max...) par Claude Code, au lieu de l'API facturée à l'usage. |
| **Ce qu'il vous faut** | `LLM_PROVIDER=anthropic`, un jeton donné par `claude setup-token`, l'extra `subscription` (le SDK Agent, moins de 1 Mo ; l'agent télécharge Claude Code lui-même à son premier démarrage, environ 400 Mo de disque). Une clé d'API en plus est facultative. |
| **Réglages** | `ENGINE=subscription`, `CLAUDE_CODE_OAUTH_TOKEN`, `SUBSCRIPTION_MODEL`, `SUBSCRIPTION_DISPLAYS` ; le choix de modèle « claude-subscription » de l'assistant d'installation. |
| **Vérifier que ça marche** | Le journal de démarrage dit qui répond à quoi, par exemple `engine: Claude subscription (...) for chat, the API (...) for the rest`. |
| **Vérifié** | L'installation du premier démarrage a été faite pour de vrai : Claude Code téléchargé depuis Anthropic, vérifié par rapport à son épinglage et lancé (`claude --version`) depuis le volume de données, dans l'image sous Linux arm64 et sur macOS arm64, puis redémarré sans réseau. Répondre avec un vrai abonnement : essayé avec un abonnement Claude Max, dans Docker sur macOS arm64 avec `DATA_DIR=data` comme dans `.env.example` ; le reste du moteur est couvert par la suite de tests, où le SDK est remplacé par un remplaçant scénarisé. |

Claude peut répondre de deux façons. Avec une clé d'API (`LLM_PROVIDER=anthropic` et
`LLM_API_KEY`), chaque réponse est une requête à l'API d'Anthropic, facturée à l'usage.
Avec `ENGINE=subscription`, les réponses sont écrites par
[Claude Code](https://claude.com/claude-code), qui tourne dans l'agent, connecté à votre
propre abonnement Claude (Pro, Max...) : elles puisent dans l'abonnement que vous payez
déjà au lieu de crédit d'API.

C'est éteint par défaut et n'existe qu'avec `LLM_PROVIDER=anthropic`. L'assistant
d'installation le propose sous le nom « claude-subscription » dans sa question sur le
modèle.

## Ce que vous gagnez et ce que vous perdez

| | Clé d'API | Abonnement |
|---|---|---|
| Coût | à la requête | compris dans votre abonnement, dans ses limites d'utilisation |
| Délai avant le début d'une réponse | une seconde ou deux | quelques secondes de plus : un processus Claude Code démarre à chaque échange |
| Bon pour | tout, la voix comprise | une discussion, un point du matin ; lent pour un assistant vocal |
| Un fichier que vous envoyez (PDF, photo) | lu | lu par l'API s'il y a une clé, sinon par Claude Code |
| Limites | votre crédit d'API | les limites de votre abonnement, partagées avec vos propres sessions Claude Code, par périodes de quelques heures |
| Bac à sable de code (`CODE_EXECUTION_ENABLED`) | oui | API seulement |

**Commencez par une clé d'API ; ne comptez pas sur un abonnement Claude seul.** Anthropic
demande aux produits bâtis sur le SDK Agent, comme ce moteur, d'utiliser des clés d'API, et
ne laisse pas d'autres développeurs proposer la connexion à un abonnement Claude ni y faire
passer les requêtes de leurs utilisateurs
([ses règles](https://code.claude.com/docs/en/legal-and-compliance), lues le 2026-12-23). Elles ne
disent pas si un agent que vous hébergez vous-même, pour vous seul, est permis. Anthropic peut
le refuser ou le changer à tout moment, et c'est à vous d'utiliser votre abonnement comme ses
conditions le permettent : lisez les
[conditions d'utilisation d'Anthropic](https://www.anthropic.com/legal/consumer-terms) et
celles de votre abonnement, et utilisez une clé d'API pour tout ce que vous partagez avec
d'autres personnes. Avec un abonnement ChatGPT à la place :
[chatgpt-subscription.md](chatgpt-subscription.md).

## L'installer

1. Sur un ordinateur avec un navigateur, installez Claude Code et lancez :

   ```bash
   claude setup-token
   ```

   La commande ouvre le navigateur pour vous connecter à votre compte Claude et affiche un
   jeton de longue durée (valable un an). Ce jeton est un accès à votre abonnement :
   gardez-le comme un mot de passe. Votre assistant vous prévient avant sa fin et le
   renouvelle depuis votre téléphone ([models.md](../models.md#when-a-sign-in-ends)).

2. Dans `.env` :

   ```bash
   LLM_PROVIDER=anthropic
   ENGINE=subscription
   CLAUDE_CODE_OAUTH_TOKEN=<the token>
   # Optional, see "With or without an API key" below.
   LLM_API_KEY=
   ```

3. Installez le SDK de Claude Code avec l'agent. C'est une partie en option (l'extra
   `subscription`), déjà présente dans l'image toute faite :

   - Avec Docker : `EXTRAS=documents,subscription` dans `.env` (ajoutez-le à ce que
     `EXTRAS` liste déjà), puis `scripts/dc up -d --build`.
   - Sans Docker : `pip install --no-binary=claude-agent-sdk ".[subscription]"` (les
     paquets précompilés du SDK apportent leur propre Claude Code, environ 190 Mo, dont
     l'agent ne se sert pas).

   Sans lui, la fonction est simplement absente : avec une clé d'API, l'agent démarre,
   répond par l'API et écrit dans le journal ce qu'il faut installer ; sans clé, il refuse
   de démarrer et dit la même chose.

Le journal de démarrage dit qui répond à quoi, par exemple
`engine: Claude subscription (claude-sonnet-5-6) for chat, the API (claude-sonnet-5-6) for the rest`.

## Claude Code, téléchargé au premier démarrage

Claude Code lui-même n'est pas dans l'image : l'agent le récupère la première fois qu'il
démarre avec `ENGINE=subscription`, dans `DATA_DIR/engines/claude-code/<version>/` sur son
volume de données (environ 400 Mo de disque), et le lance depuis cet endroit. Pendant le
téléchargement, l'abonnement ne peut pas répondre : avec une clé d'API, l'API répond ; sans
clé, l'agent dit que Claude Code est encore en cours d'installation. La page
d'installation le dit aussi, sous le code d'association.

- **Épinglé.** Une version exacte de Claude Code, celle avec laquelle le SDK Agent épinglé
  par l'agent a été publié, et l'empreinte SHA-256 de la version de chaque plateforme sont
  écrites dans le code de l'agent (`src/lineup_agent/engine_cli.py`), recopiées du
  manifeste de cette version.
- **Depuis Anthropic seulement.** Le téléchargement est le fichier de la version sur
  `downloads.claude.ai`, en HTTPS ; une redirection vers un autre hôte, ou vers du HTTP
  simple, est refusée. Aucun gestionnaire de paquets ni script d'installation ne tourne :
  le fichier téléchargé est le programme.
- **Vérifié avant de tourner.** Un téléchargement dont la taille ou l'empreinte ne
  correspond pas à l'épinglage est supprimé et refusé, avec `Claude Code could not be
  installed: ... doesn't match its pinned checksum` dans le journal ; l'agent n'essaie pas
  une autre source. Le programme installé est vérifié de nouveau à chaque démarrage, et
  récupéré de nouveau s'il a changé sur le disque.
- **Hors ligne ensuite.** Une fois installé, plus rien n'est téléchargé : l'agent démarre
  sans réseau. Un téléchargement qui a échoué (pas de réseau, l'hôte en panne) est
  retenté quand l'abonnement est de nouveau sollicité, au plus toutes les dix minutes.
- **Mis à jour avec l'agent.** Une version de l'agent qui change l'épinglage installe le
  nouveau Claude Code à son démarrage suivant et supprime l'ancien. Rien d'autre ne le met
  à jour : l'agent lance Claude Code avec sa mise à jour automatique coupée.

`/health` dit où il en est (`"engine": "installing"`, `"ready"` ou `"failed"`), jamais
pourquoi il a échoué : le journal le dit.

## Réglages

| Réglage | Par défaut | Ce qu'il fait |
|---|---|---|
| `ENGINE` | `api` | `subscription` : Claude Code répond avec votre abonnement. |
| `CLAUDE_CODE_OAUTH_TOKEN` | non défini | Le jeton de `claude setup-token`. Obligatoire avec `ENGINE=subscription`. |
| `SUBSCRIPTION_MODEL` | `LLM_MODEL` | Le modèle avec lequel l'abonnement répond, quand il diffère de celui de l'API. Votre abonnement décide des modèles qu'il peut utiliser. |
| `SUBSCRIPTION_DISPLAYS` | `chat` | Où l'abonnement répond, parmi `voice`, `notification` (le point du matin) et `chat` ; l'API répond aux autres. Ignoré sans clé d'API. |

Un client choisit l'affichage dans sa requête (`"display": "chat"`) ; le Raccourci Siri et
Home Assistant Assist sont en `voice`, la route du point du matin en `notification`. Avec
le réglage par défaut, les demandes parlées restent sur l'API, où l'attente est courte ;
`SUBSCRIPTION_DISPLAYS=voice,notification,chat` fait tout passer par l'abonnement si
quelques secondes de silence avant chaque réponse ne vous gênent pas.

## Avec ou sans clé d'API

**Avec `LLM_API_KEY` en plus** (recommandé) : l'abonnement répond là où le dit
`SUBSCRIPTION_DISPLAYS`, et l'API prend le relais chaque fois qu'il ne peut pas :

- un message accompagné d'un fichier à lire ;
- une limite d'utilisation de votre abonnement : l'abonnement est alors laissé de côté
  pendant une demi-heure ;
- toute erreur (Claude Code absent ou en échec) : laissé de côté pendant cinq minutes.

Un échange n'est jamais fait deux fois : si l'abonnement échoue alors qu'un des outils de
l'agent a déjà tourné, la réponse le dit plutôt que de recommencer sur l'API, et la conversation
garde ce qui a été fait : redemander ne le refait pas.

**Sans clé d'API** : l'abonnement répond pour tous les affichages, et rien ne peut prendre
le relais. Une photo ou un PDF que vous envoyez est lu par l'outil Read de Claude Code, sur
ce fichier seulement. Pendant une limite d'utilisation ou une erreur, l'agent répond par une
phrase qui le dit, et rien n'est perdu : un fichier est gardé sous son nom, la conversation
continue. La recherche sur le web et les PDF scannés
d'un espace de stockage marchent avec l'abonnement seul, et échouent avec un message clair
tant qu'il n'est pas disponible. Le bac à sable de code n'est pas proposé.

La recherche sur le web (`WEB_SEARCH_BACKEND=native`, le réglage par défaut avec Claude)
et la lecture des PDF scannés d'un espace de stockage (`DRIVE_OCR=model`) passent aussi
d'abord par l'abonnement une fois `ENGINE=subscription` réglé, sur les petits modèles
qu'elles utilisent déjà, et par l'API quand il ne peut pas les prendre.

## Ce que Claude Code a le droit de faire ici

Rien de lui-même. Il sert de modèle, et rien de plus :

- Ses propres outils (terminal, modification de fichiers, ses agents) sont tous coupés.
  Son prompt système est celui de l'agent. Aucun fichier de réglages, fichier de mémoire
  ou instruction de projet n'est lu.
- Les outils de l'agent lui parviennent par un canal privé dont les gestionnaires sont le
  propre registre d'outils de l'agent, donc chaque règle s'applique exactement comme avec
  l'API : une demande qui a lu un contenu extérieur (un mail, une page web…) devient non
  sûre, les écritures qui suivent
  attendent votre accord, les actions sensibles demandent un oui plus tard, et ce qui sort
  est vérifié par rapport à ce que contient la demande.
- Chaque échange est une exécution neuve qui reçoit la conversation sous forme de texte.
  Claude Code ne garde aucune mémoire d'un échange à l'autre : ce que l'agent abandonne
  après une réponse (mails, pages) reste abandonné.
- Trois des outils de Claude Code sont autorisés dans les exécutions que le serveur lance
  pour son propre compte, chacun tenu par une vérification dans le code. Une exécution de
  recherche sur le web reçoit `WebSearch` et ne voit que la requête. La lecture d'un scan
  reçoit `Read`, limité à ce seul fichier, dans un dossier créé pour l'exécution et
  supprimé ensuite. `WebFetch`, quand une exécution le reçoit, n'ouvre que des adresses
  déjà présentes dans cette exécution (son prompt, ses résultats de recherche), en nombre
  limité. Aucune de ces exécutions n'a les outils de l'agent ni la conversation.
- Il ne peut jamais facturer une clé d'API par accident : l'exécution est lancée sans
  clé, et une exécution qui signale une autre source d'identifiants que la connexion est
  refusée et coupe l'abonnement jusqu'au redémarrage de l'agent.

Les propres fichiers de Claude Code (sa configuration et les transcriptions de ses
exécutions) sont gardés dans `DATA_DIR/claude`, sur le volume de données de l'agent, jamais
dans votre propre dossier Claude Code. Ces transcriptions contiennent ce que les échanges
ont lu : protégez et sauvegardez ce dossier comme le reste de `DATA_DIR`.

## Quand il ne répond pas

- `ENGINE=subscription needs the Claude Agent SDK` : voir l'étape 3 plus haut.
- `Claude Code est encore en cours d'installation` : le téléchargement du premier
  démarrage est en cours (voir
  [Claude Code, téléchargé au premier démarrage](#claude-code-téléchargé-au-premier-démarrage)).
- `Claude Code could not be installed: ...` dans le journal : la raison suit. Un
  téléchargement qui a échoué est retenté tout seul ; une empreinte qui ne correspond pas
  est refusée jusqu'au redémarrage de l'agent. Vérifiez que le serveur joint
  `https://downloads.claude.ai` et que le volume de données a environ 400 Mo de libre.
- `Engine unavailable, the API takes this turn: ...` dans le journal : la raison suit (une
  limite d'utilisation, une connexion expirée : relancez `claude setup-token`).
- `Claude Code would bill an API key` : quelque chose dans l'environnement de l'agent
  donne d'autres identifiants à Claude Code ; retirez-le et redémarrez.
