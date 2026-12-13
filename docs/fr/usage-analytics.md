---
source: docs/usage-analytics.md
source-sha256: 49c394c163abf5e52d29a917584a51c0d9bfa548e28e3cb4b76b867694e393f0
---

# Bilan d'usage

| | |
|---|---|
| **Ce que ça fait** | Garde, sur votre propre serveur, les écrans et actions des apps Lineup que vous utilisez, les chargements lents et si une notification vous a mené à l'écran qu'elle visait. Les Réglages ont un bilan simple : les écrans et actions les plus et les moins utilisés, les écrans les plus lents, et ce que sont devenues vos notifications. |
| **Ce qu'il vous faut** | Le hub pour l'app Lineup ([hub.md](hub.md)) : `HUB_ENABLED=true`. Rien d'autre : c'est allumé par défaut et vous le coupez dans l'app. |
| **Réglages** | `USAGE_ANALYTICS_ENABLED` (par défaut `true`) et `USAGE_RETENTION_DAYS` (par défaut `90`). Tous : [settings.md](../settings.md#usage-analytics). |
| **Vérifier que ça marche** | Utilisez l'app quelques minutes, puis ouvrez Réglages > Bilan d'usage : les écrans ouverts y sont listés, et `GET /hub/v1/usage/summary` répond avec les mêmes comptes. Le bilan se lit bien après quelques jours d'usage. |
| **Vérifié** | La suite de tests seulement, contre une app simulée : la liste autorisée, le stockage, le bilan et l'interrupteur. Le côté des apps n'a pas été lancé contre un vrai serveur depuis ce dépôt. |

## Ce qui est gardé, et ce qui ne l'est jamais

- **Des noms, des comptes et des durées seulement.** Un événement est un genre (un écran
  ouvert, une action utilisée, un chargement lent, une notification ouverte), un nom court
  comme `sessions`, `mark_done` ou `api.reminders`, une heure et, pour un chargement lent, le
  nombre de millisecondes qu'il a pris.
- **Jamais de contenu.** Ni message, ni mail, ni pull request, ni note, ni transcription, ni
  texte de recherche, ni titre d'élément, ni identifiant de ce que vous avez ouvert. Le serveur
  vérifie chaque événement contre une liste fixe (`usage_analytics.py`) : les genres, les champs
  de chaque genre, et un nom qui doit être un court identifiant en minuscules. Un champ que la
  liste ne connaît pas est refusé avec `422`, pas ignoré : une erreur dans une app ne peut pas y
  glisser du texte. `tests/test_usage_analytics.py` essaie du texte libre dans chaque champ et
  chaque nom.
- **Seulement sur ce serveur.** Les apps envoient leurs événements au serveur auquel elles sont
  appairées et à rien d'autre : ni au relais de Lineup, ni à nous, ni à un fournisseur de
  modèle. Ils sont gardés dans `HUB_DIR/usage.sqlite` (mode 600, à côté des autres bases du hub
  et dans sa sauvegarde). Aucun événement n'est écrit dans le journal ni dans les logs, et
  l'assistant ne les lit pas.
- **Quels événements.** Un écran s'affiche (par genre, `sessions`, jamais une session précise),
  une écriture que vous avez faite part (`mark_done`, `merge`), un chargement a pris plus de
  1,5 seconde (`api.reminders`), une notification a été ouverte et l'écran où elle a mené.
  L'app web n'a pas de notifications et n'envoie pas ce dernier genre.
- **Peu et léger.** Les apps mettent les événements en file et les envoient ensemble quelques
  secondes plus tard, jusqu'à 100 à la fois, et aussi quand elles passent en arrière-plan. Un
  envoi qui échoue est abandonné, jamais réessayé en boucle ; un événement envoyé deux fois
  n'est gardé qu'une fois.

## L'interrupteur et l'effacement

- **Interrupteur.** Réglages > Bilan d'usage a « Collecter l'usage » (ou Réglages >
  Fonctionnalités, comme toute fonctionnalité). Coupé : les apps n'envoient plus, les routes
  répondent `404` et **le serveur efface tout ce qu'il avait gardé**. Le rallumer repart de
  zéro. `USAGE_ANALYTICS_ENABLED=false` fait de même au démarrage, et supprime le fichier.
- **Effacement.** Les événements plus vieux que `USAGE_RETENTION_DAYS` (90 par défaut) sont
  effacés, toutes les heures et à chaque changement du choix. L'app propose 7, 30, 90, 180 et
  365 jours.
- **Effacer maintenant.** « Effacer le bilan », dans le même écran, supprime tous les
  événements d'un coup (`DELETE /hub/v1/usage`).

## Lire le bilan

- **Les plus et les moins utilisés.** Les écrans et actions vus au moins une fois dans la
  fenêtre choisie (7, 30 ou 90 jours). Un écran que vous n'avez jamais ouvert n'est pas listé :
  le serveur ne connaît pas le nom de ce que vous n'avez pas utilisé.
- **Lents.** Pour chaque ressource qui a pris plus de 1,5 seconde : combien de fois, la médiane
  et le dixième le plus lent.
- **Notifications.** Pour chaque genre de notification ouverte : combien de fois, et combien de
  fois l'écran visé s'est ouvert dans les 30 secondes qui suivent, sur le même appareil.

Une app plus ancienne, ou un serveur qui ne liste pas `usage_analytics`, n'envoie et n'affiche
rien ; cette app marche de même avec un serveur plus ancien ([compat.md](../compat.md)).

## L'API

[hub-api.md §35](../hub-api.md#35-usage-analytics) : `GET` et `PUT /usage/settings`,
`POST /usage/events`, `GET /usage/summary`, `DELETE /usage`.
