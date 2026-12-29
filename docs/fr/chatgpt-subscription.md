---
source: docs/chatgpt-subscription.md
source-sha256: 77e9c6ecdbd2e2505ef0b36ad500aea5a52b02e8e5ac6d8f19fc586b4b0388f0
---

# ChatGPT avec votre abonnement ChatGPT

| | |
|---|---|
| **Ce que ça fait** | ChatGPT répond avec votre propre abonnement ChatGPT par Codex, l'agent en ligne de commande d'OpenAI, au lieu de l'API facturée à l'usage. |
| **Ce qu'il vous faut** | `LLM_PROVIDER=openai`, un abonnement ChatGPT qui comprend Codex, la connexion par code d'appareil autorisée dans les réglages de sécurité de ChatGPT. L'agent télécharge Codex lui-même à son premier démarrage (environ 300 Mo de disque). Une clé d'API en plus est facultative. |
| **Réglages** | `ENGINE=chatgpt-subscription`, `SUBSCRIPTION_MODEL`, `SUBSCRIPTION_DISPLAYS` ; le choix de modèle « chatgpt-subscription » de l'assistant d'installation, « Abonnement ChatGPT (Codex) » sur la page d'installation. |
| **Vérifier que ça marche** | Le journal de démarrage dit qui répond à quoi, par exemple `engine: ChatGPT subscription (the plan's default) for every display, no API key for the rest` ; votre premier message reçoit en réponse une adresse et un code de connexion. |
| **Vérifié** | L'installation du premier démarrage a été faite pour de vrai (Codex téléchargé depuis sa version GitHub, vérifié par rapport à son épinglage, `codex --version` depuis le volume de données, dans l'image sous Linux arm64 et sur macOS arm64), et un vrai Codex a été piloté par l'agent face à un remplaçant de l'API d'OpenAI : il n'a reçu que les outils de l'agent, en a lancé un par l'agent, et un appel au terminal venu du modèle a été refusé. La vraie connexion ChatGPT a été lancée depuis l'image, jusqu'au code que donne OpenAI. La terminer et répondre avec un vrai abonnement : pas encore essayé, seulement la suite de tests, avec un remplaçant de Codex. La recherche web hébergée de Codex et l'image jointe : seulement la suite de tests. Les images faites avec l'abonnement : lu dans le code source de Codex 0.174.0 et dans la documentation d'OpenAI, puis seulement la suite de tests, avec un remplaçant de Codex ; jamais essayé avec un vrai abonnement. |

Avec `ENGINE=chatgpt-subscription`, les réponses sont écrites par
[Codex](https://developers.openai.com/codex), qui tourne dans l'agent, connecté à votre
propre abonnement ChatGPT : elles puisent dans l'abonnement que vous payez déjà au lieu de
crédit d'API. Ça marche comme [Claude avec votre abonnement Claude](subscription.md) : les
mêmes réglages pour l'endroit où il répond, le même relais par l'API, les mêmes règles pour
les outils de l'agent.

C'est éteint par défaut et n'existe qu'avec `LLM_PROVIDER=openai`. Codex peut aussi être le
codeur des [tâches de code](../jobs.md#codex-in-the-coder), avec le même abonnement, où il lance
librement des commandes dans son propre conteneur : un réglage à part (`JOBS_ENGINE=codex`)
et une connexion à part.

## Ce que vous gagnez et ce que vous perdez

| | Clé d'API | Abonnement ChatGPT |
|---|---|---|
| Coût | à la requête | compris dans votre abonnement, dans ses limites d'utilisation |
| Délai avant le début d'une réponse | une seconde ou deux | quelques secondes de plus : un processus Codex démarre à chaque échange |
| Bon pour | tout, la voix comprise | une discussion, un point du matin ; lent pour un assistant vocal |
| Un fichier que vous envoyez (PDF, photo) | lu | lu : une photo part avec le message de Codex, un PDF sous forme de texte, ses pages scannées en images |
| Recherche sur le web | comme réglé | la recherche hébergée de Codex, dans un échange qui ne voit que la recherche ; les résultats de DuckDuckGo quand l'abonnement ne peut pas la prendre |
| Une image que le serveur montre au modèle (une photo de caméra) | lue | jointe au message de Codex |
| Scans lus par le modèle | comme réglé | par l'abonnement, leurs pages en images |
| Bac à sable de code (`CODE_EXECUTION_ENABLED`) | non (API d'Anthropic seulement) | non |
| Limites | votre crédit d'API | les limites de votre abonnement, partagées avec votre propre usage de Codex |

**Conditions.** C'est votre propre abonnement, utilisé par votre propre agent, pour
vous-même. OpenAI décide de ce à quoi un abonnement peut servir et peut le changer ; c'est
à vous de l'utiliser comme ses conditions le permettent : lisez les
[conditions d'utilisation d'OpenAI](https://openai.com/policies/terms-of-use/), les
[conditions de service](https://openai.com/policies/service-terms/) et
[ce que comprend votre abonnement](https://help.openai.com/en/articles/20001275-chatgpt-work-and-codex).
Utilisez une clé d'API pour tout ce que vous partagez avec d'autres personnes.

## L'installer

1. Dans votre compte ChatGPT, autorisez la **connexion par code d'appareil** (réglages de
   sécurité ; dans un espace de travail, un administrateur l'autorise).
2. Dans `.env`, ou avec le choix « chatgpt-subscription » de l'assistant d'installation, ou
   « Abonnement ChatGPT (Codex) » sur la page d'installation :

   ```bash
   LLM_PROVIDER=openai
   ENGINE=chatgpt-subscription
   # Optional: an OpenAI API key, and the API model that takes over.
   LLM_API_KEY=
   LLM_MODEL=
   # Optional: the plan's model; empty, Codex picks the plan's own.
   SUBSCRIPTION_MODEL=
   ```

3. Démarrez l'agent. À son premier démarrage, il télécharge Codex (voir plus bas).
4. Écrivez à l'assistant. La première réponse est une adresse et un code : ouvrez l'adresse
   sur n'importe quel appareil, connectez-vous à ChatGPT et saisissez le code (valable
   15 minutes). Puis redemandez.

Rien de secret ne passe par la page d'installation, l'assistant d'installation ou `.env` :
Codex écrit lui-même la connexion, dans `DATA_DIR/codex/auth.json` sur le serveur (mode
600), et la renouvelle au fil de l'usage. Avec une clé d'API, la phrase de connexion vient
quand même d'abord, une fois : c'est l'abonnement que vous avez choisi. Si Codex est un jour
déconnecté (un renouvellement qui ne marche plus), le message suivant reçoit un nouveau code.

Les modèles qu'un abonnement peut utiliser, c'est la liste d'OpenAI, et elle change : voir
[les modèles de Codex](https://developers.openai.com/codex/models). Laissez
`SUBSCRIPTION_MODEL` vide pour laisser Codex choisir.

## Réglages

| Réglage | Par défaut | Ce qu'il fait |
|---|---|---|
| `ENGINE` | `api` | `chatgpt-subscription` : Codex répond avec votre abonnement ChatGPT. |
| `SUBSCRIPTION_MODEL` | `LLM_MODEL` | Le modèle avec lequel l'abonnement répond ; sans l'un ni l'autre, le choix de Codex. |
| `SUBSCRIPTION_DISPLAYS` | `chat` | Où l'abonnement répond, parmi `voice`, `notification` et `chat` ; l'API répond aux autres. Ignoré sans clé d'API. |
| `LLM_API_KEY`, `LLM_MODEL` | non défini | Facultatif : l'API d'OpenAI, pour ce que l'abonnement ne peut pas prendre. `LLM_MODEL` est alors obligatoire. |

## Avec ou sans clé d'API

Comme pour [l'abonnement Claude](subscription.md#avec-ou-sans-clé-dapi) : avec
`LLM_API_KEY`, l'abonnement répond là où le dit `SUBSCRIPTION_DISPLAYS` et l'API prend le
relais pour une limite d'utilisation (l'abonnement est laissé de côté
une demi-heure) ou une erreur (cinq minutes) ; un échange n'est jamais fait deux fois. Les
photos et les PDF passent par l'abonnement dans tous les cas. Sans clé, l'abonnement répond pour tous les affichages et dit en une phrase ce qu'il ne peut pas
faire.

## Codex, téléchargé au premier démarrage

Codex n'est pas dans l'image. L'agent le récupère comme Claude Code
([subscription.md](subscription.md#claude-code-téléchargé-au-premier-démarrage)) : une version
exacte, épinglée dans `src/lineup_agent/engine_cli.py` avec l'empreinte SHA-256 de l'archive
de chaque plateforme (l'empreinte que GitHub donne du fichier) et du programme qu'elle
contient ; téléchargé depuis la version `openai/codex` sur GitHub, en HTTPS seulement (et le
stockage de GitHub vers lequel il redirige), vérifié avant de tourner et à chaque
démarrage, refusé s'il ne correspond pas, gardé dans `DATA_DIR/engines/codex/<version>/`.
Seul le programme est sorti de l'archive. Une fois installé, plus rien n'est téléchargé ;
une version de l'agent qui change l'épinglage le met à jour. La vérification de mise à jour
de Codex est coupée.

## Ce que Codex a le droit de faire ici

Rien qui tourne sur votre serveur. Il sert de modèle, avec ce que Claude Code reçoit sur un
abonnement Claude et rien de plus (toute la comparaison, le codeur compris :
[jobs.md](../jobs.md#what-claude-and-codex-can-do-as-the-assistant-and-as-the-coder)) :

- Chacun de ses propres outils est coupé par la configuration avec laquelle il démarre :
  terminal et exécution de commandes, modification de fichiers et correctifs, images,
  recherche sur le web, sous-agents, objectifs, extensions, applications, navigateur et
  contrôle de l'ordinateur, compétences et leurs instructions, fichiers de projet
  (`AGENTS.md`) et serveurs MCP. Son bac à sable est en lecture seule et il démarre dans un
  dossier vide créé pour l'échange et supprimé ensuite.
- Deux tâches du serveur lui-même reçoivent l'équivalent de celles de Claude Code : le
  `web_search` de l'agent lance Codex avec sa recherche web hébergée allumée (OpenAI la fait
  tourner ; l'échange ne voit que la recherche, déjà vérifiée par les règles de l'agent, et
  sa réponse compte comme du contenu web lu, comme avec Claude) ; et une image que le serveur
  demande au modèle de décrire (une photo de caméra) est jointe au message de Codex. Dans
  cet échange de recherche, Codex peut chercher, et ouvrir une page (ou y chercher) seulement
  à une adresse que contient la question, 20 au plus, comme le WebFetch de Claude Code est
  tenu : Codex signale une page au moment où il l'ouvre chez OpenAI, donc une autre adresse
  arrête l'échange là et la recherche passe au relais, et une action d'un autre genre coupe
  aussi l'abonnement. Sa recherche n'est jamais donnée à côté des outils de l'agent, et une
  recherche web dans tout autre échange arrête toujours l'échange et coupe l'abonnement.
- Son mode code est coupé aussi. Dans la liste de modèles de Codex, tous passent désormais par
  du code pour atteindre leurs outils, exécuté par un programme livré à côté de Codex et
  qu'aucun de ses rapports ne montre : l'agent donne à Codex la même liste, renouvelée une
  fois par jour (`DATA_DIR/codex/models-direct.json`), où chaque outil est proposé
  directement, et seulement ceux de l'agent ; et il refuse de démarrer Codex là où ce
  programme (`codex-code-mode-host`) se trouve.
- Un PDF, envoyé dans la discussion, rendu par un outil ou trouvé sur un espace de stockage,
  est lu par l'agent, pas par Codex : son texte va dans le message, ses pages sans texte en
  images (`pdf_reading.py`, dans un processus à part, borné en taille, pages, mémoire et
  temps).
- Les outils de l'agent lui parviennent comme les outils côté client de son serveur
  d'application : chaque appel revient à l'agent et passe par son registre d'outils, donc
  chaque règle s'applique comme avec l'API.
- En cas de doute, il refuse. Sa règle d'approbation est celle qui envoie chaque commande à
  l'agent (avec Codex 0.174.0, même `ls`, `pwd` ou `cat` demandaient), jamais à son propre
  relecteur automatique, et l'agent refuse chacune : rien ne tourne. Aucun serveur MCP n'est
  configuré. Un échange ne peut contenir que le message de l'utilisateur, les mots et la
  réflexion de Codex, les outils de l'agent et un historique résumé (et ses recherches, dans
  un échange de recherche web) ; tout autre élément (une
  commande, un changement de fichier, un appel web ou MCP, un sous-agent, un genre qu'un
  Codex plus récent ajouterait) arrête l'échange dès qu'il commence. Dans les deux cas,
  l'abonnement est coupé jusqu'au redémarrage de l'agent : cela voudrait dire qu'on a proposé
  à Codex quelque chose qu'il ne doit pas avoir. Vérifié avec le vrai Codex : son terminal
  rallumé exprès, une commande demandée par le modèle a été arrêtée avant de tourner.
- Il tourne avec un environnement qui ne contient rien de l'agent : aucune clé d'API, aucun
  jeton, aucun réglage. Seule une connexion ChatGPT est acceptée (`forced_login_method`) : si
  Codex signale une connexion par clé d'API, l'abonnement est coupé jusqu'au redémarrage de
  l'agent.
- Chaque échange est un serveur d'application Codex neuf, avec un fil éphémère qui reçoit la
  conversation sous forme de texte ; rien n'est gardé d'un échange à l'autre.

## Les images avec l'abonnement

`GENERATION_CHATGPT_ENABLED=true` fait fabriquer à l'abonnement les images de
`generate_image` ([documents.md](documents.md#images-et-clips-générés)), sans clé d'API et
quels que soient `ENGINE` et le modèle qui répond dans le chat : Claude peut répondre et
ChatGPT dessiner. Les clips ne se font pas ainsi.

- C'est un passage à part, comme celui de la recherche web : Codex démarre avec sa
  génération d'images activée et tout le reste coupé comme ci-dessus, sans les outils de
  l'assistant, et ne reçoit que la description de l'image (vérifiée comme une requête de
  recherche) et les images de référence que vous avez désignées, jointes à son message. Les
  tours de chat et les passages de recherche gardent la génération d'images coupée.
- Le passage peut contenir les mots de Codex et sa génération d'images, deux essais au
  plus. Tout le reste (une commande, un fichier, un appel web ou MCP) l'arrête et coupe
  l'abonnement jusqu'au redémarrage de l'assistant, tout comme une image faite à partir d'un
  fichier que Codex aurait choisi lui-même. Le passage s'arrête dès que l'image est là ; la
  copie que Codex garde dans `DATA_DIR/codex` est effacée.
- Il utilise la connexion ChatGPT du serveur (`DATA_DIR/codex`), celle dont le chat se sert
  avec `ENGINE=chatgpt-subscription`. La fiche de la fonction dans les apps (Réglages ›
  Fonctionnalités) porte l'interrupteur, dit si le serveur est connecté et lance la
  connexion avec un code ; sans connexion, la première image demandée vous donne aussi
  l'adresse et le code, comme ci-dessus. La connexion Codex du codeur en est une autre, dans
  le conteneur du codeur : elle n'est jamais lue ni copiée.
- Pas de connexion, un abonnement Free, la limite de l'abonnement atteinte : l'assistant le
  dit et ne fabrique pas d'image. Il ne passe jamais de lui-même à une clé facturée : dans
  la même demande le code la refuse, et une clé ne sert que si vous le demandez dans un
  message à vous.
- Ce qu'OpenAI documente : la génération d'images est intégrée à Codex avec une connexion
  ChatGPT, pour les abonnements Plus, Pro, Business, Edu et Enterprise (pas Free), et compte
  dans les mêmes limites d'usage que le reste de Codex, trois à cinq fois un tour sans image
  en moyenne. Dans Codex 0.174.0, l'outil n'est proposé qu'avec la connexion ChatGPT, jamais
  avec une clé d'API, et l'image revient dans l'élément `imageGeneration` de l'app-server.

## Quand il ne répond pas

- `Codex est encore en cours d'installation` : le téléchargement du premier démarrage est en
  cours.
- `Codex could not be installed: ...` dans le journal : la raison suit ; vérifiez que le
  serveur joint `https://github.com`.
- `Je n'ai pas pu lancer la connexion à ChatGPT` : la connexion par code d'appareil n'est pas
  autorisée sur votre compte (étape 1), ou Codex n'a pas pu joindre OpenAI.
- `Engine unavailable, the API takes this turn: ...` dans le journal : la raison suit (une
  limite d'utilisation, une erreur). Une connexion qui ne marche plus reçoit un nouveau code
  dans la réponse.
- `Codex is signed in with apiKey, not a ChatGPT plan` : quelque chose a mis une connexion
  par clé d'API dans `DATA_DIR/codex` ; supprimez-y `auth.json` et redémarrez.
