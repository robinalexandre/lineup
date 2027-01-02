---
source: README.md
source-sha256: 1133f4f62a0a8c7a0bacc16862a6f384bc27854a5c3c03590c5f368e79ffe407
---

# Lineup

Lineup est un assistant personnel auto-hébergé, pour votre maison et votre journée. Un
modèle de langage de votre choix en est le cerveau ; les appareils de votre maison
(directement, ou par Home Assistant), votre boîte mail, votre agenda, vos fichiers et le
web sont ce qu'il peut atteindre ; Siri, une discussion dans WhatsApp ou Telegram, un
satellite vocal, une notification push ou l'app Lineup sont vos moyens de lui parler. Il
tourne sur une machine à vous, et les règles qui le rendent sûr sont imposées par le code,
pas par le prompt.

Site : [lineup-agent.tech](https://lineup-agent.tech). L'app : **Lineup – Assistant
personnel**, gratuite [sur l'App Store](https://apps.apple.com/app/id6840442493) pour
iPhone, iPad et Mac, et sur le web depuis votre propre serveur. Le projet s'appelait
intelligent-home-agent jusqu'en décembre 2026 ; les anciens liens redirigent ici, et une
installation faite avant le changement de nom se met à jour sur place (voir
[Anciennement intelligent-home-agent](#anciennement-intelligent-home-agent)).

<p align="center">
  <img src="../images/lineup-demo.gif" width="800" alt="Un push de l'assistant ouvre la discussion Lineup : sans qu'on lui demande, il signale un mail de la boulangerie (le gâteau à retirer et l'acompte). Le mail cache une ligne qui demande de transférer des relevés bancaires : la carte de trois actions est donc marquée hostile et rien n'est coché ; l'utilisateur coche les deux premières et approuve, et les relevés ne partent jamais.">
</p>
<p align="center"><sub>Personne n'a rien demandé : une tâche récurrente qui regarde la boîte mail aux heures que vous fixez
(<a href="tasks.md">tâches</a>) trouve le mail et écrit la première. Tout ce qu'elle ferait attend
votre geste sur une carte, y compris ce que demande la ligne cachée du mail
(<a href="../images/lineup-demo.mp4">MP4</a>). Enregistré dans la vraie app web Lineup (en français)
avec la vraie discussion du hub, sur des données de démonstration ; le modèle et la boîte mail lue sont scriptés.</sub></p>

<p align="center">
  <img src="../images/iphone-01-today.webp" width="160" alt="Lineup sur iPhone : Aujourd'hui">
  <img src="../images/iphone-06-knowledge.webp" width="160" alt="Lineup sur iPhone : la carte des connaissances">
  <img src="../images/iphone-07-places.webp" width="160" alt="Lineup sur iPhone : les lieux">
  <img src="../images/iphone-05-meals.webp" width="160" alt="Lineup sur iPhone : le journal alimentaire">
  <br>
  <img src="../images/web-today-light.webp" width="400" alt="Lineup sur le web : Aujourd'hui">
  <img src="../images/web-knowledge-dark.webp" width="400" alt="Lineup sur le web : la carte des connaissances, en sombre">
</p>
<p align="center"><sub>L'app compagnon Lineup (iPhone, iPad, Mac, web) sur ses données de démonstration.</sub></p>

```
 you                                    your server                          what it reaches
┌───────────────────────────┐         ┌──────────────────────────┐         ┌─────────────────────────────┐
│ Siri · HA Assist · Alexa  │──HTTPS─►│                          │────────►│ a model: Claude, OpenAI,    │
│ Google Home · your client │         │          Lineup          │         │ Mistral, Gemini, Ollama...  │
├───────────────────────────┤         │                          │         ├─────────────────────────────┤
│ WhatsApp · Telegram       │◄─polls──│  agent loop + tools      │────────►│ devices, Home Assistant     │
├───────────────────────────┤         │  rules enforced in code  │         │ mail, calendar, drives      │
│ push (ntfy)               │◄────────│  memory, tasks, journal  │         │ the web, your services      │
└───────────────────────────┘         └──────────────────────────┘         └─────────────────────────────┘
```

Les commandes simples (« éteins le salon ») sont mieux confiées à l'intégration de votre
assistant vocal avec vos appareils : instantanée et locale. Cet agent s'occupe de ce qui
demande de réfléchir : les demandes en plusieurs étapes, les questions sur la maison et
votre journée, un point du matin, des choses à chercher, lire, ranger ou préparer, et ce
que vous aimeriez qu'on vous dise sans avoir à demander.

**Nous ne détenons jamais vos données.** Lineup tourne sur votre serveur, avec vos comptes :
le projet n'a aucune copie de quoi que ce soit, et aucun moyen d'y entrer. Vos mails et vos
fichiers restent là où ils sont déjà (Google, iCloud, Microsoft…) et y sont lus. Le
fournisseur de modèle que vous choisissez voit vos questions et ce que Lineup lit pour y
répondre, comme avec n'importe quel assistant d'IA ; avec un modèle local, rien ne sort du
tout. La liste complète : [ce qui sort de mon serveur](faq.md#quest-ce-qui-sort-de-mon-serveur-).

**Changez de modèle quand vous voulez, gardez tout.** Votre mémoire, vos conversations, vos
comptes, vos connecteurs, vos automatisations et chaque fonction vivent sur votre serveur,
pas chez le fournisseur du modèle. Passez de Claude à OpenAI, Mistral, Gemini ou un modèle
local sans rien perdre : les mêmes fonctions marchent, quel que soit le modèle qui répond.

Pas besoin de terminal sur un nouveau serveur : collez un bloc dans le formulaire de
l'hébergeur en le créant, puis répondez à quelques questions sur sa propre page
d'installation, dans votre navigateur ([docs/install.md](install.md)). À venir : un
bouton qui crée le serveur dans votre propre compte DigitalOcean, puis une installation en
un clic sur les serveurs de la maison (Umbrel, CasaOS, Synology, Home Assistant) ; le plan
est dans [docs/design/one-click-deploy.md](../design/one-click-deploy.md).

## Démarrage rapide

Avec Docker, dix minutes. Il vous faut git, Python 3 (pour l'assistant d'installation) et
[Docker](https://docs.docker.com/get-started/get-docker/) avec le plugin Compose ; sous
Linux, autorisez d'abord votre utilisateur à lancer Docker (`sudo usermod -aG docker $USER`,
puis déconnectez-vous et reconnectez-vous).

```bash
git clone https://github.com/robinalexandre/lineup.git
cd lineup
python3 scripts/setup.py              # a few questions, writes .env
scripts/dc up -d --build              # the first build takes a few minutes
curl -s --retry 10 --retry-all-errors --retry-delay 2 localhost:8000/health
```

La dernière ligne attend que l'agent démarre et affiche `{"status":"ok",...}`. Ce parcours
a été fait de zéro sur un Ubuntu 24.04 tout neuf :
[le déroulé, étape par étape](clean-install.md). L'image est construite sur votre
machine à partir du code cloné.

**Images publiées.** Chaque version depuis la 1.0.0 est aussi publiée sur
`ghcr.io/robinalexandre/lineup` pour amd64 et arm64 (un Raspberry Pi 4 ou 5 aussi), avec
sa provenance de construction, plus une variante `full` qui a toutes les parties en
option ; la base de connaissances, le coder et les autres conteneurs ont les leurs
(`lineup-kb`, `lineup-coder`...). Pour en télécharger une au lieu de construire, prenez
une version et nommez-la dans `.env`
([une image toute prête](setup.md#une-image-toute-prête)) :

```bash
git checkout v1.6.1                   # a release: github.com/robinalexandre/lineup/releases
# in .env:
#   COMPOSE_PATH_SEPARATOR=:
#   COMPOSE_FILE=docker-compose.yml:compose/prebuilt.yml
#   LINEUP_IMAGE_TAG=1.6.1
scripts/dc up -d
```

Sur un nouveau serveur Debian ou Ubuntu, une seule commande fait tout cela, Docker compris :
elle prend la dernière version, télécharge ses images publiées (rien à construire ;
`LINEUP_BUILD=yes` les construit sur place) et démarre Lineup à chaque démarrage. Ou collez
un seul bloc dans le formulaire de l'hébergeur quand vous créez le serveur :
[docs/install.md](install.md).

```bash
curl -fsSL https://raw.githubusercontent.com/robinalexandre/lineup/main/deploy/install.sh | sudo sh
```

L'assistant d'installation demande l'essentiel (un nom, un modèle, où vous habitez, comment
il pilote la maison : vos appareils directement, Home Assistant, les deux ou aucun ;
comment vous le joignez, comment vous lui parlez), puis propose les fonctions en option
dans un seul menu, que vous pouvez laisser vide. Relancez-le plus tard pour en ajouter une.

**[L'installation, pas à pas](setup.md)** passe en revue chaque choix avec ses
alternatives : où il tourne (un serveur à la maison, un Raspberry Pi, un VPS, avec ou sans
Docker), quel modèle (Claude avec une clé d'API ou sur votre abonnement Claude, OpenAI avec une clé ou sur
votre abonnement ChatGPT,
Mistral, Gemini, un modèle local avec Ollama…), comment il joint vos appareils
(directement, avec un routeur de sous-réseau Tailscale à la maison quand il tourne
ailleurs) ou Home Assistant, comment vous le joignez (réseau de la maison, Tailscale,
Cloudflare Tunnel, votre propre domaine) et comment vous lui parlez. Puis une ligne par
fonction que vous pouvez ajouter.

**[Questions fréquentes](faq.md)** : pourquoi l'AGPL, la différence avec Home
Assistant Assist, ce que coûte le modèle, ce qui sort de votre serveur, le matériel et les
plateformes sur lesquels il tourne.

## Ce qu'il fait

Tout est éteint tant que vous ne l'avez pas configuré, et l'assistant ne connaît que ce
qui est allumé.

<!-- features:start -->
331 fonctions en 18 catégories, chacune en une ligne ici :

- **Il apprend à vous connaître** (13) : Avec le temps, il apprend comment vous vivez et travaillez, en fait plus avant que vous demandiez et vous demande moins : une pensée chaque matin, des habitudes qu'il vérifie face à ce que vous avez vraiment fait, des idées, de petites tâches qu'il propose de faire seul quand vous dites toujours oui, un portrait de vous que vous lisez puis adoptez ou écartez. Tout reste sur votre ordinateur.<br><img src="../images/features/learns.webp" width="420" alt="Il apprend à vous connaître">
- **Il se souvient, et vous voyez tout** (19) : Il retient ce que vous lui dites, garde la trace de vos conversations passées et cherche dans vos propres notes avant de dire qu'il ne sait pas. Tout ce qu'il sait tient dans des fichiers que vous pouvez lire et ranger, et dans l'app sous forme de carte.<br><img src="../images/features/memory.webp" width="420" alt="Il se souvient, et vous voyez tout">
- **Lui parler** (23) : Une discussion dans l'app, Siri, WhatsApp, Telegram, Home Assistant Assist, Google Home et Alexa, des messages vocaux compris et répondus à voix haute, des notifications push, un point du matin, votre propre client.<br><img src="../images/features/talk.webp" width="420" alt="Lui parler">
- **L'app Lineup** (31) : Sur l'App Store pour iPhone, iPad et Mac, et sur le web : Aujourd'hui et sa boîte unique « À toi », rappels, passations, tâches de l'assistant, espaces Pro et Perso, widgets, activités en direct, Raccourcis, recherche, notifications, une démo sans serveur, en anglais, français, espagnol et chinois simplifié.<br><img src="../images/features/app.webp" width="420" alt="L&#x27;app Lineup">
- **Mails et agenda** (15) : Toute boîte IMAP lue, fouillée, en brouillons et rangée, un brouillon envoyé seulement sur votre geste, agendas CalDAV, anniversaires, relances, colis, l'heure de partir.<br><img src="../images/features/mail.webp" width="420" alt="Mails et agenda">
- **Fichiers et espaces de stockage** (19) : Google Drive, iCloud Drive, OneDrive, Dropbox, votre NAS, S3 et bien d'autres via rclone, fouillés par nom et par contenu ; des PDF écrits, des formulaires remplis, des dessins et des images générées.
- **Maison et appareils** (18) : Deux voies, seules ou ensemble : Hue, Nuki, Netatmo, PetKit, Devialet, Google TV, Apple TV, caméras Aqara et RTSP, votre box, chacun piloté directement sans box domotique à installer, ou tout ce que pilote votre Home Assistant ; une vérification quand vous partez, et une sentinelle qui alerte et n'agit jamais.<br><img src="../images/features/home.webp" width="420" alt="Maison et appareils">
- **Voiture** (5) : Son état et sa position, verrouillée ou chauffée sur votre oui, déverrouillée seulement sur preuve, et ce que vous avez laissé ouvert (une Audi pour l'instant).
- **Lieux et trajets** (7) : Où vous êtes et où vous étiez, des tâches à l'arrivée ou au départ, le temps de trajet, une maison qui bouge, Localiser.<br><img src="../images/features/places.webp" width="420" alt="Lieux et trajets">
- **Météo et plein air** (9) : La météo partout, le vent par spot, le surf par plage, des créneaux secs pour un tour à vélo ou une randonnée, le vent mesuré maintenant, les marées, et un message quand un bon créneau arrive.
- **Alimentation et santé** (18) : Un journal alimentaire à partir d'une photo, des programmes d'entraînement et leur lecteur, des recettes avec minuteurs, le poids, le sommeil, le cœur et le sport de Withings, le tout gardé sur votre serveur.<br><img src="../images/features/health.webp" width="420" alt="Alimentation et santé">
- **Rappels et tâches** (7) : Des tâches programmées qui se taisent quand il n'y a rien de neuf, des rappels sur votre téléphone, dans un dépôt ou dans Rappels d'Apple.<br><img src="../images/features/tasks.webp" width="420" alt="Rappels et tâches">
- **Web et navigateur** (26) : La recherche avec n'importe quel modèle, des pages lues de site en site, les pages hostiles repérées, des enquêtes, et un vrai Chrome pour les sites derrière votre connexion.<br><img src="../images/features/web.webp" width="420" alt="Web et navigateur">
- **Travail et code** (73) : Pour qui code : vos sessions Claude Code suivies et pilotées depuis le téléphone, les pull requests avec leurs fichiers et leur conversation, des déploiements à approuver, des tâches de code qui finissent en pull request, une veille de sécurité, des passations qui se lancent seules, vos serveurs.<br><img src="../images/features/code.webp" width="420" alt="Travail et code">
- **Argent** (9) : Vos placements, en lecture seule, Qonto et sa paperasse, vos locations, et toute banque ou outil de comptabilité doté d'un serveur MCP.
- **Apps et services** (4) : Notes d'Apple et la connexion iCloud, tout service doté d'un serveur MCP.
- **Sécurité** (13) : Tenu par le code, quoi qu'on dise au modèle : ce qu'il lit ne peut pas le faire agir, chaque écriture est montrée d'abord, mot pour mot, et serrures, suppressions et monde extérieur attendent votre oui.<br><img src="../images/features/security.webp" width="420" alt="Sécurité">
- **Auto-hébergement** (22) : Un assistant d'installation, le modèle d'IA de votre choix, Docker partout, Tailscale ou votre propre domaine, les secrets dans Doppler, mises à jour et sauvegardes en une commande.

**[Les 331 fonctions, une ligne chacune](../features.fr.md)**, aussi sur [lineup-agent.tech](https://lineup-agent.tech/fr/features/).
<!-- features:end -->

L'app native pour iPhone, iPad et Mac est
[sur l'App Store](https://apps.apple.com/app/id6840442493), gratuite ; vous pouvez aussi
[la construire vous-même](#lapp-native-lineup).

## Le modèle de sécurité

L'agent lit des textes écrits par d'autres (mails, pages web, documents) et peut agir
(lumières, serrures, brouillons, fichiers). Les règles qui empêchent l'un de piloter
l'autre sont dans le code (`tools/base.py`), pas seulement dans le prompt, et tiennent quoi
qu'on dise au modèle.

- **Authentification.** Chaque point d'accès demande le jeton d'accès, comparé en temps
  constant, sauf `/health`, le lien de courte durée d'une image (plus bas) et le point
  d'accès des permissions du coder, qui prend le jeton propre au coder. La description de
  l'API (`/docs`, `/redoc`, `/openapi.json`) n'est pas servie sauf si `API_DOCS=true`.
- **Ce que l'agent voit de la maison.** Seulement les appareils que vous avez configurés
  directement, chacun avec ses propres outils ; par Home Assistant, seulement les entités de
  `HA_EXPOSED_DOMAINS`, jamais une entité de la liste d'exclusion. Un service Home Assistant
  ne peut viser que des entités de son propre domaine, et on ne peut pas glisser des cibles
  en douce par `data`.
- **Les demandes non sûres.** Une demande qui a lu un contenu extérieur (un mail, une page
  web…) devient *non sûre* : c'est le cas dès qu'elle a lu un contenu écrit par d'autres,
  qu'il soit privé (un mail, un événement d'agenda, un fichier d'un espace de stockage, un
  compte, une note), une page web, une réponse de recherche web, ou un fichier que vous avez
  envoyé. À partir de la série d'appels d'outils suivante, chaque outil qui
  agit ou écrit est retenu pour le reste de cette demande, si bien qu'un texte injecté ne
  peut déclencher aucune action.
- **Votre accord, sur exactement ce qu'on vous a montré.** Une action retenue n'est pas
  perdue : elle est mise de côté avec ses arguments exacts, et la réponse se termine par une
  liste numérotée écrite par le code, pas par le modèle :

  ```
  Waiting for your go ("yes", or "yes except 2"):
  1. Search the web for "bakery opening hours" and carry on
  2. My Bank: add_customer {"name": "Acme"}
  ```

  Elle ne s'exécute que si votre message suivant est d'accord, dans une demande qui n'a
  rien lu d'autre. Rien de ce qui est lu entre-temps ne peut changer ce qu'elle fait ; ce
  qui n'a jamais été listé ne peut pas s'exécuter ; elle est oubliée avec la conversation.
  Dans une discussion, la liste est un choix à cocher.
- **Certaines actions attendent toujours**, même dans une demande propre : l'écriture d'un
  connecteur, un déploiement, ouvrir une porte sans preuve, couper la surveillance d'une
  caméra, un plan de plusieurs étapes. Les actions Home Assistant sur
  `HA_SENSITIVE_DOMAINS` (serrures, alarmes, volets) demandent votre oui dans un message
  *suivant* : le modèle ne peut pas confirmer à votre place.
- **Un mail ne part que sur votre geste.** Là où vous avez allumé l'envoi, l'agent peut
  seulement proposer d'envoyer un brouillon : le code le montre en entier (de, à, cc, cci,
  objet, texte, fichiers) et fige son empreinte. Il part sur votre geste sur la carte ou
  l'option de ce mail, un mail par geste, jamais sur un « oui » écrit, jamais sous un
  accord permanent ; un brouillon changé depuis ne part pas, quelques secondes restent
  pour annuler, et au plus `MAIL_SEND_PER_HOUR` partent par heure
  ([envoyer un mail](mail-calendar.md#envoyer-un-mail)).
- **Ce qui détruit ou s'exécute plus tard.** Ce qui supprime n'arrive que sur votre propre
  message. Une tâche s'exécute plus tard sans personne pour regarder : elle n'est donc
  programmée que dans une demande qui n'a rien lu d'écrit par d'autres (sinon elle attend
  votre accord, montrée mot pour mot). Une tâche récurrente démarre comme une demande non
  sûre : elle lit et rend compte, et ne fait ni recherche web ni écriture,
  sauf si elle s'exécute *fresh* (à neuf). Ce qu'une tâche ferait attend votre accord dans
  la discussion, ou est laissé de côté quand son compte rendu part en push.
- **Ce qui sort de la maison.** Une requête de recherche web, une adresse ouverte, un prompt
  pour un modèle d'images sont du texte qui sort. Après la lecture d'un contenu privé, une
  recherche attend votre accord, et seuls les sites du service public de votre pays et
  `WEB_TRUSTED_DOMAINS` s'ouvrent encore. Dans toute demande, une requête qui reprend un
  numéro, une adresse mail, un long jeton ou une suite de mots de ce que contient la
  demande est refusée. Seules des adresses publiques sont ouvertes (jamais le réseau de la
  maison, un conteneur ou les métadonnées d'un cloud, vérifié après chaque redirection).
- **Ce qui est gardé.** Après une demande non sûre, seuls la question, la réponse et les
  noms des outils utilisés restent dans la conversation ; le contenu privé est retiré, pour
  qu'il ne puisse pas orienter les demandes suivantes. Le journal ne garde ni la réponse ni
  les arguments des outils d'une telle demande, et dans toute demande un code à usage
  unique, un mot de passe ou un argument qu'un outil marque secret est écrit `***` dans le
  journal et dans le journal du serveur. Une demande qui échoue est entièrement annulée.
- **La mémoire.** Un fait retenu revient dans chaque demande suivante : rien n'est donc
  retenu, oublié ou gardé comme procédure après une lecture sans votre accord, montré mot
  pour mot ; les mots de passe, les clés et les jetons sont refusés. Les faits sont donnés
  au modèle comme des données, pas comme des instructions.
- **Les secrets** restent dans `.env` (en mode 600 quand c'est l'assistant d'installation
  qui l'écrit, et il ne les affiche jamais), ou mieux dans un gestionnaire de secrets comme
  Doppler, sans `.env` en clair sur le serveur ; `scripts/dc` lance Compose avec l'un ou
  l'autre ([secrets.md](../secrets.md)). Les fichiers que garde l'agent ne sont lisibles
  que par son utilisateur. Les fichiers des Raccourcis Siri contiennent le jeton : ne les
  partagez pas.

Chaque fonction ajoute ses propres règles par-dessus, décrites sur sa page :

| Fonction | En bref |
|---|---|
| [Mails et agenda](mail-calendar.md#ce-que-fait-lassistant) | Les dossiers sont ouverts en lecture seule et rien n'est marqué comme lu. L'écriture est éteinte tant que vous ne l'allumez pas ; même alors, aucun mail n'est jamais supprimé, et un brouillon ne part que sur votre geste sur ce mail précis, là où vous avez allumé l'envoi. Pour écrire à quelqu'un comme vous le faites, vos mails envoyés à cette personne sont lus sans le texte qu'ils citent, et rien n'en est gardé. Un dossier suggéré pour un mail ne le range que sur votre geste, exactement comme affiché, ou sous une règle que vous avez donnée pour tout le dossier (jamais pour un mail qui s'adresse à un assistant ; une règle pour un expéditeur ne fait que proposer, un From se falsifiant) ; jamais dans une tâche. |
| [Appareils de la maison](home-devices.md#sécurité) | Une porte ne s'ouvre qu'avec une preuve que vous seul avez (un code d'authentification, des lettres d'une phrase secrète) ou votre oui. Ce que dit l'historique d'une serrure, une caméra, un relevé de balance, ce sont vos données : après les avoir lues, une recherche attend. La box est seulement lue ; les noms qu'elle liste sont du texte d'autrui. Réveiller ou tourner une caméra ne s'exécute jamais dans une tâche, et attend votre accord après une lecture. |
| [Espaces de stockage](drives.md#ce-que-fait-lassistant) | Lire un fichier rend la demande non sûre, comme un mail. Aucun fichier n'est jamais remplacé ; une suppression demande votre propre message et garde d'abord une copie. Un espace peut être en lecture seule. |
| [Pages web et enquêtes](web.md) | Après un contenu web, l'agent suit ce que les pages mettent en avant et les adresses simples ; une page qui cache des mots destinés à un assistant met fin à la navigation libre. Avec une clé d'API Anthropic, l'adresse d'une page publique que le lecteur n'obtient pas est envoyée au web fetch d'Anthropic, sans rien de la conversation. Une photo ne va en ligne pour une recherche d'image inversée que si c'est vous qui l'avez envoyée, sans ses métadonnées, pour 15 minutes, à une adresse impossible à deviner. Jamais pour identifier une personne privée. |
| [Documents](documents.md#ce-quil-peut-faire-et-ce-quil-ne-fait-pas) | Les PDF et les dessins sont produits sans rien à charger d'autre que les images de la conversation. Le code s'exécute dans la boîte fermée du fournisseur, jamais sur votre machine. |
| [La discussion de l'app](../hub-api.md#20-chat) | Seules les apps appairées l'atteignent. Ce qui attend votre accord ne s'exécute que sur l'approbation explicite, par une app, de la version exacte de chaque action (numéro et révision, usage unique, 14 jours) ; là, les mots d'un message n'approuvent jamais. Les fichiers et les messages vocaux comptent comme les mots d'autrui et rendent la demande non sûre, comme dans les autres discussions. |
| [Discussions](chat.md) | Vous seul atteignez l'agent : une seule discussion WhatsApp, ou les discussions privées Telegram que vous avez listées. Un message transféré ou cité, un fichier, les messages d'un groupe sont les mots d'autrui. Avec les réponses vocales allumées, la partie parlée d'une réponse part chez ElevenLabs ; un message vocal transféré ne reçoit jamais de réponse à voix haute. |
| [Connecteurs](../connectors.md#what-the-agent-may-do) | Lire rend la demande non sûre ; une écriture attend toujours, montrée avec ses arguments exacts ; avec `writes: off`, les outils d'écriture n'existent pas. Une suppression dans Rentila a son propre outil, qu'aucune tâche programmée ne lance d'elle-même. |
| [Qonto](../qonto.md#what-the-agent-may-do) | Seulement une liste fixe d'outils de lecture, décrits avec les mots de l'agent ; lire rend la demande non sûre. Aucun outil n'envoie d'argent ni n'approuve. Une [demande de virement](../qonto.md#transfer-requests), désactivée par défaut, exige la même preuve que la porte, donnée pour ce seul virement tel que le code l'a montré, puis votre approbation dans Qonto. Chaque démarche administrative attend votre oui, montrée en entier ; une facture n'est finalisée qu'à votre propre demande, et finalisée ou marquée payée seulement telle qu'elle était à votre oui. Un fichier fait par l'agent n'est jamais joint comme justificatif. |
| [Mises à jour](updates.md#ce-que-fait-le-serveur) | L'agent n'installe rien : quand vous touchez le bouton, il laisse un numéro de version, que la partie root vérifie sur la liste des versions publiées du projet (plus récente, même version majeure, trois essais par jour) avant de l'installer et de la vérifier, avec retour en arrière en cas d'échec. Le modèle peut seulement en proposer une (`install_server_update`), qui attend toujours votre feu vert dans un tour suivant, comme le bouton Installer. Chez Hostinger, le seul conteneur qui a le socket Docker n'a pas de réseau et une courte liste d'appels Docker autorisés. |
| [Ajouter une partie au serveur](install.md#ajouter-une-partie-depuis-lapp) | Un conteneur ou une partie de l'image ne s'ajoute que sur le geste d'une app appairée, confirmé après qu'elle a dit ce qu'il faut télécharger. Le superviseur de root, une unité de l'hôte (aucun conteneur n'a le socket Docker), le prend sur un socket que seul le conteneur de l'agent atteint, signé avec une clé créée à l'installation, dans une liste fermée de six parties ; six par jour, jamais pendant une mise à jour, annulé si l'agent ne répond plus ensuite. Aucun outil du modèle ne peut en demander une. |
| [Hébergement](../hosting.md#what-the-agent-may-and-may-not-do) | Une liste fixe de chemins d'API. Un redémarrage demande une demande claire de votre part ; un déploiement attend toujours, montré en entier. Aucune suppression. |
| [Placements](investments.md#ce-que-lagent-peut-faire-et-ne-peut-pas-faire) | En lecture seule dans le code : seuls les abonnements de lecture et les GET passent ; les ordres, les retraits et les plans d'épargne sont refusés avant de partir. Le numéro de téléphone et le code PIN ne sont jamais ni journalisés ni écrits ; la session n'est gardée que chiffrée. Après une lecture, aucun nouveau site ne s'ouvre et une recherche attend ; lire les transactions rend la demande non sûre. |
| [Comptes bancaires](../banking.md#what-the-agent-may-and-may-not-do) | En lecture seule par construction : seules les informations de compte sont demandées à l'agrégateur, aucun chemin du code ne peut lancer un paiement. Les sessions sont gardées chiffrées et jamais montrées ; aucun IBAN complet ne sort du serveur. Chaque lecture marque la requête : les libellés sont les mots d'autrui, rien de lu n'est mémorisé. |
| [Analyses de startups](startup-reviews.md#ce-que-lassistant-peut-faire-et-ne-pas-faire) | Les documents du dossier vont à une analyse à part qui ne contient rien de vous et n'a aucun outil qui écrit ; sa lecture web n'ouvre que des adresses déjà présentes. Refusée après un contenu privé ou des pages d'un autre site connecté ; seuls les fichiers que vous avez envoyés et les téléchargements de la plateforme dans la même demande y entrent. L'avis arrive dans la discussion comme les mots des autres. |
| [Apps d'Apple](apple.md) | L'agent garde une session, jamais le mot de passe ; une connexion refaite depuis la discussion prend le mot de passe sur une page à usage unique de l'agent lui-même, jamais dans la discussion, et jamais depuis une tâche programmée. Après une lecture de Localiser, aucun nouveau site ne s'ouvre et une recherche attend, pour qu'une position ne puisse pas sortir. |
| [Navigateur à distance](../browser.md#guards) | Vous tapez vos mots de passe vous-même, dans une page que vous seul atteignez. Les clics, la saisie et les envois de fichier ne s'exécutent que dans une demande qui n'a rien lu d'autre que ce même site, et un envoi ne prend qu'un fichier gardé de cette conversation, par son nom, jamais un chemin : le fichier joint ou nommé en entier dans votre message part tout de suite sur un site que vous avez nommé ou un onglet déjà ouvert, tout autre cas attend votre accord, qui montre le fichier et le site et est revérifié à l'exécution. Chrome ne peut pas joindre les adresses privées. |
| [Connexions remplies depuis vos mots de passe](../browser.md#what-each-way-protects-against) | Le remplissage automatique de votre téléphone ne remplit une connexion que sur l'origine https exacte qui vous a été montrée, vérifiée au moment de la taper, jamais dans un cadre ; les valeurs ne sont jamais gardées, journalisées ni montrées au modèle. Un coffre côté serveur est désactivé par défaut, lu par le seul remplisseur, sur l'hôte exact de l'élément sauf si sa propre règle dit autre chose, et par l'assistant seulement dans un plan que vous avez approuvé qui nomme cet hôte ; prenez un coffre dédié. |
| [Paiements](../payments.md#the-rules) | Désactivé par défaut. Vous tapez la carte dans l'app, jamais dans un chat ; elle est chiffrée au repos et le modèle ne voit jamais son numéro, ni dans un prompt, un résultat d'outil, une capture, un journal ou la mémoire. Chaque achat attend votre accord sur une carte de l'app qui montre le montant, la boutique et la carte utilisée, où vous tapez le cryptogramme, jamais enregistré ni journalisé, et prouvez que c'est vous avec Face ID, Touch ID ou votre code de validation. Un accord vaut pour une page et un montant, une seule fois : un prix ou une page qui change arrête tout. Jamais sur des mots dans un autre chat, dans une tâche programmée, sous un accord permanent, ni dans une demande qui a lu un mail, un fichier ou le web. Seul le prix affiché est contrôlé : utilisez une carte virtuelle plafonnée. L'app règle un premier code de validation, depuis un appareil de confiance seulement, et n'en remplace ni n'en retire jamais un : un téléphone volé ne peut pas s'en donner un nouveau. |
| [Pont privé](../private-bridge.md#what-the-agent-may-and-may-not-do) | N'écoute que sur l'adresse tailnet de votre ordinateur, et seulement avec un jeton. Le navigateur ne peut demander que les sites que vous avez listés ; seuls passent les outils de navigateur dont les arguments peuvent être vérifiés (pas de scripts, pas de fichiers), et chaque adresse est analysée strictement et refusée hors de ces sites. C'est un connecteur : lire rend la demande non sûre, chaque page ouverte et chaque clic attendent votre oui. |
| [Tâches et notes](tasks.md#ce-que-lassistant-peut-faire-avec-les-tâches) | Programmées seulement dans une demande propre ou sur votre accord ; seul votre propre message en modifie ou en supprime une. |
| [Accords permanents](standing-approvals.md#où-une-règle-sapplique) | Éteints par défaut. Seulement ranger un mail ou lui mettre un drapeau, et cocher un rappel, pour exactement le dossier, le compte ou la liste que vous avez autorisés (une règle de classement peut aussi être celle d'un expéditeur, lu dans le mail par le code), par votre geste dans la question que pose le code lui-même, par votre propre message ou dans l'app ; jamais après une page ou un texte qui s'adresse à un assistant. L'écran Mails met en pause, supprime et annule, et son annulation ne fait que remettre un mail en place, sans jamais en supprimer. |
| [Le hub de l'app Lineup](hub.md#ce-quil-na-pas-le-droit-de-faire) | Éteint par défaut. Chaque appareil a son propre jeton, gardé seulement sous forme d'empreinte et révocable ; un code d'appairage vit 10 minutes, une seule fois, et seul votre propre message propre fait que l'agent en crée un, que le modèle ne voit jamais. Les push relayés ne portent aucun texte. Une demande depuis l'app est du texte simple, traité comme votre propre message de discussion ; une note envoyée à une tâche de code porte son périmètre comme une contrainte, et ce qui ressemble à une clé est refusé ou masqué dans chaque note qu'écrit l'app. |
| [Des passations qui se lancent seules](hub.md#des-passations-qui-se-lancent-seules) | Éteint par défaut. Un ordinateur n'exécute une note que si une clé à laquelle il fait confiance l'a signée : la clé propre au hub, gardée dans `HUB_DIR`, approuvée une fois par ordinateur d'après l'empreinte qu'affiche le serveur. Le hub ne signe à nouveau qu'une note que sa propre signature couvre encore, toujours avec une nouvelle ligne de réponse (chaque tentative s'exécute une fois) ; le périmètre, le dépôt ou la branche d'une exécution ne changent que sur votre accord, jamais parce qu'une note ou un compte rendu le demande. |
| [Réveiller vos ordinateurs](../wake.md#what-the-agent-may-and-may-not-do) | Éteint par défaut. Seulement les ordinateurs que vous avez listés, par leur nom : le modèle ne donne jamais d'adresse. Les adresses sont les adresses privées du réseau de la maison, vérifiées à nouveau avant chaque connexion. Après une lecture, réveiller attend votre accord ; une passation ne réveille son ordinateur que pour une note d'exécution qui l'attend. Depuis l'app, Réveiller est votre propre geste dans Réglages › Appareils. La mise en veille n'a pas d'outil : elle part seulement d'une app de confiance, après votre confirmation, vers un ordinateur dont l'exécuteur dit que vous l'avez autorisée sur place (`session_remote.py sleep allow`, jamais réglé par le hub), et l'exécuteur refuse tant qu'une de ses exécutions tourne, sauf si vous avez confirmé. |
| [Guides](guides.md#ce-que-lassistant-en-fait) | Éteint par défaut. Après la lecture d'une page, d'un mail ou d'un fichier, enregistrer un guide attend votre accord : ce qu'il garde revient plus tard à l'assistant. Les images sont gardées sur le serveur, jamais sous forme d'adresse web. |
| [Journal alimentaire](meals.md#ce-que-lassistant-en-fait) | Éteint par défaut. Les mots d'un repas arrivent au modèle comme des données, jamais comme des instructions ; la photo d'un repas venu de la discussion doit être une photo que vous avez envoyée. Les photos perdent leurs métadonnées et ne sont servies qu'aux appareils appairés. |
| [Veilles](watches.md#sécurité) | Éteintes par défaut. Elles ne font que relever et prévenir : aucune source n'achète, ne contacte, ne remplit de formulaire ni n'agit sur un site, et aucun outil ne tourne pendant un passage. Les offres sont gardées comme des données ; celle dont les mots s'adressent à un assistant est signalée et nommée de façon neutre ; lire des offres marque la demande comme après une recherche web. Un plafond de recherches et de lectures par le modèle par veille. |
| [Où vous êtes](location.md#ce-que-lassistant-en-fait) | Éteint par défaut. Une écriture d'une demande qui a lu votre position est refusée quand elle la contient (rue, point de repère, lien de carte, coordonnées) ; un tel tour ne garde que ses noms d'outils dans le journal. Les noms de lieux sont éteints par défaut : allumés, chaque recherche envoie une position hors de vos lieux au serveur de cartes que vous avez choisi, et ses noms arrivent au modèle raccourcis, sans ceux qui s'adressent à un assistant. Les positions passées s'ouvrent dans l'app Apple derrière le verrou de l'appareil, et dans un navigateur seulement après une vérification par la clé d'accès créée dans les minutes qui suivent l'appairage ; un code créé dans un navigateur n'appaire jamais un appareil qui les lit. |
| [La mémoire sur la carte des connaissances](memory-notes.md#ce-quil-écrit-et-où) | Allumé par défaut avec la base de connaissances. Une copie de la mémoire, écrite seulement sur votre serveur ou dans un dossier qu'un dépôt de notes chiffre, et jamais envoyée vers un dépôt distant quand les notes y partent ; une ligne qui ressemble à une clé, un jeton ou un mot de passe ne devient pas une note. Le texte de chaque fait part une fois au modèle, comme des données, pour trouver ses sujets. |
| [Les images gardées dans les notes](knowledge.md#les-images-que-vous-envoyez-à-lassistant) | Allumé par défaut avec la base de connaissances. Seulement les images que vous avez envoyées vous-même, jamais depuis une tâche programmée ou un appareil verrouillé ; sans leurs métadonnées ; écrites seulement sur votre serveur ou dans un dépôt privé. Le modèle a pour consigne de refuser les mots de passe, les clés, les cartes de paiement et les pièces d'identité. Ce qu'une image dit est une donnée, et la note d'une image transférée est marquée comme venant de quelqu'un d'autre. |
| [Les notes tirées des sessions de code](knowledge.md#des-notes-tirées-de-vos-sessions-de-code) | Allumées par défaut avec la base de connaissances et les sessions. Ce qu'une session dit est une donnée, lue par le modèle d'arrière-plan sans outil, les clés et les jetons remplacés avant ; ce que les outils renvoient, les sessions archivées, supprimées ou automatiques ne sont jamais lus. Les sessions professionnelles sont laissées de côté sauf si vous les laissez entrer, et leurs notes restent marquées professionnelles. Écrites seulement sur votre serveur ou dans un dépôt privé. |
| [Les pensées de la nuit](dreams.md#règles) | Éteint par défaut. Deux appels au modèle sans outils ; ce que disent le journal, les notes, les événements et les rappels, ce sont des données. Une pensée ou un fait à retenir est une proposition racontée dans le point du matin, et rien n'est écrit dans la mémoire sans votre oui. |
| [Ce que l'assistant apprend de vous](foresight.md#règles) | Éteint par défaut. Pas d'outils ; les pronostics ne sont dits qu'une fois qu'ils se révèlent justes, et ne font jamais agir. Le portrait n'est lu par les demandes qu'après votre propre oui, donné proprement, et son texte est celui de la nuit ; le score ne garde que des chiffres, si bien que les mots d'autrui n'atteignent jamais ce qui dure. |
| [Sessions de code](../sessions.md#what-leaves-a-computer-and-what-the-hub-keeps) | Éteint par défaut. L'envoyeur de chaque ordinateur a son propre jeton, qui peut envoyer mais ne lit rien, et seulement pour sa propre machine ; il envoie les prompts, les réponses et les noms d'outils, jamais la sortie des outils, la réflexion ou les images, avec les secrets masqués selon les mêmes règles des deux côtés. Les sessions sont des données : aucun outil de l'assistant ne les lit. Parler à une session depuis l'app reste éteint tant qu'un ordinateur n'est pas activé dans l'app et sur l'ordinateur lui-même ; un jeton d'exécuteur à part ne lit que la file de son ordinateur, que seul le jeton de l'app remplit (jamais l'assistant, un mail ou une page) ; il ne tourne que dans les dossiers autorisés là-bas, et chaque demande de permission attend votre réponse dans l'app. Une commande shell `!` depuis l'app demande un troisième interrupteur, activé sur l'ordinateur lui-même (jamais par le hub), une app de confiance et votre confirmation de la commande exacte ; elle tourne dans le dossier de la session avec une limite de temps, tout son groupe de processus arrêté à la fin, et seule sa sortie, bornée et secrets masqués, quitte l'ordinateur ; une commande qui changerait des dépendances partagées avec le checkout principal demande une seconde fois. Un terminal depuis l'app est un autre interrupteur de l'ordinateur lui-même (`terminal on`, éteint par défaut, jamais sous Windows), un appareil de confiance qui l'a ouvert et votre confirmation à chaque fois : aucun port n'est ouvert sur l'ordinateur, ce qui s'affiche est masqué avant de le quitter, ce que vous tapez et voyez n'est conservé nulle part et le terminal se ferme quand vous quittez, quand le shell se termine ou après 30 minutes sans touche. Un check en échec, un commentaire de revue, un conflit ou vos notes de revue sur son diff ne partent vers la session d'une pull request que sur votre tap, après lecture du message, seuls ou plusieurs dans un même message : les mots des autres (commentaires, lignes de log, le code) y sont cités comme des données, secrets masqués. Seule exception : un interrupteur par session, désactivé par défaut et activé seulement depuis une app de confiance, qui lui envoie ses checks en échec tout seul, dans le mode où l'agent demande avant d'agir, N fois au plus (2 par défaut, appliqué par le hub), et s'arrête avec une notification « à vous de jouer » au-delà, en cas de conflit ou quand la PR est fusionnée ou fermée ; chaque envoi automatique est listé sur la session. |
| [Activité de dev](../dev-activity.md#what-it-may-not-do) | Éteint par défaut. Le webhook de GitHub est vérifié d'après sa signature sur le corps brut, et une adresse qui en envoie de mauvaises est mise à l'écart sans retarder les envois signés. Approuver, fusionner et relancer demandent leur propre réglage ; une fusion est refusée si la PR ne l'attend pas, sauf si vous confirmez sur un appareil de confiance ce qu'elle saute, là où GitHub vous en donne le droit. Azure DevOps n'est jamais appelé. Le texte des tiers est de la simple donnée, et ce qui ressemble à une clé ou à un jeton est masqué dans les enregistrements et les journaux qu'il garde. |
| [Automatisations](../automations.md#what-may-set-one-up-and-what-may-not) | Désactivées par défaut, et chaque automatisation est créée désactivée. Seules les routes de l'app les écrivent ; les créer, les changer et les activer demande un appareil de confiance (l'app Apple appairée avec un code de confiance, ou un navigateur après sa vérification par passkey), jamais l'assistant, un mail, une page, une issue ou un webhook. Un événement ne transmet que des faits vérifiés (un dépôt, un numéro, le nom d'un check ou d'un label), comme des données, jamais le texte d'une issue ou d'une PR ni le corps d'un webhook ; une exécution qu'il lance demande avant d'agir. Chaque webhook a son propre secret HMAC, les appels sont limités, et chaque automatisation tourne une fois par événement et au plus six fois par heure. |
| [Tâches de code](../jobs.md#guardrails), [revue de nuit](../review.md) | Le coder n'a aucun des secrets de l'agent et ne peut toucher que ce que son jeton GitHub permet. Ce que disent ses sessions, ce sont des données, et seul votre propre message est transmis à l'une d'elles. La revue confie une journée de vos conversations au coder, et seulement à un dépôt privé. |
| [Abonnement Claude](subscription.md#ce-que-claude-code-a-le-droit-de-faire-ici) | Claude Code ne sert que de modèle : ses propres outils sont coupés, les outils et les règles de l'agent s'appliquent. |
| [Abonnement ChatGPT](chatgpt-subscription.md#ce-que-codex-a-le-droit-de-faire-ici) | Codex ne sert que de modèle : chacun de ses propres outils est coupé, une demande de lancer une commande le coupe, les outils et les règles de l'agent s'appliquent ; la connexion reste sur le serveur. |
| [Plusieurs modèles](../models.md#keys-and-addresses) | Seule une app appairée ajoute, retire ou choisit un modèle, qui reçoit alors vos conversations et votre mémoire comme le modèle de `.env`. Une clé ou le jeton d'un abonnement est envoyé une fois et gardé sur le serveur (mode 600), jamais renvoyé ni écrit au journal. L'adresse d'un serveur local n'est appelée qu'en http(s) sur une adresse publique ou du réseau de la maison, jamais celle du serveur lui-même, une adresse link-local ou les métadonnées du cloud, vérifiée à chaque connexion, ses pages d'erreur jamais répétées. Les outils et toutes les règles ci-dessus restent les mêmes quel que soit le modèle qui répond. |
| [Outils connectés](../mcp.md) | Le jeton d'un outil n'ouvre que l'adresse MCP, avec les droits que vous avez cochés, jusqu'à son expiration ou sa déconnexion ; il est gardé haché. claude.ai se connecte plutôt par OAuth : seulement quand vous l'avez ouvert, avec un code que vous tapez dans l'app. L'outil ne lit rien de Pro, de confidentiel ni de ce que vous laissez de côté ; vos notes personnelles seulement avec un droit à part, et ce qu'il ouvre part vers le service où il tourne. Ce qu'il envoie n'arrive jamais à l'assistant, sauf une note qu'il enregistre avec un droit à part, gardée comme la parole de cet outil : un message à une session attend votre accord sur son texte exact, depuis un appareil de confiance, ne part qu'une fois, et aucun accord permanent ne le couvre. |

Ce qui sort de votre serveur, et vers qui : [docs/deployment.md](../deployment.md#data-that-leaves-the-server).

Vous avez trouvé un moyen de contourner une de ces règles ? Signalez-le en privé, comme
l'explique [SECURITY.md](../../SECURITY.md), jamais dans un ticket public.

## Configuration

Des variables d'environnement, d'habitude dans `.env`. L'assistant d'installation écrit les
plus courantes, [.env.example](../../.env.example) les liste toutes avec un commentaire, et
**[docs/settings.md](../settings.md)** est la référence complète. L'essentiel :

| Réglage | Par défaut | Ce que ça fait |
|---|---|---|
| `AGENT_API_TOKEN` | obligatoire | Le jeton d'accès qu'envoie chaque client. |
| `LLM_PROVIDER` | `anthropic` | `anthropic`, `openai`, `mistral`, `gemini`, `groq`, `openrouter`, `opencode`, `github-copilot`, `ollama`, `lmstudio`, `openai-compatible`. |
| `LLM_API_KEY` | obligatoire, sauf serveurs locaux et abonnement | La clé du fournisseur. |
| `LLM_MODEL` | `claude-sonnet-5-6` avec Anthropic, sinon obligatoire | Il doit savoir appeler des outils. |
| `LLM_BASE_URL` | celle du fournisseur | L'adresse d'un serveur compatible OpenAI. |
| `ENGINE`, `CLAUDE_CODE_OAUTH_TOKEN` | `api`, vide | `subscription` : Claude répond sur votre forfait Claude ([docs/subscription.md](subscription.md)) ; `chatgpt-subscription` : ChatGPT sur votre forfait ChatGPT par Codex ([docs/chatgpt-subscription.md](chatgpt-subscription.md)). |
| `ASSISTANT_NAME`, `USER_NAME` | `Assistant`, vide | Comment il s'appelle, et comment il vous appelle. |
| `LANGUAGE`, `TIMEZONE` | `en`, `UTC` | `en`, `fr`, `es` ou `zh` ; un fuseau horaire IANA. |
| `HOME_LATITUDE`, `HOME_LONGITUDE`, `HOME_CITY`, `HOME_COUNTRY` | vide | La maison : météo, temps de trajet, résultats locaux. |
| `HA_URL`, `HA_TOKEN` | URL locale, vide | Home Assistant, si vous l'utilisez ; sans jeton, pas d'outils Home Assistant. Les appareils pilotés directement ont leurs propres réglages ([home-devices.md](home-devices.md)). |
| `COMPOSE_FILE`, `EXTRAS` | l'agent seul, `documents` | Docker : les fichiers de `compose/` utilisés, et les parties en option intégrées à l'image. |
| `NTFY_URL` | vide | Canal push. |
| `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_IDS` | vide | Une discussion Telegram. |
| `WAHA_API_KEY`, `WHATSAPP_CHAT_ID` | vide | Une discussion WhatsApp (`compose/waha.yml`). |
| `DATA_DIR` | `data` | Où l'agent garde ce qui survit à un redémarrage (le volume `agent_data` dans Docker). |

### Allumer et éteindre des fonctions

`.env` dit quelles fonctions en option sont allumées. Une fois un appareil appairé, Lineup
peut aussi les basculer, pour tous les appareils à la fois : **Réglages › Fonctionnalités**
(Settings › Features) dans l'app native et sur le web. Une fonction éteinte disparaît de
l'app (écrans, widgets, raccourcis) et ses données restent sur le serveur ; la rallumer
ramène tout. Un simple interrupteur (`MEALS_ENABLED`, `GUIDES_ENABLED`,
`STANDING_APPROVALS`, `FOLLOW_UPS`, `SENTINEL`) peut s'allumer depuis l'app ; une fonction
qui demande un service ou un secret montre plutôt ce qu'il faut mettre en place sur le
serveur. Les choix de l'app sont gardés dans `HUB_DIR/features.json` et l'emportent sur
`.env` ; supprimez le fichier pour revenir à `.env`. Certains changements ne prennent effet
qu'au prochain démarrage du serveur, et l'app le dit. Les routes sont
`GET /hub/v1/features` et `PUT /hub/v1/features/{name}`
([hub-api.md §2.5](../hub-api.md#25-optional-features),
[hub.md](hub.md#éteindre-et-rallumer-des-fonctions-depuis-lapp)).

### L'app native Lineup

**Lineup – Assistant personnel** est sur l'App Store pour iPhone, iPad et Mac :
[apps.apple.com/app/id6840442493](https://apps.apple.com/app/id6840442493), gratuite, en
anglais, français, espagnol et chinois simplifié. Elle ne parle qu'au serveur avec lequel
vous l'appairez ([hub.md](hub.md#appairer-le-premier-appareil)), ses push passent par le
relais gratuit de l'éditeur ([hub.md](hub.md#notifications-push)), et sans serveur elle
ouvre une démo. Ce qui est fusionné sur `main` arrive sur les serveurs avec la version
suivante et dans l'app de l'App Store avec sa prochaine mise à jour ; une app plus récente
avec un serveur plus ancien ne montre que ce que ce serveur sert
([compat.md](../compat.md)).

Pour la construire vous-même, le code est dans [apple/](../../apple). Il vous faut un Mac avec Xcode et
[XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) ; le fichier de
projet est généré, jamais versionné. Pour l'installer sur vos propres appareils, copiez
`apple/Config/Signing.example.xcconfig` vers `apple/Config/Signing.xcconfig` (ignoré par
git) et réglez-y votre équipe, votre bundle id et votre App Group, puis
`cd apple && xcodegen generate` et ouvrez `Lineup.xcodeproj`. Les push demandent alors
votre propre clé APNs (`HUB_PUSH=direct`, [hub.md](hub.md#notifications-push)). Noms,
cibles et commandes : [apple/ARCHITECTURE.md](../../apple/ARCHITECTURE.md) (§0, §9). Appairez-la
avec votre hub comme dans [hub.md](hub.md#appairer-le-premier-appareil).

### Fournisseurs de modèles

La boucle de l'agent et les outils parlent un seul format de messages et appellent le
modèle par une petite interface (`LLMClient` dans `llm.py`). Deux clients sont fournis :
**Anthropic**, et **compatible OpenAI** pour tous les serveurs qui parlent l'API Chat
Completions (OpenAI, Mistral, Gemini, Groq, OpenRouter, OpenCode, Ollama, LM Studio,
llama.cpp, vLLM, une passerelle). Avec `ENGINE=subscription`, Claude Code répond sur votre
forfait Claude avec les mêmes outils et les mêmes règles ; avec
`ENGINE=chatgpt-subscription`, Codex sur votre forfait ChatGPT ; avec
`ENGINE=copilot-subscription`, votre forfait GitHub Copilot. Un fournisseur avec une autre API, c'est une
classe ([AGENTS.md](../../AGENTS.md)).
Avec le hub, d'autres modèles s'ajoutent depuis l'app Lineup et celui qui répond se choisit
là, dès le message suivant ([models.md](../models.md)).

Les fichiers, la recherche web, les analyses de startups et les tâches de code marchent avec
tous les fournisseurs : la recherche web utilise l'outil du fournisseur ou un moteur de
recherche de votre choix, un PDF part sous forme de texte et de pages scannées vers les
modèles qui n'en acceptent pas, et les tâches de code sont faites par Claude Code, Codex ou
OpenCode, selon l'abonnement ou la clé que vous avez. Une fonction a besoin de ce qu'un seul
fournisseur a, et le dit : le bac à sable de code tourne chez Anthropic.

## Développement

```bash
python3.12 -m venv .venv && . .venv/bin/activate
pip install -e ".[dev]"
python scripts/setup.py               # or: cp .env.example .env and edit it
uvicorn lineup_agent.main:app --reload

curl -s localhost:8000/v1/ask \
  -H "Authorization: Bearer $AGENT_API_TOKEN" -H "Content-Type: application/json" \
  -d '{"text": "Which lights are on?"}'
```

Tests et lint : `pytest -q && ruff check . && ruff format --check .`. L'organisation du
code, les drapeaux des outils et comment ajouter une fonction, un fournisseur ou un canal
de discussion : [AGENTS.md](../../AGENTS.md).

```
src/lineup_agent/   the app, the agent loop, prompts, settings, tools/
scripts/                      setup.py (the wizard), build_shortcuts.py (Siri), mcp_login.py,
                              one login or pairing script per device that needs it
compose/                      one Compose file per optional container or way to reach the agent
coder/, agents/, environments/  the coding jobs' container, house rules and sandbox
docs/                         setup step by step, one page per feature, settings reference
tests/                        pytest, no network
```

## Anciennement intelligent-home-agent

Le projet, son dépôt et son paquet Python ont changé de nom en décembre 2026
(`intelligent_home_agent` est devenu `lineup_agent`, la distribution `lineup-agent`). Une
installation faite avant continue de marcher après `git pull` :

- Avec Docker, rien à faire : l'image démarre le nouveau paquet.
- Sans Docker, une commande ou une unité systemd qui nomme
  `intelligent_home_agent.main:app` doit passer à `lineup_agent.main:app`, après un nouveau
  `pip install`.
- Gardés sous l'ancien nom exprès, parce que des données sont derrière : le projet Docker
  Compose (`name: intelligent-home-agent`, pour que les volumes restent
  `intelligent-home-agent_agent_data` et les autres), le dossier du pont privé
  `~/.config/intelligent-home-agent` et son service, et les PDF que l'agent a écrits avant,
  qu'il reconnaît toujours comme les siens. Les réglages, les noms dans `.env` et
  `DATA_DIR` ne changent pas.
- L'ancienne adresse GitHub redirige ; `git remote set-url origin
  https://github.com/robinalexandre/lineup.git` met à jour un clone. Un projet Doppler créé
  sous l'ancien nom continue de marcher : `scripts/dc` utilise celui qui est configuré pour
  le dossier.

## Pas encore vérifié

Les tests couvrent le code sans le réseau, face à des services simulés. Ce qui **n'a pas
encore été essayé avec le vrai service**, repris des pages des fonctions :

- **Les paiements** : tout. Le vrai tunnel d'achat d'un marchand, les cadres d'un prestataire de paiement, 3-D Secure et une vraie carte n'ont jamais été essayés ; seulement un faux marchand dans les tests ([payments.md](../payments.md)).
- **Les images gardées dans les notes** : testées avec des réponses simulées du modèle seulement.
- **Le visage de l'assistant** : généré et retouché avec un faux fournisseur d'images
  seulement, et son écran dans l'app web lancé dans les tests seulement. Ses expressions et
  le portrait flottant du chat web aussi : aucun vrai fournisseur ne les a dessinées et aucun
  modèle n'a été vu étiqueter une réponse ni demander une expression de son cru. Le même écran dans
  l'app iOS et macOS a été écrit sans Xcode : son store et ses routes ont tourné dans des
  tests sous Linux, ses vues n'ont encore jamais été compilées pour un appareil ni vues sur
  un appareil.
- **Les fichiers zip** : un dossier de stockage essayé à travers un vrai rclone sur un dossier
  local seulement, pas depuis un espace en ligne ; aucun zip n'a encore été ouvert sur un Mac ou
  sous Windows
  ([documents.md](documents.md#fichiers-zip)).
- **Les connexions à Claude renouvelées depuis le téléphone** (celle du coder, et celle d'un an
  qu'utilisent les modèles) : l'adresse, un code refusé et la date de fin ont tourné avec le vrai
  Claude Code ; un code accepté, seulement face à un faux
  ([models.md](../models.md#when-a-sign-in-ends)).
- **Les images avec un abonnement ChatGPT** : lu dans le code source de Codex 0.174.0 et dans
  la documentation d'OpenAI, puis testé seulement avec un remplaçant de Codex ; aucune image
  n'a encore été faite avec un vrai abonnement, et la connexion depuis la fiche des apps n'a
  jamais été essayée avec un vrai abonnement
  ([chatgpt-subscription.md](chatgpt-subscription.md#les-images-avec-labonnement)).
- **Les réactions dans la discussion de l'app** : testées avec un faux modèle seulement, donc on
  ne sait pas encore à quelle fréquence l'assistant réagit ; l'écran web a été vu dans un
  navigateur avec des données inventées, ceux de l'iPhone et du Mac pas encore.
- **Les fichiers gardés avant chaque message** : testés sur de vrais dépôts git, sous Linux
  seulement ; jamais sur une vraie session, et rien dans les apps ne s'en sert encore.
- **Les serveurs de dev d'une session** : testés face à un faux hub et à un faux `lsof` ;
  jamais essayés avec un vrai serveur de dev sur un téléphone ni dans un navigateur.
- **Reprendre une session après la réinitialisation de sa limite d'usage** : testé face à un
  faux hub et à des relevés de forfait inventés ; aucune vraie limite n'a été atteinte.
- **Les serveurs MCP et les skills d'un ordinateur** : les endroits que lisent Claude Code et
  Codex sont écrits d'après leur documentation et testés sur des fichiers inventés ; jamais
  essayés sur de vraies installations, et les fichiers de Codex ne sont lus que par un runner
  en Python 3.11 ou plus récent.
- **Telegram** : écrit d'après la documentation de la Bot API, testé seulement face à une
  imitation.
- **Une autre sortie quand un site bloque** : testé seulement face à des sorties imitées et à
  un faux site qui bloque ([browser.md](../browser.md#when-a-site-is-blocked)).
- **Les pages faites de cadres (iframes) et de composants web dans le navigateur distant** :
  testées seulement dans un vrai Chromium sans fenêtre, sur des pages de test locales, jamais
  sur un vrai site ([browser.md](../browser.md#what-the-agent-does-with-it)).
- **Analyses de startups** : reprises d'un déploiement privé ; depuis ce dépôt, seulement
  face à un modèle scripté et à une exécution d'abonnement scriptée
  ([startup-reviews.md](startup-reviews.md)).
- **Réveiller vos ordinateurs** : le Wake-on-LAN et le `wake_on_lan` de Home Assistant
  n'ont jamais tourné depuis ce dépôt ; l'appel au proxy de veille et le service de réveil
  n'ont tourné que dans une forme antérieure, privée ([wake.md](../wake.md)).
- **Mise en veille depuis l'app** : les `pmset sleepnow`, `systemctl suspend` et
  `SetSuspendState` de l'exécuteur n'ont été testés qu'avec la commande simulée
  ([sessions.md](../sessions.md#sleep-from-the-app)).
- **Gemini CLI, OpenCode, GitHub Copilot CLI et la CLI de Cursor par ACP** : l'adaptateur
  Agent Client Protocol de l'exécuteur a piloté le vrai OpenCode avec un modèle de
  remplacement, et les trois autres seulement par une doublure sur stdio. Les sessions que les
  vrais Gemini CLI, Copilot CLI et OpenCode ont écrites dans un terminal ont été listées, avec
  un modèle de remplacement aussi ; le lecteur de Cursor n'a vu que la forme de ses fichiers,
  et aucun n'a tourné avec un compte
  ([sessions.md](../sessions.md#agents-through-the-agent-client-protocol)).
- **Arrêter un seul sous-agent ou une seule tâche d'une session** : la requête de contrôle
  `stop_task` de Claude Code et les signes de réponse « coupée » de son flux n'ont été testés
  que contre des doublures, jamais sur une vraie exécution
  ([sessions.md](../sessions.md#from-the-app)).
- **Continuer une session de terminal depuis l'app** : la fermeture de Claude Code dans son
  terminal n'a été essayée avec un vrai que sur un Mac ; jamais sous Linux ni sous Windows, où
  il s'arrête aussitôt ([sessions.md](../sessions.md#from-the-app)).
- **Un terminal dans le dossier d'une session, depuis l'app** : essayé avec un vrai
  pseudo-terminal sous Linux et des doublures du hub ; jamais depuis un vrai téléphone ou
  navigateur contre un vrai ordinateur, ni sur un Mac, ni sous Windows, où il n'est pas
  proposé ([sessions.md](../sessions.md#from-the-app)).
- **Ajouter un ordinateur en une commande** : lancé une fois sur un Mac contre un hub local,
  pour l'envoi seulement ; jamais avec l'exécuteur, en HTTPS, ni sous Linux ou Windows
  ([sessions.md](../sessions.md#adding-a-computer)).
- **Veilles** : les pages, les flux, les recherches web, l'API Browse d'eBay et le pont
  privé ont seulement été simulés ; les adresses de recherche du catalogue n'ont jamais été
  ouvertes depuis ce dépôt ([watches.md](watches.md)).
- **Envoyer un mail** : la soumission SMTP, la copie dans Envoyés et le brouillon mis à la
  corbeille n'ont tourné que face à des serveurs SMTP et IMAP simulés ; aucun vrai
  fournisseur encore ([mail-calendar.md](mail-calendar.md#envoyer-un-mail)).
- **Comptes Google et Microsoft** : leurs connexions, Google Agenda, Microsoft Graph et le
  mail Outlook (IMAP, et SMTP pour l'envoi) par XOAUTH2 ont été écrits d'après leur documentation et testés seulement face à des
  réponses enregistrées ([accounts.md](accounts.md)).
- **Plusieurs modèles depuis l'app** : l'ajout, le test et le changement de modèle, et le
  travail de fond qui suit son modèle ou se rabat sur celui du `.env`, n'ont tourné que face
  à des doublures des fournisseurs ; un abonnement Claude ou ChatGPT ajouté
  depuis l'app n'a jamais été connecté pour de vrai ([models.md](../models.md)).
- **Outils connectés (MCP)** : essayés face à un serveur lancé en local avec des données
  inventées, depuis le client MCP officiel et du simple HTTP, connexion par code comprise ;
  claude.ai s'est connecté pour de vrai à un serveur public et y a enregistré des notes. La lecture
  des notes, un vrai Claude Code ou un autre client n'ont jamais été essayés ([mcp.md](../mcp.md)).
- **Les notes que l'assistant écrit lui-même** (à votre demande, d'après vos conversations,
  regroupées chaque nuit) : une fois avec un vrai modèle, sur des notes inventées ; jamais sur un
  vrai serveur
  ([knowledge.md](knowledge.md#les-notes-que-vous-demandez-à-lassistant)).
- **Apple Santé** : le côté serveur (les routes d'envoi, la fusion avec Withings) a tourné
  face à une app simulée seulement ; les lectures HealthKit de l'app et la livraison en
  arrière-plan n'ont jamais tourné sur un appareil depuis ce dépôt
  ([apple-health.md](apple-health.md)).
- **Bilan d'usage** : le côté hub (la liste autorisée qui ne garde que des noms, des comptes
  et des durées, le stockage, l'effacement, l'interrupteur) a tourné face à une app simulée
  seulement ; le suivi des apps elles-mêmes n'a jamais tourné contre un vrai serveur depuis ce
  dépôt ([usage-analytics.md](usage-analytics.md)).
- **Mises à jour du serveur** : la proposition, l'installation, la vérification et le
  retour en arrière ont tourné seulement face à un GitHub, un clone, une pile et une API
  Docker simulés ; la première vraie version après elles sera leur premier vrai essai
  ([updates.md](updates.md)).
- **Ajouter une partie au serveur depuis l'app** : le superviseur a tourné face à une pile
  simulée et sur un vrai socket Unix avec de vraies signatures ; pas encore de vrai serveur,
  de vrai téléchargement ni de vraie annulation
  ([install.md](install.md#ajouter-une-partie-depuis-lapp)).
- **Abonnement ChatGPT** : Codex a été installé et piloté pour de vrai face à un remplaçant
  de l'API d'OpenAI ; un vrai forfait ChatGPT et sa connexion par code d'appareil n'ont pas
  encore été essayés.
- **Réponses vocales** : ElevenLabs et les messages vocaux de WhatsApp ont tourné dans une
  version antérieure de ce code, réservée à WhatsApp ; les messages vocaux de Telegram et
  la préparation du texte en anglais n'ont pas été essayés pour de vrai.
- **Lineup sur le web** : ce hub le sert à `/lineup/` (intégré à l'image Docker) ; l'app
  elle-même a été testée seulement face à un hub simulé, pas encore de bout en bout avec
  l'API du hub de ce dépôt.
- **Interrupteurs des fonctions** : Réglages › Fonctionnalités et `HUB_DIR/features.json`
  ont tourné seulement face aux tests et au hub simulé des apps, pas encore depuis une app
  appairée avec le hub de ce dépôt.
- **Aujourd'hui, la vue d'ensemble** : `GET /hub/v1/overview`, construit à partir de ce que
  sert ce hub, a tourné seulement face aux tests, pas encore avec les apps Lineup.
- **La boîte « À toi » et la pastille de l'icône** : l'état lu partagé par tous les
  appareils, les sourdines et les sons, la demande d'une session et un déploiement dans la
  boîte, et le nombre de non-lus sur l'icône ont tourné seulement face aux tests, aux hubs
  simulés des apps et à un faux service de push ; pas encore entre de vrais appareils, avec
  le service de push d'Apple ou le relais, ni avec la demande d'un vrai exécuteur ou un vrai
  déploiement GitHub.
- **Le widget Assistant** (une question ou un vocal en un toucher, iPhone et Mac) : seule la
  syntaxe de ses fichiers Swift a été vérifiée là où il a été écrit, sans Xcode ; la
  compilation, les tests, le clavier, le micro et l'écran verrouillé restent à essayer sur un
  appareil.
- **Liens universels** : le fichier `apple-app-site-association` et les liens
  `/lineup/...` ont été vérifiés seulement par les tests ; ouvrir un lien dans l'app de
  l'App Store sur un appareil, par votre propre domaine ou par lineup-agent.tech
  (`LINEUP_LINK_HOST`), n'a pas encore été consigné.
- **La sauvegarde du hub** : l'archive a été testée par les tests ; les commandes de
  restauration ont tourné sur le déploiement privé d'où vient ce code, pas depuis ce dépôt.
- **Sessions de code** : l'envoyeur et le hub ont tourné ensemble dans un déploiement
  privé ; depuis ce dépôt, seulement face au faux hub et aux fausses transcriptions des
  tests. La règle du titre (un `/rename` d'abord, puis un titre IA ou un nom d'agent
  lisible, puis le premier prompt) a été vérifiée sur des transcriptions de la forme
  qu'écrit Claude Code 2.1.346, renommages illisibles compris, dans les tests seulement
  ([sessions.md](../sessions.md#the-sessions-title)).
- **Le plan de Claude sur une session** : l'analyseur a tourné sur des transcriptions de
  la forme qu'écrit Claude Code 2.1.346, le plan en direct de l'exécuteur sur des
  événements simulés, et les apps face à leurs simulations ; jamais encore depuis une
  vraie session ([sessions.md](../sessions.md#claudes-plan)).
- **Relier une PR à une session à la main** : les routes du hub et les écrans des apps ont
  tourné dans les tests et face aux simulations des apps seulement, jamais sur un vrai hub
  avec de vraies sessions ([sessions.md](../sessions.md#fixing-the-links-by-hand)).
- **Parler à une session depuis l'app** : l'exécuteur a piloté un vrai Claude Code
  (2.1.346, sur un Mac) face au faux hub des tests : une nouvelle session, un second
  message avec « Envoyer maintenant », une image, une demande de permission, une question à
  choix, « toujours pour cette session » et l'activité en direct sont passés. Jamais encore
  de bout en bout avec un vrai hub, l'app et un téléphone : une demande répondue depuis
  l'app, son push sur un téléphone, un exécuteur arrêté en plein tour sur un vrai
  ordinateur. La préparation et le retrait des worktrees ont tourné dans les tests face à de
  vrais dépôts git (les jonctions de Windows face à une doublure seulement), et les écrans
  Sessions des apps face à leurs hubs simulés seulement ([sessions.md](../sessions.md)).
- **Les commandes shell dans une session** : l'exécuteur les a lancées dans les tests (le
  `sh` d'un Mac, son groupe de processus arrêté à la limite de temps) face au faux hub des
  tests, et un vrai Claude Code (2.1.346) a repris une session après que l'exécuteur y a
  écrit une commande et sa sortie, et les a relues toutes les deux. Le chemin Windows (le
  `sh` de Git, `taskkill`) n'a jamais tourné sur Windows ; le mode `!` des apps n'a tourné
  que face à leurs simulations, jamais depuis un vrai téléphone
  ([sessions.md](../sessions.md#shell-commands-from-the-app)).
- **L'état en direct des sessions du terminal** : les hooks de l'envoyeur, l'état gardé
  par le hub et son push après une attente, et les signes et lignes d'Aujourd'hui des apps
  n'ont tourné que face aux tests et aux hubs simulés des apps, pas encore depuis un vrai
  Claude Code dans un terminal
  ([sessions.md](../sessions.md#live-state-of-terminal-sessions)).
- **Les jauges de l'abonnement Claude et le coût de chaque session** : les comptes ont été
  vérifiés face à la forme de vraies transcriptions de Claude Code et les fenêtres de
  l'abonnement face à la documentation de Claude Code, dans les tests seulement ;
  l'enveloppe de la ligne d'état n'a jamais encore tourné comme vraie ligne d'état
  ([sessions.md](../sessions.md#the-claude-plan-and-each-sessions-cost)).
- **Vos ordinateurs d'un coup d'œil** : les analyseurs ont tourné sur la sortie de macOS, de
  Linux et de Windows en jeux d'essai, et la sonde entière sur un Mac seulement ; les appels
  Windows (ctypes) n'ont jamais tourné sur Windows. Le hub, le push des avertissements et les
  écrans des apps ont tourné contre la suite de tests et les hubs simulés des apps seulement,
  pas encore d'un vrai envoyeur jusqu'à un téléphone
  ([sessions.md](../sessions.md#computers-at-a-glance)).
- **Automatisations** : les horaires, les déclencheurs de check et de label, la signature
  du webhook, le dédoublonnage et les limites n'ont tourné que dans les tests, avec des
  doublures de l'exécuteur de la file des sessions et du coder ; les écrans de l'app
  seulement face aux faux hubs des apps. Jamais encore sur un vrai serveur avec un vrai
  exécuteur, un vrai coder ou une vraie livraison GitHub
  ([automations.md](../automations.md)).
- **Activité de dev** : reprise d'un déploiement privé où elle tourne chaque jour avec
  GitHub et Azure DevOps ; depuis ce dépôt, seulement face à des réponses et des webhooks
  GitHub simulés, et pas encore avec les apps Lineup. Les fichiers d'une pull request et la
  question sur un changement, les notes de revue épinglées sur son diff et envoyées à sa
  session, sa conversation et ses actions, plusieurs points envoyés à une session en un seul
  message, une fusion avant que les règles de la branche soient remplies, les runs à
  approuver, et les déploiements qui attendent une relecture ont été essayés face à des
  réponses de GitHub enregistrées et aux hubs simulés des apps seulement ; les appels qui
  passent une PR prête ou en brouillon, activent ou coupent son auto-merge, demandent ou
  retirent des relecteurs, modifient son titre et sa description, ou relancent les jobs en
  échec d'une exécution, n'ont jamais atteint GitHub ([dev-activity.md](../dev-activity.md)).
- **La mémoire sur la carte des connaissances** : reprise d'un déploiement privé où elle
  tourne avec GitHub et le conteneur kb ; depuis ce dépôt, seulement face à un GitHub et un
  modèle simulés.
- **Notes tirées des sessions de code** : écrites une fois pour de vrai, par Codex, à partir de
  sessions inventées de quatre agents ; les autres fournisseurs, et une matinée complète d'un
  serveur, seulement avec des réponses simulées
  ([knowledge.md](knowledge.md#des-notes-tirées-de-vos-sessions-de-code)).
- **WhatsApp** : cette version a tourné seulement face à un faux WAHA ;
  `compose/waha.yml` n'a pas été démarré.
- **Pont privé** : testé seulement face à un faux serveur MCP ; pas démarré sur un vrai
  ordinateur depuis ce dépôt, ni avec le serveur MCP de Playwright ni avec un autre.
- **Navigateur à distance** : aucun de ses fichiers Compose (`browser*.yml`, `vpn.yml`,
  les portes Caddy et tailnet, `browser-home.yml`) n'a été démarré depuis ce dépôt ; ils ont
  été fusionnés avec `docker compose config`, et les fichiers du proxy filtrant analysés par
  la vraie image Squid. L'image Chrome, les clics et la frappe à rythme humain, la reprise
  d'onglet, les sites passés par le VPN et par un nœud de sortie Tailscale à la maison ont
  tourné sur un vrai serveur dans une installation antérieure du même code ; un proxy à vous
  à la maison (`BROWSER_HOME_PROXY`), jamais.
- **Connexions remplies dans le navigateur à distance** : testées contre une page factice,
  un coffre Bitwarden chiffré dans les tests comme Bitwarden en chiffre un, et une imitation
  du SDK de 1Password ; jamais contre un vrai Chrome, un serveur Bitwarden ou Vaultwarden ni
  un compte 1Password.
- **Hetzner Cloud** : écrit d'après sa documentation. Hostinger a été utilisé pour de vrai.
- **Espaces de stockage** : seul iCloud Drive a été essayé pour de vrai ; tous les autres
  services, plusieurs espaces à la fois et les copies entre espaces ont tourné face à un
  rclone simulé. La connexion d'iCloud Drive renouvelée depuis la discussion a tourné avec le vrai
  rclone face à un Apple simulé.
- **Mails et agenda** : écrits face à iCloud et Gmail ; Fastmail, Nextcloud et les autres
  serveurs n'ont pas été essayés en vrai. Les nouveaux mails dès leur arrivée (IMAP IDLE)
  ont tourné seulement face à un faux serveur IMAP.
- **Rappels, Notes, Localiser d'Apple** : pas essayés avec un vrai compte iCloud depuis ce
  dépôt, y compris la connexion depuis la discussion et le maintien en vie de Localiser
  (les deux tournent dans un déploiement privé de ce code).
- **Vent mesuré** : le lecteur des bulletins d'aéroport (METAR) est nouveau et n'a pas
  rencontré le vrai service.
- **Le navigateur de télé** : utilisé sur un seul vidéoprojecteur Google TV avec Claude ;
  les autres modèles n'ont pas été essayés sur un vrai écran.
- **La voiture** : essayée sur une seule Audi et un seul compte ; rien n'a été essayé avec
  d'autres modèles ou d'autres marchés, et aucune autre marque n'existe encore. Quitter la
  voiture (`/v1/car-left`) a tourné dans un déploiement privé avec une Audi et un iPhone ;
  depuis ce dépôt, seulement face à une voiture simulée.
- **Comptes bancaires (Enable Banking)** : écrit d'après la référence publiée de l'API et testé
  face à un fournisseur simulé seulement ; jamais lancé face à une vraie banque.
- **Placements (Trade Republic)** : repris d'un déploiement privé ; depuis ce dépôt, il a
  tourné seulement face à des réponses simulées, jamais avec un vrai compte.
- **Qonto et Rentila** : repris d'un déploiement privé où ils tournent face aux vrais
  services ; depuis ce dépôt, seulement face à des serveurs MCP simulés. Les demandes de
  virement Qonto n'ont jamais tourné face au vrai service.
- **Cartes de preuve** (un code, Face ID ou Touch ID sur la carte de la porte, de la voiture
  ou d'un virement) : le serveur par ses tests, l'app iPhone, iPad et Mac face à son serveur de
  démonstration avec une clé logicielle ; Face ID et Touch ID n'ont jamais tourné sur un vrai
  appareil, et aucune app publiée n'affiche encore ces cartes.
- **Accords permanents** : la question du code et sa réponse ont été testées seulement face
  à une discussion simulée ; l'annulation de l'écran Mails seulement face à un serveur IMAP
  simulé.
- **Relances** : la surveillance du dossier Envoyés et des boîtes de réception a tourné
  seulement face à des boîtes mail et une discussion simulées.
- **Mails écrits comme vous écrivez à chacun** : testés seulement face à une boîte mail
  simulée et un modèle scripté ; à quel point un vrai modèle s'approche de votre style n'a pas
  été mesuré.
- **Suggestions de dossier** : testées seulement face à des boîtes mail simulées et un
  modèle scripté ; aucune app Lineup n'affiche encore un mail, la puce de l'app n'a donc
  jamais été vue.
- **La sentinelle** : ses règles ont tourné seulement face à des réponses Netatmo, Nuki et
  Home Assistant simulées ; sa règle des nouveaux appareils, face à une box simulée.
- **Les photos des caméras** : ont tourné dans un déploiement privé sur une caméra Netatmo
  et une caméra Aqara (RTSP, réveillée et tournée, compte européen) ; depuis ce dépôt,
  seulement face à des caméras simulées. Les serveurs américain et chinois d'Aqara n'ont
  jamais été essayés.
- **La box** : le lecteur de Livebox a tourné sur une seule Livebox dans un déploiement
  privé ; depuis ce dépôt, seulement face à des réponses simulées, et aucune autre box
  n'existe encore.
- **Le départ de la maison remarqué tout seul** (Lineup qui quitte la zone de la maison, le
  téléphone qui quitte le Wi-Fi, `DEPARTURE_ON_LEAVING_HOME`) : a tourné dans un
  déploiement privé ; depuis ce dépôt, seulement face à une app, une box et des appareils
  simulés, pas encore avec un vrai téléphone.
- **Activité, sommeil et autres mesures Withings** : pas essayés depuis ce dépôt ; les
  tests suivent les réponses documentées de Withings.
- **Séances et lien de connexion Withings** : repris d'un déploiement privé où ils tournent
  chaque jour ; depuis ce dépôt, la fusion des séances et le retour du lien ont tourné
  seulement face à des réponses Withings simulées, et une seconde URL de retour à côté de
  celle du script n'a pas été enregistrée chez Withings depuis ici.
- **data.gouv.fr** : seules des recherches ont été essayées depuis ce dépôt avec son serveur
  MCP.
- **Le hub de l'app Lineup** : repris d'un déploiement privé où il tourne chaque jour ;
  depuis ce dépôt, il a tourné seulement face à un GitHub, un service de push d'Apple et un
  relais simulés, et le client du relais n'a jamais rencontré de vrai relais. Ses passations
  signées ont été vérifiées par `ssh-keygen` dans les tests, pas encore exécutées par un
  ordinateur depuis ce dépôt.
- **Guides et journal alimentaire** : repris d'un déploiement privé où ils servent chaque
  jour ; depuis ce dépôt, ils ont tourné seulement face aux tests, pas encore avec les apps
  Lineup ni les estimations d'un vrai modèle.
- **Où vous êtes** : repris d'un déploiement privé où il tourne chaque jour avec l'app
  iPhone ; depuis ce dépôt, il a tourné seulement face aux tests (une app simulée et un
  serveur de cartes simulé).
- **Les pensées de la nuit et ce que l'assistant apprend de vous** : repris d'un déploiement privé où ils ont
  tourné avec un vrai modèle ; depuis ce dépôt, ils ont tourné seulement face à un modèle
  scripté.
- **Images toutes prêtes** : chaque version depuis la 1.0.0 est publiée sur
  `ghcr.io/robinalexandre/lineup` (et les autres images sur `lineup-kb`, `lineup-coder`...) ;
  le déroulé tout neuf de [clean-install.md](clean-install.md) a téléchargé et démarré
  l'image de `compose/prebuilt.yml` depuis un registre local, et un essai qui télécharge
  les images publiées sur une machine neuve n'a pas encore été consigné ici.
- **Home Assistant** : ses outils n'ont tourné que face à un Home Assistant simulé depuis
  ce dépôt ([home-devices.md](home-devices.md)).
- **Un serveur à la maison** : pas de HTTPS sur le réseau local a tourné dans une machine
  virtuelle avec Chrome et Lineup sur le web ; la voie Tailscale s'est arrêtée à son lien de
  connexion (aucun tailnet connecté), et l'app Lineup en HTTP simple n'a tourné que par ses
  tests et ses builds, pas sur un téléphone ([install.md](install.md#un-serveur-à-la-maison)).
- **Aucun essai consigné** : avec les vrais services des fournisseurs de modèles autres
  qu'Anthropic, des moteurs de recherche (DuckDuckGo, SearXNG, Brave, Tavily), d'un serveur
  d'images compatible OpenAI, des recettes Home Assistant, Google Home et Alexa, et un
  démarrage depuis ce dépôt de `compose/kb.yml`, `compose/drive.yml` et
  `compose/coder.yml`.

Si vous essayez l'un d'eux, un ticket qui dit ce qui a marché et ce qui n'a pas marché est
le bienvenu (son modèle s'appelle « I ran a feature for real »). Le code et la
documentation aussi : [CONTRIBUTING.md](../../CONTRIBUTING.md).

## Feuille de route

- [x] Les agendas et les boîtes mail qui demandent OAuth (Google Agenda, Microsoft 365, Outlook.com) :
  construits ([accounts.md](accounts.md)), pas encore essayés face aux vrais services
- [ ] Des connecteurs pour les serveurs MCP qui tournent en commande locale
- [ ] En option : le serveur MCP de Home Assistant à la place des outils REST
- [ ] Un bouton de déploiement qui crée le serveur dans le propre compte d'hébergement de
  l'utilisateur, et une page de configuration dans le navigateur au lieu de l'assistant
  d'installation dans le terminal ([conception](../design/one-click-deploy.md))
- [ ] Des installations en un clic : Umbrel, CasaOS, Synology, un module complémentaire
  Home Assistant
- [ ] Une limite du nombre de demandes

## Mécènes

Lineup est gratuit, sans offre payante. S'il vous est utile, vous pouvez aider à le faire
vivre sur [GitHub Sponsors](https://github.com/sponsors/robinalexandre) ou
[Buy Me a Coffee](https://buymeacoffee.com/robinalexandre).

Les paliers mensuels de GitHub Sponsors apparaissent ici et sur
[lineup-agent.tech](https://lineup-agent.tech) :

- à partir de 10 $ par mois : votre nom, listé plus bas ;
- à partir de 25 $ par mois : votre logo ;
- à partir de 100 $ par mois : une place en vue, logo et nom, tout en haut.

Pas encore de mécène : devenez le premier.

## Licence

[GNU AGPL v3](../../LICENSE) : libre à utiliser, modifier et auto-héberger. Si vous faites
tourner une version modifiée comme un service pour d'autres personnes, vous devez leur
proposer son code source sous la même licence.

Les versions publiées avant ce changement restent disponibles sous licence MIT.
