# Lineup on the web

Lineup as an installable web app (PWA), for the computers that cannot run the native app
(a work computer without admin rights, for example). The agent serves the build at
`https://<AGENT_DOMAIN>/lineup/` and the app talks to the Hub API at `/hub/v1` on the same
origin. The design follows the native Lineup app's (tokens, screens, French copy, with English, Spanish and Simplified Chinese added); the API
is `docs/hub-api.md`; the operator's side, and the `GET /hub/v1/about` route the app reads
its assistant's name and features from, are in [docs/lineup-web.md](../../docs/lineup-web.md).

## The assistant's name and what the server offers

No word of the app names the assistant by itself: `shared/assistant.ts` keeps what
`GET /hub/v1/about` answered (`AboutProvider` asks once signed in), and copy that names the
assistant is a getter or a function calling `assistantName()`, `ofAssistant()` (« d’Ada »,
« de Sam ») or `thatAssistant()`. A sidebar place carries the `feature` it needs, and
`offers(feature)` hides what the server does not list. Tests name the assistant "Sam"
(`src/test/setup.ts`).

The user may turn a feature off on the hub (Réglages › Fonctionnalités, docs/hub-api.md
§2.5): `/about` then leaves it out, and the app hides all of it. A feature's routes are
wrapped by `gated()` in `app/routes.tsx` (a deep link lands on « … est coupée sur ton hub »
with « Rallumer » when the hub allows it); Aujourd’hui keeps what is on
(`offeredOverview`), and the palette and Recherche neither fetch nor search the rest
(`corpus.ts`). `/about` is read again when the window comes back to the front and right
after a switch. A demo or mock hub leaves `features` out: everything shows.

## Languages

Every word is in French, English, Spanish and Simplified Chinese, kept in each feature's
`copy.ts`: a `fr` table, and `en`, `es` and `zh` tables typed `typeof fr` (a key missing in
one language does not compile), exported as `localized({ fr, en, es, zh })` from
`shared/i18n.ts`, which reads the current language's table at
each access. Never copy part of a copy object into a module-level constant: it would keep
the first language read. The language is the device's choice (Réglages › Cet appareil ›
Langue, `languageChoice`), else the hub's (`/about`'s first language), else the browser's;
`AboutProvider` draws the app again when it changes. Dates, numbers, lists and plurals go
through `locale()`, `listOf()`, `pluralFr` / `pluralEn` / `pluralEs` and `shared/format.ts`. English
names the assistant with `assistantName()` and `assistantPossessive()` ("Sam’s"); the
French elision helpers are for the French tables only.

Tests run in French (`src/test/setup.ts`). `shared/copy.test.ts` checks that every table
has the same keys, each language's typography, and that no French is left in the others; each feature's `English.test.tsx` draws its
screens in English (`inEnglish()`) and checks with `frenchLeft()` (`src/test/english.ts`)
that no French is left once the hub's own data is cut out. `LINEUP_LANG=en npm run
screenshots` takes the screenshots in English (`es`, `zh` in Spanish and Chinese).

## Stack

Vite + React + TypeScript (strict), react-router, TanStack Query; plain CSS with the
design tokens as CSS variables. No UI kit. Versions are pinned exactly (`.npmrc`
`save-exact`).

## Structure

```
web/lineup/
├─ index.html, public/            manifest, icons
├─ sw/sw.js                       the service worker (vite.config.ts fills in its file list)
├─ scripts/screenshots.mjs        screenshots against a mock hub
└─ src/
   ├─ main.tsx                    mounts the app, registers the service worker (build only)
   ├─ app/
   │  ├─ links.ts                 EVERY URL path: the deep link table + path builders
   │  ├─ routes.tsx               the route tree, from each feature's routes.tsx
   │  └─ App.tsx                  providers (query client, session, scope, toasts) + router
   ├─ api/                        the typed Hub API client
   │  ├─ client.ts                request helper: token, Idempotency-Key, ETag, errors, 401
   │  ├─ errors.ts                HubError and the error codes of hub-api.md §1.1
   │  ├─ hub.ts                   the app's one client, bound to the stored token
   │  ├─ types.ts                 Space, Scope, Sources…
   │  └─ devices.ts, overview.ts, refresh.ts   one file per resource
   ├─ auth/                       token storage, session (pair, sign out, 401)
   ├─ design/                     tokens.css, base.css, components (ItemRow, ScopePicker,
   │                              FreshnessChip, Banner, ListDetail…), Icon, BandGauge
   ├─ shared/                     common copy, French dates and ages, freshness, scope,
   │                              toasts, hooks, useOverview
   ├─ shell/                      sidebar, the phone's tab bar and hubs, toolbar, palette, shortcuts
   └─ features/<name>/            one folder per feature: routes.tsx, copy.ts, screens, css
```

Features, all built: `today` (with the Perso hero card; its À traiter is the one "Needs you"
inbox, docs/hub-api.md §5.1: a session's prompts and the deployments waiting join it, and a
row opened here is read on every device, while `/about` lists `needs_you`), `pairing`,
`settings` (this device and « Déconnecter », À toi (the repositories and computers muted,
a sound per kind of notification), then the assistant's Relances, Sentinelle and Autorisations under
`/settings/followups`, `/settings/sentinel` and `/settings/approvals`), `dev` (pull requests, revues, pipelines, issues), `reminders`,
`handoffs`, `sessions`, `knowledge` (Savoir), `search`, and the Perso ones: `sport`
(programmes, exercise sheets, Historique, the log form at `/log/<id>`, the runner at
`/workout/<guide>/<session>` with its Bilan), `recipes` (Recettes and Guides, the overview
with scaled ingredients, the cooking stepper, and the recipe actions: add as a meal, edit,
delete, ask the assistant), `meals` (Journal alimentaire), `timers` (Minuteurs), `tasks`
(the assistant's tasks) and `mail` (Mails at `/mails`: the mail rules, paused or deleted, the
sender rules offered, and the last 30 days of what they did with Annuler, docs/hub-api.md
§25, shown while `/about` lists `mail_automations`), `watches` (Veilles at `/watches` and `/watch/<id>`: searches and prices followed across sites, offers grouped with their price history, made, paused and deleted there, docs/hub-api.md §26, shown while `/about` lists `watches`). Under Savoir in the sidebar, `night`: Portrait (what the assistant
learned about the user, docs/hub-api.md §21) and Rêves (its nights, §22), each shown while
`/about` lists `portrait` or `dreams`. Below them, `places`: Lieux (the places the phone
watches and the tasks run on arriving or leaving, docs/hub-api.md §15), shown while `/about`
lists `location`. The position history is never read on the web: the native app opens it
behind Face ID or Touch ID, and Lieux says so.

`usage` (Réglages › Bilan d’usage at `/settings/usage`, docs/hub-api.md §35): the screens and actions
used most and least, the slow loads and the retention, kept on the user's hub; shown while `/about`
lists `usage_analytics`.

`sessions/remote/MarkupEditor.tsx` (a pencil on each image attached to a session message): a
canvas editor for numbered pins, boxes and arrows with a note each, drawn through pointer
events (mouse, touch, pen). `markup.ts` holds the pure parts (the notes as the numbered list
that goes under the message, the sizes and the PNG-then-JPEG attempts that keep the flattened
image under the hub's 3.75 MB; `markup.test.ts`), `markupDraw.ts` the canvas drawing and the
re-encoding. Cancel keeps the picked image.

Shared and free for every feature: `design/Dialog.tsx` (sheet, confirmation, field error,
the grouped form classes of `dialog.css`), `design/Menu.tsx` (the « Plus » menu),
`design/HubImage.tsx` (a guide image or meal photo, loaded with the token through
`api/images.ts`), `shared/staging.ts` (a write held behind its « Annuler » toast for 5 s,
Ctrl+Z), `shared/keys.ts` (a screen's row keys: E, S, R, N, Suppr / Ctrl+⌫, Ctrl+Z; Ctrl
stands for ⌘, and N for ⌘N, which browsers keep for a new window), `shared/localValue.ts`
(a value kept on this device and shared by its tabs), `shared/persoState.ts` (the saved
workout run and the cooking steps) and `shared/timers.ts` (the kitchen timers, rung by the
timers feature's alarms, which the shell mounts once).

## URLs mirror the native deep links

A link the assistant sends opens the native app where it is installed (Universal Links) and this
app anywhere else, so the paths are the native app's deep links (`hub://…`):

| Native | Web |
|---|---|
| `hub://pr/<id>`, `review`, `run`, `issue`, `reminder`, `handoff`, `guide`, `log`, `note` | `/lineup/pr/<id>`, … |
| `hub://session/<id>?m=<index>` | `/lineup/session/<id>?m=<index>` |
| `hub://workout/<guideId>/<session>` | `/lineup/workout/<guideId>/<session>` |
| `hub://meals[/<YYYY-MM-DD>][?new=photo\|text]` | `/lineup/meals[/<day>][?new=…]` |
| `hub://today`, `hub://timers` | `/lineup/today`, `/lineup/timers` |
| `hub://portrait`, `hub://dreams` | `/lineup/portrait`, `/lineup/dreams` |
| `hub://places` | `/lineup/places` |
| `hub://pair?host=…&code=…` | `/lineup/pair?host=…&code=…` (fills the code in; the person confirms) |

The lists have the kind's root (`/lineup/pr`, `/lineup/reminder?space=pro`…) and the
app's own pages their own names (`/lineup/sport`, `/lineup/search`, `/lineup/settings`).
All of it is in `src/app/links.ts`; `links.test.ts` fails when a deep link reaches no
screen, and, where the native app's sources sit next to this folder
(`apple/App/Shared/Navigation/DeepLink.swift`), when they gain a kind this table lacks. Always build a link with
`paths.<kind>(…)`, never by hand.

## Adding a feature

Everything happens in `src/features/<name>/`; the shell, the sidebar and the route tree
already list every feature.

1. Replace the placeholder elements in `routes.tsx` with your screens. Keep the paths
   (`DEEP_LINKS.*`, `PAGES.*` from `app/links.ts`). A list with its detail uses
   `ListDetail` (`design/components.tsx`): two panes in a wide window, one in a narrow one.
2. Put every French string in the feature's `copy.ts` (typographic `’`, ` ` before
   `? ! : ;`, ` ` between a number and its unit; `shared/copy.test.ts` checks them).
3. Rows use `ItemRow` (they get J/K for free inside a `data-list` container), states
   `StatusGlyph` / `statusTone`, freshness `FreshnessChip`, empty states `EmptyState`.
4. Fetch with TanStack Query and the shared client (`hub` from `api/hub.ts`).
5. When the hub may leave it out, name it in `FEATURES` (`api/about.ts`, the name `/about`
   lists), wrap its routes with `gated()` in `app/routes.tsx`, set `feature` on its
   sidebar place, and check `offers()` wherever another screen leads to it.
6. Tests next to the code (`*.test.tsx`); `src/test/renderApp.tsx` renders the whole app
   at a path with `fetch` mocked, `src/test/fixtures.ts` loads the hub's answers
   from `src/test/responses/` (fictional data).

7. Review each new screen against the UI rubric in `apple/DESIGN.md` §20 (empty states
   with their action, toast or inline errors, loading / not paired / unavailable, feedback
   timing); it applies to the web app as it does to the native one.

A new sidebar entry, a new route outside a feature or a new deep link kind is a change to
`shell/places.ts` or `app/links.ts`: keep those small and say so in the PR.

## Usage analytics

One tracker, `shared/usage.ts`, sends how the app is used to the user's own hub and nowhere else
(docs/hub-api.md §35, docs/usage-analytics.md). It is hooked in three places and no screen is edited
for it: `useUsageTracking()` in the shell counts each route as a kind of screen (`screenOf` in
`shared/usageScreens.ts`: `pull_requests`, never `/pr/<id>`); `api/client.ts` times every GET and
reports one slower than 1.5 s as `api.<resource>`; `useOptimistic()` counts a write once it went
out when its call passes `action` (a slug such as `watch_pause`; add it at a call site to count it).

What it will never send: text. Names must fit the hub's slug (`[a-z][a-z0-9_.]{0,39}`) or the
event is dropped, there is no free-text field, and an item's id is never a name. Events wait in
memory and go in one batch 3 s after the first, at 20, or when the page is hidden; a failed post
is dropped, never retried; a `404` stops the tracker until `/about` stops listing
`usage_analytics` and lists it again. Nothing is sent while the server does not list it. The web
app has no push, so it sends no notification events (the native app does). Tests send nothing
unless they ask (`resetUsage({ suspend: false })`).

## Writes: optimistic, confirmed or queued

The rule is the native app's (`apple/DESIGN.md` §4.5 and §4.6, which hold the audit of
every action on both platforms):

- **Optimistic**: the cache changes at once, the request goes out, the answer replaces what
  was shown; a refusal or a failed request puts it back and the toast says why in one line
  ("Rappel « Pain » : pas enregistré · Hors ligne."). Use `useOptimistic()` from
  `shared/optimistic.ts` with `apply`, `send`, `settle` and, when other writes may land on
  the same query meanwhile, `rollback`. Wrap changes of a `HubResponse` with `inResponse`.
  Reversible writes behind an undo toast keep `shared/staging.ts`.
- **Queued**: a write that is safe to replay waits in the outbox (`shared/outbox.ts`, in
  `localStorage`) when it cannot reach the hub, and stays shown; pass its request as `queue: {
  request }` to `useOptimistic`, or, for a form that waits for the hub's answer, send it with
  `sendOrQueue` and close the form on `queued`. Safe means a create carrying its
  `Idempotency-Key` (a `POST` without one is never queued) or a write that sets a value. The
  rules are the native outbox's (ARCHITECTURE §5): only a request that never got the hub's own
  answer waits (offline, a timeout, a bare `404`, `408`, `429` or `5xx` from the proxy); a write
  on an item with a queued write goes after it; `OutboxRelay` replays in order when the app
  starts, when the browser is back online, when the window comes back and every 30 s. A replay
  the hub refuses (`412`, `409`, `422`…) is dropped, its screen reads the hub's copy again and
  the toast says "pas enregistré"; the web has no outbox screen, so nothing stays failed. One
  rule is the web's own: a write that waited more than a day is dropped unsent ("pas envoyé"),
  since the hub keeps an `Idempotency-Key` for 24 hours. The sidebar counts what waits;
  signing out or pairing again empties the outbox. Any other write that cannot reach the hub is
  rolled back with "Hors ligne".
- **Confirmed**: merge, approve, a deployment's review, anything sent to a person, to the
  assistant or to a Claude session, destructive or irreversible actions, sign-ins and
  security settings. Nothing changes before the answer; the control follows the feedback
  timing rule with `PendingButton` (`design/PendingButton.tsx`): nothing under ~100 ms,
  disabled up to 1 s, a spinner after (after ~200 ms with `expecting="seconds"`), the stage
  past 3 s, the width kept throughout.

What the web app does today, action by action:

| Area | Action | Kind | Web |
|---|---|---|---|
| Rappels | Fait, Reporter, Supprimer | Optimistic, undo | Staged (`useReminders`) |
| Rappels | Arrêter, Restaurer | Optimistic | Held |
| Rappels | Déplacer vers Pro ou Perso | Optimistic, queued | `useOptimistic`, queued offline |
| Rappels | Créer, Modifier | Optimistic, queued | Form waits for the hub (a `422` or `412` shows in it); offline `sendOrQueue`: the form closes, the reminder shows as it will be |
| Aujourd’hui | Row actions, Tout marquer lu | Optimistic, undo | Staged |
| Aujourd’hui | A row of À traiter opened (read on every device, `POST /overview/seen`) | Optimistic | `mutateOptimistic`, rolled back without a toast |
| Réglages › À toi | Couper ou réactiver un dépôt ou un ordinateur, son d’une catégorie | Optimistic | `useOptimistic` |
| Tâches | Passer, Annuler, Déplacer | Optimistic | Staged or held |
| Handoffs | Terminer, Annuler, Restaurer | Optimistic | `useOptimistic` |
| Handoffs | Supprimer | Optimistic, undo | Staged |
| Handoffs | Créer, Modifier | Optimistic | Form waits |
| Handoffs | Répondre, Envoyer à l’assistant | Confirmed | Waits |
| Dev | Lu, Acquitter, Mettre de côté, Ne plus suivre, Suivre, runs and issues | Optimistic, undo | Cache (`devWrites`) |
| Dev | Fusionner, Approuver, Relancer, Prête ou brouillon, Fermer, Rouvrir | Confirmed | `PendingButton` in the confirmation dialog |
| Dev | Commenter, Répondre, Approuver ou refuser un déploiement | Confirmed | `PendingButton` |
| Dev | Réagir, Confier à Claude, Envoyer à la session | Confirmed | Waits |
| Dépôts suivis | Pause (compte ou dépôt), suivre tout, follow kinds, réseau local | Optimistic | `useOptimistic` (a host refused for the local network also shows under its switch) |
| Dépôts suivis | Autoriser les actions d’un compte | Confirmed (security) | Waits: it may need a new sign-in |
| Dépôts suivis | Comptes, jetons, retirer | Confirmed | Waits |
| Sport, Recettes, Repas | Supprimer | Optimistic, undo | Staged |
| Sport | Créneaux de la semaine | Optimistic, queued | `useOptimistic`, the whole week queued offline |
| Sport, Repas | Noter, Modifier, Corriger l’estimation | Optimistic, queued | Form waits for the hub (a `422` shows in it); offline `sendOrQueue`: the form closes (a meal shows in its day; a session once sent) |
| Repas | Relancer l’estimation | Optimistic | `useOptimistic`; not queued: each try asks the model again |
| Discussion | Envoyer un message | Confirmed | Waits |
| Discussion | Approuver une carte, envoyer un email | Confirmed | `PendingButton` |
| Discussion | Répondre à un choix | Optimistic | The thread's own state (not a query), the same steps and toast (`rollbackLine`) |
| Réglages | Discussion principale; Sentinelle règle, Je le connais, Signaler, renommer; Comptes | Optimistic | `useOptimistic` |
| Réglages | Fonctionnalités, Autorisations et seuil, Relances et délai, déplacer une relance, Envoi de mails, règles de mail, tâches de zone, perte du téléphone, mode de mise à jour | Optimistic | `useOptimistic` (rolled back offline: a setting the hub must check now) |
| Réglages | Noms confidentiels | Optimistic, queued | `useOptimistic`, the whole list queued offline; a refused name stays in the field |
| Réglages | Rallumer une fonctionnalité coupée (depuis l’écran qu’elle cache) | Confirmed | Waits: the screen can only open once the hub turned it on |
| Réglages | Oublier, supprimer, révoquer, retirer, se déconnecter, raccourcir l’historique | Confirmed | Dialog, then waits |
| Réglages | Mises à jour, redémarrage, connecteurs, mots de passe, confiance, autorisations permanentes | Confirmed | Waits |
| Réglages › Bilan d’usage | Durée de conservation | Optimistic | `useOptimistic` |
| Réglages › Bilan d’usage | Effacer le bilan, couper le bilan | Confirmed | Dialog, then waits |
| Veilles | Pause, Reprendre | Optimistic | `useOptimistic` |
| Veilles | Supprimer | Confirmed | Dialog, then waits |
| Projets | Terminer une étape, retirer une étape proposée | Optimistic | `useOptimistic` |
| Projets | Ajouter une étape (form) | Optimistic | Form waits |
| Projets, Objectifs | Valider les étapes, Supprimer | Confirmed | Waits |
| Nuit | Garder ou écarter | Optimistic | `useOptimistic` |
| Nuit | Adopter, refuser, oublier | Confirmed | Waits |
| Sessions | Annuler un message | Optimistic, queued | `useOptimistic`, queued offline (a second cancel answers the same) |
| Sessions | Couper un ordinateur | Optimistic | `useOptimistic` |
| Sessions › Changements | Ajouter, résoudre, modifier, supprimer une note | Optimistic | `useNoteWrites` (shared with a PR's notes); a note refused because the changes moved stays with « Réessayer » |
| Sessions › Changements | Envoyer les notes… | Confirmed | `DraftSheet`, then `POST /sessions/remote/send` and `notes/sent` |
| Sessions › Fichiers | Ajouter un fichier… | Confirmed (passkey) | Waits: a confirmation that names the exact path, then `POST /sessions/{id}/files/upload` through `trusted`; never over an existing file (§8.21) |
| Sessions | Envoyer, démarrer, répondre à une demande, allumer un ordinateur | Confirmed (passkey) | Waits: a browser passes the hub's trusted-app check with a passkey step (`trusted`), which a write shown early could not wait for |

## Adding an endpoint

One file per resource in `src/api/` (`reminders.ts`, `dev.ts`…), typed from
`docs/hub-api.md`:

```ts
import { queryOptions } from '@tanstack/react-query';
import { newIdempotencyKey, type HubClient } from './client';
import type { Scope } from './types';

export interface Reminder { id: string; rev: string; title: string /* … */ }

export function listReminders(client: HubClient, space: Scope) {
  return client.request<{ reminders: Reminder[] }>('/reminders', { query: { space } });
}

export function remindersQuery(client: HubClient, space: Scope) {
  return queryOptions({ queryKey: ['reminders', space], queryFn: () => listReminders(client, space) });
}

// A write that may be retried takes its key once and passes it on every try.
export function markDone(client: HubClient, id: string, key = newIdempotencyKey()) {
  return client.request<{ reminder: Reminder }>(`/reminders/${encodeURIComponent(id)}/done`, {
    method: 'POST',
    idempotencyKey: key,
  });
}
```

What the helper does for you (`api/client.ts`):

- `Authorization: Bearer <token>` (pass `auth: false` only for pairing);
- `Idempotency-Key` on every non-GET (generated unless you pass one, `false` for none);
- `If-None-Match` with the last ETag of the same GET, a `304` answered from that copy
  (`send()` tells you `fromCache`); `ifMatch: rev` sends `If-Match: "<rev>"`;
- errors as `HubError` with `code` (`not_found`, `invalid` + `field`, `changed_elsewhere`
  + `current()`, `rate_limited` + `retryAfter`…, and `offline` / `timeout` for the
  network); `errorMessage()` in `shared/copy.ts` gives the French sentence of DESIGN §10;
- a `401` signs the device out and shows pairing (« Cet appareil n’est plus appairé. »).

## The token

Kept in `localStorage` (`lineup.session.v1`), for this origin only. IndexedDB would not
protect it better: both are readable by any script of the origin, so the risk is an XSS on
the hub's origin, which the server's CSP (`script-src 'self'`, no inline script, no third
party) keeps small. It is never put in a URL, a cookie or a log. « Déconnecter »
(Réglages) revokes the device on the server, then erases the token, the query cache, the
client's ETag copies and the service worker's API cache; a `401` does the same.

## The PWA

- `public/manifest.webmanifest`: name Lineup, `start_url` and `scope` `/lineup/`,
  standalone, the indigo tint as theme colour, 192 and 512 px icons and a maskable one.
- Icons are the native app's, resized and committed (192, 512 and 32 px any purpose;
  maskable 512 and the 180 px apple-touch icon).
- `sw/sw.js`: precaches the app shell at install, network-first for navigations (falling
  back to the cached `index.html` offline), cache-first for the hashed assets,
  network-first for `/hub/v1` GETs with the last good answer kept in `lineup-api` (served
  offline with `X-Lineup-Offline: 1`, which shows the offline banner). Pairing is never
  cached.
- `src/pwa.test.ts` checks the installability rules (Lighthouse's): manifest fields, the
  icon sizes from the PNG headers, the service worker's fetch handler.

The server (`src/lineup_agent/lineup_web.py`) serves `dist/` at `/lineup/` with an
`index.html` fallback for the app's routes, a year of cache for `assets/`, `no-cache` for
`index.html`, `sw.js` and the manifest, and a strict CSP (`default-src 'self'`, no
`unsafe-inline`). Without a build it answers `404`.

## Develop, build, test

Node 22 or later.

```bash
cd web/lineup
npm ci
npm run dev            # http://localhost:5173/lineup/, /hub/v1 proxied to LINEUP_HUB_URL
LINEUP_HUB_URL=https://agent.example.com npm run dev   # against your server (pair a new device)
npm run typecheck
npm test               # vitest (jsdom), times read in Europe/Paris
npm run build          # dist/
npm run preview        # http://localhost:4173/lineup/ (the build, with its service worker)
npm run screenshots    # after a build: screenshots/<screen>-<light|dark>-<width>.png
```

`LINEUP_HUB_URL` defaults to `http://127.0.0.1:8000` (a local `uvicorn
lineup_agent.main:app`). The dev server has no CSP; the production one does, so never add
an inline `<script>` or `<style>`: React's `style={…}` is fine (it goes through the CSSOM).

`npm run screenshots` answers `/hub/v1` from the fixtures and pins the clock to their day;
it needs a Chromium for Playwright (`npx playwright install chromium`) or uses the
installed Chrome (`LINEUP_BROWSER_CHANNEL=chrome`).

The agent's `Dockerfile` builds this folder in a `node:22.23.4-slim` stage and copies
`dist/` to `/app/web/lineup/dist`; CI runs the typecheck and the tests.
