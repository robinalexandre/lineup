---
source: docs/siri-shortcut.md
source-sha256: 0f305f88aa7fda051391e8b995ab019bd233a771745a335de66647b87a89d89d
---

# Siri

| | |
|---|---|
| **Ce que ça fait** | Parler à l'assistant avec Siri sur un iPhone, un iPad, un Mac, un HomePod ou dans CarPlay ; le point du matin et une vérification « je pars » sous forme de Raccourcis. |
| **Ce qu'il vous faut** | L'app Lineup appairée avec le hub, sa discussion allumée ([hub-api.md §20](../hub-api.md#20-chat)). Sans l'app : l'agent joignable depuis le téléphone ([setup.md, étape 4](setup.md#4-joindre-lagent)) et un Raccourci (plus bas). |
| **Réglages** | Aucun du côté de l'agent ; `ASSISTANT_NAME` est le nom que dit l'app. En option, dans la compilation de l'app : `LINEUP_ASSISTANT_NAME`. |
| **Vérifier que ça marche** | « Dis Siri, demande à Lineup » → « Que veux-tu dire à <nom> ? » → votre demande → une réponse dite à voix haute, et l'échange dans la discussion de l'app. |
| **Vérifié** | L'action de l'app est testée contre l'imitation du hub (envoi, attente limitée, réponse, long échange, pas de réseau) et se compile pour iOS et macOS ; les phrases et le nom en synonyme n'ont pas été essayés avec Siri sur un appareil. Le widget Assistant n'a été ni compilé ni lancé là où il a été écrit (pas de Xcode). Le chemin par Raccourci plus bas n'a pas été essayé avec le vrai service : `scripts/build_shortcuts.py` a besoin de macOS, qui n'était pas sous la main. |

Siri ne peut pas transmettre de texte libre dans sa phrase de déclenchement, alors
l'échange se fait en deux temps :
« Dis Siri, demande à Lineup » → « Que veux-tu dire à <nom> ? » → votre demande → réponse
dite à voix haute.

## Avec l'app Lineup

L'app donne à Siri une action, **Envoyer un message à l'assistant**, avec des phrases
prêtes à l'emploi qui ne demandent aucun réglage : « Dis Siri, demande à Lineup », « Dis à
Lineup », « Message pour Lineup » ; en anglais « Ask Lineup », « Tell Lineup », « Message
for Lineup ». La même action se lance depuis l'app Raccourcis, Spotlight et le bouton
Action, sur l'iPhone, l'iPad et le Mac.

- Le message part dans la discussion de l'app, comme s'il y avait été tapé. Siri attend
  jusqu'à 20 secondes et lit la réponse ; une réponse plus longue arrive dans l'app, avec
  une notification.
- Les actions que l'assistant propose ne sont jamais approuvées à la voix. Siri dit
  combien attendent et propose d'ouvrir la discussion sur leur carte, où chacune se coche à
  la main.
- Depuis un appareil verrouillé, Siri ne fait qu'envoyer : il n'y dit jamais la réponse
  (« C'est envoyé, je te réponds dans Lineup »), qui arrive par la notification habituelle,
  et le hub ne laisse cet échange rien écrire sans votre geste dans l'app (`locked`,
  hub-api §20.3).
- La commande **Parler à <nom>** (centre de contrôle, écran verrouillé, bouton Action)
  ouvre la discussion avec un message vocal déjà en cours d'enregistrement.
- Le widget **Assistant** (écran d'accueil, écran verrouillé, bureau du Mac) montre le nom de
  l'assistant et deux boutons : **Question** ouvre la discussion, clavier ouvert ; **Vocal**
  l'ouvre avec un message vocal déjà en cours d'enregistrement. Apple ne laisse aucun widget
  saisir du texte ni utiliser le micro : les deux ouvrent donc l'app. Sur l'écran verrouillé,
  le widget rond pose une question, le rectangulaire a les deux boutons, et le téléphone se
  déverrouille d'abord.

**Dire le nom de l'assistant.** Apple ne laisse les phrases d'une app nommer que l'app
elle-même. Deux façons de contourner cela :

1. Dans la compilation de l'app, réglez `LINEUP_ASSISTANT_NAME` (dans
   `apple/Config/Signing.xcconfig`, ou dans l'environnement du workflow Xcode Cloud) : le
   nom devient pour Siri un synonyme de « Lineup », et « Dis Siri, demande à <nom> »
   marche. Il est fixé à la compilation.
2. Sans recompiler : dans l'app, le titre de la discussion (la fiche de l'assistant) › **Parler avec Siri**
   montre les étapes : dans l'app Raccourcis, un nouveau raccourci avec l'action *Envoyer
   un message à l'assistant*, nommé comme l'assistant ; ensuite « Dis Siri, <nom> » le
   lance. Aucune app ne peut créer ce raccourci à votre place.

## Sans l'app : un Raccourci qui appelle l'agent

La suite de cette page construit des Raccourcis qui appellent directement l'API de l'agent
(`/v1/ask`), pour un HomePod, CarPlay ou un téléphone sans l'app. Ils continuent de marcher
à côté de l'app.

## Des Raccourcis tout prêts (macOS)

```bash
python scripts/build_shortcuts.py --url https://agent.example.com --token "$AGENT_API_TOKEN" \
  --name "$ASSISTANT_NAME" --language en \
  --quick "My day=What's on my calendar today?" \
  --quick "Weather=Do I need an umbrella today?"
open shortcuts/*.shortcut
```

Cela construit le Raccourci principal (nommé d'après `--name`, qui est aussi la phrase
pour Siri), **Briefing**, **Recap** et un Raccourci par `--quick`, signés avec votre
identifiant Apple ; les ajouter sur le Mac les synchronise sur l'iPhone. `--language fr`
donne des invites et des demandes en français. Les fichiers contiennent le jeton : ne les
partagez pas. Les sections suivantes expliquent comment les construire à la main.

- Après chaque réponse, l'API ajoute `"follow_up": true`, sauf si vous avez clos la
  conversation (« non merci », « c'est tout »), et le Raccourci se relance avec la réponse
  en entrée : Siri la lit et écoute de nouveau, sans « Dis Siri ». Restez silencieux pour
  arrêter aussi.
- Les questions fréquentes ont leur propre Raccourci (`--quick`), pour les poser en une
  phrase.
- Briefing et Recap envoient chaque rappel en cours avec sa date d'échéance et
  `"display": "notification"` : l'agent écrit la réponse pour être lue (des chiffres, pas
  de questions) et le Raccourci l'affiche en notification au lieu de la dire, pour qu'on ne
  puisse pas la manquer.

## Construire le Raccourci (iPhone, app Raccourcis)

1. Nouveau raccourci, nommé comme votre assistant (le nom est la phrase pour Siri ;
   choisissez quelque chose de facile à dire).
2. **Demander une entrée** (*Ask for Input*) : type *Texte*, invite `Yes?`.
3. **Obtenir le contenu de l'URL** (*Get Contents of URL*)
   - URL : `https://agent.example.com/v1/ask`
   - Méthode : `POST`
   - En-têtes : `Authorization` = `Bearer <AGENT_API_TOKEN>`, `Content-Type` = `application/json`
   - Corps de la requête : *JSON*
     - `text` = *Entrée fournie*
     - `conversation_id` = `siri`
4. **Obtenir la valeur du dictionnaire** (*Get Dictionary Value*) : clé `actions` dans
   *Contenu de l'URL*.
5. **Répéter avec chaque élément** (*Repeat with Each*) de *Valeur du dictionnaire* (les
   actions de l'agent pour le téléphone) :
   - **Obtenir la valeur du dictionnaire** `type` dans *Élément répété*.
   - **Si** (*If*) *Valeur du dictionnaire* est `reminder` :
     - **Obtenir la valeur du dictionnaire** `title` dans *Élément répété*, puis `due` dans
       *Élément répété*.
     - **Si** `due` a une valeur : **Obtenir les dates de l'entrée** (*Get Dates from
       Input*) (*due*), puis **Ajouter un nouveau rappel** (*Add New Reminder*) avec le
       titre, *Me le rappeler* activé, alerte à *Dates*.
       **Sinon** : **Ajouter un nouveau rappel** avec le titre seulement.
   - Fin de Si.
6. **Obtenir la valeur du dictionnaire** : clé `reply` dans *Contenu de l'URL*.
7. **Afficher le résultat** (*Show Result*) : *Valeur du dictionnaire* (Siri la lit à voix
   haute).

Les rappels simples (« Dis Siri, rappelle-moi de… ») vont plus vite par Siri lui-même.
Les rappels de l'agent servent quand ils naissent d'une conversation (« rappelle-moi de
répondre au mail de Sam ce soir »).

## Le point du matin

Un deuxième Raccourci, **Briefing**, envoie les rappels en cours avec la demande. C'est la
méthode qui ne demande rien d'autre que l'iPhone ; avec une connexion iCloud, l'agent peut
aussi lire et modifier les Rappels Apple de lui-même, depuis n'importe quel client
([apple.md](apple.md)). À la main :

1. **Rechercher des rappels** (*Find Reminders*) où *N'est pas terminé*, triés par date
   d'échéance.
2. **Répéter avec chaque élément** : **Texte** : *Élément répété* (titre) `·` *Date
   d'échéance*.
3. **Combiner le texte** (*Combine Text*) : *Résultats de la répétition* avec *Retours à la
   ligne*.
4. **Texte** : `Open reminders (title · due):` suivi du *Texte combiné*.
5. **Obtenir le contenu de l'URL** comme plus haut, avec ce corps JSON :
   - `text` = `Give me the morning briefing`
   - `conversation_id` = `siri`
   - `context` = *Texte*
   - `display` = `notification`
6. La même boucle `actions` que dans le Raccourci principal, puis **Afficher la
   notification** (*Show Notification*) avec la réponse.

Ce que couvre le point du matin suit `BRIEF_SECTIONS` et `WEATHER_DETAIL`.

Pour le recevoir sans le demander : Raccourcis > Automatisation > **Quand mon alarme est
arrêtée** (*When my alarm is stopped*) > Exécuter *Briefing*, avec *Exécuter
immédiatement* activé.

## Le bilan du soir

Dupliquez **Briefing** en **Recap** et changez `text` en `Give me the evening recap`. Il
couvre ce qui reste ouvert aujourd'hui et ce qui arrive demain. Automatisation > **Heure
de la journée** (*Time of Day*) (par exemple 21:00) > Exécuter *Recap*.

## En partant de la maison

`python scripts/build_shortcuts.py ... --departure` construit aussi un Raccourci
**Leaving home**. Ensuite, sur l'iPhone : Raccourcis > Automatisation > **Départ**
(*Leave*) > l'adresse de votre maison, **À tout moment** (*Any Time*), **Exécuter
immédiatement** (*Run Immediately*, pas *Exécuter après confirmation*) > Exécuter le
raccourci *Leaving home*. À la main, le Raccourci est :

1. **Obtenir le contenu de l'URL**
   - URL : `https://agent.example.com/v1/departure`
   - Méthode : `POST`
   - En-tête : `Authorization` = `Bearer <AGENT_API_TOKEN>`
   - Corps de la requête : *JSON*, `conversation_id` = `siri`
2. **Obtenir la valeur du dictionnaire** : clé `reply` dans *Contenu de l'URL*.
3. **Si** *Valeur du dictionnaire* a une valeur : **Afficher la notification** avec elle.

L'agent vérifie les appareils configurés
([home-devices.md](home-devices.md#en-partant-de-la-maison)). Rien n'arrive quand tout est verrouillé
et éteint ; sinon, la notification liste ce qui est resté et ce que l'agent peut y faire.
Pour le faire faire : « Dis Siri, <nom de l'assistant> » → « Oui » (ou « Oui sauf 2 »). Les
deux Raccourcis utilisent la conversation `siri`, c'est ce qui les relie ; celle-ci est
gardée `CHAT_CONVERSATION_TTL_SECONDS` (12 heures), donc le oui peut attendre que vous
soyez garé.

## En quittant la voiture

Avec une voiture connectée configurée ([home-devices.md](home-devices.md#en-quittant-la-voiture)),
l'agent peut vérifier la voiture quand votre téléphone s'en détache. Ajoutez ces
automatisations personnelles sur l'iPhone, chacune en **Exécuter immédiatement** avec sa
notification coupée, chacune avec une seule action, **Obtenir le contenu de l'URL**
(Méthode `POST`, En-tête `Authorization` = `Bearer <AGENT_API_TOKEN>`, Corps de la requête
*JSON* avec `push` = `true` et `conversation_id` = `siri`, ou `deliver` = `chat`) :

- **CarPlay** > **Se déconnecte** : `https://agent.example.com/v1/car-left?link=carplay` ;
- **Bluetooth** > votre voiture > **Est déconnecté** : `.../v1/car-left?link=bluetooth` ;
- **CarPlay** > **Se connecte** : `.../v1/car-connected?link=carplay` ;
- **Bluetooth** > votre voiture > **Est connecté** : `.../v1/car-connected?link=bluetooth`.

L'un ou l'autre lien qui tombe compte (CarPlay filaire ou sans fil, ou Bluetooth seul) ;
les deux automatisations « se connecte » évitent qu'un téléphone qui est seulement passé
du Bluetooth à CarPlay compte comme un départ. Quelques minutes plus tard, la notification
dit ce qui est resté (rien quand la voiture est verrouillée et fermée) ; « Dis Siri, <nom
de l'assistant> » → « Oui » la verrouille.

## HomePod

- App Maison > Réglages du domicile > votre profil > activez **Requêtes personnelles**
  pour le HomePod.
- Le HomePod lance le Raccourci par votre iPhone, donc l'iPhone doit être à proximité et
  connecté.

## Confirmations

Les serrures, l'alarme et les volets demandent un oui dans une *deuxième* demande :

> « Dis Siri, Assistant » → « Verrouille la porte d'entrée » → « Voulez-vous que je verrouille la porte d'entrée ? »
> « Dis Siri, Assistant » → « Oui » → « C'est fait. »

C'est le même `conversation_id` (`siri`) qui relie les deux. Les conversations expirent
après `CONVERSATION_TTL_SECONDS` (5 minutes par défaut).

## Sécurité

Le jeton dans le Raccourci ouvre votre maison à qui le possède : ne partagez pas le
Raccourci tel quel (le partage inclut l'en-tête). Changez `AGENT_API_TOKEN` dans `.env`
s'il fuit.
