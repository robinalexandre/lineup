---
source: docs/faq.md
source-sha256: 0800de71214eb27e2163f5dc5eae7301fbe0a5ad3b8328c6f5ca57ebc619d5c3
---

# Questions fréquentes

- [Pourquoi l'AGPL ?](#pourquoi-lagpl-)
- [Quelle différence avec Home Assistant Assist ?](#quelle-différence-avec-home-assistant-assist-)
- [Combien coûte le modèle ?](#combien-coûte-le-modèle-)
- [Qu'est-ce qui sort de mon serveur ?](#quest-ce-qui-sort-de-mon-serveur-)
- [Quel matériel faut-il ?](#quel-matériel-faut-il-)
- [Sur quelles plateformes ça tourne ?](#sur-quelles-plateformes-ça-tourne-)

## Pourquoi l'AGPL ?

Lineup est un logiciel libre sous [GNU AGPL v3](../../LICENSE) : utilisez-le, modifiez-le et
hébergez-le pour vous comme vous voulez. L'AGPL n'ajoute qu'une chose à la GPL : si vous
faites tourner une version modifiée comme un service pour d'autres personnes, vous devez
leur proposer son code source sous la même licence. Un assistant qui lit le courrier des
gens et agit dans leur maison est justement le genre de logiciel que l'on héberge pour
d'autres, et ses utilisateurs doivent pouvoir voir les règles qu'il suit, améliorations
comprises. Le faire tourner pour vous et votre foyer ne vous demande rien.

Les versions publiées avant le passage à l'AGPL restent disponibles sous licence MIT.

## Quelle différence avec Home Assistant Assist ?

Ils ne font pas le même travail, et ils travaillent ensemble.

- **Assist** est la chaîne vocale propre à Home Assistant : satellites vocaux, apps
  compagnon, ses intentions. Pour les commandes simples des appareils (« éteins le
  salon »), il est instantané et local, et c'est là que ces commandes ont leur place.
- **Lineup** sert à ce qui demande de réfléchir au-delà de la maison : vos mails, votre
  agenda, vos fichiers, le web, un point du matin, des tâches qu'il lance à heure fixe, une
  discussion dans WhatsApp ou Telegram. Il joint Home Assistant par son API REST, ne voit
  que les domaines d'entités que vous exposez, et ses règles de sécurité (aucune action
  après avoir lu le contenu d'autrui sans votre accord, serrures et alarmes confirmées dans
  un message suivant) sont imposées par son code.

Pour utiliser les deux depuis un seul micro, Home Assistant passe une phrase à Lineup : une
phrase personnalisée avec un joker (« demande à l'agent … ») et un `intent_script` qui
appelle `/v1/ask` de Lineup par une `rest_command`, puis dit la réponse à voix haute. Tout
le reste continue d'aller aux intentions intégrées d'Assist. La configuration est dans
[integrations.md](../integrations.md#home-assistant-assist).

Attention : ce pont **n'a pas encore été essayé avec un vrai Home Assistant** depuis ce
dépôt. Il a été écrit d'après la documentation de Home Assistant et demande une version
récente (réponses de `rest_command`, `stop` avec une variable de réponse). Si vous
l'essayez, un ticket qui dit ce qui a marché est le bienvenu.

## Combien coûte le modèle ?

Cela dépend du fournisseur, du modèle et de l'usage que vous en faites : il n'y a donc pas
de chiffre unique, et le projet n'en publie aucun qu'il n'a pas mesuré. Ce qui fait la
facture :

- **Une clé d'API** (`ENGINE=api`, par défaut) : chaque demande est facturée par le
  fournisseur, au jeton. Une demande qui utilise des outils fait plusieurs appels au modèle
  (un par série d'outils), et un long contenu lu par un outil (un mail, une page) compte
  comme entrée.
- **Votre abonnement Claude** (`ENGINE=subscription`, Claude seulement) : les réponses sont
  écrites par Claude Code connecté à votre propre forfait Pro ou Max, dans les limites
  d'usage de ce forfait, que partagent vos propres sessions Claude Code. Par défaut, seule
  la discussion passe par le forfait (`SUBSCRIPTION_DISPLAYS=chat`) ; la voix et le point
  du matin restent sur l'API, où l'attente est plus courte. Si vous avez aussi une clé
  d'API, l'API prend le relais pour un fichier que vous envoyez, pendant une limite d'usage
  (pour une demi-heure) ou après une erreur (pour cinq minutes) ; sans clé, le forfait
  lit le fichier, et pendant une limite ou une erreur l'assistant dit qu'il ne peut pas
  répondre à ce tour. Les appels au modèle du serveur lui-même (une
  réponse de recherche web, la lecture d'un PDF scanné) passent aussi d'abord par le
  forfait. C'est Anthropic qui décide à quoi un forfait peut servir, et qui demande aux produits
  comme celui-ci d'utiliser une clé d'API : ne comptez pas sur le forfait seul, lisez ses
  conditions, et prenez une clé d'API pour tout ce que vous partagez avec d'autres.
  Détails : [subscription.md](subscription.md).
- **Un modèle local** (Ollama, LM Studio, llama.cpp…) : pas de facture par demande,
  seulement votre matériel et son électricité. Les petits modèles locaux appellent les
  outils moins sûrement que les grands modèles hébergés
  ([setup.md](setup.md#2-le-modèle)).

Les fonctions en option ajoutent leurs propres appels ou services : les pensées de la nuit,
ce que l'assistant apprend de vous et la revue de nuit, les tâches de code (Claude Code sur votre forfait, ou
Managed Agents sur l'API), la boîte à calcul (l'API d'Anthropic), les images générées
(Google ou OpenAI), les réponses à voix haute (ElevenLabs). Chacune reste éteinte tant que
vous ne l'allumez pas, et sa page dit ce qu'elle appelle.

## Qu'est-ce qui sort de mon serveur ?

Tout ce que Lineup garde (mémoire, journal, conversations, tâches, notes, les données du
hub) reste sur votre serveur. Le projet n'en détient rien : il ne fait tourner aucun serveur
qui voit vos conversations, et la seule chose qu'il fait tourner pour vous est le relais
des notifications push de l'app publiée, qui ne voit aucun texte (plus bas). Ce qui sort,
et seulement quand la fonction est allumée :

- **Le fournisseur du modèle** reçoit chaque conversation avec ce que les outils y ont
  renvoyé (un mail lu, une page, un événement d'agenda). Avec le moteur par abonnement,
  elle part chez Anthropic par Claude Code, dont la télémétrie est coupée. Avec un modèle
  local, rien ne sort.
- **Le service de cartes**, avec les noms de lieux allumés (`LOCATION_PLACE_NAMES=true`) :
  chaque position de votre téléphone en dehors de vos propres lieux part au serveur
  Nominatim de `NOMINATIM_URL` (celui, public, d'OpenStreetMap par défaut, ou un que vous
  faites tourner). Dans vos lieux, rien n'est envoyé ; éteint, rien n'est envoyé du tout
  ([location.md](location.md#noms-de-lieux)). Les temps de trajet envoient la destination
  au Nominatim et à l'OSRM d'OpenStreetMap.
- **Les push vers l'app Lineup.** Par le relais de l'éditeur (`HUB_PUSH=relay`, le choix
  par défaut sans votre propre clé APNs ; `HUB_PUSH=off` coupe les push), le relais ne
  reçoit qu'un jeton d'appareil, un texte générique (« Something new for you »), le genre
  d'événement, un nombre pour la pastille et une référence opaque ; l'app va chercher
  le vrai texte sur votre hub, si bien que le relais ne voit jamais un titre, un contenu ni
  un élément. Avec votre propre clé APNs (`HUB_PUSH=direct`), les push partent chez Apple
  avec leur texte, sauf là où un appareil masque les titres
  ([hub.md](hub.md#notifications-push)). Les push ntfy portent leur texte jusqu'au serveur
  ntfy que vous avez choisi.
- **Les services que vous connectez** (mail, agenda, espaces de stockage, Home Assistant,
  une messagerie, un connecteur) reçoivent ce que l'assistant leur demande, et une
  recherche web envoie sa requête.

L'agent n'envoie aucune télémétrie ni statistique de son propre chef. Le bilan d'usage des
apps Lineup (quels écrans vous utilisez, des noms et des comptes seulement) reste lui aussi
sur votre serveur, et vous pouvez le couper ([usage-analytics.md](usage-analytics.md)). La
liste complète, fonction par fonction : [deployment.md](../deployment.md#data-that-leaves-the-server).

## Quel matériel faut-il ?

Peu de chose, pour l'agent lui-même : un seul processus Python, le modèle tournant chez le
fournisseur.

- **Un petit serveur, un mini PC, un NAS, un VPS ou un Raspberry Pi 4 ou 5** (système
  64 bits) avec Docker suffit. Un Pi qui fait déjà tourner Home Assistant peut manquer de
  mémoire pour les deux.
- **Les parties en option pèsent plus** : le navigateur à distance environ 700 Mo de
  mémoire ; le modèle de reconnaissance vocale et le modèle d'embeddings de la base de
  connaissances environ 500 Mo de disque chacun ; Claude Code (le moteur par abonnement,
  les tâches de code) environ 400 Mo
  ([deployment.md](../deployment.md#where-to-run-it)).
- **Un modèle local** demande du matériel pour le modèle lui-même, en général une machine
  à part, plus puissante, qui fait tourner Ollama ou LM Studio et que l'agent joint par le
  réseau ([setup.md](setup.md#2-le-modèle)).
- Les images Docker de Lineup sont publiées toutes prêtes pour amd64 et arm64 à chaque
  version : rien n'est construit sur votre machine, sauf si vous le demandez
  ([deployment.md](../deployment.md#the-images)).

## Sur quelles plateformes ça tourne ?

- **Le serveur** : Linux avec Docker et le plugin Compose est la cible principale, en amd64
  ou arm64. Sans Docker, n'importe quel système avec Python 3.12 ou plus récent fait
  tourner l'agent lui-même, mais les parties qui sont des conteneurs (le navigateur à
  distance, la base de connaissances, les espaces de stockage, les tâches de code) sont à
  vous de les faire tourner ; le navigateur à distance demande Docker. En arm64, le
  navigateur à distance utilise une image Chromium, car Google ne compile Chrome que pour
  amd64 ([browser.md](../browser.md)). macOS convient pour l'essayer. Windows n'est ni couvert
  par la documentation ni testé, sauf pour le côté ordinateur du pont privé.
- **Pour lui parler** : les Raccourcis Siri, Home Assistant Assist, Google Home, Alexa, une
  discussion WhatsApp ou Telegram, les push ntfy, et n'importe quel client HTTP
  ([integrations.md](../integrations.md)).
- **L'app Lineup** : pour iPhone, iPad et Mac, gratuite
  [sur l'App Store](https://apps.apple.com/app/id6840442493), ou à construire vous-même
  depuis [apple/](../../apple). Sur tout autre appareil,
  le hub sert les mêmes écrans en app web à `/lineup/` ([lineup-web.md](lineup-web.md)).
