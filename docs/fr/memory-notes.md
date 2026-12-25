---
source: docs/memory-notes.md
source-sha256: 48318be7cf59e62f16f95a27f18f6cd999c04b239c276388eaab53463ee9d247
---

# La mémoire sur la carte des connaissances

| | |
|---|---|
| **Ce que ça fait** | Copie chaque fait que l'assistant retient et chaque procédure qu'il a gardée dans sa propre note de la [base de connaissances](knowledge.md), avec 1 à 3 sujets, pour que la carte (l'écran Connaissances de Lineup, `kb` sur vos ordinateurs) montre ce qu'il sait de vous à côté de vos propres notes. Allumé par défaut avec la base de connaissances. |
| **Ce qu'il vous faut** | La [mémoire](memory.md) allumée (`MEMORY_STORE` `local` ou `github`) et la base de connaissances : ses notes sur votre serveur ne demandent rien de plus. Avec un dépôt de notes à la place (`KB_REPO`) : `NOTES_REPO` (le même dépôt, un `GITHUB_TOKEN` autorisé à y écrire) qui chiffre le dossier des notes avec git-crypt (`NOTES_CRYPT_KEY`), et le dossier dans `KB_NOTES`. |
| **Réglages** | `MEMORY_NOTES`, `MEMORY_NOTES_PATH`, `MEMORY_NOTES_TOPICS_MODEL` ; `KB_NOTES` pour le conteneur `kb`. L'app Lineup peut l'allumer ou l'éteindre pour le prochain démarrage (`memory_notes`, [hub-api §2.5](../hub-api.md#25-optional-features)). |
| **Vérifier que ça marche** | Le journal de démarrage dit `memory as notes: on`, puis `the assistant's memory: N file(s) of assistant/facts changed` ; après la prochaine mise à jour de kb, la carte montre un dossier `assistant`. |
| **Vérifié** | Sur votre serveur : avec `docker compose` sur un Mac, un fait écrit dans `memory.md` est ressorti de la recherche de kb après le redémarrage de l'agent. Avec un dépôt de notes : repris d'une installation privée où il tourne avec GitHub et le conteneur kb ; depuis ce dépôt, seulement avec un GitHub et un modèle simulés. |

<img src="../images/knowledge-remembered-fact.webp" width="720" alt="La carte des connaissances de l'app web Lineup avec un fait retenu ouvert comme une note : écrit par vous, rangé dans le dossier de l'assistant, avec ses sujets.">

La mémoire de l'assistant tient dans deux fichiers que vous pouvez lire et modifier :
`memory.md` (un fait par ligne) et `procedures.md` (une section par site et par travail).
Ce sont toujours eux que l'assistant lit. Avec `MEMORY_NOTES=true`, l'assistant les
réécrit aussi sous forme de notes de la base de connaissances, une par fait et une par
procédure, pour que la carte regroupe ce qu'il sait de vous avec ce que vous avez écrit
vous-même sur les mêmes sujets.

## Ce qu'il écrit, et où

- **Où** : dans `MEMORY_NOTES_PATH`, les procédures dans son dossier `procedures`. Vide :
  dans les notes gardées sur votre serveur, `assistant/facts`, que kb indexe sans rien à
  régler ; avec un dépôt de notes, `<assistant>/facts` (`nova/facts` pour
  `ASSISTANT_NAME=Nova`) dans ce dépôt, et seulement là où il chiffre avec git-crypt : les
  notes contiennent ce que contient `memory.md`, donc un dossier hors de la zone chiffrée
  ne reçoit rien, et le journal de l'agent le dit. Déplacer les notes de votre serveur vers
  un dépôt ([knowledge.md](knowledge.md#déplacer-les-notes-vers-un-dépôt-plus-tard)) laisse ce
  dossier de côté, et tous ceux où les notes ont été écrites avant ; l'agent les y réécrit
  une fois `NOTES_REPO` réglé.
- **Un fait, un fichier** : `assistant-<words of the fact>-<8 hex of its hash>.md`, pour
  qu'un fait garde sa note où qu'il se trouve dans `memory.md`. Un fait qui disparaît de
  `memory.md` emporte sa note avec lui ; un fichier du dossier dont le nom ne commence pas
  par `assistant-…` n'est jamais touché.
- **La note** : le format de kb, `type: user`, `trust: user` (vous lui avez donné le
  fait), `source: assistant`, `created` d'après le jour du fait et `valid_until` d'après
  son jour `until` ; une procédure est `type: howto`, `trust: agent` (l'assistant a écrit
  les étapes, vous les avez approuvées). Le titre est le fait coupé à la fin d'un mot
  (80 caractères), le corps le fait entier ou les étapes.
- **Quand** : après chaque `remember`, `forget` et `save_procedure`, en arrière-plan, et
  une fois au démarrage, le tout en un commit par dossier. Un fait ajouté ou supprimé à
  la main dans `memory.md` apparaît au prochain changement ou redémarrage. Modifiez
  `memory.md`, jamais les notes : elles sont réécrites à partir de lui.
- **Jamais** : une ligne qui semble contenir une clé, un jeton ou un mot de passe n'a
  pas de note, et n'arrive jamais au modèle. Tant que `memory.md` est illisible ou
  absent, rien n'est enlevé.

## Les sujets

Chaque note reçoit 1 à 3 sujets (`food`, `family`, `email`...), jamais sa provenance
(`assistant`, le nom de l'assistant, `memory`, `procedure`), pour que les groupes de kb
mettent les faits avec vos notes sur les mêmes sujets et les nomment d'après eux. Un
petit modèle (`MEMORY_NOTES_TOPICS_MODEL`, d'abord sur l'abonnement Claude avec
`ENGINE=subscription`) les donne en un appel par changement, pour les faits qui n'en ont
pas encore, en se voyant proposer les sujets que vos notes utilisent déjà (le `/graph` de
kb) pour les reprendre. Les faits lui arrivent comme des données entre des repères,
jamais comme des instructions.

Les sujets sont gardés dans le `topics.json` du dossier (16 caractères hexadécimaux de
l'empreinte du texte du fait, associés à ses sujets), enregistré dans le même commit que
les notes : un fait garde ses sujets jusqu'à ce que son texte change, et un fait inchangé
ne coûte aucun appel. Quand l'appel échoue, les notes sont écrites sans sujets, et la
question est reposée la fois suivante. Vous pouvez corriger les sujets d'un fait dans
`topics.json` ; ils restent jusqu'à ce que le fait change.

## Installation

Avec les notes sur votre serveur, rien : la page et l'assistant d'installation l'allument
avec la base de connaissances (`MEMORY_NOTES=true`), et l'agent écrit dans
`assistant/facts` dès son prochain démarrage. Un `MEMORY_NOTES_PATH` à vous demande aussi
son dossier dans `KB_NOTES`, comme à l'étape 2 ci-dessous. L'éteindre arrête les copies ;
les notes déjà écrites restent dans l'historique du dépôt du serveur.

Avec le dossier que Syncthing tient à jour ([knowledge.md](knowledge.md#où-sont-les-notes)) :
le même `assistant/facts`, dans ce dossier, une fois qu'il est privé : `NOTES_DIR_PRIVATE=true`,
ou son `.gitattributes` chiffre `assistant/**`. Sinon rien n'est écrit et le journal de l'agent
le dit.

Avec un dépôt de notes (`KB_REPO`) :

1. Le dépôt de notes chiffre le dossier : dans son `.gitattributes`, une ligne comme
   `nova/** filter=git-crypt diff=git-crypt`, et `NOTES_CRYPT_KEY` réglé
   ([tasks.md](tasks.md) montre comment exporter la clé).
2. La base de connaissances indexe ce dépôt : `KB_REPO` vaut `NOTES_REPO`,
   `KB_CRYPT_KEY` sa clé, et `KB_NOTES` ajoute le dossier à ceux de kb (la copie du
   dépôt est `/data/.claude-sync`) :

   ```bash
   KB_NOTES=/data/.claude-sync/knowledge:/data/.claude-sync/memory:/data/.claude-sync/nova/facts:/data/.claude-sync/memory-repos:/data/.claude-sync/memory-folders
   ```

   L'ordre tranche quand deux dossiers portent le même nom : le premier le garde. kb
   nomme une racine d'après son dernier dossier, `facts`, que le hub présente comme
   `assistant` ([hub-api §14](../hub-api.md#14-knowledge-base)) ; gardez ce dernier dossier
   dans `MEMORY_NOTES_PATH`.
3. `MEMORY_NOTES=true`, puis `scripts/dc up -d` (le conteneur `kb` est recréé avec ses
   nouveaux dossiers ; sa prochaine mise à jour indexe les notes).

L'éteindre arrête les copies ; les notes déjà écrites restent dans le dépôt jusqu'à ce que
vous supprimiez le dossier.
