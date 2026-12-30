---
source: docs/drives.md
source-sha256: 42c78a913e65d75caf75afcad472123ef12862fe2ce3d83e34de371032326679
---

# Espaces de stockage

| | |
|---|---|
| **Ce que ça fait** | Parcourt, fouille (par nom et par contenu), lit et range les documents de vos espaces de stockage, plusieurs à la fois. Il ne remplace jamais un fichier et garde une copie de ce qu'il supprime. |
| **Ce qu'il vous faut** | Docker, le conteneur annexe rclone (`compose/drive.yml`), et une connexion par espace : Google Drive, iCloud Drive, OneDrive, Dropbox, un NAS, S3 et tout ce que rclone sait joindre. |
| **Réglages** | `DRIVES`, `DRIVE_PASSWORD` (`DRIVE_URL` est fixé par le fichier Compose) ; la rubrique `drives` de l'assistant d'installation. Tous les réglages : [plus bas](#réglages). |
| **Vérifier que ça marche** | `scripts/dc ps` montre `drive` en marche et le journal de démarrage liste les outils de stockage ; demandez « qu'y a-t-il dans mon dossier Documents ? ». |
| **Vérifié** | Essayé sur le vrai service : iCloud Drive seulement, sauf sa connexion renouvelée depuis la discussion (le vrai rclone, un Apple simulé). Pas essayé : tous les autres services, plusieurs espaces à la fois et les copies d'un espace à l'autre (un rclone simulé seulement) ([plus bas](#ce-qui-a-été-testé)). |

L'assistant peut travailler avec les fichiers que vous gardez dans un espace de stockage :
Google Drive, iCloud Drive, OneDrive, Dropbox, un NAS, un bucket. Il passe par
[rclone](https://rclone.org), qui parle à quelque soixante-dix services de stockage avec
une seule API, et qui tourne dans un conteneur annexe à côté de l'agent. Vous pouvez
configurer plusieurs espaces à la fois ; chacun a un nom court dont l'assistant se sert.

- [Ce que fait l'assistant](#ce-que-fait-lassistant)
- [Quels services](#quels-services), et [ce qui a vraiment été testé](#ce-qui-a-été-testé)
- [Installation](#installation), puis une partie par type de connexion :
  [connexion dans le navigateur](#connexion-dans-le-navigateur-oauth),
  [mot de passe et code](#mot-de-passe-et-code-icloud-drive),
  [mot de passe ou clé](#mot-de-passe-ou-clé)
- [Ne partager que certains dossiers, et autres enveloppes](#ne-partager-que-certains-dossiers-et-autres-enveloppes)
- [L'index](#lindex), [la recherche dans les fichiers](#la-recherche-dans-les-fichiers),
  [quand une connexion échoue](#quand-une-connexion-échoue), [les réglages](#réglages)

## Ce que fait l'assistant

- **Parcourir, chercher, lire.** Il liste un dossier, trouve des fichiers par des mots de
  leur nom ou de leurs dossiers, dit ce qui a changé récemment et ce que pèse un dossier,
  et lit un fichier (PDF, image, texte, document bureautique ; 100 Mo au plus).
- **Chercher dans les fichiers** (PDF, Word, Excel, PowerPoint, OpenDocument, texte), grâce
  à un index de leur texte gardé sur le disque de l'agent. Les PDF scannés aussi, quand le
  modèle les lit (voir [plus bas](#la-recherche-dans-les-fichiers)).
- **Ranger.** Il crée des dossiers, copie des fichiers (dans un même espace ou d'un espace
  à l'autre) et y enregistre un fichier que vous avez envoyé ou qu'un outil a récupéré.
  Rassembler des fichiers, c'est les copier : les originaux restent où ils sont. Un
  fichier ou un dossier n'est déplacé ou renommé que si vous demandez exactement cela.
- **Travailler avec les mails et les documents**, quand ils sont configurés : un fichier
  lu dans un espace de stockage peut être joint à un brouillon de mail, et les documents
  reçus par mail ou faits par l'assistant (`create_pdf`) peuvent être rangés dans un
  espace. Un dossier entier peut aller dans un zip, sous-dossiers compris, pour l'envoyer en
  un seul fichier ([documents.md](documents.md#fichiers-zip)). Un fichier de stockage
  joint après que la demande a lu un mail ou une page est signalé sous la réponse, pour que
  vous vérifiiez les destinataires avant l'envoi ([mail-calendar.md](mail-calendar.md)).
- **Il ne remplace jamais un fichier.** Quand un nom est déjà pris, la copie reçoit un
  numéro (`Quote_2.pdf`). rclone, lui, écraserait le fichier : l'assistant vérifie donc
  le nom dans la liste de la destination juste avant chaque écriture. Un dossier est
  toujours copié ou déplacé dans un nouveau dossier, car rclone écraserait les fichiers
  déjà présents à la destination.
- **Il ne supprime que sur votre propre message**, un fichier ou un dossier à la fois (un
  dossier qui contient des fichiers seulement si vous avez aussi demandé son contenu).
  Avant de supprimer, il copie le fichier ou le dossier sur son volume de données
  (`DATA_DIR/drive-trash`, 30 jours par défaut), et peut le remettre où il était, sous un
  nom libre. Ce qui est trop gros pour être copié (voir [réglages](#réglages)), ou dont la
  taille est inconnue (un Google Doc), n'est pas supprimé, sauf si vous acceptez ensuite
  de le supprimer sans copie. Beaucoup de services ont aussi leur propre corbeille ;
  l'assistant dit laquelle quand il le sait.

Les écritures suivent les règles du reste de l'agent. La liste d'un dossier, une recherche
ou la lecture d'un fichier fait de la demande une demande qui a lu un contenu extérieur (un
mail, une page web…), dite *non sûre*, puisque les noms et les contenus sont écrits par
d'autres : ensuite, chaque écriture attend votre accord, listée sous la réponse
exactement comme elle se fera. Un texte caché dans un document ne peut donc pas pousser
l'assistant à copier des fichiers privés dans un dossier partagé, ni à supprimer quoi que
ce soit. Dans une tâche programmée, une suppression vous attend toujours.

Un espace marqué `read_only` n'est jamais modifié : l'assistant ne fait que lister,
chercher et lire (et peut copier *depuis* cet espace vers un autre). Si tous les espaces
sont en lecture seule, les outils qui écrivent n'existent tout simplement pas.

## Quels services

L'assistant n'utilise que l'API de contrôle à distance de rclone (`operations/list`,
`stat`, `copyfile`, `uploadfile`…), qui est la même pour tous les services. Tout service
que rclone connaît devrait donc marcher ; ce qui change, c'est la façon de se connecter,
la vitesse de listage, et la présence ou non d'une corbeille. `backend` ci-dessous est le
nom de type de rclone, que vous indiquez dans `DRIVES` pour obtenir le bon conseil quand
une connexion échoue.

**Espaces personnels**

| Service | `backend` | Connexion | Remarques |
|---|---|---|---|
| Google Drive | `drive` | [navigateur](#connexion-dans-le-navigateur-oauth) | Les Google Docs, Sheets et Slides sont lus comme des fichiers Office exportés ; ils n'ont pas de taille, l'assistant ne peut donc pas en garder une copie avant d'en supprimer un. |
| iCloud Drive | `iclouddrive` | [mot de passe et code](#mot-de-passe-et-code-icloud-drive) | Connexion à renouveler tous les 30 jours, depuis la discussion ou à la main. Liste un dossier à la fois. |
| OneDrive (personnel, professionnel, SharePoint) | `onedrive` | [navigateur](#connexion-dans-le-navigateur-oauth) | |
| Dropbox | `dropbox` | [navigateur](#connexion-dans-le-navigateur-oauth) | |
| Google Photos | `google photos` | [navigateur](#connexion-dans-le-navigateur-oauth) | L'API de Google ne montre que les photos et vidéos que rclone a lui-même envoyées, pas votre photothèque : bien pour y envoyer des images, pas pour les retrouver. Rien ne peut être supprimé. Mettez-le en `read_only`, ou attendez-vous à ne pouvoir qu'ajouter. |
| Box | `box` | [navigateur](#connexion-dans-le-navigateur-oauth) | |
| MEGA | `mega` | [mot de passe](#mot-de-passe-ou-clé) | |
| pCloud | `pcloud` | [navigateur](#connexion-dans-le-navigateur-oauth) | |
| Proton Drive | `protondrive` | [mot de passe](#mot-de-passe-ou-clé), plus un code de double authentification une fois | rclone considère ce service comme en bêta. |
| Autres : Yandex Disk, Jottacloud, HiDrive, Koofr, Zoho WorkDrive, put.io… | comme rclone le nomme | voir [la liste de rclone](https://rclone.org/overview/) | |

**NAS et serveurs personnels**

| Service | `backend` | Connexion | Remarques |
|---|---|---|---|
| WebDAV, dont Nextcloud et ownCloud | `webdav` | [mot de passe](#mot-de-passe-ou-clé) | Pour Nextcloud, un mot de passe d'application. |
| SMB (partages Windows, la plupart des NAS) | `smb` | [mot de passe](#mot-de-passe-ou-clé) | Le chemin du remote commence par le partage : `nas:share/folder`. |
| SFTP (toute machine avec SSH) | `sftp` | [mot de passe ou clé](#mot-de-passe-ou-clé) | |
| Seafile | `seafile` | [mot de passe](#mot-de-passe-ou-clé) | |
| FTP | `ftp` | [mot de passe](#mot-de-passe-ou-clé) | |

**Stockage objet**

| Service | `backend` | Connexion | Remarques |
|---|---|---|---|
| Amazon S3 et compatibles (Cloudflare R2, MinIO, Wasabi, Scaleway, DigitalOcean Spaces…) | `s3` | [clés](#mot-de-passe-ou-clé) | Le chemin du remote commence par le bucket : `s3:bucket/prefix`. Certains fournisseurs facturent la lecture des fichiers : voir `content` dans les [réglages](#réglages). |
| Backblaze B2 | `b2` | [clés](#mot-de-passe-ou-clé) | |
| Google Cloud Storage | `google cloud storage` | [un fichier de compte de service](#mot-de-passe-ou-clé) | |
| Azure Blob Storage | `azureblob` | [clés](#mot-de-passe-ou-clé) | |

Un bucket n'a ni vrais dossiers ni corbeille : un objet supprimé est perdu, sauf si le
versionnage est activé ; c'est là que la copie gardée par l'assistant compte le plus.

### Ce qui a été testé

Sachez ce que « ça marche » veut dire ici.

- **Essayé sur le vrai service : iCloud Drive seulement.** Une version antérieure de ce
  code a tourné chaque jour sur iCloud Drive (parcours des dossiers, recherche, lecture,
  création de dossiers, copies, déplacements, suppressions avec la copie locale,
  renouvellement à la main tous les 30 jours). Le renouvellement depuis la discussion a tourné
  avec le vrai rclone 1.75.1, face à un Apple simulé seulement.
- **Tout le reste devrait marcher, et n'a pas été essayé sur le vrai service.** Pourquoi
  ça devrait marcher : l'assistant appelle la même API rclone quel que soit le service, et
  jamais un service directement. Pourquoi ça pourrait ne pas marcher : un service qui
  répond autrement à un appel (pas de date de modification, pas de taille, des noms
  sensibles à la casse, pas de dossiers vides), des limites de débit pendant
  l'indexation, ou un message d'erreur que l'assistant ne reconnaît pas comme une
  connexion refusée.
- **Testé seulement avec un rclone simulé :** plusieurs espaces à la fois, les copies d'un
  espace à l'autre, le listage récursif en un seul appel, les espaces en lecture seule.
  Les tests automatiques les couvrent, aucun vrai conteneur annexe ne l'a fait.

Si vous l'essayez sur un autre service, un mot dans un ticket sur ce qui a marché ou non
est le bienvenu.

## Installation

1. **Ajoutez le conteneur annexe.** Lancez `python3 scripts/setup.py` et choisissez
   `drives` dans son menu, ou à la main dans `.env` :

   ```
   COMPOSE_FILE=docker-compose.yml:compose/drive.yml     # plus the files you already use
   DRIVE_PASSWORD=<a long random string, e.g. openssl rand -hex 24>
   DRIVES=[{"name":"gdrive","remote":"gdrive:","backend":"drive"}]
   ```

   `compose/drive.yml` démarre rclone sans port publié, sur un réseau que seul l'agent
   partage, et refuse de démarrer sans `DRIVE_PASSWORD`. Ses connexions sont gardées dans
   le volume `drive_config`.

2. **Connectez chaque espace**, comme l'explique plus bas la partie consacrée à son type
   de connexion. Dans tous les cas, vous créez un *remote* dans la configuration de
   rclone, sous le nom écrit dans `DRIVES` avant les deux-points (`gdrive:` est le remote
   `gdrive`).

3. **Démarrez et vérifiez.**

   ```bash
   scripts/dc up -d
   scripts/dc exec drive rclone lsd gdrive:     # your top-level folders
   scripts/dc logs agent | grep tools:          # list_drive_folder and the others
   ```

   Puis demandez à l'assistant « qu'y a-t-il dans mon dossier Documents ? ». La recherche
   par nom répond une fois le premier index construit : une minute environ après le
   démarrage pour un service qui liste vite, de longues minutes pour un gros iCloud Drive.

Chaque entrée de `DRIVES` prend :

| Clé | |
|---|---|
| `name` | Nom court que prennent les outils : lettres minuscules, chiffres, `_`. |
| `remote` | Le remote rclone, avec en option un dossier où rester : `gdrive:`, `nas:Documents`, `s3:bucket/papers`. |
| `backend` | Le type de stockage pour rclone (tableaux ci-dessus). Facultatif : sans lui, l'assistant donne un conseil général quand la connexion échoue, et ne connaît pas la corbeille du service. |
| `label` | Le nom que vous lui donnez (« NAS de la maison »). Par défaut : le nom du service. |
| `read_only` | `true` : lister, chercher et lire seulement. |
| `content` | `false` : exclure cet espace de la recherche dans les fichiers. |

Sans Docker, lancez rclone vous-même, sur la même machine que l'agent, et indiquez-le à
l'agent :

```bash
rclone rcd --rc-addr=127.0.0.1:5572 --rc-serve --rc-user=agent --rc-pass=<DRIVE_PASSWORD>
# .env: DRIVE_URL=http://127.0.0.1:5572
```

Ne donnez jamais à l'agent un remote qui est un chemin de la machine (`/home/...`) : les
réglages refusent tout ce qui n'est pas un remote nommé.

### Connexion dans le navigateur (OAuth)

Google Drive, OneDrive, Dropbox, Box, pCloud, Google Photos et la plupart des espaces grand
public se connectent par une page web. Le serveur n'a pas de navigateur : la page s'ouvre
donc sur votre ordinateur et vous recollez le résultat :

1. Sur le serveur, lancez la configuration de rclone dans l'image du conteneur annexe :

   ```bash
   scripts/dc run --rm -it --entrypoint rclone drive config
   ```

   Choisissez `n` (nouveau remote), le nom indiqué dans `DRIVES` (`gdrive`), puis le
   service. Gardez les valeurs par défaut jusqu'à *« Use web browser to automatically
   authenticate? »* et répondez **n**. rclone affiche une commande qui commence par
   `rclone authorize`.
2. Sur un ordinateur avec un navigateur et [rclone installé](https://rclone.org/install/),
   lancez cette commande. La page de connexion s'ouvre ; acceptez. rclone affiche un jeton.
3. Recollez le jeton sur le serveur, répondez aux dernières questions, et quittez (`q`).
4. `scripts/dc restart drive`, pour que le conteneur annexe lise la nouvelle configuration.

rclone renouvelle ensuite le jeton tout seul et le réécrit dans sa configuration. Il
cesse de marcher quand le service le révoque : vous avez changé votre mot de passe, retiré
l'accès de rclone, ou ne vous en êtes pas servi pendant des mois (Box : 60 jours,
OneDrive : environ 90). Renouvelez-le alors, en une commande (elle vous reconnecte,
vérifie que l'espace répond, puis redémarre le conteneur annexe) :

```bash
scripts/drive-renew.sh gdrive
```

Google Drive : l'application partagée de rclone a un débit limité, sa documentation
recommande donc [votre propre identifiant client](https://rclone.org/drive/#making-your-own-client-id).
Si vous en créez un, publiez l'application (« In production ») : tant qu'elle est en
« Testing », Google fait expirer la connexion tous les 7 jours. Pour que l'assistant ne
fasse que lire, choisissez le périmètre `drive.readonly` pendant la configuration *et*
mettez `read_only` dans `DRIVES`.

### Mot de passe et code (iCloud Drive)

Apple n'a pas d'API pour iCloud Drive : rclone se connecte comme un navigateur, avec le
mot de passe même du compte Apple et un code de double authentification.

- **Les mots de passe pour app sont refusés** : il faut le mot de passe du compte. La
  configuration de rclone le garde masqué, pas chiffré, dans le volume `drive_config` de
  votre serveur.
- **La protection avancée des données doit être désactivée**, et « Accéder aux données
  iCloud sur le web » activé (iPhone : Réglages > votre nom > iCloud).
- **La connexion dure 30 jours**, puis doit être renouvelée :
  [depuis la discussion](#la-renouveler-depuis-la-discussion), ou à la main.

```bash
scripts/dc run --rm -it --entrypoint rclone drive config
```

Choisissez `n`, le nom indiqué dans `DRIVES` (`icloud`), le type `iclouddrive`, puis votre
identifiant Apple et votre mot de passe. Un code arrive sur vos appareils Apple : tapez-le.
Quittez, puis `scripts/dc restart drive`.

Tous les 30 jours (l'assistant vous prévient quand la connexion a été refusée),
renouvelez-la depuis la discussion (plus bas), ou en une commande sur le serveur, ou depuis votre
propre ordinateur par SSH pour y taper le code :

```bash
scripts/drive-renew.sh icloud
ssh -t <user>@<server> 'cd <repository folder> && scripts/drive-renew.sh icloud'
```

Elle reconnecte `icloud:` (tapez le code qui arrive sur vos appareils Apple), vérifie que
l'espace répond, puis redémarre le conteneur annexe `drive` ; si l'espace refuse encore,
rien n'est redémarré. La connexion reste dans le volume `drive_config` : aucun fichier
n'est copié ailleurs.

#### La renouveler depuis la discussion

Avec `PUBLIC_URL` (l'adresse de l'agent que votre téléphone peut joindre) et
`"backend": "iclouddrive"` sur l'espace dans `DRIVES`, pas besoin d'ordinateur : dites
« reconnecte iCloud Drive » quand l'assistant annonce que la connexion a été refusée. Cela
marche comme la connexion de Rappels, Notes et Localiser
([apple.md](apple.md#se-reconnecter-depuis-la-discussion)), sur la même page, mais c'est une
connexion à part : l'une ne renouvelle pas l'autre.

1. L'assistant envoie un lien vers une page à lui (`PUBLIC_URL/v1/icloud/login`), valable dix
   minutes et une seule fois. Ouvrez-la, vérifiez l'identifiant Apple affiché et tapez-y son
   mot de passe. Il va de votre navigateur à l'agent, à rclone, puis à Apple ; il ne passe
   jamais par la discussion ni par le modèle, et l'agent ne l'écrit pas dans son journal et ne le
   garde pas.
2. Apple affiche un code à six chiffres sur vos appareils. Donnez-le à l'assistant dans la
   discussion ; après trois codes faux, ou dix minutes, la connexion est à recommencer. Le code est
   masqué dans le journal de l'agent.
3. L'assistant vérifie qu'iCloud Drive s'ouvre, et l'espace remarche aussitôt : rien n'est
   redémarré.

- **rclone garde le mot de passe**, masqué, dans le volume `drive_config`, exactement comme
  après une connexion à la main : il en a besoin pour se reconnecter tout seul pendant les
  30 jours.
- La première connexion se fait à la main (plus haut) : la discussion ne renouvelle que celle que
  la configuration de rclone contient déjà. Un espace qui enveloppe iCloud Drive (`combine`,
  `alias`…) est renouvelé aussi.
- Une fois le mot de passe accepté, allez jusqu'au code : d'ici là, la connexion précédente
  peut ne plus marcher.
- Un compte Apple sans appareil de confiance et avec plusieurs numéros de téléphone doit en
  choisir un dans un terminal : utilisez la commande ci-dessus.
- Si vous lancez rclone vous-même, ne le démarrez pas avec `-vv` : à ce niveau, il écrit
  chaque requête dans son journal, ce mot de passe compris. Le conteneur annexe de
  `compose/drive.yml` ne le fait pas.

### Mot de passe ou clé

WebDAV, SMB, SFTP, FTP, Seafile, S3 et compatibles, B2, Azure, MEGA : un mot de passe ou
une clé dans la configuration, et rien n'expire. Créez le remote de la même façon :

```bash
scripts/dc run --rm -it --entrypoint rclone drive config
scripts/dc restart drive
```

ou en une ligne, par exemple :

```bash
# Nextcloud (an app password from its security settings)
scripts/dc run --rm --entrypoint rclone drive config create cloud webdav \
  url=https://cloud.example.com/remote.php/dav/files/sam vendor=nextcloud \
  user=sam pass=<app password> --obscure

# A NAS over SMB
scripts/dc run --rm --entrypoint rclone drive config create nas smb \
  host=192.168.1.50 user=sam pass=<password> --obscure

# A machine over SFTP, with a password (for a key: copy it into the drive_config volume
# and give key_file=/config/rclone/<file>)
scripts/dc run --rm --entrypoint rclone drive config create box sftp \
  host=192.168.1.51 user=sam pass=<password> --obscure

# S3 or a compatible service
scripts/dc run --rm --entrypoint rclone drive config create s3 s3 \
  provider=AWS access_key_id=<id> secret_access_key=<secret> region=eu-west-1
```

Bonne pratique : donnez à rclone son propre compte ou sa propre clé, limité aux dossiers ou
au bucket que l'assistant doit voir, et en lecture seule côté service si vous ne voulez
que la lecture.

- Proton Drive demande le mot de passe du compte et, si le compte en a une, un code de
  double authentification tapé une fois à la configuration.
- Sur un serveur, Google Cloud Storage est plus simple avec un fichier de compte de
  service, copié dans le volume et indiqué par `service_account_file=/config/rclone/<file>`.
- Un NAS sur votre réseau domestique est joint depuis le conteneur annexe comme n'importe
  quelle adresse de ce réseau ; quand l'agent tourne ailleurs, le NAS doit être joignable
  depuis là-bas (un VPN, ou le WebDAV que publie votre NAS).

## Ne partager que certains dossiers, et autres enveloppes

rclone peut envelopper des remotes dans un autre remote, que vous donnez ensuite comme
espace de stockage. Ajoutez-les à la configuration avec `rclone config` (même commande que
ci-dessus) ; pour `backend`, indiquez le type du stockage *derrière* l'enveloppe, puisque
c'est là qu'est la connexion.

- **Un dossier dans `remote`** est le plus simple : `"remote": "gdrive:Shared with the agent"`.
- **`combine`** : plusieurs dossiers présentés comme une seule arborescence, pour partager
  quelques dossiers et rien d'autre.

  ```ini
  [papers]
  type = combine
  upstreams = Documents=icloud:Documents Desktop=icloud:Desktop
  ```

  avec `{"name":"icloud","remote":"papers:","backend":"iclouddrive"}`.
- **`alias`** : un autre nom pour un dossier d'un remote.
- **`union`** : plusieurs remotes fusionnés en une seule arborescence.
- **`crypt`** : des fichiers chiffrés chez le service ; l'assistant les voit déchiffrés,
  et la clé est dans la configuration de rclone.

## L'index

Parcourir un dossier et lire un fichier se font en direct. La recherche par nom et « ce
qui a changé récemment » utilisent un index des noms de fichiers, gardé dans
`DATA_DIR/drive-index-<name>.json` et reconstruit en arrière-plan une fois par jour
(`DRIVE_INDEX_HOURS`) : les changements du jour peuvent donc ne pas y être.

La durée d'une reconstruction dépend du service :

- Quand le service peut lister toute une arborescence en une seule requête (la fonction
  `ListR` de rclone : en général Google Drive, OneDrive, Dropbox, S3 et les autres
  stockages objet), l'assistant demande à rclone un seul listage récursif. C'est rapide,
  et vous pouvez baisser `DRIVE_INDEX_HOURS`.
- Ailleurs (iCloud Drive répond un dossier à la fois ; WebDAV, SMB, SFTP et FTP aussi), il
  parcourt lui-même les dossiers, huit à la fois. Un gros espace prend de longues minutes.
- L'assistant demande à rclone dans quel cas il se trouve ; si le listage en une requête
  échoue, il se rabat sur le parcours. Le journal indique lequel a servi (`recursive` ou
  `folders`).

Dans les deux cas, l'index laisse de côté ce que personne ne cherche par son nom : les
dossiers cachés, les résultats de compilation et les caches (`node_modules`, `build`,
`cache`…), les dossiers de fichiers compilés ou générés, et tout ce qui se trouve *dans*
un projet de code ou un logiciel installé (un dossier avec `.git`, `package.json`, un
projet Gradle…), indexé comme une seule entrée. Vous pouvez toujours les parcourir.

Si trop de dossiers sont illisibles pendant une reconstruction, l'index précédent est
gardé et la reconstruction est retentée dix minutes plus tard.

## La recherche dans les fichiers

Avec `DRIVE_CONTENT=true` (le défaut dès que des espaces sont configurés), l'assistant
garde le texte de vos PDF, documents bureautiques et fichiers texte dans un index de
recherche sur son propre disque (`DATA_DIR/drive-content-<name>.sqlite`), pour retrouver
« le contrat numéro 4471 ». Chaque heure, il télécharge les fichiers nouveaux ou modifiés,
150 au plus, les plus récents d'abord : le premier passage sur un gros espace prend
quelques jours, et rien d'inchangé n'est lu deux fois. Les fichiers de plus de 30 Mo sont
ignorés. Mettez `"content": false` sur un espace trop gros ou facturé au téléchargement.

**Les PDF scannés** n'ont pas de texte à indexer. Avec `DRIVE_OCR=model`, l'assistant les
envoie au modèle pour qu'il les transcrive, 10 par heure au plus, 20 Mo et 40 pages au
plus chacun. À savoir :

- chaque scan est une requête payante chez votre fournisseur de modèle, et le document
  quitte votre serveur pour y aller (comme tout fichier que vous demandez à l'assistant de
  lire) ;
- l'API d'Anthropic reçoit le PDF lui-même ; tout autre modèle reçoit ses pages en images,
  cinq par requête : il faut donc un modèle qui voit les images. Avec un abonnement Claude
  ou ChatGPT, l'abonnement les lit d'abord.

## Quand une connexion échoue

L'assistant vous dit que la connexion d'un espace a été refusée et quoi faire, selon
`backend`. L'erreur de rclone elle-même est dans le journal de l'agent
(`scripts/dc logs agent | grep Drive`), et `scripts/dc logs drive` contient celui du
conteneur annexe.

| Ce que dit l'assistant | Quoi faire |
|---|---|
| « la connexion a été refusée », services à connexion dans le navigateur | `rclone config reconnect <remote>:` comme dans [connexion dans le navigateur](#connexion-dans-le-navigateur-oauth). |
| « la connexion a été refusée », iCloud Drive | Les 30 jours sont passés : renouvelez-la [depuis la discussion](#la-renouveler-depuis-la-discussion) ou [à la main](#mot-de-passe-et-code-icloud-drive). |
| « sa connexion n'expire jamais : vérifiez… » | Le serveur est arrêté ou a changé d'adresse, ou le mot de passe ou la clé a changé : corrigez le remote avec `rclone config`. |
| « la configuration de rclone n'a pas de remote pour … » | Le nom avant les deux-points dans `DRIVES` n'est pas un remote de la configuration : créez-le, ou corrigez le nom. |
| « le conteneur annexe rclone a refusé l'agent » | `DRIVE_PASSWORD` n'est pas le même pour l'agent et le conteneur annexe : redémarrez les deux. |
| « le conteneur annexe rclone est injoignable » | `scripts/dc ps` : `drive` tourne-t-il ? Il s'arrête aussitôt sans `DRIVE_PASSWORD`. |

## Réglages

| Réglage | Par défaut | |
|---|---|---|
| `DRIVE_URL` | fixé par `compose/drive.yml` | L'adresse de l'API de rclone. |
| `DRIVE_PASSWORD` | non défini | Partagé par l'agent et le conteneur annexe. |
| `DRIVES` | `[]` | Les espaces de stockage (ci-dessus). |
| `DRIVE_INDEX_HOURS` | `24` | L'âge maximal de l'index des noms. |
| `DRIVE_TRASH_DAYS` | `30` | Combien de temps la copie d'un fichier supprimé est gardée. |
| `DRIVE_TRASH_MAX_ITEM_MB` | `1024` | Le plus gros fichier ou dossier copié avant une suppression. |
| `DRIVE_TRASH_MAX_TOTAL_MB` | `5120` | La place maximale que peuvent prendre les copies ; le disque doit aussi garder 15 % de libre. |
| `DRIVE_CONTENT` | `true` | La recherche dans les fichiers. |
| `DRIVE_OCR` | `off` | `model` : le modèle lit les PDF scannés (il doit voir les images). |
| `DRIVE_OCR_MODEL` | un petit modèle Claude, sinon `LLM_MODEL` | Le modèle qui les lit. |

Une boîte mail n'est pas un espace de stockage : les boîtes sont lues par IMAP
(`MAIL_ACCOUNTS`).
