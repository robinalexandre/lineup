---
source: docs/documents.md
source-sha256: 5cd19f51d7497387bbc9818742d7c2f44d264b31a2732758ba5ed9097dafdb0b
---

# Documents, PDF et images

| | |
|---|---|
| **Ce que ça fait** | Fabrique des fichiers et vous les remet : une lettre en PDF, un formulaire rempli, des pages extraites d'un PDF, plusieurs documents dans un zip, un schéma, une animation ; avec une clé à vous, des images et des clips faits par un modèle d'images, et des calculs dans un bac à sable. |
| **Ce qu'il vous faut** | Rien avec Docker (l'extra `documents` et Pango sont dans l'image). Sans Docker, Pango pour les PDF écrits en HTML. Une clé Google ou OpenAI, ou un abonnement ChatGPT, pour les images générées ; l'API d'Anthropic pour le bac à sable de code. |
| **Réglages** | `DOCUMENTS_ENABLED`, `PAPER_SIZE`, `PDF_FONT_DIR`, `GENERATION_*`, `CODE_EXECUTION_ENABLED` ; la rubrique `documents` de l'assistant d'installation. Tous les réglages : [settings.md](../settings.md#files-and-documents). |
| **Vérifier que ça marche** | `create_pdf` figure parmi les outils du journal de démarrage ; demandez « écris-moi une lettre de test d'une ligne en PDF » et téléchargez-la depuis les `files` de la réponse. |
| **Vérifié** | Les PDF écrits en HTML (WeasyPrint) servent chaque jour dans un déploiement privé de ce code ; dans ce dépôt, les tests mettent en page de vrais PDF quand Pango est là. Pas encore essayé sur le vrai service, y compris un serveur d'images compatible OpenAI (`GENERATION_OPENAI_BASE_URL`) et les images faites avec un abonnement ChatGPT (`GENERATION_CHATGPT_ENABLED`) : seulement les tests, contre des services simulés. Un dossier de stockage a été mis dans un zip puis réenregistré à travers un vrai rclone sur un dossier local, pas encore depuis un espace en ligne ; aucun zip n'a encore été ouvert sur un Mac ou sous Windows. |

L'assistant peut fabriquer des fichiers et vous les remettre : une lettre en PDF, un
formulaire rempli, quelques pages tirées d'un long PDF, un schéma, une courte animation.
Avec une clé à vous, il peut aussi demander une image ou un clip à un modèle d'images, et
faire des calculs dans un bac à sable.

| Quoi | Outils | Allumé quand | Sort de votre machine |
|---|---|---|---|
| Les fichiers de la conversation | `list_saved_files`, `read_saved_file` | `DOCUMENTS_ENABLED` (par défaut) | non |
| Pages de PDF | `copy_pdf_pages` | idem | non |
| Les zips | `create_zip` | idem ; les dossiers d'un espace de stockage quand des [espaces](drives.md) sont configurés | non |
| Les PDF qu'il écrit | `create_pdf` | `DOCUMENTS_ENABLED`, avec l'extra `documents` | non |
| Formulaires PDF | `read_pdf_layout`, `fill_pdf` | idem | non |
| Dessins et animations | `draw_image`, `make_animation` | idem | non |
| Photos d'exercices | `find_exercise_photos`, `save_exercise_photos` | `EXERCISE_PHOTOS_ENABLED=true` | un téléchargement depuis GitHub |
| Images et clips générés | `generate_image`, `generate_video` | une clé `GENERATION_*`, ou un abonnement ChatGPT | la consigne et les images que vous désignez, vers Google ou OpenAI |
| Calculs et graphiques | `run_code` | `CODE_EXECUTION_ENABLED=true`, Anthropic seulement | la tâche et les fichiers que vous désignez, vers Anthropic |

Un fichier fabriqué par l'assistant revient dans la liste `files` de la réponse de
`/v1/ask`, à télécharger depuis `GET /v1/files/{name}`. Dans une discussion
(`"display": "chat"`), les fichiers que vous avez envoyés et ceux que l'assistant a faits
sont gardés `FILES_KEEP_DAYS` (30) jours et survivent à la conversation elle-même :
« le formulaire que je t'ai envoyé hier » marche donc toujours ; une conversation à voix
haute ne les garde en mémoire que pendant ses quelques minutes. Voir
[memory.md](memory.md).

## Installation

L'image Docker contient tout ce qu'il faut pour les six premières lignes : l'extra
`documents`, Pango et les polices DejaVu. Sans Docker :

```bash
pip install ".[documents]"          # WeasyPrint, fpdf2, pdfminer.six, resvg-py
pip install ".[documents,video]"    # also MP4 animations (PyAV, some 40 MB)
```

WeasyPrint, qui met les PDF en page, a besoin de Pango sur le système : `apt install
libpango-1.0-0 libpangoft2-1.0-0` sur Debian et Ubuntu, `brew install pango` sur un Mac
(voir [la page d'installation de WeasyPrint](https://doc.courtbouillon.org/weasyprint/stable/first_steps.html)
pour les autres). Sans l'extra, l'agent démarre comme d'habitude et ces outils ne sont
simplement pas là (lister, ouvrir, copier des pages et faire des zips ne demande rien de
plus que l'agent lui-même) ; sans Pango, seul `create_pdf` manque, et le journal de
démarrage dit pourquoi.
Sans `video`, les animations sont des GIF. Pour changer le contenu de l'image :

```bash
scripts/dc build --build-arg EXTRAS=documents,video      # MP4 animations
scripts/dc build --build-arg EXTRAS= --build-arg FONT_PACKAGES=   # none of it
```

`DOCUMENTS_ENABLED=false` éteint les outils locaux, quoi qui soit installé.

## Les PDF que l'assistant écrit

« Écris une lettre à mon propriétaire au sujet de la fuite, en PDF. » Le modèle écrit du
HTML et du CSS, et [WeasyPrint](https://weasyprint.org) le met en page comme un navigateur
imprime une page : flexbox, grille, tableaux, SVG intégré pour un graphique, `@page` pour
les marges, les en-têtes et les pieds de page. Un style maison neutre s'applique sous le
CSS propre au document (`tools/document.css`) : numéros de page à partir de la deuxième
page avec le premier titre à côté, tableaux avec un bandeau d'en-tête, et des classes
toutes prêtes dont le modèle est informé (une étiquette au-dessus du titre, des chiffres
clés en ligne, des encadrés, des pastilles, des colonnes, les blocs d'une lettre). Les
images déjà présentes dans la conversation s'affichent par leur nom de fichier. Rien
d'autre n'est chargé : aucune adresse web, feuille de style, police web ni fichier du
serveur n'atteint le moteur de rendu, et ce que le document a demandé en vain est signalé
au modèle (`not_shown`). Un PDF fait au plus 60 pages.

- **Papier** : `PAPER_SIZE` vaut `a4`, `letter` ou `auto`. `auto` choisit le format US
  Letter quand `HOME_COUNTRY` est un pays où c'est le papier habituel (les États-Unis, le
  Canada, le Mexique, les Philippines et une partie de l'Amérique latine), le A4 partout
  ailleurs. Le `@page { size: ... }` propre au document l'emporte.
- **Mise en page, dates, adresses** : le code n'a pas de modèle de document. Le modèle
  d'IA connaît la langue (`LANGUAGE`) et le pays (`HOME_COUNTRY`), et met une lettre en
  page comme on le fait là-bas : où vont l'expéditeur et le destinataire, comment
  s'écrivent la date et les montants, la formule de politesse habituelle. Les classes de
  la lettre sont de simples blocs qu'il place lui-même. Demandez une autre convention dans
  votre demande quand il vous en faut une (« en allemand, pour une administration
  allemande »).
- **Polices** : la famille de `PDF_FONT_DIR` passe en premier (DejaVu Sans par défaut,
  qui couvre l'alphabet latin avec accents, le grec, le cyrillique et les symboles
  monétaires), puis Inter ou Noto Sans quand le système les a, puis n'importe quelle
  police du système pour un caractère que les autres n'ont pas. Pango gère l'écriture de
  droite à gauche et les écritures complexes. Pour une autre écriture, mettez un fichier
  `Regular` et un fichier `Bold` d'une même famille (`.ttf` ou `.otf`, par exemple
  `NotoSansArabic-Regular.ttf` et `NotoSansArabic-Bold.ttf`) dans un dossier et indiquez
  ce dossier dans `PDF_FONT_DIR` ; avec Docker, montez le dossier. Les formulaires et les
  dessins utilisent les mêmes fichiers ; sans aucun, un formulaire rempli se rabat sur
  Helvetica (Latin-1 seulement) et le texte d'un dessin n'est pas dessiné.
- L'assistant n'écrit pas de facture ni de reçu à la place d'un commerçant ; chaque PDF
  qu'il écrit le dit dans ses métadonnées, pour qu'on ne le prenne jamais plus tard pour
  un document du commerçant.

## Formulaires PDF

Envoyez un formulaire et demandez à l'assistant de le remplir. Un PDF avec de vrais champs
de formulaire les voit remplis. La plupart des formulaires officiels sont des PDF
« papier », avec des pointillés et des cases : l'assistant repère où se trouvent le texte,
les blancs et les cases, écrit par-dessus les pages, regarde le résultat et le corrige
avant de vous le remettre. L'original n'est jamais modifié. Il laisse vide ce qu'il ne
sait pas, ne signe jamais, et vous dit ce qui reste à remplir. Les formulaires de plus de
20 pages sont refusés : demandez d'abord les pages dont vous avez besoin.

## Pages

« Envoie-moi seulement la page 2 », « fusionne ces trois PDF » : un nouveau PDF est fait
avec les pages que vous voulez, dans l'ordre que vous voulez, jusqu'à 200 pages. Un PDF
protégé par un mot de passe qu'il faudrait taper est refusé.

## Fichiers zip

« Mets ma pièce d'identité, les fiches de paie et le bail dans un zip pour l'agence »,
« fais un zip du dossier Location de mon espace de stockage » : `create_zip` réunit
plusieurs fichiers en un seul, sous le nom que vous choisissez. Il prend des fichiers de la
conversation, par leur nom, et des dossiers entiers de vos
[espaces de stockage](drives.md), sous-dossiers compris, chacun sous son propre nom dans le
zip. Le zip est gardé comme tout fichier fait par l'assistant : il peut être envoyé dans la
discussion, joint à un brouillon de mail ou enregistré dans un espace de stockage.

- **Les noms** : les accents sont écrits pour s'afficher sur Mac comme sous Windows, et un
  caractère que Windows refuse (`:`, `?`…) devient `_`. Deux fichiers du même nom entrent
  tous les deux, le second avec un numéro (`Quote_2.pdf`).
- **La taille** : 200 fichiers et 50 Mo au plus, comptés avant compression. Au-delà, rien
  n'est fait, et l'assistant dit combien cela pèse et quels fichiers sont les plus lourds.
  Un dossier est mesuré avant tout téléchargement.
- **Par mail** : les boîtes acceptent des mails de 20 à 25 Mo et un fichier y grossit d'un
  tiers ; l'assistant vous prévient donc quand un zip dépasse 14 Mo.

## Dessins, animations et photos d'exercices

Quand une image le dit mieux, l'assistant écrit du SVG et le serveur le transforme en
PNG : un plan, un emploi du temps, un graphique, une position. Un SVG ne peut rien charger
de l'extérieur ; il ne peut montrer que des images déjà présentes dans la conversation.
Plusieurs images forment une animation : un MP4 avec l'extra `video`, un GIF sans.

`EXERCISE_PHOTOS_ENABLED=true` ajoute une banque d'environ 870 exercices de salle et à la
maison, avec une photo de leur position de départ et d'arrivée
([free-exercise-db](https://github.com/yuhonas/free-exercise-db), domaine public), lue
sur GitHub à une version fixée. La banque est en anglais ; les photos sont gardées sous le
nom que vous utilisez.

## Images et clips générés

Un modèle de langage ne fabrique pas d'images. Pour une image proche d'une photo ou un
vrai clip vidéo, l'assistant fait appel à un modèle d'images, sur un compte à vous :

| Fournisseur | Réglage | Images | Clips |
|---|---|---|---|
| Google (une clé depuis [AI Studio](https://aistudio.google.com/apikey)) | `GENERATION_GEMINI_API_KEY` | le modèle d'images de Gemini | Veo |
| OpenAI (une clé depuis [platform.openai.com](https://platform.openai.com/api-keys)) | `GENERATION_OPENAI_API_KEY` | gpt-image | Sora |
| Un serveur qui parle l'API d'images d'OpenAI, le vôtre ou hébergé | `GENERATION_OPENAI_BASE_URL` (une clé seulement s'il en demande une) | son modèle | mettez `GENERATION_OPENAI_VIDEO_MODEL=off` |
| Votre abonnement ChatGPT, sans clé (Plus, Pro, Business, Edu ou Enterprise ; pas Free) | `GENERATION_CHATGPT_ENABLED=true` | la génération d'images de Codex (gpt-image) | aucun |

Un seul suffit. Avec les deux, le modèle peut choisir ; sinon,
`GENERATION_DEFAULT_PROVIDER` dit lequel. Les noms de modèles sont des réglages
(`GENERATION_GEMINI_IMAGE_MODEL`…), car les fournisseurs les renomment souvent ; un
modèle réglé sur `off` retire ce type de contenu pour ce fournisseur. Ces clés sont
distinctes de `LLM_API_KEY`, même quand le fournisseur est le même, pour que rien ne soit
facturé sans que vous le demandiez. Chacune est facturée à l'image ou à la seconde de
vidéo sur le compte de ce fournisseur : consultez ses tarifs.

Avec un abonnement ChatGPT, rien n'est facturé à l'image : Codex, l'agent d'OpenAI, la
fabrique avec la génération d'images comprise dans l'abonnement, et chaque image compte
dans les limites d'usage de l'abonnement (d'après OpenAI, trois à cinq fois un tour sans
image). Cela marche quel que soit le modèle qui répond dans le chat, Claude compris, et
c'est lui qui sert en premier quand il est activé. Dans les apps, c'est un interrupteur de
la fiche de cette fonction (Réglages › Fonctionnalités, sur iPhone, iPad, Mac et le web), à
côté des clés et sans clé à saisir : la fiche dit si le serveur est connecté à ChatGPT et
le connecte avec un code quand il ne l'est pas. Sans les apps, la première image demandée
vous donne l'adresse et le code, une fois. Quand l'abonnement a atteint sa limite ou n'est
pas connecté, l'assistant vous le dit et ne fabrique rien : une
clé réglée à côté ne sert que si vous le demandez, dans un message à vous. Pour retoucher
un portrait, envoyez-le et demandez un petit changement à la fois : chaque étape part de la
dernière version. [chatgpt-subscription.md](chatgpt-subscription.md#les-images-avec-labonnement)
dit ce que Codex a le droit de faire dans ce passage, et ce qui a été vérifié.

Ce qui sort : la consigne, et les images que vous désignez comme référence. La consigne
est vérifiée comme une requête de recherche web (elle ne peut pas reprendre un numéro,
une adresse ou une suite de mots de ce que la demande a lu) ; seules les images que vous
avez envoyées ou que l'assistant a faites peuvent partir avec, jamais une image venue
d'une boîte mail ou d'une page web ; et une demande produit au plus
`GENERATION_MAX_IMAGES` images et `GENERATION_MAX_VIDEOS` clips.

## Calculs et graphiques

`CODE_EXECUTION_ENABLED=true` donne à l'assistant `run_code` : les mensualités d'un prêt,
un budget, un tableau totalisé à partir d'un CSV que vous avez envoyé, un graphique. Le
Python tourne dans le bac à sable du fournisseur du modèle, jamais sur votre machine, et
ne voit que la tâche et les fichiers désignés.

Il faut pour cela un outil d'exécution de code et un stockage de fichiers chez le
fournisseur, ce qui n'est branché que pour l'API d'Anthropic : avec tout autre
`LLM_PROVIDER`, ou un abonnement seul, le réglage ne fait rien, et l'assistant le dit quand
vous demandez ce qu'il sait faire. C'est facturé sur la même clé que le modèle. Une exécution
sur un fichier écrit par quelqu'un d'autre fait de la demande, comme sa lecture, une demande
qui a lu un contenu extérieur (un mail, une page web…), dite *non sûre*.

Lire les fichiers que vous envoyez ne demande rien de tel, quel que soit le modèle : l'API
d'Anthropic prend le PDF lui-même, les autres reçoivent son texte et, pour les pages qui n'en
ont pas (un scan), leurs images : 300 pages et 20 images au plus, moins là où le fournisseur
en prend moins. Un modèle qui ne voit pas les images ne lit que le texte.

## Ce qu'il peut faire et ce qu'il ne fait pas

- Lire un fichier gardé ou un formulaire rend la demande non sûre, comme un mail : ensuite,
  rien n'agit sur la maison ni n'en sort sans votre accord.
- Mettre dans un zip un dossier d'un espace de stockage compte comme le lire : enregistrer
  ce zip dans un espace attend donc votre accord. Un zip de fichiers venus d'autres
  personnes compte comme les leurs quand il est listé ou ouvert plus tard.
- Les moteurs de rendu PDF et SVG ne chargent rien : aucune adresse, aucun chemin du
  serveur.
- Les originaux ne sont jamais modifiés ; un formulaire rempli ou une copie est un nouveau
  fichier.
- Il ne signe jamais à votre place, et n'écrit jamais la facture ou le reçu d'un
  commerçant.
