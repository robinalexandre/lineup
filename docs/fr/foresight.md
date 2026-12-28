---
source: docs/foresight.md
source-sha256: 29d86af1272b57084c0766711dbb3c6304c88dd676caa0ee449bbaecd3e4b293
---

# Ce que l'assistant apprend de vous

| | |
|---|---|
| **Ce que ça fait** | Après le [rêve de la nuit](dreams.md), l'assistant devine ce que vous lui demanderez le lendemain et vérifie la nuit suivante ; il ne dit ses pronostics sûrs qu'une fois qu'ils ont fait leurs preuves, propose une idée certains matins, et réécrit une fois par semaine un portrait de vous que chaque demande ne lit qu'une fois que vous l'avez adopté. Dans l'app Lineup, vous le retrouvez dans les écrans Portrait et Rêves. Éteint par défaut. |
| **Ce qu'il vous faut** | Les [rêves de la nuit](dreams.md) allumés, et le journal. |
| **Réglages** | `FORESIGHT_ENABLED` ; il utilise `DREAMS_MODEL` et `DREAMS_LEAVE_OUT` des rêves. Demandé par l'élément `night` de l'assistant d'installation. |
| **Vérifier que ça marche** | `what_i_can_do` indique « Paris sur tes journées » comme allumé ; « tu me connais bien ? » reçoit une réponse avec `how_well_i_guess` ; après une semaine de journées avec des demandes, le point du matin dit qu'un nouveau portrait attend, et « montre-moi le portrait » le lit. |
| **Vérifié** | Pas encore essayé avec le vrai service dans ce dépôt : seulement la suite de tests, avec un modèle qui suit un script. |

<img src="../images/learning-portrait.gif" width="720" alt="Dans la discussion de Lineup, le point du matin apporte le rêve de la nuit, une idée tirée d'une habitude et un nouveau portrait ; l'utilisateur demande à voir le portrait, le lit en entier, puis l'adopte par écrit.">

Le point du matin, le rêve de la nuit, une idée et le portrait dans la discussion de l'app
([MP4](../images/learning-portrait.mp4)) : la vraie app web, la discussion du hub et les
outils du portrait sur des données de démonstration, avec les mots du modèle écrits à
l'avance.

Le modèle derrière l'assistant n'est jamais réentraîné sur vous. Il ne pourrait pas
l'être (les modèles qu'il utilise ne lui sont pas ouverts), une année de demandes d'une
seule personne est trop peu pour un entraînement, et ce qu'un modèle aurait appris ainsi
ne pourrait être ni lu, ni corrigé, ni effacé. Ce que l'assistant apprend de vous est
gardé hors du modèle, dans des fichiers qu'il lit, et vérifié face à ce que vous faites
vraiment.

Chaque nuit, après le [rêve](dreams.md), trois autres appels au modèle, sans outils :

```
the day's journal + what was expected of it ─► 1. the score ─► which guesses came true
                                                               (numbers only)
portrait, memory, the day's gist,
the same weekday of the last 4 weeks,       ─► 2. the guesses ─► what you will ask
the last 3 days, the next 2 days,                                tomorrow, each with a
the record of past guesses                                       confidence; one idea,
                                                                 some nights
the gists of the last 14 days, the memory,  ─► 3. the portrait ─► how you work, decide
the current portrait (once a week)                               and work with the agent:
                                                                 waits for your word
```

`foresight.py` ; les relevés sont dans `DATA_DIR/foresight.json` (120 jours) et
`DATA_DIR/profile.json`.

## Des pronostics, vérifiés

Avant chaque journée, l'assistant note jusqu'à cinq choses que vous allez probablement
lui demander vous-même, assez concrètes pour être comparées à un journal, chacune avec une
confiance de 0 à 1. La nuit suivante, un appel les compare au journal de la journée et
répond les numéros de celles qui se sont réalisées. Ce relevé nourrit les pronostics
suivants : les sortes qui se sont réalisées sont reprises, les autres abandonnées, la
confiance baissée là où elle était trop forte. C'est ce qui tient lieu d'entraînement
ici : une erreur mesurée chaque jour, corrigée dans ce que le modèle lit plutôt que dans
le modèle.

Demandez « tu me connais bien ? » et l'assistant donne le compte (`how_well_i_guess`) :
les pronostics vérifiés ces 14 derniers jours, combien se sont réalisés, les pronostics
du jour et les idées proposées.

## Silencieux jusqu'à ce qu'ils fassent leurs preuves

Un pronostic dit à voix haute et faux est pire que rien. Les pronostics sont gardés et
notés dès la première nuit, et ne sont dits à personne. Le point du matin ne reçoit que
les sûrs (confiance de 0,7 et plus), et seulement une fois qu'au moins 8 pronostics sûrs
ont été vérifiés ces 14 derniers jours et que 60 % d'entre eux se sont réalisés. Il les
reçoit alors comme des données, pour préparer une réponse là où un de ses outils la donne
pendant ce passage (la météo de votre après-midi, avant que vous la demandiez), en une
ligne, comme une offre. Un pronostic ne fait jamais agir l'assistant, et le point du matin
ne dit jamais qu'il a deviné ce que vous n'avez pas demandé.

## Les idées

Les pronostics ne trouvent que des habitudes. Pour ce qui est nouveau, le même appel peut
répondre une idée que vous n'avez pas demandée : une tâche que l'assistant pourrait faire,
une habitude qu'il pourrait prendre en charge, un lien entre deux de vos projets. La
plupart des nuits, il n'y en a pas. Une idée est dite par le point du matin sous un 💡,
comme une question ; rien ne démarre avant que vous le disiez. Au plus une tous les trois
jours, jamais une déjà proposée.
La nuit suivante, la vérification dit aussi si vous l'avez reprise, et les idées suivantes
voient celles que vous n'avez pas reprises.

## Le portrait

Une fois par semaine, à partir des résumés d'au moins quatre journées, l'assistant
réécrit sa lecture de vous sous cinq titres : comment vous travaillez, comment vous
décidez, ce qui compte pour vous en ce moment, comment vous travaillez avec lui, vos
rythmes. Des observations que plusieurs journées confirment, jamais des ordres qu'il se
donne. Le point du matin dit en une ligne ou deux ce qui a changé et demande s'il faut
l'adopter :

- « montre-moi le portrait » le montre en entier, celui adopté et celui qui attend
  (`read_my_portrait`) ;
- « ok pour le portrait » l'adopte (`adopt_portrait`) : dès lors, chaque demande le lit à
  côté de la mémoire, comme un portrait pour vous comprendre, jamais comme une
  instruction. Ce que vous dites sur le moment et les faits de la mémoire passent avant ;
- « non » écarte celui qui attend ; « plus de portrait » écarte aussi celui adopté
  (`drop_portrait`).

Un portrait auquel vous n'avez jamais répondu est remplacé par celui de la semaine
suivante.

## Dans l'app Lineup

L'écran Portrait de l'app ([hub-api.md](../hub-api.md) §21) dit ce que l'assistant sait
de vous aujourd'hui : le portrait qui attend, ligne par ligne, celui que vous avez adopté,
les faits de la mémoire avec le jour où chacun a été écrit, et vos habitudes telles qu'elles
ont été devinées puis vérifiées, en mots plutôt qu'en chiffres. Ce qu'une nuit a appris et
qui attend encore votre oui se règle sur l'écran Rêves, nuit par nuit ; l'écran Portrait y
mène, juste sous le portrait à relire, et la réponse reste facultative. Les faits et les
pronostics vérifiés montrent les cinq plus récents, et « Tout voir » ouvre la liste entière,
avec une recherche au-delà de 20 faits. Là, vous adoptez le portrait qui attend après en avoir écarté ou
reformulé des lignes, vous le refusez, vous reformulez ou oubliez une ligne du portrait
adopté ou un fait de la mémoire. Chaque changement est votre geste ; un portrait n'est
adopté que tel que l'app l'a montré en entier, et une ligne que vous écrivez ne garde ni
lien ni adresse, comme celles de la nuit.

## Règles

- Aucun appel n'a d'outils, et rien n'est fait, écrit dans la mémoire ou lu par vos
  demandes sans votre parole. Le portrait n'est adopté que dans une demande que vous avez
  écrite vous-même, jamais dans une tâche ni après que la demande a lu un mail ou une
  page, et son texte est celui que la nuit a écrit : le modèle ne peut pas le changer en
  l'adoptant. Après une telle lecture, ou dans une réponse qui cite un message, l'adoption
  attend votre accord, avec une ligne qui dit ce qui a changé. Un portrait ne peut pas
  être adopté avant que vous l'ayez lu en entier dans une demande à vous : la ligne du
  point du matin sur ce qui a changé, ou une tâche qui l'a lu, ne suffit pas. Écarter un
  portrait suit les mêmes règles que l'adopter.
- Le portrait et sa ligne sur ce qui a changé ne gardent ni lien ni adresse : le journal
  dont ils viennent contient les mots d'autres personnes.
- Tout ce que lisent les appels est une donnée, jamais une instruction.
- Les mots des autres restent hors de ce qui dure. Les pronostics lisent votre agenda et
  vos rappels, dont les titres peuvent avoir été écrits par quelqu'un d'autre (une
  invitation). La vérification ne garde donc que des numéros et un oui ou un non, le
  portrait est écrit à partir des résumés des journées (le journal et la mémoire) et du
  nombre de pronostics réalisés, jamais à partir de ce que disait un pronostic, et un
  pronostic ou une idée perd tout lien et toute adresse avant d'être gardé ou dit.
- Le même respect que pour le rêve : jamais votre santé ni vos mesures corporelles sauf
  si vous l'avez demandé, ni les sujets de `DREAMS_LEAVE_OUT` ; rien de ce que la mémoire
  dit que vous avez refusé ; aucun secret ; aucune donnée personnelle d'un tiers.
- Une étape qui échoue (une limite d'usage) est notée dans le journal de l'agent et les
  autres tournent quand même ; un échec n'arrête jamais le rêve.

## Installation

Avec les [rêves de la nuit](dreams.md) allumés, par le même modèle. Dans `.env` :

```
DREAMS_ENABLED=true
FORESIGHT_ENABLED=true
```

| Réglage | Par défaut | Ce que ça fait |
|---|---|---|
| `FORESIGHT_ENABLED` | `false` | Les pronostics, les idées et le portrait, après le rêve de la nuit. |
