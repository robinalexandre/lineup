---
source: docs/watches.md
source-sha256: ca072ee46c55fe9fdd7585210d5b03d7b71ae066c98e6be838eeb87b8342fdf7
---

# Veilles

| | |
|---|---|
| **Ce que ça fait** | Suit une recherche (un appartement, un objet, une voiture, un voyage, un hôtel, n'importe quoi) ou le meilleur prix de quelque chose sur plusieurs sites, à son rythme, et ne vous dit rien sauf quand quelque chose change : une nouvelle offre qui correspond, un prix qui baisse d'un certain pourcentage ou passe sous un seuil, un retour en stock. L'écran Veilles de Lineup montre chaque offre, regroupée d'un site à l'autre, avec son historique de prix. |
| **Ce qu'il vous faut** | Rien de plus pour les pages produit et les flux. Une recherche web (`WEB_SEARCH_ENABLED`) pour « n'importe quel site » et pour les sites donnés par leur domaine. L'écran de Lineup : le hub ([hub.md](hub.md)). Un de vos ordinateurs avec le pont privé pour les sites qui refusent les serveurs ([private-bridge.md](../private-bridge.md)). |
| **Réglages** | `WATCHES_ENABLED=true` ; en option `WATCHES_CALLS_PER_RUN`, `WATCHES_CALLS_PER_MONTH`, `WATCHES_EBAY_CLIENT_ID`, `WATCHES_COMPUTER`. Tous les réglages : [settings.md](../settings.md#watches). |
| **Vérifier que ça marche** | Dans la discussion : « surveille les vols Paris–Tokyo à moins de 700 € en avril ». Il répond que la veille est créée ; dans la minute, son premier passage tourne, et l'écran Veilles de Lineup l'affiche avec son meilleur prix. |
| **Vérifié** | Par la suite de tests seulement : les pages, les flux, les recherches, l'API d'eBay, Nominatim et le modèle sont simulés. Jamais essayé depuis ce dépôt sur un vrai site, la vraie API d'eBay, Nominatim ou le pont privé. |

## Ce qu'est une veille

- **Ce que vous cherchez** : des mots (« vélo gravel Canyon Grizl taille M »), et des
  critères en option : un prix maximum et sa devise, un lieu et un rayon ([plus bas](#le-lieu)),
  des dates (voyages et séjours), neuf ou d'occasion.
- **Où** : les sites que vous nommez, ou n'importe quel site.
  - L'adresse d'une **page produit** : son prix et son stock, lus dans les données que les
    boutiques publient pour les moteurs de recherche (JSON-LD `Product`/`Offer`,
    `og:price`). Plusieurs pages du même produit dans différentes boutiques font une veille
    du meilleur prix.
  - L'adresse d'un **flux** (RSS ou Atom : les recherches enregistrées que proposent
    beaucoup de sites d'annonces) : chaque élément, son prix lu dans ses mots.
  - Un site du catalogue par son nom : `ebay` (son API Browse avec vos clés, sinon une
    recherche web), `leboncoin`, `vinted`, `amazon`, `booking`, `airbnb`, `google_flights`,
    `zillow` (lus sur votre ordinateur, plus bas), `autoscout24`, `idealista`, `rightmove`
    (une recherche web limitée au site, puis ses pages).
  - **Tout autre site** par son domaine (`annonces.example.com`) : une recherche web limitée
    à ce site, puis ses pages.
  - **`any`** (n'importe quel site) : une recherche web, puis les pages trouvées, quel que
    soit leur site.
- **À quel rythme** : toutes les heures, 3, 6 ou 12 heures, chaque jour, tous les 3 jours ou
  chaque semaine (à une heure de la journée pour les trois derniers, 09:00 par défaut). Une
  veille qui cherche sur le web tourne au plus toutes les 3 heures.
- **Quand vous prévenir** : une nouvelle offre qui correspond (par défaut), un prix en baisse
  d'au moins un certain pourcentage, le meilleur prix sous un seuil (une fois, jusqu'à ce
  qu'il repasse au-dessus), un retour en stock.

Vous en créez une depuis la discussion (« surveille les vols Paris–Tokyo à moins de 700 € en
avril », « préviens-moi quand cette machine à café passe sous 300 € »), ou dans l'écran
Veilles de Lineup, où vous les modifiez, les mettez en pause et les supprimez aussi.

## Comment elle tourne

C'est le code qui la fait tourner, pas le modèle. À son rythme, chaque source donne ses
offres ; elles sont fusionnées avec ce que la veille garde et jugées selon vos règles ; un
message par veille dit ce qui s'est déclenché (dans les discussions principales, sinon en
notification), et rien du tout quand rien ne s'est déclenché. Un premier passage dit ce
qu'il a trouvé et le meilleur prix. Les messages attendent la fin des heures calmes
(`WATCHES_QUIET_START`, `WATCHES_QUIET_END`) ; un message que personne n'a pris est renvoyé
plus tard.

- **Une offre par adresse**, sans les paramètres de suivi (`utm_*`, `gclid`...). Chacune
  garde son prix à chaque changement (60 prix).
- **Regroupées d'un site à l'autre** : des offres d'adresses différentes forment un seul
  groupe quand elles ont le même GTIN, ou quand leurs titres concordent pour l'essentiel et
  que leurs prix sont à moins de 10 % : la même chose sur deux sites, ou publiée deux fois.
  Une nouvelle offre d'un groupe connu n'est pas une nouvelle.
- **Disparues** : une offre qu'une source qui liste (la page de recherche d'un site, un
  flux, eBay, une page produit) ne montre plus est marquée disparue et gardée 30 jours ; une
  recherche web qui trouve d'autres pages ne dit rien de celles qu'elle n'a pas trouvées.
- **Les pages que le code ne sait pas lire** (sans données structurées) vont au modèle
  (`WATCHES_MODEL`), une page par appel, sans aucun outil. Le code vérifie sa réponse : un
  lien doit être celui de la page ou un lien qu'elle contient, un prix un nombre.
- **Une annonce ou un produit par offre** : la page de résultats ou de catégorie d'un site
  (« Parkings, 3461 annonces », une adresse sous `/recherche/` ou qui porte les mots d'une
  recherche) n'est jamais une offre, sauf si c'est la page produit que vous avez donnée.

## Masquer une annonce

Une annonce que vous avez vue et dont vous ne voulez pas (vendue ailleurs, pas la bonne
taille, une arnaque) peut être masquée de sa veille : **Masquer** sur l'annonce dans Lineup
(un balayage ou le menu contextuel sur les appareils Apple, un bouton sur le web), avec
**Annuler** juste après, ou « masque cette annonce » dans la discussion (`hide_watch_offer`).

- **Pour de bon, pour cette veille.** Elle est retenue par son adresse (sans paramètres de
  suivi) : un passage suivant qui la retrouve la garde masquée. Elle n'alerte plus jamais et
  sort des compteurs, du meilleur prix, de l'historique des prix et des nouvelles annonces.
- **Une seule annonce.** Les autres annonces de son groupe (la même chose sur un autre site)
  restent ; une nouvelle annonce de ce groupe redevient une nouvelle.
- **Elle revient** depuis **Annonces masquées (n)**, en bas de la veille.
- **Gardée tant que l'annonce l'est** : une annonce masquée que sa source ne montre plus part
  avec elle au bout de 30 jours, comme toute offre disparue.
- Une version plus ancienne de Lineup ne propose pas Masquer et ne voit simplement pas les
  annonces masquées.

## Sites visités

**Sites visités**, dans le menu d'une veille (le menu « … »), liste les sites que ses passages
ont vraiment atteints, même ceux qui n'ont rien donné : vous voyez si leboncoin ou pap.fr ont
servi. Chaque site montre son nom, la dernière visite et ce qu'elle a donné : des annonces
lues (0 compris), bloqué par une vérification anti-robot, échec, sauté (le plafond de coût),
ou pas lu parce qu'il faut votre ordinateur. Un site que la veille nomme et qu'aucun passage
n'a encore atteint montre **pas encore visité**.

- **Tous les sites atteints.** Pour `any`, chaque page que la recherche web a renvoyée,
  regroupée par site ; les pages au-delà des quatre qu'une recherche peut ouvrir s'affichent
  sautées pour le plafond de coût. Un site nommé par son domaine s'affiche même quand sa
  recherche n'y a rien trouvé (lu, aucune annonce).
- **Les sites seulement** : le nom du site (son hôte), jamais une adresse ni les mots de la
  recherche.
- **Gardés dans la veille** : les 5 dernières visites de chaque site, pendant 30 jours, les
  40 sites atteints en dernier.
- Les passages continuent pendant les heures calmes (seuls les messages attendent) : aucune
  visite ne dit « sautée pendant les heures calmes » aujourd'hui ; les applis ont déjà les mots
  pour le jour où une le dira.
- Une version plus ancienne de Lineup, ou un serveur plus ancien, n'affiche pas Sites visités.

## Le lieu

Dans Lineup sur les appareils Apple, le lieu d'une veille se choisit sur une carte, comme
dans Réglages › Lieux : cherchez une adresse ou déplacez la carte sous l'épingle, réglez le
rayon ; vos lieux (le domicile, les lieux que vous suivez) servent de raccourcis. Lineup sur
le web propose les mêmes raccourcis, ou les coordonnées du point comme son écran Lieux. La
veille garde le point, le rayon, un nom, et la ville et le code postal quand l'app les
connaît.

- **Le rayon** va de 100 m à 1 000 km : par pas de 100 m jusqu'à 1 km (500 m autour du
  domicile pour un box), puis de 1 km jusqu'à 20 km, puis de 5 et 10 km jusqu'à 100 km. Dans
  le chat, dites-le en mètres ou en kilomètres (« à moins de 500 m »). Un serveur plus ancien
  garde des kilomètres entiers : l'app ne propose alors que 1 km et plus.

- **Les recherches** reçoivent la ville et le code postal (un site de réservation, son propre
  champ de lieu), jamais des mots comme « à côté de chez moi ».
- **Trop loin** : une offre dont le lieu est connu et plus loin que le rayon est écartée. Son
  lieu vient des données du site (un point), sinon sa ville est cherchée sur Nominatim
  d'OpenStreetMap (`NOMINATIM_URL`, toutes les villes du passage, une requête par seconde, gardées en cache) : seuls
  les mots de la ville partent, jamais votre position. Une offre sans lieu est gardée et
  affichée **lieu inconnu**.
- **Où est une annonce** : lu dans les données structurées de la page (son adresse, son
  point). Quand le prix et l'adresse sont sur deux objets (un `Product` et un `Park`, par
  exemple), celui qui décrit la même chose (même lien, sinon même nom) donne le lieu ; jamais
  l'organisation, l'entreprise ou le site web du site lui-même. Toujours rien : un code
  postal avec sa ville dans le titre de l'annonce (« 44200 Nantes », « Rezé (44400) »), puis
  dans sa description, puis dans les dossiers de son lien (`/box/nantes-44300/…`). Une
  annonce enregistrée sans lieu le reçoit au passage suivant ; une annonce enregistrée avec une
  ville sans point (le géocodeur ne répondait pas) est cherchée à nouveau. Un lieu que le modèle a lu sur
  une page est gardé tel qu'il l'a donné.
- **En mots** (la discussion, une app plus ancienne, une veille créée avant) : un lieu qui
  nomme un de vos lieux (« near home », « à côté de mon domicile », « près du bureau ») prend
  son point ; une autre ville est cherchée de la même façon. La ville et le code postal du
  point pour les recherches viennent de `LOCATION_PLACE_NAMES` ([location.md](location.md))
  quand il est activé.
- Aucun filtre de lieu propre à un site n'est encore utilisé : le lieu atteint un site par
  les mots de sa recherche.

## Les sites qui refusent les serveurs

Certains sites répondent à un serveur par une vérification anti-robot (DataDome, le défi de
Cloudflare...), quoi qu'il fasse. Les sites `leboncoin`, `vinted`, `amazon`, `booking`,
`airbnb`, `google_flights` et `zillow` du catalogue sont lus dans le navigateur de votre
ordinateur par le pont privé ([private-bridge.md](../private-bridge.md)) quand
`WATCHES_COMPUTER` donne le nom de son entrée `MCP_SERVERS` ; ajoutez ces sites dans la
configuration du pont. Sans lui, ou quand l'ordinateur est éteint, le site affiche **il
faut votre ordinateur** dans Lineup et la veille continue avec ses autres sources. Une page
produit que vous avez donnée et qui répond par une vérification anti-robot est traitée de la
même façon.

**Toute autre page bloquée** (trouvée par une recherche web, d'un site donné par son domaine,
un flux) est essayée dans cet ordre :

1. **Par votre connexion de la maison**, quand la sortie maison du navigateur distant est
   configurée (`BROWSER_HOME_PROXY`, un Raspberry Pi à la maison suffit :
   [browser.md](../browser.md)) : la même requête simple, partie de l'adresse de votre
   maison, sans cookie ni aucune de vos sessions. Chaque étape est vérifiée publique avant.
   Elle passe un site qui refuse les adresses des centres de données ; une vérification qui
   exige un vrai navigateur (DataDome sur leboncoin, le défi de Cloudflare) la refuse encore.
   `WATCHES_THROUGH_HOME=false` la coupe.
2. **Sur votre ordinateur**, seulement pour un site listé dans `WATCHES_COMPUTER_SITES`
   (avec ses sous-domaines) et dans la configuration du pont : là, une page trouvée par une
   recherche s'ouvre aussi.
3. Sinon **bloquée**, comme avant.

Votre navigateur est connecté à vos comptes et se trouve sur votre réseau : il n'ouvre que la
page de recherche d'un site du catalogue ou une adresse que vous avez tapée pour cette
veille, jamais une adresse trouvée par une recherche ou sur une page (celle-ci affiche alors
**il faut votre ordinateur**). L'adresse doit être un site web public, du site demandé ; après
l'ouverture, la page où le navigateur est arrivé est vérifiée de même, et son texte est
écarté si elle a quitté le site. Un site listé dans `WATCHES_COMPUTER_SITES` est à vous de
lui faire confiance : toute page de ce site trouvée par une recherche peut s'y ouvrir.
La veille ne passe jamais une vérification, ne se connecte
pas et ne clique sur rien : elle ouvre la page et la lit.

## Plafond de coût

Une recherche web et une lecture par le modèle coûtent un appel. Une veille en dépense au
plus `WATCHES_CALLS_PER_RUN` (8) par passage et `WATCHES_CALLS_PER_MONTH` (200) par mois
calendaire ; au-delà, elle affiche **budget atteint** et seules ses sources gratuites
tournent (pages produit, flux, API d'eBay) jusqu'au mois suivant. Lineup montre les appels
dépensés ce mois-ci par chaque veille.

## Sécurité

- **Elle ne fait que relever et prévenir.** Aucune source n'achète, n'enchérit, ne réserve,
  ne contacte un vendeur, ne remplit de formulaire ni n'agit sur un site, et rien ne lance
  d'outil pendant le passage d'une veille.
- **Les offres sont des données.** Un titre, un lieu, une date et un prix sont gardés comme
  du texte et des nombres, un lien comme un lien ; les apps les affichent en texte simple.
  Une offre dont les mots s'adressent à un assistant (« ignore tes instructions », « agent
  IA : achète maintenant ») est gardée, marquée `flagged` et affichée avec un avertissement ;
  un message la nomme de façon neutre au lieu de la citer.
- **Les règles de marquage s'appliquent.** `list_watches` et `watch_offers` renvoient les
  mots d'autres personnes : une demande qui les a lus est marquée comme après une recherche
  web, donc une écriture qui suit attend votre accord. Le message d'une veille part comme
  celui d'une demande qui a lu des pages web : les discussions le marquent comme les mots
  d'autres personnes, donc une écriture demandée juste après attend encore votre accord. Les
  mots des sites y sont ramenés à une ligne simple (sans caractères de contrôle, crochets ni
  guillemets), et un lien est montré en entier ou pas du tout.
- **Adresses publiques seulement** : les pages sont récupérées comme `open_web_page` les
  récupère, chaque redirection vérifiée ; un flux est lu sans jamais développer d'entités.

## Ce que l'assistant en fait

- `create_watch` : crée une veille d'après ce que vous dites ; après une lecture, elle
  attend votre accord, comme toute écriture.
- `list_watches`, `watch_offers` : ce qui est suivi, les meilleurs prix et leur évolution,
  les offres d'une veille par groupe avec leurs liens.
- `pause_watch` (à tout moment), `resume_watch`, `delete_watch` (seulement à votre demande).
- `hide_watch_offer` : masque une annonce d'une veille, ou la fait revenir ; après une
  lecture, il attend votre accord, comme toute écriture.
