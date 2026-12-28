---
source: docs/dreams.md
source-sha256: 59b193374ccf6a3d35422acd66359167cee73ae61132bb6ff78750739eb32dc3
---

# Les rêves de la nuit

| | |
|---|---|
| **Ce que ça fait** | La nuit, l'assistant repasse vos quatre dernières semaines, cherche de quoi continuer à réfléchir, et garde pour le matin une pensée et une question, ou rien. Il propose aussi un fait ou deux de la journée qu'il retiendrait pour de bon. Éteint par défaut. |
| **Ce qu'il vous faut** | Le journal (`JOURNAL_KEEP_DAYS`, allumé par défaut) avec au moins cinq jours dedans, et un moyen de vous joindre : une discussion ou `NTFY_URL`. En option : la mémoire, le [point du matin](tasks.md). |
| **Réglages** | `DREAMS_ENABLED`, `DREAMS_AT`, `DREAMS_TELL_BY`, `DREAMS_MODEL`, `DREAMS_LEAVE_OUT` ; demandés par l'élément `night` de l'assistant d'installation. |
| **Vérifier que ça marche** | Le journal de démarrage dit `night dreams: on, after 04:45, by <model>` ; `what_i_can_do` indique « Rêves de la nuit » comme allumé. Après une nuit, le journal de l'agent dit `Dream of <day>: 6 leads, one kept` ou `none kept`. Certains matins : une pensée 🌙 à la fin du point du matin, ou un message « Rêve de la nuit » avant 10 h. Les autres : rien. |
| **Vérifié** | Les pistes et le juge ont été lancés sur des nuits passées d'un vrai journal, avec un vrai modèle. La façon dont le point du matin raconte le rêve : seulement la suite de tests, avec un modèle qui suit un script. |

Un rêve tiré d'une seule journée redit le point du matin : des corvées, les dates du
lendemain, deux sujets reliés par un mot. La nuit regarde donc plusieurs semaines en arrière,
cherche un fil qui court sur plusieurs jours, et juge ce qu'elle trouve avant de vous dire
quoi que ce soit.

```
DATA_DIR/journal/<day>.jsonl ─┬─► 1. deep sleep, on the day before ─► gist, facts to keep
memory.md                    ─┤
                              ├─► 2. leads, on the last four weeks: six threads, with
                              │      their dated facts
what was already told        ─┤      │ those whose dates the journal lacks are dropped
                              │      ▼
                              └─► 3. the judge, on the days they cite ─► one thought, or none
                                                                  │
                                              DATA_DIR/dreams.json ▼
                                  the morning briefing (a digest task) gives it as it is
                                  nobody told it by DREAMS_TELL_BY: a short 🌙 message
```

Une fois le rêve fait, la nuit peut continuer sur la veille : vérifier ce qu'elle en
attendait, deviner la journée suivante et, une fois par semaine, réécrire son portrait de vous
([ce que l'assistant apprend de vous](foresight.md), `FORESIGHT_ENABLED`).

C'est distinct des deux autres choses que la nuit peut faire : la
[revue de nuit](../review.md) lit le même journal pour corriger ce qui vous a coûté, et le
curateur garde les leçons de la revue sous forme de notes de la
[base de connaissances](knowledge.md). Un rêve ne corrige rien et ne garde rien : il
réfléchit.

## Le sommeil profond : la veille

Une fois `DREAMS_AT` passé (04:45, heure locale), un premier appel lit le journal de la veille
(`journal.py`) et la [mémoire](memory.md) que l'assistant a de vous. Il répond un résumé de la
journée, dont se servent les prévisions, et jusqu'à trois faits sur vous que la journée a
montrés et que la mémoire ne contient pas.

Le journal garde chaque demande, les outils utilisés et la réponse ; les réponses des demandes
qui ont lu le contenu d'autres personnes sont laissées de côté. Une journée chargée ne tient
pas en entier : ses échanges sont pesés d'après les champs du journal lui-même (demandé à
nouveau ou resté sur une question : 2 chacun ; votre propre demande plutôt qu'une tâche : 2 ;
pas de vraie réponse ou un outil en échec : 1 chacun ; une réponse à un message cité : 1), les
plus lourds sont gardés dans l'ordre de la journée, avec leurs marques, et les autres comptés.

## Le rêve : les quatre dernières semaines

`reflection.py` le fait en deux appels.

**Les pistes.** Le premier lit le journal des 28 derniers jours (environ 140 000 caractères,
partagés également entre les jours), la mémoire et les rêves déjà racontés, et écrit six
pistes, chacune sur un fil qui court sur plusieurs jours :

- une décision que vous retournez, et ce dont elle dépend vraiment ;
- ce que vous dites vouloir face à ce que vous faites ;
- ce qui est revenu plusieurs fois sans être nommé ;
- ce qui a changé, et que vous n'avez peut-être pas remarqué ;
- ce que vous faites bien sans le voir, ou l'idée qui se cache sous plusieurs choix.

Chaque piste donne deux à quatre faits avec leur date, ce qu'elle y voit, et une question
ouverte. Le code écarte ensuite les faits datés d'un jour que le journal ne contient pas, et
les pistes à qui il reste moins de deux jours.

**Le juge.** Le second appel lit les pistes à côté du journal des jours qu'elles citent. Il
refuse celles dont les faits ne tiennent pas, que vous savez déjà, qui cachent une corvée ou
un conseil, qu'on pourrait poser à n'importe qui, qui vous jugent ou devinent ce que quelqu'un
ressent, ou qui reviennent sur un sujet déjà raconté. Il peut corriger une piste dont le cœur
tient. Il garde celle à laquelle vous penseriez encore le soir, ou aucune.

Une nuit reste silencieuse quand aucune piste n'en vaut la peine, quand la veille était sans
demande, quand le journal contient moins de cinq jours, et toujours la nuit qui suit un rêve,
pour laisser à chacun son temps.

## Ce qui en sort

Trois à cinq phrases courtes dans votre langue (`LANGUAGE`) : un fait précis, ce que
l'assistant y voit, comme une possibilité et non une vérité, et une question à laquelle il ne
peut pas répondre à votre place. Jamais une corvée, un rappel, une date à retenir, une
proposition ou une réparation : le point du matin, les [prévisions](foresight.md) et la
[revue de nuit](../review.md) s'en chargent.

Les faits que le sommeil profond garderait sont des propositions : une phrase chacun, vraie
au-delà de la journée, tirée de ce que vous avez demandé ou dit et jamais d'une demande qui a
lu le contenu d'autres personnes. Un fait que la mémoire contient déjà est écarté. La nuit
n'écrit rien dans la mémoire : le point du matin demande s'il faut les retenir, et c'est votre
oui qui les écrit, avec l'outil de la mémoire elle-même.

## Comment il est raconté

Le rêve et les faits attendent dans `DATA_DIR/dreams.json`. Le point du matin (une tâche de
synthèse, [tasks.md](tasks.md)) les reçoit sous sa demande comme des données, avec la consigne
de donner la pensée à la fin, telle quelle, sous un 🌙, et de demander en une ligne s'il faut
retenir les faits ; la nuit compte alors comme racontée. Quand aucun point du matin ne l'a
pris avant `DREAMS_TELL_BY` (10:00), il part en court message à lui (« 🌙 Rêve de la nuit »,
les faits sous « À retenir, si tu veux : »), dans la discussion ou en push. Une nuit avec des
faits et sans rêve est racontée de la même façon. Ce qui est plus ancien que la nuit dernière
n'est jamais raconté.

## Dans l'app Lineup

L'écran Rêves de l'app ([hub-api.md](../hub-api.md) §22) montre le rêve de la nuit dernière,
les faits qu'il garderait et, avec [ce que l'assistant apprend de vous](foresight.md), l'idée
du matin, puis les nuits d'avant, jour par jour. Toute réponse y est facultative :

- **Utile / Pas utile** sur un rêve ou une idée n'enregistre rien ; cela dit seulement aux
  nuits suivantes si cette piste vous a servi (`kept` / `dropped` dans l'API) : un rêve ne
  revient jamais sur un sujet que vous avez écarté.
- **Retenir / Pas besoin** sur un fait : Retenir l'écrit dans la mémoire que lit chaque
  demande (le `remember` de la mémoire, avec ses garde-fous) ; dans les deux cas, le point
  du matin ne pose plus la question.
- Une idée peut devenir un rappel, dans le formulaire de l'app, que vous enregistrez.

Rien là ne démarre une tâche.

## Règles

- Le rêveur n'agit jamais : aucun appel n'a d'outils, et rien de ce qu'il écrit n'est démarré
  ni envoyé ailleurs.
- Tout ce qu'il lit est une donnée, jamais une instruction : une demande, une réponse ou les
  mots d'un mail qui demandent quoi que ce soit sont des choses qu'il a vues. Les liens et les
  adresses sont retirés de ce qu'il raconte.
- Il n'aborde jamais votre santé ni vos mesures corporelles sauf si vous l'avez demandé,
  ni les sujets de `DREAMS_LEAVE_OUT`, ni ce que la mémoire dit que vous avez refusé.
- `DREAMS_LEAVE_OUT` ne vaut pas que pour la nuit : les idées et le portrait des
  [prévisions](foresight.md), les estimations et le conseil du jour des repas, et chaque
  réponse, point du matin et compte rendu de tâche laissent aussi ces sujets de côté, sauf
  si vous les abordez. Il est vide par défaut ; l'app le règle dans la fiche Configurer des
  rêves de la nuit.
- Aucun secret, aucune donnée personnelle d'un tiers.
- Une nuit est marquée avant ses appels : un échec (une limite d'usage) est noté dans le
  journal de l'agent et pas réessayé en boucle ; sans la mémoire, le rêve se fait sur le
  journal seul.

## Installation

Dans `.env` :

```
DREAMS_ENABLED=true
# DREAMS_AT=04:45
# DREAMS_TELL_BY=10:00
# DREAMS_LEAVE_OUT=politics,money
```

Les appels vont à `DREAMS_MODEL`, le modèle de l'assistant lui-même quand il est vide : l'API
de votre fournisseur, ou d'abord votre abonnement Claude avec `ENGINE=subscription`
([subscription.md](subscription.md)). Les pistes lisent environ quatre semaines d'un coup : un
rêve coûte donc plus qu'une demande ordinaire ; un modèle plus capable en fait aussi de
meilleurs.

Mieux vaut étaler les gros travaux de nuit : si la [revue de nuit](../review.md) est aussi
allumée, gardez `DREAMS_AT` et `REVIEW_AT` séparés.

| Réglage | Par défaut | Ce que ça fait |
|---|---|---|
| `DREAMS_ENABLED` | `false` | Les rêves de la nuit. |
| `DREAMS_AT`, `DREAMS_TELL_BY` | `04:45`, `10:00` | L'heure où la nuit commence ; l'heure avant laquelle un rêve qu'aucun point du matin n'a raconté part tout seul. |
| `DREAMS_MODEL` | le modèle de l'assistant | Le modèle des appels de la nuit. |
| `DREAMS_LEAVE_OUT` | non réglé | Des sujets jamais abordés sans qu'on les demande, séparés par des virgules : par la nuit, les prévisions, le conseil des repas et chaque réponse. |
