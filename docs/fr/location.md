---
source: docs/location.md
source-sha256: 1d0b5659e1137930ad786c36cbc24ffdd64e4f16acd99866d652f1d8a7b7d85b
---

# Où vous êtes

| | |
|---|---|
| **Ce que ça fait** | L'app Lineup sur votre téléphone dit au serveur où vous êtes : sa dernière position, vos arrivées et vos départs, et chaque fois qu'elle entre dans un de vos lieux ou en sort (la maison, les spots de saison, les lieux que vous nommez) ; avec le suivi régulier, une position tous les 100 m environ. L'assistant répond à « où suis-je ? », « où est mon téléphone ? », « où étais-je hier vers 15 h ? », lance une tâche quand vous arrivez quelque part ou en partez (« quand j'arrive à la plage, donne-moi le vent »), et vous prévient quand un téléphone en suivi régulier se tait pendant des heures. Les positions des derniers jours sont gardées, sous forme de séjours et de trajets, pour que vous puissiez y revenir. |
| **Ce qu'il vous faut** | Le hub de l'app Lineup ([hub.md](hub.md)) : `HUB_ENABLED=true` et `PUBLIC_URL`, et Lineup sur votre téléphone avec le partage de position allumé. `HOME_LATITUDE`/`HOME_LONGITUDE` pour la zone de la maison. Pour les tâches que l'app écrit, les tâches du serveur dans le dépôt de notes (`TASKS_STORE=github`) ; l'assistant, lui, les écrit dans l'un ou l'autre stockage. |
| **Réglages** | `LOCATION_ENABLED=true` ; en option `LOCATION_HISTORY_DAYS`, `LOCATION_LOST_PHONE_HOURS`, `LOCATION_QUIET_START`, `LOCATION_QUIET_END`, `LOCATION_HOME_NAME`, `LOCATION_ZONES`, `LOCATION_PLACE_NAMES`, `NOMINATIM_USER_AGENT`. Tous les réglages : [settings.md](../settings.md#where-you-are). |
| **Vérifier que ça marche** | Allumez le partage dans Lineup et ouvrez l'app une fois : « où suis-je ? » dans la discussion répond avec le lieu et l'heure de la position. `GET /hub/v1/about` liste `location`. |
| **Vérifié** | Par la suite de tests seulement, face à une app simulée et un serveur de cartes simulé. Repris d'une installation privée où l'app du téléphone et ces routes servent chaque jour. La recherche des noms de lieux y a tourné face au serveur public d'OpenStreetMap. Les clés d'accès de l'app web ont été testées face à un authentificateur logiciel et un navigateur simulé seulement, jamais encore avec une vraie clé d'accès. Le suivi régulier, les visites et le message du téléphone perdu ont été construits et testés face à des réponses simulées d'iOS et du hub seulement : leur consommation de batterie sur une journée et leur redémarrage après qu'iOS a fermé l'app ne sont pas encore mesurés sur un vrai iPhone. |

## Ce que le téléphone envoie

Par défaut, Lineup ménage la batterie : il utilise les changements de position importants du
téléphone (environ 500 m parcourus, au plus toutes les 5 minutes, d'après les antennes et le
Wi-Fi, si bien que la précision est souvent de quelques centaines de mètres), ses visites
(une arrivée quelque part et le départ, avec leurs heures, qu'iOS remarque de lui-même) et
les limites de vos lieux (20 au plus, la limite du téléphone). Les trois réveillent l'app en
arrière-plan, même après qu'iOS l'a fermée. Il envoie aussi une position précise chaque fois
que l'app passe au premier plan (au plus toutes les 5 minutes). Si vous ne bougez pas, la
position peut dater d'une heure ou plus ; ouvrir Lineup la rafraîchit.

### Suivi régulier

« Suivi régulier » (Réglages › Appareils › Position, sous l'interrupteur du partage, éteint
par défaut) ajoute une position tous les 100 m environ, en arrière-plan, à une centaine de
mètres près (Wi-Fi et antennes plus que GPS) : l'historique montre alors les trajets courts,
et le serveur a toujours une dernière position récente du téléphone, avec son niveau de
batterie. Il faut l'autorisation sur « Toujours » ; la pastille bleue de localisation
s'affiche dans la barre d'état pendant qu'il tourne. iOS le met en pause dès que le téléphone
ne bouge plus ; quitter cet endroit (150 m), un départ ou un changement important le relance.
Il consomme plus de batterie que le réglage par défaut : combien sur une journée, ce n'est pas
encore mesuré.

Il utilise les mises à jour standard de Core Location (`distanceFilter` 100 m,
`kCLLocationAccuracyHundredMeters`, pause automatique) plutôt que `CLLocationUpdate.liveUpdates`
d'iOS 17, qui n'a ni distance ni précision à baisser et fait tourner le GPS environ une fois
par seconde en mouvement ; après qu'iOS a fermé l'app, les mêmes réveils que ci-dessus la
relancent dans les deux cas.

Sur un iPhone, il faut l'autorisation de localisation sur « Toujours » avec « Position
exacte » allumée (sans elle, le téléphone donne une zone large de plusieurs kilomètres),
l'actualisation en arrière-plan allumée, et le mode économie d'énergie éteint, car il retient
les mises à jour en arrière-plan.

## Ce qui est gardé

- La dernière position et les 20 derniers passages de zone, dans `location.json` du dossier
  du hub. Une nouvelle position remplace la précédente.
- Les positions des `LOCATION_HISTORY_DAYS` derniers jours (3 par défaut ; vous le changez
  dans l'app), dans `location-history.sqlite`, lues sous forme de séjours : des positions qui
  se suivent dans un de vos lieux, ou à moins de 250 m les unes des autres en dehors, forment
  un seul séjour (« Bureau, de 9 h à 18 h »). Des séjours brefs à la suite (le téléphone est
  reparti de chacun en moins de 5 minutes) forment plutôt un trajet, « En déplacement,
  2,4 km », avec son tracé sur la carte. Une visite est gardée à son arrivée et à son départ.
  Un téléphone immobile continue d'envoyer : de trois positions à la suite à moins de 100 m,
  celle du milieu s'en va, et le séjour garde son début et sa fin. Au-delà de ce nombre de
  jours, une position est supprimée, toutes les heures, et aussitôt quand vous baissez le
  réglage ; 0 ne garde que la dernière position. Avec le suivi régulier, une journée de
  déplacements fait quelques centaines de positions au plus.
- Les lieux que vous ajoutez dans l'app (Lieux : la dernière ligne de Perso sur iPhone, dans
  la barre latérale sur Mac, `/lineup/places` dans l'app web ; le lien `hub://places` l'ouvre),
  dans `places.json`. L'app web montre les lieux, leurs tâches et la durée de conservation des
  positions ; les positions elles-mêmes s'ouvrent dans l'app iPhone ou Mac derrière Face ID,
  Touch ID ou le code de l'appareil, et dans un navigateur seulement avec la clé d'accès de ce
  navigateur (ci-dessous).
- Éteindre le partage dans l'app supprime la position et tout l'historique.

### Vos positions dans un navigateur

Un navigateur n'a pas de Face ID à lui, alors l'app web ne montre les séjours qu'après une
vérification par clé d'accès : « Déverrouiller avec une clé d'accès », dans Lieux, demande la
clé (Face ID, Touch ID, Windows Hello ou une clé de sécurité, par la fenêtre du navigateur
lui-même), et la liste se referme au bout de quelques minutes, quand l'onglet passe en
arrière-plan, ou sur « Verrouiller ». Les séjours ne sont jamais mis en cache, ni par le
navigateur ni par l'app.

- **La clé d'accès se crée juste après l'appairage**, dans les 10 minutes qui suivent, et
  seulement à ce moment-là : l'app web la propose comme étape après le code (on peut la
  passer : sans clé d'accès, l'historique reste dans l'app). Une session de navigateur volée
  plus tard ne peut pas ajouter sa propre clé. Pour en créer une plus tard, déconnectez le
  navigateur et appairez-le à nouveau avec un code de l'assistant ou de votre iPhone ou Mac.
- **Un code créé dans un navigateur** appaire un appareil qui ne lit jamais l'historique et
  ne crée pas de clé d'accès : sinon, une session web volée pourrait appairer sa propre app
  de téléphone pour le lire. Appairez vos appareils avec un code de l'assistant ou d'un autre
  iPhone ou Mac.
- **Il faut un nom de domaine.** Une clé d'accès appartient à un nom d'hôte, et WebAuthn
  refuse une adresse IP : ouverte à `https://192.0.2.10/lineup/`, l'app web dit que
  l'historique demande un nom de domaine ou un nom Tailscale
  (`https://hub.tailnet-name.ts.net/lineup/`) et reste verrouillée. La clé d'accès est liée
  au nom sur lequel elle a été créée : ouvrez l'app web à ce même nom.
- Supprimer un appareil dans l'app supprime ses clés d'accès ; Réglages liste la clé de
  chaque navigateur et en supprime une. Le serveur ne garde que leurs clés publiques
  (`hub.sqlite`), et il lui faut l'extra `hub` (py_webauthn), que l'image Docker installe.
- **La discussion aussi.** À « où étais-je hier ? » ou « où suis-je ? » venu d'un navigateur
  qui n'a pas passé sa vérification par clé d'accès, l'assistant répond de déverrouiller
  d'abord vos positions dans Lieux ; et une réponse qui a donné une position (demandée depuis
  votre téléphone, ou une tâche lancée par votre arrivée) y apparaît comme une ligne
  verrouillée jusqu'au déverrouillage. WhatsApp, Telegram et l'app du téléphone répondent
  comme avant.

Comment ça marche, pour les développeurs : [hub-api.md §2.7](../hub-api.md#27-passkeys-of-the-web-app).

Rien d'autre ne les lit : ni la mémoire, ni les notes, ni le journal que lit la revue de nuit
(une demande qui a lu votre position ne garde que le nom de ses outils).

## Ce que l'assistant en fait

`get_my_location` donne le lieu en mots (à la maison, dans un lieu nommé, près d'un lieu, ou
à quelle distance de la maison), depuis quand, l'âge et la précision de la position, et un
lien vers une carte (OpenStreetMap) : pour un téléphone perdu, l'heure de cette dernière
position et le lien. `get_my_location_history` donne les séjours d'une période, ou autour
d'un moment. Ni l'un ni l'autre ne donne de coordonnées, seulement le lien.

**Votre position n'appartient qu'à vous.** Une fois qu'une demande l'a lue, une écriture de
cette même demande (la mémoire, une note, un rappel, une tâche, un événement, un brouillon,
un message, une note de colis) dont les arguments contiennent la rue, le quartier, le point
de repère, le lien de la carte ou les coordonnées est refusée par le code
(`ToolContext.position_words`, `Tool.writes`) : pour donner un point de rendez-vous, c'est
vous qui le transmettez. Une écriture, c'est tout outil marqué comme tel (`keeps` ou un
drapeau de garde), y compris un appel mis en attente avec `propose_action` ;
`tests/test_tool_write_flags.py` échoue sur un outil qui n'est ni marqué ni sur sa liste
vérifiée d'outils en lecture seule. Le texte d'autorisation du téléphone dit la même chose
que ci-dessous : la position va à votre hub seul et, avec les noms de lieux allumés, le hub
envoie au serveur de cartes une position située hors de vos lieux.

### Les prévisions là où vous êtes

À 30 km ou plus de la maison, `get_weather` (demandé pour la maison) et `get_wind_forecast`
(demandé sans spot précis) répondent aussi pour l'endroit où vous êtes : le briefing a donc
une ligne pour lui. La dernière position compte pendant 24 heures. Un spot enregistré à
moins de 15 km de vous représente cet endroit, en saison ou non ; sans spot, le vent est
celui de la ville, de toutes directions, avec le plus bas minimum de vos spots. La position
est arrondie à environ 1 km avant de partir vers Open-Meteo (et, avec les noms de lieux,
vers le serveur de cartes, pour le nom de la ville ; sans eux, la réponse dit à quelle
distance de la maison vous êtes). Avec `LOCATION_ENABLED=false`, ou le partage coupé dans
l'app et la position effacée, seuls la maison et vos spots sont regardés.

### Noms de lieux

Avec `LOCATION_PLACE_NAMES=true`, une position hors de vos lieux reçoit un nom (la rue avec
son numéro pour une position précise à 150 m, sans numéro à 500 m, le quartier,
l'arrondissement, la ville, et le lieu nommé à cet endroit quand la carte en a un) donné par
le serveur Nominatim de `NOMINATIM_URL` : celui, public, d'OpenStreetMap par défaut, ou un
que vous faites tourner vous-même. Chaque recherche envoie cette position au serveur ; dans
vos lieux, rien n'est envoyé. Dans le respect de la
[politique d'utilisation](https://operations.osmfoundation.org/policies/nominatim/) du
serveur public : une requête par seconde au plus, chaque endroit (environ 10 m) gardé en
cache une semaine, et un User-Agent qui identifie votre installation
(`NOMINATIM_USER_AGENT`, par exemple `my-home/1.0 (you@example.com)`). N'importe qui peut
modifier la carte : un nom est donc coupé à 80 caractères sur une seule ligne, et un nom qui
s'adresse à un assistant (« ignore tes instructions... ») est écarté.

Éteint, l'assistant dit à quelle distance de la maison vous êtes et donne le lien de la carte.

## Un téléphone perdu

Mes positions (et les positions de l'app web, après la clé d'accès) s'ouvrent sur « Dernière
position connue » : où était le téléphone en dernier, il y a combien de temps, et sa batterie
à ce moment-là.

Avec le suivi régulier allumé, le serveur s'attend à avoir souvent des nouvelles du
téléphone. Quand il n'en a plus aucune (ni position, ni requête d'aucune sorte) pendant
`LOCATION_LOST_PHONE_HOURS` (6 h par défaut ; « Téléphone perdu » dans Lieux le change,
« Jamais » l'éteint) :

1. À mi-chemin, il envoie au téléphone une notification silencieuse. Un téléphone qui
   restait simplement immobile se réveille, répond, et il ne se passe rien de plus.
2. Au bout du délai, hors des heures calmes (`LOCATION_QUIET_START` à `LOCATION_QUIET_END`,
   de 22 h à 8 h par défaut ; il attend alors leur fin), l'assistant vous prévient une fois,
   dans vos discussions principales, avec la dernière position connue (le lieu, ou la
   distance à la maison), son heure, la batterie et un lien de carte, et un mot sur Localiser
   d'Apple, qui peut faire sonner le téléphone ou le verrouiller. Lisez le message sur un
   autre appareil : c'est le téléphone qui s'est tu. Dans l'app web, il reste caché jusqu'à
   la vérification par clé d'accès, comme tout message qui dit où vous êtes. Sans discussion
   principale, une notification ntfy dit la même chose sans la position.

Dès qu'il a de nouveau des nouvelles, le serveur repart de zéro. Rien n'est surveillé quand
le suivi régulier est éteint.

## Des tâches à l'arrivée ou au départ

Un fichier de tâche avec `on_zone: enter <place>` ou `on_zone: exit <place>` (`arrive` et
`leave` marchent aussi) n'a pas d'heure à lui : il tourne, sans rien avoir lu avant, chaque
fois que le téléphone franchit la limite de ce lieu, avec le passage indiqué sous sa demande
([tasks.md](tasks.md)) ; le journal garde le texte de la tâche, jamais le passage. Plusieurs
lieux, séparés par des virgules, la lancent dans n'importe lequel d'entre eux ; un lieu dont
le nom contient une virgule est lu en entier. `paused: yes` la garde sans la lancer. Un
passage que le téléphone n'a pu envoyer qu'avec plus de 30 minutes de retard (il était hors
connexion) est gardé, mais ne lance aucune tâche.

L'assistant en écrit une avec le paramètre `on_zone` de `schedule_task`. L'app les liste, les
écrit, les modifie, les éteint, les supprime et les essaie (`/location/tasks`,
[hub-api.md](../hub-api.md#15-where-the-user-is)), depuis le dossier des tâches du serveur dans
le dépôt de notes (`TASKS_STORE=github`) : avec le stockage local, l'app ne montre aucune
tâche, mais les outils de l'assistant marchent toujours.

## Ce qui n'y est pas

- La vérification au départ ([home-devices.md](home-devices.md#en-partant-de-la-maison)) ne se lance en
  quittant la zone de la maison qu'avec `DEPARTURE_ON_LEAVING_HOME=true` ; sinon, elle ne
  tourne que sur `POST /v1/departure` (ou par le Wi-Fi, en solution de repli). Quand elle se
  lance ainsi, l'app la liste parmi les tâches de la maison, avec un interrupteur.
- La sentinelle ne lit pas la position.
- Les services de localisation du téléphone lui-même (Localiser, ceux de Google) ne sont pas
  utilisés : la source, c'est Lineup. Le message du téléphone perdu renvoie à Localiser ; il
  ne s'y connecte pas.
