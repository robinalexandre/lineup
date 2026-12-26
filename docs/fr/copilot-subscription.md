---
source: docs/copilot-subscription.md
source-sha256: ac39da424e8631039e0daa7f99d2ad38362939a88867ce4f69c2b28f7f4f401d
---

# GitHub Copilot avec votre abonnement Copilot

| | |
|---|---|
| **Ce que ça fait** | Les modèles de votre propre abonnement GitHub Copilot répondent, par le Copilot CLI de GitHub : la discussion, les appels que le serveur fait de lui-même et les tâches programmées, sans aucune autre clé. |
| **Ce qu'il vous faut** | Un abonnement GitHub Copilot et l'extra `subscription` (dans l'image publiée). L'agent télécharge lui-même le Copilot CLI à son premier démarrage : environ 600 Mo de disque une fois déballé. |
| **Réglages** | `LLM_PROVIDER=github-copilot`, `ENGINE=copilot-subscription`, `SUBSCRIPTION_MODEL` ; le choix de modèle « github-copilot » de l'assistant d'installation, « Abonnement GitHub Copilot » sur la page d'installation, ou « GitHub Copilot » dans Ajouter un modèle dans l'app. |
| **Vérifier que ça marche** | Le journal de démarrage dit `engine: GitHub Copilot subscription (the plan's default) for every display, no API key for the rest` ; votre premier message reçoit en réponse une adresse et un code de connexion. |
| **Vérifié** | Le vrai Copilot CLI 1.0.129 piloté par le moteur de l'agent lui-même sur macOS arm64 et dans un conteneur Debian sous Linux arm64, sans compte, face à un modèle de remplacement sur la même machine : chaque requête proposait les outils de l'agent et aucun autre, les consignes étaient celles de l'agent seul, une image est arrivée, `bash`, `create` et `web_fetch` demandés par le modèle n'ont pas tourné, chaque `bash` demandé a mis fin à l'échange aussitôt, et le troisième a mis l'abonnement en pause. Le programme de chaque plateforme a été téléchargé et vérifié avec les empreintes publiées par GitHub. La connexion à GitHub et une réponse d'un vrai abonnement : pas encore essayées, seulement la suite de tests, avec un remplaçant du CLI. |

Avec `ENGINE=copilot-subscription`, les réponses sont écrites par un modèle de votre abonnement
GitHub Copilot. Le
[Copilot CLI](https://docs.github.com/en/copilot/concepts/copilot-surfaces/copilot-cli) tourne
dans l'agent, connecté à votre compte GitHub et piloté par le
[SDK Copilot](https://docs.github.com/en/copilot/how-tos/copilot-sdk/setup) de GitHub lui-même.
Ça marche comme [ChatGPT avec un abonnement ChatGPT](chatgpt-subscription.md) : la même connexion
depuis la discussion, les mêmes règles pour les outils de l'agent.

C'est éteint par défaut. GitHub Copilot n'a pas d'API à appeler avec une clé :
`LLM_PROVIDER=github-copilot` ne va donc qu'avec `ENGINE=copilot-subscription`, et rien ne prend
le relais quand l'abonnement ne peut pas répondre.

## Ce qu'il faut savoir avant de le choisir

- **Vos échanges peuvent entraîner les modèles de GitHub.** Avec un abonnement individuel, les
  [conditions](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service) de
  GitHub lui permettent d'utiliser ce que vous envoyez et ce qui revient pour entraîner ses
  modèles, **sauf si vous le refusez** dans votre compte :
  [github.com/settings/copilot](https://github.com/settings/copilot). Votre assistant lit vos
  mails, votre agenda et vos fichiers : refusez avant de vous connecter. Un abonnement fourni par
  une organisation suit l'accord de cette organisation.
- **Tout compte dans le quota de l'abonnement.** Chaque échange de la discussion, et chaque appel
  que le serveur fait de lui-même : la réponse d'une recherche, un scan à lire, le rêve de la
  nuit, une tâche programmée. Ce que coûte une requête dépend de votre abonnement et du modèle.
  Pour dépenser moins, prenez un modèle plus petit, ou donnez-en un autre au travail de fond
  ([models.md](../models.md#who-does-what)).
- **C'est votre propre abonnement**, utilisé par votre propre agent, pour vous-même :
  utilisez-le comme les conditions de GitHub et votre organisation le permettent, et une clé
  d'API pour tout ce que vous partagez avec d'autres personnes.

| | Clé d'API | Abonnement GitHub Copilot |
|---|---|---|
| Coût | à la requête | le quota de votre abonnement |
| Délai avant le début d'une réponse | une seconde ou deux | quelques secondes de plus : un processus Copilot démarre à chaque échange |
| Bon pour | tout, la voix comprise | une discussion, un point du matin ; lent pour un assistant vocal |
| Un fichier que vous envoyez (PDF, photo) | lu | lu : une photo part avec le message, un PDF sous forme de texte, ses pages scannées en images |
| Recherche sur le web | comme réglé | DuckDuckGo par défaut, ou le moteur que vous réglez ([web.md](web.md#recherche)) : la recherche de Copilot est coupée |
| Scans et images lus par le serveur | comme réglé | par l'abonnement, quand son modèle voit les images |
| Bac à sable de code (`CODE_EXECUTION_ENABLED`) | non (API d'Anthropic seulement) | non |

## L'installer

1. Refusez l'entraînement si vous le souhaitez (plus haut).
2. Dans `.env`, ou avec le choix « github-copilot » de l'assistant d'installation, ou
   « Abonnement GitHub Copilot » sur la page d'installation :

   ```bash
   LLM_PROVIDER=github-copilot
   ENGINE=copilot-subscription
   # When you build the image yourself; the published one has it.
   EXTRAS=documents,subscription
   # Optional: a model of your plan; empty, Copilot picks one.
   SUBSCRIPTION_MODEL=
   ```

   `LLM_API_KEY` et `LLM_BASE_URL` doivent rester vides : il n'y a pas d'API à qui les donner.
3. Démarrez l'agent. À son premier démarrage, il télécharge le Copilot CLI (voir plus bas).
4. Écrivez à l'assistant. La première réponse est une adresse et un code : ouvrez l'adresse sur
   n'importe quel appareil, connectez-vous à GitHub et saisissez le code (valable 15 minutes).
   Puis redemandez.

Ou gardez le modèle que vous avez et ajoutez celui-ci depuis l'app : Réglages, Modèles,
**Ajouter un modèle**, **GitHub Copilot**, puis connectez-vous avec le code affiché
([models.md](../models.md)).

Rien de secret ne passe par la page d'installation, l'assistant d'installation ou `.env`. Le CLI
écrit lui-même la connexion, dans `DATA_DIR/copilot/config.json` sur le serveur (mode 600, dans
un dossier que seul l'utilisateur de l'agent peut ouvrir). Elle y est en clair : un serveur n'a
pas de trousseau, et sans trousseau le CLI ne garde rien si on ne le lui demande pas. Pour vous
déconnecter, supprimez `DATA_DIR/copilot` et retirez « GitHub Copilot CLI » des applications
autorisées de votre compte GitHub.

Les modèles qu'un abonnement peut utiliser, c'est la liste de GitHub, et elle change. Laissez
`SUBSCRIPTION_MODEL` vide pour laisser Copilot choisir.

## Réglages

| Réglage | Par défaut | Ce qu'il fait |
|---|---|---|
| `ENGINE` | `api` | `copilot-subscription` : votre abonnement GitHub Copilot répond. |
| `LLM_PROVIDER` | `anthropic` | `github-copilot`, qui ne va qu'avec ce moteur. |
| `SUBSCRIPTION_MODEL` | `LLM_MODEL` | Le modèle avec lequel l'abonnement répond ; sans l'un ni l'autre, le choix de Copilot. |

`SUBSCRIPTION_DISPLAYS` ne s'applique pas : sans API derrière lui, l'abonnement répond partout.

## Le Copilot CLI, téléchargé au premier démarrage

Le SDK est dans l'image (un seul paquet Python, environ 8 Mo) ; le programme qu'il pilote n'y
est pas. L'agent le récupère comme Claude Code
([subscription.md](subscription.md#claude-code-téléchargé-au-premier-démarrage)) : une version
exacte, épinglée dans `src/lineup_agent/engine_cli.py` avec l'empreinte SHA-256 de l'archive de
chaque plateforme (celle que GitHub publie dans `SHA256SUMS.txt`) et du programme qu'elle
contient ; téléchargé depuis la version `github/copilot-cli` sur GitHub, en HTTPS seulement,
vérifié avant de tourner et à chaque démarrage, refusé s'il ne correspond pas, gardé dans
`DATA_DIR/engines/copilot/<version>/`. Il se déballe ensuite une fois dans
`DATA_DIR/copilot/cache/`. Le SDK et le CLI sont épinglés ensemble, et une version de l'agent
qui les change met les deux à jour. La mise à jour du CLI par lui-même est coupée.

## Ce que Copilot a le droit de faire ici

Rien qui tourne sur votre serveur. Il sert de modèle, et rien de plus :

- Le SDK le démarre dans son mode « empty » : aucun outil à lui, aucun fichier de consignes,
  aucune compétence, aucune mémoire, aucun hook, aucune extension, aucun sous-agent, aucun
  serveur MCP. La session reçoit ensuite les outils de l'agent, et seuls ceux-là lui sont
  accessibles (`custom:*`). Chaque appel revient à l'agent et passe par son registre d'outils :
  chaque règle s'applique comme avec l'API, un appel à la fois.
- En cas de doute, il refuse, de trois façons. Une fois la session prête et avant qu'un mot ne
  soit envoyé, les outils qu'elle liste doivent être exactement ceux de l'agent. Pendant l'échange, une
  permission demandée, un outil d'un serveur MCP, ou tout autre signe qu'il agit de lui-même (un
  hook, un sous-agent, une compétence, une commande, une recherche faite chez le fournisseur) tue
  le processus aussitôt. Et un outil qui a réussi sans que l'agent l'ait lancé compte de même.
  Chaque fois, l'abonnement est coupé jusqu'au redémarrage de l'agent, pour tous ses modèles et
  pour le bouton Tester de l'app aussi, et le journal dit pourquoi.
  Les serveurs de GitHub pourraient proposer à un abonnement connecté un outil qu'aucun test sans
  compte ne montre : c'est ce qui l'arrête.
- Il arrive qu'un modèle demande par erreur un outil qu'on ne lui a jamais donné. Là aussi le
  processus est tué aussitôt et l'échange s'arrête, mais l'abonnement reste actif : l'assistant
  vous le dit et vous redemandez. Ce que ses propres outils avaient déjà fait pendant l'échange
  reste fait, et la conversation le garde : redemander ne le refait pas. Trois échanges de ce
  genre en une heure font penser à un texte qui cherche à le faire agir : l'abonnement est alors
  laissé de côté une demi-heure, jamais plus, pour qu'une page qu'il a lue ne puisse pas vous
  priver de votre seul modèle.
- Il tourne avec un environnement qui ne contient rien de l'agent : aucune clé d'API, ni
  `GITHUB_TOKEN` ni `GH_TOKEN`, aucun réglage. Seule la connexion GitHub de `DATA_DIR/copilot`
  est acceptée : tout autre identifiant coupe l'abonnement jusqu'au redémarrage de l'agent. Un
  fournisseur de modèles ou un serveur MCP écrit dans ce dossier est effacé avant chaque échange.
- Chaque échange est un processus neuf, dans un dossier vide à lui, qui reçoit la conversation
  sous forme de texte ; il est tué quand l'échange se termine, est annulé ou dure trop, et la
  session et les journaux qu'il a écrits sont effacés (après un plantage, au démarrage suivant de
  l'agent). Sa télémétrie est coupée. La conversation
  elle-même va chez GitHub, et chez l'entreprise dont votre abonnement utilise le modèle.

Le CLI ajoute la date et l'heure du moment devant chaque message qu'il envoie au modèle.

## Quand il ne répond pas

- `GitHub Copilot est encore en cours d'installation` : le téléchargement du premier démarrage
  est en cours.
- `GitHub Copilot could not be installed: ...` dans le journal : la raison suit ; vérifiez que
  le serveur joint `https://github.com` et a la place sur le disque.
- `Je n'ai pas pu lancer la connexion à GitHub Copilot` : la raison suit ; le serveur doit
  joindre `https://github.com`.
- `Ton abonnement GitHub Copilot a atteint sa limite d'usage` : l'abonnement est laissé de côté
  aussi longtemps que GitHub le dit, et la réponse dit jusqu'à quand ; sinon une demi-heure.
- `Ton abonnement GitHub Copilot ne peut pas répondre pour l'instant` : une erreur (l'abonnement
  est laissé de côté cinq minutes), ou une organisation qui n'autorise pas le Copilot CLI. Le
  journal donne les mots de GitHub. Une connexion que GitHub ne confirme pas compte ainsi une
  fois ; si c'est encore le cas cinq minutes plus tard, l'assistant vous demande de vous
  reconnecter.
- `Le modèle de ton abonnement GitHub Copilot a demandé un outil qu'il n'a pas` : redemandez. Le
  journal donne le nom de l'outil.
- `Copilot acted by itself (...)` : ce qui est décrit plus haut ; l'abonnement est coupé jusqu'au
  redémarrage de l'agent. Signalez-le, avec le nom entre parenthèses.
- `Copilot is signed in with ..., not with the GitHub account chosen here` : supprimez
  `DATA_DIR/copilot` et redémarrez.
