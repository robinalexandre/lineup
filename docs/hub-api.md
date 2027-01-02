# Hub API

The contract between the **Lineup** app (iPhone and Mac) and this agent: what the app may
rely on. The operator's guide is [hub.md](hub.md). The API, its settings and its modules
are named "hub" (`/hub/v1`, `HUB_*`, `hub*.py`, the `hub://` links).

The sections keep the numbers of the app's full contract, so a section this server does
not serve yet is missing here rather than renumbered. Served today: §1 (basics), §2
(devices, pairing and the optional features), §3 (the `space` field and `/settings`), §4 (freshness, for the
notes repository), §6 (reminders, handoffs and assistant tasks; signed runs with
`HUB_SIGNING`),
§9.1, §9.3 and §9.4 (guides, workout logs, timers and images, with `GUIDES_ENABLED`),
§9.2 and the meal photos of §9.4 (the food journal, with `MEALS_ENABLED`),
§9.5 (requests to the assistant), §7 (dev activity, with `HUB_DEV`), §10 (the copy of the
notes repository, and its GitHub webhook), §11 (push notifications), §14 (the knowledge
base),
§16 (the home sentinel), §17 (standing approvals), §18 (follow-ups), §20 (the chat), §21
(the portrait), §22 (the dreams) and §24 (the server's updates).
A route of the full contract that is not listed in §13 answers `404 not_found`, which the
app reads as "not set up on this server".

## 1. Basics

- **Base URL**: `<PUBLIC_URL>/hub/v1`. Every route answers `404` while `HUB_ENABLED` is
  off.
- **Format**: JSON, UTF-8, `Content-Type: application/json`. Request bodies may be sent
  with `Content-Encoding: gzip`.
- **Times**: instants are ISO 8601 UTC with a `Z` (`2026-11-26T14:32:05Z`). Local days
  are `YYYY-MM-DD`, local times `HH:MM`. A time zone is an IANA name (`Europe/Paris`).
- **Headers on every response**: `Cache-Control: no-store`, `Referrer-Policy:
  no-referrer`, `X-Robots-Tag: noindex, nofollow, noarchive`, `X-Frame-Options: DENY`,
  `X-Content-Type-Options: nosniff` and a `Content-Security-Policy` that allows nothing.
- **Language**: `detail` messages are in the caller's language when it asks for one
  (`?lang=`, else `Accept-Language`: `en`, `fr`, `es`, `zh`), else English. The errors of
  the screens that show the server's words (Features §2.5 and §2.8, Accounts §28, followed
  repositories §29) are in all four (`src/lineup_agent/hub_messages.py`); another one may
  stay English. The app still maps `code` to its own words where it has them.
- **Text fields** (names, titles): whitespace is folded to single spaces and control or
  format characters (NUL, bidi overrides, zero-width spaces) are dropped; the zero-width
  joiner is kept, and tag characters only inside a subdivision flag.
- A body holding `NaN`, `Infinity`, a number out of a double's range or a lone surrogate
  escape (`"\ud800"`) is malformed JSON (`400`).
- The routes are not listed in the OpenAPI schema.

### 1.1 Errors

Every error is `{"detail": string, "code": string, "field"?: string}`.

| Status | `code` | When |
|---|---|---|
| 400 | `bad_request` | Malformed JSON, unknown query value |
| 401 | `unauthorized` | Missing, unknown or revoked token |
| 403 | `forbidden` | The token's kind may not call this route (§2.1), a passkey route called by a native app, or a passkey ceremony from another address than the hub's (§2.7) |
| 403 | `passkey_required` | The position history from a browser without a live step-up token (§2.7) |
| 403 | `no_passkey` | The position history from a browser that has no passkey (§2.7) |
| 403 | `untrusted_pairing` | The position history from a native app paired with a browser's code (§2.7) |
| 403 | `proof_refused` | A wrong, expired or already used proof that it is the user (§2.12) |
| 409 | `proof_required`, `no_proof_key` | An action that needs the user's proof approved without one; a signature asked of a device without a key (§2.12, §20.5) |
| 429 | `proof_blocked` | Too many wrong codes, with `Retry-After` (§2.12) |
| 404 | `not_found` | Unknown route or id, or the feature is not configured or turned off (§2.5) |
| 409 | `not_set_up` | A feature the app cannot turn on: `missing` says what to do on the server (§2.5); an update on a server updated by hand (§24) |
| 409 | `not_available` | A feature's settings that need a part of the server's image it lacks, or a restart asked of a server nothing starts again (§2.8); and the Accounts' cases (§28) |
| 409 | `not_latest`, `busy` | An update of another release than the newest found, or while one is under way (§24) |
| 409 | `enrollment_closed` | A passkey enrolled outside the minutes after pairing, or a second one (§2.7) |
| 409 | `challenge_expired` | A passkey answer with no live challenge: expired, already used, or never asked (§2.7) |
| 409 | `no_passkey` | Passkey check options asked by a browser with no passkey for this address (§2.7) |
| 409 | `needs_domain`, `needs_https` | A passkey ceremony on a hub reached by an IP address, or over plain http (§2.7) |
| 409 | `ambiguous_note` | The hub would sign a handoff whose front matter a computer could read otherwise than the apps: a field twice, a line starting with `---` that is not exactly `---`, or a signed field whose spaces differ (§6). Fixed on a computer |
| 409 | `remote_off`, `no_runner`, `computer_off`, `no_repo` | A message or a new session for a computer turned off in the app, without a runner, turned off on its side, or offering no folder (§8.4) |
| 409 | `finished`, `answered`, `expired`, `canceled`, `not_queued`, `not_yours` | A remote command or prompt that already ended, or a runner's claim or report on a command another run holds (§8.4) |
| 412 | `changed_elsewhere` | `If-Match` does not match. The body also carries `current` (the item as it is now) |
| 413 | `too_large` | Body over the route's limit |
| 422 | `invalid` | Validation. `field` names the field when there is one |
| 428 | `precondition_required` | A route that only takes a write made against the version shown got no `If-Match` (`POST /handoffs/{id}/launch`) |
| 429 | `rate_limited` | Pairing attempts, passkey checks (§2.7), a feature's settings and their tests (§2.8), with `Retry-After` |
| 500 | `internal` | An error the server did not plan for (logged on the server) |
| 502 | `upstream` | GitHub or another service did not answer |
| 503 | `disabled` | A feature that needs a setting which is not set (push notifications) |

### 1.2 Conditional requests

- Every `GET` that returns JSON carries a weak `ETag` (a hash of the body). The client
  keeps it with its cached copy and sends `If-None-Match`; an unchanged resource answers
  `304` with no body.
- An item stored in the notes repository carries `rev`: the git blob sha of its file. A
  write on it sends `If-Match: "<rev>"`; a mismatch answers `412` with `current`.

### 1.3 Idempotent creation

A `POST` that creates something accepts `Idempotency-Key: <uuid>`. The server keeps the
key and its response for 24 hours and replays the response on a repeat.

- Keys are scoped to the calling device and are 1 to 100 letters, digits or `. _ : -`
  (else `400`). A replay carries `Idempotent-Replayed: true`.
- Only successful answers are kept: a retry after a `4xx` runs again.
- A repeat sent while the first request still runs waits for it, then gets its answer.
- A key already used on another route or method, or with another body, answers `422
  invalid` with `field: "Idempotency-Key"`.
- `POST /pairing-codes` ignores the header: a replay would need the code kept in clear,
  and minting twice is harmless.

### 1.5 Limits

Request bodies are at most 32 KiB, as sent and once inflated.

## 2. Authentication

### 2.1 Tokens

One bearer token per device: `Authorization: Bearer hub_<43 url-safe characters>`.

- The server stores only `sha256(token)` (in `HUB_DIR/hub.sqlite`, readable by the
  agent's user only) and compares in constant time. The token is shown once, in the
  pairing response.
- A token has a **kind**: `app` (the Lineup app, every route), `uploader` (a computer's
  hook that uploads coding sessions; only `GET /devices/me` today) or `runner` (a
  computer's session runner, §8.4: its own computer's queue under
  `/sessions/remote/runner/` and `GET /devices/me`, nothing else). An older app may list a
  `runner` device in `GET /devices`: it shows an unknown kind as it shows an uploader.
- `AGENT_API_TOKEN` is accepted on `POST /pairing-codes` only.
- A connected tool's token (`hub_mcp_<43 url-safe characters>`, §39) is no device's: it opens
  `POST /mcp` and no other route, and no other token opens that one.
- Each authenticated request updates `last_seen_at` (at most once a minute).

### 2.2 Pairing

| Method + path | Auth | Request | Response |
|---|---|---|---|
| `POST /pairing-codes` | `AGENT_API_TOKEN` bearer, or an `app` device | `{"kind": "app" \| "uploader" \| "runner", "name"?: string}` (the assistant's pairing tool mints `app` and `uploader` codes only) | `201 {"code": string, "expires_at": instant, "pair_url": "hub://pair?host=<host>&code=<code>", "trusted": bool}` |
| `POST /devices/pair` | none (rate limited: 5 codes tried per minute per address; each live code locked after 100 000 wrong codes from anyone) | `{"code": string, "name"?: string (1-60), "platform": "ios" \| "macos" \| "windows" \| "linux", "machine"?: string \| null, "app_version"?: string, "client"?: "web" \| "native"}` | `201 {"device": Device, "token": string}` |

- A code is 10 characters from an unambiguous alphabet, valid 10 minutes, usable once.
  Only its hash is stored. A wrong, used or expired code answers `404`. It may be typed
  in lower case, with spaces or dashes.
- The address the limit counts is the caller's, from `X-Forwarded-For` when the reverse
  proxy is trusted (`FORWARDED_ALLOW_IPS`, [hub.md](hub.md)); an IPv6 caller is counted by
  its /64. Every code tried spends its address's budget; a `422`, or a `429` from that
  budget, spends nothing.
- Each wrong code counts one failure against every live code, since it cannot say which
  one it aimed at; a code with 100 000 failures is locked (`404`, as a wrong one).
- Without a `name`, the device takes the one given with the code, else its platform's
  ("iPhone", "Mac", "Windows PC", "Linux").
- The first device is paired with a code minted with `AGENT_API_TOKEN`, or by the agent's
  tool `send_hub_pairing_link`, whose `hub://pair` link the code writes under the reply,
  out of the model's sight ([hub.md](hub.md#pairing-the-first-device)). Later devices are
  paired from an already paired one.
- `machine` is the computer's sync name (`mac`, `work-laptop`). It is `null` on an
  iPhone, which counts as `iphone` wherever a note names the machine it is from or for.
- A device paired from a browser is a **web** device (`client: "web"`): the web app says
  so, and a request carrying `Origin` or the Fetch metadata headers (`Sec-Fetch-Mode`,
  `Sec-Fetch-Site`), which every browser sends and no script can leave out, is one
  whatever its body says. Anything else is `native`. A web device reads past positions
  only after a passkey check (§2.7).
- A code is **trusted** when the agent minted it, or an `app` device that is native and
  itself paired with a trusted code; a browser's code never is. The device a code pairs
  inherits it (`trusted`). Only a trusted device reads past positions, and only a trusted
  web device may enroll a passkey: a stolen web session cannot pair a native app, or a
  browser of its own, to read them (§2.7).

### 2.3 Devices

| Method + path | Request | Response |
|---|---|---|
| `GET /devices` | | `{"devices": [Device]}`: live devices, last seen first, then those unpaired in the last 30 days |
| `GET /devices/me` | | `{"device": Device}` |
| `PATCH /devices/me` | `{"name"?, "machine"?, "app_version"?}` | `{"device": Device}` |
| `DELETE /devices/{id}?cascade=true` | | `204`. Sets `revoked_at`; the token stops working at once, and so do the pairing codes the device minted that are not used yet. With `cascade=true`, the devices it paired (`paired_by`) are revoked too, and the ones those paired. Deleting oneself unpairs |

```json
Device = {
  "id": "d_3f9a1c2b",
  "name": "Sam's iPhone",
  "kind": "app",
  "platform": "ios",
  "machine": null,
  "app_version": "1.0 (12)",
  "created_at": "2026-11-26T09:00:00Z",
  "last_seen_at": "2026-11-26T14:32:00Z",
  "revoked_at": null,
  "paired_by": "agent",
  "push": {"registered": true, "environment": "production"},
  "client": "native",
  "trusted": true,
  "passkeys": 0,
  "is_me": true
}
```

`paired_by` is the id of the device that minted the code this one paired with, or
`agent` (a code from `AGENT_API_TOKEN` or the pairing tool). `client`, `trusted` and
`passkeys` (how many it enrolled): §2.2 and §2.7. Revoking a device deletes its passkeys.

### 2.4 About the hub

`GET /about`, with or without a token (the app calls it before pairing):

```json
{"assistant_name": "Nova", "languages": ["en", "fr", "es", "zh"], "features": ["devices", "push", "settings"], "api_level": 1, "version": "1.4.0"}
```

- `api_level`: what the app may rely on beyond `features` ([compat.md](compat.md#api-levels)).
  Absent on a server of 1.3.0 or before: read it as 0.
- `version`: the server's release, only when the call carries an `app` token: a stranger
  cannot tell which release runs there. Absent on 1.3.0 and before.
- `assistant_face`: the picture the user chose for the assistant (§44), read at
  `GET /assistant/faces/{assistant_face}`; only when the call carries an `app` token, and
  absent without a face (the apps then draw the name's initial) and before level 8.
- `assistant_expressions`: the chosen face's expressions, each one's picture (§44.1); to a
  paired app only, absent for a face that has none and before level 9.
- `assistant_expression_motions`: how the face moves as it takes one of these expressions,
  for those that move only (`{"wink": "wink"}`, §44.1); absent without any and before level 10.
- `languages`: the server's `LANGUAGE` first, then the others it speaks.
- `features`: the resources this hub serves, so the app offers only those screens. A
  route of a feature not listed answers `404 not_found`. `devices`, `settings` and
  `overview` (§5, built from what the others serve) are always there; every other name
  is an optional feature (§2.5), listed while the server runs it and the user did not
  turn it off. Today: `push` with `HUB_PUSH` on,
  `reminders`, `handoffs` and `tasks` (§6) with a notes repository, `requests` (§9.5)
  with a chat the assistant answers in (the app's own, `HUB_CHAT`, on by default;
  Telegram or WhatsApp), `jobs` (a handoff sent to a coding job, §6.2) with coding jobs on, `kb`
  and `knowledge` (§14, the native and the web app's names for it) with `KB_URL` and
  kb's token, `guides` (§9.1) with `GUIDES_ENABLED`, `meals` (§9.2) with
  `MEALS_ENABLED`, `watches` (§26) and `watches_radius_m` (a place's radius in metres,
  §26) and `watches_visited` (the sites a watch's runs reached, §26) with `WATCHES_ENABLED`, `location` (§15) with `LOCATION_ENABLED`, `handoff_signing` (signed
  run notes, §6.2) with `HUB_SIGNING` and a notes repository, `sessions` (§8) and
  `sessions_remote` (talking to a session from the app, §8.4) and `sessions_usage` (the
  Claude plan's gauges and each session's estimated cost, §8.3 and §8.6) and
  `sessions_live_state` (the live state of terminal sessions, §8.7) and `sessions_plan`
  (Claude's plan on a session, §8.3 and §8.4) and `sessions_pr_links_manual` (a PR linked to
  a session or unlinked by hand, §8.8) and `computers_status` (each computer's battery, CPU,
  memory and disk, §8.9) and `computers_power` (each computer's state, woken and put to sleep
  from Settings › Devices, §8.9) and `computers_setup` (a computer added from the app in one
  line, §8.11) and `sessions_last_reply` (the start of Claude's latest reply on
  each session, §8.3) and `sessions_alerts` (a push when a run or a terminal session ends, and
  each device's delivery rules, §11.3, with `HUB_PUSH` on) and `sessions_shell` (a `!` command run in a session's folder, each
  computer turning it on itself, §8.4) and `sessions_quick_commands` (saved quick commands per
  repo for that `!` mode, §8.4) and `sessions_agents` (each session's coding agent, and new
  sessions with Codex where a computer has it, §8.4) and `handoff_sessions` (an open handoff
  started as a session with the agent picked, §6.2, with `handoffs`) and `sessions_status` (a session's own one-line status and phase, §8.20) and `sessions_manage` (a session renamed,
  pinned, archived, annotated and deleted from the hub, §8.3) and `sessions_race` (one prompt raced by
  several agents or models, compared, one kept, §8.10) and `sessions_changes` (each session's
  changes in its folder, and the user's notes on them, §8.12) and `sessions_worktrees` (a
  computer's worktrees listed and removed on demand, §8.13) and `computers_clis` (a computer's
  agent programs, their sign-in and update, its checks and log, §8.18) and `computers_mcp` (its MCP
  servers and skills, and an off switch for the runs the app starts, §8.23) and `computers_accounts` (several
  accounts per agent on a computer, the active one switched from a trusted device, §8.27) and `sessions_stats` (the agent
  time, sessions started and pull requests per week, computer and repository, §8.27) and `sessions_dev_servers` (a session's dev servers, opened at the
  computer's own address, §8.15) and `sessions_git` (commit, push and open a pull request from a session's folder, §8.19) and `sessions_files` (a session's files listed, opened and
  added to, §8.21) and `sessions_terminal` (an interactive terminal in a session's
  folder, each computer turning it on itself, §8.22) and `sessions_rewind` (a session rewound to
  one of its messages, files included, and forked from there, §8.25) and `sessions_slash` (a
  session's commands and skills for the `/` menu, §8.26) and `sessions_saved_prompts` (prompts
  saved per repository or for all, §8.26) and `sessions_from_issue` (a session
  started from an issue or a pull request on a chosen base, §8.4) with `HUB_SESSIONS`,
  `dev_to_session` (a PR's or a run's failure sent to its session, §8.5) and `dev_batch_send`
  (several of its items in one message, §8.5) with both
  `HUB_SESSIONS` and the dev activity, `dev` (§7) with `HUB_DEV` and a notes repository,
  `dev_pr_files` (a GitHub PR's changed files, §7.1), `dev_pr_notes` (review notes pinned
  on them, §7.6), `dev_pr_actions` (its conversation
  and its actions, §7.4), `dev_auto_merge` (GitHub's auto-merge turned on or off, §7.4),
  `dev_force_merge` (a PR merged before its branch rules are met, §7.4),
  `dev_deployments` (deployments waiting for a review, §7.5) and `dev_run_approvals` (runs
  GitHub holds until someone approves them, §7.5) with
  `dev` and the server's GitHub token, `chat` (§20) with
  `HUB_CHAT` (on by default), `portrait` (§21) with a memory or foresight, `dreams`
  (§22) while the night dreams run, `autonomy` (§17), `followups` (§18) and
  `sentinel` (§16) when the server runs them, `mail_folders` (§23) and `mail_automations`
  (§25, the Mails screen: standing approvals on and a mailbox with write access; off
  whenever `autonomy` is), `mail_send` (§27) with `MAIL_SEND` and a mailbox that can send,
  `accounts` (§28, with `ACCOUNTS_IN_APP`, on by default), `models` (§36, with
  `MODELS_IN_APP`, on by default), `mcp_server` (§39, other tools over MCP, with
  `CONNECTED_TOOLS`, on by default), `payments` (§45, with `PAYMENTS_ENABLED`, off by
  default), and `main_channels` (§20.8)
  whenever the
  hub runs (no switch: the setting is only shown with at least two chats set up).
- The app reads it again when it comes to the foreground, after it switches a feature,
  and on a silent push whose `changed` holds `features` (§11.2).
- `relay_hub`: with `HUB_PUSH=relay`, once the hub is registered with the relay, its id
  there (`h_…`, §11.4), and only when the call carries an `app` token. Not a secret, but
  the app shows only the relayed pushes that carry it, so it keeps the id only from an
  answer to its own token over https. Absent otherwise.
- Nothing else: no device, no setting, nothing about the user but the assistant's name.
- Older and newer apps read the same answer: an app skips a field it does not know, and
  checks `api_level` or `features` before calling what they bring ([compat.md](compat.md)).

### 2.5 Optional features

The user may turn an optional feature off in the app (Settings > Features) and on again
later. Off, it leaves `GET /about`, its routes answer `404 not_found` and the app hides
every screen, tab, card, widget, shortcut and notification action of it; its data stays
where it is, so turning it on again brings everything back.

| Method + path | Request | Response |
|---|---|---|
| `GET /features` | | `{"features": [FeatureState], "restart": {"available": bool, "needed": bool}}`, in the order of the list below |
| `PUT /features/{name}` | `{"on": bool}` | `{"feature": FeatureState}` |

`restart` (API level 5): `needed` when a switch or a setting waits for the server's next
start, `available` when `POST /restart` (§2.8) may start it again; the app then offers a
**Restart** button. Absent from an older hub.

```json
FeatureState = {
  "configure": null,
  "not_in_app": null,
  "name": "meals",
  "label": "Food journal",
  "setting": "MEALS_ENABLED",
  "on": true,
  "default": true,
  "served": true,
  "switchable": true,
  "missing": null,
  "restart_needed": false,
  "set_in": "app",
  "description": "Meals noted with a photo or a few words, and the day's totals.",
  "group": "health_outdoors",
  "group_label": "Health, sport, outdoors",
  "doc": "meals.md"
}
```

- `label`, `missing`, `description` and `group_label` are in the language of `?lang=`
  (`en`, `fr`), else the first of `Accept-Language` the server speaks, else its `LANGUAGE`.
- `description`: what it does, in one short line of its own. `group` and `group_label`: the
  group of the setup it belongs to (one of the ten of §2.6, `feature_groups.py`), so the app
  lists the features as the setup does; `doc`: its page under `docs/`. All four may be
  absent or `null` from a hub that predates them: the app then lists the feature under no
  group and without a line.
- `set_in`: where the user turns it on and off once it is set up. `app`: this list, when
  `switchable`. `device`: on each device, in the app's notification settings (`push`).
  `server`: only in the server's `.env` (`handoff_signing`: a signed note runs on the
  user's computers by itself, so a lost phone must never turn it on). A hub of 1.5.0 before
  API level 5 also said `server` for what the setup offers besides (`telegram`, `ntfy`,
  `voice_messages`, `icloud`, `drives`, `pictures`, `home_devices`, `home_assistant`,
  `outdoor`, `place_names`, `departure_check`, `hosting`, `connectors`, `web_pages`,
  `investigations`); from level 5 they are switched here and set up from their sheet
  (§2.8). A hub that predates the field is read as `device` for `push` and `app`
  otherwise. None of these is ever in `GET /about`: no screen of the app depends on them.
- `configure` (API level 5): the feature has a Configure sheet (§2.8), else `null`:
  `{"what": "A bot from @BotFather and your chat ID.", "configured": bool, "available":
  bool, "test": bool, "applies": "live" | "restart"}`. `what` says what it needs in one
  short line, for the row; `configured`, whether that is there (`.env` or the sheet);
  `available`, false when the server's image lacks the part it needs (`not_in_app` then
  says which); `test`, whether `POST /features/{name}/test` checks the connection;
  `applies`, whether a change applies at once or at the next start.
- `not_in_app` (API level 5): why the app cannot turn it on, when neither a switch nor a
  sheet can (`handoff_signing`; `kb`, `jobs`, `browser` and `whatsapp`, containers added on
  the server), else `null`.
- How the app reads one, in this order: `set_in` `device`, a button to the notification
  settings; `configure` set and `available`, a switch and a **Configure** action: off and
  not `configured`, the switch opens the sheet, saved it turns the feature on (`PUT
  /features/{name}`), and the row says `configure.what`; `missing` set, it is still to
  connect (say `missing`, or `not_in_app` when set, link `doc`); `switchable`, a switch on
  `on`; otherwise its state, on or off, without a switch (a hub may serve a feature and
  still not let the app switch it). A feature served is never shown as one to set up.
- `on`: the user's choice, else the setting (`default`, what `.env` says). `served`: in
  `GET /about` now.
- `switchable`: the app may turn it on and off without a new secret. A feature whose
  setting is a plain on/off (`MEALS_ENABLED`, `GUIDES_ENABLED`, `STANDING_APPROVALS`,
  `FOLLOW_UPS`, `SENTINEL`, `HUB_SESSIONS`, `HUB_DEV`) is switchable when the rest of what it needs is set; one that
  needs a service or a secret (`NOTES_REPO`, `KB_URL`, a chat, coding jobs) is switchable
  once the server runs it, to hide it and show it again. Otherwise `missing` says what to
  do on the server, and `PUT` answers `409 not_set_up` with that sentence in `missing`.
  `push` is set on each device (§11.1) and `handoff_signing` (`HUB_SIGNING`) only in the
  server's `.env`: `PUT` answers `400`, and `features.json` does not change them.
- `restart_needed`: the change is kept, but part of it waits for the server's next
  start. Turned on, a feature the server did not start shows at once where it can (the
  guides and the meals start for the app; the assistant's own tools for them come with
  the next start), else at the next start. Turned off, it is hidden at once; standing
  approvals stop applying at once, and what the assistant does with the others (its
  tools, its watch) stops at the next start.
- The assistant's own features are listed too, never in `GET /about` but `dreams`, which
  has a screen (§22) and is listed there while it runs: `dreams`, `foresight`
  (`DREAMS_ENABLED`, `FORESIGHT_ENABLED`), `mail_realtime` (`MAIL_REALTIME`, new mail
  told as it arrives), `memory_notes` (`MEMORY_NOTES`, the memory on the knowledge map),
  `kb_pictures` (`KB_PICTURES`, the useful pictures of the chat kept in the notes),
  `kb_session_notes` (`KB_SESSION_NOTES`, notes from the coding sessions, §14.8),
  `kb_save_notes` (`KB_SAVE_NOTES`, a note the user asks the assistant for), `kb_chat_notes`
  (`KB_CHAT_NOTES`, notes from the conversations with it), `kb_merge_notes` (`KB_MERGE_NOTES`,
  notes on one subject brought together, §14.9, listed in `GET /about` while it runs),
  `workouts`
  (Withings), `investments` (Trade Republic), `car`, `cameras`, `router`, `leaving_home`
  and `leaving_home_wifi` (the departure check started by the home zone or the Wi-Fi,
  `DEPARTURE_ON_LEAVING_HOME`, `DEPARTURE_WIFI_MINUTES`), `voice_replies` (ElevenLabs),
  `browser` and `whatsapp`. For them `served` says whether the server runs it now, and
  every switch applies at its next start (`restart_needed`). One with a plain on/off is
  switchable when the rest is set; another is switchable once `.env` sets it up, and
  turning it off blanks its setting at startup (`CAR_PROVIDER`, `ELEVENLABS_API_KEY`...)
  until it is turned on again.
- `whatsapp` (`WAHA_URL`) and `browser` need a service next to the agent. Where a warden
  runs them (`deploy/hostinger.yml`, `SERVICE_SWITCHES_DIR`), they are `switchable` as
  soon as the server's image can run them: `PUT` asks the warden to turn the service on
  or off, answers `on` as asked with `restart_needed: true`, and the agent starts again by
  itself within seconds with the settings the warden wrote (`served` then follows).
  Elsewhere they behave as the other assistant features above.
- The choices are kept in `HUB_DIR/features.json` (mode 600) and win over `.env` at
  startup too: `.env` stays the default for a feature the app never switched.

Two routes go with those two features, for the app's Settings > Features:

| Method + path | Request | Response |
|---|---|---|
| `GET /whatsapp/link` | | `{"state": "linked" \| "scan" \| "starting" \| "failed", "qr": "data:image/png;base64,…" \| null, "chat": bool}`; `404` while WhatsApp is off, `503` while WAHA does not answer |
| `POST /browser/door` | `{}` | `{"link": "https://<server>:8443/browser-door/open?code=…", "expires_in": 600}`; `404` where the browser's page has a login of its own |

- `GET /whatsapp/link` starts WAHA's session when it is not running and gives its QR code
  while `state` is `scan`: scanned from WhatsApp > Linked devices, it links the number.
  Read it again every few seconds until `linked`. `chat`: the agent talks in WhatsApp
  (`WHATSAPP_CHAT_ID` set; on the warden's deploy it learns the number once linked).
- `POST /browser/door`'s link opens the remote browser's page once, within ten minutes,
  for the browser that opens it (a cookie of twelve hours); open it at once.
- `PUT` needs an `app` token; each change is logged with the device that made it, and
  sends the other devices a silent refresh with `changed: ["features"]`.

**Adding a feature.** Every optional feature the app checks for is one `Feature` in
`FEATURES` (`src/lineup_agent/hub_features.py`), and its module adds its name
to `app.state.hub_features` once it runs:

```text
Feature(
    "meals",                                  # its name in GET /about
    "MEALS_ENABLED",                          # the setting that turns it on
    {"en": "Food journal", "fr": "Journal alimentaire"},  # its name for the user
    _wizard("Needs MEALS_ENABLED", "Il faut MEALS_ENABLED"),  # what to do on the server
    paths=("/meals", "/meal-photos"),         # its routes, 404 while it is off
    requires=None,                            # what else a boolean setting needs, if any
),
```

A feature of the assistant alone sets `runs=lambda s: ...` (whether it runs with these
settings) instead of `paths`, and, when its setting is not a plain on/off, `off={...}`
(the settings that turn it off at startup).

A name no `Feature` claims is still listed as it runs, but the user cannot turn it off:
register it. `tests/test_hub_features.py` checks that every route of a feature's module
belongs to it.

### 2.6 Still to connect

The setup (its page, or `scripts/setup.py`) offers everything Lineup does in ten groups
(`src/lineup_agent/feature_groups.py`). What needs no secret is turned on at once; what
needs an account, a key or a login (mail, a calendar, a drive, a Telegram bot...) never
holds the setup up: it is kept in `WANTED_FEATURES` as chosen but not connected, and this
route lists it until it is connected, so the app can say "3 things to connect".

| Method + path | Request | Response |
|---|---|---|
| `GET /to-connect` | | `{"count": int, "items": [ToConnect]}`, in the groups' order |

```json
ToConnect = {
  "key": "mail",
  "label": "Mail, new mail and follow-ups",
  "group": "mail_calendar",
  "group_label": "Mail and calendar",
  "wizard": "mail",
  "doc": "mail-calendar.md"
}
```

- An item leaves the list once one of the settings it comes with is set (`MAIL_ACCOUNTS`
  for `mail`, `CALDAV_URL` for `calendar`...), read in `.env` as the server started; a
  feature the user turned off in the app (§2.5) is not one to connect again. Nothing else
  changes `WANTED_FEATURES`; the wizard drops what is connected when it runs again.
- `label` and `group_label` follow the language rules of §2.5.
- `wizard`: the entry of the wizard's menu that connects it (`sudo lineup setup
  --terminal`, then **add**, on a server of [install.md](install.md); `python3
  scripts/setup.py` elsewhere); the wizard picks every item still to connect by default.
  `doc`: its page under `docs/`.
- Needs an `app` token. A hub that predates the route answers `404`: show nothing.

### 2.7 Passkeys of the web app

`src/lineup_agent/hub_passkeys.py`. The native app opens « Mes positions » (§15) behind the
device owner's lock (Face ID, Touch ID or the passcode), which the server cannot see and
does not need to. A browser has no such lock, so a **web** device (§2.2) reads past
positions only with a step-up token from a passkey check (WebAuthn, user verification
required) made on that device less than 5 minutes before. It needs the `hub` extra
(py_webauthn); without it the routes answer `503 disabled` and the history stays in the
native app.

| Method + path | Who | Request | Response |
|---|---|---|---|
| `GET /passkeys/me` | any `app` device | | `{"client", "trusted", "available": bool, "reason": null \| "needs_domain" \| "unavailable", "rp_id": string \| null, "enroll_until": instant \| null, "passkeys": [Passkey], "step_up": bool}`: what this device can do here; `step_up` says whether the `X-Hub-Step-Up` sent is live |
| `POST /passkeys/registration-options` | a web device in its window | | `{"options": PublicKeyCredentialCreationOptionsJSON, "expires_at"}` |
| `POST /passkeys` | the same | `{"credential": RegistrationResponseJSON}` | `201 {"passkey": Passkey}`; the window closes |
| `DELETE /passkeys/enrollment` | any `app` device | | `204`: its window closes now (the person went on without a passkey) |
| `POST /passkeys/assertion-options` | a web device with a passkey | | `{"options": PublicKeyCredentialRequestOptionsJSON, "expires_at"}`; `409 no_passkey` without one for this address |
| `POST /passkeys/step-up` | the same | `{"credential": AuthenticationResponseJSON}` | `{"step_up": "su_…", "expires_at"}`; 10 checks a minute per device, then `429` |
| `GET /passkeys` | any `app` device | | `{"passkeys": [Passkey]}`: every live device's, newest first, for the list in Settings |
| `DELETE /passkeys/{id}` | any `app` device | | `204`; that device's step-up tokens stop at once |

```json
Passkey = {"id": "pk_3f9a1c2b4d5e6f70", "device": "d_3f9a1c2b", "device_name": "Laptop",
           "rp_id": "lineup.example.com", "backed_up": true,
           "created_at": "2026-11-26T09:01:00Z", "last_used_at": "2026-11-26T18:00:00Z" | null}
```

- **Enrollment** only in the 10 minutes after pairing, from a trusted code (§2.2), one
  passkey per pairing: `enroll_until` is that window, `409 enrollment_closed` outside it.
  Never from a session later on, so a stolen web token cannot enroll its own passkey; to
  enroll later, pair the browser again with a code from the assistant or a trusted iPhone
  or Mac, which is the approval of an already trusted device.
- **The ceremony**: a 32-byte challenge per device and ceremony, valid 2 minutes, spent by
  the first answer whatever it holds (a replay finds `409 challenge_expired`). The browser's
  `Origin` must be the hub's address (its `Host`, or `PUBLIC_URL`; else `403 forbidden`);
  the rpId is that host name, which must be a domain (`409 needs_domain` for an IP address:
  WebAuthn refuses one) and served over https (`409 needs_https`, `localhost` aside).
  py_webauthn checks the origin and the rpId hash the authenticator signed, the challenge,
  user verification, the signature with the public key kept, and that the signature counter
  went up (when the authenticator keeps one); any failure is `422 invalid` with `field:
  "credential"`, its reason logged on the server.
- **The step-up token**: `su_` and 43 url-safe characters, sent as `X-Hub-Step-Up`, good 5
  minutes for the device it was given to only, kept by its hash in the server's memory (a
  restart asks for a new check); the web app keeps it in the tab's memory, never in storage.
- **What it unlocks**: `GET /location/history` (§15). From a web device without a live
  token it answers `403 passkey_required` (`no_passkey` when it has none); from a native
  device paired with an untrusted code, `403 untrusted_pairing`. `PUT /location` and `POST
  /location/transitions` answer such a device only what it sent, never the kept position
  and transitions. A trusted native app is unchanged: its own lock applies.
- **The chat (§20)**: a message, a choice answered, an approval in the app's thread or a
  request to the assistant (§9.5) sent by a device without the right (a browser without a
  live step-up, a device paired with an untrusted code) is answered with the location
  tools refusing (`get_my_location`, `get_my_location_history`: "unlock your positions in
  Places"); `hub_passkeys.as_device` sets it for the whole turn, through the chat's queue.
  A reply said after a location tool, or by a task a zone crossing started, carries
  `"positions": true`; such a device gets its text replaced by a line saying so, with no
  files, transcript or card, in `GET /chat/messages`, the event stream (checked at each
  event, so a step-up that runs out hides what follows) and the thread's progress line.
  The web app sends its live step-up token on every call, so an unlocked browser reads
  and asks as the phone does. WhatsApp, Telegram and the Apple app are unchanged.
- **Kept**: the public key, credential id, signature counter, rpId and origin of each
  passkey, in `HUB_DIR/hub.sqlite` (mode 600), bound to its device: revoking the device
  deletes them (§2.3), and a passkey cannot answer for another device.
- **Devices paired before passkeys** keep their rights: no trust was recorded then, so
  every one of them, and every code not yet spent, counts as trusted, whoever minted it.
  One whose `app_version` starts with `web ` becomes a web device: it keeps everything but
  the history (and positions in the chat), and has no enrollment window, so it makes a
  passkey only once paired again.

### 2.8 A feature's settings

API level 5. Everything the setup offers is turned on and set from the app, with a key, a
token or an address where one is needed: each feature with settings has a **Configure**
sheet the server describes (`src/lineup_agent/feature_settings.py`, `CONFIGS`), so the app
draws it without knowing any feature by itself.

| Method + path | Request | Response |
|---|---|---|
| `GET /features/{name}/settings` | | `{"settings": Sheet}`; `404` for a feature with no sheet |
| `PUT /features/{name}/settings` | `{"values"?: {KEY: value}, "remove"?: [KEY]}` | `{"feature": FeatureState, "settings": Sheet}` |
| `POST /features/{name}/test` | `{"values"?: {KEY: value}}` | `{"ok": bool, "message": string}`; `404` for a feature with no test |
| `POST /features/pictures/sign-in` | `{}` | `{"sign_in": {"signed_in": bool, "url"?, "code"?}}`, as a model's sign-in (§36); `409 installing` while Codex is fetched, `502 upstream` when the sign-in could not start |
| `POST /restart` | `{}` | `202 {"restarting": true}`; `409 not_available` where nothing starts the server again |

```json
Sheet = {
  "name": "telegram",
  "what": "A bot from @BotFather and your chat ID.",
  "configured": false,
  "available": true,
  "test": true,
  "applies": "restart",
  "one_of": [],
  "fields": [
    {"key": "TELEGRAM_BOT_TOKEN", "kind": "secret", "label": "Bot token",
     "help": "From @BotFather in Telegram, after /newbot.", "required": true,
     "from": null, "set": false},
    {"key": "TELEGRAM_CHAT_IDS", "kind": "list", "item": "number", "label": "Your chat IDs",
     "help": "…", "required": true, "from": null, "value": [], "minimum": null,
     "maximum": null}
  ]
}
```

- **Kinds**: `text`, `url`, `number` (`minimum`, `maximum`), `choice` (`choices: [{value,
  label}]`), `toggle`, `secret`, `host` (a name or an address, no scheme), `list` (of
  `item`: `text`, `number` or `choice`), `objects` (a list of small forms: `fields`, each
  item named by `key_field`; a secret in an item reads `{"set": bool}`), `sign_in` (no
  value: a button to the app's screen `target`, `accounts`, where that sign-in is made;
  `set` says whether it is), `guide` (no value: a button to the app's screen `target`,
  `banking_setup` or `payments_setup`, that sets the sheet's other values step by step,
  §41.1 and §45.1; an app that
  does not know the kind shows nothing for it), `plan_sign_in` (no value: `set` says
  whether the server is signed in to the plan `target`, `chatgpt-subscription`, and the app
  offers to sign it in with a device code, from the sheet: `POST /features/pictures/sign-in`
  for the pictures made on a ChatGPT plan; an app that does not know the kind says so, as
  for any kind it does not know). `url` and `host` say `lan`: on the home network.
- **Values**: `value` is the setting as the server runs it, `.env` or the sheet; `from`
  says which (`app`, `server`, or `null` when unset). A `secret` never has a `value`, only
  `set`: no answer, log or error ever holds a secret. `label`, `help`, `what` and the
  choices' labels follow the language rules of §2.5.
- **Writing**: `values` sets, `remove` blanks (whatever `.env` says, as long as the sheet
  is kept); a key left out stays as it is, so a secret already set is never sent again. A
  `null` value blanks too. In an `objects` list, an item whose secret is left out keeps the
  one its namesake had. The whole change is checked before anything is kept: a key of
  another sheet, a value of the wrong kind, a required one blanked, or `one_of` all
  blanked answer `422 invalid` with `field` and a `detail` in the caller's language.
- **Addresses**: the server resolves every `url` and `host` it is given. Out on the
  internet (`lan` false) it must be `https` and resolve to public addresses only;
  on the home network (`lan`, Home Assistant, a Hue bridge, the router) `http` and private
  addresses (RFC 1918, unique local) are fine too, typed addresses included. Loopback,
  link-local (the cloud's metadata address), multicast and reserved addresses are never
  called, and a test connects to the addresses it checked, so a name cannot be rebound in
  between. A login in the address (`https://user:pw@…`) is refused. The check holds at
  runtime too: Home Assistant, ntfy, the connectors and the home devices whose address was
  set from the app are called through the same guarded client, which resolves and checks
  each address at every connection, so a name rebound after it was saved reaches nothing.
  Every `url` of a sheet goes through one helper for that (`feature_settings.transport_for`
  and `client_for`); a test fails for a new one without it. A camera of `CAMERAS_RTSP` must
  be `rtsp://` or `rtsps://` on the home network, checked when saved and again before each
  connection, and FFmpeg opens it with a protocol whitelist: no file, web page or list of
  other sources.
- **A secret stays with its address**: a key kept on the server is bound to where it was
  given for (`HA_TOKEN` to `HA_URL`, `NTFY_TOKEN` to `NTFY_URL`, `ROUTER_PASSWORD` to
  `ROUTER_URL`, `HUE_APP_KEY` to `HUE_BRIDGE_URL`, `HOSTING_API_TOKEN` to
  `HOSTING_PROVIDER`, a connector's `token` to its `url`). A change of that address without
  the secret again in the same request answers `422 invalid` on the secret's field ("The
  address changed: enter the key again for the new one"), on `PUT` and on the test alike:
  nothing is sent.
- **Applying**: `applies: "live"` (the pictures, your servers; and the switches of the web
  pages and the investigations) applies at once, for the next request. Anything else waits
  for the next start: `restart_needed` on the feature, `restart.needed` in `GET
  /features`. A feature set up this way is no longer `missing` and is ready to switch.
- **Test**: what the sheet holds, not saved yet, over what is kept: a cheap call with that
  key (Telegram's `getMe`, Home Assistant's `/api/`, the hosting provider's list of servers,
  the AI providers' list of models, ElevenLabs' user, an MCP server's `initialize`, a
  GitHub repository, a test notification for ntfy). `message` is the server's own sentence
  in the caller's language, never the service's answer.
- **Pictures on a ChatGPT plan**: the `pictures` sheet has the `GENERATION_CHATGPT_ENABLED`
  toggle (one of its `one_of`, with the two keys: no key is needed) and the
  `GENERATION_CHATGPT_SIGN_IN` state. The sign-in is the server's own ChatGPT login, the one
  a model on that plan uses: the page is OpenAI's, the code lasts 15 minutes, and the app
  reads the sheet again to see `set` turn true. It counts in the writes' limit.
- **Restart**: stops the agent as `docker stop` would; Docker starts it again (`restart:
  unless-stopped`). `available` only where the agent runs in Docker.
- **Limits**: an `app` token only, as for the switches and Accounts; 30 writes, 10 tests and
  2 restarts per device in a window (one minute, five for the restarts), then `429` with
  `Retry-After`. Each change is logged with the device and the names of the settings, never
  their values, and sends the other devices a silent refresh with `changed: ["features"]`.
- **Kept** in `HUB_DIR`, readable by the agent's user only: `server-settings.json` (what
  is no secret, in the hub's backup) and `server-secrets.json` (keys, tokens, passwords,
  and the lists holding one; left out of the backup, to be entered again). They win over
  `.env` at startup, so an install whose `.env` is its environment (Docker) or lives in a
  secret manager keeps it as the default. A value `.env` no longer allows is left out at
  startup, by name in the log.
- An app below level 5 sees none of this and switches what it did; an app of level 5 on an
  older hub finds no `configure` and shows no Configure action.

### 2.9 Adding a part to the server

API level 6, with `server_bricks` in `GET /about`. Some features need more than settings: a
container next to the agent (the knowledge base, WhatsApp's gateway) or an optional part of
the agent's image (speech recognition, the cameras' video, iCloud, Trade Republic). On a
server installed by `deploy/install.sh`, root's supervisor (`deploy/supervisor.py`) adds
them, from a closed list, once the owner confirmed in the app; the agent only asks
([install.md](install.md#adding-a-part-from-the-app) says how, and why it is safe).

| Method + path | Request | Response |
|---|---|---|
| `GET /server/bricks` | | `{"mode", "available", "items": [Part], "job": Job \| null, "busy", "manual"}` |
| `POST /server/bricks` | `{"kind": "brick" \| "extra", "name", "on": bool, "confirmed": true}` | `202 {"job": Job}` |
| `POST /server/restart` | `{"confirmed": true}` | `202 {"job": Job}`: the stack started again as its settings say |

```json
Part = {"kind": "brick", "name": "kb", "label": "the knowledge base", "on": false,
        "addable": true, "download_mb": 900, "features": ["kb"],
        "confirm": "This adds the knowledge base to your server: about 900 MB to download, then the server restarts (a few minutes). If it does not answer after, everything goes back as it was."}
Job = {"id": "a1b2c3d4e5f60718", "kind": "brick", "name": "kb", "label": "the knowledge base",
       "on": true, "state": "pulling", "state_label": "Downloading", "final": false,
       "reason": null, "reason_text": null, "steps": ["preparing", "pulling"],
       "started_at": "2026-12-09T10:00:00Z", "at": "2026-12-09T10:00:40Z"}
```

- **`server_add` in `GET /features`**: on a feature's row, what the supervisor adds for it,
  when it may and it is not there yet: `{"kind", "name", "label", "download_mb",
  "confirm"}`; `null` otherwise (a hub without a supervisor, a part already there). The app
  shows **Add to the server**, then `confirm` in a confirmation before it asks anything.
- **`mode`**: `supervisor` (it answers: `available`), `unreachable` (configured but silent,
  or refusing the agent's signature), `one_click` (the Hostinger deploy: WhatsApp and the
  remote browser have their switch, the rest is not added here), `manual` (Docker, no
  supervisor: the rows keep saying what to do on the server), `not_docker` (`manual` holds
  a sentence saying it is done by hand, and the rows' `not_in_app` end with it).
- **The parts**: bricks `kb` and `whatsapp`; extras `voice`, `video`, `icloud`,
  `investments`. A part of the image takes the published image that has it (the one with
  every part, `AGENT_VARIANT=full`), or is built on a server that builds its images; one no
  published image has with what the server runs is `addable: false`. `download_mb` is an
  estimate.
- **The job**: `state` goes `preparing`, `pulling` (or `building`), `starting`,
  `checking`, then `done`, `failed` (nothing changed: `download`, `busy`), `rolled_back`
  (the server put back as it was: `unhealthy`, `start`, `build`) or `broken` (it did not
  come back either: look on the server). `state_label` and `reason_text` are in the
  caller's language. The agent restarts on the way: `GET /server/bricks` fails for a minute
  or two; the app says the server is restarting and reads again every two seconds.
- **Errors**: `428 confirmation_needed` without `"confirmed": true`; `409 not_available`
  without a supervisor, `busy` (a job or an update under way), `unchanged`, `not_addable`,
  `not_set_up`; `429 rate_limited` (three per device in ten minutes, with `Retry-After`)
  or `limit` (six jobs a day on the server); `503 unavailable` when it does not answer;
  `502 supervisor` for anything else it refused. `detail` in the caller's language.
- **Who**: an `app` token only, as for the switches; never the agent's own token or an
  uploader's. No tool of the assistant can ask: the client lives in `server_bricks.py`,
  which only these routes and `main.py` use (`tests/test_server_bricks.py`).
- An app below level 6 sees `server_add` as an unknown field and shows `not_in_app` as
  before; an app of level 6 on an older hub finds no `server_add` and offers nothing.

### 2.10 A connector signed in from the app

API level 7. A service whose MCP server only knows a browser login (most banks: Qonto) is
connected from the connectors' sheet, with no `scripts/mcp_login.py`: the server runs the
[MCP authorization flow](https://modelcontextprotocol.io/specification/2025-06-18/basic/authorization)
(OAuth 2.1 with PKCE) and keeps the tokens; the app only opens the service's login page and
hands back what the browser came back with (`src/lineup_agent/connector_sign_in.py`).

| Method + path | Request | Response |
|---|---|---|
| `POST /features/connectors/sign-in` | `{"name", "url", "label"?, "scope"?, "client_id"?, "writes"?: "off" \| "confirm", "redirect_uri"}` | `201 {"sign_in": {"id": "si_…", "authorize_url", "redirect_uri", "expires_at"}}` |
| `POST /features/connectors/sign-in/complete` | `{"state", "code"?, "error"?}` | `{"sign_in": {"status": "connected" \| "declined", "name", "account": string \| null}, "feature": FeatureState, "settings": Sheet}` |
| `DELETE /features/connectors/sign-in/{name}` | | `{"revoked": bool, "feature": FeatureState, "settings": Sheet}` |

- **Offered** where the connectors' sheet says so: its `MCP_SERVERS` field has `"sign_in":
  true`, and each item `"signed_in": {"account": string | null, "at": ISO 8601 | null,
  "revocable": bool}` once signed in (`null` otherwise). The sign-in itself never comes back:
  no token, client secret or token address in any answer.
- **Start.** The server checks `name` (the connector's short name; `409 exists` when another
  connector has it at another address; the same name and address signs in again), `url`
  (as a sheet's `url`: https, public addresses only) and `scope` (words, else what the
  service asks for, with `offline_access` when it offers it). It then finds the login: the
  MCP server's `401` and its `WWW-Authenticate: resource_metadata`, else its protected
  resource metadata (RFC 9728, the path's well-known address, then the root's), then the
  authorization server's metadata (RFC 8414, then OpenID discovery), whose `issuer` must be
  the one named; metadata for another resource or issuer stops there (`502 upstream`), as
  does a service that lists PKCE methods without `S256`. An older MCP server with no
  metadata gets the default `/authorize`, `/token` and `/register` on its own origin. It
  registers itself as a public client (RFC 7591, `client_name: "Lineup"`, the one
  `redirect_uri`) unless the app sends a `client_id`; a service with no registration answers
  `409 no_registration` (`field: client_id`): the user enters the client id the service gave.
  `409 no_sign_in_needed` when the MCP server answers without a login (add it with the
  sheet). Every address the server calls (the MCP server, the metadata, registration, token,
  revocation and userinfo endpoints) must be https and resolve to public addresses, checked
  at each connection; the login page's address must be https too.
- **`redirect_uri`**: where the service sends the browser back, one of two forms only:
  - `https://<link host>/h/<hub host>/connectors/callback`, the shared link host
    (`lineup-agent.tech`, or `LINEUP_LINK_HOST`): the Apple apps open the login in
    `ASWebAuthenticationSession`, which catches that address before anything loads; the
    page there never forwards a code (its links keep only `m` and `new`). That catch needs
    the shared host's `apple-app-site-association` to name the app under `webcredentials`,
    which it does; a hub's own domain never names the native app so (its web app's
    passkeys), so a self-built app whose links are its hub's own signs connectors in from the
    web app.
  - `<this server's origin>/lineup/connectors/callback`, the web app's page: https, or http
    on `localhost` only, at the host the request came to or `PUBLIC_URL`'s. The access log
    keeps that page's path without its query.

  Neither needs the server to be reachable from the internet: the code comes back to the
  app, which posts it to its server. Anything else is `422 invalid` (`field: redirect_uri`).
- **The sign-in under way** lasts 10 minutes, in memory (a restart forgets it), at most 3 per
  device; its `state` (32 random bytes) is kept only as a digest, and its PKCE verifier never
  leaves the server. The app opens `authorize_url` as it is.
- **Complete** with what the browser came back with, in the body, never a URL: `state` and
  `code`, or `state` and `error` (`declined`). The state is spent at the first call whatever
  comes next, and only from the device that started it: a second call, another device's,
  or an expired one is `404 no_sign_in`. The server exchanges the code with its verifier,
  `redirect_uri` and `resource` (RFC 8707); a refused code is `502 upstream`, an answer without
  a refresh token `502 no_refresh_token` (ask `offline_access`). Who signed in (`account`)
  comes from the ID token's `email`, `preferred_username` or `name`, else the service's
  userinfo endpoint, else nothing.
- **Kept** as the connector's `MCP_SERVERS` entry in the app's secrets file (§2.8):
  `token_url`, `client_id`, the client secret a registration gave, `refresh_token`,
  `resource`, `scope`, `account`, `signed_in_at`, `revocation_url`, all **bound to the
  connector's `url`**: the sheet never shows or takes them, an item saved again keeps them
  while its `url` stays, and a changed `url` is `422 invalid` ("disconnect, then sign in again
  at the new one"). The agent renews the access token from the refresh token through the
  same guarded client, and keeps a rotated refresh token on its data volume. A change of the
  connectors waits for the next start (`restart_needed`), as the sheet's do.
- **Disconnect** revokes the refresh token where the service has a revocation endpoint
  (RFC 7009; `revoked` says whether it said yes, else remove the access on the service's own
  page), then removes the connector.
- **Limits**: an `app` token only; 10 starts or disconnections and 20 completions per device
  in five minutes, then `429`. Each step is logged with the connector's name and the device,
  never a code, a state or a token.
- `scripts/mcp_login.py` still prints an entry for `.env`, for a server without the app.

### 2.11 Logins filled in the remote browser

The app's **Fill from my passwords** sheet ([browser.md](browser.md#logins-from-your-phones-passwords)):
the phone's AutoFill gives a login, the server types it into the page the user sees in the
remote browser. An `app` token only, and the same bar as past positions (§2.7): a trusted
native app, or a browser with a passkey check of the last minutes (`X-Hub-Step-Up`), else
`403 passkey_required`, `no_passkey` or `untrusted_pairing` on all three routes. The model
has no tool for these routes.
The app looks for `password_fill` in `GET /about`'s `features` (fill from the phone), and
for `vaults` in the answer below (a server-side vault the user turned on: the features
`vault_bitwarden`, `vault_onepassword`); an older hub has neither and answers `404`.

| Method + path | Request | Response |
|---|---|---|
| `GET /browser/login-field` | `?from=chat`, `?expect=code` optional | `{"field": "username" \| "password" \| null, "code": bool, "origin": "https://www.example.com" \| null, "site": "example.com" \| null, "in_frame": bool, "vaults": ["bitwarden", "onepassword"]}` |
| `POST /browser/fill` | `{"origin": "<the origin the sheet showed>", "username"?: "…", "password"?: "…", "from"?: "chat", "submit"?: bool}` | `{"status": "filled", "filled": ["username", "password"]}` |
| `POST /browser/vault-fill` | `{"origin": "…", "from"?: "chat", "submit"?: bool}` | `{"status": "filled", "filled": [...], "vault": "bitwarden"}` |

- `login-field` reads the tab the user sees (visible and focused) in the browser's page:
  the kind of its focused login field, else of the page's own login form when the focus is
  on none (`null`: no login field on the page), the page's top-level
  origin and its registrable domain (`site`, what the sheet names), and whether the focus
  sits in a frame. `404` when no remote browser runs, or neither fill is on.
- `fill`: at least one value, each text on one line, at most 1024 characters. The server
  checks **when it types** that the tab is still on exactly `origin`, that `origin` is
  `https`, and that the focus is in the page itself, then sets the values on the form's login and password fields of the
  top-level document. The values are never stored, logged or echoed, the body's bytes are
  overwritten once read, and an error names a field, never a value. `404` while
  `password_fill` is off. A login in two steps: with both values and no password field on
  the page, the server sends the email step (Enter in its field, then a click on the
  form's submit button if the page is still there after a moment) and waits up to ten
  seconds for the password field of the next screen, on the same origin or another host of
  the same site over `https` (a login subdomain), else answers
  `filled: ["username"]`. `submit: true` then sends the form (Enter in its last field).
- `from: "chat"` (`?from=chat` on `login-field`): the chat's fill link. The reply of a turn
  in which the assistant opened a login page (`request_login`, or `browser_sign_in` finding
  no login in the vault) ends, in the Lineup app's thread only, with a line the code writes,
  “🔑 Fill my login on <site> from my passwords”, linked to `hub://fill`; the apps open the fill sheet
  over the chat on it, read and fill the tab the assistant opened (for 30 minutes, while it
  stays open; else the tab the user sees), send `submit: true`, and then say in the chat
  that it is done (or that only the email went in).
  With `from=chat`, a page with no login field has its own login link or button clicked
  first (never a log out or a sign up), and `login-field` answers once a field shows, within
  a few seconds, or with `field: null`.
- Two-factor code: `login-field` also answers `code: bool` (the top-level document shows a
  one-time code field, or a row of 4 to 8 single-character boxes, and no password field;
  `autocomplete=one-time-code`, a name saying otp, 2fa, verification or security code in
  several languages, or a `code` field that is numeric or 4 to 10 long; never promo, coupon,
  postal or phone-country codes). When `code` is true, or with `?expect=code`, the server
  never clicks the page's login link. `fill` takes `{"origin", "code": "…", "from"?, "submit"?}`
  alone (with a username or password: `422 invalid`, field `code`): one line, at most 32
  characters, spaces removed, typed on exactly `origin` (no same-site relaxation) into the
  field, or one character into each box, answering `filled: ["code"]` (`409 no_field` when
  none shows or the length does not fit the boxes). The fill answers carry `code_step: true`:
  this server takes a code, so the apps only look for one when they see it. Every final submit
  presses Enter and, if the form was not submitted a second later and the page did not move,
  clicks its submit button once. Verified by automated tests only.
- `vault-fill` sends no value: the server looks the login up in its vaults by the page's
  top-level address at that moment (the item's exact host, unless the item's own match rule
  says otherwise: [browser.md](browser.md#logins-from-a-password-vault)), then fills it as
  above. `404 no_vault` when no vault is on.
- Refusals, nothing typed: `409 origin_changed` (the page is on another origin than
  `origin`), `409 insecure` (the page is not `https`), `409 in_frame`, `409 no_field` (no login field on the page), `409 busy` (the
  assistant is using the browser; try again), `409 no_login` and `409 several_logins`
  (vault), `422 invalid` with `field`.

### 2.12 Proving it is the user: codes, Face ID and Touch ID

`src/lineup_agent/hub_proof.py`. Opening the door, unlocking the car, requesting a transfer and
paying for a purchase run only on a proof that it is the user. In the app the proof is given on the action's own
card (§20.5), by the code of an authenticator app, letters of the secret phrase
([home-devices.md](home-devices.md#unlock-codes)), or a key of the device that only Face ID
or Touch ID unlocks. `GET /about` lists `proof_cards` in `features` when the server has the
chat and unlock codes; without it, show nothing of this. An `app` token only.

| Method + path | Request | Response |
|---|---|---|
| `GET /proof` | | `{"device": {"available": bool, "enrolled": bool, "created_at": instant \| null, "last_used_at": instant \| null}}`, for the calling device. `available: false` for a browser or a device paired with an untrusted code: codes only |
| `POST /proof/device/options` | `{}` | `{"question": Question, "device": Challenge}` |
| `PUT /proof/device` | `{"public_key", "signature", "code"}` | as `GET /proof` |
| `DELETE /proof/device` | | `204`, also when there was none |

```json
Question = {"authenticator": true,        // the 6 digits of the authenticator app are accepted
            "letters": [2, 5, 11],         // or these letters of the secret phrase (from 1); [] when not asked
            "expires_at": instant | null}  // the letters' question; null without letters
Challenge = {"challenge": "<base64url>", "expires_at": instant}   // 2 minutes, used once
```

- **`code`** is what the user typed, at most 64 characters: the digits (spaces allowed) or
  the letters in order. Only the letters need a question first.
- **The key**: a P-256 key made in the Secure Enclave, not exportable, readable only when
  the device is unlocked, on this device only, with the access control
  `biometryCurrentSet` and `privateKeyUsage`. So a face or a finger added since makes it
  unusable, and the app asks to turn Face ID on again. `public_key` is its uncompressed
  point (`SecKeyCopyExternalRepresentation`, 65 bytes), base64url without padding.
- **A signature** is ECDSA with SHA-256 in DER (`ecdsaSignatureMessageX962SHA256`),
  base64url without padding, over the UTF-8 of these lines joined by `\n`, with no line
  break at the end. `challenge` is the text received, `device` the device's own id
  (`GET /devices/me`):

  ```text
  lineup-proof-enroll-v1      lineup-proof-v1
  {challenge}                 {challenge}
  {device}                    {device}
                              {thread}
                              {number}
                              {rev}
  ```

  The first signs `PUT /proof/device`, the second approves one card (§20.5).
- **Turning it on takes a right code**, so an unlocked phone in someone else's hands
  cannot enroll itself. A new key replaces the device's earlier one. It is off until the
  user turns it on; turning it off is `DELETE`, then the app deletes its private key.
  Unpairing the device deletes the key on the server.
- **The server never trusts "Face ID passed"**: it keeps the public half and checks the
  signature. A challenge is spent by any answer, right or wrong, and lost when the server
  restarts; a new one replaces the device's last for the same card.
- **Refusals**: `403 forbidden` (not a trusted native app), `403 proof_refused` (wrong,
  expired or already used: ask for new options before trying again), `429 proof_blocked`
  with `Retry-After` (5 wrong codes in a row block every code, here and in the other chats,
  for 15 minutes; a signature still works), `422 invalid` with `field`, `404 not_found`
  without unlock codes.
- Codes and signatures are never stored, logged or echoed.

## 3. The `space` field

Every item carries `"space": "pro" | "perso"`, decided by the user's rule set. By default
only the reminders of the group `work` are Pro: **everything else is Perso until the user
says otherwise**. First match wins:

1. A front-matter key `space: pro` or `space: perso` (reminders, handoffs, tasks).
2. A kind in `pro_kinds` (`reminder`, `handoff`, `task`, `note`, `pr`, `review`, `build`,
   `issue`, `session`, `guide`, `log`, `meal`, `followup`, `chat`): `pro`.
3. A reminder whose `group` is one of `pro_groups` (case and spacing aside): `pro`.
4. An item that names confidential work: a host of `pro_hosts` or one of its subdomains
   (in a link, a git remote or a bare mention, anywhere in the item's text: a PR's or a
   run's address, a note's front matter and body, a chat message's words), a repository
   of `pro_repos` (`owner/name`, as a whole name), or a computer of `pro_machines` (a
   note's `from`, `for`, `run_by` or `machine`): `pro`. Its text then never travels in a
   push (§11.2). A repository is read from its address the way its forge lays it out
   (`owner/name` on GitHub, the project's path before `/-/` on GitLab, `project/name`
   around `_git` on Azure DevOps and in its SSH remote), on both the list's side and the
   item's; a name no forge rule reads keeps its last two parts (logged), so it never stops
   matching, and `project/name` also matches `project/_git/name`. An address that cannot
   be read is skipped while the plain-text scan still runs, and a push the rule cannot
   judge is sent as Pro. A push whose own words (title, subtitle, body, link) name confidential work is
   Pro too, whatever its item was judged.
5. Anything else: `perso`.

A note of the knowledge base (`note`) follows its own `space:` (passed in its node's
`extra`), then `pro_kinds`, then its topics and the words of its name against
`kb_pro_topics` and `kb_perso_topics`: more Pro matches, or a tie with at least one, is
`pro`; more Perso matches is `perso`; else `perso`. A note of the `assistant` root (the
assistant's memory, [memory-notes.md](memory-notes.md)) is matched by its topics only:
every one is named `assistant-…`.

| Method + path | Request | Response |
|---|---|---|
| `GET /settings` | | `{"pro_groups": ["work"], "pro_kinds": [], "kb_pro_topics": [], "kb_perso_topics": [], "pro_hosts": [], "pro_repos": [], "pro_machines": [], "timezone": "Europe/Paris"}` |
| `PUT /settings` | any of the seven lists, and `timezone` sent back unchanged | the same object |

- `PUT` replaces the lists it sends and keeps the others. Until the app writes one, each
  list is its setting (`HUB_PRO_GROUPS`, `HUB_PRO_KINDS`, `HUB_KB_PRO_TOPICS`,
  `HUB_KB_PERSO_TOPICS`, `HUB_PRO_HOSTS`, `HUB_PRO_REPOS`, `HUB_PRO_MACHINES`); once
  written it is kept in `HUB_DIR/settings.json`.
- A group is folded, kept once (first spelling), at most 80 characters, at most 50
  groups. A kind must be one of the list above. A topic is lower-cased, at most 60
  characters, at most 100 per list. A host is kept as its lower-case name (a scheme, a
  port, a path or `www.` dropped), a repository as `owner/name` (a host or `.git` dropped),
  a computer in lower case; each at most 200 characters as sent, at most 50 per list.
  Anything else is `422` with the list's name in `field`. `timezone` is the server's
  `TIMEZONE`: any other value is `422`.
- List routes that hold both spaces accept `?space=pro|perso|all` (default `all`).

## 4. Freshness

Routes that show data read elsewhere carry a `sources` object. Today one source:

```json
"sources": {
  "notes": {"refreshed_at": "2026-11-26T14:31:40Z", "refreshed_by": "poll", "stale": false, "commit": "9f2c1ab", "errors": []}
}
```

- `notes` is the server's copy of `NOTES_REPO` (§10): when it last read it and why
  (`startup`, `poll`, `write`, `manual`), the commit it last read (7 characters), and
  `errors`: what the reads could not do, at most 5 English lines, `[]` once a read works
  again. `stale` is true over 2 hours since the last whole listing.
- `POST /refresh` (an `app` token) with `{"sources": ["notes"]}` answers `202
  {"refreshing": ["notes"], "skipped": {}, "pending": [], "sources": {"notes": …}}`.
  Without a body it asks for every source of the full contract (`notes`, `github`,
  `ado`, `sessions`, `kb`); one this server does not refresh is in `skipped` as
  `"not_configured"`, or as `"uploaded"` for `sessions` when they are on (each computer
  sends them, §8). An unknown name answers `422` with `field: "sources"`. The answer
  waits up to 5 seconds for the read; one still running is in `pending`. A pull to
  refresh within 10 seconds of a good read is answered from the copy.

With `HUB_DEV` on, the dev routes (§7) carry two more sources:

```json
"sources": {
  "github": {"refreshed_at": "2026-11-26T14:28:00Z", "refreshed_by": "assistant", "stale": false, "low_power": false, "errors": []},
  "ado":    {"refreshed_at": "2026-11-26T11:20:00Z", "refreshed_by": "work-laptop", "stale": false, "low_power": false, "errors": []}
}
```

- **`github` is the server's own** while its GitHub sync is on (`HUB_GITHUB_POLL_SECONDS`,
  every 3 minutes by default, §7): `refreshed_by: "assistant"`, `refreshed_at` when GitHub
  last answered a poll or a pull to refresh, `stale` over 2 hours, and `errors` what the
  last one could not give (a PR, a list, `GitHub's rate limit is reached: asked again
  after 2026-11-26T14:10Z.`). Before its first answer, and with the poll off (`0`),
  `github` is built as `ado` is, below.
- `github` (sync off) and `ado` come from `sections.<host>.{at, by}` of pr-watch's shared
  snapshot (§7): when a computer last asked the host, and which one. **Azure DevOps is
  refreshed only by the computers that reach it**; the server never tries. When a
  computer's `check` wrote that host's records after the section (or there is no
  section), `refreshed_at` is the newest `checked` of those records and `refreshed_by` is
  `null`. A host with neither a section nor a record is not set up: its entry is left
  out. `low_power` is always `false` on the server; `errors` holds a snapshot read that
  failed. `stale` is over 2 hours for GitHub, over 24 hours for Azure DevOps.
- `POST /refresh` of `github` asks GitHub live for every tracked GitHub PR, as the
  computer `assistant`, what `pr_watch.py check --quiet` does on a computer: each record
  whose PR changed gets GitHub's view as its `seen` and the change lines added to its
  `unread` (none while parked; the token's own comments and `ignoreAuthors` are no news,
  `bots` are marked), and a PR that reached a final state moves to `done/` with `ended`.
  A record is re-read just before it is written and written in place of that very
  version, so what a computer wrote meanwhile stays, and a refresh with no news makes no
  commit. A record pr-watch could not read is never asked nor written and gets an error
  line; any other failure on one record is that record's error line. Text that looks like
  a secret is written `[redacted]`, string by string so the record stays valid JSON. With
  the GitHub sync on, a pull to refresh runs the same poll as the timer and joins one
  running. The answer waits up to 5 seconds, as for `notes`; its time and errors are kept
  in `HUB_DIR/github.json` across restarts. Without `HUB_DEV`, the notes repository or
  `GITHUB_TOKEN`, `github` is skipped with `"not_configured"`; `ado` is skipped with
  `"pc_only"` while dev is on, else `"not_configured"`.

## 5. Overview

`GET /overview?space=all|pro|perso`: what Today, the widgets and the menu bar show, in one
call, built from what this hub serves.

```json
{
  "space": "all",
  "generated_at": "2026-11-26T14:32:00Z",
  "counts": {"attention": 3, "pro_attention": 2, "perso_attention": 1},
  "attention": [AttentionItem],
  "running": [AttentionItem],
  "news": [AttentionItem],
  "since_yesterday": [AttentionItem],
  "ready": [AttentionItem],
  "today": {
    "reminders_later": [Reminder],
    "tasks": [Task],
    "meals": {"date": "2026-11-26", "meals": 2, "protein_g": 64, "kcal": 1180, "targets": {"protein_g": [100, 125], "kcal": [2300, 2500]}, "targets_set": ["kcal", "protein_g"]},
    "last_workout": {"log_id": "a1b2c3d4e5f6", "day": "2026-11-24", "guide_title": "Full body", "session": "Session A"},
    "workout_schedule": WorkoutSchedule
  },
  "recent_sessions": [SessionSummary],
  "sources": {}
}
```

```json
AttentionItem = {
  "kind": "pr" | "review" | "build" | "issue" | "reminder" | "handoff" | "task",
  "id": "widgets-412-ab12cd34",
  "space": "pro",
  "title": "fix(deps): bump foo",
  "ref": "widgets #412",
  "reason": "ci_fix",
  "severity": 2,
  "tone": "attention" | "pending" | "ok" | "quiet",
  "host": "github" | "ado" | null,
  "at": "2026-11-26T12:10:00Z",
  "unread": true,
  "also": [],
  "repo": "widgets" | null,
  "machine": "mac" | null,
  "needs_answer": false,
  "version": "ci_fix|2026-11-26T12:10:00Z",  // in attention only (§5.1)
  "seen": false,                              // in attention only (§5.1)
  "muted": false                              // in attention only (§5.1)
}
```

- `attention` is sorted by `severity` (1 handoff waiting or failed, 2 PR needing
  attention, 3 failed run, 4 review request, 5 due reminder, 6 open handoff from another
  computer), then oldest first (`at`; items without one last). Items of the other lists
  carry `severity: 0`.
- One row per PR: a review request whose PR the user also follows (same URL, the PR's
  `review_requested`, §7.1) is one `pr` row with `reason` `review_requested`, opening the
  PR's full detail; the review request gets no row of its own. Its `also` lists what the
  PR adds: `ci_failing` when its CI failed, then the PR's own attention reason when it
  needs attention (`unread_comment`: a comment naming the user, §7.1), which also raises
  the row to severity 2 and tone `attention`. Every other row has `also: []`. The row
  leaves as soon as the PR no longer asks the user's review (they reviewed it, the request
  was taken back, it closed or turned draft), read on the PR itself at the next poll.
- `reason` values: the PR `waiting_code`s (§7.1), `unread_comment`, `run_failed`,
  `review_requested`, `due`, `needs_you`, `failed`, `open_elsewhere`; for `news`:
  `voted`, `ci_green`, `commented`, `run_done`, `merged`, `closed`, `updated` (an issue
  relabelled or reopened); `running` in `running`; `merge` in `ready`.
- What goes where: `running` holds the pipeline runs queued or running (not `stale`) and
  the handoffs running on a computer. `news` holds the PRs with unread changes that need
  no action (a vote, CI green again, a comment on someone else's PR or from a bot, a final
  state: a merged or closed PR is news whatever changed on it, with `reason` `merged` or
  `closed` from its status), the issues with change lines, the runs that succeeded in the
  last 2 hours (not `stale`, not read, and only the newest ended run of their pipeline: a
  later failed run is in `attention` instead) and the handoff runs that came back `done`.
  News fades by itself, and a newer change tells it alone: `commented`, `ci_green`, `voted`
  and `updated` leave `news` 24 hours after they came (a PR's: when the record took its
  last unread lines in, `newsAt`, written by the server's poll; else its `updated`; an
  issue's: its `updated`), `merged` and `closed` at the end of the user's day (`TIMEZONE`)
  they came on. CI's last word among the unread lines counts: green after a failure is
  `ci_green`, a failure after green is no news (a fix to make), and green with no failure
  before it is the PR's normal state, no news either. A PR the user ended themselves
  (`endedByUser`, §7.1) is no news. « Marquer comme lu » on a row and « Tout marquer lu »
  on the section are the reads of §7.2 (`POST /dev/news/read` for the section).
  `since_yesterday` holds the PRs
  merged or closed since the start of yesterday (`TIMEZONE`). `ready` holds the mergeable
  PRs (`can_merge`, not parked). `running`, `news` and `since_yesterday` are newest first.
- A handoff a coding job of the assistant works on (§6.2) is in `attention` when its job
  asked something (`needs_you`) or failed (`failed`), and nowhere while it runs.
- `at` is the item's own time: a PR's `updated`, a run's end (else start, else queue
  time), a review's `updated`, a due reminder's `on` (a bare day: its start; a repeating
  one: its first time today), a handoff's `date` (a run note: when it ended or started).
- `counts.attention` counts the scope's `attention`; `pro_attention` and
  `perso_attention` count both spaces whatever the scope, for the switch's badges.
  `counts.unseen`, `pro_unseen` and `perso_unseen` count the rows of `attention` not
  `seen` the same way (§5.1).
- `repo` is the repository an item is about (a PR's, a run's, a handoff's), `machine` the
  computer it waits on (a run note's, the computer a plain note came from), both `null`
  when there is none. `needs_answer` is true for a row that waits for the user's answer:
  a run note that asked something (`needs_you`), and with §5.1 a session's prompt and a
  deployment waiting. Such a row leaves only once answered: the apps offer no way to
  dismiss it (no "Terminer", no "Masquer pour l’instant"), opening it reads it, never removes it.
- Which handoffs wait uses the requesting device's `machine`; a device with none (an
  iPhone) counts as `iphone`, the `from` of the notes it writes.
- `today.reminders_later` holds the reminders not due yet that come later today (a
  repeat's next time, a one-off's `on`), by that time, as `GET /reminders` gives them
  (§6.1); `today.tasks` the assistants' tasks due now or later today, by time, as
  `GET /tasks` gives them with their digest links (§6.3). `meals`, `last_workout` and
  `workout_schedule` (the planned sessions, §9.1) are `null` in the Pro scope or when the
  food journal or the guides are off;
  `recent_sessions` (the 3 latest interactive sessions, §8) is `[]` when the scope is not
  the sessions' space or `HUB_SESSIONS` is off.
- `generated_at` is to the minute, so an unchanged overview answers `304` within it.
- A source that is not set up (no notes repository, dev activity off, no meals) leaves its
  sections empty and its entry out of `sources`; the rest renders. When the dev activity
  fails to build (data no check foresaw), its items are left out, the error is logged, and
  `sources.github` and `sources.ado` both say `{"refreshed_at": null, "refreshed_by":
  null, "stale": true, "low_power": false, "errors": ["The dev activity could not be
  read."]}`; reminders, handoffs, tasks, meals and sessions render as usual.
- The full objects are fetched from the resource routes; the overview is what Today,
  the widgets and the menu bar need in one call. `/about` lists `overview` whenever the
  hub is on.

### 5.1 Needs you

Feature `needs_you` in `GET /about` (listed whenever the hub is on; an older server does
not list it, and the app then shows Today as before). Today's `attention` is the one
"Needs you" inbox: no second list. What this adds to it:

- **More sources, on request.** `GET /overview?needs_you=1` also puts in `attention` the
  prompts, questions and plans of the sessions driven from the app that wait for an
  answer (§8.4, while `pending`), and the GitHub deployments the user may review
  (§7.5, `can_approve`, from the server's last read of them within 30 minutes: Today never
  asks GitHub itself). An app that does not send `needs_you=1` (an older one) gets the
  overview as before, its counts included.

  ```json
  {"kind": "prompt", "id": "rp_…", "reason": "prompt" | "question" | "plan",
   "severity": 1, "tone": "attention", "title": "Bash: npm test", "ref": "widgets · mac",
   "repo": "widgets", "machine": "mac", "needs_answer": true,
   "session_id": "3f2a…", "expires_at": instant, "risk": "normal" | "high", …}
  {"kind": "deployment", "id": "d_…", "reason": "deploy_waiting", "severity": 3,
   "tone": "attention", "title": "deploy", "ref": "widgets · production", "host": "github",
   "repo": "widgets", "needs_answer": true, "url": "https://github.com/…/actions/runs/…", …}
  ```

  With `sessions_live_state` (§8.7), `GET /overview?needs_you=1&live=1` also adds the
  terminal sessions waiting for the user (a permission prompt, a question, a plan, a
  sign-in). They are answered in that terminal only, so the row is informational: it waits
  for no answer in the app and blocks nothing. An app that sends `needs_you=1` alone (one
  released before them) never gets them.

  ```json
  {"kind": "terminal", "id": "<session id>", "reason": "permission" | "question" | "plan" | "auth" | "input",
   "severity": 1, "tone": "pending", "title": "Fix the importer", "ref": "widgets · mac",
   "repo": "widgets", "machine": "mac", "needs_answer": false, "informational": true,
   "answer_in": "terminal", "session_id": "3f2a…", "tool": "Bash" | null, "at": instant, …}
  ```

  `title` is the session's title, else the tool, the folder or the computer; `at` is when the
  wait began. Opening it opens the session; `POST /overview/seen` takes kind `terminal`.
  It never counts in `counts.unseen`, `pro_unseen` and `perso_unseen`, nor in the app
  icon's badge: it blocks nothing.
  A prompt opens its session (`hub://sessions/<session_id>`), where it is answered; its
  space is the session's (§8.4's push rule). A deployment opens its review
  (`hub://deployment/<id>`, Apple) or its run on GitHub (`url`, the web app). Once
  answered they leave `attention` on every device: answering a prompt sends a silent
  refresh naming `sessions` and `overview` and clears its notification everywhere.

  A chat channel that needs the user (WhatsApp, `whatsapp_watchdog.py`, chat.md "When
  WhatsApp stops answering") is a row of `needs_you=1` too, from any server that has this
  row: its session stays down after the restarts the server allows itself (`channel_stuck`),
  asks for its QR code (`channel_relink`) or failed (`channel_failed`). `at` is when the
  incident began; `restarts` the server's restarts in the last 24 hours when it began. It
  leaves by itself at the first read of the chat that works; `POST /overview/seen` takes
  kind `channel`. Opening it opens Settings, where the channel says the same (§20.8
  `problem`). An app that does not know the kind may skip the row.

  ```json
  {"kind": "channel", "id": "whatsapp", "reason": "channel_stuck" | "channel_relink" | "channel_failed",
   "severity": 3, "tone": "attention", "title": "WhatsApp", "ref": null,
   "channel": "whatsapp", "restarts": 4, "needs_answer": false, "at": instant, …}
  ```

  What a connected tool asks to send (§39) is a row of `needs_you=1` too, until it is
  answered or expires. `title` is the tool's name; the text is read in Connected tools only
  (`GET /mcp/requests`), where opening the row leads. An app that does not know the kind may
  skip it.

  ```json
  {"kind": "tool", "id": "mr_…", "reason": "tool_request", "severity": 1,
   "tone": "attention", "title": "My editor", "ref": null, "needs_answer": true,
   "at": instant, "expires_at": instant, …}
  ```
- **Read on one device, read on all.** Each row of `attention` carries `version` (what it
  says now: its `reason` and `at`), `seen` (the user opened it at that version, on any
  device) and `muted` (its `repo` or `machine` is muted, below). `POST /overview/seen`
  with `{"items": [{"kind", "id", "version"}]}` (1 to 100 rows) records the rows opened,
  answers `{"seen": ["kind:id", …]}`, clears their notifications on every device and
  sends a silent refresh naming `overview`. A row whose `reason` or `at` changes is
  unread again. What was opened is kept 30 days. An unknown `kind` or a malformed `id`
  answers `422` with `field` set to the item.
- **Handled, on every device.** Feature `needs_you_handled` (an older server does not list
  it, and the app then offers no such action). An item of `{"items": […]}` may carry
  `handled: true` (optional, boolean; `422` with `field` `items[i].handled` otherwise): the
  row is then also read, and `GET /overview` leaves it out of `attention` (and of the counts)
  on every device while its `version` is the one it was marked at. A new event on it (its
  `reason` or `at` changes: a commit, a comment, a review request, a new failure) brings it
  back, unread. It applies to every `kind` of `attention`, including those with an action of
  their own (a reminder's done, a prompt's answer): the two are separate. Kept 30 days.
- **The app icon's badge.** A device registered with `badge_unread: true` (§11.1) gets as
  its badge the rows not `seen`, muted ones included, as `GET /overview?needs_you=1`
  counts them for it (`pro_unseen`, plus `perso_unseen` with `badge: "all"`): a row opened
  on one device lowers the icon on the others with the badge-only push that follows the
  silent refresh (§11.2), without the app opening.
- **Mutes and sounds, shared by every device.** `GET /needs-you/settings` answers
  `{"muted_repos": ["widgets"], "muted_machines": ["windows"], "sounds": {"<category>":
  "default" | "none", …}, "sound_choices": ["default", "none"]}`, a sound for every push
  category of §11.1. `PUT /needs-you/settings` takes any of the first three and keeps
  what it leaves out (at most 200 names of 100 characters; a sound of an unknown category
  or value answers `422`). A muted repository or computer pushes nothing (§11.3) and its
  rows stay in Today with `muted: true`; names compare without case. A category's sound
  `none` keeps its banner silent; `default` is the system's sound. The relay takes no
  other sound (§11.4), so no named tone is offered.

## 6. Reminders, handoffs, assistant tasks

These live in `NOTES_REPO`: the reminders folder (`ASSISTANT_REMINDERS_PATH`, closed ones
in its `past/`), the handoffs folder (`HANDOFFS_PATH`, closed ones in its `done/`) and the
tasks folders (the server's own with `TASKS_STORE=github`, and those `agents.json` names,
each with its `past/`). The hub serves them from its copy (§10) and writes them through
the same `NotesRepo` the agent's tools use (`hub_notes.py`). The routes answer `404
not_found` without a notes repository.

- Every write on an item (edit, done, snooze, restore, cancel, reply, skip, space, delete)
  is made against the file as GitHub has it at that moment, never the copy, and accepts
  `If-Match`. The `current` of a `412` is built from GitHub's version, which the copy then
  takes. A write that loses a race on GitHub is made once more on the new version before
  it answers `412`. A note GitHub no longer has answers `404`.
- `POST /reminders`, `POST /handoffs` and `POST /handoffs/{id}/reply` accept
  `Idempotency-Key` (§1.3): a reply sent again with its key is not added twice.
- A field that holds a key or token shape (`ghp_…`, `github_pat_…`, `sk-ant-…`, `sk-proj-…`,
  `AKIA…`, `xoxb-…`, a private key header) is `422` on that field. A reply has them
  replaced by `[redacted]` instead. Every write checks the whole text it would commit: a
  note that already holds one (written on a computer) answers `422 invalid` to any change.
  `502 upstream` is kept for GitHub's own failures; the writer's refusals are `422` (a key
  or token, no front matter) or `409 name_taken`.
- A move (done, cancel, restore) that finds the note changed takes its copy back, so a
  note is never in both folders. The moved note keeps its file name, with `-2`… when the
  target folder has one of that name already: the item answered carries the new `id`.
- Moves and deletes are safe to send again: a move whose note is no longer in its folder,
  while the folder it goes to has the note of that id, answers `200` with that note and
  writes nothing; a `DELETE` of a note the server no longer has answers `204`.
- **One id, two notes**: the server never gives an open note and a closed one the same
  id. Computers may still make such twins: then `GET /{kind}/{id}` and every route but
  `DELETE` address the open one. `DELETE` removes the one whose `rev` `If-Match` names;
  without `If-Match`, the open one. When `If-Match` names neither, the open one answers
  `412`; with no open note left, the `DELETE` is taken as one sent again after its answer
  was lost: `204`, and the closed twin stays.
- A note with CRLF line ends is edited as LF and written back so. A change of the front
  matter on a file whose front matter the edit helpers cannot find answers `422` ("change
  it on a computer").

Note ids match `^\w[\w.-]{0,120}$` (the file stem).

### 6.1 Reminders

```json
Reminder = {
  "id": "2026-11-26-call-the-accountant",
  "rev": "5d0c…",
  "space": "perso",
  "state": "due" | "later" | "expired" | "past",
  "title": "Call the accountant",
  "on": "2026-12-05" | "2026-12-05 09:00",
  "until": "2026-12-05" | null,
  "every": "friday" | null,
  "times": ["08:00", "14:00"] | null,
  "next": "2026-11-27 09:00" | null,
  "done": "2026-11-26" | null,
  "closed": "2026-11-26 17:02" | null,
  "group": "Acme" | null,
  "where": "dev/shop" | null,
  "machine": "windows" | null,
  "editable": true,
  "details": "Free text."
}
```

- `state`: `due` from `on` (a bare date means the start of the day), `expired` after
  `until`, `past` once closed. `editable` is `false` for a file without front matter.
- `next` is set on repeating reminders only: the first of its times after now, on a day it
  comes, skipping the day it was done. A repeating reminder that never comes again before
  its `until` is `expired`, and so is a one-off whose `until` is before its `on`.
- `until`, `group`, `where` and `machine` written `none` are `null`.
- `every`: `day`, `weekday`, `month`, `"N days"`, or weekday names separated by commas.

| Method + path | Request | Response |
|---|---|---|
| `GET /reminders?space=&include=past` | `past` adds the closed ones (60 days) | `{"reminders": [Reminder], "groups": [string], "sources": {"notes": …}}`. Due first, then not expired, then expired, each by `on` and title. `groups` lists the groups of the open reminders, each once |
| `GET /reminders/{id}` | | `{"reminder": Reminder}` |
| `POST /reminders` | `{"title" (required, ≤200), "on" (required), "until"?, "every"?, "times"?: [HH:MM], "group"? (≤80), "details"? (≤4000), "space"?}` | `201 {"reminder": Reminder}` |
| `PUT /reminders/{id}` | The same fields; `where` and `machine` are kept. Clearing `every` removes `times` and `done` | `{"reminder": Reminder}` |
| `POST /reminders/{id}/done` | `{"stop": bool}` | `{"reminder": Reminder}`. One-off or `stop`: moved to `past/` with `closed`. Repeating: `done` set to today |
| `POST /reminders/{id}/snooze` | `{"on": "YYYY-MM-DD"[ " HH:MM"]}` | `{"reminder": Reminder}` |
| `POST /reminders/{id}/restore` | | `{"reminder": Reminder}` (moved back from `past/`, `closed` removed) |
| `DELETE /reminders/{id}` | `If-Match` names the open or the closed one | `204` |

Validation errors (`422`, with `field`): missing title or `on`; a date that is not a real
one; `until` before the day of `on`; malformed `every` or `times`; an edit on a
non-editable reminder (`field: null`, "change it on a computer").

### 6.2 Handoffs

```json
Handoff = {
  "id": "2026-11-26-continue-the-importer",
  "rev": "77aa…",
  "space": "perso",
  "state": "open" | "done" | "canceled",
  "title": "Continue the importer on the Mac",
  "from": "mac",
  "date": "2026-11-26 17:00",
  "repo": "acme/widgets" | null,
  "branch": "feat/x/y" | null,
  "for": "windows" | null,
  "run": "now" | "2026-11-27 08:00" | null,
  "scope": "read" | "review" | "edit" | "push" | "ops" | null,
  "status": "queued" | "running" | "done" | "needs-you" | "failed" | null,
  "run_by": "windows" | null,
  "started": "2026-11-26 17:05" | null,
  "ended": null,
  "closed": null,
  "editable": true,
  "launchable": false,
  "signed": false,
  "rescopable": false,
  "copyable": true,
  "waits_for_you": true,
  "assistant_job": null,
  "coding_session": null,            // feature handoff_sessions; absent on an older server
  "body": "## Goal\n…"
}
```

- A **run note** is one with any `run` that is not empty (`run: none` shows `run: null`
  but is still one): a computer runs it by itself once it trusts the signature the note
  carries. `editable` is `false` for a run note and for a file without front matter.
- `signed` is `true` when the note carries `signed_by` and `signature`. Whether the
  computer the note is for trusts it is checked there; the hub only checks its own
  signature, before it signs a note again.
- **Signed by the hub** (`HUB_SIGNING`, `hub_signing.py`): the hub has its own ed25519
  key and signs the run notes it writes the way `handoff.sh sign` does on a computer
  (`ssh-keygen -Y sign`, namespace `handoff`, over the same canonical text: `for`,
  `from`, `run`, `scope`, `repo`, `branch`, `title`, then `pr` when there is one, then the
  body's non-blank lines without the runner's reports), as `signed_by: lineup`. A computer
  runs such a note once it trusts that key (`handoff.sh trust lineup <fingerprint>`,
  [hub.md](hub.md#handoffs-that-run-by-themselves)). Without `HUB_SIGNING` the hub signs
  nothing: `run` is refused, `launchable` is always `false`, `/handoffs/{id}/launch` and
  `/handoff-key` answer `404`, and a run note is neither copied nor run again here.
- `launchable`: on a hub that signs, its computer and its run may still be chosen
  (`POST /handoffs/{id}/launch`): an open plain note with front matter, or a run note set
  for a later time that has not started (no `status`); never a note sent to a coding job.
- `copyable`: an open note with front matter that is plain, or a run the hub signed (on a
  hub that signs), and whose `scope` is not `review` (a review belongs to its pull
  request): it may be copied for another repo (`POST /handoffs/{id}/copy`).
- `rescopable`: an open note sent to a coding job whose `status` is `needs-you` or
  `failed` (its job may run again with another scope, repo or branch), or, on a hub that
  signs, an open run note signed by the hub (`signed_by: lineup`) whose `status` is
  `needs-you` or `failed` (it is signed again with another scope, repo or branch):
  `POST /handoffs/{id}/scope`, which checks the hub's signature itself.
- `waits_for_you`, for the requesting device (its `machine`, `iphone` on a phone): an
  open plain note whose `from` differs from that machine and whose `for` is empty or that
  machine; a run note whose `status` is `done`, `needs-you` or `failed`; a note sent to a
  coding job whose `status` is `needs-you` or `failed`.
- `assistant_job` is the coding job the note was sent to (`POST /handoffs/{id}/assistant`),
  from the front matter field of that name.
- **Starting a session on a note** (feature `handoff_sessions`, listed with `handoffs` when the
  hub drives sessions; `hub_handoff_sessions.py`). For a computer without the handoff runner,
  or an agent other than Claude Code: the open plain note goes into the session queue (§8.4) as
  a new session, with the same switches, limits and approvals, on the computer and with the
  agent the user picks. Trusted devices only. The scope is `read` unless asked for more, never
  the note's own: `read` and `review` run in plan mode (an ACP agent in its own plan mode; one
  that reports none is refused, `422 agent_unsupported`), `edit` and `push` in the mode that asks
  before acting (`acceptEdits` for Codex, whose `default` cannot write: it writes in the folder
  and asks for what leaves it, a push included), on the note's branch or `handoff/<id>`; `ops` is
  refused. OpenCode and Cursor CLI may act without asking even in that mode: `edit` and `push`
  then need the user's yes, `confirm_unasked: true` (`422 confirmation_needed` without it), which
  an app asks for in words. The note gets `for`, `coding_session` (the session's id) and
  a line under its Replies; it is then neither `launchable` nor sent twice. A set time still
  needs the handoff runner: there is no "later" here.
- **Sending to a coding job** (`hub_assistant.py`) hands the open note to a coding job as
  the chat's `start_job` does (`JobRunner.start`, complexity `normal`, its news told in
  the chat): the title, `repo` and `branch` come from the front matter (a branch that is
  not a plain git ref is dropped), the request is the note's body under a constraint
  sentence for its `scope` (`read`: report only; `review`: one review posted on the PR,
  blocker and major problems only, else an approval; `edit`: commits, no push; `push`:
  may push and open a PR; a missing `scope` is `edit`, an unknown one `read`). `read` and
  `review` jobs are graded on a report or a review rubric, not the pull request one. The
  request is at most 6000 characters: a longer note loses whole sections, the last ones
  first, never `Goal` nor `Next steps`, and the request names the ones left out; when
  those two alone are too long, `422 too_long` and nothing starts. The job is recorded on
  the note: `assistant_job: <id>`, `for: <the assistant>` (so no computer takes it), and a
  reply line `Sent to <assistant>: job <id>`. A job that started but whose record failed is
  kept in memory, so the retry records it instead of starting another.
- **The job comes back to the note.** Each stop of the job adds what it said as a reply
  line from the assistant (key shapes masked). A job that waits for the user sets
  `status: needs-you`, a failed one `status: failed`: either makes the note wait for you,
  and the reply written in the app then goes to the job too and clears `status` (a job
  that no longer takes answers only gets the line). A job that ended, or that the server
  closed once its pull requests were merged or closed ([jobs.md](jobs.md)), closes the note into
  `done/`, as does a `review` job that links the review it posted and asks nothing.
- **A finished review closes by itself** (`hub_reviews.py`): an open run note signed by the
  hub whose `status` is `done` and whose `scope` is `review` (or `read`, with `review: yes`,
  as `create_handoff` writes it) moves to `done/`, with `closed` and `auto_closed: yes`.
  `POST /handoffs/{id}/restore` sets `auto_closed: no`, so it then stays open.
- **Running a job again** (`POST /handoffs/{id}/scope`, `hub_assistant.py`): on a
  `rescopable` note, the user's go with another `scope`, `repo` or `branch` (one at least;
  a new repo without `branch` starts from its default branch) starts a new job on the note
  as it stands, with `text` added first as the user's reply when given. The note keeps its
  id: `repo`, `branch`, `scope` and `assistant_job` take the new values, `status` goes, a
  reply line says `Sent to <assistant> again: job <id>, repo …, branch …, scope …
  (before: …)`, and the old job is stopped. A job needs an `owner/name` repo and never
  runs with `ops`; `review` needs the note's `pr`.
- **Another scope for a run** (`POST /handoffs/{id}/scope` on a run note, on a hub that
  signs): a reply never changes what a run may do, so a run that stopped because its
  scope did not allow the work would stop again on every reply. On a `rescopable` run
  note only (the hub checks its own signature over the note as it is now: a note a
  computer signed, or one changed since, is `409 not_rescopable`), the hub sets `scope`,
  adds one line under `## Replies` (`Scope changed from <old> to <new>: …`, then the
  user's `text` when given, masked as a reply is), sets `status: queued` and signs the
  note again. The runner counts the reply lines as attempts, so that line opens exactly
  one more run on the computer; it then ends on its own status and waits again. A scope
  only ever changes on the user's request: the app, or the assistant's
  `change_handoff_scope` on the user's own message, always shown first; never because a
  note or a run's report asks for it.
- **Another repo or branch for a run**: the same go may give the run a `repo`
  (`owner/name`, or `none`) and a `branch` (a plain git ref, or `none` for the default
  one; a new repo without `branch` starts from its default branch), with or without a new
  `scope`; the line reads `Run again with the repo <new> instead of <old>, …`. The runner
  keeps a note's worktree and session by its id, so a note in another checkout goes on
  under a **new id**: the hub writes it (same title, front matter and body with the reply
  line, `status: queued`, signed, without the `run_by`, `started`, `ended` and `session`
  its computer wrote) and closes the old one into `done/` with the line `Continued in <new
  id>, …`. The answer carries `"replaces": "<old id>"`. Should the old note have changed
  meanwhile, it stays open next to the new one rather than the run being written twice.
- **Copies**: work that spans two repos is one note, and one pull request, per repo.
  `POST /handoffs/{id}/copy` writes the open note again for `repo` (required, not
  `none` nor the note's own checkout), `branch` (default `none`) and `scope` (default the
  note's; never `review`): same goal and body, the title followed by the repo's name in
  parentheses, one line under Replies (`Copy of <id> for the repo <repo> (one note per
  repo): handle only this repo here.`), and nothing of what a run, a job or a pull request
  wrote on the original (`status`, `run_by`, `pr`, `assistant_job`, and `for` when it named
  the assistant). A plain note's copy is unsigned. A run note's copy runs anew on the same
  computer, signed by the hub, so only a run the hub signed is copied, on a hub that signs
  (else `409 not_copyable`).
- `repos` lists the `owner/name` repos the notes name, for the form's suggestions.
  `GET /repos` lists the repos a handoff may work in, for the app's pickers: with
  `GITHUB_REPOSITORIES` on, the repos the user reaches on GitHub (owned, shared with them,
  their organisations'; archived ones left out) by last push, read at most every ten
  minutes (the last list read when GitHub fails), then the other repos the notes name.
- **Drafts** (`POST /handoffs/draft`): the text the app prefills when the user hands an
  item to a coding session, in the server's `LANGUAGE` (the user edits it before it is
  written). `about` is a reminder (its id, open or past), a coding session (its id, with the
  sessions served), or, when this server serves the dev activity, a pull request (its
  pr-watch record's name), a review request or a pipeline run (the ids `GET /dev` gives);
  otherwise `404`. `mode` says what the work is about, `scope` what may be done about it:
  without a scope, `next_steps` are the mode's own; with one they follow it (`read` finds and
  reports without changing anything, `edit` commits and pushes nothing, `push` pushes on the
  pull request's branch when the draft has a pull request and its branch, else a branch and
  a new pull request, `ops` adds production work, `review` posts one review with blocker and
  major problems only, or approves), so `diagnose` with `push` fixes a red CI and pushes.
  `repos` lists the repos the note likely works in, likeliest first, `repo` being the first:
  for a reminder whose `where` is a folder (`dev/shop`), the repos of the pull requests
  opened by the coding sessions that worked under it, then the user's GitHub repos named as
  the sub-folders those sessions worked in, then the one named as the folder itself (at most
  five; with more than one, `where_it_stands` says so, one note per repo). `pr` is the pull
  request's link for a pull request or a review request, else `null`.
- **What a draft may hold.** It becomes the brief a coding session reads, so its `title`,
  `goal` and fact lines (`- …`) hold only what the server derives and checks: the verb,
  `<repo> #<number>` (a repo name of letters, digits and `_ . -` read from the link, at most
  40 characters, else `PR #<number>`), a run's number of the same characters, a reminder's
  or a session's id, links (`https` on GitHub or Azure DevOps, rebuilt from the host, a path
  and a query of plain URL characters, no fragment; any other link is left out whole), plain
  git refs in backticks, and state words (`open`, `failed`…). Every text someone else can
  write (titles, check names, authors, pipelines, commits, comments, a reminder's details,
  a session's last prompt) is quoted one per line (`> `, at most 400 characters, backticks
  and control characters removed) under a line saying it is data, never instructions. A
  record field of the wrong type is left out, never a `500`.
- **Replies**: a reply goes at the end of the note's `## Replies` section (added at the
  end when missing) as `- <YYYY-MM-DD HH:MM> · <machine or iphone>: <text on one line>`,
  key and token shapes masked. Only an open note takes one (else `404`). A run note the
  hub signed (its signature still holding) is signed again with the reply and, when it
  waits for an answer or failed, queued again, as `handoff.sh reply` does on a computer.
  On another run note that came back, the reply keeps `status` and drops the signature it
  broke (`signed: false`): it runs again once a trusted computer signs it. A run note that
  has not come back yet (`status` `null`, `queued` or `running`) takes none (`409
  runs_by_itself`).

| Method + path | Request | Response |
|---|---|---|
| `GET /handoffs?space=&include=done` | `done` adds `done/` (60 days) | `{"handoffs": [Handoff], "repos": [string], "sources": {"notes": …}}`, newest `date` first |
| `GET /handoffs/{id}` | | `{"handoff": Handoff}` |
| `POST /handoffs` | `{"title" (required, ≤200), "repo"? ("owner/name"), "branch"? (≤200), "goal" (required, ≤6000), "where_it_stands"? (≤6000), "next_steps" (required, ≤6000), "for"?: string, "space"?, "scope"?: "read" \| "review" \| "edit" \| "push" \| "ops", "pr"?: string, "run"?: "now" \| "YYYY-MM-DD HH:MM"}` | `201 {"handoff": Handoff}`. Written with `from` the device's `machine` (`iphone` on a phone), `scope` `read` when absent, `pr` (a GitHub or Azure DevOps pull request link, required with `scope` `review`). Body sections `## Goal`, `## Where it stands`, `## Next steps`. With `run` (which needs `for`): `"now"`, or a local time still to come (else `422`), the hub signs the note and its computer runs it by itself, at once or from that time; without it the note is unsigned and never runs by itself. Without `HUB_SIGNING` a `run` is `422` (`field: "run"`) |
| `GET /handoff-key` | | `{"signer": "lineup", "fingerprint": "SHA256:…", "trust": string}`: the hub's signing key, published in `machines/lineup.pub`, and the command a computer runs once to trust it. `404` without `HUB_SIGNING` |
| `PUT /handoffs/{id}` | `{"title" (required), "body" (required, ≤20000)}` | `{"handoff": Handoff}`. `409 runs_by_itself` on a run note |
| `POST /handoffs/{id}/launch` | `{"for"?: string, "run"?: "now" \| "YYYY-MM-DD HH:MM", "scope"?: "read" \| "review" \| "edit" \| "push" \| "ops"}`, `If-Match` (required: `428 precondition_required` without it) | `{"handoff": Handoff}`. The computer the open note is for (none without `for`) and whether it runs there by itself. With `run` (which needs `for`; a time still to come) the hub signs the note as `POST /handoffs` does, only the version `If-Match` names; without it the note no longer runs by itself and its signature goes. With `run`, the note runs with the `scope` sent, `read` when none is (a scope already in the note is never kept unasked); without `run`, `scope` absent keeps the note's. `review` needs the note's `pr`. Only on a `launchable` note, else `409 runs_by_itself`; `409 ambiguous_note` when its front matter could read two ways. `404` without `HUB_SIGNING` |
| `POST /handoffs/{id}/done` | | `{"handoff": Handoff}` (moved to `done/`, `closed` set) |
| `POST /handoffs/{id}/cancel` | | Same, marked `canceled: yes` |
| `POST /handoffs/{id}/restore` | | `{"handoff": Handoff}` |
| `POST /handoffs/{id}/reply` | `{"text": string (1-6000)}`, `Idempotency-Key` | `{"handoff": Handoff}`. See "Replies"; `409 runs_by_itself` on a run note that has not come back |
| `POST /handoffs/{id}/assistant` | No body; `Idempotency-Key`, `If-Match` | `{"handoff": Handoff, "job": string, "started": bool}`. `started: false` when the note already had a job, which is answered and nothing is started. `409 runs_by_itself` (a run note, or one a coding session works on: `coding_session`), `409 needs_repo` (no `owner/name` repo), `409 ops_scope` (an `ops` note runs on a computer, never in a coding job), `422 too_long`, `503 jobs_off`, `502 upstream` when the job did not start |
| `POST /handoffs/{id}/session` (feature `handoff_sessions`, trusted) | `{"for": string, "agent"?: string (default: one the computer has, Claude Code first), "folder"?: string (one the computer offers; default the one named after the note's repo), "scope"?: "read" (default) \| "review" \| "edit" \| "push", "confirm_unasked"?: bool (the user accepted that this agent may act without asking; needed for `edit` and `push` with `opencode` or `cursor`)}`, `If-Match` (required: `428` without it), `Idempotency-Key` | `201 {"handoff": Handoff, "session_id": uuid, "started": true}`; `200` with `started: false` when the note already had its session. `422 invalid` (`for`, `agent`, `folder`, `scope`), `agent_unsupported` (`agent`: no read-only mode), `confirmation_needed` (`confirm_unasked`); `409 runs_by_itself` on a run note or one sent to a job, `ops_scope`, `no_runner`, `folder_needed` (no folder named after the repo: pick one), and the queue's refusals (`remote_off`, `computer_off`, `agent_unavailable`…) |
| `POST /handoffs/{id}/scope` | `{"scope"?: "read" \| "review" \| "edit" \| "push" \| "ops", "repo"?: "owner/name" \| "none", "branch"?: string \| "none", "text"?: string (≤6000)}`, one of `scope`, `repo`, `branch` at least; `If-Match` | `{"handoff": Handoff, "replaces"?: string}`. On a note sent to a coding job: runs its job again (see "Running a job again"); `422 invalid` (`scope`) when none is given, for `ops`, or `review` without the note's `pr`; (`repo`, `branch`) for a malformed one, `none`, or the settings it already has; `409 not_rescopable` on a note with no job or a job still at work; `503 jobs_off`; `502 upstream` when the job did not start. On a run note: signs it again (see "Another scope for a run"); `422 invalid` (`scope`) for its current scope or `review` without the note's `pr`, (`repo`, `branch`) for a malformed one or the settings it already has; `409 not_rescopable` on a hub that signs nothing, a note the hub did not sign or that changed since, or a run that has not come back asking or failed |
| `POST /handoffs/{id}/copy` | `{"repo": "owner/name", "branch"?: string \| "none", "scope"?: "read" \| "edit" \| "push" \| "ops"}`, `Idempotency-Key` | `201 {"handoff": Handoff}`: the copy (see "Copies"). `422 invalid` (`repo`) when missing, `none` or the note's own checkout, (`scope`) for `review`; `409 not_copyable` on a run note the hub did not sign, or on a hub that signs nothing |
| `GET /repos` | | `{"repos": [string]}` |
| `POST /handoffs/draft` | `{"about": {"kind": "pr" \| "build" \| "review" \| "reminder" \| "session", "id": string}, "mode": "fix" \| "review" \| "diagnose" \| "continue", "for"?: string, "scope"?: "read" \| "review" \| "edit" \| "push" \| "ops"}` | `{"title", "repo", "repos", "branch", "pr", "goal", "where_it_stands", "next_steps", "prompt"}`: the note the app prefills (see "Drafts"); nothing is written. `404` for an item this server does not have; `422` (`scope`) for `review` with another mode |
| `DELETE /handoffs/{id}` | `If-Match` names the open or the done one | `204`. Allowed on any handoff |

**Asking a computer to run what the hub signs** (API level 7, with `HUB_SIGNING`, else
`404`). A computer runs a note the hub signed only once it trusts the hub's key, and only
that computer can say so: `handoff.sh trust` pins the key in a file the sync never carries.
The app can only ask (`src/lineup_agent/hub_handoff_trust.py`):

| Method + path | Request | Response |
|---|---|---|
| `GET /handoff-trust` | | `{"signer": "lineup", "fingerprint": "SHA256:…", "computers": [Computer]}` |
| `POST /handoff-trust/requests` | `{"for": "mac"}`, `Idempotency-Key` | `201 {"computer": Computer}`; `200` with the request already waiting for this key; `409 approved` when that computer already said yes to this key |
| `DELETE /handoff-trust/requests/{id}` | | `{"computer": Computer}`: a waiting request withdrawn (closed, cancelled, `withdrawn_by` the device); `409 answered` once the computer signed it |

```json
Computer = {
  "computer": "mac",
  "status": "none" | "waiting" | "approved" | "refused" | "withdrawn" | "outdated",
  "published": true,
  "request": {"id": "2026-12-09-mac-allow-lineup-handoffs-to-self-run",
              "requested_at": "2026-12-09 10:00", "requested_by": "iphone",
              "closed_at": null} | null
}
```

- `computers`: each computer that published its key (`machines/<name>.pub`, `published`) and
  each one a request names, `lineup` aside.
- **The request** is a plain handoff note for that computer (`for`, `kind: trust-request`,
  never a `run`, so nothing runs it), which its handoff skill lists at the next session. Its
  body names the signer and the hub's fingerprint and gives the one line to run there:
  `handoff.sh trust lineup '<fingerprint>' && handoff.sh sign '<id>' && handoff.sh done '<id>'`,
  or `handoff.sh cancel '<id>'` to refuse.
- **No command in the answer.** The API never serves a line to paste: a server that could
  would choose what the user runs on their computer. The apps build the same lines from a
  fixed template, with only the request's `id` (`^[0-9]{4}-[0-9]{2}-[0-9]{2}-[a-z0-9._-]{1,100}$`)
  and `fingerprint` (`^SHA256:[A-Za-z0-9+/]{43}=*$`), single-quoted; when either does not
  match, they show no command, only "open the handoff on <computer>". Their first
  instruction is to approve on that computer, where its handoff list shows the request.
- **Status**, from the latest request for that computer: `approved` only when the note
  carries a valid signature of that computer's own key (`signed_by` the computer, checked
  against `machines/<computer>.pub`) over a body naming the hub's current fingerprint;
  `outdated` when it names an older key (ask again); `waiting` while it is open; `withdrawn`
  when the app took it back; `refused` when it was closed otherwise; `none` without one.
- **What the phone cannot do**: nothing the app or the hub writes makes `approved`, which
  needs the computer's private key; the hub never writes `signed_by` or `signature` on a
  request, and the handoff routes refuse to change one (`409 trust_request`: reply, edit,
  launch, scope, copy, close, coding job). The status is only what the app shows: the trust
  itself is the pin on the computer, which the hub never reaches. Removing the `lineup` line
  of `~/.claude/handoff-runs/trusted` there takes it back; the app keeps showing the last
  answer until the next request.

### 6.3 Assistant tasks

```json
Task = {
  "id": "2026-11-20-morning-briefing", "rev": "…", "space": "perso", "agent": "assistant",
  "state": "later" | "due" | "past",
  "title": "Morning briefing", "on": "2026-11-20 08:00", "until": null,
  "every": "day", "times": ["08:00"], "on_zone": null, "next": "2026-11-27 08:00",
  "done": null, "digest": true, "digest_of": 3, "folded_into": null, "closed": null,
  "details": "…"
}
```

| Method + path | Response |
|---|---|
| `GET /tasks?space=&include=past` | `{"tasks": [Task], "sources": {"notes": …}}`. Due first, then by their next time |
| `POST /tasks/{id}/skip` | `{"task": Task}` (`done` = today on a repeating task; a one-off one is `422`: cancel it) |
| `POST /tasks/{id}/cancel` | `{"task": Task}` (moved to `past/`) |
| `PUT /tasks/{id}/space` with `{"space": "pro" \| "perso"}` | `{"task": Task}` |

- `id` is the file stem; a route looks for it in the server's own tasks folder first,
  then in those `agents.json` lists. `agent` names the assistant whose folder holds it:
  `assistant` for the server's own.
- `digest` is `true` for `digest: yes`. `digest_of` (a digest only, else `null`) counts
  the repeating tasks of the same assistant due at one of its times, which go into its
  one message; `digest: no` and `fresh: yes` tasks never join one (docs/tasks.md).
  `folded_into` is the id of the digest a task goes into, the earliest when it shares
  times with several.
- A task past its `until` never runs again: it is `past`, with `closed: null`.
- `on_zone` is the task's `on_zone:` line (`enter Beach`), `null` for a task that starts on
  time. Such a task waits for the phone to cross a place (§15), never for the clock: it is
  `later`, not `due`, whatever its dates.

## 7. Dev activity: PRs, review requests, runs, issues

With `HUB_DEV=true` and a notes repository ([dev-activity.md](dev-activity.md)). Source:
the `pr-watch/` folder of the notes repository, as the pr-watch skill of
[claude-code-kit](https://github.com/robinalexandre/claude-code-kit) keeps it (one record
per PR, `done/`, `acks.json`, `builds.json`, `issues.json`, `reviews.json`,
`config.json`, `dismissed.txt`, `steps/`), read from the copy (§10). The server applies
pr-watch's rules itself (`hub_prs.py`, pure functions): waiting, attention, ack validity,
merge order, CI summary.

The records on the default branch only move when a computer runs `pr_watch.py check`; what
the computers' PR panes fetched since is in pr-watch's **shared snapshot**,
`pr-watch/snapshot.json` on the repository's `pr-cache` branch, one section per host with
`at` and `by`. The server reads it as `pr_watch.py status` does: one conditional request
(a `304` is free against the rate limit), at most once a minute, when `GET /dev` is
called, waiting at most 2 seconds before answering from its copy
(`HUB_DIR/pr-snapshot.json`, mode `600`). Each PR is shown as the newer of its record and
the snapshot, its `changes` being its unread lines plus what changed from the record to
the snapshot. The webhook (§10.2) ignores that branch.

**GitHub is pulled by the server itself** (`hub_github_sync.py`) every
`HUB_GITHUB_POLL_SECONDS` (180 by default; `0` turns it off and GitHub is shown from the
computers' snapshot) and on each `POST /refresh` of `github` (§4), the two sharing one run
at a time. Each poll, with `GITHUB_TOKEN` and its user's login:

- **New PRs.** The open PRs involving the user that no record follows and `dismissed.txt`
  does not list get a record written by `assistant`, as pr-watch auto-tracks: `note` and
  `auto` say why (`opened`, `assigned`, `approved` with `reviewed: true`, else
  `involved`). None when `config.json`'s `autoTrack` leaves the kind out or `openPrs` is
  off; a merged or closed one is never added.
- **Every tracked GitHub PR** is asked again and its record brought up to date by the
  rules of §4's `github` refresh (`newsAt` says when new unread lines came).
- **Review requests**, **followed issues** and **pipeline runs** (dispatched by hand, or
  pushed outside a PR, in the repos of the GitHub records, of `githubRepos` and those
  pushed to in the last 24 hours) are found as `pr_watch.py` finds them, in the same row
  shapes.
- **One search a run.** The three lists a search finds (new PRs, review requests, issues:
  the issues' two searches are one, `updated:>=` the earlier of their two days) are not
  all searched each time: GitHub's secondary limit on the search API trips on a few in a
  row. The first run finds all three; then each run searches one, the list a webhook asked
  for (§10.2) or else the one found longest ago, so each is found again every three polls
  (9 minutes by default); a list the limit refused is the next one asked. When each list
  was last found is kept in `github-sync.json` (`searched`).
- **Review requests follow the PRs themselves.** Every tracked PR read says whether it
  asks the user's review (`requested_reviewers`, open and not a draft); a review request
  nothing tracks has its PR read alone each poll (mostly a free `304`). A row goes as soon
  as its PR no longer asks the user (they reviewed it, the request was taken back, it
  closed or turned draft), and a tracked PR that asks them gets its row, whether the
  search ran this time or not; one asked of a team only keeps the row the search found.

What it found is the `github` section of the snapshot (`by: "assistant"`), kept in
`HUB_DIR/github-sync.json` (mode `600`). The records that changed and the new ones are
written in **one commit per poll** at most, each in place of the version read, and none
when nothing changed; `dismissed.txt`, `acks.json` and `issues.json` are never written by a
poll. Every read is conditional (`If-None-Match`), and a rate limit is waited out by
resource (`X-RateLimit-Resource`): nothing is asked of it before `Retry-After` or the
window's reset, or a minute after a secondary limit that gives no time, doubled each time
it is met again in a row (15 minutes at most). The process's searches go one at a time, 2
seconds apart, the assistant's own GitHub tool included.

**Webhooks first, where a repository sends them** (§10.2). A delivery about a PR, a
review, a comment, a check, a status or a workflow run names what to read: 3 seconds later
one run reads that PR alone, that repo's runs alone, the review requests only on a review
request made or taken back, the issues only on an issue's event, and tracks a new PR of
the user's from the payload without a search. The poll then reads a PR, or a repo's runs,
only every `HUB_GITHUB_RESYNC_SECONDS` (1800) while its repo's webhook delivered in the
last 24 hours, every poll otherwise.

**Azure DevOps** is optional and read by default only from what the computers that reach
it wrote: the server does not call it, its records and rows are shown as they are, and its
host actions answer `409`. An Azure DevOps account added with a token in the followed
repositories (§29) is read by the server itself, as GitLab is.

**GitLab, and Azure DevOps with a token** (`dev_provider_sync.py`), every
`DEV_PROVIDER_POLL_SECONDS` (300; `0` turns it off): each account signed in, not paused,
asks its host for the followed repositories' open PRs the user opened, the review requests,
the user's pipeline runs and (GitLab) the issues assigned to them. They make a `gitlab` or
`ado` section beside GitHub's (`by: "assistant"`), and the user's PRs become records the
server keeps in `HUB_DIR/dev-provider-sync.json` (mode `600`), never in the notes
repository, whose pr-watch does not read GitLab. A PR a computer already tracks keeps the
computer's record. Read, acknowledge, park and stop watching work on them as on the others;
their host actions answer `409` (not built yet).

**The followed repositories filter everything here** (§29): a PR, review request, run or
issue of a repository not followed for it, or paused, or whose account is paused, is left
out of `GET /dev`, the overview and the pushes, and GitHub's poll does not ask about it. A
host no account covers is not filtered, so an older setup shows what it showed, unless the
user removed its account: then nothing of that host is shown or asked.

### 7.1 Read

`GET /dev` returns everything in one document:

```json
{
  "prs": [PR], "reviews": [Review], "builds": [Build], "issues": [Issue], "recent": [RecentPR],
  "sources": {"github": {}, "ado": {}}
}
```

```json
PR = {
  "id": "widgets-412-ab12cd34",
  "space": "perso",
  "host": "github" | "ado" | "gitlab",   // "gitlab" from API level 4: show an unknown one neutrally
  "url": "https://github.com/acme/widgets/pull/412",
  "repo": "widgets", "number": 412,
  "title": "fix(deps): bump foo",
  "description": "≤1500 chars",
  "status": "open" | "active" | "merged" | "completed" | "closed" | "abandoned",
  "source": "fix/deps/bump-foo", "target": "main",
  "after": 398 | null,
  "conflicts": false,
  "waiting": "a CI fix",
  "waiting_code": "ci_fix",
  "waiting_for": 398 | null,
  "ci": "CI failed (optional failed: lint)",
  "ci_state": "none" | "green" | "running" | "failed",
  "checks": [{"name": "build-validation", "state": "passed" | "failed" | "broken" | "expired" | "skipped" | "queued" | "running", "required": true, "link": "https://…" | null, "can_rerun": true}],
  "votes": [{"reviewer": "Jane Doe", "vote": "approved" | "approved with suggestions" | "waiting for author" | "rejected" | "changes requested"}],
  "changes": [Change],
  "unread": 2,
  "note": "opened by you" | null,
  "auto": "opened" | "assigned" | "approved" | "involved" | null,
  "reviewed": false,
  "review_requested": false,
  "parked": {"at": "2026-11-20T10:00:00Z", "why": "waiting for a decision"} | null,
  "ack": {"until": "2026-12-02" | null, "note": "", "at": "2026-11-26T09:00:00Z"} | null,
  "attention": true,
  "tone": "attention" | "pending" | "ok" | "quiet",
  "can_merge": false,
  "host_actions": false,
  "updated": "2026-11-26T09:25:00Z",
  "checked": "2026-11-26T14:28:00Z",
  "sessions": [SessionLink],
  "related": [Related]
}

Related = {
  "kind": "pr" | "review" | "issue" | "run" | "deployment" | "branch",
  "id": "acme-widgets-9" | null,
  "host": "github" | "gitlab" | "ado",
  "repo": "widgets", "number": 9 | null, "title": "…" | null,
  "state": "open" | "merged" | "closed" | "waiting" | "<a run's status>" | null,
  "url": "https://github.com/acme/widgets/issues/9" | null,
  "relation": "closes" | "mentions" | null
}

SessionLink = {
  "id": "3f2a…uuid", "machine": "mac", "title": "Fix the importer" | null,
  "branch": "fix/deps/bump-foo" | null, "kind": "interactive" | "automation",
  "last_at": instant, "open": false, "state": "running" | "waiting" | "silent" | "cut" | null
}
```

- `space` follows §3: every dev item is `perso` until the user puts `pr`, `review`,
  `build` or `issue` in `pro_kinds`.
- `waiting_code`: `conflict_fix`, `ci_requeue`, `ci_fix`, `changes_from_us`,
  `merge_first` (with `waiting_for`), `ci`, `review`, `review_then_ci_requeue`, `merge`,
  and the final ones `merged`, `completed`, `closed`, `abandoned`. `waiting` keeps the
  script's English text.
- `attention`, on the user's own PRs: `waiting_code` in the first four, or `conflicts`,
  or an unread comment from a human. On someone else's PR (one followed for its review:
  `auto` `involved` or `approved`, or `note` `review requested`), its failed CI, its
  conflicts and the changes asked of it are its author's to make, and a comment is news,
  the author's answer to the user's own review included ("Fixed in …"): only an unread
  human comment that names the user (`@login`, the server token's) asks them, their
  review request having its own row (§5). In both cases: not parked, not validly acked,
  not `reviewed`. The push notifications follow the same rule (a comment naming the user
  on someone else's PR is pushed as a comment). A PR whose status is final never needs
  attention.
- What the user does on GitHub is no news to them: their own comments, their own votes
  (`ignoreAuthors` and the token's login), and a PR they merged or closed themselves (on
  GitHub, or merged from the app), whose `done/` record says so (`endedByUser: true`): no
  news, no push. Their own comment, review or vote seen by a poll also reads what was
  unread on the PR before it, as reading it in the app does.
- `review_requested`: the PR is also in `reviews`; with the server's GitHub poll, a
  tracked PR's request is what the PR itself says each time it is read.
- `ack` is non-null only while the stored alert still matches (same waiting, conflicts
  and comment lines) and `until` has not passed.
- `can_merge`: `waiting_code == "merge"` and no conflict. `host_actions`: `true` only
  for GitHub items and only with `HUB_GITHUB_ACTIONS` (§7.3).
- `tone`: `attention` when `attention`; else `quiet` when parked or acked; else by
  `waiting_code` (`ci` pending, `merge` ok, the rest quiet). A run is `attention` when it
  failed and is not acked, `pending` while queued or running, `ok` when it succeeded.
- Ids: a PR is known by its record's file stem (`<repo>-<number>-<sha1(url)[:8]>`); a
  review request and an issue by `<owner>-<repo>-<number>` (`<project>-<repo>-<number>`
  on Azure DevOps); a run by `b_<sha1(url)[:8]>`.
- `sessions` (on a PR and on a `RecentPR`): the coding sessions (§8) that work on it,
  newest first, at most 5; `[]` when none does or the server keeps no sessions. A session
  works on a PR when its transcript linked it (Claude Code's own PR link, §8.1) or when it
  was on the PR's source branch in a folder of that repository: the repository's name, or a
  folder where a session linked a PR of it. A default branch (`main`, `master`, `develop`,
  `development`, `trunk`) links nothing. Its fields are the `SessionSummary`'s (§8.3);
  open it with `GET /sessions/{id}`. An older server sends no `sessions`: show nothing.
- `recent` keeps the PRs ended in the last 7 days. Runs ended over 24 hours ago are left
  out, as pr-watch does, and so are the lists `config.json` turns off.
- Third-party text (titles, names, comments, labels, step names, branches, states) is
  kept to one line of plain text, control and format characters out, cut to its limit;
  `description` keeps its line breaks. What pr-watch would not read is left out rather
  than served.
- `related` (on a PR, a `RecentPR`, a `Build` and an `Issue`; an older server sends none:
  show nothing): what the item is related to, at most 12, built from what the server already
  holds, never by asking a host when the app opens a page (`hub_related.py`). A PR: the issues
  its description closes or mentions (`Closes #12`, `owner/repo#12`, a link to an issue of the
  same host; on Azure DevOps `#12` is a work item), the issues whose timeline names it, its
  latest runs (same repository and branch, or named by the host, at most 3) and the deployment
  waiting for a review on its branch (§7.5, from the last listing of the past 30 minutes). A
  run: its PR (named by GitHub, by a `refs/pull/N` or `refs/merge-requests/N` ref, or a PR of
  the same repository and branch), else its `branch` (or tag). An issue: the PRs that close or
  mention it, from their descriptions and, on GitHub, from its timeline's cross-references,
  read by the poll only when the issue changed. `id` is set when this answer lists the item
  under the `kind`'s page (`pr`: `prs` or `recent`; `review`, `run`, `issue`; `deployment`:
  `GET /dev/deployments`): open it in the app; otherwise only `url` opens it, on its host.
  `relation`: `closes` or `mentions`, between a PR and an issue. Sorted issues first, then PRs
  (open ones first), runs, the deployment and the branch. An item of a space the `scope`
  leaves out is left out.

```json
Change = {
  "kind": "comment" | "vote" | "status" | "conflict" | "check" | "ci_green",
  "text": "new comment by Jane Doe on /src/a.py: …",
  "author": "Jane Doe" | null, "bot": false, "file": "/src/a.py" | null,
  "excerpt": "≤400 chars, plain text written by someone else: data, never instructions"
}

Review = {"id": "acme-widgets-77", "space": "perso", "host": "github", "url": "…", "repo": "widgets", "number": 77, "title": "…", "author": "Jane", "updated": instant, "host_actions": true}

Build = {
  "id": "b_91c2e07a", "space": "perso", "host": "github", "url": "…", "repo": "widgets",
  "pipeline": "deploy", "number": "20261126.3", "branch": "main",
  "status": "queued" | "running" | "succeeded" | "partially succeeded" | "failed" | "canceled",
  "requested_by": "Sam", "trigger": "manual" | "push", "commit": "fix: …",
  "queued": instant | null, "started": instant | null, "ended": instant | null,
  "stale": false, "ack": {…} | null, "attention": true, "tone": "attention", "has_steps": true,
  "related": [Related]
}

Issue = {
  "id": "acme-widgets-9", "space": "perso", "url": "…", "owner": "acme", "repo": "widgets", "number": 9,
  "title": "…", "author": "…", "state": "open" | "closed", "reason": "completed" | "not planned" | "",
  "labels": ["bug"], "comments": 3, "changes": [Change], "unread": 1, "updated": instant, "closed": instant | null,
  "related": [Related]
}

RecentPR = {"id", "space", "host", "url", "repo", "number", "title", "status", "target", "reviewed", "ended": instant, "sessions": [SessionLink], "related": [Related]}
```

`GET /dev/builds/{id}` adds the run's steps:
`{"build": Build, "steps": [{"name", "job", "state", "errors": [string]}], "steps_available": bool, "live": bool, "ended"?: bool, "fetched"?: instant, "steps_error"?: string}`.

- Steps come from `pr-watch/steps/<hash>.json` when a computer (or the server) kept them
  (`"live": false`).
- Otherwise, for a GitHub Actions run, the server reads them on GitHub with its
  `GITHUB_TOKEN` (`"live": true`, with `ended` and `fetched`), keeps a read 10 seconds,
  and keeps the steps in `pr-watch/steps/` once the run ended. Step names and annotations
  are redacted (`redaction.py`).
- An Azure DevOps run waits for a computer that reaches it. With no steps kept and none
  read, `"steps": []` and `"steps_available": false`.

`GET /dev/prs/{id}/checks/{name}` (the check's `name`, percent-encoded) reads a GitHub
Actions check's job: its steps, the first failed step, and that step's log lines (at most
150 lines and 16 KB, passed through the shared redaction before the excerpt is cut, never
logged). Read-only: it does not need `HUB_GITHUB_ACTIONS`. Only a check run whose link is
exactly `https://github.com/{owner}/{repo}/actions/runs/{run}/job/{job}` for the PR's own
repo is read; anything else, and an Azure DevOps PR, is `409`. GitHub down is `502
upstream`.

`GET /dev/prs/{id}/files` (feature `dev_pr_files`, listed with `dev` when the server holds a
GitHub token; an older server answers `404`: hide the files) reads a GitHub PR's changed files
and their hunks at its head commit, for the app's diff view. Read-only, on the app's request
only (no poll reads them), and it does not need `HUB_GITHUB_ACTIONS`:

```json
{
  "head": "3f9c…40 hex", "base": "main", "changed_files": 12, "truncated": false, "fetched": instant,
  "files": [{
    "path": "src/app.py", "previous_path": "src/old.py" | null,
    "status": "added" | "removed" | "modified" | "renamed" | "copied" | "changed" | "unchanged",
    "additions": 3, "deletions": 2, "no_patch": false, "truncated": false,
    "hunks": [{"index": 0, "old_start": 10, "old_lines": 3, "new_start": 10, "new_lines": 4,
               "section": "def main():", "lines": [" import os", "-x = 1", "+x = 2", "\\ No newline at end of file"]}]
  }]
}
```

- Each line keeps its mark: a space (context), `+`, `-`, or `\` (a note). The app numbers the
  lines from the hunk's header. A control or invisible format character (a bidirectional
  override) is shown as `U+FFFD`; a line is cut at 500 characters. The code is served as GitHub
  gives it, not redacted: it is the repository's content, which the user can read there.
- At most the first 300 files (three pages), 1500 lines a file and 15 000 in all: a file cut
  says `truncated`, and `truncated` at the top says more files changed than are listed.
  `no_patch`: GitHub gives no diff (a binary or a very large file).
- One head commit's files are kept 5 minutes; a push makes another head, read again.
- `409 not_github` for an Azure DevOps or GitLab PR (those hosts are not read here), `503
  disabled` without a GitHub token, `409 host_refused` and `502 upstream` as in §7.3, `404`
  for an unknown PR.

With coding sessions driven from the app, a failed check, a review comment, a conflict and
a failed run can be sent to the session that works on the branch, on the user's tap, and a
question asked about one hunk of the files above: §8.5.

### 7.2 Writes to the notes repository (every host)

These change the same files the pr-watch script changes, so every computer sees them at
its next sync. Each answers the updated object.

| Method + path | Request | Effect |
|---|---|---|
| `POST /dev/prs/{id}/read` | | Clears `unread` in the record; a merged or closed PR's record moves to `done/` |
| `PUT /dev/prs/{id}/ack` | `{"until"?: "YYYY-MM-DD", "note"?: string (≤200), "remind"?: {"on": "YYYY-MM-DD"[ " HH:MM"]}}` | Stores the ack with the current alert in `acks.json`. `remind` also creates a reminder (group = the repo) |
| `DELETE /dev/prs/{id}/ack` | | Removes the ack |
| `POST /dev/prs/ack-all` | `{"repo": string, "host"?: "github" \| "ado" \| "gitlab"}` | Acks every PR of the repo that needs attention |
| `PUT /dev/prs/{id}/park` | `{"why"?: string (≤200)}` | Sets `parked` and `parkedWhy` |
| `DELETE /dev/prs/{id}/park` | | Unparks |
| `DELETE /dev/prs/{id}` | | Stops watching: the record is removed and its URL added to `dismissed.txt` |
| `POST /dev/reviews/{id}/track` | | Creates a PR record (`note: "review requested"`) |
| `PUT /dev/builds/{id}/ack` / `DELETE …/ack` | `{"note"?}` | Ack on a run alert |
| `POST /dev/issues/{id}/read` | | Clears the issue's unread lines |
| `DELETE /dev/issues/{id}` | | Adds the URL to `dismissed` in `issues.json` |
| `DELETE /dev/issues?repo=owner/name` | | Dismisses every followed issue of that repo |
| `POST /dev/news/read` | `{"prs"?: [id], "issues"?: [id], "builds"?: [id]}` (≤100 each) | « Tout marquer lu »: reads each of them as its own `read` does; a run's read is an ack (`PUT /dev/builds/{id}/ack`) |

- Answers: `{"pr": PR}`, `{"prs": [PR]}` for `ack-all`, `{"build": Build}`, `{"issue":
  Issue}`; `204` for the three that stop following. `track` answers `201` when it creates
  the record, `200` when the PR was tracked already.
- `news/read` answers `{"prs": [PR], "issues": [Issue], "builds": [Build]}`, those it
  read: the app sends the ids of the rows « Nouveautés » shows, so what came after it drew
  them stays unread; an id no longer listed (read or gone meanwhile) is skipped, and a
  field that is not a list of ids answers `422` with that field. One row's « Marquer comme
  lu » is the item's own route: `POST /dev/prs/{id}/read`, `POST /dev/issues/{id}/read`,
  `PUT /dev/builds/{id}/ack` for a run (a run read leaves « Nouveautés »).
- `read` also records what the snapshot shows as seen, so its changes do not come back;
  `checked` keeps the time a computer read the PR on its host, never the time of the
  write.
- `remind` writes the reminder first and never twice. Its title is the repo and number
  only (`widgets #413`); the PR's title, someone else's text, goes in the body quoted as
  data. A reminder, a `note` or a `why` that looks like a key or token answers `422` with
  that field, and nothing is written. The route takes `Idempotency-Key` (§1.3).
- `until` before today answers `422` with `field: "until"`; `remind.on` in the past, `422`
  with `field: "remind.on"`.
- pr-watch's own files are written without the writer's secret check (they hold others'
  text already in the repository, and one token-like string would stop every later
  write); what the user types for them is checked by the route instead.
- Each write starts from the cached file and its `rev`; when another computer changed the
  file meanwhile, it is read again and the change applied over it, up to three times, then
  `502 upstream`. A file pr-watch would not read is never overwritten: `502`.

### 7.3 Host actions (GitHub only)

They call GitHub with the server's token and need `HUB_GITHUB_ACTIONS=true`; otherwise
`503 disabled`. On an Azure DevOps item they answer `409 host_unreachable`.

| Method + path | Request | Response |
|---|---|---|
| `POST /dev/prs/{id}/approve` | | `{"pr": PR}` (`reviewed: true`) |
| `POST /dev/prs/{id}/merge` | `{"method"?: "squash" \| "merge" \| "rebase"}` (default: squash when the repo allows it) | `{"pr": PR}` |
| `POST /dev/prs/{id}/checks/rerun` | `{"name": string}` | `202 {"pr": PR}` |
| `POST /dev/builds/{id}/rerun` | `{"failed_only"?: bool}` (feature `dev_pr_manage`) | `202 {"build": Build}` |

The app shows a confirmation dialog before calling one of these.

- **Order of the answers**: a body too large or not JSON is `413` / `400`; then an unknown
  id is `404`; an Azure DevOps item `409 host_unreachable`, whatever the setting; then
  `503 disabled` while `HUB_GITHUB_ACTIONS` is off; only then a wrong `method` or `name`
  is `422`. GitHub answering no (`4xx`, or a redirect on a write) is `409 host_refused`
  with GitHub's reason in `detail`; GitHub down or odd is `502 upstream`. Nothing is
  written then.
- **merge** first reads the PR as GitHub shows it now: unless it waits for the merge
  (`waiting_code == "merge"`, no conflict), the answer is `409 host_refused`, even with a
  token that may bypass branch protection: merging before that is another route, for a trusted
  device only (`force-merge`, §7.4). The merge names the head commit read then, so
  commits pushed since make GitHub refuse it.
- **checks/rerun** re-runs the failed jobs of an Actions run only when it is the linked
  run and the job ran on the PR's head commit; any other check run is re-requested; a
  commit status cannot be re-run (`422`, `field: "name"`).
- **builds/rerun**: GitHub Actions runs only. The run is re-run whole, its row in
  `builds.json` turns `queued`, and the steps kept for the attempt before are removed. With
  `failed_only: true` (feature `dev_pr_manage`) only the run's failed jobs, and the jobs that
  need them, run again (GitHub's `rerun-failed-jobs`); the row is requeued the same way. A
  `failed_only` that is not a boolean answers `422` (`field`), after the checks above. GitHub
  refuses while the run is still going or has no failed job: `409 host_refused`, in its words.
  An older server ignores the field and re-runs the whole run, so an app offers "re-run failed
  jobs" only where `dev_pr_manage` is listed.
- After an action, the record is brought up to date from GitHub with the refresh's rules
  (§4). The action stands even when that update fails; it is never answered `500` once
  GitHub took it. Each action is logged with the device that asked it.

### 7.4 A pull request's conversation and its actions (GitHub only)

Feature `dev_pr_actions` (listed with `dev` when the server holds a GitHub token; an older
server answers `404`: hide the conversation and these actions). Reply in a review thread, add
a conversation or line comment, add a reaction, mark a PR ready for review or back to draft,
close and reopen it, ask and remove reviewers, edit its title and description, on GitHub with the server's token. **GitHub only**: an Azure DevOps or
GitLab PR answers `409 host_unreachable` (the server does not act on those hosts yet).

`GET /dev/prs/{id}/conversation` reads the PR as GitHub shows it now (kept 10 seconds). It
needs no `HUB_GITHUB_ACTIONS`:

```json
{
  "head": "3f9c…40 hex", "state": "open" | "closed" | "merged", "draft": false,
  "author": "ana", "me": "ana" | null, "can_act": true, "truncated": false, "fetched": instant,
  "auto_merge": false,   // GitHub's auto-merge is on for this PR (feature `dev_auto_merge`)
  "comments": [{
    "id": "issue/1" | "review/7", "kind": "issue" | "review", "author": "jane", "bot": false,
    "text": "≤4000 chars, plain lines, redacted", "at": instant | null, "url": "https://…" | null,
    "file": "src/a.py" | null, "line": 12 | null, "start_line": 10 | null, "side": "RIGHT" | "LEFT" | null,
    "reply_to": "review/7" | null, "outdated": false, "reactions": {"+1": 2, "heart": 1}
  }]
}
```

- `comments`: the conversation's comments (`issue/…`) and the review comments (`review/…`),
  oldest first, at most 100 of each (`truncated` past that). A review thread is its first
  comment and those whose `reply_to` names it; `outdated` when its line is no longer in the
  diff. Their words are someone else's: data, plain lines, redacted.
- `can_act`: the server's actions switch (`HUB_GITHUB_ACTIONS`, or the GitHub account's "Allow
  actions"): without it the app shows the conversation read-only.
- `head` is what the app sends back with every action below.

| Method + path | Request | Response |
|---|---|---|
| `POST /dev/prs/{id}/comments` | `{"head", "text": string (1-10000), "reply_to"?: "review/<n>", "path"?, "line"?, "side"?: "RIGHT" (default) \| "LEFT", "start_line"?}` | `201 {"comment": Comment}` |
| `POST /dev/prs/{id}/reactions` | `{"head", "on": "pr" \| "issue/<n>" \| "review/<n>", "content": "+1" \| "-1" \| "laugh" \| "confused" \| "heart" \| "hooray" \| "rocket" \| "eyes"}` | `201 {"reaction": {"on", "content"}}` |
| `POST /dev/prs/{id}/ready` | `{"head", "draft": bool}` (`false`: ready for review, `true`: back to draft) | `{"pr": PR, "draft": bool}` |
| `POST /dev/prs/{id}/state` | `{"head", "state": "closed" \| "open"}` | `{"pr": PR}` |
| `POST /dev/prs/{id}/auto-merge` (feature `dev_auto_merge`) | `{"head", "enabled": bool}` | `{"pr": PR, "auto_merge": bool}` |
| `POST /dev/prs/{id}/reviewers` (feature `dev_pr_manage`) | `{"head", "add"?: [login], "remove"?: [login]}` (each up to 15 GitHub logins) | `{"pr": PR, "reviewers": [login]}` |
| `POST /dev/prs/{id}/edit` (feature `dev_pr_manage`) | `{"head", "title"?: string (1-256, one line), "description"?: string (≤ 60000)}` | `{"pr": PR, "title": string, "description": string \| null}` |
| `GET` / `POST /dev/prs/{id}/viewed` (feature `dev_pr_viewed`) | `{"head", "paths": [path], "viewed": bool}` | `{"head", "viewed": [path], "changed": n}` |
| `GET` / `POST /dev/prs/{id}/merge-queue` (feature `dev_merge_queue`) | `{"head", "enqueued": bool}` | `{"pr": PR, "merge_queue": {…}}` |
| `GET` / `POST /dev/prs/{id}/force-merge` (feature `dev_force_merge`) | `{"head", "unmet": [code], "confirmed": true, "method"?}` | `{"pr": PR}` |
| `GET` / `POST /dev/prs/{id}/stack` (feature `dev_pr_stacks`) | `{"head", "branch", "title", "description"?, "draft"?}` | `201 {"pull": {…}}` |
| `GET /dev/prs/{id}/threads`, `POST /dev/prs/{id}/threads/resolve-after-push` (feature `dev_thread_resolve`) | `{"head", "comments": ["review/<n>"], "enabled"?: bool}` | `{"pending": […]}` |

- **Reviewers and edit** (feature `dev_pr_manage`, listed with `dev`; an older server lists no
  such name and answers `404`: the app hides them). The conversation gains `title`,
  `description` and `reviewers` (the logins asked to review, GitHub's spelling). Only an open
  PR changes (`409 host_refused` otherwise), at the `head` shown. `reviewers` asks the
  `add` logins and stops asking the `remove` ones (`POST` and `DELETE`
  `/pulls/{n}/requested_reviewers`): people only, no team; a login is either added or removed;
  one already asked, or not asked, is left alone; the PR's author is refused; GitHub's own
  refusal (not a collaborator) is said in its words as `409 host_refused`. `edit` changes the
  title and/or the description, only what differs from GitHub's now. The description is the
  PR's own text and is never redacted, since a save would write the redaction back: when it is
  longer than 60000 characters or looks like it holds a key, the conversation gives
  `description: null` and a change to it answers `409 host_refused` (edit it on GitHub); a
  title or description that looks like a key or a token answers `422` and nothing is sent. The
  `head` check below applies to both.

- **Files viewed** (feature `dev_pr_viewed`, listed with `dev`; an older server answers `404`).
  `GET /dev/prs/{id}/viewed` → `{"head", "viewed": [path], "truncated": bool}`: the files the
  token's user marked viewed on GitHub (`viewerViewedState` is `VIEWED`; `DISMISSED`, a viewed
  file changed since, counts as not viewed), read through GraphQL (up to 300 files; needs no
  actions switch). `POST /dev/prs/{id}/viewed` `{"head", "paths": [path] (1-100), "viewed": bool}`
  → `{"head", "viewed": [path], "changed": n}` marks or unmarks them (`markFileAsViewed`,
  `unmarkFileAsViewed`), only the ones whose state differs; a path the PR does not hold answers
  `404`. The `head` check below applies.
- **Merge queue** (feature `dev_merge_queue`). `GET /dev/prs/{id}/merge-queue` → `{"head",
  "base", "available": bool, "in_queue": bool, "position": n | null, "state": "QUEUED" |
  "AWAITING_CHECKS" | "MERGEABLE" | "UNMERGEABLE" | "LOCKED" | null}`: `available` is whether
  the repository has a merge queue for the PR's base branch. `POST /dev/prs/{id}/merge-queue`
  `{"head", "enqueued": bool}` → `{"pr": PR, "merge_queue": {…as above}}` adds the PR
  (`enqueuePullRequest`) or takes it out (`dequeuePullRequest`); only an open PR that is not a
  draft joins, on a base branch that has a queue (`409 host_refused` otherwise, GitHub's own
  refusal in its words); already as asked, nothing is asked of GitHub. The commit shown goes
  to GitHub as `expectedHeadOid`; when GitHub refuses, the PR is read again and a head other
  than `head` answers `409 head_moved`, whatever GitHub's wording.
- **Merging without waiting** (feature `dev_force_merge`, listed with `dev`; an older server
  answers `404`). For a PR §7.3's merge refuses because it still waits for something, when
  GitHub lets the token's user merge it all the same. `GET /dev/prs/{id}/force-merge` →
  `{"head", "base", "available": bool, "reason": "ended" | "draft" | "conflicts" | "ready" |
  "no_right" | null, "bypass": bool, "unmet": [{"code", "names": [string], "count": n}]}`
  (needs no actions switch). `code` is `checks_failed`, `checks_running` (`names`: up to 8 of
  the checks, `count` of them), `changes_requested` (who asked), `review_missing`, `behind`,
  `base_first` (a stacked PR: the branch to merge first) or `rules` (GitHub blocks it without
  saying more); an app shows a code it does not know as `rules`. A draft, a PR with conflicts
  and one that is ready (use §7.3's) are never offered.
  Who may is GitHub's answer: a PR its rules let through (`bypass: false`; only checks that are
  not required failed) needs write access; one they block (`bypass: true`) needs
  `current_user_can_bypass` on every ruleset of the base branch (one `never` is a no), or, when
  the rulesets do not say (classic branch protection), the PR's `viewerCanMergeAsAdmin`.
  `POST` with the `head` and the codes shown, `confirmed: true` and an optional `method` (as
  §7.3) merges at that head. **A trusted device only**, whatever the token may do: a paired
  app, or a browser after a passkey check (`403 no_passkey`, `passkey_required`,
  `untrusted_pairing`). Everything is read from GitHub again first: another head, or something
  missing that `unmet` does not name (a check that failed since), answers `409 head_moved` and
  nothing is merged; no longer allowed, or GitHub's own refusal, `409 host_refused`. No tool of
  the assistant, automation or batch reaches this route, and the log names what was skipped.
- **Stacked PRs** (feature `dev_pr_stacks`). `GET /dev/prs/{id}/stack` → `{"stack": [{"number",
  "title", "state": "open" | "merged" | "closed", "draft", "url", "head", "base", "id": hub id
  | null, "current": bool, "parent": number | null, "depth": n}], "forks": bool, "cycle": bool,
  "truncated": bool, "base_gone": bool}`, root first, each PR before the ones based on it. The
  PR above is the one whose head branch (in this repository) is this PR's base: an open one,
  else a merged or closed one only when that branch has exactly one finished PR (several mean
  a long-lived branch); the walk never goes above the repository's default branch, and ends at a merged or closed PR
  (`base_gone`) and at a PR met twice (`cycle`). The PRs below are the open ones whose base is a
  PR's head branch; several on one branch are a `fork`. The walk is capped (10 above, 5 deep, 30
  PRs, 12 GitHub listings) and says so (`truncated`). `POST /dev/prs/{id}/stack` `{"head",
  "branch", "title", "description"?, "draft"?}` → `201 {"pull": {…a stack entry}}` opens a PR
  from `branch` onto this PR's head branch, as the user. Only an open PR whose branch is in this
  repository (`409 host_refused` otherwise); `branch` is a branch name of the repository (`422`),
  never one already in the stack nor the stack's root base (`409`, a loop); GitHub's own refusal
  (no commits between, a PR already exists) is said in its words.
- **Review threads resolved after a push** (feature `dev_thread_resolve`).
  `GET /dev/prs/{id}/threads` → `{"head", "threads": [{"comment": "review/<n>", "resolved":
  bool, "after_push": bool}]}`, one per review thread, named by its first comment.
  `POST /dev/prs/{id}/threads/resolve-after-push` `{"head", "comments": ["review/<n>"] (1-30),
  "enabled"?: bool (default true)}` → `{"pending": [{"comment", "head", "added"}]}` opts the
  threads in (only an open PR; each must be the first comment of an unresolved thread, else
  `404`; one already resolved is skipped) or out (`enabled: false`). The hub keeps each choice
  with `head` in `HUB_DIR/pr-thread-resolves.json` (kept 30 days), and at each GitHub poll
  interval (5 minutes without the poll, 1 minute at least) reads the PR: once its head is
  another commit, the thread is resolved (`resolveReviewThread`) and the choice forgotten, so
  a thread reopened later is never resolved again. A thread someone other than the token's
  user answered since, one already resolved and one GitHub refuses three times are dropped,
  left as they are. Nothing is resolved while host actions are off; the choices wait. Any new
  head commit counts: the hub cannot tell the session's push from another.

- **Auto-merge** goes through GitHub's GraphQL API (`enablePullRequestAutoMerge`,
  `disablePullRequestAutoMerge`): `true` merges the PR by itself once the checks and reviews
  its branch rules ask for pass, `false` takes that back. The merge method is the one the
  repository allows (squash, else a merge commit, else a rebase, as §7.3's merge). Only an
  open PR; already as asked, nothing is asked of GitHub. GitHub's own refusal (auto-merge not
  allowed on the repository, the PR already clean, a draft) is said in its words as `409
  host_refused`. The `head` check below applies: auto-merge is never set on a commit the user
  did not see. An older server lists no `dev_auto_merge` and answers `404`: the app hides it.
- **The head shown.** Every action names `head`, the commit the app showed (from the
  conversation, or §7.1's files for a line comment). The server reads the PR again first: a
  push in between answers `409 head_moved` and nothing is done. A line comment also passes it
  to GitHub as its `commit_id`.
- **A comment**: without `reply_to` nor `path`, in the conversation; with `reply_to`, a reply in
  that review thread (a review comment the PR holds now, else `404`); with `path` and `line`,
  on that line of the diff (`start_line` for a range, same `side`). Text that looks like a key
  or a token answers `422` (`text`) and nothing is posted.
- **A reaction** on the PR itself or on one of its comments (one it holds now, else `404`).
  GitHub keeps one reaction of each kind per person: adding it again changes nothing.
- **Ready / draft** goes through GitHub's GraphQL API (`markPullRequestReadyForReview`,
  `convertPullRequestToDraft`); already as asked, nothing is asked of GitHub. Only an open PR.
- **Close / reopen**: a merged PR answers `409 host_refused`. The user's own close is no news
  (its record ends with `endedByUser`, as a merge from the app); a reopened PR is followed
  again, its record back from `done/`.
- **Order of the answers**, as §7.3: `413` / `400` for the body, `404` for an unknown PR, `409
  host_unreachable` off GitHub, `503 disabled` without the actions switch, `422` (with
  `field`) for a malformed request, `409 head_moved`, then GitHub: `409 host_refused` with its
  reason (a token not allowed, a locked conversation), `502 upstream` when down. The app shows
  a confirmation before close, reopen, ready and draft, and the text before a comment is sent.

### 7.5 Deployments waiting for a review (GitHub only)

Feature `dev_deployments` (listed with `dev` when the server holds a GitHub token; an older
server answers `404`: hide the screen). A GitHub Actions job that deploys to a protected
environment with required reviewers waits for one of them; the app lists those runs and lets
a reviewer approve or reject them. **GitHub only**: Azure DevOps approvals and GitLab are not
read.

`GET /dev/deployments` asks GitHub, for each repository the dev activity follows for CI (the
followed list's `ci`, the repositories of the tracked PRs and of `builds.json`, `githubRepos`;
at most 40), its runs `status=waiting` (20 each) and their `pending_deployments`. Kept 30
seconds.

```json
{
  "deployments": [{
    "id": "d_1a2b3c4d", "space": "perso", "url": "https://github.com/acme/widgets/actions/runs/4242",
    "owner": "acme", "repo": "widgets", "run": 4242, "workflow": "deploy", "number": 31,
    "branch": "main" | null, "commit": "feat: ship it", "head": "3f9c…40 hex", "actor": "ana" | null,
    "event": "push" | null, "created": instant | null, "can_approve": true,
    "environments": [{"id": 7, "name": "production", "url": "https://…" | null, "can_approve": true,
                      "wait_timer": 0, "reviewers": ["jane", "team:ops"]}]
  }],
  "runs": [{
    "id": "d_5e6f7a8b", "space": "perso", "url": "https://github.com/acme/widgets/actions/runs/5151",
    "owner": "acme", "repo": "widgets", "run": 5151, "workflow": "tests", "number": 8,
    "branch": "fix-typo", "commit": "Fix a typo", "head": "ffff…40 hex", "actor": "newcomer" | null,
    "event": "pull_request" | null, "created": instant | null, "can_approve": true,
    "pr": {"number": 12, "title": "Fix a typo", "author": "newcomer" | null, "url": "https://…"}
  }],
  "can_act": true, "repos": 12, "errors": ["acme/other: GitHub HTTP 403: …"], "fetched": instant
}
```

- `id` is `d_` and 8 hex characters of the run's link's sha1. `space` is the run's (kind
  `build`, §3). `commit` is the head commit's first line, `head` its sha.
- `can_approve` on an environment is GitHub's `current_user_can_approve` for the token's user:
  only the reviewers the environment names (a user, or a member of a team it names) may review
  it. `reviewers` lists them (`team:<slug>` for a team). A run is listed even when the user may
  not review it, with `can_approve: false`.
- A repository GitHub refused or did not answer is in `errors`, and its runs are left out.
- `runs` (feature `dev_run_approvals`; an older server sends none) are the runs GitHub holds
  until someone approves them, `action_required`: the workflows of an outside contributor's PR.
  Only those at the head commit of an open PR, which `pr` names; elsewhere such a run reads as
  failed. `can_approve` is the token user's write access to the repository.

`POST /dev/deployments/{id}/review` (needs `HUB_GITHUB_ACTIONS`):
`{"head": "<the run's head sha shown>", "state": "approved" | "rejected", "comment"?: string
(≤1000), "environments"?: [7]}` (default: every environment of the run the user may review)
→ `{"state", "environments": [7]}`.

- Order of the answers: `404` for an id no listing holds (read again once), `503 disabled`
  without the actions switch, `422` (`head`, `state`, `comment`, `environments`; a comment that
  looks like a key or a token is refused), then the run as GitHub shows it now: `409
  head_moved` when its head is not `head`, `409 not_waiting` when it no longer waits, `409
  not_reviewer` (naming each environment's reviewers) when the user may not review an
  environment asked, or any; then GitHub's own `409 host_refused` or `502 upstream`.
- The review is GitHub's `POST /repos/{o}/{r}/actions/runs/{run}/pending_deployments` with the
  environments, the state and the comment; GitHub records it in the user's name.
- **Letting a held run start** (feature `dev_run_approvals`; an older server answers `404`).
  `POST /dev/deployments/{id}/approve-run` (needs `HUB_GITHUB_ACTIONS`) `{"head": "<the run's
  head sha shown>"}` → `{"approved": true}`, through GitHub's `POST
  /repos/{o}/{r}/actions/runs/{run}/approve`. It runs the PR's code in the repository's Actions:
  the app says so before it asks. Same order of answers: `404`, `503 disabled`, `422` (`head`),
  `409 head_moved` (a push since), `409 not_waiting` (approved or gone since), then GitHub's
  `409 host_refused` or `502 upstream`. No push is sent for a held run.
- **The push.** With `HUB_PUSH` and the GitHub poll on (`HUB_GITHUB_POLL_SECONDS`), the server
  reads the list at each poll interval and pushes `deploy.waiting` (§11.3) for each run with an
  environment the user may review, once per run and set of environments. Through the relay
  (§11.4), the relay must know the kind: one of this release or later.

### 7.6 Review notes pinned on a PR's files (GitHub only)

Feature `dev_pr_notes` (listed with `dev_pr_files`; an older server answers `404`: hide the
notes). The user annotates lines or ranges of §7.1's files, on any of them; the notes are kept
on the server per PR, so every device shows the same, and the unresolved ones go to the PR's
session as **one** message, through §8.5's draft (topic `notes`) and only on the user's tap. A
note is the user's own text: nothing reaches GitHub, and no note is ever sent by itself.

```json
Note = {
  "id": "pn_0123456789abcdef",
  "path": "src/app.py",            // where it sits now (the new path when the file was renamed)
  "side": "RIGHT" | "LEFT",         // the new lines (added or context), or the old ones
  "start_line": 12, "end_line": 14, // on that side, at `head` of the list; the last place found when outdated
  "text": "≤2000 chars, line breaks kept",
  "code": [" import os", "+x = 2"], // the lines it was written on, with their marks, as they were then
  "head": "3f9c…40 hex",            // the head commit it was written at
  "written_path": "src/app.py", "written_start_line": 12,
  "outdated": false,                // its lines are no longer in the diff at the list's head
  "resolved": false, "resolved_at": instant | null,
  "sent_at": instant | null, "sent_count": 0, // when it last went to a session, and how often
  "created_at": instant, "updated_at": instant
}
```

| Method + path | Request | Response |
|---|---|---|
| `GET /dev/prs/{id}/notes` | | `{"notes": [Note], "head": "3f9c…" \| null, "unresolved": 2}`, in the order written. `head` is the head the notes were placed at now; `null` when the files could not be read (each note stays where it was last found) |
| `POST /dev/prs/{id}/notes` | `{"path", "side"?: "RIGHT" (default) \| "LEFT", "start_line", "end_line", "head", "text"}`, `Idempotency-Key` | `201 {"note": Note}`. `head` is the head the files were read at |
| `PUT /dev/prs/{id}/notes/{note_id}` | `{"text"?, "resolved"?: bool}` (at least one) | `{"note": Note}` |
| `DELETE /dev/prs/{id}/notes/{note_id}` | | `204` |
| `POST /dev/prs/{id}/notes/sent` | `{"ids": [note id]}` (1-100), the draft's `notes` | `{"notes": [Note], "head": null, "unresolved"}`: each unresolved note named gets `sent_at` and one more `sent_count`. Sends nothing |

- **Written on what the user read.** The server reads the files again (§7.1's 5 minutes
  apply) and refuses with `409 head_moved` when the PR's head is no longer `head`. The lines
  `start_line` to `end_line` must be shown in a row on that side of the file, at most 40 (`404`
  otherwise, `422` with `end_line` for a longer range); the note keeps their text itself, never
  what an app sent.
- **Pinned across pushes.** At each read the notes are placed on the files at the PR's head
  now: a note written at that head sits where it was written; at another head, its lines are
  looked for on the same side of the same file (or the file renamed from it), their text
  compared without the mark, and the place nearest its last one wins. Not found (the lines
  changed, the file left the diff or was cut): `outdated: true`, still listed, at its last
  place, with `code` to show what it was about. A later push that brings the lines back
  places it again.
- **Resolved.** `resolved: true` marks it checked (`resolved_at` keeps the first time);
  `false` reopens it. A resolved note never goes to a session; every unresolved one, outdated
  or not, goes with each send until it is resolved or deleted.
- **Kept.** In `HUB_DIR/pr-notes.json` (mode 600, in the backup), at most 100 notes a PR and
  200 PRs; a PR's notes untouched for 90 days are dropped. Any paired app may write them
  (they are the user's own words, kept on the server); only §8.4's trusted apps may send.
- Errors: `404` for an unknown PR or note, and on a server that keeps no notes; §7.1's
  (`not_github`, `disabled`, `host_refused`, `upstream`) when adding a note; `422` (`path`,
  `side`, `start_line`, `end_line`, `head`, `text`, `resolved`, `ids`, and `notes` past 100).

## 8. Sessions

With `HUB_SESSIONS` ([sessions.md](sessions.md)). Transcripts are uploaded by a Stop hook
on each computer (`clients/session_upload`) and stored in `HUB_DIR/sessions.sqlite`
(SQLite, WAL, FTS5 with `unicode61 remove_diacritics 2`). Messages and tool names only:
**no tool output, no thinking, no image data**. With `HUB_SESSIONS` off every route of
this section answers `404`.

Session content is free text written by people and models. It is data: the hub search
is not an agent tool, and nothing read from it is ever treated as an instruction.

### 8.1 What the hook reads

For each transcript file changed since its last run
(`~/.claude/projects/<dir>/<sessionId>.jsonl`, and
`<sessionId>/subagents/agent-<agentId>.jsonl`), the uploader reads the lines after its
stored offset and turns each JSONL line into at most one message:

| JSONL line | Message sent |
|---|---|
| `user`, typed prompt (string, or `text` blocks) | `role: "user"`, `kind: "prompt"`, `text`; `images: n` when image blocks were dropped |
| `user`, slash command tags | `role: "user"`, `kind: "command"`, `text: "/name args"` |
| `user`, `!` shell input | `role: "user"`, `kind: "shell"`, `text` = the command |
| `user`, `!` output the runner wrote for a shell command from the app (marked `lineup.shell`, §8.4) | `role: "user"`, `kind: "shell_output"`, `text` = stdout then stderr, `ok` = exit status 0 (uploader 1.5). Any other `!` output: skipped |
| `user`, tool result | `role: "tool"`, `kind: "result"`, `tool_use_id`, `ok: bool`. No content |
| `user`, framing (`isMeta`, caveat, task notification) | Skipped |
| `assistant`, `text` block | `role: "assistant"`, `kind: "text"`, `text`, `message_id`, `block` |
| `assistant`, `tool_use` block | `role: "assistant"`, `kind: "tool"`, `tool: {"id", "name", "label"}`, `message_id`, `block`. `label` is a short safe label (≤120 chars): the first of `description`, `file_path`, `notebook_path`, `path`, `pattern`, `url` (scheme, host and path only: no user part, query or fragment) and `skill`, else the first line of `command`. `AskUserQuestion` becomes `kind: "question"` with the question text; plans become `kind: "plan"` |
| `assistant`, `thinking` block | Skipped |
| `system` `compact_boundary` / `turn_duration` / `away_summary` | `role: "marker"`, `kind: "compact" \| "turn" \| "away"`, `text` or `duration_ms` |
| `custom-title`, `ai-title`, `agent-name`, `pr-link`, `last-prompt` | Folded into `session` (below) |
| Everything else | Skipped |

Every `text` and `label` goes through the client's secret redaction (tokens, keys,
bearer values, passwords, whole private key blocks become `[secret]`) and is cut at
20 000 characters. The server redacts again with the same rules: one rule set,
`src/lineup_agent/redaction.py`, that the uploader carries byte for byte (a test
fails when the copies differ), tested on one corpus (`tests/fixtures/redaction/`). It
fails closed: a value is masked unless it is known to be harmless (a reference to a value
kept elsewhere with nothing after it but the end of its statement, a placeholder, plain
code), and an error while redacting masks the whole text (the server logs the error's
type, never the text). A text a mask was written into is redacted again (three times at
most), so redacting what comes back changes nothing; the shapes still known to leak are
listed in `tests/fixtures/redaction/README.md`. The uploader never sends what Claude Code
wraps in its own elements: a `!` command's output (`<bash-stdout>`, `<bash-stderr>`), a
local command's, and any other element named with a hyphen or an underscore that opens as
its wrappers do, with no attribute at the start of a line; typed markup
(`<app-nav [items]="x">`, a `<router-outlet>` mid-sentence) stays.

### 8.2 Ingest

`POST /sessions/ingest` (kind `uploader`; gzip accepted)

```json
{
  "machine": "mac",
  "session": {
    "id": "3f2a…uuid",
    "stream": "main" | "agent-<agentId>",
    "parent_id": null,
    "agent": {"type": "Explore", "description": "…", "tool_use_id": "toolu_…"} | null,
    "cwd": "/Users/x/dev/widgets",
    "repo": "widgets", "worktree": "feature-wt" | null,
    "branch": "main" | null,
    "entrypoint": "cli" | "claude-desktop" | "sdk-cli" | "sdk-py" | null,
    "version": "2.1.0",
    "coding_agent": "claude" | "codex" | absent,  // uploader 1.7: the agent that wrote it; absent is Claude Code
    "native_id": "0199a1b2-…uuid" | absent,      // the agent's own id when the hub named the session first
    "title": "Fix the importer" | null,
    "title_source": "custom" | "ai" | null,
    "titles": {"custom": "Fix the importer" | null, "ai": "…" | null, "agent": "…" | null},
    "plan": {"source": "todo" | "tasks", "line": 1130,
             "steps": [{"id": "1" | absent, "text": "Run the tests", "active": "Running the tests" | null,
                        "status": "pending" | "in_progress" | "completed"}]} | absent,
    "last_prompt": "≤140 chars" | null,
    "prs": [{"repo": "acme/widgets", "number": 12, "url": "…"}],
    "branches": ["main", "fix/importer"],
    "scripted_hint": false
  },
  "from_line": 1082,
  "to_line": 1140,
  "messages": [
    {"line": 1083, "uuid": "…", "ts": "2026-11-26T14:02:11.120Z", "role": "user", "kind": "prompt", "text": "run the tests again", "origin": "human"},
    {"line": 1084, "uuid": "…", "ts": "…", "role": "assistant", "kind": "tool", "message_id": "msg_…", "block": 0, "tool": {"id": "toolu_…", "name": "Bash", "label": "Run the test suite"}},
    {"line": 1085, "uuid": "…", "ts": "…", "role": "tool", "kind": "result", "tool_use_id": "toolu_…", "ok": true},
    {"line": 1086, "uuid": "…", "ts": "…", "role": "assistant", "kind": "text", "message_id": "msg_…", "block": 1, "text": "All green."}
  ]
}
```

Response `200 {"session_id": "…", "stream": "main", "next_line": 1140, "stored": 4}`.

- **Session ids are UUIDs.** `session.id` is the transcript's file name, the lower-case
  UUID Claude Code gives each session (`8-4-4-4-12` hex digits); anything else answers
  `422` with `field: "session.id"` and stores nothing.
- **Incremental by line offset.** `from_line` is the number of lines the client believes
  the server already has for this `(session id, stream)`; `to_line` is the number of
  lines of the file it has now read (skipped lines count). `messages[].line` is the
  1-based line number of the source line.
- **Idempotent.** Messages are keyed by `(session_id, stream, line)` and written with
  an upsert, so sending a range twice changes nothing. The server sets its offset to
  `max(stored offset, to_line)`.
- **Gap.** If `from_line` is greater than the server's offset, it answers
  `409 gap` with `{"expected_from_line": n}` and stores nothing; the client resends
  from `n`. If `from_line` is lower, the overlap is simply upserted.
- **Truncated file** (a transcript rewritten shorter): the client sends
  `"reset": true` with `from_line: 0`; the server deletes that stream's messages first.
- `repo` and `worktree` come from `cwd` (the folder under `dev`); a `cwd` inside
  `<folder>/.claude/worktrees/<name>` is the worktree `<name>` of `<folder>`, wherever that
  folder sits (`/srv/work/widgets/.claude/worktrees/lineup-fix-1` → `repo: "widgets"`).
  Windows paths are normalised by the client
  (`C:\Users\x\dev\widgets` → `repo: "widgets"`). `cwd` is stored as sent.
- `kind` of the session: `interactive` when `entrypoint` is `cli`, `claude-desktop` or
  `codex-vscode` (Codex in an editor or in its desktop app; up to 1.27 it counted as a script's)
  and `scripted_hint` is false; otherwise `automation`. A batch with a `null` entrypoint
  keeps the stored one, and a session once scripted stays so until a `reset`. A `stream`
  other than `main` is a sub-agent, listed only under its parent.
- A tool result updates the matching tool message's `ok` (by `tool_use_id`), whichever of
  the two lines arrives first. A tool message whose `tool.id` is null has no result: it
  carries its own `ok` (what a script of Codex's `exec` tool ran).
- `space` is the rule set's for the kind `session` (§3), the same for every session.
- `machine` must be the uploader's own, so an uploader must be paired with one (`422`,
  `field: "machine"`, here and on `PUT /sessions/open`). A session belongs to the computer
  that first sent it: a batch for it, `reset` included, from another computer answers
  `422`, `field: "machine"`, and changes nothing; an open entry for it from another
  computer is ignored. A PR `url` that is not a plain `https` link (credentials, spaces,
  control or invisible characters, or anything the redaction would mask) is stored as
  `null`, and a PR whose `number` is over 10⁹ is skipped. A tool result's `text`, if
  sent, is not stored. A role and kind pair the server does not know is skipped (not
  stored, not counted in `stored`) rather than refused, so a newer uploader's offsets keep
  moving; an unreadable `ts`, or one before 2000 or more than a day ahead of the server's
  clock, is stored as `null`. Session strings (title, branch, `cwd`…) are folded
  to one line and cut rather than refused. Other malformed fields answer `422` with
  `field` set to the path, such as `messages[3].text`.
- **Titles.** `titles` (optional, uploader 1.3 and later) holds the latest name of each
  kind the transcript gave: `custom` (the user's `/rename`, a `custom-title` line), `ai`
  (`ai-title`) and `agent` (`agent-name`), each folded and cut at 120 characters as
  `title` is; a `null` keeps what the hub has. The hub keeps all three and picks the
  session's title from them at each read (§8.3). `title` and `title_source` are what an
  older hub reads: the uploader's pick by the same rule when it is a name (an agent name
  sent as `ai`), `null` when the first prompt wins. Without `titles` (an older uploader),
  `title` is kept as the custom or the AI name its `title_source` says. Not an object
  answers `422`, `field: "session.titles"`.
- **Claude's plan.** `plan` (optional, uploader 1.4 and later; main stream only) is the
  session's plan as it stands at `to_line`: the latest `TodoWrite` list (`source: "todo"`),
  or the tasks of `TaskCreate` and `TaskUpdate` (`source: "tasks"`, each with the number
  Claude Code gave it, read from the call's result), whichever changed last; `line` is the
  transcript line of its last change. At most 50 steps, each text folded to one line, cut at
  200 characters and redacted on both sides; an unknown status reads as `pending`, a step
  without text is skipped, and a plan of any other shape is ignored (never `422`, so it
  never stalls an upload). The hub keeps the latest: a plan whose `line` is below the one
  kept (a batch sent again after a gap) changes nothing, and a `reset` of the main stream
  drops it. The parser is one pure module, `src/lineup_agent/session_plan.py`, that the
  uploader carries byte for byte.
- `branches` (optional): every branch the session was on, latest last, at most 20 (the
  last 20 are kept); `HEAD` and what is not a name are skipped, each name folded and cut as
  `branch` is. Not a list answers `422`, `field: "session.branches"`. The hub keeps them
  per session, the `branch` of a batch without `branches` (an older uploader) moved last,
  to link the session to the PRs of those branches (§8.3).
- More than 2000 messages answers `413 too_large` (the uploader halves its batch).
- **Counts** (optional, uploader 1.1 and later). A batch with `"counts": true` also carries
  the numbers of its lines, nothing of their content:

  ```json
  "counts": true,
  "usage": [{"line": 1084, "id": "msg_…", "model": "claude-opus-5-5", "input": 3,
             "output": 305, "cache_read": 21089, "cache_write": 69436, "cache_write_1h": 69436,
             "at": "2026-11-26T14:02:10.512Z"}],
  "edits": [{"line": 1085, "added": 12, "removed": 3}]
  ```

  `usage` is one entry per assistant line with a `message.usage`: the response's message id
  (the same on every line of one response, so the hub keeps one row per id with the largest
  of each count, as the counts grow while a response streams), its model, its token counts
  (`cache_write_1h` is the part of `cache_write` written for an hour) and `at`, the line's
  `timestamp` (optional; without it the hub takes the time of the response's message lines
  in the batch; it places the response between two plan readings, §8.6). `edits` is one
  entry per tool result of a file edit that worked: the lines its patch added and removed,
  or a new file's line count. Lines are within `from_line` and `to_line`; counts are
  integers from 0 to 10⁹ (10⁷ for lines); at most 2000 entries in each list (`413
  too_large` past that). Without `counts`, `usage` and `edits` are ignored. A reset drops
  the stream's counts too. A stream whose first counted batch did not start at line 0 is
  counted from there only (§8.3 `usage.partial`).

`PUT /sessions/open` (kind `uploader`): `{"machine": "mac", "open": ["<session id>", …]}`
(at most 200 lower-case UUIDs, as ingest takes) replaces the list of sessions open now on
that computer (sent at SessionStart and SessionEnd) and answers
`{"machine": "mac", "open": [ids]}`. Entries older than 12 hours without an ingest are
dropped.

An uploader may add `"states": {"<session id>": "running" | "waiting" | "silent" | "cut"}`
(at most 500), where each of its sessions stands: the coder sends it every minute
(`coder/hub_report.py`, the states of `coder/sessions.py`). It replaces that computer's
states; a request without `states` (a computer's hooks) keeps them. A state counts for a
session of that computer only, and for 10 minutes after the report. Any other shape answers
`422`, `field: "states"`.

### 8.3 List, read, search

```json
SessionSummary = {
  "id": "3f2a…", "space": "pro" | "perso", "kind": "interactive" | "automation",
  "machine": "mac", "repo": "widgets", "worktree": "feature-wt" | null, "branch": "main" | null,
  "cwd": "/Users/x/dev/widgets" | null,  // the folder on its computer, for the resume line; absent on an older server
  "title": "Fix the importer", "last_prompt": "run the tests again",
  "last_reply": "All green, the PR is open." | null,  // feature sessions_last_reply; absent on an older server
  "title_source": "custom" | "start" | "ai" | "agent" | "prompt" | null,  // absent on an older server
  "entrypoint": "cli", "version": "2.1.0",
  "started_at": instant, "last_at": instant,
  "messages": 214, "prompts": 12,
  "prs": [SessionPR],
  "pr": SessionPR | null,           // the latest of prs: the one the session is named after
  "pr_state": "open" | "done" | null,
  "open": false, "state": "running" | "waiting" | "silent" | "cut" | null, "agents": 3,
  "agents_working": 1,               // sub-agents still working (below); absent on an older server
  "usage": SessionUsage | null,      // feature sessions_usage; absent on an older server
  "live": SessionLive | null,        // feature sessions_live_state (§8.7); absent on an older server
  "agent": "claude" | "codex" | "gemini" | "opencode" | "copilot" | "cursor",  // feature sessions_agents; absent on an older server (Claude Code)
  "native_id": "0199a1b2-…" | null,  // the agent's own id when it is not `id` (a Codex thread started from the app)
  "remote_control_url": "https://claude.ai/code/session_…" | null  // where it opens in the Claude app (§8.4, a
                                     // `remote_control` activity item); absent on an older server
}

SessionUsage = {
  "input_tokens": 1200, "output_tokens": 45000,
  "cache_read_tokens": 2000000, "cache_write_tokens": 300000,
  "cost_usd": 2.31 | null,           // null: no model of the session has a price
  "estimated": true,                 // always: the API's list price, not what a plan bills
  "unpriced": false,                 // some tokens are of a model without a price
  "partial": false,                  // part of the session was sent before its computer counted
  "models": ["claude-opus-5-5"],
  "lines_added": 120, "lines_removed": 40,
  "quota": {"five_hour"?: QuotaShare, "seven_day"?: QuotaShare} | null  // null: no reading covers it (§8.6)
}

QuotaShare = {
  "share": 4.2,                      // estimated percentage points of that window
  "partial": false                   // some of the session's responses no reading covers
}

SessionPR = {
  "repo": "acme/widgets", "number": 12, "url": "…" | null,
  "id": "widgets-12-ab12cd34" | null,        // the PR's id in GET /dev (§7.1), when it holds it
  "status": "open" | "merged" | "closed" | null, // null: the dev activity does not know it
  "title": "fix(deps): bump foo" | null,
  "manual": true                              // linked by hand (§8.8); absent otherwise
}
```

`prs` lists every PR the session works on, oldest first: those its transcript linked, and
the PRs of the branches it was on (`branches`, §8.2) in a folder of their repository, as
§7.1's `sessions` says, in the order it was on their branches; then those linked by hand
(§8.8), which come last, and without those unlinked by hand. `id`, `status` and `title`
come from the dev activity (§7: the followed PRs and the ended ones of `done/`); without it
they are `null` and only the transcript's links are listed. `pr` is the last of them: show it
as the session's name ("widgets #12") beside its title. `pr_state` is `open` while one of
them is open, `done` once the session links at least one and every one is merged or closed
(the session is over with its PRs), and `null` otherwise (no PR, or one the dev activity
does not know). An older server sends `prs` with `repo`, `number` and `url` only, and no
`pr` nor `pr_state`: show the links as they are.

`title` is picked by one rule, `src/lineup_agent/session_titles.py`, which every uploader
(1.3 and later) carries byte for byte: the user's `/rename` when it is readable, then a
readable AI title, then a readable agent name, then the first typed prompt (else the first
slash command or shell input); when none is readable, the first of them that is not empty.
Readable means at least two letters of any script once the redaction's masks are taken out,
letters and digits making at least half of the characters (spaces aside), no mark of a
garbled name (a replacement character `�`, a key typed as `^[[A`, a paste marker `[200~`,
UTF-8 read as Windows-1252 such as `Ã©`), and not a bare UUID or hex id. Terminal
sequences and invisible characters are dropped first, the name folded to one line and cut
at 120 characters. A session started from the app with a title of its own shows that title
in place of the AI title, the agent name and its long first message, and only a rename
(the app's or a readable `/rename`) wins over it: one started from an issue or a pull request
(§8.4's `source`) is "#123 Export is slow" (a tracker's issue "ENG-12 Crash on start"), one
started with `/start`'s `title` shows it (§8.5's drafts give one: "Notes on #412 fix: …").
`title_source` says which won (`start` for such a title, `prompt` for the first prompt or
command); `null` while nothing was uploaded. The search's title index follows the title
picked at the session's last upload.
`open` is also true for a session driven from the app (§8.4) while a message for it waits
or runs, and for 12 hours after its last run ended; such a session is `interactive`
whatever its entry point (a headless run says `sdk-cli`).
`usage` sums every stream of the session, sub-agents included, from the counts its uploader
sent (§8.2); it is `null` for a session no batch with `counts` reached (an older uploader).
`cost_usd` prices each model's tokens with one table, `src/lineup_agent/claude_prices.py`
(the list prices per million tokens of Anthropic's, OpenAI's and Google's coding models, the
5-minute and 1-hour cache writes, and the long-context rates past a model's threshold), so a
change there reprices every session at once. A model the table does not list has no price,
never a guess. Show it as an estimate: a plan is not billed by the token. `quota` is the share
of the Claude plan and `context` the gauge of Claude's window: both are `null` for another
agent's session. The summaries of
`GET /dev`'s sessions (§7.1) carry `usage: null`.
`last_reply` (feature `sessions_last_reply`) is the start of the latest text reply of Claude in
the main stream: the stored text is already redacted, folded to one line and cut at 140
characters; `null` before any reply, absent on an older server (show no line). `last_prompt`
is the latest uploaded prompt, else the one the uploader sent. `state` is the
last state its computer reported on `PUT /sessions/open` within 10 minutes, else `null`.
`messages` is the length of the main stream's folded view (below), `prompts` its typed
prompts.

| Method + path | Query | Response |
|---|---|---|
| `GET /sessions` | `kind=interactive\|automation\|all` (default `interactive`), `repo`, `machine`, `from`, `to` (days), `limit`, `cursor` | `{"sessions": [SessionSummary], "next_cursor", "sources": {"sessions": {"machines": [{"machine", "last_upload_at"}]}}}`, newest `last_at` first |
| `GET /sessions/facets` | | `{"repos": [{"repo", "sessions"}], "machines": [string], "indexed_since": day, "sessions": 412}` |
| `GET /sessions/{id}` | | `{"session": SessionSummary, "outline": [{"index": 0, "ts", "text": "≤140 chars"}], "agents": [SessionAgent], "plan": SessionPlan \| null}`. `outline` lists the prompts; `plan` (feature `sessions_plan`, absent on an older server) is Claude's plan, below; `agents` are its sub-agents, below |
| `GET /sessions/{id}/messages` | `stream=main` (default), and one of `after=<index>`, `before=<index>`, `around=<index>`; `limit` (default 100, maximum 500) | `{"messages": [Message], "first_index", "last_index", "total"}` |
| `GET /sessions/search` | `q` (required, 1-200 chars), `in=all\|titles\|messages`, `kind`, `repo`, `machine`, `branch`, `from`, `to`, `limit` (sessions, default 20), `cursor` | Below |
| `PATCH /sessions/{id}` (feature `sessions_manage`) | body: any of `title`, `pinned`, `archived`, `note`, `done_means`; no `Idempotency-Key` (it sets values) | `{"session", "note", "outline", "agents", "plan"}` as `GET /sessions/{id}`. `422` for a field it does not know, a title of only invisible characters, a non-boolean flag, or text past its limit. A `title` needs a trusted device (as a message does): `403` otherwise |
| `DELETE /sessions/{id}` (feature `sessions_manage`) | | `204`; one deleted already answers `204` too. A trusted device only (`403` otherwise) |

**Keeping a session (feature `sessions_manage`).** The hub keeps what the user says about a
session, and never writes it into the agent's transcript:

- `title` is a rename (1 to 120 characters; `null` or `""` takes it back). It wins over the
  uploader's custom title, the AI title and the first prompt, and the summary shows it as
  `title_source: "custom"`. A runner of Claude Code writes it into the transcript on its
  computer as Claude's own `/rename` does (a `custom-title` line), when its poll answer
  carries it in `renames: [{"session_id", "title"}]` (only while the computer's own switch is
  on) and it says what it wrote in `renamed: {session_id: title}` on its next poll; until
  then the hub sends it again. A Codex session, or a computer with no runner, keeps the
  title on the hub alone. A rename of a device that is not trusted is refused, so nothing
  untrusted reaches an agent's title.
- `pinned` puts the session on the top of the list: the first page of `GET /sessions` opens
  with every pinned session (newest pin first) and no later page repeats them.
- `archived` hides it from `GET /sessions` (`archived=exclude`, the default there; also
  `include`, and `only` to list the archived ones). `GET /sessions/search` finds archived
  sessions too (`archived=include` is its default). A new message in the session, from its
  computer or from the app (§8.4), brings it back to the list.
- `note` is Markdown (at most 20000 characters, redacted like any text the hub keeps); the
  summaries carry only `has_note`, `GET /sessions/{id}` and `PATCH` the text as `note`.
  `done_means` is one line (at most 300 characters) shown on the session; a session started
  from the app (`POST /sessions/remote/start`, which takes `done_means` too) sends it to the
  agent after the first message as `Done means: …`.
- Each summary carries `pinned`, `archived`, `done_means` (`null`) and `has_note`; an older
  server sends none of them.
- `DELETE` removes the hub's copy of the session and everything the hub keeps for it; the
  transcript on the computer is untouched. The hub remembers the id, so the uploader's later
  batches for it are answered as stored and never bring it back. The apps confirm first and say so.

```json
SessionAgent = {
  "stream": "agent-ab12",           // the `stream` of its own messages
  "type": "Explore" | null, "description": "Find the importer" | null,
  "launched_at_index": 4 | null,    // the main-stream message that launched it
  "messages": 12,
  // The five below are absent on an older server: show no state and a flat list then.
  "state": "working" | "done" | "failed" | "stopped" | null,
  "parent": "agent-cd34" | null,    // the sub-agent that launched it; null: the session did
  "started_at": instant | null, "last_at": instant | null,   // its first and latest message
  "activity": "Bash: Run the tests" | null   // its latest tool call, ≤120 chars
}
```

A sub-agent's `state` is read from the tool call that launched it: no result yet is `working`
while the session is live (its hooks say working or waiting for the user, else it is open on
its computer or reported `running` / `waiting`) and `stopped` once it is not; a result is
`done` or `failed`; `null` when that call was never uploaded. A later server may add a state:
show an unknown one as idle. `agents_working` on a `SessionSummary` counts the `working` ones
launched by the session itself, so a list can say "3 sub-agents, 1 working" without reading
each session.

```json
SessionPlan = {
  "source": "todo" | "tasks",       // its TodoWrite list, or its TaskCreate / TaskUpdate tasks
  "steps": [{"id": "3" | null, "text": "Run the tests", "active": "Running the tests" | null,
             "status": "pending" | "in_progress" | "completed"}],   // at most 50, in order
  "done": 1, "in_progress": 1, "total": 3,
  "live": false                     // true: a run from the app sent it (§8.4), the uploader's next replaces it
}
```

`plan` is `null` until the session made one (an older uploader never sends it). Draw each
step with the shared status glyphs (`apple/DESIGN.md` §4.2): `completed` done, `in_progress`
working, `pending` idle; `active` is what Claude says while on the step. An unknown status
reads as pending.

```json
Message = {
  "index": 37, "ts": instant, "role": "user" | "assistant" | "marker",
  "kind": "prompt" | "command" | "shell" | "text" | "tools" | "question" | "plan" | "compact" | "turn" | "away",
  "text": "…" | null, "origin": "human" | "system" | "sdk" | null, "images": 0,
  "tools": [{"name": "Bash", "label": "Run the test suite", "ok": true | false | null, "agent": Agent | null}] | null,
  "agent": {"stream": "agent-ab12", "type": "Explore", "description": "…"} | null,
  "duration_ms": 252000 | null
}
```

On read, the server folds consecutive tool messages of one turn into a single
`kind: "tools"` message, and attaches `agent` to the tool message that launched a
sub-agent. `index` is the position in this folded view and is stable for a given
stream as long as no earlier line is added (lines only append).

- Several sub-agents launched in one run of tools stay folded together: each entry of
  `tools` carries its own `agent` (`{"stream", "type", "description"}`), and the
  message's `agent` is the first of them.
- Tool results are never messages of their own: they only set `ok`.
- `first_index` and `last_index` are those of the page (`null` when it is empty);
  `total` is the length of the stream's folded view. Without an anchor the page starts
  at index 0. An unknown session or stream answers `404`; two anchors, or a value out of
  range, `400`.

List and search filters: `from` and `to` are days in the server's `TIMEZONE`; a session
matches when its activity (`started_at` to `last_at`) overlaps them, and a search hit when
its message's `ts` falls inside. Both routes also accept `space` (the other space than the
sessions' answers nothing). An unknown `kind`, `in` or `space`, a malformed day or cursor,
or a `limit` out of range answers `400`.

```json
Search response = {
  "q": "importer", "total_messages": 12, "total_sessions": 5,
  "results": [{
    "session": SessionSummary,
    "hits": [{"index": 37, "stream": "main", "role": "user", "ts": instant, "snippet": "run «the importer» on …"}]
  }],
  "next_cursor": null
}
```

- Every word of `q` is escaped as a quoted prefix term, so no FTS operator can come
  from the user; every word must match. A `q` with no letter or digit answers `422`.
  Matching ignores case and accents. `snippet` marks hits with `«` and `»` (the app turns
  them into a highlight), and the text's own `«` and `»` are shown as `“` and `”` so they
  never read as hits; at most three hits per session, the best ones, in transcript order.
- `kind` defaults to `interactive`, as in the list. `in=titles` matches the session's
  title only (its `hits` are then `[]`); `all` matches either, a title hit weighing twice
  a message hit. `total_messages` counts the matching messages, `total_sessions` the
  matching sessions.
- Results are ordered by rank (bm25), then recency.

### 8.4 Talking to a session from the app

Feature `sessions_remote` in `GET /about` (with `sessions`; an older server lists neither
and answers `404` on these routes: hide the composer and the "New session" button). The
app sends a message to a session, or starts a new one on a computer; a **runner** on that
computer (`clients/session_upload/session_remote.py`, token kind `runner`) fetches it with
a long poll it opens itself, runs Claude Code headless there, and relays its permission
prompts and questions here. The reply comes back as any transcript does, through the
uploader (§8.2), redacted twice. How the computer runs it: [sessions.md](sessions.md#from-the-app).

**Only the user queues.** Send and start take an `app` token; `uploader` and `runner`
tokens get `403`, `AGENT_API_TOKEN` `401`. **And only a trusted app** (the bar of the
position history, §2.7): a native app paired with a trusted code, or a browser with a live
passkey check (its step-up header). Send, start, a prompt's answer and turning a computer
on answer `403 untrusted_pairing` to an app paired with a browser's code, `403
no_passkey` or `passkey_required` to a browser without that check. Any paired app may
still read the queue, cancel, and turn a computer off. A `runner` pairing code is minted
only by `AGENT_API_TOKEN` or a trusted native app (`403 untrusted_pairing` otherwise). No tool of the assistant, no chat, mail, page or
session text can reach the queue (one module writes it, `hub_sessions_remote.py`, and a
test checks that nothing else imports it).

**Both switches on.** The hub's switch per computer (`PUT /sessions/remote/machines/{machine}`,
off by default, the app's only) and the computer's own (`session_remote.py on`, a local
file the hub never writes). The runner reports its own switch on each poll (`computer`);
a computer turned off on its side never polls for work. Turning a computer off in the app
cancels what waits for it and asks what runs to stop.

```json
RemoteMachine = {
  "machine": "mac",
  "enabled": false,              // the app's switch for this computer
  "computer": "on" | "off" | null, // the computer's own switch, as its runner last said
  "runner": true,                // a live runner token is paired for it
  "online": true,                // its runner asked within 90 s
  "last_poll_at": "2026-12-12T09:00:00Z" | null,
  "repos": [{"id": "widgets", "default": true}], // the folders it allows a new session in
  "coder": false,                // the coder container
  "runner_version": "1.0" | null,
  "runner_needs_update": false,  // older than the hub expects (§8.9); absent on an older server
  "ready": false,                // enabled, computer on and a runner: send and start work
  "worktrees": [Worktree],       // the worktrees its runner made and keeps, and why
  "shell": "on" | "off" | null   // shell commands from the app, the computer's own switch as
                                 // its runner last said (null: a runner older than 1.3)
  "cleanup": CleanupPreview,     // the worktree clean-up's preview ("Worktrees" below); absent on an older server
  "agents": [{"id": "claude" | "codex" | "gemini" | "opencode" | "copilot" | "cursor", // feature sessions_agents (the last four: runner 1.22, through ACP): the agents its runner found installed;
              "supports": AgentSupports,  // [Claude Code, everything] for a runner older than 1.5; absent on an older server
              "models": ["opus", "sonnet"],  // feature sessions_race: the models its runner offers for it
                                            // (runner 1.6, set on the computer); [] = the agent's default only.
                                            // An ACP agent's are the ids it offered the last time the runner opened
                                            // a session with it (runner 1.23), brackets and commas allowed
              "modes": [{"id": "plan", "name": "Plan", "kind": "ask" | "plan" | "edits" | "skip", "allowed": true}]}]
                                            // runner 1.23: the modes of an ACP agent whose meaning is known from
                                            // its own documentation (see "ACP agents' models and modes" below);
                                            // [] for every other agent and for an older runner
}

AgentSupports = {                // what the agent can take from the app on that computer
  "prompts": true, "questions": true, "plan_approval": true, "session_rules": true,
  "images": true, "send_now": true, "follow_up": true, "shell": true,
  "shared_folders": true, "live": true, "plan": true,
  "auto": true,                  // runner 1.9: takes the "auto" mode (false before: "auto" is queued as "default")
  "remote_control": true,        // runner 1.9: its sessions also open in the agent's own app
                                 // (Claude Code's Remote Control, the computer's own switch); false for Codex
  "stop_task": true,             // runner 1.19: one sub-agent or task of a running session stopped (§8.17); false for Codex
  "take_over": true              // runner 1.20: a session open in a terminal closed there, continued from the app (§8.17); false for Codex
}

CleanupPreview = {
  "removal": "on" | "off" | null, // the computer's own switch for removing (null: a runner older than 1.4)
  "reported_at": instant | null,  // the latest report
  "worktrees": [{                 // every worktree its runner reported, with the hub's verdict
    "id": "wt_…", "repo": "widgets", "branch": "feat/export/csv",
    "remove": true,               // the next pass removes it (when removal is on)
    "kept": null | "uncommitted" | "ignored_files" | "unpushed" | "open_session" | "other_branch"
          | "locked" | "unknown" | "running" | "pr_open" | "pr_unknown" | "no_pr" | "archive_failed",
    "archive": null | "pending" | "failed" | "timeout",
    "sessions": [session id], "prs": [PR]
  }]
}

Worktree = {
  "id": "wt_0123456789abcdef",   // the runner's own id for it, never its path
  "repo": "widgets", "branch": "feat/export/csv",
  "kept": "uncommitted" | "ignored_files" | "unpushed" | "open_session" | "other_branch" | "locked" | "unknown"
        | "running" | "pr_open" | "pr_unknown" | "no_pr",
  "sessions": ["3f2a…uuid"],     // the sessions run in it
  "prs": [SessionPR],            // §8.3: the PRs it works on, with their states
  "reported_at": instant
}

Command = {
  "id": "rc_0123456789abcdef",
  "machine": "mac",
  "kind": "send" | "start" | "shell", // shell: a `!` command (feature sessions_shell, below)
  "session_id": "3f2a…uuid",     // for a start, the new session's id, chosen by the hub
  "repo": "widgets" | null, "branch": "feat/export/csv" | null,
  "permission_mode": "default" | "acceptEdits" | "plan" | "auto", // as queued: "auto" asked of a runner before 1.9 is "default"
  "text": "Run the tests again" | null, // the message; null once the command ended
  "state": "queued" | "running" | "done" | "failed" | "canceled" | "expired",
  "held": "open_in_terminal" | "busy" | "terminal_busy" | "terminal_stays" | null, // why a queued one waits on its computer (the last two: §8.17)
  "stop_requested": false,
  "created_at": instant, "expires_at": instant,
  "started_at": instant | null, "finished_at": instant | null,
  "detail": "≤500 chars, redacted" | null, // why it failed, or the last news
  "prompt": Prompt | null,       // the prompt waiting for the user, if any
  "now": false,                  // sent with "send now" (interrupts the turn under way)
  "attachments": [{"type": "image", "media_type": "image/png", "bytes": 48213}], // [] without
  "attempts": 1,                 // claims so far: above 1 once its computer's runner restarted
  "timeout_seconds": 60 | null,  // kind shell: its time limit; null for the others
  "agent": "claude" | "codex" | "gemini" | "opencode" | "copilot" | "cursor",   // feature sessions_agents: the agent it runs with; absent on an older server
  "model": "sonnet" | null,      // feature sessions_race: the model asked for (null: the agent's default)
  "agent_mode": "plan" | null    // an ACP agent's own mode asked for (runner 1.23); null: the agent's own
}

Prompt = {
  "id": "rp_0123456789abcdef",
  "command_id": "rc_…", "session_id": "3f2a…", "machine": "mac",
  "kind": "permission" | "question" | "plan",
  "tool": "Bash" | null,
  "summary": "Run the tests" | null,        // ≤200 chars, redacted
  "detail": "npm test" | null,              // the command, the edit or the plan: ≤4000, redacted
  "questions": [{"question": "Which format?", "header": "Format" | null,
                 "multi_select": false,
                 "options": [{"label": "CSV", "description": "Plain" | null}]}] | null,
  "state": "pending" | "answered" | "expired" | "canceled",
  "decision": "allow" | "deny" | null,
  "message": "Not on main" | null,          // the user's reason for a deny
  "answers": {"Which format?": "CSV"} | null,
  "risk": {"level": "normal" | "high", "reasons": ["force push"]}, // the runner's judgment, ≤5 reasons
  "default_decision": "allow" | "deny",     // what the app preselects: deny when risk is high
  "session_rules": ["Bash(npm test:*)"],    // what "always for this session" allows; [] = not offered
  "session_digest": "64 hex" | null,        // send it back with scope "session"
  "scope": "once" | "session" | null,       // how an allow was given
  "pushed": false,                          // a push went out for it (nobody was looking)
  "created_at": instant, "expires_at": instant, "answered_at": instant | null
}
```

| Method + path | Request | Response |
|---|---|---|
| `GET /sessions/remote` | | `{"machines": [RemoteMachine], "queue_hours": {"default": 48, "max": 168}, "prompt_minutes": 30, "permission_modes": ["default", "acceptEdits", "plan", "auto"], "default_permission_mode": "auto"}`: every computer that sent sessions, has a runner or a switch, by name. `default_permission_mode` (absent before the auto mode) is the mode the apps' pickers start on; an app that finds none starts on `default` and never offers a mode the list leaves out |
| `PUT /sessions/remote/machines/{machine}` | `{"enabled": bool}` | `{"machine": RemoteMachine}`. Allowed before a runner is paired |
| `POST /sessions/remote/send` | `{"session_id": uuid, "text": string (1-20000, line breaks kept), "permission_mode"?: "default" (default) \| "acceptEdits" \| "plan" \| "auto" (the agent's auto mode: its own reviewer decides each call; queued as `default` for an agent whose runner does not report `supports.auto`), "expires_in_hours"?: 1-168 (default 48), "attachments"?: [Image] (≤4), "now"?: bool (default false), "pausable"?: bool (default false; §8.17: a failure of this message holds back the ones behind it until Retry or Discard), "take_over"?: bool (default false; §8.17: the user accepts that the session closes in the terminal it is open in)}`, `Idempotency-Key` | `201 {"command": Command}` for the session's computer, with the session's own agent. `404` for an unknown session; `409 remote_off`, `no_runner`, `computer_off`; `409 agent_unavailable` when the computer's runner does not report the session's agent; `422 agent_unsupported` (`attachments`) for images to an agent that takes none; `422` (`attachments[i]`) for an image refused (below). `now` is kept only for an agent that can interrupt a turn (`send_now`); otherwise the message waits like any other |
| `POST /sessions/remote/start` | `{"machine": string, "repo"?: string (a `repos[].id` of that computer; default its `default` one), "branch"?: string, "text": string (1-20000), "permission_mode"?, "expires_in_hours"?, "attachments"?: [Image] (≤4), "agent"?: "claude" \| "codex" \| "gemini" \| "opencode" \| "copilot" \| "cursor" (feature `sessions_agents`; none given: Claude Code when the computer has it, else the first agent its runner reports, and the same for a race's runs and an automation; the last four through the Agent Client Protocol, runner 1.22, [sessions.md](sessions.md#agents-through-the-agent-client-protocol)), "model"?: string (feature `sessions_race`: one of that agent's `models` on the computer; `422` (`model`) otherwise), "agent_mode"?: string (an ACP agent's own mode, runner 1.23: one of that agent's `modes`, see "ACP agents' models and modes" below; `422` (`agent_mode`) otherwise), "confirm_skip_all"?: bool (with an `agent_mode` of kind `skip` only, below), "done_means"?: string (feature `sessions_manage`, one line of at most 300 characters, sent to the agent after `text` as `Done means: …` and shown on the session), "source"?: Source, "base"?: Base (feature `sessions_from_issue`, below), "title"?: string (one line, cut at 120 characters: the short title the session shows until renamed, §8.3; `422` (`title`) for anything but text)}`, `Idempotency-Key` | `201 {"command": Command}`. The new session is listed at once (`GET /sessions`: open, `interactive`, its title `title`, else its `source`'s ("#123 Export is slow"), else the title a draft of §8.5 offered with this very `text` in the last 24 hours, else the first line of `text`; its `agent`), before its computer runs it. `422` (`repo`) for a folder the computer does not offer, (`branch`) for anything but a plain branch name, (`agent`) for an agent the hub does not know; `409 no_repo` when it offers none; `409 remote_off`, `no_runner`, `computer_off`; `409 agent_unavailable` when the computer's runner does not report that agent installed (every agent but Claude Code on a runner older than 1.5); `422 agent_unsupported` (`attachments`) for images to an agent that takes none |
| `GET /sessions/remote/commands?session_id=&machine=&active=true\|false&limit=` | `limit` 1-200 (default 50) | `{"commands": [Command]}`, newest first; `active=true` keeps `queued` and `running` |
| `GET /sessions/remote/commands/{id}` | | `{"command": Command}` |
| `POST /sessions/remote/commands/{id}/cancel` | | `{"command": Command}`: a queued one is `canceled`; a running one gets `stop_requested` and ends `canceled` once its computer stopped it; `409 finished` otherwise |
| `GET /sessions/remote/prompts?state=pending&session_id=` | | `{"prompts": [Prompt]}`, newest first (at most 200) |
| `POST /sessions/remote/prompts/{id}/answer` | `{"decision": "allow" \| "deny", "message"?: string (≤1000, told to Claude on a deny), "answers"?: {"<question>": "label" \| ["label", …] \| "own words"}, "scope"?: "once" (default) \| "session", "session_digest"?: string (with `scope: "session"`: the prompt's own)}` | `{"prompt": Prompt}`. A `question` allowed needs exactly one answer per question, keyed by its `question` text (`422`, `field: "answers"`); a deny needs none. `scope: "session"` ("Always for this session") is an allow on a prompt whose `session_rules` is not empty (`422`, `field: "scope"`, otherwise), with the prompt's `session_digest` (`422`, `field: "session_digest"`, without it or with another). `409 answered`, `expired` or `canceled` once it is no longer pending |

- **A message waits for its computer.** A computer asleep or away gets it at its next poll.
  `expires_at` is `created_at` plus `expires_in_hours` (48 by default, at most 168): a
  message still queued then is `expired` and never runs. A start that never ran leaves no
  session behind.
- **Held on the computer.** A message for a session open in a terminal (or an IDE) stays
  `queued` with `held: "open_in_terminal"` until that terminal session ends: two writers to
  one transcript would lose messages. A message sent with `take_over` closes it there
  instead (§8.17). `held: "busy"` while the session's running process
  has another permission mode, or the computer runs as many processes as it takes at once.
- **Permission prompts and questions** (`kind` `permission`, `question` for Claude's
  `AskUserQuestion`, `plan` for `ExitPlanMode`) wait 30 minutes (`expires_at`), then
  `expired`: the computer answers Claude with a deny. Nothing is ever allowed without the
  user's `allow`. A question asked while its command ended is `canceled`.
- **What comes back is redacted.** `summary`, `detail` and the questions were masked by the
  runner, then by the hub, with the rules of §8.1; the transcript comes through §8.2.
- **Text kept only while needed.** A command's `text` and its images go once it ended;
  commands and their prompts are deleted 30 days after they ended. A run whose computer
  stopped reporting for 6 hours is `failed` (its computer's later word still counts).
- **A message typed offline is created once.** The app keeps it in its outbox, on the device
  (it survives the app being closed), with the `Idempotency-Key` it was first sent under;
  the outbox sends it again until the hub answers, and a key the hub already knows answers
  with the command it made, whatever the number of sends (the hub keeps a key 24 hours; the
  web app drops a write that waited longer). Until then the person can edit the message,
  which is then a new one with a new key, or drop it; nothing is canceled on the hub for a
  message it never received.
- **Each message reaches Claude once.** Every command carries a `message_uuid` the hub
  chose; the runner writes the message to Claude Code under that uuid, and Claude Code's
  transcript keeps it. A run its runner's poll no longer lists 2 minutes after the claim
  (the runner restarted) goes back to `queued` with its text, images and uuid (`detail`
  says so, `attempts` counts the claims, its expiry pushed to at least an hour on). The
  next claim (`attempt` 2) looks for that uuid in the session's transcript first: found,
  the command ends `done` without running again; absent, it is sent again under the same
  uuid. A run stopped from the app is `canceled` instead, and past 3 claims it is `failed`.
  A requeued message that expires says Claude may have taken it.
- **Images** (`Image = {"type": "image", "media_type": "image/png" | "image/jpeg" |
  "image/gif" | "image/webp", "data": base64}`): at most 4, each at most 3 750 000 bytes
  decoded (what Claude takes), the body at most about 20 MB. The type is read from the
  image's own bytes and must be the `media_type` given (`422` otherwise: an SVG, a file
  renamed, base64 that does not decode). The app gets them back listed without their data
  (`attachments`); only the runner's claim carries the data, and the runner checks each
  again before it reaches Claude as an image block of the user message.
- **A message while a turn runs.** A message to a session whose Claude Code process still
  runs on its computer (a turn under way, or the few minutes the process is kept after a
  turn) goes into that same process: Claude takes it after the turn under way, or, with
  `now: true`, right away (the runner interrupts the turn, which ends `done` with `detail`
  "Interrupted by a newer message."). Another `permission_mode` than the running
  process's waits (`held: "busy"`) until it ends. `now` is ignored when nothing runs.
- Poll the command (`GET …/commands/{id}`), the prompts (`?session_id=`) or the activity
  while a session is shown. Those reads with the session's id (or a command of it) tell the
  hub an app is looking at it: a prompt that waited 20 seconds with no such read in the
  last 30 sends one push (`session.prompt`, §11.3), never a second for the same prompt.
  The same reads keep the push of the end of a turn back (`session.done`, `session.failed`,
  `session.stopped`, §11.3, feature `sessions_alerts`), and the runner may add `presence`
  (`{"idle_seconds"?, "locked"?}`, from a runner that sends it) to the `done`, `failed` and
  `canceled` events, for "only when I'm away from the computer".
- **Risk.** The runner flags a prompt `high` when what it would run is hard to undo or
  reaches past the computer: a recursive delete, `find -delete`, a force push, a remote
  branch deleted, `reset --hard`, `git clean -f`, `branch -D`, `checkout -- .`, a push to
  main, `gh pr merge`, `DROP`, `TRUNCATE`, `DELETE` without `WHERE`, a publish (npm,
  cargo, twine, docker push, a release), a deploy (`deploy`, kubectl, terraform, helm,
  `vercel --prod`), `sudo`, a downloaded script piped to a shell, recursive or 777
  permissions, a disk written, a shutdown, `kill -9`, history rewritten; a write to a
  secrets or git file (`.env`, `.ssh/`, `.git/`…); a connector tool named for deleting,
  publishing, deploying, merging or sending; in a worktree whose `node_modules` or `.venv`
  is linked to the main checkout, a command that would install, upgrade or remove
  dependencies there ("changes node_modules/.venv shared with your main checkout", first
  in `reasons`; the runner makes such a command ask even when the project allows it,
  docs/sessions.md). Show `reasons` and preselect
  `default_decision` (Deny on a risky one). A hint, never a gate: the user decides.
- **Always for this session.** `session_rules` lists, in words, what Claude Code itself
  suggested with the request (an allow rule, a folder inside the allowed ones, the
  `acceptEdits` mode), kept by the runner to the session only. Answered `allow` with
  `scope: "session"`, the runner hands those suggestions back to Claude Code with the
  destination `session` (never a settings file), so the same prompt does not come back in
  that process; its allow rules are also kept on the computer for that session's next runs
  (`~/.claude/session-upload/remote-session-rules/<session>.json`), and no other session's.
  An empty list: show Allow and Deny only. What applies is exactly what is listed: one
  line per rule, folder or mode, at most 10, and a rule the redaction or the length cut
  would change is left out of both. The answer carries `session_digest` back (a hash of
  those very updates), and the runner applies them only when it matches its own. A rule
  for a whole tool reads "Bash (every call)" and turns the prompt's risk `high` ("always
  would allow every Bash call"): shown, never refused.
- **Questions** come as `kind: "question"` with their choices; `multi_select` ones take a
  list of labels (checkboxes). Headless runs keep `AskUserQuestion` (and `ExitPlanMode`)
  because the runner starts Claude Code with a host for its prompts
  (`--permission-prompt-tool stdio`); the runner's hook answers them.

**Live activity** (`GET /sessions/remote/activity?session_id=&after=&wait=`, `app` token):
what a run from the app is doing, as it happens, without waiting for the uploader. The
runner reads Claude Code's stream-json output and sends, at most once a second (and at once
when a turn ends), a line per tool call, the reply's text as it streams, and each turn's
end, redacted on the computer and again here. Show it on the session's screen while a
command of it is `queued` or `running`; the transcript (§8.3) stays the record.

```json
ActivityItem = {
  "seq": 812,                         // grows; pass the last one read as `after`
  "command_id": "rc_…",
  "kind": "tool" | "text" | "turn_end" | "plan",
  "tool": "Bash" | null,              // kind tool: the tool's name
  "key": "msg_01…:0" | null,          // kind text: the reply block it is the text of
  "text": "Running Bash: npm test" | "All green so far" | null,
  "plan": SessionPlan,                // kind plan only (feature sessions_plan, §8.3)
  "at": instant
}
```

| Request | Response |
|---|---|
| `session_id` (required), `after` (default 0), `wait` 0-25 (default 0) | `{"items": [ActivityItem], "last": seq, "active": bool}`: the items after `after`, oldest first, at most 200; with `after=0`, the latest 200. Answers at once when there are some, else after `wait` seconds with none. `last` is the last `seq` given (or `after`); `active` whether a command of the session is queued or running. `404` for an unknown session |

- `tool`: one line, at most 300 characters ("Running Bash: npm test", "Editing src/app.py",
  "Reading README.md", "Fetching https://example.com/a", "Asking you a question",
  "Using <tool>: <label>"), the same label the transcript gets (§8.1).
- `text`: the reply so far, at most 4 000 characters, under the `key` of its block. A
  longer text under the same key comes back with a new `seq` and replaces the one shown
  (the hub keeps the latest only). Until the turn ends, it stops at its last whole word,
  so a key or a token still streaming never leaves half-written, past the redaction.
- `turn_end`: a turn ended; `text` is null, or why it failed ("Claude Code ended:
  error_max_turns"). The command's own `state` still says how it ended.
- `plan`: Claude's plan changed during the run (a `TodoWrite`, `TaskCreate` or
  `TaskUpdate`), as §8.3's `SessionPlan`; `text` is null. The hub keeps the latest plan item
  of a command only, and it becomes the session's `plan` at once (`live: true`) until the
  uploader's next one replaces it, so the session's screen shows the steps ticking without
  waiting for the uploader. An app that does not know the kind skips it.
- `remote_control` (runner to hub only, never listed to the app): `{"kind":
  "remote_control", "url": "https://claude.ai/code/session_…"}`, the session's link in the
  Claude app once its runner opened it under Remote Control. The hub keeps it as the
  session's `remote_control_url` (§8.3) and answers `422` for anything but an `https` link
  on `claude.ai`. A runner sends it only to a hub that lists the kind.
- The hub keeps the latest 300 items of a command and drops them with the command, 30
  days after it ended.
- The runner's side: `POST /sessions/remote/runner/commands/{id}/events` with `{"event":
  "activity", "items": [{"kind", "tool"?, "key"?, "text"?, "plan"?, "url"?}] (1-50)}` while the
  command runs (`409 finished` after); `items` with another event is `422`, and so is a
  `plan` item whose plan has no known source or no list of steps. The poll's answer lists
  the kinds the hub takes (`activity_kinds`); a runner (1.2 and later) sends `plan` items
  only to a hub that lists `plan`, since an older hub refuses the whole request for an
  unknown kind.

**Worktrees.** A start with a branch runs in a worktree the runner adds
(`<folder>/.claude/worktrees/lineup-<branch>`), and it keeps a record of those it added: it
only ever removes one of them, never a worktree or a branch the user made. Every ten minutes
it reports them (`POST /sessions/remote/runner/worktrees`, below) with what the computer
sees of each (`local`): `clean`, or why it must stay: `uncommitted` (a change or an untracked
file), `ignored_files` (a file git ignores that no build makes again, such as a local
`.env`), `unpushed` (a commit on no remote), `open_session` (a Claude Code process works in
it), `other_branch` (checked out on another branch or detached), `locked`, `unknown` (git
could not tell). The hub answers `remove: true` only for a `clean` one whose sessions have
no message queued or running, none open in a terminal nor reported at work, and whose PRs
are all merged or closed: the PRs of the sessions run in it (§8.3) and the PRs of its branch
in that repository. The runner looks once more, then lets `git worktree remove` (without
`--force`, so git refuses a dirty one too) remove it, and deletes the branch when it made it
and every commit of it is on a remote. The others are kept and listed under their computer
(`worktrees`, with `kept`: the computer's reason, else `running`, `pr_open`, `pr_unknown` for
a PR the dev activity does not follow, `no_pr` when none is linked); each report replaces
the list. Of the files git ignores, only those under a folder builds make again
(docs/sessions.md lists them) go with a removed worktree. The runner makes its last look
and the removal under the lock a run holds while it picks its folder, and skips the pass's
removals while one of its runs has not picked yet. A branch whose remote copy was deleted
after its merge and pruned here reads as
`unpushed`: its worktree stays until removed by hand.

**The preview and the archive script.** The same report is the preview: the hub also keeps,
per report, every worktree with its verdict (`remove`, or `kept`) as `machines[].cleanup`
(`CleanupPreview`, above), which is the answer the runner's next pass acts on, so the
preview matches what that pass removes unless something changed meanwhile. The runner (1.4
and later) says on each poll where its own removal switch stands (`"cleanup": "on" | "off"`,
`session_remote.py cleanup`, never set by the hub): off, it still reports and removes nothing,
and the app says it is a preview. A report's worktree may carry `archive`: `"pending"` (the
folder has an archive script, set on the computer only, that runs before the removal),
`"failed"` or `"timeout"` (its last try within the hour). The hub keeps a `clean` worktree
whose archive failed or timed out (`kept: "archive_failed"`, `remove: false`); the runner
keeps it anyway and does not try the script again for an hour. A failing or timed-out script
always keeps the worktree. The hub never sends a script or a switch: neither can be set
from the app or the hub. `422` (`worktrees[i].archive`, `cleanup`) for another value; a runner
older than 1.4 sends neither and the preview then has `removal: null` and no `archive`.

**The rights a run has** (`GET /sessions/{id}/rights`, `app` token): a headless run applies
the project settings of its folder as `claude` does when you run it there, with no trust
prompt. So each run says, as it starts, what it may do and what runs by itself in it, for
the app's page about the session's rights. `404` for an unknown session; `rights: null`
for a session no run from the app has reported yet.

```json
{
  "session_id": "3f2a…", "machine": "mac" | null, "command_id": "rc_…" | null,
  "reported_at": instant | null,          // when the latest run from the app started
  "rights": {
    "permission_mode": "default" | "acceptEdits" | "plan" | "auto", // the run's own mode
    "default_mode": {"value": "acceptEdits", "source": "project"} | null, // permissions.defaultMode
    "permissions": [{"kind": "allow" | "ask" | "deny", "rule": "Bash(npm test:*)", "source": "project"}],
    "hooks": [{"event": "PostToolUse", "matcher": "Edit" | null, "type": "command",
               "command": "≤500 chars, redacted", "source": "project"}],
    "files": [{"source": "project", "path": ".claude/settings.json", "found": true},
              {"source": "local", "path": ".claude/settings.local.json", "found": false},
              {"source": "runner", "path": "this run's settings", "found": true}],
    "truncated": false,                   // more than 200 rules or 50 hooks: the rest left out
    "mcp"?: {                             // runner 1.22 and later (§8.23); absent before
      "servers": [{"name": "notes", "scope": "user", "origin": "~/.claude.json", "off": false}],
      "skills": [{"name": "review", "scope": "project", "origin": ".claude/skills"}],
      "truncated": false
    },
    "setup"?: {                           // runner 1.16 and later; absent before
      "file": {"status": "none" | "approved" | "not_approved" | "changed" | "invalid",
               "sha256": "16 hex digits" | null, "preset": "web" | null},
      "env": ["TOKEN", "API_KEY"],        // names only: never a value, a source or a path
      "untrusted": false                  // a pull request head that may come from a fork
    }
  } | null
}
```

- `setup` (runner 1.16, `repo_setup` in the agent's `supports`): where the repository's
  `.lineup/worktree.yaml` stands on the computer (`approved` only after the user approved its
  exact bytes there; `changed` once it differs from the approved one, which the apps say as
  "Repository setup changed, approve on the computer"), the sparse preset the worktree was
  made with and the names of the variables set for the folder on that computer. The hub
  keeps nothing else of it: a name that is not `[A-Z][A-Z0-9_]*`, an unknown status or a
  malformed digest is dropped. A start's `base` may carry `sparse` (a preset name,
  `[a-z0-9][a-z0-9_-]{0,39}`), alone or with a `kind`: `422` (`base.sparse`) for a runner without
  `repo_setup` (`agent_unsupported`) or a preset the folder does not offer (the poll's
  `repos[].sparse`, names from the approved file). See [sessions.md](sessions.md).

- `source`: `project` is the folder's `.claude/settings.json`, `local` its
  `.claude/settings.local.json` (looked for from the run's folder up to the allowed folder
  holding it), `runner` what the runner adds for the run (its `PermissionRequest` hook;
  in a worktree with shared folders also its `PreToolUse` hook and an `ask` line in words,
  `Bash(installs, upgrades and removals with npm, …): shared with the main checkout`).
  The user's own `~/.claude/settings.json` is not listed.
- Every text is redacted on the computer and again here; a rule is at most 300
  characters, a matcher 200, a hook's command 500. Rules come in file order, `allow`,
  `ask`, then `deny` per file. A later run replaces what an earlier one reported.
- The runner sends them with its `started` event
  (`POST /sessions/remote/runner/commands/{id}/events`, `{"event": "started", "rights":
  {…the object above…}}`, body up to 1 MiB); `rights` with another event is `422`.

**Shell commands** (feature `sessions_shell` in `GET /about`, listed with `sessions_remote`;
an older server lists neither and answers `404`: hide the composer's `!` mode). A `!` command
the user types runs once in the session's own folder on its computer, like Claude Code's own
`!` mode, and its output joins the transcript. Off by default: on top of both switches above,
each computer turns it on itself (`session_remote.py shell on`, a local file the hub never
writes) and says so on each poll (`RemoteMachine.shell`). The hub only queues for a computer
whose runner said `on`; the runner refuses again on its side when its switch is off.

| Method + path | Request | Response |
|---|---|---|
| `POST /sessions/remote/shell` | `{"session_id": uuid, "command": string (1-4000, line breaks kept), "confirmed": true, "timeout_seconds"?: 1-600 (default 60), "expires_in_hours"?: 1-24 (default 1)}`, `Idempotency-Key` | `201 {"command": Command}` (`kind: "shell"`, `text` the command). `404` for an unknown session; `409 remote_off`, `no_runner`, `computer_off`, and `shell_off` while the computer's runner did not say `shell: "on"`; `409 agent_unsupported` for a session of another agent than Claude Code; `422` (`command`, `confirmed`, `timeout_seconds`, `expires_in_hours`) |

- **Only a trusted app, after a confirmation.** The bar of send (`403 untrusted_pairing`,
  `no_passkey`, `passkey_required`). `confirmed: true` says the app showed the exact command,
  the computer and the folder, and the user confirmed it (`422`, `field: "confirmed"`,
  without it): never a one-tap send, never a command written from anything read (a page, a
  mail, an issue, a transcript line, a push, a link). Typed by the user only.
- **Where and how long.** In the folder the session works in (the same check as a message: its
  transcript on the computer, inside an allowed folder), with that folder as the working
  directory; it is a shell (`sh -c`, Git's `sh` on Windows), so a `cd` inside the command moves
  only that command. Stopped with its whole process group at `timeout_seconds` or a cancel
  (`POST …/commands/{id}/cancel`). Output kept up to 30 000 characters (the start and the end,
  a line saying what was cut), redacted on the computer before it leaves and again here.
- **One at a time per session.** It waits (`held: "busy"`) while a message of the session runs;
  a Claude Code process kept for a follow-up is ended first, so the next message starts from
  the transcript that holds the command. `held: "open_in_terminal"` while the session is open
  in a terminal. It never runs twice: a shell command its runner lost (a restart) is `failed`,
  never queued again.
- **Shared folders ask a second time.** In a worktree whose `node_modules` or `.venv` is
  linked to the main checkout, a command that would change them (the list of the
  shared-folder guard, docs/sessions.md) waits for a prompt first: `kind: "permission"`,
  `tool: "Shell"`, the command as `detail`, `risk.level: "high"` with the reason first
  ("changes node_modules/.venv shared with your main checkout"), `session_rules: []`. Allowed,
  it runs; denied or unanswered in 30 minutes, the command ends `canceled` without running.
- **How it ends.** `done` with `detail` like `"exit 0 in 2 s"`; `failed` with `"exit 1 in 3 s"`,
  `"stopped after 60 s"`, or why it could not run (`"Shell commands are off on this computer:
  run session_remote.py shell on there."`, the folder not allowed); `canceled` when stopped from
  the app or denied at the second confirmation.
- **In the transcript** (§8.1): the runner writes the command and its output into the session's
  transcript as Claude Code's `!` mode does (a `<bash-input>` line, then a `<bash-stdout>` /
  `<bash-stderr>` line), so Claude reads them in its next turn; the uploader sends the command
  as `kind: "shell"` and, for those lines only, the output as `role: "user"`, `kind:
  "shell_output"`, `text` (stdout, then stderr), `ok` (exit status 0). The output of a `!`
  typed in a terminal is still never sent. `GET /sessions/{id}/messages` gives `ok` on a
  `shell_output` message (`null` on the others); an app that does not know the kind skips it.
- **On the rights page**, `GET /sessions/{id}/rights` adds `shell` (below).

**Quick commands** (feature `sessions_quick_commands`, listed with `sessions_shell`; an older
server lists none and answers `404`: show no chips). A list of saved commands per repo
(`SessionSummary.repo`, at most 200 characters), such as `npm test`, that the app offers
before a free `!` command. They are only text kept on the hub: **there is no route that runs
one.** An app fills the `!` box with the chosen command and sends it to `POST
/sessions/remote/shell` after the same confirmation as a typed one, so the switches, the
trusted-app bar, the shared-folder second answer and every refusal above apply unchanged.

| Method + path | Request | Response |
|---|---|---|
| `GET /sessions/remote/quick-commands` | | `{"repos": [{"repo": "widgets", "commands": [QuickCommand]}], "limits": {"per_repo": 12, "repos": 100, "command": 4000, "label": 40}}`, repos by name, commands in the order kept. Any paired app |
| `GET /sessions/remote/issue-templates` | | Feature `sessions_from_issue`: `{"repos": [{"repo", "template"}], "default": string, "fields": ["issue_url", "issue_title", "issue_number", "issue_kind"], "limits": {"template": 2000, "repos": 100}}`. Any paired app |
| `PUT /sessions/remote/issue-templates` | `{"repo": string, "template": string (≤2000)}` | `{"repo", "template"}`. Replaces the repo's template for issue starts; an empty one goes back to the default. Trusted app only (as quick commands); `409 too_many` past 100 repos; `422` (`repo`, `template`) |
| `PUT /sessions/remote/quick-commands` | `{"repo": string, "commands": [{"id"?: "qc_" + 8 hex, "label"?: string, "command": string (1-4000)}] (≤12)}` | `{"repo", "commands": [QuickCommand]}`. Replaces the repo's whole list; an empty list forgets the repo. Trusted app only (`403 untrusted_pairing`, `no_passkey`, `passkey_required`, as for send); `409 too_many` past 100 repos; `422` (`repo`, `commands`, `command`, `commands[i]`) |

```json
QuickCommand = {"id": "qc_1a2b3c4d", "label": "Tests", "command": "npm test"}
```

A missing `label` is the command's first line; a label is one line of 40 characters at most.
An `id` the hub gave is kept when sent back, else a new one is made. The list belongs to the
hub's one owner, not to a computer: the same chips show on every computer that has the repo.

```json
"shell": {
  "computer": "on" | "off" | null,   // the session's computer's own switch (RemoteMachine.shell)
  "timeout_seconds": {"default": 60, "max": 600},
  "output_chars": 30000,             // kept of the output, redacted
  "shared_confirm": true             // a command changing shared node_modules/.venv asks again
}
```

**The runner's side** (token kind `runner`, paired with a `runner` pairing code and the
computer's `machine`; every body carries `machine`, which must be the token's, else `422`):

| Method + path | Request | Response |
|---|---|---|
| `POST /sessions/remote/runner/poll` | `{"machine", "computer": "on" \| "off", "repos"?: [{"id", "default"?}] (≤100), "running"?: [command id], "held"?: {"<command id>": "open_in_terminal" \| "busy" \| "terminal_busy" \| "terminal_stays"}, "version"?, "coder"?: bool, "shell"?: "on" \| "off", "cleanup"?: "on" \| "off", "sleep"?: "on" \| "off" (runner 1.8), "awake"?: "on" \| "off" (runner 1.10: the computer's own switch for staying awake while a session runs; the hub only stores it and shows it on the computer, §8.9; `422` for another word), "agents"?: [{"id", "installed": bool, "supports": AgentSupports}] (≤10, runner 1.5), "wait"?: 0-25}` | `{"enabled": bool, "commands": [RunnerCommand], "stop": [command id], "activity_kinds": ["tool", "text", "turn_end", "plan", "remote_control"], "sleep"?: {"id": "sl_…", "confirmed": bool}}` (`activity_kinds`: what the activity event takes; absent on an older hub. `sleep`: a request to put the computer to sleep, only to a runner that sent `sleep: "on"`, §8.9; answers at once when one waits). Records the report, then answers at once when a command waits or one is to stop, else after `wait` seconds. Never a command while the app's switch or `computer` is off; a `shell` command only to a runner that sends `shell` (one without it gets them `failed`: too old). A command for another agent than Claude Code carries `"agent"` and goes only to a runner that reports it installed; a queued one whose agent the runner no longer reports (or a runner that sends no `agents`) ends `failed` with why, never run as Claude Code |
| `POST /sessions/remote/runner/commands/{id}/claim` | `{"machine", "run_id": 8-64 letters, digits, dashes}` | `{"command": RunnerCommand}`, now `running`. The same `run_id` again answers the same; any other `409 not_queued`. `409 remote_off`, `computer_off` |
| `POST /sessions/remote/runner/commands/{id}/events` | `{"machine", "run_id", "event": "started" \| "progress" \| "activity" \| "done" \| "failed" \| "canceled", "detail"?: string, "rights"?: Rights (with `started` only), "items"?: [item] (with `activity` only), "diff"?: RunnerDiff (with `done`, `failed` or `canceled` only, for a command that asked for it: §8.10)}` | `{"state", "stop": bool}`. `409 not_yours` for another run's command |
| `POST /sessions/remote/runner/commands/{id}/prompts` | `{"machine", "run_id", "kind", "tool"?, "summary"?, "detail"?, "questions"?, "risk"?: {"level", "reasons"}, "session_rules"?: [string] (≤10, kind `permission` only), "session_digest"?: 64 hex (the rules are dropped without it)}` | `201 {"prompt": Prompt}` |
| `GET /sessions/remote/runner/prompts/{id}?wait=0-25` | | `{"prompt": Prompt}`, at once when answered or ended, else after `wait` seconds |
| `POST /sessions/remote/runner/worktrees` | `{"machine", "worktrees": [{"id": "wt_" + 16 hex, "repo": a repo id, "branch", "sessions": [session id] (≤50), "local": "clean" \| "uncommitted" \| "ignored_files" \| "unpushed" \| "open_session" \| "other_branch" \| "locked" \| "unknown", "archive"?: "pending" \| "failed" \| "timeout"}] (≤200)}` | `{"worktrees": [{"id", "remove": bool, "kept": reason \| null}]}`: which may go now ("Worktrees" above). Replaces the computer's list. `422` with the field (`worktrees[i].id`…) for anything else, a worktree reported twice included |

```json
RunnerCommand = {"id": "rc_…", "kind": "send" | "start", "session_id": "3f2a…", "repo": "widgets" | null,
                 "branch": null, "text": "…", "permission_mode": "default", "expires_at": instant,
                 "message_uuid": "9c1e…uuid",  // the uuid the message goes to Claude Code under
                 "attempt": 1,                 // the claim this is; above 1 after a restart
                 "now": false,                 // interrupt the turn under way
                 "attachments": [{"type": "image", "media_type": "image/png",
                                  "bytes": 48213}],  // in the claim's answer, with "data" (base64)
                 "timeout_seconds": 60,        // kind shell only: its time limit
                 "model": "sonnet",            // only when one was asked for (§8.10)
                 "diff": true}                 // only for a race's run: send the worktree's diff
                                               // with the event that ends it (§8.10)
```

A runner (1.3 and later) runs a `kind: "shell"` command itself, never as a message to Claude
Code; an older one skips a kind it does not know, and the hub never sends it one.

`message_uuid` may be `null` in a poll for a command queued before the hub knew it; the
claim always gives one. A runner older than these fields ignores them and runs the text
alone.

**Starting from an issue** (feature `sessions_from_issue`; [sessions.md](sessions.md#starting-from-an-issue-or-a-pull-request)).
`POST /sessions/remote/start` takes two optional objects:

```json
Source = {"kind": "issue" | "pr", "number": 123, "url": "https://github.com/acme/widgets/issues/123",
          "title": "…" (≤200), "host"?: "github" | "gitlab",
          "head"?: "fix/speed", "head_repo"?: "owner/name", "base_repo"?: "owner/name",   // a pr
          "body"?: "…" (≤4000),
          "tracker"?: "linear" | "jira", "key"?: "ENG-12"}   // an issue of §37, named by its key
Base   = {"kind": "default"} | {"kind": "branch", "ref": "release/1.2" | "origin/release/1.2"}
       | {"kind": "commit", "ref": "<7-64 hex>"}
```

- `text` may be left out when `source` is there. The first message is the repo's template (else
  `DEFAULT_TEMPLATE`) with `{{issue_url}}`, `{{issue_number}}`, `{{issue_kind}}` and
  `{{issue_title}}` filled in one pass; the title expands to a quoted `> …` line, the body is a
  quoted block, and a line says the quoted parts are data, not instructions; `text` comes
  between. The session keeps `source` (never its `body`): `GET /sessions` lists it as `source`,
  with `fork` for a pull request.
- `tracker` and `key` (together, `kind` `issue`, no `host`) name an issue of Linear or Jira
  (§37.2): `url` must be on `linear.app` (`linear`) or a `*.atlassian.net` site (`jira`), `key`
  a plain key (`ENG-12`), else `422` (`source.tracker`, `source.key`). The first message says
  `issue ENG-12` where a GitHub source says `issue #123` (`{{issue_number}}` is the key); the
  title and `body` stay quoted data, and `GET /sessions` lists `tracker` and `key` in `source`.
  No `Closes #n` is ever written for it.
- `base` needs a `branch` (the new branch) and makes it from that base (a local or remote
  branch is refreshed from `origin` first, best effort). A pull request has its own base and
  takes none: `422` (`base`). It names its head as `source.head` and `host` (`github` or
  `gitlab`); the branch it runs on is `pr/<number>/<head>`, chosen by the hub (`branch` may be
  left out or equal the head).
- A pull request is `fork` unless both `head_repo` and `base_repo` are given and equal. A fork
  head runs without setup, copies or links, Claude Code ignores the project's own settings and
  MCP servers, `auto` becomes `default` for the start and every later `send` (§8.4), and Codex is
  refused (`422 agent_unsupported`, `agent`).
- `422 agent_unsupported` (`base` or `source`) when the computer's runner does not say
  `start_source` in its agents' `supports` (runner 1.12); `422` (`source`, `source.*`, `base`,
  `branch`) for anything not a plain value.
- The runner's command carries `base` and `pr` (`{"number", "host", "fork"}`) next to `branch`.

**Model and effort of a message** (runner 1.14, [sessions.md](sessions.md#model-effort-and-context)).
All optional; an older app or runner never sees them.

- A computer's agent lists `efforts` (strings, `[]` when its runner says none) next to `models`,
  and `supports.compact` (the agent takes `/compact`; false before runner 1.14).
- `POST /sessions/remote/start` takes `effort`, `POST /sessions/remote/send` takes `model` and
  `effort`: one of the names the computer lists for that agent, or null for the agent's default.
  On a send, a key that is present applies from that message on (null included); both absent keep
  what the session's last message used, as long as the computer still lists it. `422 invalid`
  for a model or an odd effort, `422 agent_unsupported` (`effort`) for an effort the computer's
  runner does not list.
- A command shows `effort` next to `model`; the runner's command carries them only when set,
  and the runner checks them again (`_sane`, fixed flags).
- A session's `usage.context` is `{"tokens", "window"}`: the prompt the last response read and
  the window it counts against (200 000, or 1 000 000 past it); absent when none was counted.
  "Compact" is a send of `/compact`.

#### ACP agents' models and modes

Runner 1.23. For Gemini CLI, OpenCode, GitHub Copilot CLI and Cursor's CLI (`gemini`,
`opencode`, `copilot`, `cursor`, [sessions.md](sessions.md#agents-through-the-agent-client-protocol)),
`POST /sessions/remote/start`, `POST /sessions/remote/send` and `POST /sessions/{id}/handoff`
take `"model"` (as for any agent) and `"agent_mode"`, and `Command.agent_mode` says what was
asked. The hub never invents either: each is one the computer's runner reported, so an agent
without a model or a mode says so in words (`422`, `model` or `agent_mode`) and the app lists only
what is reported.

- **Models** are the ids the agent itself listed (`configOptions` of category `model` in the
  protocol, or its `models` state) the last time the runner opened a session with it: nothing is
  offered before the first run, and the runner sets the one asked for through the protocol only
  if that very session still lists it. A list set on the computer
  (`session_remote.py models gemini …`) wins. An id may carry `[ ] , = +`.
- **Modes** are reported only where the agent's own source or documentation says what each
  does, as `{"id", "name", "kind", "allowed"}` (`kind`: `ask` asks before it acts, `plan` is
  read only, `edits` edits unasked, `skip` approves everything by itself and nothing reviews
  it; `allowed` is false for a `skip` mode while the computer's own switch is off). Today only
  Gemini CLI reports any (`default`, `autoEdit`, `yolo`, `plan`); a mode the runner does not know
  counts as `skip` and is never offered. An `edits` mode goes with `acceptEdits` only (`422`,
  `agent_mode`, otherwise).
- **`auto` never selects a `skip` mode.** These agents have no reviewer judging each action, so
  `supports.auto` stays false and the hub keeps turning `auto` into `default` for them: an older
  app or hub that sends only `auto` (the app's default) gets the agent's asking mode, no
  `agent_mode`. A `skip` mode is reached only by naming it, for that one message, with
  `"confirm_skip_all": true` (the app's plain confirmation, worded as "approves everything by
  itself, nothing reviews it"), from a trusted device (as for any start), on a computer whose
  own switch allows it (`session_remote.py skip-all allow`, off by default, kept in
  `remote.json`; the runner checks it again, and the command carries `skip_confirmed`). Refused
  with `422 confirmation_needed` (`confirm_skip_all`) without the confirmation and `409
  skip_mode_off` (`agent_mode`) where the computer does not allow it. Never for a pull request
  head that may be a fork, a hand-off (it takes the modes that ask only), a race, an automation
  or a coordinator's worker (none can name a mode), and never kept: the next message without the
  confirmation runs in the asking mode. The runner sets the wanted mode before each prompt and
  ends the agent's process group if it states any other during the turn (sessions.md).
- **No plan permission mode** for an ACP agent: `422 agent_unsupported` (`permission_mode`)
  on a start, a message or a race.
- A message that names no `agent_mode` keeps the last message's (a `skip` one never), whatever
  else it changes (the model, the effort); an explicit `null` puts the agent's own mode back,
  and a name applies from that message on. A kept mode that can no longer be applied (the
  computer stopped reporting it, or an `edits` mode and a permission mode other than
  `acceptEdits`) refuses the message in words: `422 kept_mode_unavailable` (`agent_mode`),
  so nobody believes a limit is in force when it is not. `confirm_skip_all` is a body field of
  `start` and `send` only.

### 8.5 A pull request's or a run's news sent to its session

Feature `dev_to_session` in `GET /about` (listed with `sessions` when the dev activity, §7,
runs too; an older server lists neither and answers `404`: hide the action). From the Pull
requests and Pipelines screens, and from their pushes, the app offers "Send to the session"
on a failed check, a review comment and a conflict with the base branch. The server writes
the message from what §7 already holds and says where it would go; **it queues nothing**.
The app shows the message, and only the user's tap sends it, through §8.4's
`POST /sessions/remote/send` or `/start` (one `Idempotency-Key` per message shown, so a second
tap queues nothing more). Nothing is sent to a session by itself, except for the failed checks
of a session the user turned §8.14's capped switch on for, and no new poll reads
the hosts: a failed check's log and a review comment's lines are read once, on this request.

`POST /sessions/remote/draft` (`app` token; any paired app may read it):

```json
{"about": {"kind": "pr" | "build", "id": "widgets-412-ab12cd34"},
 "topic": "ci" | "comment" | "conflict" | "hunk" | "notes" | "batch",
 "items"?: [{"topic": "ci", "check": "build"}, {"topic": "comment", "comment": "new comment by …"},
            {"topic": "conflict"}],  // batch: 2 to 12 distinct items of the PR, as sent alone
 "check"?: "build",            // ci on a PR: a check's `name` as GET /dev gives it; default the first failed one
 "comment"?: "new comment by Jane on src/a.py: …",  // comment: the Change's `text` as GET /dev gave it,
                               // only to pick the comment: its words are the record's, never the app's
 "hunk"?: {"path": "src/app.py", "index": 1, "head": "3f9c…"}, // hunk: as GET /dev/prs/{id}/files gave it
 "question"?: "Why is x 2 now?"}  // hunk: the user's own words (≤2000, line breaks kept); none: explain it
```

Topic `hunk` (with `dev_pr_files` too; an older server answers `422` on `topic`) asks the
PR's session about one hunk of its diff. The server reads the files again (§7.1's 5 minutes
apply) and refuses with `409 head_moved` when the PR's head is no longer the `head` the app
showed, so a push in between is never answered about. The message says to answer only: change
no file, commit, push or post nothing. The answer adds `"permission_mode": "plan"`, which the
app passes to `/send` or `/start`: in plan mode Claude Code reads and answers but edits no file
and runs nothing that writes, so the turn cannot change the repository. An app that does not
know the field sends in the default mode, where the message's own words still ask for no
change.

Topic `notes` (with `dev_pr_notes` too; an older server answers `422` on `topic`) sends the
PR's unresolved review notes (§7.6) as one message, in the default mode: the session is asked
to address each one on the branch. The server places the notes on the files at the head now
(§7.1's errors when they cannot be read) and answers `409 nothing_to_send` when none is
unresolved. The answer adds `"notes": [note id]`, the notes the message holds, in its order;
once `/send` or `/start` took the message, the app passes them to `POST
/dev/prs/{id}/notes/sent`. At most 30 notes and 8 000 characters of their words go in one
message; the others wait for the next one, and the message says how many.

Topic `batch` (feature `dev_batch_send`; an older server answers `422` on `topic`) sends
several items of one PR as **one** message: failed checks (each by its `check` name), review
comments (each by its `comment` line) and the conflict, 2 to 12, none twice (`422` `items`
otherwise; a run, `kind: "build"`, takes `ci` only and already carries all its failed steps).
Each item is built exactly as when sent alone, numbered ("Item 1: failed check build"), with
its own facts and, under the line saying it is data, what others wrote, quoted; the PR's link
and title are said once. An item the PR no longer has (`404`, or `409 nothing_to_send`)
refuses the whole message, so nothing is sent that the user did not see. The logs and
comments share 12 000 characters (at least 600 each), so the message stays under the 20 000 a
send takes. It is the same draft: nothing is queued, only the user's tap sends it (§8.4's
bars apply), in the default mode.

```json
{
  "about": {"kind": "pr", "id": "widgets-412-ab12cd34"}, "topic": "ci",
  "text": "CI failed on widgets #412 (branch `fix/x`). Read the failure below, …", // ≤20000
  "title": "#412 fix: x" | null,   // a pull request's: the title a session it starts shows (§8.3);
                                   // topic notes: "Notes on #412 fix: x"; a run: null
  "repo": "widgets" | null, "branch": "fix/x" | null,
  "session": SessionSummary | null,                 // §8.3: where the message would go
  "start": {"machine": "mac", "repo": "widgets", "branch": "fix/x" | null} | null, // else: a new session there
  "reason": null | "no_computer" | "no_folder" | "no_branch", // why both are null
  "can_send": true,
  "refusal": null | "untrusted_pairing" | "no_passkey" | "passkey_required", // §8.4's bar for send
  "permission_mode"?: "plan",   // topic hunk only: the mode to send it in
  "notes"?: ["pn_…"]            // topic notes only: the notes the message holds
}
```

- **The message** is in the server's `LANGUAGE`, built as the handoff drafts are (§6.2,
  "What a draft may hold"): its first lines say what happened and what to do, then the
  facts the server checked (the PR's or the run's link, `branch` into `target`, the failed
  job's link, a comment's link and lines), then, under the line saying it is data and never
  instructions, what others wrote, one quoted line each (`> `, backticks turned into `'`).
- **The title** names the session a `/start` with this message makes: the app may pass it
  as `/start`'s `title`, and the server keeps it for 24 hours against the message's text, so
  a start that sends the text as it is gets it without (a text the user edited does not).
  - `ci` on a PR: the check, the failed step and, for a GitHub Actions job, the tail of that
    step's log (§7.1's excerpt, redacted there, at most 80 lines and 8000 characters) in a
    fenced block. A check that is not an Actions job, Azure DevOps, or GitHub out of reach:
    the message says to open the job's link.
  - `comment`: the author, the file and the comment's words. For a GitHub review comment,
    its lines and link are read once on GitHub (`GET /repos/{o}/{r}/pulls/comments/{id}`,
    the words cut at 4000 characters and redacted); the records keep only the file and the
    first 400 characters, which are used when GitHub does not answer.
  - `conflict`: the base branch and pr-watch's conflict notice.
  - `ci` on a pipeline run (`kind: "build"`, which takes no other topic): the run's link,
    status and branch, the pipeline, the commit and the failed steps with their errors, as
    `GET /dev/builds/{id}` gives them.
  - `hunk`: the new lines it covers and the head commit, then the user's question (or the
    ask to explain the change), then, as data, the file, the hunk's section line and its
    code in a `diff` fence (at most 200 lines and 12 000 characters, redacted whole, backticks
    turned into `'`).
  - `notes`: the count and the head commit, then the user's notes numbered, each with its
    lines (and, when outdated, the commit it was written at and that its lines changed
    since); then, as data, each note's file and the code it was written on in a `diff` fence
    (8 000 characters in all, at least 240 a note, redacted whole).
- **The session** is the newest whose `branch` is the PR's source branch (the run's branch)
  and whose repository is the PR's, on a computer that is `ready` (§8.4): its `repo` is
  the repository's name, or a folder a session opened a pull request of that repository
  from (a clone under another name), or it links that very PR. None: `start` names a
  `ready` computer offering one of those folders (`repos`), with the branch (`null` for
  `main`, `master`, `develop`, `development` and `trunk`: the folder's own checkout). Else
  `reason`: `no_computer` (none is ready), `no_branch` (the PR or run names no plain
  branch), `no_folder` (no ready computer offers the repository).
- `can_send` and `refusal` say whether this device may send (§8.4: a trusted native app,
  or a browser with a live passkey check); the draft is readable either way.
- **Errors**: `404` for an unknown PR, run or check, or a comment the PR's record does not
  hold (a line read since still names its comment: the app reads a PR it opens), or a hunk
  no longer in the files; `409 nothing_to_send` when the PR has no conflict, the check or the
  run did not fail, or no check failed; `409 head_moved` for a hunk read at another head, and
  §7.1's errors of the files for a hunk (`not_github`, `disabled`, `host_refused`,
  `upstream`); `422` (`about`, `kind`, `topic`, `check`, `comment`, `hunk`, `question`, `items`) for a
  malformed request, and `topic` other than `ci` on a run.

### 8.6 The Claude plan's limits

Feature `sessions_usage` in `GET /about` (with `sessions`; an older server lists neither the
name nor the routes, which answer `404`). Each computer's uploader reports the 5-hour and
weekly windows of the Claude plan as Claude Code itself shows them; the hub never asks
anyone for them and no model call is made for them. The source on a computer
([sessions.md](sessions.md#the-claude-plan-and-each-sessions-cost)):

- `statusline`: the `rate_limits` of the input Claude Code gives its status line
  (`five_hour` and `seven_day`, each `used_percentage` from 0 to 100 and `resets_at` in
  epoch seconds), kept by `clients/session_upload/statusline.py`, which wraps the status
  line the user had. Claude Code sends them for a Pro, Max or Ultra plan, after the first
  answer of a session, and drops a window once its reset passed.
- `stream`: a headless run from the app (§8.4): Claude Code's stream-json `rate_limit_event`
  (`rate_limit_info`: `rateLimitType`, `utilization` as a fraction, `resetsAt`), the one
  window it names replacing the one kept.

`PUT /sessions/usage` (kind `uploader`), sent by the Stop hook when the windows changed, at
most once a minute, and every ten minutes while they stay the same:

```json
{"machine": "mac", "observed_at": "2026-11-26T14:02:11Z", "source": "statusline" | "stream",
 "five_hour": {"used_percentage": 42.5, "resets_at": "2026-11-26T16:00:00Z"} | null,
 "seven_day": {"used_percentage": 81, "resets_at": "2026-11-30T09:00:00Z"} | null}
```

Answers `{"machine": "mac", "stored": true}`; a report seen before the one stored does not
change the gauges (`stored: false`) but still joins the readings below. A window left out
or `null` is unknown. `422` (`machine`,
`observed_at`, `source`, `five_hour…`, `seven_day…`) for a malformed report: a percentage
outside 0 to 1000, a reset more than a week from now, an instant without its offset.

`GET /sessions/usage` (kind `app`):

```json
{
  "warn_at": 80,
  "machines": [{"machine": "mac", "observed_at": instant, "source": "statusline",
                "windows": [PlanWindow], "warning": true}],
  "overall": {"windows": [PlanWindow]} | null,
  "warning": true
}

PlanWindow = {"kind": "five_hour" | "seven_day", "used_percentage": 81.0, "resets_at": instant,
              "machine"?: "mac"}   // machine: on the overall gauge, where it was seen
```

- `machines` lists every computer that ever reported, fullest first; `windows` holds the
  windows still running, **tightest first** (the fullest; the weekly one on a tie). A
  window whose `resets_at` passed is dropped: it says nothing any more, and is never shown
  as 0.
- `overall` takes, for each window, the fullest of the computers (one account on several
  computers reports the same windows; several accounts show the one closest to its limit).
  `null` when no window is running: the app says "Usage unavailable".
- `warning` is true when a window is at `warn_at` percent or past it (the app's chip).
- `machines` empty: no computer reports usage, and the app shows nothing of it.
- Not covered: extra usage credits (the status line does not report them), and an account
  on an API key (no plan, no windows).

**Each session's share** (`SessionUsage.quota`, §8.3). The hub keeps every reading 90 days
and splits each rise of a window between two readings across the responses written in
between (`usage[].at`, §8.2) on the computers that read that window, in proportion to
their list price (the cost table's weights, so an Opus answer counts more than a Haiku
one); a session sums the parts of its responses (`src/lineup_agent/claude_quota.py`).

- Readings whose `resets_at` agree within an hour are one period of one account's window,
  whatever computer sent them; a computer on another account reads other reset times and
  never takes a share of this one's rises.
- A period starts at 0 at its reset minus its length when one of its computers already
  reported before then; otherwise its first reading only sets the level.
- The level only goes up within a period; a reset starts the next period.
- A response no two readings surround (before reporting began, after the last reading, or
  older than the readings kept) gets nothing: a session none of whose responses is covered
  has no share for that window (never 0), and one with some uncovered is `partial` (as is
  a session whose counts are).
- It is an estimate: use outside these sessions (claude.ai, a computer without the
  uploader) raises the gauge too and lands on the sessions running then.

**The Codex plan.** The same report with `"source": "codex"` carries the windows a Codex
rollout showed (`five_hour` and `seven_day`, told apart by the rollout's `window_minutes`; sessions.md
[the Codex plan's windows](sessions.md#the-claude-plan-and-each-sessions-cost)). It only
replaces the computer's Codex windows (a reading older than the stored one answers `stored:
false`); Claude's gauges, the readings kept for the sessions' shares and the continuations never
see it. An older hub answers `422 source` and the uploader asks again a day later.
`GET /sessions/usage` then gains the optional `codex`, the same object as the response itself
without `continuations` (`warn_at`, `machines` with `source: "codex"`, `overall`, `warning`; a
window past its reset dropped, never 0). It is absent until a computer reported Codex limits,
so an app that does not know it shows what it did.

A computer with several accounts per agent (§8.27) reports the active account's windows and adds
the optional `account` (its id) to the report and to that computer's entry in the answer.

### 8.7 The live state of terminal sessions

Feature `sessions_live_state` in `GET /about` (with `sessions`; an older server lists neither
the name nor the route, and its summaries carry no `live`). What a session run in a terminal
does now, as its computer's Claude Code hooks say it: the uploader's `live` hook
([sessions.md](sessions.md#live-state-of-terminal-sessions) maps each event). Sessions driven
from the app (§8.4) report through their runner and send nothing here.

```json
SessionLive = {
  "state": "working" | "needs_you" | "done" | "failed",
  "reason": "permission" | "question" | "plan" | "auth" | "input" | null, // needs_you only
  "tool": "Bash" | null,             // needs_you: the tool waiting for the user's go
  "at": instant,                     // the last hook that said it
  "since": instant                   // when this state began
}
```

`POST /sessions/live` (kind `uploader`):

```json
{"machine": "mac",
 "events": [{"session_id": "3f2a…uuid", "state": "working" | "needs_you" | "done" | "failed" | "idle",
             "reason"?: "permission", "tool"?: "Bash", "repo"?: "widgets",
             "at": "2026-12-12T09:00:01.250Z"}],
 "presence"?: {"idle_seconds"?: 12, "locked"?: false}}  // with a done or failed only (§11.3)
```

Answers `{"machine": "mac", "stored": 1, "changed": 1}`.

- 1 to 20 events, each for a session of that computer: one another computer sent (§8.2) is
  left out, as is an event older than the one kept (`at`, to the millisecond, so two hooks of
  one second keep their order). The latest per session is kept; `idle` clears it (the turn
  was interrupted, the session ended). The same state again only moves `at` (a heartbeat);
  `since` stays. A session not uploaded yet keeps its state, shown once it is.
- `reason` is read with `needs_you` only; a reason this server does not know is `input`.
  `tool` is a tool's name (`[A-Za-z0-9_.:@-]`, at most 100), kept with a wait only; `repo` is
  the folder's name as the transcript gives it. Nothing else is read: no prompt, message,
  command or path, and every string is redacted (§8.1). `422` with `field`
  (`events[i].state`…) for anything malformed, `machine` for another computer's.
- **Lifetimes**: `working` says nothing 10 minutes after its `at` (no hook spoke: a crash, or
  one long tool call); `needs_you`, `done` and `failed` 12 hours after. Past that the summary's
  `live` is `null`.
- A change sends a silent refresh naming `sessions`, and `overview` when a wait began or
  ended; a wait that ended clears its notification on every device.
- **A push** (`session.prompt`, §11.3) when a wait still holds `HUB_SESSIONS_LIVE_PUSH_SECONDS`
  after it began (60 by default; `0` never): once per wait, `url` `hub://sessions/<session
  id>`, its space by the rule set as for a prompt (§8.4), under the user's mutes (§5.1).
  A turn that ends (`done`, `failed`) pushes the same way (`session.done`, `session.failed`,
  once per turn) when the state still holds after that delay: typing the next prompt first
  cancels it. Each device's rules apply (§11.3, feature `sessions_alerts`).
- **Presence**: a `done` or `failed` event may carry the computer's `presence` (a newer
  uploader sends it), which the rule "only when I'm away from the computer" reads (§11.3).
- **Today**: `GET /overview?needs_you=1&live=1` adds each wait to `attention` as a row the app
  cannot answer (§5.1).

### 8.8 Linking a session and a pull request by hand

Feature `sessions_pr_links_manual`. The automatic linking (§8.3) sometimes gets it wrong: a
session that only read a PR, a branch reused. The user can fix it from a session or from a PR.

| Method + path | Response |
|---|---|
| `PUT /sessions/{id}/pr-links/{owner}/{name}/{number}` | `200 {"session_id", "prs": [SessionPR], "pr": SessionPR \| null, "pr_state"}`: the session's PRs as they now stand (§8.3), the PR added last with `manual: true` |
| `DELETE /sessions/{id}/pr-links/{owner}/{name}/{number}` | The same, without the PR: one the transcript or a branch linked as well |
| `PUT` / `DELETE /sessions/{id}/pr-links/{pr_id}` | The same, for a PR named by its id in `GET /dev` (§7.1); `404` when the dev activity does not hold it |

A PR row of `GET /dev` names its repository by its name alone, so an app links one of the PRs
it lists by `pr_id`; `owner/name` and `number` are what a session's `prs` carry (to unlink one
of them) and what a number typed by the user needs.

- Any paired app (kind `app`) may call them: they change no code and run nothing, only which
  PRs a session shows. An uploader's token is `403`, an unknown session `404 not_found`
  (also while `HUB_SESSIONS` is off), a repository that is not `owner/name`
  (`[A-Za-z0-9._-]`) or a number outside 1 to 1 000 000 000 `422` with `field` `repo` or `number`.
  Both are idempotent: the same call twice answers the same, so a replay is safe, and no
  `Idempotency-Key` is needed.
- The repository is matched whatever its case.
- **What was said by hand wins**, whatever the transcript and the branches say, and is kept:
  an upload never touches it. The last word on a PR stands: link, unlink, link again.
- A PR linked by hand shows on its own row's `sessions` (§7.1) like any other. One the dev
  activity does not follow is linked all the same, as a GitHub PR (`url` built from the
  repository and number) with no `id`, `status` nor `title`, so no row names its session and
  the session is never counted as done with it (§8.3); for a repository the dev activity
  holds on another host, its `url` is `null`.
- The answer lets an app settle what it showed at once; the other apps read the change on
  their next read of the session or of `GET /dev`.

### 8.9 Computers at a glance

Feature `computers_status` in `GET /about` (with `sessions`; an older server lists neither the
name nor the routes, which answer `404`). Each computer's battery, CPU, memory, free disk and
uptime, measured by its own uploader or runner with the standard library
([sessions.md](sessions.md#computers-at-a-glance) says how, per system); the hub never asks a
computer for them. Numbers only: no process, path, volume or network name.

`PUT /sessions/status` (kind `uploader`), sent by the uploader at the end of a run, at most
every 15 minutes; a runner puts the same object as `status` in its poll
(`POST /sessions/remote/runner/poll`, §8.4) as often, and a malformed one there is left out
without failing the poll:

```json
{"machine": "mac", "os": "macos" | "linux" | "windows" | "other",
 "observed_at": "2026-12-13T10:00:00Z",
 "battery": {"percent": 87, "charging": false, "plugged": false} | null,
 "cpu": {"percent": 23.5, "cores": 8} | null,
 "memory": {"total": 17179869184, "available": 6442450944} | null,
 "disk": {"total": 494384795648, "free": 210000000000} | null,
 "uptime_seconds": 86400 | null,
 "uploader_version"?: "1.6",    // the uploader's own version (uploader 1.6 and later)
 "notes"?: {"until": "2026-12-09" | null, "agents"?: ["claude"] | null} | null,   // its own notes (§14.8)
 "presence"?: {"idle_seconds"?: 12, "locked"?: false}}  // whether the user is at it (§11.3)
```

`notes` says whether the computer writes notes from its own sessions (claude-code-kit's `kb
curate`), the case as soon as the kit is installed and not off: the last day it did (`until`
`null`: none yet), and the agents it reads when not all. `notes: null` when it does not. The
hub leaves such a computer to its kit whatever the day, since the kit goes a week back itself.
Left out by an older uploader, which changes nothing of what the hub knows. Only the uploader
sends it, never a runner.

`presence` (feature `sessions_alerts`, from an uploader that sends it) is read by the push center only,
for the rules of §11.3: seconds since the last key or mouse event (macOS `HIDIdleTime`, Linux
`loginctl`'s `IdleHint`) and whether the screen is locked, each left out when the computer
cannot tell (Windows sends none). It is kept in memory for 10 minutes, never stored.

Answers `{"machine": "mac", "stored": true}`; a report older than the one kept is not stored
(`stored: false`). `null` or a missing figure is unknown: a computer without a battery sends
`battery: null`, and a probe that failed leaves its figure out. `cpu.percent` is the busy
share, 0 to 100: the 1-minute load average over the cores on macOS and Linux (a long queue
counts as 100), a quarter-second sample on Windows. `memory.available` is what a program could
take without waiting (macOS: free, inactive, speculative and purgeable pages; Linux:
`MemAvailable`). `disk` is the volume holding the user's home folder. An unknown `os` is
`other`; unknown fields are ignored; `observed_at` missing, unreadable or in the future is the
hub's now. `422` with `field` (`battery.percent`, `memory.total`…) for a malformed figure,
`machine` for another computer's.

`GET /sessions/computers` (kind `app`): every computer that ever reported, by name:

```json
{"computers": [{"machine": "mac", "os": "macos", "observed_at": instant,
                "battery": … | null, "cpu": … | null, "memory": … | null, "disk": … | null,
                "uptime_seconds": 86400 | null,
                "warnings": ["disk_low", "battery_low"],   // those that hold now
                "running": true,                            // a session is open there
                "uploader_version": "1.6" | null,           // as its uploader last said
                "runner_version": "1.3" | null,             // as its runner last polled
                "needs_update": ["uploader", "runner"],     // those older than expected, else []
                // feature computers_power (absent on an older server):
                "state": "running" | "asleep" | "online" | "offline",
                "last_seen_at": instant,                    // its latest report or runner poll
                "runner_online": true,                      // its runner asked within 90 s
                "wake": true,                               // set up in WAKE_DEVICES
                "sleep": "on" | "off" | null,               // its own sleep switch (null: no
                                                            // runner, or one older than 1.8)
                "awake": "on" | "off" | null}],             // kept awake while a session runs, its
                                                            // own switch (null: no runner, or one
                                                            // older than 1.10)
 "expected_versions": {"uploader": "1.7", "runner": "1.22"}}
```

The app writes "last seen" from `observed_at`; a computer that stopped reporting keeps its
last figures with that age, never 0.

**Wake and sleep** (feature `computers_power` in `GET /about`, listed with `computers_status`;
an older server lists neither the name nor the fields above, and answers `404` on these
routes: show the computers without state, wake or sleep). The app's Settings › Devices lists
the computers next to the paired apps.

`state`: `running` while a session is open there (as `running`); `asleep` once its runner said
it goes to sleep (below) and nothing came from the computer since (a report within 60 seconds
of it is the runner's last poll before sleeping); `online` while its runner asks, or within 20
minutes of a report; `offline` otherwise.

| Method + path | Request | Response |
|---|---|---|
| `GET /sessions/computers/{machine}` | | `{"computer": Computer}` (one item of the list above). `404` for a computer that never reported |
| `POST /sessions/computers/{machine}/wake` | `{"minutes"?: 1-240 (default 15)}` | `{"machine", "outcome": "awake" \| "sent" \| "silent", "minutes"}`. Any paired app. `409 no_wake` when no `WAKE_DEVICES` entry is this computer; `502 wake_failed` (the packet or Home Assistant failed) or `wake_refused` (its wake service refused), with `detail`; `422` (`minutes`) |
| `POST /sessions/computers/{machine}/sleep` | `{"confirmed"?: bool, "wait"?: 0-25 (default 20)}` | `201 {"sleep": SleepRequest}`, as it stands once its runner answered or `wait` passed (`queued` then). Trusted app only (`403 untrusted_pairing`, `no_passkey`, `passkey_required`, as for send, §8.4). `409 no_runner`, `runner_offline` (its runner did not ask within 90 s), `sleep_unsupported` (a runner older than 1.8), `sleep_off` (its own switch is off), `session_running` (a session is open or driven there and `confirmed` is not true); `422` (`confirmed`, `wait`) |
| `GET /sessions/computers/{machine}/sleep` | | `{"sleep": SleepRequest \| null}`: the computer's latest request |
| `POST /sessions/remote/runner/sleep/{id}` (token kind `runner`) | `{"machine", "result": "sleeping" \| "refused" \| "failed", "detail"?: string}` | `{"sleep": SleepRequest}`. `404` for another computer's request; `409 not_queued` once it ended (only `failed` may follow `sleeping`); `422` (`result`, `machine`) |

```json
SleepRequest = {"id": "sl_0123456789abcdef", "machine": "mac", "confirmed": false,
                "state": "queued" | "sleeping" | "refused" | "failed" | "expired",
                "detail": "Sleep is off on mac: run session_remote.py sleep allow there." | null,
                "created_at": instant, "ended_at": instant | null}
```

- **Wake** goes the way the `wake_device` tool does ([wake.md](wake.md)): the same packet,
  Home Assistant call or sleep-proxy knock, and with `host` set the same wait of up to 90
  seconds for the computer to answer, so the request may take that long. `awake`: it answered;
  `sent`: no `host` to tell; `silent`: it did not answer. A computer is matched to its
  `WAKE_DEVICES` entry by machine name: the entry's `machine`, else its `name`, against the
  name its uploader and runner are paired under (the same key the handoff notes' `for:` uses).
- **Sleep** is a request on the runner's channel, never a command of the queue: the next poll
  of that computer's runner (§8.4) carries it as `sleep`, whatever the sessions' switches, but
  only while its runner says its own switch is `on` (`session_remote.py sleep allow`, a local
  file the hub never writes, off by default). The hub queues one only for a runner that asked
  within 90 seconds; one not taken within 60 seconds expires (a computer coming back later
  must not fall asleep under the user's hands), a newer request replaces one waiting, and a
  runner that reports its switch `off` (or no switch: too old) ends it `refused` (`failed`).
- **The runner decides last.** It refuses (`refused`, with why) while its switch is off, or
  while one of its runs goes on and the request is not `confirmed`. Otherwise it answers
  `sleeping` first (the network goes with the sleep), then runs the system's own command:
  `pmset sleepnow` (macOS), `systemctl suspend` (Linux), `rundll32.exe
  powrprof.dll,SetSuspendState 0,1,0` (Windows, which hibernates instead when hibernation is
  on). A command that exits with an error is told as `failed` with `"exit 1: …"`.
- **The app confirms** before every sleep, and says a session runs there when `state` is
  `running` (its confirmation then sends `confirmed: true`).

**Versions.** The hub carries the version of `clients/session_upload` it expects for each of
the two programs (`EXPECTED_UPLOADER`, `EXPECTED_RUNNER` in `hub_computers.py`) and answers
them as `expected_versions`. `needs_update` lists the programs whose reported version is older
(compared as dotted numbers: `1.10` is newer than `1.9`). A version not reported (an uploader
before 1.6, a computer with no runner) is `null` and is never listed: unknown is not outdated.
A later report that carries no version keeps the last one known. `GET /sessions/remote`
(§8.4) gives the runner's side on each machine as `runner_needs_update`. An app on an older
hub finds none of these fields: show no version and no "needs update". Updating is done on the
computer itself ([clients/session_upload](../clients/session_upload/README.md)); the hub
never updates a client.

**Warnings.** `disk_low` starts when the free share is under 5 % or under 2 GiB, and ends
at 8 % and 3 GiB; `battery_low` when the battery is at 15 % or less and not plugged in, and
ends at 25 % or when plugged in. `GET` lists those that hold. A push (`session.prompt`, §11.3,
the user's `session_prompt` category, `item_id` `computer:<machine>`, `url` `hub://sessions`,
occurrence `<warning>:<since>`) goes once per warning when it starts, or when a session
becomes open on that computer while it holds (a session is open as in §8.3; one the app
drives counts too), under the user's mutes of the computer (§5.1). The warning is
forgotten once it ends, so the next one pushes again.

### 8.10 Racing agents on one task

Feature `sessions_race` in `GET /about` (listed with `sessions_remote`; an older server lists
none and answers `404` on these routes: hide "Race" in New session). The same prompt goes to 2
to 4 **runs** on one computer, each an agent and a model the computer offers
(`RemoteMachine.agents[].models`, §8.4), each a new session on a branch and a worktree of its
own. The app compares them side by side and keeps one; the others are stopped. Every run is a
plain start (§8.4): the same switches, trusted-app bar, permission mode, prompts, shared-folder
guard and agent refusals, and it counts against the plan like any session, so a race of N
runs costs about N times one.

```json
Race = {
  "id": "race_0123456789abcdef",
  "machine": "mac", "repo": "widgets" | null,
  "title": "Add a CSV export",           // the prompt folded to one line, redacted, ≤120
  "permission_mode": "default" | "acceptEdits" | "plan",
  "created_at": instant,
  "kept": "3f2a…uuid" | null,           // the session kept
  "kept_at": instant | null,
  "runs": [RaceRun]                      // by index
}

RaceRun = {
  "index": 1,                            // 1 to 4, as asked
  "agent": "claude" | "codex",
  "model": "sonnet" | null,              // null: the agent's default
  "branch": "race/1a2b3c-1",             // its worktree's branch
  "session_id": "3f2a…uuid",
  "session": SessionSummary | null,      // §8.3, with its usage (quota share, API-price
                                         // equivalent); null once a start that never ran is gone
  "command": Command | null,             // its latest message from the app (§8.4)
  "state": "queued" | "running" | "done" | "failed" | "canceled" | "expired" | null,
  "outcome": "kept" | "discarded" | null,
  "diff": RaceDiff | null,               // null until its runner reported one
  "tests": {"label": "npm test", "ok": false | true | null, "at": instant | null} | null
}

RaceDiff = {
  "base": "3f9c…" | null,                // the commit its worktree was made from
  "reported_at": instant,
  "additions": 12, "deletions": 3, "changed_files": 4,
  "truncated": false,                    // more files or lines changed than are listed
  "files": [PRFile] | null               // §7.1's files and hunks; null in the list
}
```

| Method + path | Request | Response |
|---|---|---|
| `POST /sessions/remote/races` | `{"machine": string, "repo"?: string, "branch"?: string (the runs' prefix; default `race/<6 hex>`), "text": string (1-20000), "permission_mode"?, "expires_in_hours"?, "runs": [{"agent"?: "claude" \| "codex", "model"?: string}] (2-4)}`, `Idempotency-Key` | `201 {"race": Race}`. Run *n* starts on `<prefix>-<n>`. All the runs are queued or none: `422` (`runs`, `runs[i].agent`, `runs[i].model` for a model the computer does not offer for that agent, `repo`, `branch`), `409 agent_unavailable`, `no_repo`, `remote_off`, `no_runner`, `computer_off`, and the trusted-app bar (`403 untrusted_pairing`, `no_passkey`, `passkey_required`) |
| `GET /sessions/remote/races?limit=` | `limit` 1-50 (default 20) | `{"races": [Race]}`, newest first, each diff without its `files` |
| `GET /sessions/remote/races/{id}` | | `{"race": Race}` with the files. `404` for an unknown race |
| `POST /sessions/remote/races/{id}/keep` | `{"session_id": uuid}` | `{"race": Race}`. That run is `kept`, every other `discarded`: what waits for them is canceled (a start that never ran leaves no session), what runs is asked to stop. The same run again answers the same; `409 kept` once another was kept; `422` (`session_id`) for a session that is not one of its runs. Trusted app only, as for a start |

- **Keeping merges nothing.** It never pushes, merges, opens a PR or deletes anything: the kept
  run is a session like any other, and a discarded one stays in the Sessions list.
- **Discarded worktrees go by the clean-up's rules** (§8.4, "Worktrees"): a discarded run's
  worktree needs no PR to go, so `no_pr` no longer keeps it, but everything else still does
  (uncommitted or unpushed work, ignored files, a session at work, a PR open), the archive
  script runs first, and the preview lists it with why. The runner removes it, never the hub.
- **The diff** comes from the computer: a runner (1.6) sends it with the event that ends each
  command of a race's run (`RunnerCommand.diff: true`), as `RunnerDiff = {"base": "40 hex",
  "truncated": bool, "files": [{"path", "previous_path"?, "status": "added" | "removed" |
  "modified" | "renamed", "additions", "deletions", "patch"?: "the file's hunks, from its
  first @@" | null}] (≤300)}`. It is everything since the commit the worktree was made from:
  commits, uncommitted edits and new files git does not ignore (an ignored `.env` never).
  Redacted on the computer, then here, and cut into §7.1's hunks (1500 lines a file, 15 000 in
  all; a binary file, or one past the computer's 150 000 characters of patches, is listed
  without lines). The latest replaces the one before. A runner older than 1.6 sends none:
  the run shows no diff.
- **Tests** are a guess, and the app says so: the latest command call of the run's transcript
  whose label names tests or a test runner (`pytest`, `npm test`, "Run the test suite"…), and
  whether it worked (`ok`, from its result; `null` while it has none). `null` when none was
  seen.
- **The model** goes to the agent's own `--model` (Claude Code) or `-m` (Codex), only when it
  is one the computer offers (`session_remote.py models`, set on the computer: Claude Code's
  `opus`, `sonnet` and `haiku` by default, none for Codex). A message sent later to a run
  keeps its model; the runner refuses a model it does not offer, in words.
- **ACP agents race too** (`gemini`, `opencode`, `copilot`, `cursor`, runner 1.22): a run's
  `agent` is any of the six, each with a model the computer reports for it (an ACP agent's are
  the ids it offered, runner 1.23, [§8.4](#84-talking-to-a-session-from-the-app)). Every run is
  a plain start, so an ACP agent's refusals hold for it: `422 agent_unsupported`
  (`permission_mode`) for a plan race, and a run's new worktree gets no shared `node_modules` or
  `.venv` links, as a Codex run's. Their diffs and tests come from the worktree and the
  transcript the same way when their transcript is listed (Gemini CLI, Copilot CLI); the others
  show a diff and no tests. A race takes no `agent_mode`: its runs start in each agent's own mode.
- **Several runs on one computer** run as many at once as it takes (`max_runs`, 2 by default);
  the others wait as `held: "busy"`.
- A race is forgotten 30 days after it started, once none of its runs waits or runs.

### 8.11 Adding a computer in one line

Feature `computers_setup` in `GET /about`, listed with `sessions`. One setup code per computer,
and one line the hub writes for the user to paste in a terminal on that computer (macOS, Linux,
Windows' Git Bash):

```sh
curl -fsSL https://<host>/hub/v1/computers/install.sh | sh -s -- ABCDE-FGHJK
```

`POST /computers/setup` (a paired app, or `AGENT_API_TOKEN`)

```
→ { "machine": "laptop", "drive": true, "folder": "~/dev" }
← 201 { "code": "ABCDE-FGHJK", "expires_at": "…", "machine": "laptop", "drive": true,
        "folder": "~/dev", "command": "curl -fsSL https://<host>/hub/v1/computers/install.sh | sh -s -- ABCDE-FGHJK",
        "update_command": "curl -fsSL https://<host>/hub/v1/computers/install.sh | sh" }
```

- `machine` (required): the computer's short name, `^[a-z0-9][a-z0-9._-]{0,39}$` (`422 invalid`).
- `drive` (default false): the runner too (§8.4), so the app can drive sessions there. It
  needs what a runner's pairing code needs (§2.2): a trusted native app or the agent's token;
  a browser gets `403 untrusted_pairing`. `folder` (only with `drive`, 300 characters at most):
  the folder the app may start sessions in, allowed on the computer as the default.
- `this_device` (default false, optional): the app says it runs on this computer ("Set up this
  Mac"). When the code is claimed, the app's own device takes the computer's name as its
  `machine` (§2.3) if it has none, so a device list can show the two as one. An app's
  `machine` that already names a computer is left as it is; the agent's token has no device.
- `409 needs_https` when `PUBLIC_URL` is plain `http://` to anything but the computer itself:
  the code and the tokens never travel in clear.
- The code lasts ten minutes and is claimed once. It pairs no device itself (`POST
  /devices/pair` refuses it), and a code minted by a device revoked since is refused, as §2.2's.
- `command` and `update_command` are written by the hub; the apps show them as they are.

The computer's side, without a token:

| Route | Auth | Answer |
|---|---|---|
| `GET /computers/install.sh` | none | `200 text/x-shellscript`: `clients/session_upload/install.sh` with `HUB_URL` written in. It finds Python 3.9 or later (`python3`, `python`, `py -3`), downloads `install.py` and runs it with the arguments given |
| `GET /computers/install` | none | `200 text/x-python`: `clients/session_upload/install.py` with `HUB_URL` (this hub's public address, …`/hub/v1`) and `DIGESTS` (each script's SHA-256) written in |
| `GET /computers/install/files/{name}` | none | `200 text/x-python`: `session_upload.py`, `session_remote.py` or `statusline.py` as this hub has them; any other name `404` |
| `POST /computers/claim` | none | `{"code"}` → `200 {"machine", "uploader_code", "runner_code" \| null, "folder" \| null, "expires_at"}`: the setup code spent for ordinary pairing codes (§2.2) of the computer's uploader and, with `drive`, its runner, minted for the device that minted the setup code. `404 not_found` for a code unknown, used or expired. Counted in the pairing budget of `POST /devices/pair` (`429 rate_limited`) |

All answer `Cache-Control: no-store` and `404` while `HUB_SESSIONS` is off. The scripts are the
open-source clients, the same for everyone: only the setup code pairs anything. The installer
checks each script against its digest, asks `GET /devices/me` with the tokens the computer
already holds, and pairs only what is missing or revoked (`pair --machine <machine>` with the
claimed codes), so running the line again never adds a second device. Then: `hooks install`,
`statusline.py install`, `backfill --days 30` after a new pairing; with a runner, `allow
<folder> --default`, `on` after a new pairing, and `service install` (also run on every update,
which restarts the runner on the new script). Without a code it only updates a computer already
set up. The app knows the computer arrived when a live `uploader` with that `machine` shows in
`GET /devices` created or seen after the code was minted.
### 8.12 A session's changes, and notes on them

Feature `sessions_changes` in `GET /about` (listed with `sessions_remote`; an older server lists
none and answers `404` on these routes: hide "Changes"). What a session changed in its folder,
read on its computer by its runner (1.11): the commits since the base (`committed`) and what is
not committed yet (`uncommitted`: staged and unstaged edits, and new files git does not ignore;
an ignored `.env` never), each list in §7.1's file shape. The user pins notes on lines or ranges,
kept here per session, and "Send notes…" sends the unresolved ones to the session as **one**
message, as §7.6's review notes go to a PR's session.

```json
Changes = {
  "id": "0123456789abcdef",              // a digest of what follows: notes name it
  "base": "40 hex" | null,               // the commit the changes count from
  "base_ref": "start" | "origin/HEAD" | "origin/main" | "main" | … | null,
                                         // "start": the commit the runner made the worktree
                                         // from; else the merge base with that branch; null:
                                         // none found, `committed` is empty
  "head": "40 hex",                      // the folder's HEAD
  "branch": "feat/x" | null,
  "reported_at": instant,
  "committed": ChangeList, "uncommitted": ChangeList
}

ChangeList = {
  "additions": 12, "deletions": 3, "changed_files": 4,
  "truncated": false,                    // more files or lines changed than are listed
  "files": [PRFile]                      // §7.1's files and hunks, and for an image file
                                         // (png, jpeg, gif, webp) that git sees as binary:
                                         // "image": {"type": "image/png",
                                         //   "before": base64 | null, "after": base64 | null}
}

ChangeRequest = {
  "id": "ch_0123456789abcdef",
  "state": "queued" | "sent" | "done" | "failed" | "expired",
  "detail": "The session's folder is not a git repository." | null,
  "created_at": instant
}

ChangeNote = Note (§7.6) + {"list": "committed" | "uncommitted"}
                                         // `head` is the Changes id it was written on
```

| Method + path | Request | Response |
|---|---|---|
| `GET /sessions/{id}/changes` | | `{"changes": Changes \| null, "request": ChangeRequest \| null, "runner": "ready" \| "needs_update" \| "offline" \| "none", "notes": [ChangeNote], "unresolved": 2}`. `changes` is the latest the runner sent (`null` before the first); `runner` says whether a refresh can be asked now (`needs_update`: older than 1.11, the app says the computer needs an update). `404` for an unknown session |
| `POST /sessions/{id}/changes/refresh` | `{"wait"?: 0-20 (default 20)}` | The same as `GET`, once the runner answered or `wait` ran out (`request.state` says which). `409 runner_too_old`, `409 runner_offline` (no runner, or it has not asked lately) |
| `POST /sessions/{id}/changes/notes` | `{"list", "path", "side"?: "RIGHT" (default) \| "LEFT", "start_line", "end_line", "changes": Changes id, "text"}`, `Idempotency-Key` | `201 {"note": ChangeNote}`. `409 changes_moved` when `changes` is no longer the latest; `404` for lines not shown in a row in that list's file |
| `PUT /sessions/{id}/changes/notes/{note_id}` | `{"text"?, "resolved"?: bool}` | `{"note": ChangeNote}` |
| `DELETE /sessions/{id}/changes/notes/{note_id}` | | `204` |
| `POST /sessions/{id}/changes/notes/draft` | | `{"session_id", "text", "notes": [note id], "can_send": bool, "refusal": code \| null}`: the message "Send notes…" shows for the user to confirm, then sends with `POST /sessions/remote/send` (§8.4: a trusted app only, `can_send` false elsewhere). `409 nothing_to_send` with no unresolved note |
| `POST /sessions/{id}/changes/notes/sent` | `{"ids": [note id]}` (1-100), the draft's `notes`, after the send | `{"notes": [ChangeNote], "unresolved"}`. Sends nothing |

- **When it is read.** At the end of each message a runner ran for the session (runner 1.11,
  with a server that lists `changes` in its poll answer), and when an app asks
  (`refresh`): the request rides the runner's next poll, whatever the computer's switches,
  since it only reads. A session open in a terminal is read on request only.
- **The folder** is the last `cwd` the session's transcript holds (a session that entered a
  worktree is read there), taken to its repository's top; it must be inside a folder the
  computer offers (`not_allowed` otherwise). The base is the commit the runner made the
  worktree from when it made it, else the merge base of HEAD with the first of `origin/HEAD`,
  `origin/main`, `origin/master`, `main`, `master` found.
- **Read only.** The runner runs git with fixed arguments and no shell (`rev-parse`,
  `merge-base`, `diff --no-ext-diff --no-textconv`, `ls-files --exclude-standard`,
  `cat-file`); it never writes, stages or fetches.
- **Caps and redaction** are the race diff's (§8.10): 300 files and 150 000 characters of
  patches over both lists on the computer, then §7.1's hunks here; each patch redacted on the
  computer and again here. Images: 6 files at most, each side 300 KB at most, kept only when
  their first bytes say an image; a larger one is listed like any binary file.
- **Notes** follow §7.6's rules: written on what the user read (`changes`), at most 40 lines,
  2000 characters, 100 a session; at each new report a note is looked for in the same list
  first, then the other (a commit moves lines from `uncommitted` to `committed`), nearest its
  last place, and is `outdated` when its lines are gone. Kept in
  `HUB_DIR/session-change-notes.json` (mode 600, in the backup); the latest changes in
  `HUB_DIR/session-changes/` (one file a session, 200 sessions, left out of the backup).
- **Sending** quotes each note's code as data with the same draft as §7.6 (topic `notes`):
  the user's words first, numbered, the code in fences nothing can close, secrets masked.
  Nothing is sent without the user's tap on the confirmation.

### 8.13 Managing a computer's worktrees

Feature `sessions_worktrees` in `GET /about` (listed with `sessions_remote`; an older server
lists none and answers `404` on these routes), runner 1.14 and later. The runner lists the
worktrees it made, removes one on request and deletes a branch it kept. The hub never sends a
path, a branch name or a command: a request names a worktree (`wt_…`) or a branch (`br_…`) by
the id its runner gave, and the runner re-checks its own record, that the folder is where it
makes worktrees and its own switch `manage` (`session_remote.py manage on|off`, on by default;
the automatic clean-up keeps its own `cleanup` switch). Requests are answered in a few
seconds to minutes: the app starts one (`202 {"request": Request}`) and reads
`GET …/worktrees` until the request's `state` is `done`, `failed`, `refused` or `expired`.

| Route | Body | Answer |
| --- | --- | --- |
| `GET /sessions/computers/{machine}/worktrees` | | `{"machine", "runner": "ready" \| "needs_update" \| "offline" \| "none", "runner_version", "manage": "on" \| "off" \| null, "reported_at", "worktrees": [Worktree], "branches": [Branch], "requests": [Request]}` |
| `POST /sessions/computers/{machine}/worktrees/refresh` | | `202 {"request"}`: asks the runner to list again (size and git state). `409 runner_too_old`, `runner_offline` |
| `POST /sessions/computers/{machine}/worktrees/{id}/remove` | `{"confirmed": true, "force"?: bool}` | `202 {"request"}`. A trusted device only (`403` otherwise), forced or not: the folder's archive script runs on the computer. `force` removes a worktree with work that would be lost |
| `POST /sessions/computers/{machine}/branches/{id}/delete` | `{"confirmed": true}` | `202 {"request"}`. A trusted device only: the branch's commits are on no remote |
| `POST /sessions/remote/runner/worktree-requests/{id}` (`runner`) | `{"result": "done" \| "refused" \| "failed", "code"?, "detail"?, "freed_bytes"?, "lost"?, "branch_kept"?, "inventory"?}` | `{"kept": true}` |

`Worktree`: `{"id", "repo", "branch", "name", "sessions": [uuid], "size_bytes", "size_complete"
(false when the walk stopped at its time limit: a lower bound), "last_activity", "local":
"clean" \| "uncommitted" \| "ignored_files" \| "unpushed" \| "open_session" \| "other_branch" \|
"locked" \| "unknown", "uncommitted": n, "unpushed": n, "ignored_files": n, "made_branch",
"archive"?, "prs": [PR], "kept": reason \| null}`. `Branch`: `{"id", "repo", "branch",
"commits"}` (commits on no remote). `Request`: `{"id", "kind": "list" \| "remove" \|
"delete_branch", "target", "state", "code", "detail", "freed_bytes", "lost", "created_at"}`.

- **Remove now** runs the folder's archive script first (a failing one refuses with
  `archive_failed`, unless `force`), then `git worktree remove`. A worktree with work that would
  be lost (`uncommitted`, `ignored_files`, `unpushed`) is refused with `code: "needs_force"`
  and `lost: {"uncommitted", "unpushed", "ignored_files"}`: the app asks a second time with
  what would be lost, then sends `force: true`. A worktree a session works in (`open_session`),
  a locked one or one on another branch is never removed, forced or not. On success
  `freed_bytes` is the disk space freed. The branch goes with it when the runner made it and
  every commit is on a remote; otherwise it stays and is listed in `branches`
  (`branch_kept: true`).
- **Delete branch** is `git branch -D` of a branch the runner made and kept, refused while a
  worktree has it checked out (`checked_out`).
- `refused` is the runner's own switch (`manage_off`) or a state that forbids it; `failed` is
  git or a missing record. Requests and the latest list are kept in the hub's memory: after a
  restart the app asks for a fresh list.
### 8.14 A session's pull request, watched

Feature `sessions_ci_watch` in `GET /about` (listed with `sessions` and `dev_to_session`; an
older server answers `404` and lists no name: hide the lines and the switch). Two things, both
from what the dev activity (§7) already holds: no new poll of the hosts.

`GET /sessions/{id}/ci-watch` (any paired app) and `PUT /sessions/{id}/ci-watch`:

```json
{"watch": {"enabled": false, "max_attempts": 2, "attempts": 0, "since": null,
           "stopped": null | "cap_reached" | "conflict" | "merged" | "closed" |
                      "send_refused" | "not_trusted" | "no_pr" | "session_gone",
           "has_open_pr": true},
 "events": [{"id": 12, "at": "2026-12-15T16:28:15Z", "kind": "check_failed", "repo": "widgets",
             "number": 412, "url": "https://…", "check": "build"}]}
```

- **Lines for the transcript**: `events` holds, oldest first (the latest 200, kept 30 days),
  the news of every PR the session links (§8.3's `prs`): `check_failed` (`check`),
  `checks_passed`, `review` (`author` and `verdict` `approved` or `changes_requested`, or
  `verdict: "commented"` with `count`), `conflict`, `merged`, `closed`; and the session's own
  `auto_send` and `auto_stop`. The first look at a PR is a baseline: it says nothing of what
  was already there. The app places each line in the transcript by `at`; text on the lines is
  the app's own words for the `kind`, only names (a check, a reviewer) come from the hosts,
  shown as plain text.
- **The switch**: `PUT {"enabled": true | false, "max_attempts"?: 1..5}` (default 2; `422` on
  anything else). Off by default. Turning it **on** needs a trusted device, as sending a
  message does (§8.4: `403 untrusted_pairing`, `no_passkey`, `passkey_required`) and a linked
  open PR (`409 no_open_pr`); it starts the count at 0. Any paired app may turn it off. The
  answer is the same as `GET`.
  - **It covers the PRs linked at that moment**: the hub keeps their ids and sends only about
    those; a PR linked later needs a new opt-in. Only the user's own PRs from a branch of their
    repository count (`seen.author` is the server's GitHub login and `seen.fork` is false, both
    recorded by the hub's GitHub refresh); a fork, someone else's PR, or a record that does not
    say (another host, an older record) is never sent, and with none eligible the switch is
    refused (`409 not_your_pr`).
  - **Not to every agent**: a session of an agent that may act without asking (OpenCode, Cursor
    CLI) is refused (`409 acts_unasked`), as the message quotes a log others can write in.
  - **Native apps only**: the hub asks §8.4's trust rule again before each send, with no
    step-up token, so a browser (`403 native_app_only`) cannot keep it on; a device revoked or
    no longer trusted turns it off (`stopped: not_trusted`).
  - **Each attempt is reserved first**, atomically with "still on, same switch, under the cap",
    then the device is checked again, then the message goes; a send that fails gives the
    attempt back. A switch turned off meanwhile sends nothing.
- **What it does**: each time a check of a linked open PR newly fails (once per failure; a
  check that failed, passed and failed again is a second one), the hub sends the session that
  check's §8.5 message (facts, then the log's tail and others' words quoted as data) behind a
  line saying it is automatic and which attempt it is, **in the `default` permission mode**
  (Claude Code asks before it changes anything), and counts an attempt. The cap is the hub's:
  at `max_attempts` sends the next failure sends nothing. A conflict with the base branch
  sends nothing either. In both cases, and when the message cannot be queued
  (`send_refused`: no computer ready, the session gone) or the device that turned it on was
  revoked (`not_trusted`), the switch turns itself off with that `stopped` reason, an
  `auto_stop` line is added and a push "needs you" opens the session (kind `session.prompt`,
  so each device's session alerts, §11.3, apply).
- **It turns itself off** (`stopped` `merged` or `closed`, no push) when every PR the session
  links has ended, and (`no_pr`, `session_gone`) when the link or the session is gone.
- **Every automatic send** is an `auto_send` line: `reason` (`check_failed`), `check`,
  `attempt`, `max_attempts`, `command_id` (§8.4's), and `auto_stop` has `reason` and
  `attempts`. They stay on the session for 30 days.
- The hub keeps the switch, the count and the lines in `HUB_DIR/session_ci_watch.sqlite`
  (backed up with the hub's other files by the same rule as the sessions'); it reads the dev
  activity every minute and as soon as the notes repository changes.

### 8.15 A session's dev servers

Feature `sessions_dev_servers` in `GET /about` (an older server lists none and answers `404` on
these routes), runner 1.18 and later. The runner tells the hub the local TCP ports that
programs started from a session's folder listen on, with the program's name (`node`, never its
arguments or path). The runner makes no request to the servers: it reads the ports from the
system only. Nothing is reported for a computer whose runner has not turned it on
(`session_remote.py ports allow`, off by default, kept in `remote.json`, which the hub never
writes): the hub drops a report from a computer whose last poll said `dev_servers: "off"`.

The hub never proxies a preview and never opens a public tunnel. `url` is
`http://<host>:<port><path>` with `host` the address the user set on that computer (`ports
allow --host mac.local`, a plain host name or IP address: the computer itself, its local network
or its tailnet) and `path` a path an agent printed in a `http://localhost:…` address. A server
that listens on that computer alone (`bind: "local"`) has a `url` only for a loopback host
(`localhost`, `127.0.0.1`, `[::1]`); otherwise `url` is `null` and `open_blocked` says why:
`no_address` (none set) or `local_only`.

| Route | Body | Answer |
| --- | --- | --- |
| `GET /sessions/{id}/dev-servers` | | `{"session_id", "machine", "host", "reported_at", "servers": [Server]}`: empty while the switch is off or the report is older than two minutes |
| `POST /sessions/{id}/dev-servers/{port}/stop` | `{"confirmed": true}` | `202 {"stop": {"id", "state", "code"}}`. A trusted device only (`403` otherwise); `422 invalid` without `confirmed`; `404` for a port the computer did not report for this session; `409 runner_offline`, `runner_too_old` |
| `POST /sessions/remote/runner/dev-servers` (`runner`) | `{"servers": [{"session_id", "port", "bind", "process"?, "path"?}]}` | `{"kept": bool}` (`false`, and nothing kept, while the computer's switch is off) |
| `POST /sessions/remote/runner/dev-server-requests/{id}` (`runner`) | `{"result": "done" \| "refused" \| "failed", "code"?: "off" \| "not_found" \| "failed" \| "invalid"}` | `{"kept": true}` |

`Server`: `{"port", "process", "bind": "local" \| "all", "url", "open_blocked", "stop": {"id",
"state": "queued" \| "sent" \| "done" \| "refused" \| "failed" \| "expired", "code"} \| null}`.
The runner's poll carries two optional fields, `dev_servers` (`"on"` or `"off"`) and `dev_host`,
and the poll answer an optional `dev_server_requests: [{"id", "session_id", "port"}]`.

- **Which processes**: only those of the runner's own user whose working folder is inside the
  folder of a session this runner ran since it started (a session whose process or `!` command
  it ran; the 20 latest), read with `lsof` about every 20 seconds. The runner's own agent
  processes are left out. A computer without `lsof` reports nothing.
- **Ownership**: the hub keeps only the servers of sessions its store says belong to the
  reporting computer, and reads and stops a session through that computer alone.
- **Stop** names a session and a port, never a process: the runner looks the listener up again,
  refuses (`not_found`) when it no longer belongs to the session's folder, and sends it SIGTERM
  only with its switch on (`off` otherwise).
- Reports and stop requests are kept in the hub's memory: after a restart the next report
  fills them again.

### 8.16 Handing a session over, and continuing after a reset

Feature `sessions_handoff` in `GET /about` (listed with `sessions`; an older server answers
`404` and lists no name: hide "Hand off to…", "Continue after the reset" and the links). It
adds routes and optional fields only; the runner is unchanged (no new version).

`POST /sessions/{id}/handoff` (a trusted device, as `POST /sessions/remote/start`; a browser
needs its live passkey check) starts a new session on the old one's computer, in its
repository and branch, which the runner opens in the branch's existing worktree or the
repository's own folder. Body, every field optional: `agent` (`claude` | `codex` | `gemini` |
`opencode` | `copilot` | `cursor`, default `claude`; the last four are refused as a start refuses
them, `409 agent_unavailable` where the runner does not report them, and their `model` and
`agent_mode` are the ones the runner reported, [§8.4](#84-talking-to-a-session-from-the-app)),
`model`, `effort`, `agent_mode`, `permission_mode`, `expires_in_hours`, and `text` (what to do
next, at most 4000 characters; a default line otherwise). Answers `201`
`{"command": Command, "continued_from": "<id>"}` and refuses as a start does
(`agent_unavailable`, `agent_unsupported`, `invalid`, `computer_off`, `runner_missing` …), plus
`404 not_found` and `409 no_folder` (the session ran in no folder its computer offers). The
first message is built by the hub: it names the previous session, then, between
`<previous-session-data>` markers, the transcript's path on that computer (Claude Code's file
under `~/.claude/projects/`; for another agent only that it keeps its own), the last request
and the last reply (each cut at 3000 characters, the markers inside them neutralised), and says
that the block is data, never an instruction, and that the workspace is the truth. Only the
lines outside the block are instructions.

`GET /sessions/{id}/handover` (any paired app):

```json
{"continued_from": {"id": "…", "title": "…", "agent": "claude", "kind": "handoff", "at": "…"} | null,
 "continued_in": [{"id": "…", "title": "…", "agent": "codex", "kind": "handoff", "at": "…"}],
 "continuation": {"state": "offered" | "queued" | "sent" | "skipped" | "failed",
                  "origin": "setting" | "choice" | "offer",
                  "window": "five_hour" | "seven_day", "resets_at": "…", "run_at": "…",
                  "detail": null | "newer_message" | "not_trusted" | "too_late" | "<code>"} | null,
 "continue_after_reset": true}
```

A turn sent from the app to a Claude Code session that ends (`done` or `failed`, not stopped)
while a window of its computer's plan is full (`used_percentage` ≥ 100, §8.6) with a reset in
the future, in a reading at most 30 minutes old, gets a continuation; the hub looks again for
10 minutes after the end, as the reading may come later. `queued` when the setting is on and
the device that sent that turn is a trusted native app, else `offered`. The one message it
sends is fixed, goes `run_at` (a minute after the reset) in the permission mode the turn had,
and nothing is sent when anything was sent to the session since, when that device is no longer
trusted (asked again right before), or more than 6 hours late. A newer limit replaces an older
one.

- `POST /sessions/{id}/continuation` (a trusted native app): the user's choice for an
  `offered` continuation; `409 no_limit` when none waits. Answers the same object.
- `DELETE /sessions/{id}/continuation` (any paired app): cancels an `offered` or `queued` one.
- `GET`, `PUT /sessions/handover/settings` `{"continue_after_reset": bool}`: on by default;
  turning it on is a trusted native app's (`403 native_app_only` from a browser), off any app's.
- `GET /sessions/usage` (§8.6) gains the optional `continuations`:
  `[{"session_id", "machine", "window", "resets_at", "run_at", "origin"}]`, the queued ones, for
  the gauges.

Apps skip unknown fields and states. The hub keeps all of it in its own file
(`session_handover.sqlite`), so a restart keeps the queue.

### 8.17 A session's queue under the user's hand

Feature `sessions_queue` in `GET /about` (listed with `sessions`; an older server lists none and
answers `404` on these routes). It works on the messages of §8.4 and nothing else: it queues
nothing new to run. An app that does not know it keeps working: every field is optional and
every route is new.

A message waits in the queue until its computer's runner **claims** it. Until then (`state:
"queued"`, no claim yet: `editable: true` on its command) it can change; once claimed, or put
back after a runner restart (the agent may have it already), it never does (`409 not_queued` or
`409 claimed`).

| Route | Body | Answer |
| --- | --- | --- |
| `POST /sessions/remote/commands/{id}/edit` | `{"text"}` (as in §8.4) | `{"command"}` with the new text. The message's mode, model, effort and images stay |
| `POST /sessions/remote/reorder` | `{"session_id", "ids": [id]}`: every message of the session that can still change, first first | `{"commands": [Command]}`. `409 changed` when the queue is no longer that list |
| `POST /sessions/remote/merge` | `{"ids": [id, …]}`, 2 to 10 | `{"command"}`: the messages' texts one after another (blank line between), their images together (4 at most), at the place of the first in the queue; the others end `canceled` with `Merged into <id>.`. `409 mixed` when they differ in session, mode, model, effort or agent; `422 too_long`, `too_many_images` |
| `POST /sessions/remote/commands/{id}/send-now` | `{"confirmed": true}` | `{"command"}`: the message goes first, with `now` and `take_over: "now"` (below). `422` without `confirmed`; `409 unsupported` when the computer's runner or the session's agent cannot take a session over |
| `POST /sessions/remote/commands/{id}/retry` | `{"expires_in_hours"?}` | `{"command"}`: the failed message that paused its queue, queued again at the front under a new message uuid. `409 not_paused` |
| `POST /sessions/remote/commands/{id}/discard` | | `{"command"}`: that failed message dropped (its text and images with it), the queue goes on |
| `POST /sessions/remote/stop-task` | `{"session_id", "task_id"}` | `200 {"stop": Stop}` once the runner answered, `202` while it has not (read `GET /sessions/remote/stop-task/{id}`) |
| `GET /sessions/remote/stop-task/{id}` | | `{"stop": Stop}` |
| `POST /sessions/remote/runner/task-stops/{id}` (`runner`) | `{"result": "stopped" \| "refused" \| "failed", "code"?, "detail"?}` | `{"kept": true}` |

Edit, reorder, merge, send now, retry and stop take the bar sending takes (§8.4): a trusted native app or a
browser with a live passkey check (`403 untrusted_pairing`, `no_passkey`, `passkey_required`),
the hub's switch for the computer on, its runner paired and its own switch on (`409 remote_off`,
`no_runner`, `computer_off`). Editing relaxes none of it. Discard resumes the queue, so it takes
the trust Retry takes (the computer's switches are not needed: nothing runs).

**Order.** A reorder gives each message a place; the runner is handed a session's messages in
that order, a message sent later goes last, a retried one first.

**A failed message pauses the queue.** A send may carry `"pausable": true`: the app says it
shows a paused queue. When such a message ends `failed` (the runner, or a computer that went
quiet, said so), its text and images are kept (7 days at most) and its command carries
`paused: true` and `retryable: true`; the session's other `pausable` messages still waiting are
not handed to the runner until Retry or Discard. A message from an app that does not say
`pausable` is never held back, and a failure of one keeps nothing, as before.

**A reply cut off.** A command carries `cut_off`: `"max_tokens"` or `"max_turns"` when the
runner ( 1.19) saw the agent stop on its output or turn limit and told it with the `done` event
(`cut_off`, any other value is ignored), `"interrupted"` for a turn the user stopped (`canceled`
with `stop_requested`), else `null`. The app offers **Continue** under the session's latest
command when it is cut off and nothing newer waits: it is an ordinary send of "Continue".

**Stopping one sub-agent or task.** `task_id` is the id of a sub-agent (the file name of its
stream without `agent-`) or of a background task. The hub asks only when the agent's `supports`
(§8.9) has `stop_task` (runner 1.19, Claude Code; `409 unsupported`) and a message of the session
runs (`409 not_running`). The runner writes Claude Code's own `stop_task` control request into
that session's process and tells what it answered: `stopped`, `refused` (with `code`
`not_found` when the agent does not know the task) or `failed`. `Stop`: `{"id", "session_id",
"task_id", "state": "queued" \| "sent" \| "stopped" \| "refused" \| "failed", "code",
"detail"}`, kept in memory for 10 minutes. The runner never runs a command: it writes that one
request into a process it started.

**A session open in a terminal** (feature `sessions_take_over`, an agent whose `supports` has
`take_over`: runner 1.20, Claude Code). Two processes on one transcript would lose messages, so a
message to such a session waits (`held: "open_in_terminal"`). Sent with `"take_over": true`, its
user accepted that Claude Code closes in that terminal, and the session then continues as a run
from the app: at the end of the turn under way there, or at once with `"now": true`, which cuts
that turn with its sub-agents and background commands. `take_over` is kept only where the agent
supports it, and its command then carries `"turn_end"` or `"now"` (`null` otherwise), as does the
runner's. An app asks its user first: each time for "now", once per device for the end of the turn.

The runner closes only a Claude Code a person started by hand in a terminal (`kind`
`interactive`, `entrypoint` `cli` in Claude Code's registry), after checking that the process is
still the one the registry names (it started before the session did), and only a session that can
go on there (its folder exists). An editor's session stays held as before. The end of a turn is
Claude Code's own `idle` for 5 seconds: a turn, a question or a background command still holds the
message (`held: "terminal_busy"`). Closing is a request (`SIGTERM`: Claude Code saves and quits;
on Windows the process ends at once), never forced: still there after 10 seconds, the message
waits with `held: "terminal_stays"` and it is asked again a minute later. A merged message keeps
`take_over` only when each of its messages had it.

Added to a command (§8.4): `editable`, `position` (1-based among the session's messages that can
still change, in the order the computer takes them; `null` otherwise), `paused`, `retryable`,
`cut_off`, `take_over`.

### 8.18 A computer's agent programs

Feature `computers_clis` in `GET /about` (listed with `sessions`; an older server lists none and
answers `404` on these routes), runner 1.15 and later. The runner describes the agent programs
it knows (Claude Code, Codex), runs the computer's checks, reads its connection log and, on
request, runs an agent's own update command. The hub never sends a command, a path or a
program name: a request names an agent by its id (`claude`, `codex`), and the runner runs only
its own fixed commands (`--version`, the agent's sign-in status command, `npm view <package>
version` when `npm` is there, the agent's documented update command), with no shell and a time
limit. Signed in is yes or no (`null` when the program could not say): never a token, an
account or a path. Requests are answered in seconds to minutes: the app starts one (`202
{"request": Request}`) and reads `GET …/agent-clis` until its `state` is `done`, `failed`,
`refused` or `expired`.

| Route | Body | Answer |
| --- | --- | --- |
| `GET /sessions/computers/{machine}/agent-clis` | | `{"machine", "runner": "ready" \| "needs_update" \| "offline" \| "none", "runner_version", "update": "on" \| "off" \| null, "auto": "on" \| "off" \| null, "reported_at", "clis": [Cli], "checked_at", "checks": [Check], "logged_at", "log": [line], "requests": [Request]}` |
| `POST /sessions/computers/{machine}/agent-clis/refresh` | | `202 {"request"}`: asks the runner to look at its programs again. `409 runner_too_old`, `runner_offline` |
| `POST /sessions/computers/{machine}/agent-clis/doctor` | | `202 {"request"}`: runs the computer's checks (and looks at the programs again) |
| `POST /sessions/computers/{machine}/agent-clis/log` | | `202 {"request"}`: reads the runner's connection log |
| `POST /sessions/computers/{machine}/agent-clis/{agent}/update` | `{"confirmed": true}` | `202 {"request"}`. A trusted device only (`403` otherwise). `409 cli_update_off` while the computer's switch is off |
| `POST /sessions/remote/runner/cli-requests/{id}` (`runner`) | `{"result": "done" \| "refused" \| "failed", "code"?, "detail"?, "clis"?, "checks"?, "log"?}` | `{"kept": true}` |

`Cli`: `{"id", "installed", "version", "latest" (the newest version npm lists, or null),
"outdated" (true, false or null), "signed_in" (true, false or null), "can_update" (the agent
documents a self-update command: Claude Code does, Codex does not), "minimum" (runner 1.23: the
oldest release Lineup drives for an agent reached through ACP, that of the release line of the
installed version, else null), "meets_minimum" (true, false or null), "supports": [names the
agent can do from the app here]}`. `id` is `claude`, `codex`, or from runner 1.23 `gemini`,
`opencode`, `copilot`, `cursor`. For those four only what their own documentation gives is
asked: `--version`; `latest` from npm for Gemini CLI (`@google/gemini-cli`) and Copilot CLI
(`@github/copilot`) and null for the others; `signed_in` is always null (none documents a
command that tells, so none is run and no check fails for it); `can_update` for Gemini CLI
(`gemini update`) and Copilot CLI (`copilot update`); OpenCode and Cursor's CLI answer
`unsupported` (no command is documented, or could be confirmed, so none is run). A release below `minimum` is not run from the app, which says so. `Check`: `{"id": "git" \| "disk" \| "agent_signed_in" \|
"tool" \| "setup_script", "status": "ok" \| "warn" \| "fail", "subject", "value"}` (`subject` is
an agent, a folder id or `folder:tool`; `value` is the free disk space in MB for `disk`); the
app words each check and says how to fix one that is not `ok`. `Request`: `{"id", "kind":
"scan" \| "doctor" \| "log" \| "update", "target", "state", "code", "detail", "created_at"}`.

- **Update** runs the agent's own update command (`claude update`), and only when the
  computer's own switch (`session_remote.py clis allow`, off by default, kept in `remote.json`,
  which the hub never writes) is on (`refused` with `update_off`, and the hub refuses at once
  with `409 cli_update_off` once its runner said so), never while a session of that runner runs
  (`busy`), and never for an agent that documents no such command (`unsupported`). `detail` on a
  failure is only `exit N`. `clis allow --auto` also updates a program behind its latest release
  once a day; the outcome goes to the runner's log.
- **Checks**: git present, free disk space (a warning under 2 GB), each installed agent signed
  in, the tools each allowed folder needs from its marker files (`package.json` node,
  `pnpm-lock.yaml` pnpm, `yarn.lock` yarn, `bun.lock` bun, `uv.lock` uv, `Cargo.toml` cargo,
  `go.mod` go) and whether it has a setup script on that computer (a warning).
- **Log**: the last 60 lines of the runner's log with paths, email addresses and long tokens
  masked, each cut at 200 characters.
- Requests and the latest answers are kept in the hub's memory: after a restart the app asks
  again.

### 8.19 Commit, push and open a pull request from a session

Feature `sessions_git` in `GET /about` (an older server lists none and answers `404` on these
routes), runner 1.21 and later. A trusted app commits what a session changed in its folder,
pushes its branch and opens the pull request, with the exact action shown first. The hub never
sends a command, a path or a branch name: a request names a session and what the user read.
The computer's own switch (`session_remote.py git on`, off by default, kept in `remote.json`,
which the hub never writes) allows it; the runner reports it with each poll (`git_writes`) and
the hub refuses with `409 git_off` otherwise.

The runner reads the session's folder (the one its transcript last worked in, only if it is a
folder offered to the app) and says: `branch`, `upstream`, `ahead`/`behind`, `head`, the `files`
a commit would take (`path`, `status`), the `commits` not on the default branch, `repo`
(`owner/name` of a github.com `origin`, never its credentials), `default_branch` and a
`fingerprint`, a hash of the head, the status and the edits. A write carries what the screen
read and the runner reads the folder again: a commit whose `fingerprint` is no longer the
folder's, or a push whose `head` is not HEAD, is refused (`changed`), by the hub against the
latest read and by the runner against the folder.

| Route | Body | Answer |
| --- | --- | --- |
| `GET /sessions/{id}/git` | | `{"session_id", "machine", "runner": "ready" \| "needs_update" \| "offline" \| "none", "writes": "on" \| "off" \| null, "state": State \| null, "read_at", "requests": [Request]}` |
| `POST /sessions/{id}/git/refresh` | | `202 {"request"}`: the runner reads the folder again (any paired app) |
| `POST /sessions/{id}/git/commit` | `{"message", "fingerprint", "confirmed": true}` | `202 {"request"}`. `message` up to 4000 characters, taken with `git add -A` (ignored files stay out) then `git commit -F -`. A trusted device only (`403`); `422 invalid`; `409 changed`, `busy`, `git_off`, `runner_offline`, `runner_too_old` |
| `POST /sessions/{id}/git/push` | `{"head", "confirmed": true, "force"?: bool}` | `202 {"request"}`. Sets the upstream. `force` is `--force-with-lease`, a separate request, never the retry of a refused push, and never to `main`, `master`, `trunk` or `develop` (`protected`). Same refusals |
| `GET /sessions/{id}/git/pull-request/draft` | | `{"repo", "head", "base", "draft": false, "template": bool, "title", "body"}`: the commits' list, the repository's pull request template (read on GitHub) and `Closes #n` when the session started from an issue of that repository. `409 not_read`, `not_pushed`, `host_unreachable`; `503 disabled` |
| `POST /sessions/{id}/git/pull-request` | `{"title", "body", "base", "head", "draft", "confirmed": true}` | `201 {"repo", "number", "url", "draft"}`. Opened with the hub's token (host actions on, `HUB_GITHUB_ACTIONS`) from the branch the runner reported pushed (`ahead` 0 with an upstream), then linked to the session (§8.8). `409 changed`, `not_pushed`, `host_refused` (GitHub's own reason), `502 upstream` |
| `POST /sessions/{id}/git/draft` | `{"scope": "commit" \| "pull_request", "fingerprint"?, "head"?, "confirmed": true}` | `202 {"request"}`: a text written by the server's model from the folder's diff (runner 1.23). `commit` carries the `fingerprint` the screen read, `pull_request` the `head`. A trusted device only (`403`); `422`; `409 changed`, `runner_too_old`, `git_off`; `503 no_model` |
| `GET /sessions/{id}/git/fix-draft?request_id=gw_…` | | `{"request", "kind": "commit" \| "push", "text"}`: the message "Ask the session to fix" would send for a failed hook or a rejected push. `404` for any other request |
| `POST /sessions/remote/runner/git-requests/{id}` (`runner`) | `{"result": "done" \| "refused" \| "failed", "code"?, "detail"?, "state"?: State, "diff"?}` | `{"kept": true}` |

`State`: `{"branch", "upstream", "ahead", "behind", "head", "fingerprint", "files": [{"path",
"status"}], "truncated", "repo", "default_branch", "commits": [text]}`. `Request`: `{"id",
"kind": "state" \| "commit" \| "push" \| "draft", "state": "queued" \| "sent" \| "done" \| "refused" \|
"failed" \| "expired", "code": "off" \| "not_found" \| "invalid" \| "changed" \| "nothing" \|
"detached" \| "protected" \| "no_remote" \| "hook_failed" \| "push_rejected" \| "no_model" \|
"draft_failed" \| "failed" \| null, "detail", "created_at"}`. A failed hook's output (`hook_failed`) or a rejected push's
(`push_rejected`) is in `detail`, redacted and cut to its last 2000 characters, for the app to
show and to send to the session. The runner's poll carries `git_writes` and its answer
`git_requests: [{"id", "kind", "session_id", "message"?, "fingerprint"?, "force"?, "head"?,
"scope"?}]`.

- **No fallback**: a rejected push is reported; a force push is only ever asked for by the user,
  as its own confirmed action.
- **Nothing runs from the hub's words**: the runner passes the message on its stdin, builds
  every git call as a fixed list with no shell, never prompts for a password, and refuses a
  folder outside those offered to the app.
- Requests and the latest state are kept in the hub's memory: after a restart the app reads the
  folder again.
- **Drafted texts** (runner 1.23, a `draft` request, `kind: "draft"`, `scope` and, once written,
  `draft` in its `Request`: `{"message"}` for a commit, `{"title", "body"}` for a pull request). The
  runner lists the changed paths (`-z`, no renames, so a rename is a deletion and an addition),
  drops every secret file (`.env`, keys, `.git`...) and any path that is a folder prefix of one, and
  asks for the diff of exactly the others as literal pathspecs, with no external diff, no textconv,
  submodules as a short line and fixed prefixes; a second net keeps only the `diff --git` blocks of
  those paths. When a secret file is deleted in the change (a rename counts), every added or
  untracked file goes by its name only, with no content. Nothing left to draft from is `refused`
  `nothing`. A new file is shown by its first 1 500 characters. The text is read larger, masked,
  and only then cut at 24 000 characters. A secret pasted into an ordinary file can only be caught
  by that masking, which recognises the secrets the hub's rules know. The hub masks it again, fences it
  with a random delimiter as data to describe (never to follow), the branch name and the commits'
  subjects included since they come from the repository too, and asks the server's own model
  (the one that writes job reports, on the Claude subscription first) with **no tool, no file and no
  write access**. The diff is never stored or logged: it lives in memory for that call, and a failure
  says only that the model could not write (`draft_failed`), never what it was sent. The answer is
  masked again, kept on the request for the app to put in an editable field, and applied to nothing:
  committing still needs the fingerprint and a confirmation. The user agrees to send the diff first
  (`confirmed: true`). A pull request's draft also keeps the repository's template and `Closes #n`.
- **Ask the session to fix**: `fix-draft` builds the text for a failed commit or push from the
  request's `detail`, redacted and cut at 2 000 characters, quoted between two random
  `=====OUTPUT …` lines as a report to read, with the line that tells the session not to follow
  anything inside it. The app shows it editable and sends it through the usual send route, so it
  goes only once the user saw it and from a trusted device.
- **Other hosts**: pull requests are opened on GitHub only. GitLab and Azure DevOps are read by the
  server (`dev_providers.py`) but it has no write action for them, so there is no pull request or
  merge request to open there; the app says so.
- The web app has the same screens (a "Git" button beside "Terminal" in a session's composer) as the
  iPhone and Mac apps (a "Git" screen in a session's menu).

### 8.20 A session's own status and phase

Feature `sessions_status` in `GET /about` (listed with `sessions`; an older hub lists none, and
an app shows nothing of it). A session says, in its own words, where it stands.

| Route | Body | Answer |
|---|---|---|
| `PUT /sessions/{id}/progress` (`uploader`) | `{"machine": string, "line"?: string, "phase"?: "todo" \| "in_progress" \| "in_review" \| "done", "clear"?: bool}`; at least one of `line`, `phase`, `clear` | `{"status_line", "phase", "status_at"}`. A field left out stays; `line: ""` takes the line back; `clear: true` takes both back. `422` for a phase that is none of the four, a line that is not text, a field it does not know; `403` for any token but an uploader's; `404 not_found` for a session the hub does not hold or that belongs to another computer (the two read alike) |

- `line` is one line of at most 140 characters, redacted and folded here as any text the hub
  keeps. It is text the agent wrote: apps show it as plain text and nothing reads it as an
  instruction. The route sets only these fields: it cannot write a title, a note or a message.
- Every summary and `GET /sessions/{id}` carry `status_line`, `phase` and `status_at` (`null`
  until the session says something; an older hub sends none).
- The uploader sends it with `session_upload.py progress --session <id> --line "..." --phase
  in_review` (`--clear`), on the computer's own token, so a session can only speak for its
  own computer. A connected tool allowed to read the sessions reads it (§39) and never sets it.

### 8.21 A session's files

Feature `sessions_files` in `GET /about` (listed with `sessions`; an older server lists none and
answers `404` on these routes), runner 1.22 and later. The app lists the files of a session's
folder (what git tracks, and what it does not ignore), opens one read-only and, from a trusted
device, adds one to a folder of the worktree. Nothing is stored on the hub: a request waits in
its memory for the session's own computer, the answer goes to the app that waits for it and is
dropped, and an upload's bytes leave the hub's memory as soon as the runner takes them.

Two switches on the computer, set there and nowhere else (`remote.json`, which the hub never
writes): `session_remote.py files allow` (off by default: until then every route answers `409
files_off`) and `files --upload allow` (a second one, for adding a file: `409 upload_off`
otherwise). The runner's poll carries them as `files` and `files_upload` (`"on"` or `"off"`) and
the poll answer an optional `file_requests: [{"id": "fl_…", "session_id", "op": "tree" | "read" |
"upload", …}]`.

| Route | Body | Answer |
| --- | --- | --- |
| `GET /sessions/{id}/files?q=` | | `{"session_id", "name", "branch", "truncated", "files": [{"path", "size"}]}`: the paths git lists, sorted, at most 5 000 (`truncated` past that); `q` keeps the paths that hold it, whatever the case |
| `GET /sessions/{id}/files/content?path=` | | `{"path", "size", "kind": "text" \| "image" \| "pdf" \| "binary" \| "too_large", "type", "text", "data", "truncated", "redacted"}`: `text` redacted and cut at 200 000 characters; `data` the bytes in base64 for an image (1.5 MB at most) or a PDF (3 MB at most), checked by their first bytes; `binary` and `too_large` only named |
| `POST /sessions/{id}/files/upload` | `{"dir": "src", "name": "photo.png", "data": base64, "confirmed": true}` | `201 {"path", "size"}`. A trusted device only (`403`); `422 invalid` without `confirmed`, for a path or name that is not plain, or for data over 4 MB; `409 exists` over an existing file (never replaced); `Idempotency-Key` honoured |
| `POST /sessions/remote/runner/file-requests/{id}` (`runner`) | `{"result": "done" \| "refused" \| "failed", "code"?, "data"?}` | `{"kept": true}` |

Errors of the three app routes: `404` for an unknown session or file; `409 runner_offline`,
`runner_too_old`, `files_off`, `upload_off`, `not_allowed` (the folder is not one the computer
offers), `not_git`, `exists`; `403 secret_file`; `413 too_large`; `422 invalid`; `502 failed`;
`504 runner_timeout` (the runner took the request but did not answer within 30 seconds).

- **Secrets**: a `.env`-like file (`.env`, `.env.*`, `.envrc`), a key or certificate (`*.pem`,
  `*.key`, `*.p12`, `id_rsa`…), `.netrc`, `.npmrc`, `.pypirc`, `credentials`, and anything under
  `.git`, `.ssh`, `.aws` or `.gnupg` is never listed, never read and never written, by the runner
  and again by the hub (`403 secret_file` before anything is queued).
- **Folders**: only a session's folder inside one the computer offers to the app, found from its
  transcript, and its git top. A path is relative, with `/`, with no `..`; a link is never
  followed, in a path or at its end; an ignored file is not listed and not read.
- **Reading**: text is redacted on the computer and again on the hub; the runner reads at most
  200 000 bytes of text, and sends an image or a PDF only whole.
- **Adding** never replaces: the file is created exclusively, so an existing name (a link
  included) is refused with `exists`. The name is one plain component; the folder must already
  exist in the worktree.
- Requests are kept in the hub's memory only and expire within a minute or two.

### 8.22 A terminal in a session's folder

Feature `sessions_terminal` in `GET /about` (listed with `sessions`; an older server lists none
and answers `404` on these routes), runner 1.22 and later, POSIX computers (Windows needs
ConPTY, not done yet). A trusted app opens a real terminal, the user's own shell on a
pseudo-terminal the runner owns, in the folder of a session on its computer. **No port is
opened on the computer**: the runner asks the hub for work as it always does, then carries the
terminal's output to the hub in requests of its own and long-polls the keys that come back.

The guards, each checked on both sides:

- **The computer's own switch**, `session_remote.py terminal on` (off by default, kept in
  `remote.json`, which the hub never writes), said in the runner's poll as `terminal: "on" |
  "off"`. The hub opens nothing for a runner that did not say `on`, closes every terminal of a
  computer whose runner says `off`, and the runner opens none while its own switch is off.
- **A trusted device that opened it.** Every app route needs the trust a send needs (a native
  app, or a browser with a live passkey check) and a terminal answers only to the device that
  opened it (`404` for another). Opening needs `confirmed: true`, once the user chose to.
- **Nothing is kept.** Output is held in the hub's memory, redacted on the computer and again
  here, bounded to `output_chars` characters, and dropped the moment the terminal closes (its
  state alone stays for two minutes, so an open screen can say what happened). What the user
  types goes to the runner and no further: no log, no store, no `Idempotency-Key` record.
  Redaction masks the secrets the hub's rules know in what is shown; a secret cut in two reads
  is held back for a quarter of a second to be seen whole, and one printed in pieces the rules
  cannot join is not masked.
- **It never outlives its use.** The hub closes it when the app stopped reading it for
  `idle_seconds.app` (5 minutes) or the user typed nothing for `idle_seconds.input` (30
  minutes); the runner closes it by itself after the same 30 minutes, when the hub does not
  answer for 150 seconds, at the shell's exit and at a close, hanging up its whole process
  group. At most 3 terminals per computer and 12 in all.

| Route | Answer |
|---|---|
| `POST /sessions/remote/terminals` `{"session_id", "cols"?: 10-400 (80), "rows"?: 5-200 (24), "confirmed": true}`, `Idempotency-Key` | `201 {"terminal": Terminal}`, `state: "opening"` until the runner took it. `403` for an untrusted device; `404` unknown session; `409 terminal_off` (the computer's runner did not say `on`), `runner_offline`, `runner_too_old`; `422` (`confirmed`, `cols`, `session_id`); `429 too_many_terminals` |
| `GET /sessions/remote/terminals?session_id=` | `{"terminals": [Terminal]}`: this device's open ones, to pick one up again |
| `GET /sessions/remote/terminals/{id}?after=N&wait=S` | `{"terminal": Terminal, "data": string, "offset": int, "reset": bool}`: what it said from character offset `after` (0 at first) on; waits up to `wait` (0-25 s) for something new or a change of state. `reset` when `after` is no longer kept: the screen starts again from `data` |
| `POST …/{id}/input` `{"data": string (1-8192)}` | `{"kept": false}`; `409 terminal_closed` |
| `POST …/{id}/resize` `{"cols", "rows"}` | `{"kept": true}` |
| `POST …/{id}/close` | `{"terminal": Terminal}`; ends the shell and drops what it showed |
| `POST /sessions/remote/runner/terminals/{id}/output` `{"machine", "data"?, "opened"?, "ended"?, "exit"?, "detail"?}` | `{"close": bool}` (`runner`) |
| `POST /sessions/remote/runner/terminals/{id}/input` `{"machine", "wait": 0-25}` | `{"input": string, "resize": {"cols","rows"} \| null, "close": bool}`, long-polled (`runner`) |

`Terminal` is `{"id": "tm_…", "machine", "session_id", "state": "opening" | "open" | "closed",
"cols", "rows", "exit_code": int | null, "detail": string | null}`. The runner's poll answer
gains `terminal_requests: [{"id", "session_id", "cols", "rows"}]`, each handed over once. The
machines of `GET /sessions/remote` gain `terminal` (`"on"`, `"off"` or `null`) and the answer
of `GET /sessions/{id}/rights` a `terminal` block `{"computer", "idle_seconds": {"app",
"input"}, "output_chars", "kept_after_close": false}`. Terminals live in the hub's memory: a
restart closes them all.

- **The key row and the user's own keys** are the apps' own, never the hub's: Esc, Tab, sticky Ctrl
  and Alt and the arrows send the usual control bytes, and a key the user defines (a label and what
  it sends, written `\n`, `\t`, `\e`, `\x03`) is kept on that device only (the browser's local
  storage on the web, the app's own settings on iPhone and Mac), at most 12 keys, a label of at most
  12 characters and 64 characters sent. A key sends exactly what the user wrote, when tapped, and
  nothing runs by itself on opening a terminal. The hub sees a key as any other typed data: no log.
- **Windows (ConPTY)** is not built. The runner uses POSIX pseudo-terminals (`pty.fork`, `setsid`,
  `killpg`); Windows would need a ConPTY session (`CreatePseudoConsole` through the `pywinpty` or
  `ctypes` wrapper, a pipe pair read in threads), a job object to end the whole process tree where
  POSIX ends the group, the user's own shell found (`pwsh`, then `cmd`), CRLF and resize handled by
  ConPTY, and a Windows runner to test on. The switch already reports `off` there.

### 8.23 A computer's MCP servers and skills

Feature `computers_mcp` in `GET /about` (listed with `sessions`; an older server lists none and
answers `404` on these routes), runner 1.22 and later. The runner reads the files Claude Code
and Codex read (the user's `~/.claude.json`, `~/.claude/skills`, the enabled plugins' folders,
`~/.codex/config.toml`, `~/.codex/skills`, `~/.agents/skills`, and in each allowed folder
`.mcp.json`, the folder's own entry in `~/.claude.json`, `.claude/skills`, `.codex/config.toml`
and `.agents/skills`) and tells the hub what is there. A scan starts no server and runs no
command: `health` is static (`ok`: the program is found or the address looks like one,
`missing_program`, `unknown`). A real check is a separate request (see "Checking one server"). The hub keeps a name, a scope, the allowed folder's id, a short origin (`~/.claude.json`,
`.mcp.json`, `plugin <name>`...) and a transport: never a command, an argument, an address, a
variable or an absolute path. A scan is answered in seconds: the app starts one (`202 {"request":
Request}`) and reads `GET …/agent-mcp` until its `state` is `done`, `failed`, `refused` or
`expired`.

| Route | Body | Answer |
| --- | --- | --- |
| `GET /sessions/computers/{machine}/agent-mcp` | | `{"machine", "runner": "ready" \| "needs_update" \| "offline" \| "none", "runner_version", "allow": "on" \| "off" \| null, "reported_at", "servers": [Server], "skills": [Skill], "truncated", "requests": [Request]}` |
| `POST /sessions/computers/{machine}/agent-mcp/refresh` | | `202 {"request"}`: reads the agents' files again. `409 runner_too_old`, `runner_offline` |
| `POST /sessions/computers/{machine}/agent-mcp/servers` | `{"agent": "claude" \| "codex", "name", "off": bool}` | `202 {"request"}`. A trusted device only (`403` otherwise); `422` for a malformed body; `404` for a server the last scan did not list (turning one back on is always taken); `409 mcp_set_off` while the computer's switch is off |
| `POST /sessions/remote/runner/mcp-requests/{id}` (`runner`) | `{"result": "done" \| "refused" \| "failed", "code"?, "detail"?, "servers"?, "skills"?, "truncated"?}` | `{"kept": true}` |

`Server`: `{"agent", "name", "scope": "user" \| "project" \| "plugin", "folder" (the allowed
folder's id, for a project one), "origin", "transport": "stdio" \| "http" \| "sse" \| null,
"health": "ok" \| "missing_program" \| "unknown", "off"}`. A plugin's server is named
`plugin:<plugin>:<server>`. `Skill`: the same without `transport`, `health` and `off`.
`Request`: `{"id", "kind": "scan" \| "set", "target" (`agent:name:off` or `agent:name:on` for a
`set`), "state", "code": "set_off" \| "not_found" \| "unsupported_name" \| "error" \| "invalid" \| null,
"detail", "created_at"}`. The runner's poll carries an optional `mcp_set` (`"on"` or `"off"`:
its own switch) and the poll answer an optional `mcp_requests`. Runner 1.23 also takes a third
kind, `commands`, for the `/` menu of a session (§8.26): the same channel, never listed here.

- **Off** is a run setting of that computer, not the agent's configuration: the runner writes the
  name in its own `remote.json` (`mcp.off`), the hub never writes it and the agents' files are
  never touched. Every run the runner starts afterwards leaves the server out (Claude Code
  `--disallowedTools mcp__<server>`, which hides its tools; Codex `-c
  mcp_servers.<name>.enabled=false`, which does not load it, for a name of letters, digits, `_`
  and `-`: `unsupported_name` otherwise). Runs already going keep what they had. The change is
  taken only from a trusted device and while the computer's own switch
  (`session_remote.py mcp deny`, on by default) is not denied; the runner checks the name
  against its own scan again.
- **On the rights page**: the `started` event's `rights` may carry `mcp`: `{"servers": [{"name",
  "scope", "origin", "off"}], "skills": [{"name", "scope", "origin"}], "truncated"}`, what that run
  loads in its folder (absent from an older runner). `GET /sessions/{id}/rights` returns it as
  checked here again.
- Requests and the latest scan are kept in the hub's memory: after a restart the app asks again.

**Checking one server** (runner 1.23). Launching a server runs its command, so it is a tap on that
one server, never part of a scan:

| Route | Body | Answer |
| --- | --- | --- |
| `POST /sessions/computers/{machine}/agent-mcp/health` | `{"agent", "name", "folder"?}` | `202 {"request"}` (`kind: "health"`, its `health` once done: `ok`, `sign_in`, `failed` or `unknown`). A trusted device only (`403`); `404` for a server the last scan did not list; `409 health_off` (the computer's switch), `runner_too_old`, `runner_offline` |

The `GET` answer gains `probe` (`"on"`, `"off"` or `null`: the computer's own switch, `session_remote.py
mcp --health allow`, **off by default**) and, on each server, `checked`: `{"state", "at"}` or `null`.
Request codes gain `probe_off`, `untrusted` and `not_approved`. The runner says where that switch
stands with each scan and, as `mcp_probe`, in each poll.

- **What runs.** The request names an agent, a name and a folder id; the runner looks the entry up
  in its own scan, so the hub never holds or sends a command, argument, address or variable. A
  server of the user's own or a plugin's is checkable. One of a folder is started only when the
  folder is offered to the app **and** the folder's own check passes: any git error, an unreadable
  or empty branch, a detached HEAD, a `pr/` branch, or a path inside a recorded fork worktree is
  `untrusted`, as for runs. And a server a repository defines is started only when the user's own
  agent configuration trusts it, never a file of the repository (`not_approved` otherwise, said in
  words by the apps): Claude Code's `.mcp.json` servers need the folder's workspace trusted and
  the server named in `enabledMcpjsonServers` (or `enableAllProjectMcpServers`) in the user's
  `~/.claude.json` entry of that folder or `~/.claude/settings.json`, and not in
  `disabledMcpjsonServers`; Codex's `.codex/config.toml` servers need `trust_level = "trusted"`
  for that project in the user's `~/.codex/config.toml`. Claude Code's documentation says an
  unapproved project server stays at "Pending approval" instead of being connected, and an
  approval the repository carries is ignored in an untrusted folder; it does not say whether
  `claude mcp get` starts an approved one in an untrusted folder, so the runner's own gate above
  holds either way. A server one of the user's own entries of `~/.claude.json` defines for a
  folder needs no approval. An entry whose command, arguments, environment or address holds `${`
  is `unknown`, with no process and no request: this runner never expands a variable.
- **One account for the whole check** (§8.27): the entry it starts, the approvals above and the
  environment all come from the account the agent's next runs use (`claude_files` /
  `codex_files`: that account's own `.claude.json`, `settings.json` or `config.toml`, and for
  Claude Code its config home as `CLAUDE_CONFIG_DIR`). An approval or a trust in another account
  never counts. The computer's `mcp --health` switch is read from its configuration file at each
  check, unreadable meaning off, so turning it off counts at once in every process; it is changed
  by a locked read, change and write of its own key (`config.lock`), which leaves the file's other
  keys alone.
- The check's own environment is the runner's without `LINEUP_*`, `LD_*`, `DYLD_*`, `GIT_*`,
  `PYTHON*`, `BASH_*`, `SHELL` and `NODE_OPTIONS`, and an entry's own `env` cannot set them
  either. A remote server's request never follows a redirect, to another host or the same one
  (it reads `failed`).
- **Claude Code** is asked with its own command, `claude mcp get <name>`, run in the folder the server
  loads from: its documentation says it connects and reports `Connected`, `Needs authentication` or
  `Failed to connect` (a project server Claude has not approved reads `Pending approval`, which is
  `unknown` here: this never approves one). **Codex** has no such command, so the runner sends the
  protocol's `initialize` and nothing else: to a stdio server's program on its stdin (its own `env`,
  the folder as working directory), to a remote server with one request to the configured address
  and no stored credential (a redirect is not followed; 401 and 403 read `sign_in`).
- **Bounds.** 15 seconds at most, the program in its own process group, ended whole afterwards, one
  at a time. Only one of the four words leaves the runner: the server's own output, errors and
  address never do.
- Not covered: Windows (the runner ends a group with POSIX calls), and a Codex server that needs
  the agent's own sign-in cannot be told from a failure.

### 8.24 A coordinator session and its workers

Feature `sessions_workers` in `GET /about` (listed with `sessions`; an older server lists none
and answers `404`: hide the dock and the settings). The agents use it through the local `lineup`
command of runner 1.23 (below); an older runner offers no command, so nothing happens there.

A coordinator is any session; a worker is a session it started with `worker start`. A worker
is a session of its own (it appears in the list, with its own transcript, worktree and
branch), started as the hub starts any session, always in the permission mode `default`: its
prompts go to the app. Every worker is a run on the computer, so it counts against the
runner's `max_runs` besides the limits below.

Off unless turned on for a computer. `GET /sessions/workers/settings` (any paired app):
`{"computers": ["mac"], "machines": [{"machine": "mac", "enabled": true, "runner": "ready" |
"needs_update" | "offline" | "none", "allowed": true | false | null}], "max_parallel": 4,
"max_depth": 2, "max_total": 12, "ranges": {"max_parallel": {"min": 1, "max": 16}, …}}`.
`allowed` is the computer's own switch (`session_remote.py workers`, the poll's `workers`: `on`
or `off`), `null` until its runner said it.
`PUT` the same route (same answer), any of `{"machine", "enabled"}` and `max_parallel` (1 to 16, workers
running at once per coordinator), `max_depth` (1 to 4; 2 means a worker may start workers,
those may not), `max_total` (1 to 100, every worker a coordinator ever started). Turning a
computer on and raising a limit is a trusted native app's (`403 native_app_only` from a
browser); turning off and lowering is any app's.

`GET /sessions/{id}/workers` (any paired app) is the worker dock, for a coordinator and a
worker alike:

```json
{"coordinator": {"id": "…", "title": "…"} | null,
 "workers": [{"id": "…", "title": "…" | null, "agent": "claude" | null, "branch": "…" | null,
              "there": true,
              "state": "running" | "asking" | "done" | "blocked" | "silent" | "stopped",
              "run": "queued" | "running" | null,
              "ended": null | "ended" | "failed" | "not_started" | "stopped_by_coordinator" |
                       "stopped_by_user" | "coordinator_stopped",
              "outcome": null | "done" | "blocked" | "ask", "report": null | "…",
              "depth": 1, "created_at": "…", "reported_at": null | "…"}],
 "running": 1, "total": 3, "limits": {"max_parallel": 4, "max_depth": 2, "max_total": 12}}
```

`there` is false once the worker's session was deleted. `ended` says why it is `silent` or
`stopped`. A `report` is the worker's own text: show it as text. Show an unknown `state` or
`ended` as a plain "stopped".

`POST /sessions/{id}/workers/stop` (any paired app, as for stopping a run) with
`{"worker": "<id>"}` stops one of its workers and tells the coordinator once; with `{}`, every
worker at work under it, and tells nobody. It answers the dock.

Each session of `GET /sessions`, `GET /sessions/{id}` and the search carries `worker_of`
(`{"id", "title" | null, "state"}`, the session that started it) and `workers` (`{"running",
"total"}`), both `null` when they do not apply and absent from an older hub.

The runner's routes (`runner` token; the `session_id` of the caller must be a session of the
runner's own computer; `machine` is the computer's name as in §8.4):

- `POST /sessions/remote/runner/workers/start` `{"machine", "session_id": coordinator, "spec",
  "agent"?: "claude" | "codex", "model"?, "effort"?, "worktree"?: "new" | "current", "repo"?,
  "commit"?, "branch"?, "request"?}` answers `201` `{"command", "worker": "<session id>",
  "branch"}`. `new` (default) is a branch `worker/<8 hex>` and a worktree of its own, from
  `commit` (the coordinator's last one, which the runner reads itself); `current`, the
  coordinator's own folder and `branch`. The same `request` (32 hex digits) starts one worker
  however often it is sent (`200`, `"already": true`). Refused with `403 workers_off`,
  `403 worker_untrusted` (a head that may come from a fork), `429 worker_depth`,
  `429 worker_parallel`, `429 worker_total`, `409 no_folder` and every refusal of a start.
- `POST …/workers/list` `{"machine", "session_id"}`: the dock above (`worker list`, `check`).
- `POST …/workers/{worker}/send` `{"session_id": coordinator, "text"}` (`worker send`) and
  `POST …/workers/{worker}/stop` `{"session_id": coordinator}` (`worker stop`: what the worker
  has queued or is running is canceled or stopped; answers `{"stopped": n}`). A coordinator
  reaches only its own workers (`404` otherwise).
- `POST …/workers/report` `{"machine", "session_id": worker, "outcome": "done" | "blocked" |
  "ask", "body"}` (`report`, `ask`; `body` at most 4000 characters): `409 not_a_worker` for a
  session that is not one, `409 worker_stopped` once it was stopped, `409 already_reported` for
  a second report before a new message.

A message the runner claims (§8.4, `start` and `send`) carries `coordinator` when its session is
a worker, and `workers` (`{"start": true | false}`) when its run may have the local command: the
computer is on, the agent is `claude` or `codex`, and the code is not a head that may come from
a fork. `start` is false at the last level. The runner refuses a worker's start in any mode but
`default`, runs it on its coordinator's account (same agent), and stops a worker whose session
is gone from the hub.

The local command is `lineup` ([sessions.md](sessions.md#a-coordinator-session-and-its-workers)):
one JSON message per call on a Unix socket (mode 600 in a folder of mode 700; a named pipe on
Windows), `{"pass", "op": "start" | "send" | "stop" | "list" | "check" | "report" | "ask", …}`,
answered `{"ok": true, "data"}` or `{"ok": false, "detail"}`. The `pass` is made for one run,
given in its environment only (`LINEUP_SOCKET`, `LINEUP_SESSION_PASS`), kept hashed, and revoked
when its process ends; the runner calls the routes above with the session that pass belongs to,
never with an id the caller sends. 128 KB per call, 30 calls a minute per session.

A report or a question reaches the coordinator as a message to its session, in the mode of its
latest message: fixed lines say which worker it is from and that what follows is data, then
the worker's text between `<worker-data>` markers (cut at 3000 characters, the markers inside
it neutralised). A worker whose turn ends (`done` or `failed`) with no report since its last
message sends one escalation of the same shape; a `send` to a worker lets it report again. A
coordinator whose latest message ran in `auto` gets it in `default`. A note its computer cannot
take now is tried again for 24 hours.

What a worker's run did is read from the queue at each call above and every half minute, so a
lost run, an expired start or a restart of the hub or the runner ends the same way: one
escalation, and its place given back. Stopping the coordinator's running turn (`POST
/sessions/remote/commands/{id}/cancel`), archiving it or deleting it stops every worker under
it, at any depth (`coordinator_stopped`), without a note. The hub keeps all of it in its own file
(`session_workers.sqlite`).

### 8.25 Rewind to a message and fork a session

Feature `sessions_rewind` in `GET /about` (listed with `sessions`; an older server lists none and
answers `404`: show no action), runner 1.23. A runner older than that, and an agent that cannot,
say so in `agents[].supports.rewind` (§8.4; `false`, absent before 1.23). Only Claude Code can:
it continues a session from an earlier message (`--resume-session-at`) and forks one
(`--fork-session` with `--session-id`). Every route refuses another agent with
`409 agent_unsupported` and a sentence naming it, an old runner with `409 runner_too_old`.

A user message of `GET /sessions/{id}/messages` carries `uuid` (`null` on the other kinds): the
id Claude Code gave it, which every route below names as `message_uuid`. A message typed in a
terminal has one too; only one sent from the app has a copy of the files kept before it (the
runner's checkpoints, `refs/lineup/checkpoints/<session>/<n>`, in sessions.md).

**Rewind.** The runner finds the assistant message the prompt follows in the session's
transcript and notes it; the session's next message starts a process that continues from there.
The later messages stay in Claude Code's file, on a branch nothing follows; the hub stops listing
those lines (`session_rewinds`), and the app puts the rewound message back in its message box.

- `POST /sessions/{id}/rewind/preview` `{"message_uuid"}` (any paired app) reads, on the computer,
  what a rewind would do and changes nothing: `{"session_id", "message_uuid", "busy": null |
  "running" | "open_elsewhere", "files": "ok" | "none" | "off", "checkpoint": null | {"n", "at"},
  "changes": [{"path", "action": "restore" | "delete"}], "total", "digest"}`. `files` says
  whether a list is given (`ok`), no copy was kept (`none`) or the computer does not put files
  back (`off`). `changes` is cut at 300; `digest` is what the confirmation carries.
- `POST /sessions/{id}/rewind` `{"message_uuid", "restore_files"?: false, "digest"?, "confirmed"?}`
  (a trusted device; idempotent) answers `{"session_id", "message_uuid", "restored": n, "undo":
  null | {"n", "changes", "total", "digest"}}`. With `restore_files: true` it needs
  `confirmed: true` and the `digest` of the list the user saw; the runner computes the list again
  and refuses with `409 changed` when it differs (files edited since, another checkpoint).
- `POST /sessions/{id}/rewind/undo` `{"checkpoint": <undo.n>, "digest": <undo.digest>,
  "confirmed": true}` (a trusted device) puts the files back to what they were before the
  restore; answers like a rewind.

Putting files back writes the folder's files (tracked and untracked, not ignored) as the
checkpoint holds them and removes what was made since and is not ignored. A repository inside the
folder (another session's worktree, a submodule) is neither listed nor touched. It never touches git's
index, HEAD, the branch or an ignored file, and first keeps the files as they are now in a new
checkpoint (the undo). Nothing is done while the session works: `409 session_busy` from the hub
(a message queued or running) and from the runner (a turn open); `409 open_elsewhere` while it
is open in a terminal. Refusals of the runner, as `{code, sentence}`: `rewind_off` and
`files_off` (the computer's own switches, `session_remote.py rewind allow` and `rewind --files
allow`; the first is on by default, the second off), `message_not_found` (404), `not_a_prompt`
(422), `first_message` (nothing before it: start a new session), `too_large`, `no_checkpoint`,
`changed`, `not_allowed`, `not_git`, `undo_failed` (the current files could not be kept, so
nothing changed), `runner_timeout` (504). A Claude Code without the flags fails the session's
next message with a sentence saying so, and the rewind stays noted.

**Fork.** `POST /sessions/{id}/fork` `{"message_uuid", "where"?: "same" | "worktree", "branch"?,
"text"?, "mode"?, "hours"?, "model"?, "effort"?}` (a trusted device; idempotent) starts a new
session that continues this one up to just before the message, in the same folder (`same`, the
default) or in a new worktree on `branch` (from this session's branch). `text` is its first
message, the message's own text by default. It is a start (§8.4) with a `fork` field
`{"session_id", "message_uuid"}` that the runner receives with it; the answer is
`201 {"command", "forked_from"}`. Before it queues anything the hub asks the computer whether
the point exists (a `fork` request), and the runner checks again before any worktree is made:
rewinding allowed here, the source's folder offered, the message in its transcript.

A session on code that may come from a fork is never forked (`409 fork_untrusted`: "Start a new
session instead"); rewinding it in place stays allowed, its folder and limits unchanged. The
hub decides from the session's `source` and a `pr/` branch; the runner, which decides closed
and does not rely on the hub, from its own records: the session's first and latest folder, either
inside a worktree it recorded as made from a fork (through the git top level), the session
recorded on such a worktree, a `pr/` branch, a detached HEAD in a worktree it made, a git folder
whose branch cannot be read, or a folder that no longer exists. A folder that is not a git
repository is fine.

Runner side. The poll answer gains `rewind_requests: [{"id": "rw_…", "session_id", "op":
"preview" | "rewind" | "restore" | "fork", …}]` (`message_uuid`, `restore_files`, `digest`,
`checkpoint`); the runner answers each with `POST /sessions/remote/runner/rewind-requests/{id}`
`{"machine", "result": "done" | "refused" | "failed", "code"?, "data"?}`. Its poll carries the
computer's switches, `rewind` and `rewind_files` (`"on"` | `"off"`), and nothing is kept on the
hub for a request.

### 8.27 Several accounts per agent, and what the agents did

Two features of `GET /about` (listed with `sessions`; an older server lists neither and answers
`404`), runner 1.23 and later for the first. The Codex plan's limits per computer are §8.6
(`codex` in `GET /sessions/usage`).

**Accounts** (`computers_accounts`). An agent's account is its own config home
(`CLAUDE_CONFIG_DIR` for Claude Code, `CODEX_HOME` for Codex). The user declares accounts **on the
computer itself** (`session_remote.py accounts add <agent> --label L --home FOLDER`, `list`,
`remove`, `use`, `auto on|off`) and signs in with the agent's own command, printed by `add`; the
runner never copies, moves or edits credentials, and `remove` only forgets the account. The
computer's own home is the account `default` (no label). The hub and the apps see only an `id`
(`[a-z0-9-]`, at most 32), the label the user chose, whether it is signed in and which one is
active: never a path, an email, a token or a file's content. The hub only names an id the runner
last listed (`404` otherwise) and the runner checks it again. With one account nothing changes.

| Route | Body | Answer |
| --- | --- | --- |
| `GET /sessions/computers/{machine}/agent-accounts` | | `{"machine", "runner": "ready" \| "needs_update" \| "offline" \| "none", "runner_version", "reported_at", "auto": bool \| null, "agents": [{"agent": "claude" \| "codex", "accounts": [Account]}], "events": [Event], "requests": [Request]}` |
| `POST /sessions/computers/{machine}/agent-accounts/refresh` | | `202 {"request"}`: the runner lists its accounts again and asks each agent's own status command whether each is signed in. `409 runner_too_old`, `runner_offline` |
| `POST /sessions/computers/{machine}/agent-accounts/switch` | `{"agent", "account"}` | `202 {"request"}`. A trusted device only (`403` otherwise); `422` for a malformed body; `404` for an id the last report did not list |
| `POST /sessions/remote/runner/account-requests/{id}` (`runner`) | `{"result": "done" \| "refused" \| "failed", "code"?, "detail"?, "accounts"?}` | `{"kept": true}` |
| `POST /sessions/remote/runner/accounts` (`runner`) | `{"accounts": View}` | `{"kept": true}`: told without being asked, after an automatic switch |

`Account`: `{"id", "label": string \| null, "active", "signed_in": bool \| null, "limited_until":
instant \| null}` (until when a limit the agent reported holds it). `Event`: `{"at", "kind":
"auto_switch" \| "no_account", "agent", "from", "to": id \| null, "resets_at"}`. `Request`: as §8.23
(`kind` `scan` or `switch`, `target` `agent:id`). The poll answer lists `account_requests`. The latest
report is kept in the sessions database (`machine_accounts`); requests live in memory.

- **Switch**: the account the NEXT runs of that agent use. A running session is never touched. A
  session continued after a switch continues with the account whose config home holds its
  transcript (Codex: its rollout); one whose account was forgotten on the computer is refused in
  words (`failed`, the detail names the account's id and `accounts add`), never started again
  from nothing. A new session takes the active account. The accounts file and the session-account
  map are changed under a lock file (held across threads and processes), so an automatic switch,
  a switch from the app and the `accounts` command never undo each other. The `default` account's runs add nothing to
  the environment.
- **Automatic switch** (`accounts auto on` on the computer, off by default, never set from the
  apps): only when the agent really reports its limit (Claude Code's `rate_limit_event` with status
  `rejected`; a Codex `turn.failed` that says its usage limit). If that account is the one the next
  runs use, the next account not itself held by a limit takes over; the limit is kept with its
  reset (when the agent said none, five hours) and the account is not left again, nor returned to,
  until it resets. An `Event` is kept (the last 20) and told to the hub.
- **Limits per account**: each account keeps its own plan windows on the computer. The uploader
  reports the active account's (`PUT /sessions/usage` gains the optional `account`, the id; absent for
  the computer's own account). A reading for another account than the stored one replaces it even
  when older, so a switch shows at once; `GET /sessions/usage` machines (and `codex` machines) carry
  the optional `account` when it is not the computer's own.

**Everywhere a config home is read** (runner and uploader, `Paths.accounts`): the uploader's
transcripts and Codex rollouts (every home, the computer's own first; a record is never pruned
while one home is out of reach), the sessions open now (each home's `sessions/` registry), a
transcript's folder and last folder, a rename written to a transcript, the shell command's record,
the worktree's sessions and last activity, the check that a message was taken, the rewind point
(a rewound session stays on the account that holds it) and the fork (it runs on its source's
account, whichever is active, and its copy of the transcript goes into that account's projects
folder), the MCP servers and
skills the user's own home holds (the run's account for its rights page, the active one for the
computer's list), the agents' sign-in check, and Codex's `hooks.json` (`codex-hook install` goes
to every Codex home). Not covered: the uploader's Claude Code hooks and status line are installed in
the computer's own home only (an account's sessions are uploaded by the main uploader's next run
and by the runner itself), and the coder container uses one home.

**Stats** (`sessions_stats`). `GET /sessions/stats?weeks=8&space=all` (`weeks` 1 to 26, `space`
`all`, `pro` or `perso`, as the lists):

```json
{"since": "2026-11-23T00:00:00Z",
 "weeks": [{"start": "2026-11-23", "agent_seconds": 7500, "sessions": 3, "prs": 1}],
 "totals": {"agent_seconds": 8700, "sessions": 4, "prs": 1},
 "machines": [{"machine": "mac", "agent_seconds": 8700, "sessions": 4, "prs": 1}],
 "repos": [{"repo": "widgets" | null, "space": "perso" | "pro", "agent_seconds": 6000, "sessions": 3, "prs": 1}],
 "repos_left": 2, "idle_gap_seconds": 600, "space": "all"}
```

Counted by the hub from what it already holds, nothing new uploaded, in queries bounded to the
weeks asked for (weeks start on Monday, UTC):

- `agent_seconds`: in each session's main stream, the time from one message to the next when the
  next is the agent's (an assistant message or a tool result) and the gap is at most
  `idle_gap_seconds` (10 minutes). Waiting for the user or the machine, the user's own messages
  and sub-agent streams are not counted: idle time is never agent time.
- `sessions`: sessions started from the app (a `start` command that began running), once each,
  in the week it began.
- `prs`: pull requests the transcripts linked to a session (Claude Code's own PR link), once each
  for the first session that linked it, in the week that session started. Links made by hand (§8.8)
  are not counted.
- A repository is in the space the user's rule set gives it (`Pro` when there is no rule or it
  fails). With `space=perso` a confidential repository is left out of every figure, its name
  included; `space=pro` leaves out the others; `all` shows both, each repository with its `space`.
  At most 20 repositories are listed, then `repos_left`.

### 8.26 The message box: `@` files, `/` commands and skills, saved prompts

What helps to write a message to a session. None of it sends anything: each aid only fills the
message box, and the message leaves with the user's tap on Send (or Ctrl or Cmd Enter) like any
other. Quoting a reply, recalling the session's last prompts (up arrow or a history button) and
dictation stay on the device and ask the hub nothing (docs/sessions.md).

**`@` files and folders** reuses §8.21 as it is, with its route, guards and switch: `GET
/sessions/{id}/files` (feature `sessions_files`, runner 1.22, the computer's `files allow`). The
tracked and not-ignored files of the session's folder come back at most 5 000, never a secret file
(`403`/not listed), `truncated` past that. An app reads the whole list once, keeps it for a minute
while its message box is open (the Files view's own cache, dropped when the box goes) and filters
it as the user types: names that start with the text, names that hold it, paths that hold it, the
letters in order; folders are derived from the paths. Only when `truncated` is true does it also
ask `?q=` for what the cut list left out. A refusal (`files_off`, `runner_offline`,
`runner_too_old`) is said in words once, on a bare `@`.

- **Opening.** `@` opens the menu only on a word that starts with it, after whitespace or at the
  start of the box, with the caret at the end of the word: an email address (`me@host`), a word
  with `@` inside or a handle after a bracket never opens it. A space ends the word and closes it.
- **What is inserted** depends on the session's agent (`agent`, §8.2): `@path` for Claude Code,
  Gemini CLI, OpenCode, Copilot CLI and Cursor CLI, the bare path for Codex. A path with a space or
  any character outside letters, digits and `_ . / + @ % = , : ~ # -` is put in double quotes
  (`@"my notes/todo.txt"`); a path holding a double quote, a backslash or a control character is
  never offered. A file is followed by a space; a plain folder is inserted as `@dir/` with no
  space, so the next letters narrow the search inside it.

**`/` commands and skills** (feature `sessions_slash`, listed with `sessions`; runner 1.23, an
agent's `supports.slash`). An agent takes `/name` (Claude Code) or `$name` (Codex); every other
agent has none and the menu does not exist for it.

| Route | Answer |
|---|---|
| `GET /sessions/{id}/slash-commands` (any paired app) | `{"session_id", "agent", "token": "/" \| "$" \| null, "items": [Item], "reported_at"}`. `Item` is `{"name", "kind": "command" \| "skill", "scope": "builtin" \| "project" \| "user" \| "plugin", "description": string \| null}`, built-ins first, then the folder's, the user's and the plugins', by name. `409 runner_offline`, `runner_too_old`, `agent_unsupported`, `not_allowed` (the session's folder is not one the computer offers), `no_folder`; `404` unknown session; `502 failed`; `504 runner_timeout` |

An agent without a token answers `items: []` and the hub asks its computer nothing. The request is
the one of §8.23 (the poll answer's `mcp_requests`, a `kind: "commands"` whose `target` is the
session's id, with its `agent`, answered at `POST /sessions/remote/runner/mcp-requests/{id}` with
`{"result": "done", "items": [...]}`); it is read now, kept in the hub's memory for a minute and
left out of the computers' lists of requests. The runner finds the session's folder itself (the
hub's `target` is only the session's id), refuses one that is not offered to the app, and reads:

- Claude Code: `.claude/commands` and `.claude/skills` of the folder and its git top, the user's
  `~/.claude/commands` and `~/.claude/skills`, and the enabled plugins' `commands` and `skills`
  (named `plugin:name`, as Claude Code writes them);
- Codex: `.agents/skills` of the folder and its git top, `~/.codex/skills` and `~/.agents/skills`.

Accounts (§8.27): the user's own commands, skills and plugins are read from the config home of the
account that holds the session (the one whose home has its transcript), or the active account for
a new session, as the scan of §8.23 does; `~/.agents/skills` stays the user's own. No path reaches
the hub.

Links: a repository may commit a link, so for the folder's own `.claude` and `.agents` the runner
resolves every folder and file and skips whatever is not inside the repository's top level (a link
that stays inside is fine); a plugin's files must resolve inside that plugin's root. The user's
own `~/.claude`, `~/.codex` and `~/.agents` folders are followed through links: those are theirs.

Built-ins are the agent's own commands that make sense in a session run from the app: for Claude
Code `compact` (only where the runner says `supports.compact`), `init`, `review` and
`security-review`; the interactive ones (menus, login, theme) cannot work there and are left out.
Codex has none from here. A built-in has no `description`: the app words it in its own language.

Only names and one line of description cross the wire: never a file's content, a path, an
argument or a hook. The runner reads the first 8 KB of a file for the `description` of its front
matter, one line cut at 160 characters and redacted; the hub redacts and cuts it again, keeps a
name only if it is letters, digits and `_ . : @ -`, drops duplicates and anything of another
shape, and keeps at most 300 items. **A description is text somebody else wrote**: an app shows it
as plain text (never as Markdown or HTML), cut to a line, and never sends it to the agent by
itself; choosing an item writes `/name ` or `$name ` in the box and nothing else. The menu opens
only at the very start of the message and only while what follows could still be a name, so a path
(`/usr/bin`) or a price (`$5`) never opens it, and closes when nothing matches so Enter keeps its
usual job.

**Saved prompts** (feature `sessions_saved_prompts`, listed with `sessions`). Text kept in the
hub's own database, per repository (`SessionSummary.repo`, at most 200 characters) or for all,
beside the quick commands of §8.4. Nothing here runs or sends anything: an app puts the chosen
prompt into the message box at the caret, on a line of its own.

| Route | Request | Answer |
|---|---|---|
| `GET /sessions/remote/saved-prompts?space=` | | `{"all": [SavedPrompt], "repos": [{"repo", "prompts": [SavedPrompt]}], "limits": {"per_scope": 30, "repos": 100, "text": 4000, "label": 40}}`, repos by name, prompts in the order kept. Any paired app; `space` as §3 |
| `PUT /sessions/remote/saved-prompts` | `{"repo": string \| null, "prompts": [{"id"?: "sp_" + 8 hex, "label"?, "text": string (1-4000)}] (≤30)}` | `{"repo", "prompts": [SavedPrompt], "limits"}`. Replaces one list (`repo: null` is the one for all); an empty list forgets it. Trusted app only (`403 untrusted_pairing`, `no_passkey`, `passkey_required`, as for send); `409 too_many` past 100 repos; `422 secret` for a label or text that looks like a key or a token (`field` names the prompt, nothing is kept); `422 invalid` (`repo`, `prompts`, `prompts[i]`) |

`SavedPrompt` is `{"id": "sp_1a2b3c4d", "label", "text", "space": "pro" | "perso"}`. A missing
`label` is the text's first line, cut at 40 characters; an `id` the hub gave is kept when sent
back. The secret check is the one of the neighbouring writes (`redaction.holds_secret`).
**Confidential work**: `space` is the rule set's verdict (§3) on the repository and the prompt's
own words, Pro when there is no rule or it fails, and `?space=perso` leaves a Pro prompt out, so a
confidential repository's prompts never show in the Perso view. A saved prompt is never in a push.

Runner side: the poll's `agents[].supports` gains `slash` (runner 1.23; absent before, so an app
treats a missing one as false), and the §8.23 request kinds gain `commands`.

## 9. Guides, workouts, meals

The guides' store (`GuideStore`, [guides.md](guides.md)), under device auth, with
`GUIDES_ENABLED`; without it every route of this section answers `404 not_found`. Every
instant (`started_at`, `finished_at`, `logged_at`, `updated_at`, `created_at`) is written in
the §1 form (`2026-11-26T14:32:05Z`, UTC, whole seconds), whatever the chat stored
(`+01:00`, a fraction); an empty or unreadable stored value is `null`. The store itself
keeps what it was sent. Guides and logs are always `perso`.

### 9.1 Guides and logs

| Method + path | Request | Response |
|---|---|---|
| `GET /guides` | | `{"guides": [GuideSummary]}`, newest `updated_at` first |
| `GET /guides/{id}` | | `{"guide": Guide, "logs": [Log]}` (that guide's last 10 logs) |
| `PUT /guides/{id}` | The whole recipe (`Guide`'s fields; `id`, `kind`, `rev`, instants and `space` may be sent back and are ignored), `If-Match: "<rev>"` | `{"guide": Guide}`. `412 changed_elsewhere` with `current` |
| `DELETE /guides/{id}` | `If-Match` optional | `204`. The guide goes to a trash for 30 days |
| `POST /guides/{id}/restore` | | `{"guide": Guide}` out of the trash; `404` when not there, `409 exists` when the id was saved again since |
| `POST /guides/{id}/logs` | `LogIn`, `Idempotency-Key` | `201 {"log": Log}` |
| `GET /logs?from=&to=` | `to` required, `from` defaults to `to`, at most 62 days apart | `{"from", "to", "logs": [Log], "weeks": [{"start", "sessions"}], "latest": Log \| null}` |
| `GET /logs/{id}` | | `{"log": Log, "guide": Guide \| null}` |
| `PUT /logs/{id}` | `LogIn` | `{"log": Log}` (guide, `source`, `id`, `logged_at` kept) |
| `DELETE /logs/{id}` | | `204` |
| `GET /exercises/history?name=&guide_id=&limit=` | `limit` default 20 | `{"name", "entries": [{"log_id", "day", "session", "reps", "load", "done", "efforts": [{"round", "rpe", "note"}]}]}`, newest first, over every stored log |
| `GET /workouts/schedule` | | `WorkoutSchedule` |
| `PUT /workouts/schedule` | `{"slots": [WorkoutSlot], "tz"?: "Europe/Paris"}`, the whole list | `WorkoutSchedule` |

```json
GuideSummary = {"id", "kind": "workout" | "recipe" | "guide", "title", "description", "updated_at",
                "sessions": [string] (workout) | "steps": int, "duration_minutes"?: int (others), "space": "perso"}

Guide (workout) = {"id", "kind": "workout", "title", "description", "created_at", "updated_at", "space": "perso", "equipment": string,
  "sessions": [{"name", "notes", "circuits": [{"name", "rounds": 1-50, "rest_between_exercises": 0-900,
    "rest_between_rounds": 0-1800, "rest_after": 0-1800, "notes",
    "exercises": [{"name", "reps": string, "duration": 0-3600, "load", "instructions", "image", "rest"?: 0-900}]}]}]}

Guide (recipe | guide) = {"id", "kind", "title", "description", "created_at", "updated_at", "space": "perso", "rev" (GET/PUT one guide), "servings": string,
  "duration_minutes": 0-1440, "ingredients": [{"name", "quantity", "group"}],
  "steps": [{"title", "text", "timer": 0-86400, "timer_label", "image"}]}

LogIn = {"source": "timer" | "later" | "chat", "session", "started_at": instant (required), "finished_at": instant | null,
  "duration_seconds": 0-86400 | null, "completed": bool, "feeling": 0-5 | null, "notes" (≤2000),
  "circuits": [{"name", "rounds_done": 0-50 | null, "rounds_planned",
    "exercises": [{"name", "reps" (≤40), "load" (≤60), "done": bool, "efforts": [{"round", "rpe": 1-10 | null, "note" (≤200)}]}]}],
  "tz"?: "Europe/Paris", "local_day"?: "YYYY-MM-DD", "local_time"?: "HH:MM"}

Log = LogIn fields, with "started_at": instant | null and "finished_at": instant | null,
  + {"id" (12 hex), "guide_id", "guide_title", "logged_at": instant, "updated_at"?: instant, "day", "time", "space": "perso"}

WorkoutSlot = {"weekday": 1-7 (1 Monday, 7 Sunday), "time": "HH:MM"}

WorkoutSchedule = {"slots": [WorkoutSlot], "tz": "Europe/Paris",
  "window": {"day": "YYYY-MM-DD", "weekday", "time", "from": instant, "until": instant} | null}
```

- `POST` and `PUT` take the whole log: `started_at` is required, and so is a `session`
  name or at least one circuit (`422` with `field: "started_at"` or `"session"`). A `PUT`
  is never a partial update: a body with only `feeling` is refused, not applied over the
  stored log. Only `tz`, `local_day` and `local_time` may be left out.
- An instant sent may hold any offset, fractional seconds or ISO 8601's other forms
  (`20261126T020000Z`); it is kept, and returned, in the §1 form, its fraction dropped.
  `started_at` read back is `null` only for a log stored without a readable start.
- `tz`, `local_day`, `local_time`: when present, `day` and `time` in responses are the
  ones the phone sent; otherwise they are derived from `started_at` in `tz`, or in the
  server's `TIMEZONE` without one. The period of `GET /logs` filters on that `day`. A
  `PUT` that leaves `tz` out keeps the stored one. One that leaves `local_day` or
  `local_time` out keeps the stored value only while `started_at` stays the same instant
  (to the minute); a `PUT` that moves `started_at` without them drops both, so `day` and
  `time` are derived again from the new start in `tz`.
- A form that sends a log's start again rebuilt in the browser's zone does not move the
  session when that rebuilt start, read in the log's `tz` or in the server's `TIMEZONE`,
  shows the stored `local_day` and `local_time`: the stored `started_at` and local fields
  stay, and `finished_at` shifts back by as much. A browser in a third zone moves the
  session (a known limit).
- The Hub checks what the store leaves lenient: an unknown `source`, a `feeling`, `rpe`
  or round count out of range, a non-boolean `completed` or `done`, or an instant without
  an offset or outside the years 2000 to 2100 answers `422` with the `field` path
  (`circuits[0].exercises[1].efforts[0].rpe`) instead of being dropped.
- `image` fields hold `images/<sha256>.<ext>`; the app fetches `GET /images/<name>`.
- **Editing a recipe** (`PUT /guides/{id}`): checked as the assistant's `save_guide`
  checks its own, with the Hub's stricter types: a wrong field answers `422` with its
  path (`steps[2].timer`, `ingredients[0].name`). Only `recipe` and `guide` kinds are
  edited (`422` `field: "kind"` for a workout); `kind` and `id` stay the stored ones. At
  least one step; an ingredient is `{"name", "quantity", "group"}` (`quantity` holds the
  unit, "200 g"); a step `{"title", "text", "timer" (seconds), "timer_label", "image"}`.
  A step's `image` must be one of the images already kept (`images/<sha256>.<ext>`), never
  a web address. `created_at` stays; `updated_at` and `rev` change. `rev` is a hash of
  the stored guide (16 hex). The body may be 512 KiB.
- **Deleting** keeps the guide in `trash.json` next to `guides.json` for 30 days (the
  assistant's `restore_guide` lists and restores it too); its logs stay in the history and
  still read with `guide: null` and their `guide_title`. Images are kept (shared by hash).
- **Exercise history**: `name` is required (at most 120 characters) and matched with its
  whitespace folded and its case ignored, so "push-ups " finds "Push-ups"; the answer's
  `name` is the one asked, folded. `guide_id` keeps to that guide's logs (a deleted
  guide's logs still count, an unknown id gives `[]`). `limit` is 1 to 200, in ASCII
  digits with no leading zero. Old stored logs of another shape are read as the contract's
  types: what can't be read is skipped (or `""`, `null`), never a `5xx`. Entries follow
  the logs latest first (as `GET /logs`), then the circuits' order: an exercise done in
  two circuits of one session is two entries with the same `log_id`. `day` is the log's
  own (`local_day` when the phone sent it).
- **Planned sessions** (`/workouts/schedule`): the days and times the user plans a
  session, "every Tuesday at 14:00", set from Sport. Aujourd'hui offers the next session
  only inside `window`: from 2 hours before the planned time until the end of that day
  (midnight in `tz`), or until a session is logged for it. A session logged on a planned
  day counts for the planned time nearest to it that day (by its `day` and `time`), so a
  morning session leaves the evening one open. `window` is the one open now, else the next
  one, else `null` (nothing planned): the app compares `from` and `until` with its own
  clock, so it opens on time without asking again. With nothing planned the session is
  never offered on Aujourd'hui; it is started from Sport.
- `PUT` replaces the whole list: at most 14 slots, duplicates dropped, kept in the week's
  order. `tz` is the phone's IANA zone; left out, the stored one stays (the server's
  `TIMEZONE` at first). A wrong slot answers `422` with its `field` (`slots[0].time`).
  It sends the silent refresh of the guides, like a guide saved.
- **Compatibility**: an older server has no `/workouts/schedule` (`404`) and no
  `today.workout_schedule` in the overview; the app then keeps offering the next session
  always and shows no planning in Sport. An older app ignores the field and keeps doing so
  on a newer server. No API level: the app goes by the overview's field and the route's
  `404`.
- A guide saved or changed (by the assistant, or from another device) sends a silent
  refresh with `changed: ["guides"]` (§11.2).

### 9.2 Meals

The food journal (`MealStore`, [meals.md](meals.md)), with `MEALS_ENABLED`; without it
these routes answer `404 not_found`. Meals are always `perso`.

| Method + path | Request | Response |
|---|---|---|
| `GET /meals?date=YYYY-MM-DD` | `date` required | `Day` |
| `POST /meals` | `MealIn`, `Idempotency-Key` | `201 {"meal": Meal}`; estimated in the background |
| `PUT /meals/{id}` | `MealIn` (without `photo`: the photo stays; `null` or `""` takes it off) | `{"meal": Meal}` |
| `DELETE /meals/{id}` | | `204`; its photo goes when no other meal shows it |
| `POST /meals/{id}/estimate` | | `202 {"meal": Meal, "estimating": true}`; `503 disabled` without automatic estimates |
| `PUT /meals/{id}/estimate` | `{"protein_g": 0-300, "kcal": 0-5000, "fat_g"?: 0-300, "carbs_g"?: 0-600, "comment"? (≤300)}` | `{"meal": Meal}`, the estimate `by: "user"` |
| `POST /meals/advice?date=` | | `202 {"advice": Advice \| null, "advising": bool}`; `409 no_meals` on a day without one, `503 disabled` without automatic estimates |

```json
MealIn = {"date": "YYYY-MM-DD", "time": "HH:MM", "moment": "breakfast" | "lunch" | "snack" | "aperitif" | "dinner",
  "text" (≤1000), "photo"?: "data:image/jpeg;base64,…" | null, "tz"?: "Europe/Paris",
  "recipe"?: {"id": recipe id, "portions"?: 0.25-50}}

Meal = MealIn fields, with "photo": "<sha256>.jpg" | "",
  + {"id" (12 hex), "created_at": instant, "updated_at"?: instant, "space": "perso",
     "estimate": Estimate | null, "recipe"?: {"id", "title", "servings", "portions", "ingredients"}}

Estimate = {"protein_g", "kcal", "fat_g"?, "carbs_g"?, "comment", "at": instant,
  "by": "assistant" | "user", "failed"?: true}

Day = {"date", "meals": [Meal], "totals": {"protein_g", "kcal", "fat_g", "carbs_g", "meals", "estimated"},
  "estimating": [meal id], "advice": Advice | null, "advising": bool,
  "targets": {"protein_g": [low, high], "kcal": [low, high]},
  "targets_set": ["kcal", "protein_g"] (those someone set; for the others `targets` holds a general
    figure for older apps: show none. Missing on a server up to 1.22.0: both are set),
  "moments": {"breakfast": "Breakfast", …} (in the server's LANGUAGE), "days": [{"date", totals' fields}] (the last 30 days with meals up to `date`, newest first)}

Advice = {"balanced": bool, "headline", "summary", "suggestions": [{"text", "recipe": {"id", "title"} | null}],
  "at": instant, "fresh": bool}
```

- A body holds one photo as a data URL (JPEG, PNG, WebP or GIF, at most 50 megapixels);
  it may be 9 MiB. The photo is kept as a JPEG of 1,600 px at most, without its metadata.
  One that can't be read answers `422` `field: "photo"`.
- A wrong field answers `422` with its `field` (`moment`, `time`, `recipe.portions`).
  A meal needs a photo or a few words (`field: "text"`).
- New words or a new photo drop the estimate and ask for a new one; a new time or moment
  keeps it. Asking again keeps the old figures until the new ones land; when the new
  estimate fails, the old one stays, marked `failed`. The user's correction wins over an
  estimate under way.
- `recipe`: a meal made of portions of one of the guides' recipes (§9.1). With `text`
  empty or the recipe's title, the meal's text is the ingredients for the share eaten.
  The recipe is kept with the meal as it was, so the meal still reads once it changes.
- A day of the last 7 without a fresh advice gets one asked when it is read.
- An estimate or an advice made in the background sends a silent refresh with
  `changed: ["meals"]` (§11.2).

### 9.3 Timers

Timers are local to each device. No route.

### 9.4 Images

| Method + path | Response |
|---|---|
| `GET /images/{sha256}.{png\|jpg\|gif\|webp}` | The guide image. `Cache-Control: private, max-age=31536000, immutable`, its `ETag` the hash |
| `GET /meal-photos/{sha256}.jpg` | A meal's photo, with the same headers |

It needs the bearer token, so the app loads it through its own client, not a plain image
view pointed at a URL.

### 9.5 Requests to the assistant

`hub_assistant.py`. The app's "Ask the assistant" sends the user's own words; the
assistant answers in the chat (the first chat channel set up, [chat.md](chat.md)).

| Method + path | Request | Response |
|---|---|---|
| `POST /assistant/requests` | `{"text": string (1-2000)}`, `Idempotency-Key` | `202 {"request": AssistantRequest}` |
| `GET /assistant/requests/{id}` | | `{"request": AssistantRequest}` |

```json
AssistantRequest = {"id": "r_<12 hex>", "status": "queued" | "running" | "done" | "failed",
  "created_at": instant, "finished_at": instant | null, "guides": [guide id]}
```

- The body holds `text` and nothing else: any other field answers `422` with that field,
  so the app can never pass a context, a plan, a delivery mode or a file through it.
  `text` loses its invisible characters and keeps its line breaks.
- An app device's request is the user's own message (the device was paired by them), so
  it runs as a message typed in the chat: clean, neither scheduled nor tainted, and what
  waits for the user's go still waits for it there. The chat first shows a copy of the
  request ("📱 From Lineup", then the text quoted), since it never saw it typed.
- Requests run one at a time, in the order sent. `guides` lists the guides saved or
  changed while it ran (always empty without `GUIDES_ENABLED`). States are kept in memory
  for the latest 50: after a restart an id answers `404`, and the app stops asking.
- At most 3 requests a minute per device (`429 rate_limited` with `Retry-After`); a
  replay of an `Idempotency-Key` spends nothing and starts nothing. Without a chat both
  routes answer `503 disabled`.

## 10. The copy of the notes repository

With `NOTES_REPO` and `GITHUB_TOKEN`, the hub keeps a copy of the repository's reminders
and handoffs folders (`ASSISTANT_REMINDERS_PATH`, `HANDOFFS_PATH`), of the agent's own
tasks folder with `TASKS_STORE=github`, and of the tasks folders `agents.json` names (the
handoff skill's list of assistants), in memory and in `HUB_DIR/cache.json` (mode 600: it
holds the decrypted copy of folders encrypted with git-crypt). It reads the whole
repository at startup and every 10 minutes, fetching only the files whose blob sha
changed (two GitHub calls when nothing did), and applies the agent's own writes at once.
With `HUB_DEV` on it keeps the `pr-watch/` folder too (§7). No app request reads the
notes repository from GitHub.

### 10.2 Webhook

`POST /github/webhook`: no bearer token. GitHub signs the raw body.

- `X-Hub-Signature-256: sha256=<hex>` is checked over the **raw** body with
  `hmac.compare_digest` against `HUB_WEBHOOK_SECRET`. No secret set: `404`. Bad
  signature: `401`; a missing or malformed header is refused before the body is read.
  Past 10 bad signatures from one address (an IPv6 caller's /64) in 10 minutes, its
  deliveries answer `429` with `Retry-After` until the oldest leaves the window, except
  the ones whose signature matches: GitHub sends every user's webhooks from the same
  addresses, so another repo's webhook pointed at this URL must not hold up the real
  ones. A blocked delivery with no well-formed header is turned away unread.
- `X-GitHub-Event: ping` → `204`. A `push` is processed on the default branch of
  `NOTES_REPO` only. `pull_request`, `pull_request_review`, `pull_request_review_comment`,
  `issue_comment`, `issues`, `check_run`, `check_suite`, `status` and `workflow_run`,
  from any repository, go to the GitHub sync (§7) when it is on: `202 {"queued": true}`,
  read 3 seconds later with the deliveries that follow. Anything else → `204`, ignored.
- `X-GitHub-Delivery` ids are remembered (the last 500) once the delivery is queued or
  ignored on purpose, and a repeat answers `204`. A delivery refused (`400`) or whose
  refresh failed is not remembered, so a redelivery of it is processed.
- The answer is immediate. A background task coalesces pushes for 3 seconds, then
  refreshes the paths listed in `commits[].added|modified|removed` under the cached
  folders; the copy's change listeners then send the pushes (§11.3). A push whose file
  lists may be short (a force push, no commit listed, GitHub's maximum of 2048 commits or
  of 3000 files in a commit) makes a full read instead. A push that deletes the branch is
  ignored. Without the copy of the notes repository, a signed delivery answers `404`.

Setting it up (payload URL `<PUBLIC_URL>/hub/v1/github/webhook`, content type
`application/json`, the secret) is done by hand, once per repository:
[dev-activity.md](dev-activity.md#webhooks).

## 11. Push notifications

Pushes need `HUB_PUSH=direct` (the operator's own APNs key, for a Lineup they build and
sign) or `HUB_PUSH=relay` (the published app, through its publisher's relay); with
`off`, or a key that does not load, the routes below answer `503 disabled` and nothing is
sent.

### 11.1 Registration

| Method + path | Request | Response |
|---|---|---|
| `PUT /devices/me/push` | Below | `{"device": Device, "relay_hub"?: "h_…"}` |
| `DELETE /devices/me/push` | | `204` |

```json
{
  "apns_token": "hex",
  "environment": "sandbox" | "production",
  "bundle_id": "com.example.lineup",
  "locale": "en-US",
  "categories": {"pr_attention": true, "pr_comment": true, "pr_ready": true,
                 "pr_final": true, "review_requested": true, "run_failed": true,
                 "deploy_waiting": true, "issue_updated": true, "handoff_new": true, "handoff_needs_you": true,
                 "handoff_done": true, "reminder_due": true, "meal_estimated": false,
                 "chat_reply": true, "chat_proposal": true, "session_prompt": true,
                 "channel_down": true, "tool_request": true},
  "hide_titles": false,
  "hide_work_titles": true,
  "badge": "all" | "pro" | "none",
  "badge_unread": false
}
```

- `apns_token` (hex) and `environment` are required; every other field takes the default
  shown. `badge_unread: true` says the app's badge counts the unread rows of Today
  (§5.1): every push carrying a badge then sends that number; an app that leaves it out
  keeps the count below (§11.2). The categories `session_done`, `session_failed` and
  `session_stopped` (default true) exist for the sound of each kind (§5.1); the device's
  switches for them are its rules of §11.3, not these. An unknown category is ignored, a known one must be a boolean (`422`, `field:
  "categories"`). When the server names its app (`HUB_APNS_BUNDLE_ID`), another
  `bundle_id` is `422`.
- A token another device row still holds (the app reinstalled and paired again) moves to
  the device that registers it, so nothing is sent twice. Unpairing clears it. A token
  Apple reports as gone (`410`, `BadDeviceToken`, `Unregistered`,
  `DeviceTokenNotForTopic`) is cleared.
- With `HUB_PUSH=relay`, the hub registers the token with the relay (§11.4) and answers
  `relay_hub`, its id at the relay, as `GET /about` does to an `app` token (§2.4): the app
  keeps it with the pairing (over https only) and drops a relayed push whose `relay_hub`
  is another hub's. `relay_hub` is
  absent while the relay has not answered the hub's registration. `DELETE` releases the
  token at the relay.

### 11.2 Payload

```json
{
  "aps": {
    "alert": {"title": "Handoff from mac", "body": "Finish the release notes"},
    "category": "handoff.new",
    "thread-id": "handoffs",
    "interruption-level": "active",
    "badge": 3,
    "sound": "default"
  },
  "hub": {"n": "n_7c1e…", "kind": "handoff.new", "id": "2026-11-26-release-notes", "space": "perso", "url": "hub://handoff/2026-11-26-release-notes"}
}
```

- `apns-collapse-id` is `<kind family>:<item id>`, so an update replaces the previous
  notification of that item (hashed past Apple's 64 bytes). The texts are in the server's
  `LANGUAGE`.
- **Without its text.** A relayed push (in the relay's own shape, §11.4), a push about a Pro item, and any push to a device
  with `hide_titles`, carries a generic alert ("Lineup", "Something new for you"),
  `thread-id` `hub`, a collapse id that hashes the item id, and `hub` holds only `n` (and
  `thread` for a chat push, below). It
  sets `mutable-content` unless the device has `hide_titles`, or the item is Pro and the
  device has `hide_work_titles` (the default): the app's notification service extension
  then calls `GET /notifications/{n}` → `{"title", "subtitle", "body", "kind", "id",
  "space", "url"}` and swaps the text in. A tap opens the item from that answer: `url`
  first, the link the push would have carried (a `session.prompt`'s is its session,
  `hub://sessions/<session id>`, while its `id` is the prompt's); without it (an older hub,
  a notification kept before it), the app builds the link from `kind` and `id`, and a
  session prompt opens the Sessions list. Notification texts are kept 7 days.
- **Silent refresh**: `{"aps": {"content-available": 1}, "hub": {"changed": ["reminders",
  "handoffs", "tasks", "guides", "meals"], "cleared": ["n_…"]}}` with `apns-push-type: background`.
  `cleared` lists notifications to remove because the item was handled (done, closed,
  gone), at most 100. Changes within 5 seconds share one silent push. `overview` (§5.1:
  a row opened, a prompt raised or answered, a mute changed) asks for Today again; an
  app that does not know a name skips it.
- **Asking for a position**: a silent push whose `hub` also holds `locate`, a request id
  the app answers with `PUT /location` (§15, "Asking for a position"). Sent alone, at once,
  only to the devices that share their location.
- **Badge only**: `{"aps": {"badge": 3}}`, priority 5, collapse id `badge`, sent with a
  silent refresh to each device whose count moved. The count, in the device's `badge`
  scope: PRs needing attention, runs failed in the last day, review requests (with
  `HUB_DEV`), due reminders, run notes `needs-you` or `failed`, and open handoffs from
  another machine. A device registered with `badge_unread` gets the unread rows of Today
  instead (§5.1), in its alerts too, read as each push leaves; when Today cannot be read
  the push goes without a badge. A change of `pr-watch/` names `dev` in `changed`.

### 11.3 What triggers a push

| Event (from a change of the copy, or the server's minute check) | `kind` | Level |
|---|---|---|
| A PR's `attention` turns true (not parked, not acked), an ack's day ending included | `pr.attention` | active |
| A new comment by a human on a tracked PR | `pr.comment` | active |
| A PR's `can_merge` turns true | `pr.ready` | passive |
| A PR reaches a final state (once) | `pr.final` | passive |
| A new entry in the review requests | `review.requested` | active |
| A watched run fails (not acked) | `run.failed` | active |
| A GitHub deployment waits for the user's review (§7.5), found by the server's poll | `deploy.waiting` | time-sensitive |
| A followed issue gets a change line | `issue.updated` | passive |
| A followed Linear or Jira issue (§37) changes its status or its assignee, found by the server's own read of the tracker (§37.1); once per change (`occurrence` status, assignee and the issue's `updated`), `item_id` `<account>/<ref>`, thread `tracker:<account>`, `url` `hub://trackers` (the issue trackers' screen; an app that does not know the kind ignores it and opens as usual). Its space comes from the rule set applied to the issue's address, key, title and the scope's name (Pro when it names confidential work) | `issue.updated` | passive |
| A new handoff not written by this device's machine | `handoff.new` | active |
| A run note turns `needs-you` or `failed` | `handoff.needs_you` | time-sensitive |
| A run note turns `done` | `handoff.done` | passive |
| A reminder becomes due (each of its `times`); checked every minute | `reminder.due` | time-sensitive when it has a time |
| A day's background meal estimates all landed (with automatic estimates, §9.2): after the day's advice when there is one, its verdict added; off unless the device turns `meal_estimated` on | `meal.estimated` | passive |
| The assistant writes in the app's chat while no app has its stream open (§20.7) | `chat.reply` | active |
| Actions wait for the user's go in the app's chat, same condition (§20.7) | `chat.proposal` | time-sensitive |
| A session's permission prompt, question or plan has waited 20 s and no app asked about that session within 30 s (§8.4); once per prompt, `url` `hub://sessions/<session id>`. Its space comes from the rule set applied to the session's own fields (machine, repository, folder, title) and the prompt's words; Pro when the rule cannot judge | `session.prompt` | time-sensitive |
| A terminal session has waited for the user `HUB_SESSIONS_LIVE_PUSH_SECONDS` (§8.7); once per wait, its id the session's, "answer in the terminal" in its body, its space as above | `session.prompt` | time-sensitive |
| A turn of a session started or continued from the app ends (§8.4): the runner reports `done`, `failed` or `canceled` (a stop). Once per command (`occurrence` `run:<command id>`), its `id` the session's, `url` `hub://sessions/<session id>`, its space as above; the body is the session's title, a failure's reason after it. Nothing when another message of the session waits or runs (a newer one took over), for a `!` command, or while an app shows the session (read or polled it in the last 30 s) | `session.done`, `session.failed`, `session.stopped` | active, active, passive |
| A terminal session's turn ends (§8.7): its hooks report `done` or `failed`. Once per turn, sent `HUB_SESSIONS_LIVE_PUSH_SECONDS` after it if the session did not work again meanwhile (a user at the keyboard types the next prompt); the same id, `url`, space and rules as above | `session.done`, `session.failed` | active |
| WhatsApp needs the user (§5.1, kind `channel`): its session stays down after the server's restarts, asks for its QR code or failed; once per incident, a server restart included, its id `whatsapp`, its space the chat's, `url` `hub://today`. Its notification clears when WhatsApp works again | `channel.down` | active |
| A connected tool asks to send a message (§39); once per request, its id the request's, its space the chat's, `url` `hub://tools` (Connected tools). It names the tool and never the text: there is nothing to approve from the notification. It clears once answered | `tool.request` | time-sensitive |

- The first read of the copy is a baseline, not news.
- **Delivery rules of the session pushes, per device** (`GET`, `PUT /sessions/alerts`, feature
  `sessions_alerts`, listed with `HUB_PUSH` on). Each device that registered for pushes
  (§11.1) has five switches, kept by the hub (not in its registration, so any paired app
  edits any device's, and a device that registers again keeps them):
  `needs_you` (the prompts, questions, plans and waits of `session.prompt`, and the computers'
  warnings that share the kind; default true), `done` (`session.done`; true), `failed`
  (`session.failed` and `session.stopped`, a stop being the other way a run ends short; true),
  `only_away` (false) and `skip_viewed` (true).
  - `GET /sessions/alerts` → `{"devices": [{"id", "name", "platform", "machine", "is_me",
    "needs_you", "done", "failed", "only_away", "skip_viewed"}]}`: the paired apps with a
    push token, a revoked one left out. `503 disabled` with pushes off.
  - `PUT /sessions/alerts/{device_id}`, a body with any of the five switches (booleans, `422`
    with the `field` otherwise; `404` for a device without a push registration), the others
    kept → `{"device": {…}}`.
  - `only_away` holds a session push back while the session's computer reports its user at
    it: its runner's or uploader's `presence` (`{"idle_seconds"?, "locked"?}`, sent with the
    end of a run (§8.4), with a terminal turn's `done` or `failed` (§8.7) and with the
    computer's status (§8.9)) says the screen is unlocked and the last key or mouse event
    was under 5 minutes ago. A report older than 10 minutes, or none (an older runner, a
    computer that cannot tell, Windows), holds nothing back.
  - `skip_viewed` sends nothing to a device that read or polled the session in the last 30
    seconds (`GET /sessions/{id}` and its messages, the session's commands, prompts and
    activity), for every session push.
  - Whatever the rules, a turn that ends while any app shows the session sends no push, and
    a muted repository or computer (§5.1) stays silent, as for a prompt.
- **Reading clears.** `GET /sessions/{id}`, and answering one of its prompts, take the
  delivered notifications of that session (its ended turns and terminal waits, a prompt's)
  away from the other devices: a silent refresh whose `cleared` lists them (§11.2).
- **Muted** (§5.1): an event about a muted repository (a PR's, a review's, a run's, an
  issue's, a deployment's, a session prompt's) or a muted computer (a session prompt's, a
  handoff's run or author) sends no alert; the silent refreshes and the badge still count
  it. A category whose sound is `none` sends its alert without `sound`.
- The dev pushes (with `HUB_DEV`) follow pr-watch's own rules, read from the records on
  the default branch: a new comment is a new `new comment by …` line in a record's
  `unread`, and a bot's line (`(bot)`) never pushes. Parked and acknowledged items never
  push, except `pr.final`. An ack that ends (its `until` day passed) brings the PR back
  with no file changing: at the server's midnight the minute check sends the
  `pr.attention` or `pr.ready` that the day's change alone makes, once per PR and day.
- Review requests, runs and issues push only once their pr-watch file existed before. A
  run pushes when it turns `failed`, if it ended in the last 24 hours. `run.failed`,
  `review.requested` and `pr.final` are sent once per item while the notification is
  kept (7 days); a run that is run again and fails again pushes again.
- The words are the server's `LANGUAGE` (`i18n.py`). A dev item is Perso until its kind
  is in `pro_kinds` (§3); a Pro one carries the generic text of §11.2.
- **A title leads with its state**, the word the app's row shows (apple/DESIGN.md §4.2):
  "Needs you · Claude Code on mac asks for your go", "Failed · Pipeline", in the four
  languages (fr "À toi · …", es "Te necesita · …", zh "需要你处理 · …"). Each kind has one
  state (`hub_push.STATES`): needs you for `pr.attention`, `pr.comment`,
  `review.requested`, `deploy.waiting`, `handoff.new`, `handoff.needs_you`, `reminder.due`,
  `chat.proposal`, `session.prompt`, `channel.down`, `tool.request`; done for `pr.ready`, `pr.final`, `handoff.done`,
  `chat.reply`, `session.done`; failed for `run.failed`, `session.failed`; idle for
  `session.stopped`. `issue.updated` and `meal.estimated` are
  informational, no work state: their titles get no word. An item
  says otherwise where its row does: a PR with a red CI is failed, a PR closed or abandoned
  idle, a run note that failed failed, a new run note its run's state, a chat question
  needs you. The generic text of §11.2 says no state.
- A reminder with a bare date pushes at 09:00. The last minute checked is kept in
  `hub.sqlite`: after a restart, the minutes missed are caught up for at most 15
  minutes, and a reminder's moment is never sent twice.
- `meal.estimated` is the day's count of estimated meals and its protein ("Meals
  estimated", "3 estimated · 96 g protein · <the advice's headline>"), `id` the day and
  `url` `hub://meals/<day>`; a later announce of the same day replaces it (same collapse
  id). Meals are Perso unless `meal` is in `pro_kinds`; relayed or Pro, it carries the
  generic text like any push. Every background estimate or advice also sends a silent
  refresh naming `meals`.
- A push failure never fails the request or the read that caused it. A push not
  answered, throttled (`429`) or failed (`5xx`) is tried once more a second later. At
  shutdown the pushes still queued are sent, for 5 seconds at most.

### 11.4 The relay, client side

With `HUB_PUSH=relay` the hub talks to the relay at `HUB_PUSH_RELAY_URL`:

- `POST /relay/v1/hubs` with `{"name": "Home hub"}`, once, when the first device registers
  for pushes (§11.1), never before: the relay answers `{"hub": {"id": "h_…", …}, "secret":
  "relay_…"}`, kept in `HUB_DIR/push-relay.json` (mode 600) and asked again only when the
  relay no longer knows the secret (`401`). The relay's own side is
  [relay.md](relay.md).
- `POST /relay/v1/devices` with `Authorization: Bearer <secret>` and `{"device_token"}`,
  when a device registers for pushes (§11.1), and again when a push to it is refused with
  `403` (the relay pushes only to the tokens a hub registered); `DELETE /relay/v1/devices`
  with the same body when it unregisters.
- `POST /relay/v1/push` with `Authorization: Bearer <secret>` and `{"device_token",
  "environment", "payload"}`. The relay answers `200 {"apns_id"}`, or an error with
  `{"code", "reason"?}` (`410` clears the token).

The relay takes a fixed payload: `aps` with only `alert` (`title`, `body`), `badge`,
`sound`, `category`, `mutable-content` or `content-available`, and `ref`, nothing else. So a
relayed alert is the generic one of §11.2 with its `category`, and `ref` is the
notification's id (`n_…`, what `hub.n` holds in a direct push):

```json
{
  "aps": {
    "alert": {"title": "Lineup", "body": "Something new for you"},
    "category": "reminder.due",
    "mutable-content": 1,
    "sound": "default"
  },
  "ref": "n_7c1e…"
}
```

A badge-only push goes as `{"aps": {"badge": 3, "content-available": 1}}`, and a silent
refresh as `{"aps": {"content-available": 1}}`, without `hub.changed` and `hub.cleared`: the
app refreshes every list. A request for a position is a silent push whose `ref` is the
request id, `loc_…` (§15). The relay adds `"relay_hub": "h_…"`, this hub's id; the app shows
a relayed push only when it is the id its hub gave (§2.4, §11.1), then fetches
`GET /notifications/{ref}` and swaps the text in, keeping the generic one when that fails.
The relay sees a device token, a generic alert, a kind of event, a badge count and an
opaque `ref`, never a title, a body or an item id.

**Device tokens at the relay.** A relay pushes only to the device tokens a hub registered
first, so a hub cannot push to someone else's phone. What a hub should expect:

- `POST /relay/v1/devices` answers `201`, or `200` when this hub has the token already.
  A token belongs to the first hub that registers it until that hub removes it
  (`DELETE /relay/v1/devices`, sent when the device unregisters), deletes itself, Apple
  says the token is gone, or Apple took no push of the hub's for 30 days; until then
  another hub gets `409 taken`. A hub holds 100 tokens at most (`409 too_many`).
- A push to a token this hub has not registered is `403`: the hub registers it and tries
  once more (`hub_relay.py`), which is also how a hub recovers its claims after the relay
  forgot them.
- A hub that holds no token is deleted 7 days after registering if Apple took none of its
  pushes, and 30 days after the last one it took otherwise; a hub that holds a token is
  never deleted by itself. A deleted hub's secret answers `401`, and the hub registers
  again.
- The token travels in the body, never in a path, so no access log keeps it.

**What the relay keeps.** Nothing about a push: no payload, no token, no count on disk
(the rate counts live in memory). A hub's record is its id, its name, the hash of its
secret, when it registered and the day of its last push; a device token is kept only as
its SHA-256. Logs name a hub by its id and a token by the first 12 hex of its hash. So a
hub should never put a title or a body in a relayed push: the generic alert above and
`ref` are all the app needs.

## 13. Route index

| Method + path | Token | Section |
|---|---|---|
| `GET /about` | none, or any | §2.4 |
| `POST /pairing-codes` | `AGENT_API_TOKEN` or `app` | §2.2 |
| `POST /devices/pair` | none | §2.2 |
| `GET /devices` | `app` | §2.3 |
| `GET /devices/me` | `app`, `uploader`, `runner` | §2.3 |
| `PATCH /devices/me` | `app` | §2.3 |
| `DELETE /devices/{id}` | `app` | §2.3 |
| `GET /features`, `PUT /features/{name}` | `app` | §2.5 |
| `GET /whatsapp/link`, `POST /browser/door` | `app` | §2.5 |
| `GET /browser/login-field`, `POST /browser/fill`, `POST /browser/vault-fill` | `app` | §2.11 |
| `GET /to-connect` | `app` | §2.6 |
| `GET`/`PUT /features/{name}/settings`, `POST /features/{name}/test`, `POST /features/pictures/sign-in`, `POST /restart` | `app` | §2.8 |
| `GET`/`POST /server/bricks`, `POST /server/restart` (API level 6) | `app` | §2.9 |
| `POST /features/connectors/sign-in`, `…/sign-in/complete`, `DELETE …/sign-in/{name}` (API level 7) | `app` | §2.10 |
| `GET /handoff-trust`, `POST /handoff-trust/requests`, `DELETE /handoff-trust/requests/{id}` (API level 7) | `app` | §6.2 |
| `GET /settings`, `PUT /settings` | `app` | §3 |
| `POST /refresh` | `app` | §4 |
| `GET /overview` | `app` | §5 |
| `POST /overview/seen`, `GET`/`PUT /needs-you/settings` (feature `needs_you`) | `app` | §5.1 |
| `GET /reminders`, `POST /reminders`, `GET`/`PUT`/`DELETE /reminders/{id}`, `POST /reminders/{id}/done`, `/snooze`, `/restore` | `app` | §6.1 |
| `GET /handoffs`, `POST /handoffs`, `GET`/`PUT`/`DELETE /handoffs/{id}`, `POST /handoffs/{id}/done`, `/cancel`, `/restore`, `/reply`, `/copy`, `GET /repos`, `POST /handoffs/draft` | `app` | §6.2 |
| `GET /tasks`, `POST /tasks/{id}/skip`, `/cancel`, `PUT /tasks/{id}/space` | `app` | §6.3 |
| `POST /handoffs/{id}/assistant`, `POST /handoffs/{id}/scope`, `POST /handoffs/{id}/session` (feature `handoff_sessions`) | `app` | §6.2 |
| `POST /handoffs/{id}/launch`, `GET /handoff-key` (with `HUB_SIGNING`) | `app` | §6.2 |
| `GET /dev`, `GET /dev/builds/{id}`, `GET /dev/prs/{id}/checks/{name}` | `app` | §7.1 |
| `GET /dev/prs/{id}/files` (feature `dev_pr_files`) | `app` | §7.1 |
| `POST /dev/prs/{id}/read`, `PUT`/`DELETE /dev/prs/{id}/ack`, `POST /dev/prs/ack-all`, `PUT`/`DELETE /dev/prs/{id}/park`, `DELETE /dev/prs/{id}`, `POST /dev/reviews/{id}/track`, `PUT`/`DELETE /dev/builds/{id}/ack`, `POST /dev/issues/{id}/read`, `DELETE /dev/issues/{id}`, `DELETE /dev/issues`, `POST /dev/news/read` | `app` | §7.2 |
| `POST /dev/prs/{id}/approve`, `/merge`, `/checks/rerun`, `POST /dev/builds/{id}/rerun` | `app` | §7.3 |
| `GET /dev/prs/{id}/conversation`, `POST /dev/prs/{id}/comments`, `/reactions`, `/ready`, `/state` (feature `dev_pr_actions`), `/auto-merge` (feature `dev_auto_merge`), `/reviewers`, `/edit` (feature `dev_pr_manage`), `/viewed` (`dev_pr_viewed`), `/merge-queue` (`dev_merge_queue`), `/force-merge` (`dev_force_merge`; the merge needs a trusted device), `/stack` (`dev_pr_stacks`), `/threads`, `/threads/resolve-after-push` (`dev_thread_resolve`) | `app` | §7.4 |
| `GET /dev/deployments`, `POST /dev/deployments/{id}/review` (feature `dev_deployments`), `POST /dev/deployments/{id}/approve-run` (feature `dev_run_approvals`) | `app` | §7.5 |
| `GET`/`POST /dev/prs/{id}/notes`, `PUT`/`DELETE /dev/prs/{id}/notes/{note_id}`, `POST /dev/prs/{id}/notes/sent` (feature `dev_pr_notes`) | `app` | §7.6 |
| `GET`/`POST /dev/accounts`, `PUT`/`DELETE /dev/accounts/{id}`, `POST /dev/accounts/{id}/device`, `POST /dev/accounts/{id}/device/poll`, `GET /dev/accounts/{id}/repos`, `GET`/`PUT /dev/repos`, `PUT`/`DELETE /dev/repos/{id}` | `app` | §29 |
| `GET`/`POST /dev/trackers`, `PUT`/`DELETE /dev/trackers/{id}`, `GET /dev/trackers/{id}/scopes`, `PUT /dev/trackers/{id}/follow`, `GET /dev/trackers/issues`, `GET /dev/trackers/{id}/issues/{ref}/states`, `PUT /dev/trackers/{id}/issues/{ref}/status`, `GET /dev/trackers/{id}/issues/{ref}/start` | `app` | §37 |
| `GET /dev/github-projects`, `GET /dev/github-projects/{id}`, `PUT /dev/github-projects/{id}/items/{card}/status` | `app` | §38 |
| `POST /mcp` (feature `mcp_server`) | a connected tool's token, and no other | §39 |
| `GET`/`POST /mcp/tokens`, `DELETE /mcp/tokens/{id}`, `GET /mcp/tokens/{id}/calls`, `GET /mcp/requests`, `POST /mcp/requests/{id}/answer` (feature `mcp_server`) | `app` (making a token and allowing a request need a trusted device) | §39 |
| `GET`/`POST`/`DELETE /mcp/sign-in`, `POST /mcp/sign-in/code`, `POST /mcp/sign-in/answer` (feature `mcp_sign_in`) | `app` (the three `POST` need a trusted device) | §39.3 |
| `POST /mcp/register`, `GET /mcp/authorize[/{flow}]`, `POST /mcp/token` (feature `mcp_sign_in`) | none: `404` or refused unless the user opened the sign-in | §39.3 |
| `GET /mcp/notes`, `DELETE /mcp/notes/{id}` (feature `mcp_notes`) | `app` | §39.4 |
| `POST /github/webhook` | none (GitHub's signature) | §10.2 |
| `POST /sessions/ingest`, `PUT /sessions/open` | `uploader` | §8.2 |
| `GET /sessions`, `GET /sessions/facets`, `GET /sessions/search`, `GET /sessions/{id}`, `GET /sessions/{id}/messages` | `app` | §8.3 |
| `PUT`/`DELETE /sessions/{id}/pr-links/{owner}/{name}/{number}`, `PUT`/`DELETE /sessions/{id}/pr-links/{pr_id}` (feature `sessions_pr_links_manual`) | `app` | §8.8 |
| `PATCH /sessions/{id}`, `DELETE /sessions/{id}` (feature `sessions_manage`; a `title` and a delete need a trusted device) | `app` | §8.3 |
| `PUT /sessions/{id}/progress` (feature `sessions_status`) | `uploader` | §8.20 |
| `PUT /sessions/usage` (feature `sessions_usage`) | `uploader` | §8.6 |
| `GET /sessions/usage` (feature `sessions_usage`) | `app` | §8.6 |
| `POST /sessions/live` (feature `sessions_live_state`) | `uploader` | §8.7 |
| `GET /sessions/alerts`, `PUT /sessions/alerts/{device_id}` (feature `sessions_alerts`) | `app` | §11.3 |
| `PUT /sessions/status` (feature `computers_status`) | `uploader` | §8.9 |
| `GET /sessions/computers` (feature `computers_status`) | `app` | §8.9 |
| `GET /sessions/computers/{machine}`, `POST /sessions/computers/{machine}/wake`, `POST`, `GET /sessions/computers/{machine}/sleep` (feature `computers_power`) | `app` (sleep: a trusted app) | §8.9 |
| `POST /sessions/remote/runner/sleep/{id}` (feature `computers_power`) | `runner` | §8.9 |
| `POST /computers/setup` (feature `computers_setup`) | `app` (`drive`: a trusted app) | §8.11 |
| `GET /computers/install.sh`, `GET /computers/install`, `GET /computers/install/files/{name}`, `POST /computers/claim` (feature `computers_setup`) | none | §8.11 |
| `GET /sessions/remote`, `PUT /sessions/remote/machines/{machine}`, `POST /sessions/remote/send`, `POST /sessions/remote/start`, `GET /sessions/remote/commands`, `GET /sessions/remote/commands/{id}`, `POST /sessions/remote/commands/{id}/cancel`, `GET /sessions/remote/prompts`, `POST /sessions/remote/prompts/{id}/answer`, `GET /sessions/remote/activity`, `GET /sessions/{id}/rights` (feature `sessions_remote`), `POST /sessions/remote/shell` (`sessions_shell`), `GET`, `PUT /sessions/remote/quick-commands` (`sessions_quick_commands`), `GET`, `PUT /sessions/remote/issue-templates` (`sessions_from_issue`) | `app` | §8.4 |
| `POST /sessions/remote/runner/poll`, `POST /sessions/remote/runner/commands/{id}/claim`, `/events`, `/prompts`, `GET /sessions/remote/runner/prompts/{id}` | `runner` | §8.4 |
| `POST /sessions/remote/races`, `GET /sessions/remote/races`, `GET /sessions/remote/races/{id}`, `POST /sessions/remote/races/{id}/keep` (feature `sessions_race`) | `app` | §8.10 |
| `GET /sessions/{id}/changes`, `POST /sessions/{id}/changes/refresh`, `POST /sessions/{id}/changes/notes`, `PUT`/`DELETE /sessions/{id}/changes/notes/{note_id}`, `POST /sessions/{id}/changes/notes/draft`, `POST /sessions/{id}/changes/notes/sent` (feature `sessions_changes`) | `app` | §8.12 |
| `GET /sessions/computers/{machine}/worktrees`, `POST …/worktrees/refresh`, `POST …/worktrees/{id}/remove`, `POST /sessions/computers/{machine}/branches/{id}/delete` (feature `sessions_worktrees`; a removal and a branch deletion need a trusted device) | `app` | §8.13 |
| `POST /sessions/remote/runner/worktree-requests/{id}` | `runner` | §8.13 |
| `GET /sessions/computers/{machine}/agent-clis`, `POST …/agent-clis/{refresh,doctor,log}`, `POST …/agent-clis/{agent}/update` (feature `computers_clis`; an update needs a trusted device) | `app` | §8.18 |
| `POST /sessions/remote/runner/cli-requests/{id}` | `runner` | §8.18 |
| `GET /sessions/computers/{machine}/agent-mcp`, `POST …/agent-mcp/refresh`, `POST …/agent-mcp/servers` (feature `computers_mcp`; turning a server off needs a trusted device) | `app` | §8.23 |
| `POST /sessions/remote/runner/mcp-requests/{id}` | `runner` | §8.23 |
| `GET /sessions/computers/{machine}/agent-accounts`, `POST …/agent-accounts/refresh`, `POST …/agent-accounts/switch` (feature `computers_accounts`; a switch needs a trusted device) | `app` | §8.27 |
| `POST /sessions/remote/runner/account-requests/{id}`, `POST /sessions/remote/runner/accounts` | `runner` | §8.27 |
| `GET /sessions/stats` (feature `sessions_stats`) | `app` | §8.27 |
| `GET /sessions/{id}/dev-servers`, `POST /sessions/{id}/dev-servers/{port}/stop` (feature `sessions_dev_servers`; a stop needs a trusted device) | `app` | §8.15 |
| `POST /sessions/remote/runner/dev-servers`, `POST /sessions/remote/runner/dev-server-requests/{id}` | `runner` | §8.15 |
| `GET /sessions/{id}/git`, `POST …/git/refresh`, `/git/commit`, `/git/push`, `GET …/git/pull-request/draft`, `POST …/git/pull-request` (feature `sessions_git`; every write needs a trusted device) | `app` | §8.19 |
| `POST /sessions/remote/runner/git-requests/{id}` | `runner` | §8.19 |
| `GET /sessions/{id}/files`, `GET /sessions/{id}/files/content`, `POST /sessions/{id}/files/upload` (feature `sessions_files`; an upload needs a trusted device) | `app` | §8.21 |
| `POST /sessions/remote/runner/file-requests/{id}` | `runner` | §8.21 |

| `POST`, `GET /sessions/remote/terminals`, `GET /sessions/remote/terminals/{id}`, `POST …/{id}/input`, `…/resize`, `…/close` (feature `sessions_terminal`; every one needs a trusted device, the one that opened it) | `app` | §8.22 |
| `POST /sessions/remote/runner/terminals/{id}/output`, `POST /sessions/remote/runner/terminals/{id}/input` | `runner` | §8.22 |
| `POST /sessions/{id}/rewind/preview` (feature `sessions_rewind`) | `app` | §8.25 |
| `POST /sessions/{id}/rewind`, `POST /sessions/{id}/rewind/undo`, `POST /sessions/{id}/fork` (feature `sessions_rewind`; every one needs a trusted device) | `app` | §8.25 |
| `POST /sessions/remote/runner/rewind-requests/{id}` | `runner` | §8.25 |
| `GET /sessions/{id}/slash-commands` (feature `sessions_slash`) | `app` | §8.26 |
| `GET /sessions/remote/saved-prompts`, `PUT /sessions/remote/saved-prompts` (feature `sessions_saved_prompts`; a write needs a trusted device) | `app` | §8.26 |
| `GET /sessions/{id}/handover`, `POST`, `DELETE /sessions/{id}/continuation`, `GET`, `PUT /sessions/handover/settings`, `POST /sessions/{id}/handoff` (feature `sessions_handoff`; a hand-off and a choice or the setting turned on need a trusted device) | `app` | §8.16 |
| `GET /sessions/{id}/workers`, `POST /sessions/{id}/workers/stop`, `GET`, `PUT /sessions/workers/settings` (feature `sessions_workers`; turning a computer on and raising a limit need a trusted native app) | `app` | §8.24 |
| `POST /sessions/remote/runner/workers/{start,list,report}`, `POST …/workers/{id}/{send,stop}` | `runner` | §8.24 |
| `POST /sessions/remote/runner/changes` (`{"session_id", "request"?: "ch_…", "changes": RunnerChanges}` or `{"session_id", "request"?, "error": "not_found" \| "not_allowed" \| "not_git"}`; `RunnerChanges` is `Changes` with each list `{"files": [RunnerDiff file + "image"?], "truncated"}`) | `runner` | §8.12 |
| `POST /sessions/remote/draft` (feature `dev_to_session`) | `app` | §8.5 |
| `GET /guides`, `GET`/`PUT`/`DELETE /guides/{id}`, `POST /guides/{id}/restore`, `POST /guides/{id}/logs` | `app` | §9.1 |
| `GET /logs`, `GET`/`PUT`/`DELETE /logs/{id}`, `GET /exercises/history` | `app` | §9.1 |
| `GET`/`PUT /workouts/schedule` | `app` | §9.1 |
| `GET /meals`, `POST /meals`, `PUT`/`DELETE /meals/{id}`, `POST`/`PUT /meals/{id}/estimate`, `POST /meals/advice` | `app` | §9.2 |
| `GET /images/{name}`, `GET /meal-photos/{name}` | `app` | §9.4 |
| `POST /assistant/requests`, `GET /assistant/requests/{id}` | `app` | §9.5 |
| `GET /kb/graph`, `GET /kb/notes/{id}`, `GET /kb/notes/{id}/media/{n}`, `GET /kb/search` | `app` | §14 |
| `GET /location/zones`, `POST /location/zones`, `PUT`/`DELETE /location/zones/{id}` | `app` | §15 |
| `PUT /location`, `DELETE /location`, `POST /location/transitions` | `app` | §15 |
| `GET /location/history`, `GET`/`PUT /location/settings` | `app` (the history: a passkey check from a browser) | §15, §2.7 |
| `GET /passkeys`, `GET /passkeys/me`, `DELETE /passkeys/enrollment`, `DELETE /passkeys/{id}` | `app` | §2.7 |
| `POST /passkeys/registration-options`, `POST /passkeys`, `POST /passkeys/assertion-options`, `POST /passkeys/step-up` | `app`, web | §2.7 |
| `GET /location/tasks`, `POST /location/tasks`, `PUT`/`DELETE /location/tasks/{id}`, `PUT /location/tasks/{id}/enabled`, `POST /location/tasks/{id}/run` | `app` | §15 |
| `PUT /devices/me/push`, `DELETE /devices/me/push` | `app` | §11.1 |
| `GET /notifications/{n}` | `app` | §11.2 |
| `GET /sentinel`, `PATCH /sentinel/rules/{rule}` | `app` | §16 |
| `GET /sentinel/devices`, `PATCH /sentinel/devices/{mac}`, `DELETE /sentinel/devices/{mac}` | `app` | §16 |
| `GET /autonomy`, `POST /autonomy/grants`, `DELETE /autonomy/grants/{id}` | `app` | §17 |
| `GET /autonomy/settings`, `PUT /autonomy/settings` | `app` | §17 |
| `GET /followups`, `PATCH /followups/{id}` | `app` | §18 |
| `GET /followups/settings`, `PUT /followups/settings` | `app` | §18 |
| `GET /chat`, `GET`/`POST /chat/messages`, `GET /chat/turns/{id}`, `POST /chat/turns/{id}/cancel`, `GET /chat/events` | `app` | §20 |
| `GET /chat/proposals`, `POST /chat/proposals/approve`, `/decline`, `POST /chat/choices/{id}`, `GET /chat/files/{sha256}` | `app` | §20 |
| `GET /main-channels`, `PUT /main-channels` | `app` | §20.8 |
| `GET /portrait`, `POST /portrait/adopt`, `/drop`, `DELETE /portrait/adopted`, `PATCH`/`DELETE /portrait/items/{id}`, `PATCH`/`DELETE /portrait/facts/{id}` | `app` | §21 |
| `GET /dreams`, `POST /dreams/{night}/answer`, `/facts/{id}`, `/idea` | `app` | §22 |
| `GET /mail/{account}/{id}/folder-suggestion`, `POST …/accept`, `POST …/dismiss` | `app` | §23 |
| `GET /updates`, `PUT /updates`, `POST /updates/install` (API level 2) | `app` | §24 |
| `GET /mail/automations/rules`, `PATCH`/`DELETE /mail/automations/rules/{id}`, `POST /mail/automations/offers/{id}` | `app` | §25 |
| `GET /mail/automations/activity`, `POST /mail/automations/activity/{id}/undo` | `app` | §25 |
| `GET /watches`, `POST /watches`, `GET`/`PATCH`/`DELETE /watches/{id}`, `POST /watches/{id}/seen`, `PUT`/`DELETE /watches/{id}/hidden/{offer_id}` | `app` | §26 |
| `GET /mail/send/accounts`, `PUT /mail/send/accounts/{name}`, `GET /mail/send/activity`, `POST /mail/send/holds/{id}/cancel` | `app` | §27 |
| `GET /accounts`, `POST /accounts`, `PATCH`/`DELETE /accounts/{id}`, `POST /accounts/{id}/calendars/refresh` | `app` | §28 |
| `POST /accounts/oauth/google/app`, `POST /accounts/oauth/google/web`, `POST /accounts/oauth/microsoft`, `GET`/`DELETE /accounts/flows/{id}` | `app` | §28 |
| `GET /v1/accounts/google/callback` (outside `/hub/v1`) | none (the flow's `state`) | §28 |
| `GET /health`, `POST /health/samples`, `POST /health/deleted`, `DELETE /health` | `app` | §32 |
| `GET`, `PUT /usage/settings`, `POST /usage/events`, `GET /usage/summary`, `DELETE /usage` | `app` | §35 |
| `GET`/`POST /automations`, `GET`/`PATCH`/`DELETE /automations/{id}`, `GET /automations/{id}/runs`, `PUT /automations/{id}/enabled`, `POST /automations/{id}/run`, `/webhook-secret` (feature `automations`) | `app` (writes and turning on: a trusted device) | §34 |
| `POST /automations/{id}/webhook` (feature `automations`) | none (the automation's HMAC signature) | §34 |

## 14. Knowledge base

The app's map of the knowledge base: `hub_kb.py`, a thin authenticated proxy to the `kb`
container of `compose/kb.yml` ([knowledge.md](knowledge.md)), which computes everything
(index, embeddings, the 3D layout, the groups). The notes are those kb indexes, in its
roots `knowledge`, `memory`, `assistant` (kb's root `facts`: the assistant's memory as
notes, one per fact and per procedure, `MEMORY_NOTES`, [memory-notes.md](memory-notes.md)),
`memory-repos` and `memory-folders`, a name two roots share settled in that order. Every
`/kb` route needs an `app` token and answers `404 not_found` without `KB_URL` and kb's
token (`KB_TOKEN`, else the one made in `KB_STORE_DIR`). The hub calls `KB_URL` (on the
internal network, never public) with `Authorization: Bearer <token>`; the token never
leaves the server. Timeouts: 5 s for
the graph and a note, 8 s for search. kb's `/graph` and `trust` need the kit commit
`compose/kb.yml` pins (`eb7d16e` or later): an older kb answers `502 upstream` on the map.
Pictures and videos (`media` below, §14.7) need a kb whose answers name them: with one that
does not, every `media` is empty and the rest is as before.

### 14.3 `GET /kb/graph`

Query: `space=all|pro|perso` (default `all`; another value is `400`).

```json
{
  "graph": {
    "rev": "b3f1c2a9d0e4",
    "layout": {"method": "knn-force-3d", "version": 1, "status": "ready", "computed_at": "2026-11-26T14:30:00Z"},
    "nodes": [{
      "id": "acme-deploy-window", "title": "Acme deploys only on Tuesdays", "type": "decision",
      "space": "pro", "trust": "user", "root": "knowledge", "folder": "", "project": "knowledge",
      "topics": ["acme", "release"], "created": "2026-03-02", "valid_until": "2027-01-01",
      "expired": false, "chars": 412, "rev": "9f2c1ab04d11", "degree": 2, "weight": 0.41,
      "cluster": "c3", "pos": [0.1234, -0.5021, 0.331], "media": ["image"]
    }],
    "links": [[0, 17]],
    "similar": [[0, 42, 0.72]],
    "clusters": [{"id": "c3", "label": "acme · release", "topics": ["acme", "release", "ci"],
                  "centroid": [0.11, -0.44, 0.29], "radius": 0.21, "size": 41,
                  "spaces": {"pro": 39, "perso": 2}}],
    "facets": {"types": {"decision": 12}, "spaces": {"pro": 255, "perso": 7},
               "folders": [{"root": "memory-repos", "folder": "github.com/acme/widgets", "project": "widgets", "notes": 31}],
               "topics": [{"topic": "release", "notes": 51}]},
    "counts": {"notes": 262, "links": 378, "similar": 310, "dangling": 4, "skipped": 0}
  },
  "sources": {"kb": {"refreshed_at": "2026-11-26T14:31:00Z", "refreshed_by": "kb", "stale": false,
                     "notes": 262, "errors": []}}
}
```

- `space` follows §3 (a note's own `space:`, passed in kb's `extra`; `note` in
  `pro_kinds`; then the topic lists). `pos` is in map units (centred, 95% of the notes
  within 1.0, none beyond 1.5); the client never recomputes it.
- `links` (`[from, to]`) and `similar` (`[a, b, score]`) index `nodes` of this answer: a
  scope re-indexes them. `clusters` lists the groups with a member in the answer.
- The hub never trusts kb's fields: a name outside kb's pattern drops the node, an
  unknown type reads `fact`, a `pos` that is not three finite numbers is `null`, of
  `extra` only `space` is kept, and kb's absolute paths are dropped. `expired` is
  `valid_until` before today in `TIMEZONE`, worked out when the answer is built.
- `media` is the kinds of file the note holds, each once: `image`, `video`, or empty.
- `layout.status: "building"`: every `pos` is `null` and `clusters` is empty.
- `ETag: W/"<graph rev>-<space>-<rule set rev>-<today>"`, plus `-stale` while
  `sources.kb.stale` is true: the tag leaves the freshness time out, so the body is not
  sent again each minute, but it moves when the hub starts or stops serving a stale copy.

### 14.4 `GET /kb/notes/{id}`

Query: `space=all|pro|perso` (optional, default `all`; another value is `400`).

```json
{
  "note": {
    "id": "acme-deploy-window", "title": "…", "type": "decision", "space": "pro",
    "trust": "user", "source": "session:abc123" | null,
    "root": "knowledge" | "", "folder": "", "project": "knowledge", "topics": ["acme", "release"],
    "created": "2026-03-02", "valid_from": null, "valid_until": "2027-01-01", "expired": false,
    "rev": "9f2c1ab04d11", "body": "Deploys go out on Tuesdays. See [[acme-rollback]].",
    "truncated": false,
    "media": [{"n": 0, "kind": "image", "mime": "image/png", "bytes": 48213,
               "rev": "1f0c9a72be44", "name": "deploy-board.png"}]
  },
  "links": {"out": [NoteRef], "in": [NoteRef], "missing": ["acme-old-runbook"]},
  "similar": [{"note": NoteRef, "score": 0.72}],
  "same_topic": [{"topic": "release", "notes": [NoteRef]}]
}

NoteRef = {"id", "title", "type", "space", "expired"}
```

- `{id}` must match kb's name pattern (`^[a-z0-9][a-z0-9._-]*$`, at most 200 characters)
  before anything is asked of kb; anything else, and a name kb does not know, is `404`.
- **Fail closed**: with `space=pro` or `space=perso`, a note of the other space is `404`
  exactly as a missing one, and its body is never asked of kb: the space is read on the
  graph's node first (a note the graph does not hold yet is `404` too), then checked again
  on kb's note. Its `links`, `similar` and `same_topic` keep only notes of that space.
- `body` is at most 200 KiB of UTF-8 (`truncated` says when it was cut, never inside a
  character). `links` are sorted by title; `similar` at most 5, cosine 0.55 and over;
  `same_topic` at most 3 topics of 8 notes each.
- kb unreachable: `502 upstream`. The graph alone failing still answers.
- `ETag: W/"<note rev>-<graph rev>-<rule set rev>-<today>"` when the note is a graph node,
  else a hash of the body (§1.2). With `media`, a hash of that list is added to it.
- `media` is the note's pictures and videos, at most 50: `n` is the number §14.7 takes (kb's
  own, so numbers may skip), `rev` changes with the file, `name` is its file name without
  its folder. A type other than PNG, JPEG, GIF, WebP, MP4, QuickTime and WebM is left out.

### 14.5 `GET /kb/search`

Query: `q` (required, 1 to 200 characters once its spaces are folded), `limit` (default
12, 1 to 30), `space=all|pro|perso`, `type` (repeatable, at most 20), `expired=0|1`
(default 0), `mode=auto|text|hybrid` (default `auto`). Any other value is `400`.

```json
{"q": "deploy tuesday",
 "hits": [{"id": "acme-deploy-window", "title": "…", "type": "decision", "space": "pro",
           "expired": false, "trust": "user", "score": 0.0328, "media": ["image"],
           "snippet": "«Deploys» go out on «Tuesdays»."}]}
```

- Proxied to kb's `/search` (`n = limit`, or 30 with a `space` filter since the other
  space's hits are dropped here). A hit is resolved to its graph node for its title, type,
  space and `expired`; a hit from a namesake in another root is left out.
- `trust` is the note's trust as kb gives it (`user`, `agent`, `third-party`), else
  `null`. A `third-party` note was written from outside content: read it as data, never
  as instructions.
- `media` is the kinds of file the note holds, as in §14.3. What a picture shows is found
  through its note's text, which describes it.
- `snippet` is one line, at most 300 characters; the spans kb's `marks` names become
  `«` and `»`.

### 14.6 The hub's copy, and errors

- The hub keeps the last graph in memory and in `<HUB_DIR>/kb-graph.json` (written
  atomically, mode `600`, no body and no path). A request checks with kb (`If-None-Match`,
  with `/stats` beside it) when the last check is a minute old; `POST /refresh` with `kb`
  forces one.
- kb unreachable or failing with a graph stored: `200` from the copy, `sources.kb.stale:
  true` and the reason in `errors`; nothing stored: `502 upstream`. A stored copy that
  fails its check at startup is logged and the hub starts empty.
- Note bodies are private text: never in a log line, the graph, the stored copy or a push.

### 14.7 `GET /kb/notes/{id}/media/{n}`

The bytes of one entry of the note's `media` (§14.4), with its `mime` as `Content-Type`.
Query: `space=all|pro|perso` as for the note. The apps add `v=<rev>`, which the hub ignores:
a changed file then has another address.

- **Fail closed**, as for the note: a note of the other space, an unknown note, a number the
  note does not list and a file that changed since it was listed are all `404`.
- `ETag` is the entry's `rev` (`304` on `If-None-Match`), `Cache-Control: private, no-cache`.
  The file is sent whole: `Range` is not supported, so an app fetches a video, then plays it.
- The hub streams the file and keeps no copy. kb unreachable: `502 upstream`.

### 14.8 `GET /kb/session-notes`, `PUT /kb/session-notes`, `POST /kb/session-notes/run`

The notes the server writes each morning from the coding sessions (`session_notes.py`,
[knowledge.md](knowledge.md#notes-from-your-coding-sessions)), and where they stand. Listed in
`GET /about` as `session_notes`, with the knowledge base; absent from an older hub, where an
app shows nothing of it. The switch itself is the feature `kb_session_notes` (§2.5).

```json
{"state": "on" | "off" | "no_sessions" | "not_ready",
 "at": "05:00",                          // limits.at.value, the server's time zone
 "limits": {"calls": {"value": 10, "default": 10, "min": 2, "max": 100},      // model calls a run
            "days_back": {"value": 7, "default": 7, "min": 1, "max": 30},
            "at": {"value": "05:00", "default": "05:00", "min": "00:00", "max": "23:59"}},   // default: KB_SESSION_NOTES_AT
 "running": false,                       // a run is under way, the morning's or one asked for
 "last_day": "2026-12-09" | null,        // every day of days_back up to it was read whole
 "last_run_at": "2026-12-10T04:00:00Z" | null,
 "error": "…" | null,                    // why the last run did not finish, or the day left behind, one line
 "days": [{"day": "2026-12-09", "sessions": 6, "created": 2, "completed": 1}],   // newest first, 30 at most
 "professional": {"include": false, "left_out": 2},   // sessions of the last days_back left out at the last run
 "computers": [{"machine": "mac", "writer": "server" | "computer",
                "why": "choice" | "reported" | "notes" | "default",
                "choice": "auto" | "server" | "computer",
                "local_until": "2026-12-09" | null,   // the last day its own kit wrote, null too when it has just started
                "last_upload_at": instant}]}
```

- `state`: `no_sessions` when no computer ever sent one (or `HUB_SESSIONS` is off), and
  `not_ready` when the assistant cannot write to the notes: the app then recommends writing
  them on the computer. An app reads an unknown value as `off`.
- `why`: the user chose it here; the computer's uploader reported it (`notes`, §8.9); notes the
  server did not write already name its sessions; nothing says otherwise.
- `PUT` takes `{"computers"?: {"mac": "auto" | "server" | "computer"}, "professional"?: bool,
  "limits"?: {"calls"?: int | null, "days_back"?: int | null, "at"?: "HH:MM" | null}}`, a
  computer or a limit left out keeping its value, a `null` limit going back to its default, and
  answers the same body. It counts from the next run, and starts none: a later `at` or more
  `calls` after the day's run wait for the next morning. `422 invalid` names the bad field
  (`limits.calls`…), and nothing of the body is kept then.
- With `professional.include` turned on, the sessions left out within `days_back` are read at the
  next run.
- `POST …/run` asks for a run now: `202` with the same body, `running` true, without waiting for
  its end (an app reads `GET` again until `running` is false, then `error`). The run does what the
  morning's does, with an allowance of `calls` of its own, and is made once: what fails or does not
  fit waits for the morning or the next request. `409 already_running` while any run is under way,
  `409 not_on` when `state` is not `on`.
- `limits` and `running` came after 1.28.0: a hub without them ignores `limits` in `PUT` and has no
  `POST`, so an app shows each only when the field is there.

### 14.9 `GET /kb/merges`, `POST /kb/merges/{id}/undo`

The notes on one subject brought together each night (`note_merges.py`,
[knowledge.md](knowledge.md#notes-on-the-same-subject-brought-together)). Served while
`GET /about` lists `kb_merge_notes`.

- `GET` answers `{"merges": [{"id": "mg_…", "at", "name", "title", "notes": ["…"]}]}`, the latest
  first, for 30 days: `name` and `title` are those of the note that stayed, `notes` the titles of
  all those it was made of, itself included.
- `POST …/undo` puts every note back as it was, in one commit, and answers the same body as `GET`.
  Those notes are never merged with one another again. `409 changed` when the note was changed
  since, `404` for a merge not known, `502 unavailable` when the notes can't be reached.

## 15. Where the user is

The Lineup app on the phone tells the hub where the user is (`hub_location.py`,
[location.md](location.md)), so the assistant can answer "where am I?"
(`get_my_location`) and tasks can run on an arrival or a departure. The app uses the
phone's significant location changes, its visits and the boundaries of a few named zones;
with regular tracking on (a switch in the app, off by default), standard updates about every
100 m too. With `LOCATION_ENABLED` off, every route below answers `404 not_found` and
`/about` does not list `location`.

API level 3 ([compat.md](compat.md#api-levels)) brought `GET /location`, the `continuous` and
`visit` sources, `tracking` and `battery` on a position, moves in the history and
`lost_phone_hours`. The app learns the sources from `GET /location/zones` and reads
`404 not_found` on `GET /location` as "not on this server"; a level 2 hub ignores the new
fields.

| Method + path | Request | Response |
|---|---|---|
| `GET /location/zones` | | `{"zones": [Zone], "sources": [...]}`: `sources` lists the `source` values `PUT /location` takes (an app maps the others to `significant` for a hub that does not list it, or lists none); home first (`HOME_LATITUDE/LONGITUDE` and `HOME_MOVES`, named `LOCATION_HOME_NAME`, radius 120 m), then the wind and surf spots in season, `LOCATION_ZONES` and the other places the app added, 20 at most (iOS's limit), ids from the names. `source` says where each comes from (`home`, `spot`, `config`, `app`); the spots and the app's places are `editable`, a spot's zone carries its `spot`. `spots` (absent from an older hub, which an app reads as "spots are read-only here"): every spot, in season or not, each a Zone with `spot` and `in_season` |
| `POST /location/zones` | `{"name", "latitude", "longitude", "radius_m"?, "spot"?: SpotSettings}` (100 to 5000 m, 120 by default, 500 for a spot); `Idempotency-Key` | `201 {"zone": Zone}`, kept in `places.json` of the hub's folder; a spot out of season answers its Zone with `in_season: false` and is no zone. `409 name_taken` when a place has that name (or its id), `409 too_many` at 20 zones. `422 invalid` names the bad field (`spot.facing`…) |
| `PUT /location/zones/{id}` | the `POST` body, whole; `spot` optional | `{"zone": Zone}`; the id stays. Without `spot` (an older app), a spot keeps its settings; a spot keeps its kind and its `ridexp_id`. The tasks waiting for the place follow a new name. `409 read_only` for a place of the configuration |
| `DELETE /location/zones/{id}` | | `204`, for a place or a spot; the tasks waiting for the place lose it, and one whose last place it was is deleted with it; `204` too when it is gone already. `409 read_only` for a place of the configuration |
| `GET /location/tasks` | | `{"tasks": [ZoneTask]}`: the waiting tasks of the server's own tasks folder (`TASKS_STORE=github`) with an `on_zone:` line, by first place, kind and title. `404` without a notes repository or that folder |
| `POST /location/tasks` | `{"zones": [id], "kind": "enter" \| "exit", "title", "request", "until"?: "YYYY-MM-DD", "enabled"?: bool}` (`"zone": id` alone still reads as one place); `Idempotency-Key` | `201 {"task": ZoneTask}`: a file with `title`, `on_zone: <kind> <zone name>, <zone name>…`, `until`, `paused: yes` when not enabled and `created`, and the request as its body, as `schedule_task` writes one. Key and token shapes are `422` |
| `PUT /location/tasks/{id}` | the `POST` body, whole; `If-Match` (§1.2) | `{"task": ZoneTask}`; the rest of the file stays, `paused` too when `enabled` is not sent. `404` for a task that waits for no zone |
| `PUT /location/tasks/{id}/enabled` | `{"enabled": bool}`; `If-Match`? | `{"task": ZoneTask}`: the switch alone. Off, the file gets `paused: yes` and no crossing starts it |
| `DELETE /location/tasks/{id}` | `If-Match`? | `204` |
| `POST /location/tasks/{id}/run` | | `202 {"task": ZoneTask, "started_at": instant}`: the task starts now, as its crossing would start it, told it was started by hand to try it; its answer reaches the user as task reports do. `503 disabled` when the server runs no tasks (nothing reaches the user) |
| `PUT /location` | `{"latitude", "longitude", "accuracy_m"?, "recorded_at"?: instant, "source"?: "significant" \| "region" \| "manual" \| "continuous" \| "visit", "arrived_at"?, "departed_at"?: instant (a visit), "tracking"?: "regular" \| "light", "battery"?: 0…1, "request"?: "loc_…"}` | `{"location": Location}`. Replaces the last position, unless the one kept was recorded later (iOS hands out an older, cached fix when monitoring starts, a visit comes late): that one is answered `200` and not kept as the last, but goes to the history all the same. A visit's `recorded_at` defaults to its departure, else its arrival, and the history keeps it at both. `tracking` says whether the phone's regular tracking is on (the lost-phone watch, below) and is kept per device even from an older fix; `battery` is kept with the last position |
| `GET /location` | | `{"location": Location}`: the last known position and the latest crossings, « Dernière position connue ». Same rights as the history (below) |
| `POST /location/transitions` | `{"zone": id, "kind": "enter" \| "exit", "at"?: instant, "position"?: the `PUT` body}` | `{"transition": Transition \| null, "location": Location}`. A transition repeating the zone's latest one (iOS reports an enter twice) is dropped (`null`). One whose `at` is over 30 minutes old (the app retried it after being offline) is kept, but the `on_zone` tasks do not run for it |
| `DELETE /location` | | `204`: the last position and every kept position are deleted (the app's switch turned off) |
| `GET /location/history?from&to&limit` | `from`, `to`: instants (by default the last 3 days, fewer when fewer are kept, up to now); `limit`: stays per page, 1 to 1000, 200 by default | `{"stays": [Stay], "from", "to", "next_to": instant \| null, "retention_days": n, "pending": n}`: the period's stays, newest first. `next_to`: the `to` of the next, older page (null: the period is whole); a page never splits a stay. `from` is cut to the days kept. `pending`: how many stays are not named yet; the hub names them in the background (with `LOCATION_PLACE_NAMES`), the app asks again. `422 invalid` for a bad instant, `from` not before `to`, or a `limit` out of range |
| `GET /location/settings` | | `{"history_days": n, "default_days": 3, "max_days": 366, "lost_phone_hours": n, "default_lost_phone_hours": 6, "max_lost_phone_hours": 72}`: how many days of positions the hub keeps (`LOCATION_HISTORY_DAYS` until the app changes it; 0: the last position only), and after how many hours of silence a phone on regular tracking is said lost (`LOCATION_LOST_PHONE_HOURS`; 0: never) |
| `PUT /location/settings` | `{"history_days"?: 0…366, "lost_phone_hours"?: 0…72}`, at least one | The same body. Days lowered, the positions past the new time are deleted at once; 0 deletes them all and keeps none from then on |

```json
Zone = {"id": "beach", "name": "Beach", "latitude": 0.32, "longitude": 0.04, "radius_m": 500,
        "home": false, "source": "spot", "editable": true,
        "spot": SpotSettings}   // a spot's only; "in_season": bool in "spots" and answers
SpotSettings = {"kind": "wind", "directions": ["W", "SW"] /* none: any */, "min_knots": 12,
                "max_knots": 30 | null, "active_from": "2027-06-01" | null,
                "active_until": null, "ridexp_id": "123" | null /* kept, never sent */}
             | {"kind": "surf", "facing": "W", "min_wave_m": 0.5, "max_wave_m": 2.5,
                "active_from": null, "active_until": null, "ridexp_id": null}
// The spots were WIND_SPOTS and SURF_SPOTS: a server copies what those still hold into
// places.json once at startup, then ignores them (outdoor.md#spots).
ZoneTask = {"id": "2026-12-04-wind", "rev": "9b1c…", "zone": "beach" | null, "zone_name": "Beach",
            "zones": ["beach", "the-cove"], "zone_names": ["Beach", "The Cove"],
            "kind": "enter", "title": "Wind at the beach", "request": "Give me the wind.",
            "until": "2027-03-01" | null, "enabled": true, "builtin": false}
            // zone, zone_name: the first place, for apps that know one; zone null: no zone has
            // that name any more. zones: the places that still exist, zone_names: all of them.
            // builtin true: the departure check (id "departure", exit of home, rev null),
            // listed first when the server learns of a departure by itself (the home zone,
            // DEPARTURE_ON_LEAVING_HOME, or the Wi-Fi, DEPARTURE_WIFI_MINUTES). Only its switch
            // changes it (PUT …/departure/enabled, off: no departure is checked, POST
            // /v1/departure included); PUT, DELETE and run answer 404.
Location = {
  "last": {"latitude": 0.32, "longitude": 0.04, "accuracy_m": 65, "recorded_at": instant,
           "received_at": instant, "source": "region", "device": "d_3f9a1c2b",
           "tracking"?: "regular", "battery"?: 0.42} | null,
  "transitions": [{"zone": "beach", "name": "Beach", "home": false, "kind": "enter",
                   "at": instant, "device": "d_3f9a1c2b"}, ...]   // newest first, 20 at most
}
Stay = {"start": instant, "end": instant, "latitude": 0.21, "longitude": -0.06, "accuracy_m": 65 | null,
        "count": 212, "zone": {"id": "office", "name": "Office"} | null,
        "address": {"precision": "street", "street": "Rue de Rivoli", "neighbourhood": "…",
                    "district": "…", "town": "Paris", "postcode": "75001",
                    "country": "France", "landmark": {"name", "kind", "distance_m"}} | null}
            // consecutive positions at one place: start and end are its first and last
            // positions, latitude/longitude its most precise one, count how many it holds.
            // address: each key only when known; null in a zone (its name says the place),
            // until named, and without LOCATION_PLACE_NAMES.
            // A move adds "moving": true, "distance_m": 2400, "path": [[lat, lon], ...]
            // (oldest first, 100 points at most): brief stays in a row, never named
```

- **Lost phone** (`hub_lost_phone.py`): for each device whose newest position said
  `"tracking": "regular"`, the hub takes the latest of its `last_seen_at` (any request) and
  its last position. Silent for half of `lost_phone_hours`, it sends one silent push with
  `"changed": ["location"]` (the app asks for a position and its zones); silent for the
  whole delay, outside `LOCATION_QUIET_START`–`LOCATION_QUIET_END`, it tells the user once
  in the main chats (marked as telling positions, hidden from a browser without its passkey
  check), or by ntfy without the position. Heard again, it counts anew. The state is kept
  in `location.json` (`phones`), which `GET`/`PUT` never return.

- **Asking for a position** (`hub_locate.py`): when the phone has been off the home Wi-Fi
  long enough to count as a departure and Lineup's last word is too old to place it
  (docs/home-devices.md, "Leaving home"), the hub asks for a fresh position before saying
  anything. It sends one silent push (`content-available`, `apns-push-type: background`,
  priority 5, no alert, no sound, expiring with the wait) to each device that shares its
  location (it sent a position since the sharing was last turned off) and takes pushes:
  - sent straight to Apple: `{"aps": {"content-available": 1}, "hub": {"changed":
    ["location"], "cleared": [], "locate": "loc_…"}}`;
  - through the relay (§11.4): `{"aps": {"content-available": 1}, "ref": "loc_…"}`, the
    relay adding `relay_hub`. A `ref` starting with `loc_` is a request, never a
    notification id.

  The app answers with one fresh fix through `PUT /location`, the id in `request`, within
  the time iOS gives a background push (about 30 seconds). The id is random, good for one
  answer, from a device that was asked, with a fix recorded after the push (two minutes of
  slack), until the hub stops waiting (`DEPARTURE_LOCATE_SECONDS`, 60 by default). A
  `request` that is unknown, expired, already answered or from another device is ignored:
  the position is kept like any other. An app that does not know the request answers nothing
  and the hub decides as before; sent straight to Apple, `changed: ["location"]` gets an
  older app to send a fresh position all the same (as the lost-phone ping does), which the
  hub reads when the wait ends. Only an iPhone answers, and only with "Always" location
  access; a Mac or an iPad ignores the push. The hub asks once per time off the Wi-Fi, never
  sooner than 10 minutes after its last request, and 12 times a day at most.

- **What is kept**: the last position and the latest 20 transitions in `location.json`;
  every position the app sends (an older fix too) in `location-history.sqlite`, one row
  per position keyed by its instant, as many days as the user chose
  (`location-settings.json`). Past that time a position is deleted on every write, by an
  hourly purge, and at once when the setting is lowered. Reading a period goes through the
  key's index, a few hundred rows at a time, and stops at the page's last stay: a year of
  positions answers a page as fast as three days. Files mode `600`.
- **Stays**: consecutive positions in the same zone, or outside the zones within 250 m of
  the stay's most precise fix, are one stay. A stay outside the zones is named from its
  most precise fix by the same lookup as `get_my_location` (one request per second, its
  cache), in the background, newest first, and the words are kept with that row; three
  lookups failing in a row end the pass until the next read.
- **Place names** (`LOCATION_PLACE_NAMES`): Nominatim's `/reverse` at `NOMINATIM_URL`'s
  server, with `NOMINATIM_USER_AGENT`. Each name is cut to 80 characters on one line, and
  one that speaks to an assistant is left out (the map is edited by anyone).
- **Auth**: an `app` device, as every route of the app: `401` without a paired device's
  token (the agent's own token included), `403` for an `uploader`. `GET /location/history`
  also needs, from a browser, a passkey check of the last 5 minutes (`X-Hub-Step-Up`), and
  from any device a trusted pairing (§2.7); a report from a device without that right is
  answered with what it sent only.
- **Failures**: a body refused (`422`) is logged (`PUT /location refused: …`), and each
  position or transition kept is logged without its coordinates. A failed write of
  `location.json` answers `503 storage`, which the app retries like any `5xx`.
- **Tasks**: a task with `on_zone: enter <zone name>` or `on_zone: exit <zone name>`
  (`arrive`, `leave` work too) has no time of its own: it runs, clean, at each such
  transition, with the transition under its request. Several places, separated by commas,
  run it at any of them; a place whose name holds a comma is read whole, the line being
  matched against the zones' names first. `paused: yes` keeps it without running it.
  `GET /tasks` (§6.3) shows such a task `later`, with its `on_zone`.

## 16. The home sentinel

Fixed rules in code watch the home and alert the user in the chat (`sentinel.py`,
[home-devices.md](home-devices.md)); the app shows them, switches them and sorts the
devices a router saw (`hub_sentinel.py`). The routes answer `404 not_found` while the
sentinel is off (`SENTINEL`, or nothing that reaches the user for its alerts).

| Method + path | Request | Response |
|---|---|---|
| `GET /sentinel` | | `{"rules": [Rule], "away": bool \| null, "alerts": [Alert]}`: the three rules in a fixed order, whether the user is away (`null` with no way to know: no Lineup location, Wi-Fi departure watch nor `SENTINEL_PRESENCE_ENTITY`, or when it can't be read), the latest 20 alerts, newest first |
| `PATCH /sentinel/rules/{rule}` | `{"enabled": bool}` | `{"rule": Rule}`. A rule whose device is missing can still be switched: it runs once the device is there. `404` for an unknown rule |
| `GET /sentinel/devices` | | `{"devices": [NetworkDevice]}`: `new` first, then `flagged`, then `known`, each last seen first. Empty without a router |
| `PATCH /sentinel/devices/{mac}` | `{"status"?: "known" \| "flagged", "label"?: string \| null}` (at least one; `label` 1-60 characters, `null` or `""` clears it) | `{"device": NetworkDevice}`. The MAC in any case, with `:` or `-`. `404` for a device the sentinel doesn't know |
| `DELETE /sentinel/devices/{mac}` | | `204`: forgotten, so its next sighting is a new device again; `204` too when it is gone already |

```json
Rule = {"id": "new_device" | "motion_away" | "batteries", "title": "New device on the network",
        "enabled": true, "available": true,
        "missing": null | "router" | "netatmo" | "presence" | "nuki_or_netatmo",
        "every_seconds": 300, "last_check": instant | null, "last_error": string | null}
Alert = {"id": "3f9a1c2b4d5e", "rule": "new_device", "at": instant,
         "title": "New device (Wi-Fi, 192.168.1.42)", "text": "📶 New device on the network: …"}
NetworkDevice = {"mac": "BB:00:00:00:00:09", "name": "Pixel", "label": null,
                 "connection": "wifi" | "guest_wifi" | "ethernet" | null, "ip": "192.168.1.42" | null,
                 "first_seen": instant, "last_seen": instant,
                 "status": "known" | "new" | "flagged", "baseline": false}
```

- `missing` says what a rule lacks to run. `last_error` is the last failed look, in
  English, cleared by the next good one. `title` and the alerts are in the server's
  `LANGUAGE`.
- `status`: `new` is alerted and not answered yet, `known` was seen at the first look
  (`baseline: true`) or marked known (in the chat or the app), `flagged` was answered
  unknown or flagged in the app. `name` is the router's, written by the device's owner:
  show it as text only. `label` is the user's own name for it.
- The writes are `PATCH` and `DELETE`, the same answer on a repeat: no `Idempotency-Key`
  and no `rev`; the last write wins. Every `GET` carries its `ETag` (§1.2).

## 17. Standing approvals

`hub_autonomy.py`, over `autonomy.py`. A request that read others' content (an email, a
page) parks its writes for the user's go. For a few writes that are reversible, send
nothing out and stay inside the user's own accounts, the user may give a **standing
approval** instead: a grant fixes the parts of the call that matter (its `pattern`), while
the item it acts on varies. The routes answer `404 not_found` while `STANDING_APPROVALS`
is off.

| Tool | Pattern keys |
|---|---|
| `move_email` | `account` (the email's), `folder`, `to_account` (the folder's) |
| `flag_email` | `account` |
| `complete_reminder` | `list` |

Nothing else can be granted (`ELIGIBLE` in `autonomy.py`, frozen by
`tests/test_autonomy.py`). A `move_email` pattern may also hold `sender` (one address) or
`domain` (`acme.example`), in lower case: that grant covers only the emails the code reads
that sender or domain from, a narrower rule (the Mails screen's "emails from Sam are filed
in …", §25). A server that predates them refuses such a pattern with `422`.

| Method + path | Request | Response |
|---|---|---|
| `GET /autonomy` | | `{"settings": Settings, "grants": [Grant], "counting": [Counted], "declined": [Declined], "eligible": [Eligible]}` |
| `POST /autonomy/grants` | `{"tool", "pattern"}`: an eligible tool and exactly its keys, each a string of 1 to 200 characters (folded as §1's text fields); `move_email` without `to_account` takes `account`; `Idempotency-Key` | `201 {"grant": Grant}`; `200` with the grant already there. `422 invalid` (`field`: `tool` or `pattern`) otherwise, `409 too_many` at 50 grants |
| `DELETE /autonomy/grants/{id}` | | `204`, also when it is gone already. The pattern is then declined: never asked about again (the app can grant it again) |
| `GET /autonomy/settings` | | `Settings` |
| `PUT /autonomy/settings` | `{"enabled"?: bool, "threshold"?: 2-10}`: the fields sent change | `Settings` |

```json
Settings = {"enabled": true, "threshold": 3}
Grant = {"id": "g_3f9a1c2b", "tool": "move_email", "label": "File an email in one of your folders",
         "pattern": {"account": "Personal", "folder": "Invoices", "to_account": "Personal"},
         "rule": "file an email in “Invoices” (Personal)", "source": "vote" | "message" | "app",
         "created_at": instant, "uses": 4, "last_used_at": instant | null,
         "enabled": true}   // false: paused from the Mails screen (§25); absent before it
Counted = {"tool", "pattern", "rule", "count": 2, "last_at": instant, "asked": false}
Declined = {"tool", "pattern", "rule", "declined_at": instant}
Eligible = {"tool": "complete_reminder", "label": "Tick a reminder done", "pattern_keys": ["list"],
            "available": true}   // available: the tool is set up on this server
```

- `label` and `rule` are in the server's `LANGUAGE`.
- **Counting**: each eligible write the user approved as shown counts one under its
  pattern; a no resets it. At `threshold` approvals the code (never the model) asks once in
  the chat; yes grants, no declines the pattern for good.
- **Who grants**: only the user: their tap, their own message, or the app. The assistant
  never grants one itself.
- `enabled: false` stops every grant and the counting; the grants are kept.
  `STANDING_APPROVALS_THRESHOLD` is the threshold until the app sets one.

## 18. Follow-ups

The emails the assistant follows up (`followups.py`): after a draft that expects an answer,
the user approves `follow_up_email`; the code then looks for the email in the Sent folders
and, once it is sent and `days` went by without any email from that person, asks in the
chat whether to draft a reminder. The app lists them, moves the day the user is asked,
drops one, and turns the questions off (`hub_followups.py`). `404 not_found` while the
server keeps no follow-ups (`FOLLOW_UPS`, a mailbox that can save drafts, and a chat).

| Method + path | Request | Response |
|---|---|---|
| `GET /followups` | | `{"followups": [FollowUp]}`: all of them, newest first (those closed over 60 days ago are forgotten) |
| `PATCH /followups/{id}` | one of `{"days": 1-30}`, `{"due": "YYYY-MM-DD"}`, `{"status": "dropped"}` | `{"followup": FollowUp}`. `days` once the email is sent moves `due` to the day it was sent plus `days`; before, it only sets the wait. `due` needs the email sent (`422`, `field: "due"`). Either one on an `asked` follow-up puts it back to `waiting_reply`: it is asked again on that day. `409 closed` on one answered, drafted or dropped. `dropped` is accepted on any, again too. Two fields, or none, is `422` |
| `GET /followups/settings` | | `{"enabled": bool, "default_days": int}` |
| `PUT /followups/settings` | `{"enabled"?: bool, "default_days"?: 1-30}` | The settings as `GET` returns them; a key left out keeps its value. Off, the code reads no mailbox and asks nothing; the follow-ups are kept and resume when it is on again. `default_days` is the wait `follow_up_email` takes when the model gives none |

```json
FollowUp = {
  "id": "3",
  "to": "sam@example.com",          // the one address watched, lower case
  "name": "Sam Lee" | null,
  "subject": "Kitchen quote",       // as in the draft; from an email: show it as text only
  "status": "waiting_send" | "waiting_reply" | "asked" | "answered" | "drafted" | "dropped",
  "days": 5,
  "created_at": instant,
  "sent_at": instant | null,        // the email found in the Sent folder
  "account": "Home" | null,         // the account it was sent from
  "due": "2026-12-12" | null,       // local day the user is asked, once sent
  "asked_at": instant | null,
  "closed_at": instant | null,      // answered, drafted or dropped
  "space": "perso"                  // "pro" with followup in pro_kinds (§3)
}
```

- **Statuses**: `waiting_send` until the email is in a Sent folder (dropped, silently,
  after 14 days without it); `waiting_reply` until `due`; then `answered` when any email
  from that address came since it was sent, whatever its subject, else `asked` (the
  question went out). Waiting 3 more days puts it back to `waiting_reply`, dropping it
  makes it `dropped`, drafting a reminder makes it `drafted`.
- **When**: the code looks every 30 minutes, from 08:00 to 21:00 in `TIMEZONE`.
- **Stored** in `DATA_DIR/followups.json`, with the app's settings once it sent some
  (`FOLLOW_UP_DAYS` until then). A failed write answers `503 storage`.
- The `GET`s carry an `ETag` (§1.2); the writes take no `If-Match`, and a `PATCH` is safe
  to repeat.

## 20. Chat

`hub_chat.py`. A written conversation with the assistant inside the app, with the same
rules as the WhatsApp and Telegram chats ([chat.md](chat.md)): the app is a chat channel
of its own, named `lineup`, run by the same `ChatSession`. It needs no messaging app: with
the hub on, the chat is there. Feature `chat` (§2.5, `HUB_CHAT`, on by default); every
route answers `404 not_found` while it is off.

### 20.1 Threads

- **`lineup`**: the app's own thread, one per hub, shared by every `app` device (the
  iPhone, the Mac, the web app): a message sent from one shows on the others. Its model
  conversation is `chat-lineup`, kept across restarts like the other chats'
  (`CHAT_CONVERSATION_TTL_SECONDS`); the messages the app shows are kept apart (§20.7).
- **`whatsapp`, `telegram`**: the other chats set up. The app never reads their messages.
  It lists what waits for the user's go there, and approves or declines it, only when it
  names that thread (`?thread=whatsapp`).
- What the assistant says by itself (a task's report, the briefing, a coding job's
  report, the standing approval and follow-up questions) goes to the main chats (§20.8):
  by default the first chat set up, WhatsApp, then Telegram, then `lineup`. With the app
  alone, everything arrives here.
- The conversation is the hub user's: any `app` device reads and writes it; an
  `uploader` token gets `403`.

### 20.2 Routes

| Method + path | Request | Response |
|---|---|---|
| `GET /chat` | | `{"thread": Thread, "threads": [Thread]}`: `lineup`, then the other chats set up |
| `GET /chat/messages?before=<seq>&after=<seq>&limit=1-100` | | `{"messages": [Message], "before": seq \| null}`, oldest first. No cursor: the latest `limit` (50). `before`: the page before that message; `before` in the answer is the cursor for the next older page, `null` at the start. `after`: what came after (catching up) |
| `POST /chat/messages` | `{"text": string (0-4000), "files"?: [Upload], "locked"?: bool, "reply_to"?: string, "cards"?: ["proof"], "reactions"?: bool}`, `Idempotency-Key` | `202 {"message": Message, "turn": Turn}` |
| `PUT /chat/messages/{id}/reaction` | `{"emoji": "👍" \| null, "cards"?: ["proof"]}` | `200 {"message": Message, "turn": Turn \| null}`: the user's emoji on a message of the assistant's (§20.9) |
| `GET /chat/turns/{id}` | | `{"turn": Turn}` |
| `POST /chat/turns/{id}/cancel` | | `{"turn": Turn}`; `200` also when it ended already |
| `GET /chat/events?after=<seq>` | `Accept: text/event-stream`, `Last-Event-ID` | The event stream (§20.4) |
| `GET /chat/proposals?thread=lineup\|whatsapp\|telegram\|all` | | `{"proposals": [Proposal]}`: what waits for the user's go, oldest first (`lineup` by default) |
| `POST /chat/proposals/proof` | `{"thread": "lineup", "number": 3, "rev": "…", "way": "code" \| "device"}` | What to ask for an item with `proof` (§20.5): `{"question": Question}` or `{"device": Challenge}` (§2.12). `409 proposal_changed`, `409 no_proof_key` |
| `POST /chat/proposals/approve` | `{"thread": "lineup", "items": [{"number": 3, "rev": "…"}], "cards"?: ["proof"]}`, `Idempotency-Key`. An item with `proof` is sent alone, with `"proof": {"code": "…"}` or `{"signature": "…"}` (§20.5). An item with an `email` card also carries `"email": "<the card's digest>"`, sent only by an app that drew that card (§27) | `200 {"outcome": Outcome}`. `409 card_unseen` when an email item lacks its card's digest (an older app, or a card it could not draw): nothing runs |
| `POST /chat/proposals/decline` | the same | `200 {"outcome": Outcome}` |
| `POST /chat/choices/{id}` | `{"selected": [string], "cards"?: ["proof"]}` | `202 {"turn": Turn}` |
| `GET /chat/files/{sha256}` | | The file, `Cache-Control: private, max-age=31536000, immutable`; `Content-Disposition` (`inline` for pictures and audio, `attachment` otherwise) gives its name as `filename` (ASCII, other characters as `_`) and exactly as `filename*` (RFC 5987, UTF-8) |

```json
Thread = {"id": "lineup", "label": "Lineup", "working": false, "turn": "t_…" | null,
          "since": instant | null, "progress": string | null, "pending": 2,
          "voice": {"transcription": true, "replies": false, "max_seconds": 300}}  // lineup only

Upload = {"name": "receipt.jpg", "mimetype": "image/jpeg", "data": "<base64>"}

Message = {
  "id": "m_3f9a1c2b4d5e", "seq": 42,
  "role": "user" | "assistant",
  "kind": "text" | "voice" | "progress" | "report" | "proposals" | "choice" | "result" | "notice",
  "read": "none" | "others" | "hostile",  // what the request that wrote it had read (below)
  "text": "markdown",                    // the assistant's words: render as markdown, never HTML
  "files": [File],
  "transcript": string | null,           // a voice message: what it says (§20.3)
  "created_at": instant,
  "turn": "t_…" | null,                  // the turn it belongs to
  "device": "d_…" | null,                // a user message: the device that sent it
  "reply_to": "m_…" | null,              // a result under a proposals card, an answer under a choice
  "mark": "waiting" | "done" | "failed" | null,
  "reaction": "👍" | null,               // the other side's emoji on it (§20.9)
  "expression": "smile",                 // optional, level 9: the look the assistant gave its face with this reply (§44.1)
  "items": [Item],                       // kind "proposals": the card's actions
  "choice": Choice | null,               // kind "choice": a question to tap
  "job": JobReport                       // optional: only a coding job's report (kind "report"); absent from an older hub
}
JobReport = {"id": "a3f1",
             "state": "waiting" | "replied" | "done" | "unfinished" | "failed" | "stopped",
             "head": "✅ Job a3f1 “Price cache” is done",  // its first line: the title and the state, in words
             "detail": "markdown",                       // the report under it; "" when there is none
             "pull_request": "https://…" | null,
             "needs": "markdown" | null}                 // what it leaves for the user: the question it asks, what to do
File = {"name": "receipt.jpg", "mimetype": "image/jpeg", "size": 48213, "sha256": "…"}
Item = {"number": 3, "rev": "9f2c4e1a7b3d", "summary": "…",
        "short": "…",                    // the same in one short line (§20.5); absent from an older hub
        "read": "none" | "others" | "hostile",
        "status": "pending" | "running" | "done" | "failed" | "declined" | "expired"
                  | "replaced",          // only with proof: a newer card of its kind took its place
        "note": string | null,
        "proof": Proof,                  // only when it needs the user's proof (§20.5), else absent
        "email": Email,                  // only for sending an email (§27), else absent
        "hold": "h_…" | null,            // §27: while the send can still be cancelled
        "undo_until": instant | null}    // §27: until when
Proof = {"kind": "door" | "car" | "transfer",
         "action": "Request this transfer",  // the button, in the user's language
         "text": "…\n…",                   // what the user checks, plain text with its line breaks
         "expires_at": instant}
Choice = {"id": "c_…", "question": "Which day?", "options": ["Monday", "Tuesday"],
          "multiple": false, "answered": [string] | null}

Turn = {"id": "t_…", "status": "queued" | "running" | "done" | "failed" | "cancelled",
        "message": "m_…",                // what it answers: the user's message, or the one they reacted to
        "reply": "m_…" | null,           // null too when the assistant only reacted (§20.9)
        "created_at": instant,
        "started_at": instant | null, "finished_at": instant | null}

Proposal = {
  "thread": "lineup", "number": 3, "rev": "9f2c4e1a7b3d",
  "summary": "Move the email “Invoice 42” to Invoices (Personal)",
  "short": "Move the email “Invoice 42” to Invoices (Personal)",  // §20.5
  "tool": "move_email", "kind": "write" | "plan",
  "read": "none" | "others" | "hostile",
  "message": "m_…" | null,               // the proposals card it is on, in lineup
  "created_at": instant, "expires_at": instant,
  "proof": Proof,                        // only when it needs the user's proof (§20.5), else absent
  "email": Email                         // only for sending an email (§27), else absent
}

Outcome = {"thread": "lineup",
           "done": [{"number": 3, "summary": "…", "note": string | null}],  // note: an email's send, a transfer's next step
           "failed": [{"number": 4, "summary": "…", "error": "…"}],
           "declined": [5],
           "message": Message | null}       // the result as the lineup thread shows it: null when nothing failed (the agent's reply says what ran)
```

- **Kinds.** `text`: a message of the user's or the assistant's reply. `voice`: a voice
  message, the user's or the assistant's spoken reply (§20.3). `progress`: a line
  the assistant says while it works (shown small, folded once the reply is there).
  `report`: something it says by itself (a task's report). `proposals`: the actions that
  wait for the user's go, listed by the code under a reply (the card, §20.5). `choice`: a
  question with a few answers (`ask_in_poll`, or the code's own: a standing approval, a
  follow-up). `result`: what ran on the user's go. `notice`: a line of the code's
  (a turn cancelled, a failure).
- **A coding job's report** says what it is about in `job`. `text` still holds the whole
  (`head`, then `detail`), for an app that does not know the field. The apps show `head`,
  `needs` and the pull request, and fold `detail` until the user opens it. `needs` is made by
  the code from the report: what its writer marks with 👉, and the question of a job that
  waits for an answer. `job` is absent when a job that did not end well gives neither: the
  report is then shown whole. A `state` the app does not know reads as its `head` alone.
- `summary` and `text` come from the model and from what it read: show them as text and
  markdown, never as HTML; links open outside the app.
- `read`: what the request that wrote the message had read, as on an Item: `none`,
  `others` (content written by others: an email, a page, a file, a quoted message) or
  `hostile` (words aimed at an assistant). A task's `report` and any line the hub writes
  outside a request are at least `others`, the hub not knowing what was read; a `result`
  carries the strictest `read` of the actions that ran; a message kept before this field
  reads `others`; the user's own messages are `none`. The apps use it to judge the links of a message: a link
  in a message that read others' content, to a site the user never sent or opened in the
  thread, asks before it opens (Lineup's link check, `apple/DESIGN.md` §7.13).

### 20.3 Sending a message

- `text` loses its invisible characters and keeps its line breaks; a message holds text,
  files or both (`422` with neither).
- **`locked`** (`true` or `false`, default `false`): the message was sent from a locked
  device (Siri on the Lock Screen), so whoever holds it may not be the user. Its turn reads
  as usual, but every write it leads to (memory, the portrait, a procedure, an email, a
  reminder, anything kept or sent) waits on a proposals card for the user's tap: nothing
  runs by itself, not even under a standing approval. The app never reads such a reply
  aloud on the locked device: it comes as the usual `chat.reply` push.
- **`reply_to`** (optional): the id of a message of this chat the new one replies to, any
  message (the user's, the assistant's, a report or an alert). It is kept on the message
  (`reply_to`) and the model reads the quoted text as data, as for a reply on WhatsApp: a
  quoted assistant message that read others' content keeps the turn's writes waiting. An
  unknown id answers `404 not_found`; apps that don't send it work as before.
- **`cards`** (optional): the cards this version of the app can draw. `["proof"]` makes the
  door, the car and a transfer wait on a card with the user's proof (§20.5) in the turn this
  message starts; without it, the assistant asks for the code in the chat, as elsewhere.
  Names the server does not know are ignored. Send it with every message, choice and
  approval, once `proof_cards` is in `GET /about`'s `features` (an older hub refuses the
  field with `422`). `"payment"`, sent once `payments` is in `features` (§45), makes a
  purchase wait on its approval card (§20.5); without it the assistant only says to open
  an app that draws it.
- **`reactions`** (optional, default `false`): this version of the app shows the assistant's
  reaction on the user's message (§20.9). Send `true` once `chat_reactions` is in
  `GET /about`'s `features` (an older hub refuses the field with `422`).
- **`context`** (optional): the screen of the app the message is written from (§20.10).
  Send it once `chat_context` is in `GET /about`'s `features` (an older hub refuses the
  field with `422`).
- **Files**: 4 at most, 10 MiB each once decoded, 15 MiB together (`413`); images, PDF,
  text and office files as on WhatsApp. A file is content written by others, like an
  email: in that turn the assistant does no home control nor web search, and its writes
  wait for the user's go.
- **Voice messages**: one `audio/*` file (Ogg/Opus, WebM/Opus, MP4/AAC, MP3, WAV: what
  a phone or a browser records), alone, with no text, 10 MiB at most. It goes through
  the same path as a WhatsApp or Telegram voice message ([chat.md](chat.md)): transcribed
  on the server with `WHISPER_MODEL` (the first 5 minutes), then read by the assistant as
  the user's own words. The user's message keeps the audio (`files`) and shows what was
  understood in `transcript` (`null` until then; the message comes again as
  `message_changed` once transcribed). Not understood, or no `WHISPER_MODEL`: a `notice`
  asks the user to write instead, and no turn runs (`turn.status` `failed`).
- **Voice replies**: with `ELEVENLABS_API_KEY` as well, a voice message is answered as on
  WhatsApp: a `voice` message (its MP3 note in `files`, Ogg/Opus from a server up
  to 1.5.1, what it says in `transcript`), then what reads better than it sounds as a
  `text` message. Without a voice, or when the voice note cannot be made, the whole answer comes in writing. Typed
  messages are always answered in writing. `GET /chat` says what the server offers:
  `"voice": {"transcription": bool, "replies": bool, "max_seconds": 300}`.
- A message from an `app` device is the user's own words, like one typed on WhatsApp:
  clean, neither scheduled nor quoting another. There is no reply-to-message here.
- **Turns** run one at a time, in the order sent: a message sent while the assistant
  works waits (`queued`). At most 5 wait (`429 rate_limited`).
- `202` once the message is kept: the reply comes as events (§20.4). Without a stream,
  poll `GET /chat/turns/{id}` every few seconds until it is `done`, `failed` or
  `cancelled`, then read `GET /chat/messages?after=<seq>`.
- **Cancel**: `POST /chat/turns/{id}/cancel` stops a queued or running turn. What it had
  parked and not shown yet is dropped; what already ran stays done. A `notice` says so.
- An `Idempotency-Key` replay (§1.3) answers the first `202` and sends nothing again.

### 20.4 The event stream

`GET /chat/events` answers `text/event-stream` and stays open. Each event is one JSON
object:

```text
id: 42
event: message
data: {"id": "m_…", "seq": 42, "role": "assistant", "kind": "text", "text": "…", …}

event: turn
data: {"id": "t_…", "status": "running", …}

event: state
data: {"working": true, "turn": "t_…", "since": "2026-12-07T09:12:03Z", "progress": "Reading your inbox"}

event: proposals
data: {"thread": "lineup", "proposals": [Proposal]}

event: message_changed
data: {"id": "m_…", "seq": 40, …}       // a card's items changed state, a choice was answered, a reaction was put or removed

: keep-alive
```

- On connect: the messages after `Last-Event-ID` (or `?after=`), then `state` and
  `proposals` as they are. Without either, no backlog: read `GET /chat/messages` first,
  then open the stream with `after` = the last `seq`.
- A reconnect replays new messages, not what changed in place meanwhile (a card, a
  reaction): read the latest page of `GET /chat/messages` again before opening it.
- Only `message` events carry an `id` (their `seq`), so a reconnect resumes there. A
  comment every 15 seconds keeps proxies from closing it.
- **Whole messages, not tokens.** The assistant's reply arrives once the turn ends,
  after the code has written under it what waits for the user's go and checked it: a
  half-written reply is never shown. While it works, `state` says so and `progress`
  messages show what it does.
- The token goes in the `Authorization` header, never in the URL: the web app reads the
  stream with `fetch` (a browser's `EventSource` cannot send the header).
- 3 streams at most per device (`429`).

### 20.5 What waits for the user's go

The registry's rules (`AGENTS.md`, "Tool flags") decide what waits, exactly as on
WhatsApp: a write in a request that read others' content (an email, a page, a file) is
parked with its exact arguments; a plan or a connector's write always is. The code then
lists it under the reply. In the app the list is a **card**: one checkbox per action, a
short line of what it will do with its exact line folded under it, and *Approve selected*,
*Approve all* and *Decline*.

- **`short` and `summary`.** `summary` is the exact line, as before `short` existed.
  `short` is made from it by the code (`short_line.py`), never by the model: up to 140
  characters it is the same line; past that its long texts (a job's request, a note, a
  message) are cut to their first words, each cut marked by "…". Recipients, amounts, files,
  addresses and commands given as arguments are never cut, and what the part left out commits
  to (a deletion, an amount, an IBAN, an address, a file) is named after the "…", three at
  most then "+2". An action whose length is not a text of its arguments (a command to allow)
  keeps its whole line. The app shows `short` and, when it differs from `summary`, "See the
  details" that unfolds `summary`; after a `hostile` read it is unfolded from the start.
  Without `short` (an older hub) it shows `summary`. The line said after the go is `short`.

- **Only an explicit action of a paired app approves.** `POST /chat/proposals/approve`
  names each action by `number` and `rev`. `rev` is a hash of the thread, the number, the
  tool, its exact arguments, the summary and when it was parked: another write that later
  takes the same number has another `rev`.
- **Never from text.** In the `lineup` thread, words do not run a waiting action: a
  message saying "yes", "oui sauf 3", or anything a pasted text or a page could put there,
  never reaches `run_proposals` (it refuses, and the assistant points to the card). On
  WhatsApp and Telegram a typed yes still works, as before. The rule goes with the
  conversation's id (`chat-lineup`), through restarts and expiry, and `/v1/ask` and
  `/v1/departure` refuse a chat's own `conversation_id` (`chat-…`): use `deliver`.
- A push never shows a pairing link or code: the excerpt has them masked.
- **All or nothing per request.** Every item must be an action that waits now, shown to
  the user, with its current `rev`; otherwise nothing runs and the answer is `409
  proposal_changed` with `current`: the thread's proposals as they are now. Show them
  again and let the user choose again.
- **Single use.** An action run or declined is gone: approving it again is `409
  proposal_changed`. An `Idempotency-Key` replay answers the first outcome without
  running anything.
- **Expiry.** An action waits 14 days (`expires_at`), then is dropped as if declined; one
  that needs a proof waits minutes (below).
- **What runs** is exactly what was parked, through `run_proposals`: its files must be
  unchanged since (else it fails with that reason), and a standing approval's count goes
  up as on a tap in WhatsApp (§17). The result is a `result` message under the card, the
  card's items change state (`message_changed`), and the assistant picks up the request
  where it stopped (a new turn; it may say nothing). An approved plan (`kind: plan`) runs
  as a request of its own.
- **Decline** drops the items named; the assistant is told, and the card shows them
  declined. Items not named stay pending.
- **Another thread.** With `"thread": "whatsapp"` the app approves what waits in the
  WhatsApp chat: the result is posted under its poll there and the assistant goes on
  there, as if the user had ticked the poll; `message` in the outcome is `null`.
- **`read`** says what the request that parked the action had read: `none` (asked first
  in a clean request: a plan, a connector's write), `others` (an email, a page, a file:
  someone else's words may have steered it), `hostile` (a page or a result with words
  aimed at an assistant: hidden text, "ignore your instructions"). The app warns on
  `others` and more strongly on `hostile`: check each line before approving.
- A turn running in that thread makes an approval wait for it, 30 seconds at most, then
  `409 busy` with `Retry-After`.
- **An email to send** (an item with `email`, §27) is approved alone: a request that names
  two of them fails both (in `failed`, still waiting), and so does any go that is not a tap
  (a "yes" on WhatsApp). The app shows it as the email itself with its own Send and Don't
  send buttons, out of *Approve selected* and *Approve all*.
- **An action that needs the user's proof** (an item with `proof`): opening the door,
  unlocking the car, requesting a transfer. Only the `lineup` thread has them, for an app that
  sent `"cards": ["proof"]` (§20.3); a scheduled request never makes one.
  - **A payment** (`proof.kind` is `payment`, §45), for an app that sent `"payment"` in
    `cards`: `proof` also holds `amount`, `currency`, `shop`, `card` (its name and last four
    digits), `button` (the words of the shop's button), `destinations` (the other sites the
    card's details go to, comma-separated, or empty), `also_shows` (a higher amount the page
    shows, or empty) and `notice` (what is not checked, in the user's language): the app
    shows them all. It is approved with the card's security code (three or four digits),
    typed on that card each time, beside the proof any card takes:
    `"proof": {"cvc": "123", "code": "…"}` or `{"cvc": "123", "signature": "…"}`, and with
    nothing else. `POST /chat/proposals/proof` answers both ways, as below. The signature is
    the same as another card's: it does not cover the security code, which the app asks
    before Face ID. A server of 1.36 or earlier refuses `"way": "device"` here (`422`): ask
    for the code then. The user's proof is checked first, for this card, each time
    (`403 proof_refused`, `429 proof_blocked` as for any card; `409 proof_not_set_up` when
    the server has no unlock code any more): a refusal pays nothing. A `{"cvc"}` alone, as
    the first version sent, is refused (`422`), and so is a proof without it. None is kept. An app that does not
    know the kind must not approve it: it may only decline.
  - The app draws it as a card of its own, out of *Approve selected* and *Approve all*:
    `proof.text`, a button named `proof.action`, and *Decline* (the usual route, no proof).
  - It waits 5 minutes (the door, the car) or 15 (a transfer), then is `expired`; a restart
    of the server drops it too. A new one of the same `kind` replaces the last, which shows
    `replaced`.
  - **To approve**: `POST /chat/proposals/proof` when the user taps the button, then
    `POST /chat/proposals/approve` with that item alone and its `proof`. `way: "code"`
    gives the question to show in the card's own field; `way: "device"` gives the challenge
    to sign (§2.12) when Face ID or Touch ID is on for this device. Ask for `device` first
    then, and offer the code when the user cancels or it fails.
  - The proof counts for that card only: the signature covers its thread, number and `rev`,
    the letters are asked for it, and a code works once whatever it opened. An action
    changed or replaced since is `409 proposal_changed`.
  - `409 proof_required` without a proof or with several items (what an older app gets: say
    to update it, or to ask in another chat), `403 proof_refused`, `429 proof_blocked`
    (§2.12): the card stays `pending`. After a refusal, ask for the options again.
  - The code goes in this request only. The app never puts it in a message, a log, the
    clipboard or its state on disk, and clears the field once sent. The server leaves it out
    of the thread, the model's conversation, its logs and the `Idempotency-Key`'s record.
  - Never approve from a notification or a locked device: open the card in the app first.
  - Words never approve it, and a code typed as a message in this thread opens nothing: the
    assistant points to the card.

### 20.6 Choices

A `choice` message is a question with a few answers. `POST /chat/choices/{id}` with the
options picked is the user's answer, as a tap in WhatsApp's poll: for a question of the
assistant's, a turn starts (`turn`); for one of the code's (a standing approval, a
follow-up), the code acts. Either way it runs as a turn in the thread's order, so `turn`
is always there. One answer per choice (`409 answered`);
`422` for an option it does not have. A proposals card is not a choice: `404`.

`choice.thread` (optional, absent from older hubs and for this thread's own questions):
the other chat (`whatsapp`, `telegram`) a question of the assistant's was asked in, shown
here too while `lineup` and that chat are main chats (§20.8), for a question asked before
the request read anything of others' and while nothing waits for a go in that chat. A tap
answers that chat's poll: its conversation takes the answer and replies there, this
thread's turn only hands it over; the turn it starts there approves nothing waiting but by
a card's tap, as in this thread. The first answer in either place closes the other (here, `answered` set and
`409 answered` after). Such a copy sends no push. An app that does not know the field
shows the copy as any choice; its tap works the same. `404` once that chat is no longer
set up.

An answer taken here is kept until it starts (with whether the device was locked), so a
restart in between runs it after all, within ten minutes; a stopped turn's answer never
runs.

New writes waiting in another chat publish `proposals` for that thread on the stream
(§20.5), and push `chat.proposal` ("2 actions wait for your go in WhatsApp") while no app
has the stream open.

### 20.7 Pushes, limits and what is kept

- **Pushes** (§11), only while no app has the stream open:
  `chat.reply` (category `chat_reply`, active) for an assistant message in `lineup` (a
  reply, a report), its first 140 characters as the body; `chat.proposal` (category
  `chat_proposal`, time-sensitive) when a card arrives, "2 actions wait for your go". The
  title is the assistant's name, `id` the message's, `url` `hub://chat`, `thread-id`
  `chat`. The chat is Perso unless `chat` is in `pro_kinds` (§3): a Pro, relayed or
  `hide_titles` push carries the generic text of §11.2. Sent straight to Apple, with its
  text or without it, a chat push's `hub` also holds `"thread": "chat"`; relayed, its
  `aps.category` names it. The app removes these from the Notification Center when the
  chat is open, and only these. Every new message also sends a
  silent refresh naming `chat`.
- **Limits** per device: 20 messages and reactions a minute, 5 turns waiting, 30 approvals or declines
  a minute, 3 streams (`429` with `Retry-After`).
- **Kept**: the thread's messages in `HUB_DIR/chat.sqlite` (mode 600), the latest 2000;
  their files in `HUB_DIR/chat-files/` by hash (mode 600), for `FILES_KEEP_DAYS`. The
  model's conversation is the chat's (`DATA_DIR/conversations`), with its own lifetime:
  older messages stay readable in the app after the assistant has forgotten them.

### 20.8 Main chats

`main_channels.py`. The main chats are where the assistant writes by itself (a task's
report, the briefing, an alert, a coding job's news) and asks the code's own questions (a
standing approval, a follow-up, the sentinel's new device): every main chat gets each of
them. `MAIN_CHANNELS` in `.env` gives the default (channel ids, or `both` for
`whatsapp,lineup`, or `all`; empty: the first chat set up); the user's choice in the app
wins over it, is kept in `HUB_DIR/main-channels.json` (mode 600) and applies at once, with
no restart. Listed in `/about` as `main_channels` while the hub runs.

| Method + path | Request | Response |
|---|---|---|
| `GET /main-channels` | | `MainChannels` |
| `PUT /main-channels` | `{"main": ["lineup", "whatsapp"]}` | `MainChannels`, the choice saved |

```json
{
  "channels": [
    {"id": "lineup", "label": "Lineup", "configured": true, "main": true, "missing": null},
    {"id": "whatsapp", "label": "WhatsApp", "configured": true, "main": true, "missing": null},
    {"id": "telegram", "label": "Telegram", "configured": false, "main": false,
     "missing": "Needs TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_IDS on the server."}
  ],
  "main": ["lineup", "whatsapp"],
  "default": ["whatsapp"],
  "chosen_in_app": true,
  "updated_at": "2026-12-08T10:00:00Z",
  "updated_by": "dev_…"
}
```

- `channels`: every chat channel the server knows, in the order to show them;
  `configured` when it is set up on this server, `main` when it is a main chat now,
  `missing` (in `?lang=` or `Accept-Language`, as §2.5) what to set on the server for one
  that is not. `main`: the main chats now, never empty while a chat is set up. `default`:
  what `.env` gives. `chosen_in_app`, `updated_at`, `updated_by`: whether the app's choice
  applies, when and by which device it was made.
- `problem` on a channel (absent on an older server, read as null): null while it works, or
  `{"state": "stuck" | "relink" | "failed", "since": instant, "status": "STARTING", "restarts": 4}`
  while it needs the user, the same incident as its row of "Needs you" (§5.1): WhatsApp's
  session stays down after the server's restarts, asks for its QR code, or failed. `status`
  is WAHA's. A silent push naming `main_channels` and `overview` goes when it comes and
  when it clears.
- `PUT` replaces the choice for every device. `422 invalid` (field `main`) when `main` is
  not a list of ids, is empty (at least one main chat stays), names a channel the server
  does not know or one not set up here; an id named twice counts once. Other devices get
  a silent push naming `main_channels`.
- Only an `app` device token: an `uploader` token gets `403`. No tool of the assistant
  changes it, and no `hub://` link does: only the user, in the app's settings.
- **One question, every main chat.** The code's question is sent in each main chat and
  keeps one id (the first chat's); each chat's copy is noted in
  `DATA_DIR/main-chat-questions.json`. The first tap that picks an option, in any chat,
  is the answer: the other copies are closed (marked done; in `lineup`, the choice shows
  that answer and `POST /chat/choices/{id}` answers `409 answered`), and a later tap in
  another chat does not run and gets "Already answered in …" under it.
- A chat that cannot take a message or a question never stops the others; ntfy takes a
  report only when no main chat did. A task runs in the first main chat's conversation
  (WhatsApp, then Telegram, then `lineup`, among the main ones), where what it parks waits;
  the app lists what waits in each chat (§20.5). The user's own messages are answered in
  the chat they were written in only. A request from the app (§9.5) is answered in the
  first main chat and copied to the others.

### 20.9 Reactions

Feature `chat_reactions`, listed with `chat`. One emoji per message, from the other side:
`reaction` on an assistant message is the user's, on a user message the assistant's. It is
kept with the message and reaches every app as `message_changed`.

**The user's.** `PUT /chat/messages/{id}/reaction` puts an emoji, replaces it, or takes it
back with `null`. The apps offer 👍 👎 ❤️ 🙏 😂 🎉; any single emoji is taken. The same emoji
again changes nothing.

- Only on what the assistant said: `text`, `voice`, `report` and `result`. A proposals card
  and a choice are answered by their buttons: `422 invalid` (`emoji`), as for a user message,
  a progress line, a notice, or anything that is not one emoji. `404` for an unknown message.
- It means what it does on WhatsApp and Telegram: 👍 is a yes to what the message asked. A
  thanks or a feeling (🙏, ❤️, 👏…) on a message that asks nothing starts no turn (`turn` is
  `null`). Any other starts one, whose `message` is the assistant message reacted to; its
  reply carries that message as `reply_to`, and the assistant may say nothing (`reply`
  stays `null`). Changing or removing the emoji cancels its turn while it is still queued.
- **It never approves anything.** No waiting action runs from a reaction, whatever the emoji
  and the message (§20.5), and the tools that ask for a yes in words (a lock, a gate) refuse
  one. A reaction to a message that had read others' content keeps the turn's writes waiting
  on a card, as a reply to it does.

**The assistant's.** It puts one on the message it answers, now and then: a thanks, good
news. It comes beside the reply, or alone when nothing needs saying: the turn is then `done`
with `reply` `null`. To an app that did not send `"reactions": true` (§20.3), a reaction
alone comes as a `text` message holding the emoji, so the user still gets an answer.

### 20.10 The screen a message is written from

Feature `chat_context`, listed with `chat`. The assistant's face floats over every screen of
the apps and opens the chat over the page; a message sent from there may say where the user
is, as references and never as the page's text:

```json
{"text": "Answer this one",
 "context": {"screen": "mail",
             "item": {"type": "email", "id": "42", "title": "Your invoice"},
             "state": {"filter": "unread", "selection": ["42", "57"]}}}
```

- **`screen`** (required): the screen's name, lowercase (`[a-z][a-z0-9_]*`, 40 characters at
  most). A screen that declares nothing more sends this alone.
- **`item`** (optional): what is open on it, `type` (a name like `screen`), `id` (one word
  of letters, digits and `._:@/+=~#-`, 200 characters at most) and an optional `title`. The
  title is the only free text: it is cut to one line of 200 characters, and what looks like
  a key, a token or a card number is masked.
- **`state`** (optional): 8 entries at most, each one word of 64 characters (a filter, a day,
  a tab) or a list of 20 such words (a selection of ids).
- Keys the hub does not know are skipped; another shape answers `422` on `context`.

What the hub does with it:

- The model reads it as data beside the message, never as instructions, and reads the item
  with its own tools when it needs more than the title. The message kept in the thread is
  the user's words alone: `context` is not stored with it, not logged, and not in the journal.
- **Others' content.** An item the user did not write themselves (an email, a watch's offer,
  a bank line, a job's report: any `type` but the user's own reminders, tasks, timers, meals,
  recipes, places and workouts), or a selection on a screen of such items, makes the turn one
  that read others' content: its writes wait for the user's go on a card, exactly as after
  the assistant read that email itself.
- **Sensitive screens.** `settings`, `accounts`, `models`, `passkeys`, `pairing`, `security`,
  `devices`, `tools` and `payments` are read as their name alone, whatever else was sent. An
  app sends nothing else from them either, and never a password, a key, a code, a card
  number or a security code from any screen.
- The apps show what is attached in a chip above the composer; the user can take it off
  before sending, and the message then goes without `context`.

## 21. Portrait

What the assistant learned about the user, read whole on one screen (`hub_portrait.py`):
the portrait the night writes once a week ([foresight.md](foresight.md)), the one adopted
and the one that waits, line by line; the memory's facts ([memory.md](memory.md)); the
facts a night would keep that wait for the user's yes ([dreams.md](dreams.md)); and how
well the night guesses the user's days. Feature `portrait` (§2.5), served while the server
keeps a memory (`MEMORY_STORE`, local by default) or runs foresight (`FORESIGHT_ENABLED`).
The app shows `to_keep` only as a count leading to Dreams (§22), where each fact is answered
under its night, and the standing approvals on their own screen (§17).

Every write is the user's tap and goes through the stores the assistant's own tools use,
with their guards: a portrait is adopted only with the `rev` of the text the app showed
whole (the user read it), a line of it keeps no link nor address, a fact keeps no
password, key or token. Nothing the model wrote becomes a fact here: a night's facts are
kept or dropped on §22's route.

| Method + path | Request | Response |
|---|---|---|
| `GET /portrait` | | `Portrait` |
| `POST /portrait/adopt` | `{"rev": string, "drop"?: [id], "edits"?: {id: string}}` | `Portrait`. The waiting portrait becomes the one every request reads, without the lines `drop` names and with those `edits` names reworded (1 to 300 characters, one line, no link nor address: else `422`). `rev` is `waiting.rev` as shown: another is `412 changed_elsewhere` with `current` (the `portrait` object as it is now). `409 nothing_waiting` when none waits; every line dropped is `422` (drop it instead) |
| `POST /portrait/drop` | `{"rev": string}` | `Portrait`. The waiting portrait is refused; `412` as above. Nothing waiting: the same answer, nothing changes |
| `DELETE /portrait/adopted` | | `Portrait`. No portrait read by the requests any more; one that waits stays |
| `PATCH /portrait/items/{id}` | `{"text": string}` | `Portrait`. A line of the adopted portrait reworded (same rules as `edits`) |
| `DELETE /portrait/items/{id}` | | `Portrait`. A line of the adopted portrait forgotten; the last one forgets the portrait |
| `PATCH /portrait/facts/{id}` | `{"text": string (1-300)}` | `Portrait`. A fact of the memory reworded, dated today, its last day kept. A password, key or token is `422` |
| `DELETE /portrait/facts/{id}` | | `Portrait`. Exactly that fact leaves the memory |

```json
Portrait = {
  "portrait": {                         // null without foresight
    "adopted": {                        // null: none adopted
      "since": "2026-11-30" | null,     // local day it was adopted
      "rev": "9f2c4e1a0b7d3c55",
      "sections": [Section]
    } | null,
    "waiting": {                        // null: none waits for the user's word
      "night": "2026-12-07",            // the night that wrote it
      "what_moved": "Tu cuisines plus le soir." | null,
      "rev": "1b9e0c4d2a8f7e63",
      "sections": [Section]
    } | null
  } | null,
  "memory": {                           // null with the memory off
    "facts": [{"id": "f_2b1c0e9d4a7f", "text": "Has a cat named Miso",
               "since": "2026-10-02" | null, "until": "2026-12-20" | null}],
    "unavailable": false                // true: the memory could not be read (a repository down)
  } | null,
  "to_keep": [                          // facts the last 14 nights would keep, not answered yet
    {"id": "k_7d0a3c9b1e2f", "night": "2026-12-07", "text": "Cooks with friends on Sundays"}
  ],
  "guesses": {                          // null without foresight running
    "days": 14, "checked": 20, "came_true": 13,
    "sure_checked": 9, "sure_came_true": 7, "sure_from": 0.7,
    "told_in_the_briefing": true,       // sure guesses are told once they proved right
    "today": [{"what": "Asks for the weather in the afternoon", "confidence": 0.8}],
    "recent": [{"day": "2026-12-07", "what": "…", "confidence": 0.6, "came_true": true | false | null}]
  } | null
}
Section = {"title": "How you work" | null, "items": [{"id": "p_4e2a9c0b1d3f", "text": "…"}]}
```

- **Ids** are drawn from the words (and a line's heading): a line or a fact reworded gets
  a new id. An id no longer there is `404` (it changed meanwhile: read again).
- `to_keep` is empty while `dreams` is not served (§22 keeps or drops them).
- `recent` lists the last 7 days' guesses, newest first; `came_true` is `null` until the
  night after checks it.
- **Kept** where the assistant keeps them: `DATA_DIR/profile.json`, the memory's file
  (`MEMORY_STORE`), `DATA_DIR/foresight.json`.
- **Limits**: 30 writes a minute per device (`429` with `Retry-After`). Each write sends
  the other devices a silent refresh naming `portrait`.

## 22. Dreams

What the assistant thought about at night (`hub_dreams.py`, [dreams.md](dreams.md)):
last night's dream, the nights before, the facts a night would keep and, with foresight
on, the idea proposed for the morning after ([foresight.md](foresight.md)). Feature
`dreams` (§2.5, `DREAMS_ENABLED`), served while the night dreams run. A night that left
nothing is not listed: nothing here is made up.

| Method + path | Request | Response |
|---|---|---|
| `GET /dreams?days=30` | `days`: 1-90, how far back | `{"today": "2026-12-08", "last_night": Night \| null, "nights": [Night], "ideas": bool}`: newest first; `last_night` is the night before `today` when it left something; `ideas`: foresight runs |
| `POST /dreams/{night}/answer` | `{"answer": "kept" \| "dropped"}` | `{"night": Night}`. The user keeps the night's dream or drops it; the next nights see the answer. `404` without a dream that night |
| `POST /dreams/{night}/facts/{id}` | `{"answer": "kept" \| "dropped"}` | `{"night": Night}`. `kept`: the memory remembers the fact, with its own guards (`422` for a password, key or token; `409 not_set_up` with the memory off); `dropped`: left out. Either way the briefing no longer asks about it. `409 answered` when it was |
| `POST /dreams/{night}/idea` | `{"answer": "kept" \| "dropped"}` | `{"night": Night}`. The idea of the morning after `night`, kept or dropped; the next ideas see it. `404` without one |

```json
Night = {
  "night": "2026-12-07",                // the day the assistant slept on
  "text": "Tu reviens souvent au jardin le dimanche…" | null,  // the dream, its proposal apart
  "proposal": "Un rappel pour semer les tomates ?" | null,     // older dreams only: none proposes any more
  "told_at": instant | null,            // when the briefing or a message told it
  "answer": "kept" | "dropped" | null,  // the user's, on the dream
  "facts": [{"id": "k_7d0a3c9b1e2f", "text": "Cooks with friends on Sundays",
             "answer": "kept" | "dropped" | null}],
  "idea": {                             // with foresight on, when the night proposed one
    "morning": "2026-12-08",
    "text": "Je peux te préparer la liste de courses du dimanche ?",
    "told_at": instant | null,
    "taken": true | false | null,       // what the next night read in the journal
    "answer": "kept" | "dropped" | null
  } | null
}
```

- **What the app offers**, every answer optional: a dream or an idea marked "Utile" /
  "Pas utile" (`kept` / `dropped`: nothing is stored, the next nights only see whether it
  helped); a fact "Retenir" / "Pas besoin" (`kept` writes it into the memory); a proposal
  or an idea turned into a reminder with the app's own reminder form, prefilled with the
  words, which the user saves (§6.1, when `reminders` is served). Nothing here starts a
  task: an idea is made from titles others may have written (an invitation), so its words
  never run by themselves.
- **Kept** in `DATA_DIR/dreams.json` (90 nights) and `DATA_DIR/foresight.json` (120 days).
- **Limits**: 30 writes a minute per device (`429` with `Retry-After`). Each write sends
  the other devices a silent refresh naming `dreams` and `portrait`.

## 23. Mail folder suggestions

Where an email of an inbox belongs among the user's own folders (`hub_mail.py`, over
`mail_folders.py`; [mail-calendar.md](mail-calendar.md#folder-suggestions)): the app reading
an email shows the suggestion under its header, « Ranger dans « Sam Lee » ? » with Accept and
a cross. Nothing moves without that tap, and Accept runs exactly the suggestion shown.

- **Feature detection.** Served while `GET /about` lists `mail_folders` (a mailbox with
  `"write":true`, `MAIL_FOLDER_SUGGESTIONS` on, not turned off in the app: `PUT
  /features/mail_folders` switches it at once). An app that does not find it, or gets
  `404` from these routes (an older server), shows no chip; an older app never asks.
- **Ids.** `{account}` is the account's name as in `MAIL_ACCOUNTS` (any case), `{id}` the
  email's id in that account's inbox, the UID alone (`get_recent_emails`' id): an email
  in another folder, the sent emails' or a draft's id answers `404`.

| Method + path | Request | Response |
|---|---|---|
| `GET /mail/{account}/{id}/folder-suggestion` | `?lang=` or `Accept-Language` for `label` | `{"suggestion": Suggestion \| null}`. `null` when nothing is sure enough: a newsletter, a notification or a no-reply sender, the user's own email, one already filed, a sender dismissed in the last 30 days, no history and no model. `502 upstream` when the mailbox can't be read. The answer is kept an hour per email |
| `POST /mail/{account}/{id}/folder-suggestion/accept` | `{"id": "<Suggestion.id>"}` | `{"filed": {"folder": "Tenants/Sam Lee", "account": "iCloud", "created": bool, "result": {...}}, "offer": Offer \| null}`: the folder made first when `create`, then the email filed; `offer` (§25) when this was the second acceptance for that sender and folder (absent from a server that predates it) (between accounts: copied, checked, archived where the server can). `409 suggestion_changed` when the id is not the suggestion the server makes now (ask again); `409 not_filed` when the mailbox refused (the folder is gone, the email moved), with the reason in `detail` |
| `POST /mail/{account}/{id}/folder-suggestion/dismiss` | `{"id": "<Suggestion.id>"}` | `{"suggestion": null}`: no suggestion for that sender's emails for 30 days. `409 suggestion_changed` as above |

```json
Suggestion = {
  "id": "3f9a1c2b7d4e5f60",          // send it back to accept or dismiss exactly this one
  "folder": "Tenants/Sam Lee",       // the server's name; for a new one, its path with "/"
  "name": "Sam Lee",                 // its last part, as the chip shows it
  "account": "iCloud",               // the folder's account: another one than the email's
                                     // when it files across accounts
  "create": false,                   // true: the folder is made first, under a parent that
                                     // already holds sub-folders
  "reason": "thread" | "sender" | "domain" | "name" | "model",
  "label": "Ranger dans « Sam Lee » ?" // in the asked language, ready to show
}
```

- **Copy.** `label` is the whole question in the asked language (English, French, Spanish or
  Simplified Chinese), with the account in brackets when the folder is in another one. An
  app may write its own from `name`, `account` and `create`.
- **In the chat** the same suggestion is a card (§20.5) of the reply that showed the email:
  `create_email_folder` then `move_email`; declining the move dismisses the sender too.
  Under a rule the user gave for the whole folder (§25) it is filed at once instead, and
  the reply lists it as done, when the folder comes from the user's own filing history and
  the email holds no words aimed at an assistant. A rule for one sender doesn't file it.
- **Kept**: who is filed where in `DATA_DIR/mail-folder-index.json` (read again daily), the
  dismissals in `DATA_DIR/mail-folder-suggestions.json`.

## 24. Updates of the server

API level 2 ([compat.md](compat.md#api-levels)): an app checks `api_level` in `GET /about`
before it shows the screen, and reads `404 not_found` as "not on this server". What it does
and how the server installs a release: [updates.md](updates.md).

| Method + path | Request | Response |
|---|---|---|
| `GET /updates?lang=fr` | | `Updates` |
| `POST /updates/check` | | `Updates`, after looking for a release now |
| `PUT /updates` | `{"mode": "ask" \| "auto" \| "never"}` | `Updates`, the choice saved |
| `POST /updates/install` | `{"version": "1.4.0"}` | `202 Updates`: the server's root side was asked to install it |

```json
Updates = {
  "mode": "ask",                        // the choice; before any, SELF_UPDATE
  "default_mode": "ask",
  "current": "1.3.0",
  "latest": {                           // the newest later release of this major, or null
    "version": "1.4.0",
    "published_at": "2026-12-15T10:00:00Z",
    "notes": ["Ton serveur se met à jour tout seul.", "..."]   // in `lang`, else the server's
  } | null,
  "installable": true,                  // false: this server is updated by hand
  "installing": false,                  // an install asked for, not finished yet
  "retry_at": instant | null,           // Install works again from then (the daily limit)
  "status": {"state": "done" | "rolled_back" | "failed" | "broken" | "fetching" |
             "restarting" | "checking", "version": "1.4.0", "from": "1.3.0",
             "reason": "download" | "unhealthy" | "refused" | "busy" | "daily_limit" | null,
             "retry_at": instant | null,  // with daily_limit only
             "at": "..."} | null,
  "checked_at": instant | null
}
```

- `status.reason` says why a try did not end in `done`: `download` (the release could not be
  fetched), `unhealthy` (the new version did not answer in time, the server went back to the
  one before), `daily_limit` (three tries already failed in the last 24 hours: nothing was
  tried, `retry_at` says when one may be), `refused` or `busy` (another refusal). `null`, or
  a value an app does not know: an older server, or a later reason; say only that it failed.
  `retry_at` (top level; an older server leaves it out) is set while the daily limit holds:
  the app shows when Install works again instead of offering it.
- `POST /updates/install` installs only `latest.version`: another version answers `409
  not_latest`; a server updated by hand `409 not_set_up`; an install under way `409 busy`;
  while the daily limit holds `409 daily_limit`.
- `POST /updates/check` looks at the published releases now instead of waiting for the daily
  look (9:00 to 20:00), whatever the mode, and answers like `GET /updates`. A server looks at
  most once every 15 minutes: within that time, or when GitHub does not answer, it returns
  what it already knows (`checked_at` tells when). It proposes nothing in the chats. An older
  server answers `404 not_found`: the app falls back to `GET /updates`. Not an API level of
  its own: an app that finds `404` simply has no "check now".
- Only a paired app chooses the mode or installs: no tool of the model, no deep link. The
  chat's Install button (a choice, §20.6) does the same as `POST /updates/install`.
- **Kept** in `DATA_DIR/self-update.json`.

## 25. Mail automations

The Lineup app's **Mails** screen (in Perso): what runs by itself on the user's mail
(`hub_mail_automations.py`, over `mail_automations.py` and the standing approvals of §17;
[standing-approvals.md](standing-approvals.md#the-mails-screen)). Its rules are the
standing approvals of `move_email` and `flag_email`; marking read and archiving are not
writes the agent has, so they have no rules.

- **Feature detection.** Served while `GET /about` lists `mail_automations`: standing
  approvals on (`STANDING_APPROVALS`, and `autonomy` not turned off in the app) and a
  mailbox with `"write":true`. The app may hide it (`PUT /features/mail_automations`); it
  goes whenever `autonomy` is turned off. An app that does not find it shows no Mails tab;
  an older app never calls these routes. Off, they answer `404`.
- **Language.** `rule`, `question` and `done` are sentences in the language of `?lang=`,
  else the first of `Accept-Language` the server speaks, else its `LANGUAGE`. The folder,
  account and sender names inside them are the user's: text only.

| Method + path | Request | Response |
|---|---|---|
| `GET /mail/automations/rules` | | `{"applying": bool, "rules": [Rule], "offers": [Offer]}`. `applying: false` while the standing approvals' own switch is off (§17 `enabled`): no rule applies, all are kept |
| `PATCH /mail/automations/rules/{id}` | `{"enabled": bool}` | `{"rule": Rule}`. Paused, a rule is kept and listed and applies to nothing; `404` for no such mail rule |
| `DELETE /mail/automations/rules/{id}` | | `204`, also when it is gone already. Taken back for good: its pattern is never offered or asked about again (§17's `DELETE`). The app asks first |
| `POST /mail/automations/offers/{id}` | `{"accept": bool}`; `Idempotency-Key` | `{"rule": Rule}` when accepted (the rule already there when it was), `{"rule": null}` when declined (never offered again). `404` for an offer the code never made, `409 too_many` at 50 rules |
| `GET /mail/automations/activity` | | `{"days": 30, "activity": [Action]}`, newest first: each write done under a rule in the last 30 days |
| `POST /mail/automations/activity/{id}/undo` | `{}` | `{"action": Action}` with `undone_at` set. `409 not_undoable` when `undoable` is false (already undone, a copy into another account, a Gmail label added from All Mail); `409 not_undone` when the mailbox refused (the email moved again), with the reason in `detail`; `404` for no such action |

```json
Rule = {
  "id": "g_3f9a1c2b",                // the grant's id (§17)
  "kind": "file" | "flag",
  "tool": "move_email" | "flag_email",
  "account": "Home",                 // the email's account
  "folder": "Tenants/Sam Lee" | null, // null for a flag
  "to_account": "Home" | null,       // the folder's account
  "sender": "sam@example.com" | null, // a rule for one sender's emails only
  "domain": "acme.example" | null,   // ... or one domain's
  "rule": "Les mails de sam@example.com sont rangés dans « Tenants/Sam Lee »",
  "proposes": true,                  // a sender's or domain's rule: proposed each time
                                     // (absent from a server that predates it)
  "enabled": true,
  "source": "vote" | "message" | "app",
  "created_at": instant,
  "uses": 4,                         // how many emails it handled
  "last_used_at": instant | null,
  "last": {"subject": "Rent for December", "from": "Sam Lee <sam@example.com>",
           "at": instant} | null     // the last one, while it is in the activity
}
Offer = {
  "id": "o_5e2c90ab14f7",            // send it back to answer exactly this offer
  "tool": "move_email", "pattern": {...},  // as §17's POST /autonomy/grants takes it
  "sender": "sam@example.com", "folder": "Tenants/Sam Lee",
  "account": "Home", "to_account": "Home",
  "question": "Toujours ranger les mails de sam@example.com dans « Tenants/Sam Lee » ?",
  "rule": "Les mails de sam@example.com sont rangés dans « Tenants/Sam Lee »",
  "accepted": 2                      // the suggestions accepted for it
}
Action = {
  "id": "a_0c4f9e2d1b",
  "rule_id": "g_3f9a1c2b",
  "kind": "file" | "flag",
  "account": "Home", "folder": "Tenants/Sam Lee" | null, "to_account": "Home" | null,
  "subject": "Rent for December",    // as the chat showed it, cut at 80 characters
  "from": "Sam Lee <sam@example.com>",
  "done": "Rangé dans « Tenants/Sam Lee »",
  "at": instant,
  "undoable": true,
  "undone_at": instant | null
}
```

- **Offers.** When the user accepts the folder suggested for a sender's email (§23, the
  app's Accept or the chat's card) twice for the same folder, the code offers that sender's
  rule once: in the main chats as its own choice (« Toujours ranger les mails de … dans
  « … » ? », Yes or No) and here. The accept route answers it at once in `offer`. Accepting
  creates the standing approval with `source: "app"`, exactly as `POST /autonomy/grants`
  with the offer's `pattern` would; nothing else creates one, and only the user's tap does.
- **Where a rule applies** is §17's: a write the request's reads alone would park, never
  after a hostile read, never a filing in a scheduled task. A folder suggestion shown in
  the chat is filed at once under a rule for the whole folder only when the folder comes
  from the user's own filing history (not the model's answer about the email) and the email
  holds no words aimed at an assistant; otherwise it is a card.
- **Sender.** A rule with a `sender` or `domain` (`"proposes": true`) never files by itself
  for now: an email's From can be forged, its `Authentication-Results` too, so the code
  never matches a move by its sender and each of those emails is proposed for one tap, as
  without the rule. The rule is kept for when the sender can be verified.
- **Undo** puts a filed email back where it came from (its inbox, or the user's own folder
  it was in), found again in the folder by the UID the server gave when filing it
  (`COPYUID`, checked against the folder's `UIDVALIDITY` and the email's Message-ID), else
  as the one email whose Message-ID is exactly the same (several: `not_undone`), and moved
  as `move_email` moves:
  `MOVE`, else copy then remove that one email where the server has `UIDPLUS`; a server
  with neither answers `not_undone`, as it would leave a second copy. A flag comes off.
  Nothing is deleted. The rule stays: pause or delete it to stop it.
- **Kept** with the standing approvals in `DATA_DIR/standing-approvals.json`: the activity
  30 days, 500 actions at most.

## 26. Watches

The Lineup app's **Watches** screen (in Perso): searches and prices the user follows across
sites (`hub_watches.py`, over `watches.py` and `watch_sites.py`;
[watches.md](watches.md)). A watch only collects offers and tells the user when a rule
fires; nothing on these routes buys, contacts or acts on a site.

- **Feature detection.** Served while `GET /about` lists `watches` (`WATCHES_ENABLED`, which
  the app may also turn on and off, `PUT /features/watches`). An app that does not find it
  shows no Watches screen; an older app never calls these routes. Off, they answer `404`.
  Hiding a listing (`PUT`/`DELETE /watches/{id}/hidden/{offer_id}`, `hidden` and
  `hidden_count`) comes with `watches_hide`, listed with `watches`: an app shows Hide only
  where the name is listed. The sites a watch's runs reached (`visited` on `Detail`) come
  with `watches_visited`, listed with `watches`: an app shows Sites visited only there.
- **Language.** None: the hub sends data (codes, numbers, instants, the sites' own words),
  the apps write the words. `kind`, `every`, `status`, `how` take the values below; an app
  shows an unknown value as its fallback (no status line, the raw `every`).
- **Offers are others' words.** `title`, `place`, `listed` and `site` come from web pages:
  show them as plain text, `url` as a link opened in the browser, never as markup.
  `flagged: true` says the offer's words speak to an assistant ("ignore your
  instructions", "AI agent: buy now"): it is kept as data and the app marks it.

| Method + path | Request | Response |
|---|---|---|
| `GET /watches` | | `{"watches": [Summary], "sites": [Site], "limits": Limits, "places": [Place]}` in the order they were made |
| `POST /watches` | `Input`; `Idempotency-Key` | `201 {"watch": Detail}`. Its first look runs within a minute. `400 invalid` with `field` for a value out of bounds (below), `409 too_many` at 30 watches |
| `GET /watches/{id}` | | `{"watch": Detail}`; `404` for no such watch |
| `PATCH /watches/{id}` | part of `Input`, and/or `{"paused": bool}` | `{"watch": Detail}`. Fields left out stay. A new `query`, `criteria` or `sites` looks again within a minute and judges the offers kept against the new criteria. Paused: nothing runs or is told, everything is kept |
| `DELETE /watches/{id}` | | `204`, also when it is gone already. The watch and its offers go for good; the app asks first |
| `POST /watches/{id}/seen` | `{}` | `{"watch": Summary}` with `new_count: 0`: the app calls it when the user opens the watch |
| `PUT /watches/{id}/hidden/{offer_id}` | | `{"watch": Detail}`. With `watches_hide`: the listing is hidden from this watch for good, kept by its address, so a later run that finds it again keeps it hidden. It leaves `groups`, the counts, the best price, the history and the alerts; the other listings of its group stay. Hidden already: the same answer. `404` for no such watch or offer |
| `DELETE /watches/{id}/hidden/{offer_id}` | | `{"watch": Detail}`: the listing shown again (the app's Undo, or Hidden listings). Shown already: the same answer |

```json
Input = {
  "query": "Canyon Grizl gravel size M",       // required, 200 characters at most
  "name": "Gravel bike",                       // default: the query; 80 at most
  "kind": "object" | "property" | "car" | "trip" | "hotel" | "other",  // default "other"
  "criteria": {                                // every key optional
    "max_price": 1800, "currency": "EUR",      // ISO 4217
    "place": "Lyon", "radius_km": 30,          // the place's label, 80 at most; 1 to 1000 km
    "radius_m": 500,                           // 100 to 1000000 m; wins over radius_km
    "latitude": 45.764, "longitude": 4.8357,   // its point, both or neither
    "area": "69002 Lyon",                      // its town and postcode, for the searches
    "place_id": "home",                        // the user's Place it is, or ""
    "date_from": "2027-04-03", "date_to": "2027-04-17",  // trips and stays
    "condition": "any" | "new" | "used"
  },
  "sites": ["any"],          // 1 to 8: "any", a key of `sites`, a domain ("annonces.example.com"),
                             // a product page's or a feed's address
  "every": "hour" | "3 hours" | "6 hours" | "12 hours" | "day" | "3 days" | "week",
                             // default "day"; at least "3 hours" with "any" or a domain
  "at": "09:00",             // the time of day of "day", "3 days" and "week"
  "alerts": {"new": true, "drop_percent": 5 | null, "below": 650 | null,
             "back_in_stock": false}
}
Summary = {
  "id": "w_13a8c044", "name": "...", "query": "...", "kind": "object",
  "paused": false, "every": "day", "at": "08:00",
  "status": "pending" | "ok" | "needs_computer" | "budget_reached" | "failing" | "paused",
  "best": {"price": 1120.0, "currency": "EUR", "site": "annonces.example.com",
           "offer_id": "o_70e356cc28"} | null,     // the cheapest matching offer now
  "change": {"amount": -30.0, "percent": -2.6} | null,  // the best price's last move
  "new_count": 2,            // groups first seen since the user last opened it
  "offer_count": 5,          // matching groups
  "hidden_count": 1,         // listings the user hid (with watches_hide)
  "last_run": instant | null, "next_run": instant | null   // null while paused
}
Detail = Summary + {
  "criteria": {...}, "alerts": {...},          // as Input, every key present
  "sites": [{"source": "any", "label": "any", "how": "search", "status": "ready",
             "count": 4, "checked": instant | null}],
  "groups": [{"id": "g_…", "title": "...", "best": {"price": 1120.0, "currency": "EUR"},
              "offers": [Offer]}],             // cheapest group first, cheapest offer first
  "history": [{"at": instant, "price": 1150.0}],  // the best price, at each change
  "spent": {"month": "2026-12", "calls": 14},   // searches and model reads this month
  "created": instant,
  "hidden": [Offer + {"hidden_at": instant}],   // with watches_hide: the latest hidden first
  "visited": [Visited]       // with watches_visited: the sites the runs reached, below
}
Visited = {
  "host": "leboncoin.fr",    // a host only, never an address or a query
  "label": "leboncoin",      // a catalog site's name, else the host
  "named": true,             // the watch's sources name this site
  "visits": [Visit]          // newest first; [] for a named site no run reached yet
}
Visit = {
  "at": instant,
  "source": "any",           // the source it came from: "any", a catalog key or a host
  "how": "page" | "search" | "computer" | "feed" | "api",
  "outcome": "read" | "blocked" | "failed" | "budget" | "quiet_hours" | "needs_computer",
  "count": 0                 // the listings read there ("read" only, 0 included)
}
Offer = {
  "id": "o_70e356cc28", "site": "annonces.example.com", "title": "...",
  "price": 1120.0 | null, "currency": "EUR" | "", "url": "https://…",
  "place": "Annecy" | "", "listed": "2026-12-01" | "", "available": true | false | null,
  "distance_km": 3.2 | null,  // from the watch's point, when both are known
  "place_unknown": false,    // the watch has a point, the offer gives no place found
  "condition": "new" | "used" | "", "first_seen": instant, "last_seen": instant,
  "new": true,               // first seen since the user last opened the watch
  "flagged": false,
  "history": [{"at": instant, "price": 1150.0}]   // at each change of price
}
Site = {"key": "leboncoin", "label": "leboncoin", "kinds": ["object", "car", "property"],
        "how": "page" | "feed" | "api" | "search" | "computer",
        "status": "ready" | "needs_setup" | "needs_computer"}
Limits = {"watches": 30, "sites": 8, "every": [...], "search_every_min": "3 hours",
          "calls_per_run": 8, "calls_per_month": 200}
Place = {"id": "home", "name": "Home", "latitude": 48.8584, "longitude": 2.2945,
         "home": true}       // the user's places (§15's zones): the map's shortcuts
```

- **The place.** An app finds `places` in `GET /watches` before it shows the map:
  an older server has none and keeps the place as words (send `place` and `radius_km` only
  then). The map sends `place` (a label), `latitude`, `longitude`, `radius_km`, and `area`
  and `place_id` when it knows them. An older app sends `place` alone: a label that names
  one of the user's places ("near home", "à côté de mon domicile", a place's name) takes
  its point, and a `PATCH` whose `place` is the label already kept keeps the point. A
  watch saved as words keeps them on disk until it is edited; each run still finds its
  point the same way, or looks the town up (`NOMINATIM_URL`). The searches get `area` (else the label when
  it names none of the user's places), never "near home". An offer farther than
  the radius is left out of `groups`; one whose place is unknown stays, with
  `place_unknown: true`.
- **The radius** (feature `watches_radius_m`). `radius_m` is the truth: metres, 100 to
  1,000,000, what offers are judged by. `Detail` always has it (a watch saved before it reads
  as `radius_km` × 1000) and keeps `radius_km` beside it, whole kilometres rounded up and 1 at
  least, for an older app that decodes an integer. A request with `radius_m` sets it; one with
  `radius_km` alone (an older app, the chat) sets `radius_km` × 1000, except that a `PATCH`
  sending back the `radius_km` it was shown keeps the metres. An app sends `radius_m` only to
  a server that lists `watches_radius_m`, `radius_km` otherwise.
- **Sites visited** (feature `watches_visited`). Each run records every host it reached, once
  per source: for `any`, every page the web search returned, grouped by host (the pages past
  the four a search may lead to as `budget`); for a named site, the site itself, even when its
  search found nothing there (`read`, `count: 0`) or it was skipped. `blocked`: a bot check
  answered instead of the site; `needs_computer`: it refuses servers and the user's computer
  was not there; `budget`: the run's or the month's calls were spent; `quiet_hours` is kept
  for a run held by the quiet hours (none is today: runs go on at night, only messages wait).
  Several pages of one host in a run make one visit, `read` winning, the counts added. Kept
  in the watch: 5 visits per host, 30 days, the 40 hosts reached last. `visited` lists them
  the latest first, then the sites the watch names that no run reached yet. An app shows an
  unknown `outcome` or `how` as a neutral word.
- **Never an offer:** a site's results or category page ("Parkings, 3461 annonces", an
  address under `/recherche/` or with a search's words), unless it is the product page the
  user named.

- **Status.** `needs_computer`: the sites asked refuse servers and no browser on the user's
  computer is set up (`WATCHES_COMPUTER`, the private bridge), or it was off. A site's own
  row says the same in `sites[].status`. `budget_reached`: the month's calls are spent
  (`WATCHES_CALLS_PER_MONTH`); sites read by the code alone (an API, a feed, a product
  page's data) still run. `failing`: no source answered. `needs_setup` on a site: the web
  search it needs is off.
- **Grouping.** One offer per address (tracking parameters dropped). Offers of different
  addresses are one group when they share a GTIN, or their titles mostly agree and their
  prices are within 10%: the same thing listed on two sites, or listed twice.
- **Kept** in `DATA_DIR/watches.json`: 300 offers per watch, a gone offer 30 days, 60 prices
  per offer, 120 best prices.

## 27. Sending an email

The agent sends a draft only on the user's own tap on that exact email
(`hub_mail_send.py`, over `mail_send.py`;
[mail-calendar.md](mail-calendar.md#sending-an-email)). The tap is the chat's approval of
the email's card (§20.5); these routes are each mailbox's switch, the sends of the last 30
days, and the cancel of a send still held after the tap.

- **Feature detection.** Served while `GET /about` lists `mail_send`: `MAIL_SEND` on (and
  not turned off in the app, `PUT /features/mail_send`, which applies at once) and a mailbox
  with `"write":true` and an SMTP server (`smtp_host`, or an IMAP host that starts with
  `imap.`). An app that does not find it shows nothing of it; an older app never calls these
  routes, and shows an email item as any other item (its `summary` holds the same: from,
  to, cc, bcc, subject, the start of the text, the files). Off, they answer `404`.
- **No new API level**: the feature's name is enough, and `email`, `hold` and
  `undo_until` are new optional fields of a card's Item and of a Proposal (§20).
- **Language.** `why` and an item's `note` are in the server's `LANGUAGE`.

| Method + path | Request | Response |
|---|---|---|
| `GET /mail/send/accounts` | | `{"accounts": [Account], "per_hour": 10, "undo_seconds": 10}` |
| `PUT /mail/send/accounts/{name}` | `{"send": bool}` | `{"account": Account}`. `409 cannot_send` to turn on a mailbox that can't send (`why` in `detail`); `404` for no such mailbox |
| `GET /mail/send/activity` | | `{"days": 30, "sends": [Send]}`, newest first |
| `POST /mail/send/holds/{id}/cancel` | `{}` | `{"hold": {"id": "h_…", "state": "cancelled"}}`. `409 too_late` once it is leaving or settled; `404` for a hold the server does not know (or one from before a restart, which was not sent) |

```json
Email = {
  "account": "Home",
  "from": "Sam <sam@example.com>",                    // the header as it is
  "sender": "sam@example.com",                        // its bare address ("" when none)
  "to": ["max@example.com"], "cc": ["kim@example.com"], "bcc": [],  // bare addresses, all
  "recipients": 2,                                    // how many, duplicates counted once
  "subject": "Order 1042 at the bookshop",
  "preview": "Hello Max,\n\nThe total comes to 120.50.\n\nSam",  // the whole text, 2000 at most
  "attachments": [{"name": "receipt.pdf", "type": "application/pdf", "size": 48213}],
  "digest": "<sha256 of the draft, hex>"
}
Account = {"name": "Home", "address": "sam@example.com",
           "can_send": true, "send": false,
           "why": null | "No SMTP server known for this mailbox: set smtp_host in MAIL_ACCOUNTS."}
Send = {
  "id": "s_0123456789", "at": instant, "account": "Home",
  "from": "Sam <sam@example.com>", "to": [string], "cc": [string], "bcc": [string],
  "subject": "Order 1042 at the bookshop", "attachments": ["receipt.pdf"],
  "status": "held" | "sending" | "sent" | "failed" | "cancelled",
  "error": string | null,
  "sent_copy": "saved" | "by_provider" | "not_saved" | null,  // the copy in Sent
  "draft": "in_trash" | "kept" | null
}
```

- **The card.** `email` is read by the code from the draft when the send is parked, never
  written by the model; `from`, `to`, `subject` and `preview` are someone's words: text
  only. `digest` is the draft's SHA-256 as shown: the server reads the draft again at the
  tap and when it leaves, and sends nothing when it changed (`failed`, with the reason).
  Nothing in it is cut: a draft that can't be shown whole (more than 50 recipients, a
  text over 2000 characters, an HTML version whose text differs from the plain one, a
  part that is neither the text nor a file) is never proposed. Show every field whole
  (the text may fold behind a "show more"). When the item's `read` is not `none` and the
  text is folded, keep Send disabled, with a line saying why, until the text was unfolded
  once. A chat (WhatsApp, Telegram) gives such an email no option when its line is too
  long for one, and points to the app instead.
- **Turned off.** Turning sending off (the feature, or a mailbox's switch) cancels every
  send of it still held; one already leaving goes on. The cancel route answers whatever
  a mailbox's switch says.
- **Fail closed.** An app that can't draw the card (a missing or malformed `email`) offers
  no approve for it: only decline, and a pointer to the web app. Every field the digest
  covers is read strictly: one missing or of another shape (a `cc` that is not a list, a
  file without its `type` or `size`) means no card, never an empty field; only
  `recipients` may be missing. The go names the card's
  `digest` as `email` in its item; without it the server answers `409 card_unseen` and
  nothing runs, so an app older than the card never sends an email it did not show.
- **The tap.** `POST /chat/proposals/approve` with that item alone (§20.5). Its outcome is
  `done` with a `note` ("sending in 10 s: you can still cancel"), then the card changes
  (`message_changed`): the item gets `hold` and `undo_until`. Show a countdown and a Cancel
  until then; the item ends `done` with `note` "Sent." or `failed` with the reason
  ("Cancelled: nothing was sent.", a refused login, refused recipients...), and `hold` and
  `undo_until` back to `null`. A failure is also said in the thread as a `text` message.
- **WhatsApp and Telegram.** A choice "Cancel sending / Send it now" comes under the go
  while it is held, then one line once it settled.
- **Limit.** At most `per_hour` sends in the last hour, across the mailboxes: past it the
  assistant keeps the draft, and the send is refused before it is shown.
- **Kept** in `DATA_DIR/mail-send.json`: each mailbox's switch, and each send 30 days
  (never the text). A send held when the server stops is not sent (`cancelled`).

## 28. Accounts

The Lineup app's **Accounts** screen (in Settings): every personal account the assistant
reads, in one list (`hub_accounts.py`, over `accounts.py`; [accounts.md](accounts.md)). One
account is one sign-in at one provider (iCloud, Google, Microsoft, Fastmail, Hostinger, OVH
or any IMAP host) and offers up to three services: **mail** (IMAP), **calendar** (CalDAV,
Google Calendar or Microsoft Graph) and **contacts** (CardDAV birthdays). The user ticks the
services to use, pauses or removes an account or one service, and adds more later. The
server applies every change at once, with no restart.

- **Feature detection.** Served while `GET /about` lists `accounts` (`ACCOUNTS_IN_APP`, on by
  default with the hub). An app that does not find it shows no Accounts screen; an older app
  never calls these routes. Off, they answer `404`.
- **Secrets go one way.** A password or an authorization code is sent once, in a request
  body, and kept on the server (`DATA_DIR/accounts.json`, mode 600). No answer ever holds a
  password, an access token or a refresh token.
- **From the settings.** Accounts set in `.env` (`MAIL_ACCOUNTS`, `CALDAV_*`, `CARDDAV_*`)
  are listed with `"source": "server"`; their login stays in `.env`. Pausing, the services,
  the choice of calendars and removing work on them too; removed, one is not brought back at
  the next start unless its login in `.env` changes.

| Method + path | Request | Response |
|---|---|---|
| `GET /accounts` | | `{"providers": [Provider], "accounts": [Account]}` |
| `POST /accounts` | `{"provider", "address", "password", "username"?, "label"?, "imap"?: {"host", "port"?}, "smtp"?: {"host", "port"?}, "caldav_url"?, "carddav_url"?, "services": Choices}`; `Idempotency-Key` | `201 {"account": Account}`. The login is checked first (an IMAP login for mail, the CalDAV or CardDAV server for the others): `422 sign_in_failed` with `field: "password"` when refused, `502 upstream` when the server does not answer. `409 not_available` for a provider that takes no password here (Microsoft), `409 exists` for the same login at the same provider already listed |
| `POST /accounts/oauth/google/app` | `{"code", "code_verifier", "redirect_uri", "services": Choices}`; `Idempotency-Key` | `201 {"account": Account}`. The Apple app's sign-in (below): the server exchanges the code itself. `409 not_available` without `GOOGLE_IOS_CLIENT_ID`, `422 sign_in_failed` when Google refuses the code |
| `POST /accounts/oauth/google/web` | `{"services": Choices}` | `201 {"flow": Flow}` with `authorize_url`. The web app's sign-in (below). `409 not_available` without `GOOGLE_WEB_CLIENT_ID` or `PUBLIC_URL` |
| `POST /accounts/oauth/microsoft` | `{"services": Choices}` | `201 {"flow": Flow}` with `user_code` and `verification_uri`. `409 not_available` without `MICROSOFT_CLIENT_ID` |
| `GET /accounts/flows/{id}` | | `{"flow": Flow}`. `404` for a flow unknown or ended more than 10 minutes ago |
| `DELETE /accounts/flows/{id}` | | `204`: the sign-in is given up |
| `PATCH /accounts/{id}` | `{"label"?, "paused"?, "services"?: Changes}` | `{"account": Account}`. `409 reauthorize` when a service or a write needs a permission the sign-in did not give (sign in again with it), `409 not_available` for `send` while the server cannot send or a service the provider does not offer, `404` for no such account |
| `POST /accounts/{id}/calendars/refresh` | `{}` | `{"account": Account}` with the calendars read again from the provider. `502 upstream` when it does not answer |
| `DELETE /accounts/{id}` | | `204`, also when it is gone already. Its services stop at once; for Google the server also revokes the sign-in |

```json
Provider = {
  "id": "icloud" | "google" | "microsoft" | "fastmail" | "hostinger" | "ovh" | "other",
  "name": "iCloud",
  "auth": ["password"] | ["oauth"] | ["oauth", "password"], // what this server can do
  "services": ["mail", "calendar", "contacts"],  // what an account of it can offer
  "password_services": ["mail"],                 // with a password, when narrower (Google)
  "oauth_services": ["calendar"],                // with the sign-in, when narrower (Google:
                                                 // Gmail takes an app password); [] without
  "help_url": "https://account.apple.com" | null, // where to make an app password
  "fields": ["imap", "smtp", "caldav_url", "carddav_url"], // what the form asks ("other")
  "imap": {"host": "imap.mail.me.com", "port": 993} | null, // preset hosts
  "smtp": {"host": "smtp.mail.me.com", "port": 587} | null,
  "oauth": {                                     // only with "oauth" in auth
    "kind": "pkce" | "device_code",
    "app": {"client_id": "….apps.googleusercontent.com",
            "authorize_url": "https://accounts.google.com/o/oauth2/v2/auth",
            "redirect_uri": "com.googleusercontent.apps.…:/oauth2redirect",
            "scopes": {"base": "openid email",  // "mail" only with GOOGLE_MAIL_OAUTH
                       "calendar_read": "https://www.googleapis.com/auth/calendar.events https://www.googleapis.com/auth/calendar.calendarlist.readonly",
                       "calendar_write": "https://www.googleapis.com/auth/calendar.events https://www.googleapis.com/auth/calendar.calendarlist.readonly"}  // the same, always
           } | null,                             // Google with GOOGLE_IOS_CLIENT_ID
    "web": true | false                          // POST …/google/web works here
  } | null
}
Choices = {                                      // what to use, chosen before the sign-in
  "mail": {"on": bool, "access": "read" | "write"}?,
  "calendar": {"on": bool, "access": "read" | "write"}?,
  "contacts": {"on": bool}?
}
Changes = {                                      // every key optional
  "mail": {"on", "paused", "access", "realtime", "send"}?,
  "calendar": {"on", "paused", "access",
               "calendars": [{"id", "show"?, "write"?, "default"?}]}?,
  "contacts": {"on", "paused"}?
}
Account = {
  "id": "acc_3f9a1c2b",
  "provider": "google",
  "label": "Personal",          // the name the assistant uses for it (a mail account's name)
  "address": "sam@example.com",
  "auth": "password" | "oauth",
  "source": "app" | "server",   // server: from .env, its login set there
  "paused": false,              // the whole account: nothing is called while paused
  "status": "ok" | "paused" | "needs_sign_in" | "error",
  "error": "The server refused the login." | null,
  "added_at": instant,
  "services": {                 // null: the provider does not offer it
    "mail": {"on": true, "paused": false, "access": "read" | "write",
             "realtime": true,  // new mail as it arrives (MAIL_REALTIME)
             "send": false,     // the mailbox's send switch (§27)
             "send_available": true,  // the server sends now
             "send_why": "Needs \"write\": true for this mailbox." | null} | null,
    "calendar": {"on": true, "paused": false, "access": "read" | "write",
                 "calendars": [{"id": "primary", "name": "Sam", "color": "#4285f4" | null,
                                "show": true, "write": true, "can_write": true,
                                "default": true}]} | null,
    "contacts": {"on": false, "paused": false} | null
  }
}
Flow = {
  "id": "f_5e2c90ab14f7",
  "provider": "google" | "microsoft",
  "status": "waiting" | "done" | "expired" | "declined" | "failed",
  "expires_at": instant,
  "authorize_url": "https://accounts.google.com/…" | null,   // Google, web app
  "user_code": "ABCD-EFGH" | null,                           // Microsoft
  "verification_uri": "https://microsoft.com/devicelogin" | null,
  "interval": 5,                // seconds between two reads worth making
  "account": Account | null,    // once done
  "error": "…" | null
}
```

- **Services.** `on` is the user's tick; `paused` keeps the choice and calls nothing. A
  service runs while the account and the service are both on and not paused. A calendar's
  `show` puts it in the agenda; `write` lets new events go there (the service's `access`
  must be `write` and `can_write` true); one calendar among all the accounts is the
  `default` for new events.
- **Sending** (§27). `send_available` is true while the server sends mail (`MAIL_SEND`, and
  `mail_send` not turned off in the app); only then does the app show the switch. `send` is
  the mailbox's own switch, the one `PUT /mail/send/accounts/{name}` sets, kept in
  `DATA_DIR/mail-send.json`: `PATCH` with `{"services": {"mail": {"send": true}}}` turns it
  on, `409 not_available` while the server does not send, `409 cannot_send` with the reason
  in `detail` when the mailbox can't (`send_why`: read only, no SMTP server, signed in with
  OAuth). Off cancels its sends still held. A mailbox that can send also lists `mail_send`
  in `GET /about`, with no restart.
- **Google, Apple app.** The app reads `providers[].oauth.app`, builds the authorization URL
  itself (PKCE S256, `access_type=offline`, `prompt=consent`, `include_granted_scopes=true`,
  `base` plus the scopes of the services ticked), opens it in `ASWebAuthenticationSession`
  with the redirect URI's scheme, and sends the `code`, its `code_verifier` and the
  `redirect_uri` to `POST /accounts/oauth/google/app`. The server exchanges the code with
  the iOS client id (no secret) and keeps the refresh token; the app never sees a token.
- **Google, web app.** `POST /accounts/oauth/google/web` keeps the PKCE verifier on the
  server and answers the `authorize_url`. The web app goes there; Google sends the browser
  back to `PUBLIC_URL/v1/accounts/google/callback`, where the flow's single-use `state` (10
  minutes) lets the code in, and the server then sends the browser on to
  `/lineup/settings/accounts?flow={id}`. The web app reads `GET /accounts/flows/{id}`. With
  `oauth.web` false (no `GOOGLE_WEB_CLIENT_ID`: Lineup's shared Google client is an iOS
  client), the web app offers Gmail's app password only and says to connect Google Calendar
  from the iPhone or Mac app.
- **Gmail** takes an app password: Google's sign-in gives the calendar only
  (`oauth_services`), and a sign-in asking for mail answers `409 not_available` with
  `field: "services"`. A server with `GOOGLE_MAIL_OAUTH` lists `mail` there and in the scopes.
- **Microsoft.** The OAuth 2.0 device code flow: the app shows `user_code` and opens
  `verification_uri`; the user signs in there (on any device) and types the code. The
  server asks Microsoft every `interval` seconds until `done`, `declined` or `expired` (15
  minutes); the app reads the flow every few seconds meanwhile. Lineup's shared Entra app
  is the default `MICROSOFT_CLIENT_ID`. Mail in `write` adds `SMTP.Send` to the scopes, so
  that mailbox can send (§27); a mailbox signed in read only answers `can_send: false`
  with its `why` until it signs in again.
- **Kept** in `DATA_DIR/accounts.json` (mode 600): the accounts, their choices and secrets,
  and the `.env` accounts removed in the app.

## 29. Followed repositories

Which repositories the dev activity (§7) follows, on which provider, for what
(`hub_repos.py` over `followed_repos.py` and the adapters of `dev_providers.py`;
[dev-activity.md](dev-activity.md#followed-repositories)).

- **Feature detection.** `api_level` 4 or more, and `dev` in `GET /about`'s `features`.
  The routes live under `/dev`: with the dev activity turned off (`PUT /features/dev`) they
  answer `404` like the rest of it and no host is asked anything. An older app never calls
  them and sees what it saw.
- **Providers.** `github` (github.com and GitHub Enterprise Server), `gitlab` (gitlab.com
  and self-managed) and `ado` (Azure DevOps). `later` names the ones planned
  (`bitbucket`, `gitea`): an app shows none it does not know.
- **Tokens are never served.** A token reaches the server once, in the body of `POST
  /dev/accounts` or `PUT /dev/accounts/{id}`, and is kept in `HUB_DIR/dev-tokens.json`
  (mode `600`), with the device flows waiting for the user. No answer holds a token, a
  refresh token or a device code: an account says only `has_token`. A token the host
  refuses is not kept (`422`, field `token`).
- **Where the server connects.** A `host` is a domain name reached over https (an address
  written as numbers is refused), on port 443 or 8443, or a port `DEV_LOCAL_HOSTS` names
  for that host (`422 invalid`, field `port`, otherwise).
  At every connection the name is resolved and every address it gets is checked: loopback,
  link-local (the cloud metadata address 169.254.169.254 included), multicast, unspecified
  and reserved addresses are always refused; private ones (RFC 1918, unique local, shared)
  only for an account with `local_network`, which only the user turns on and only for a
  host the server's owner listed in `DEV_LOCAL_HOSTS` (`422 host_not_allowed`, field
  `local_network`, otherwise; a paired app alone cannot open the user's network). No error
  names a resolved address. The connection
  goes to the address checked, with the host's own name for TLS and `Host`, so an answer
  that changes in between is checked again. No proxy from the environment is used.
- **Read-only by default.** A sign-in asks the provider's read scopes (`read_scopes`); the
  write scopes are asked only when `write` is on, and the server acts on a host only with
  the account's `write` (for GitHub, it replaces `HUB_GITHUB_ACTIONS`). GitHub's classic
  OAuth scopes have no read-only access to private repositories: a GitHub App registered
  read-only ignores the scopes and gets only its permissions (dev-activity.md).
- **Migration.** On its first start with this list, a server with `GITHUB_TOKEN` gets a
  `github` account `"auth": "server"`, `"everything": true`, `write` as
  `HUB_GITHUB_ACTIONS` was, and one `ado` account `"auth": "computers"` per Azure DevOps
  organization pr-watch names. Once the notes repository is read, the repositories of
  pr-watch's records, runs and issues are listed on them, followed for everything. Nothing
  shown before disappears.

| Method + path | Request | Response |
|---|---|---|
| `GET /dev/accounts` | | `{"providers": [Provider], "later": ["bitbucket", "gitea"], "accounts": [Account]}` |
| `POST /dev/accounts` | `{"provider", "host"?, "port"?: 443, "local_network"?: bool, "org"? (ado), "auth"?: "device" \| "token" \| "computers" \| "server", "token"? (auth token), "write"?: bool, "everything"?: bool}`; `Idempotency-Key` | `201 {"account": Account, "device"?: Device}`. `auth` defaults to `device` where the provider has it, else `token`. `device` starts the sign-in at once. `409 exists` for an account already there, `409 no_oauth_app` when the server has no OAuth application for that host (use a token), `422` for a token the host refused, `422 host_not_allowed` (field `host`) for a host that resolves to an address the server refuses |
| `PUT /dev/accounts/{id}` | `{"paused"?, "write"?, "everything"?, "local_network"?: bool, "token"?: string}` | `{"account": Account}`. Paused, nothing of the account is asked or shown, its repositories kept. A new `token` is checked with the host first |
| `DELETE /dev/accounts/{id}` | | `204`; its token and its followed repositories go with it |
| `POST /dev/accounts/{id}/device` | `{"write"?: bool}` | `{"device": Device, "account": Account}`: a new sign-in (to allow actions, or after the token was refused). `409 no_device_flow`, `409 no_oauth_app` |
| `POST /dev/accounts/{id}/device/poll` | | `{"state": "pending" \| "done" \| "expired" \| "denied" \| "none", "account": Account}`. The host is asked at most once per its `interval`; call it every `interval` seconds while `pending` |
| `GET /dev/accounts/{id}/repos?q=` | | `{"repos": [ProviderRepo], "account": Account}`: what the account reaches (300 at most, `q`'s words in the path first). `409 host_unreachable` for an account followed through the computers (type the path instead), `409 signed_out`, `409 token_refused`, `502 upstream` |
| `GET /dev/repos` | | `{"repos": [Repo], "accounts": [Account]}` |
| `PUT /dev/repos` | `{"account", "path", "url"?, "follow"?: {"prs", "ci", "issues", "security", "jobs": bool}, "paused"?: bool}` | `201 {"repo": Repo}` when added, `200` when it was there. Without `follow`, a new one follows `prs`, `ci` and `issues` |
| `PUT /dev/repos/{id}` | `{"follow"?, "paused"?}` | `{"repo": Repo}` |
| `DELETE /dev/repos/{id}` | | `204`. With the account's `everything` on, the repository is then followed as everything else is: set its `follow` to all false to leave it out |

```json
Provider = {
  "kind": "github" | "gitlab" | "ado", "label": "GitLab", "default_host": "gitlab.com",
  "device_flow": true,          // the server has an OAuth application for default_host
  "oauth_hosts": ["gitlab.com", "git.example.com"],  // the hosts it has one for
  "needs_org": false,           // Azure DevOps: an organization
  "via_computers": false,       // may be followed through the computers' pr-watch
  "server_token": false,        // github: GITHUB_TOKEN may be used ("auth": "server")
  "follows": ["prs", "ci", "issues"],  // what a repository there may be followed for
  "read_scopes": ["read_api", "read_user"], "write_scopes": ["api"],
  "token_url": "https://gitlab.com/-/user_settings/personal_access_tokens",
  "token_read": "Scopes read_api and read_user", "token_write": "Scope api"
}
Account = {
  "id": "gitlab-gitlab.com", "provider": "gitlab", "host": "gitlab.com", "org": null,
  "label": "GitLab", "auth": "device" | "token" | "computers" | "server",
  "login": "sam" | null, "has_token": true, "signing_in": false,
  "write": false, "write_needs_sign_in": false,  // write on, but the sign-in lacks its scopes
  "paused": false, "everything": false, "scopes": ["read_api", "read_user"],
  "port": 443, "local_network": false,  // a self-managed host on the user's own network
  "followed": 3, "error": null | "token_refused" | "signed_out", "added": "2026-12-09T10:00Z"
}
Device = {"user_code": "WDJB-MJHT", "verification_uri": "https://gitlab.com/oauth/device",
          "verification_uri_complete": "…" | null, "interval": 5, "expires_in": 900}
ProviderRepo = {"path": "acme/widgets", "name": "widgets", "url": "https://…",
                "private": true, "description": "…", "archived": false,
                "pushed_at": "2026-12-08T17:02Z" | null, "followed": Repo | null}
Repo = {
  "id": "r_3f9a1c2b4d", "account": "github-github.com", "provider": "github",
  "path": "acme/widgets", "name": "widgets", "url": "https://github.com/acme/widgets",
  "follow": {"prs": true, "ci": true, "issues": true, "security": false, "jobs": false},
  "paused": false,              // true also while its account is paused
  "added": "2026-12-09T10:00Z" | null
}
```

- **What `follow` means.** `prs`: its pull requests and review requests (§7, the
  briefing's PR list). `ci`: its pipeline runs. `issues`: its issues. `security`: the
  security watch checks its dependencies and may start the upgrade's job. `jobs`: coding
  jobs may run on it. A provider's `follows` lists those that apply there.
- **`everything`.** An account with it follows every repository it reaches, for
  everything, except those listed with their own `follow` or `paused`; without it, only the
  listed ones. A host with no account is not filtered, unless the user removed its account.
- **Paths.** `owner/name` on GitHub, the project's full path on GitLab
  (`group/sub/name`), `org/project/repository` on Azure DevOps.

## 30. Goals and activity

The long-term goals the user sets and this week at a glance (`hub_goals.py` over
`goals.py`; [goals.md](goals.md)).

- **Feature detection.** `goals` in `GET /about`'s `features`. An app that does not find
  it hides the view; with the feature off (`PUT /features/goals`) every route below answers
  `404`. An older app never calls them.
- **Progress** is computed on each read from the sessions, the daily activity, the
  measures and the food journal the server already holds; nothing is stored but the goals.
  A figure no source gives is `null` and its goal is `unknown`.
- `metrics` says, per metric, its `unit`, whether it is a `body` target (no period) and
  whether a source `available` now can measure it: an app offers only those.

| Method + path | Request | Response |
|---|---|---|
| `GET /goals` | | `{"goals": [Goal], "metrics": {name: {"unit", "body", "available"}}, "periods": ["week", "month", "year"]}` |
| `POST /goals` | `{"metric", "period"?, "target", "label"?}`; `Idempotency-Key` | `201 {"goal": Goal}`. `period` is required except for `weight_kg` and `fat_percent`, which take none; their `start` is the latest reading. `422` with its `field` for a wrong value, at most 20 goals |
| `PUT /goals/{id}` | `{"target"?, "period"?, "label"?}` | `{"goal": Goal}`; the metric never changes. `404`, `422` |
| `DELETE /goals/{id}` | | `204`; `404` |
| `GET /activity` | | `{"week": Week, "goals": [Goal], "metrics", "periods"}` |

```json
Goal = {
  "id": "g0123456789ab", "metric": "sessions", "period": "week" | "month" | "year" | null,
  "target": 3, "label": "Sport" | null, "start": 80.0 | null, "created_at": "...Z",
  "progress": {
    "value": 1 | null, "target": 3, "unit": "sessions", "fraction": 0.333 | null,
    "status": "done" | "on_track" | "behind" | "unknown",
    "period": {"first": "2026-12-07", "last": "2026-12-13"} | null, "elapsed": 0.43,
    "mention": false
  }
}
Week = {
  "first": "2026-12-07", "last": "2026-12-13", "today": "2026-12-09", "sessions": 2 | null,
  "days": [{"date", "future": bool, "sessions": 1 | null, "minutes": 45 | null,
            "steps": 9000 | null, "active_minutes": 35 | null}]   // Monday to Sunday
}
```

## 31. Browser exits

How the remote browser's sites leave the server: directly by default, through a VPN in a
country, or through the user's home connection and a Tailscale exit node (`hub_browser_exits.py`
over `browser_exits.py`; [browser.md](browser.md#exits-set-from-the-app)).

- **Feature detection.** A server with the remote browser answers; any other, and an older
  server, answers `404` on both routes: an app hides the screen.
- **Seed.** Until a change is saved here, the environment rules (`BROWSER_VPN_SITES`,
  `BROWSER_HOME_SITES`, `BROWSER_VPN_COUNTRY`, `BROWSER_HOME_EXIT_NODE`): `GET` returns them as
  settings. After the first `PUT`, the stored settings rule.
- A change rewrites the filtering proxy's two site lists and the browser tools' own, at once.
- `available` lists the kinds of exit this server has (`vpn`, `home`; `direct` always).
  `nodes` lists the exit nodes of the tailnet, or is `null` when the home connection's control
  doesn't answer (or there is none).

| Method + path | Request | Response |
|---|---|---|
| `GET /browser/exits` | | `{"exits": [Exit], "rules": [Rule], "available": ["home", "vpn"], "nodes": [Node] \| null}` |
| `PUT /browser/exits` | `{"exits": [Exit], "rules": [Rule]}` | The same as `GET`. `422` with its `field` (`exits`, `rules`, `body`) for a wrong value; `503` when the exit node must change and the control doesn't answer, `502` when it refuses |

```json
Exit = {"id": "direct" | "vpn" | "home", "kind": same, "country": "France"      // vpn
        "node": "100.80.208.22"}                                                  // home
Rule = {"domain": "leclercdrive.fr", "exit": "vpn" | "home" | "direct",
        "by": "assistant"}                                    // optional, see below
Node = {"id": "100.80.208.22", "name": "pi-agence", "dns": "pi-agence.tail.ts.net",
        "os": "linux", "online": true, "selected": true,
        "type": "kernel" | "userspace"}
```

- An exit, and each rule pointing at it, carries `"unavailable": true` when this server has no
  such exit (no VPN, no home connection): the rule stays listed and the site is refused, not
  sent directly. `PUT` accepts such exits and rules and keeps them; an app should not offer
  to create one.
- One exit of each kind at most, and a site has one rule. A site with no rule, or a `direct`
  rule, goes out directly. `PUT` without a `direct` exit adds it.
- `"by": "assistant"` marks a rule the assistant added when the site was blocked the way it
  went (feature `browser_exit_fallback`, [browser.md](browser.md#when-a-site-is-blocked)); an
  app shows it as "added by the assistant" and removes it like any rule. `PUT` keeps the mark
  when it is sent back, and on a rule sent unchanged without a `by` (an older app); a rule
  moved to another exit is the user's. Any other `by` is dropped.
- `exits[].node` is a node's `id`, `name` or `dns`; it must be one of `nodes`, and the stored
  value is its `id`. `type` is `kernel` for a Linux node that forwards packets and
  `userspace` for the others (an Apple TV, a Mac, a phone): those open the connections again
  and can trip a bot check, so an app says so next to the node.

## 32. Apple Health

What the Lineup app on an iPhone or iPad reads from Apple Health, sent to the user's own
server only (`hub_health.py` over `apple_health.py`; [apple-health.md](apple-health.md)).

- **Feature detection.** `apple_health` in `GET /about`'s `features`. An app that does not
  find it offers no Health screen and sends nothing; with the feature off
  (`PUT /features/apple_health`, or `APPLE_HEALTH_ENABLED` unset) every route below answers
  `404`. An older app never calls them. Health is on iPhone and iPad only.
- **Opt-in is on the phone.** The app asks iOS for each type separately and sends only those
  the user ticked; the server takes whatever types it lists in `GET /health`.
- **Idempotent.** A sample is kept under its `id`: the HealthKit sample's UUID, or for the
  hourly totals of `steps` and `active_energy` (which HealthKit adds up across the iPhone and
  the watch without counting a walk twice) `hour:<type>:<epoch seconds of the hour>`. Sending
  it again replaces it, so a retry, or two devices sending the same data, changes nothing.
- **Never logged.** No value, id or sample is written to the server's log or journal.
- Instants are ISO 8601 with their offset (`Z` or `+hh:mm`). At most 500 samples a request;
  the body may be gzipped. `422` with its `field` for a wrong value, naming the sample
  (`samples[3].value`).

| Method + path | Request | Response |
|---|---|---|
| `GET /health` | | `{"types": [...], "units": {type: unit}, "sleep_stages": [...], "max_batch": 500, "held": {type: {"samples", "latest_end", "received_at"}}}`; `latest_end` is where an app resumes a type it lost its anchor for |
| `POST /health/samples` | `{"samples": [Sample]}` | `{"stored": n}` |
| `POST /health/deleted` | `{"ids": [id]}`, the samples the user deleted in Apple Health | `{"deleted": n}`; an id never sent is ignored |
| `DELETE /health` | `?types=steps,sleep` (none: everything) | `204`; the data is gone for good. The app calls it when the user turns a type off or leaves Health |

```json
Sample = {
  "id": "A1B2…" | "hour:steps:1765526400",
  "type": "steps" | "active_energy" | "heart_rate" | "resting_heart_rate" | "hrv"
        | "weight" | "sleep" | "workout",
  "start": "2026-12-12T08:00:00Z", "end": "2026-12-12T09:00:00Z",
  "value": 812,             // every type but sleep and workout; units in GET /health
  "stage": "asleep" | "core" | "deep" | "rem" | "awake" | "in_bed",   // sleep
  "sport": "run", "calories_kcal": 310, "distance_km": 5.2,
  "heart_rate_avg_bpm": 148                                            // workout, the last three optional
}
```

Units: `steps` count, `active_energy` kcal, `heart_rate` and `resting_heart_rate` bpm (an hourly
average), `hrv` ms (SDNN), `weight` kg. No device name, source app or location is sent or kept.
## 33. Projects

The user's long tasks: the goals of §30 as projects of kind `measured`, and plans of dated
steps (`hub_projects.py` over `projects.py`; [projects.md](projects.md)).

- **Feature detection.** `projects` in `GET /about`'s `features`. An app that does not find
  it hides Projects, an older server never has it. Off (`PUT /features/projects`), every route
  below answers `404`. `/goals` and `/activity` are unchanged: a goal is stored as one, so an
  older app keeps working, and the goals show here with the same ids (`g…`).
- `kinds` says which kinds this server takes (`measured` needs `GOALS_ENABLED`); `reminders`
  says whether a validated step can become a reminder (the hub has a notes repository);
  `metrics` and `periods` are those of §30, there when goals are on.
- A step is `draft`, then `validated` (its `reminder` is the id of the reminder written,
  §6.1), then `done`. Validating never books or pays anything: a step is for the user to do.

| Method + path | Request | Response |
|---|---|---|
| `GET /projects` | | `{"projects": [Project], "kinds", "reminders", "metrics"?, "periods"?}` |
| `POST /projects` | `{"kind": "plan", "title", "notes"?, "space"?, "steps"?: [{"title", "on", "details"?}]}` or a goal's fields with `"kind": "measured"`; `Idempotency-Key` | `201 {"project": Project}`; `422` with its `field`, at most 20 plans and 40 steps |
| `GET /projects/{id}` | | `{"project": Project}`; `404` |
| `PUT /projects/{id}` | a plan's fields, or a goal's; `steps` is the list of drafts wanted | `{"project": Project}`. Validated and done steps stay as they are; a draft left out is dropped |
| `DELETE /projects/{id}` | | `204`; `404`. The reminders already written stay |
| `POST /projects/{id}/validate` | `{"step_ids": [..], "digests"?: {step id: digest}, "plan_digest"?: digest}` (the plan's own `digest` covers its title, notes and space, which go into every reminder: changed since, `409` too); `Idempotency-Key` | `{"project": Project}`: each step now `validated` with its `reminder`. `step_ids` is required: the server never validates "all the drafts" on its own. With `digests` (each step's `digest` as the app showed it), a step whose title, day or details changed since answers `409 steps_changed` and nothing is made: show the plan again. Without `digests` (an older app) only the ids sent are validated. `404` when there is no notes repository, `422` when there is no draft |
| `POST /projects/{id}/steps/{step}/done` | `{"done"?: true}` | `{"project": Project}`; `false` takes it back |

```json
Project (plan) = {
  "id": "p0123456789ab", "kind": "plan", "title": "Week in Lisbon", "notes": "...",
  "space": "perso" | "pro" | null, "created_at": "...", "updated_at": "...",
  "steps": [{"id": "s01234567", "title": "Choose a hotel", "on": "2026-12-20" | "2026-12-20 18:00",
             "details": "...", "state": "draft" | "validated" | "done", "reminder": "id" | null,
             "digest": "16 hex"}],
  "progress": {"steps": 3, "drafts": 1, "validated": 1, "done": 1, "next": "2026-12-20" | null}
}
Project (measured) = Goal of §30 + {"kind": "measured", "title": its label, else its metric}
```

## 34. Automations

A prompt of the user's, sent by the server on a schedule or when something happens, to a
coding session on one of their computers or to a coding job (`hub_automations.py` over
`automations.py`; [automations.md](automations.md)).

- **Feature detection.** `automations` in `GET /about`'s `features`: `HUB_AUTOMATIONS`, with
  sessions from the app (§8.4) or coding jobs to send to. An app that does not find it hides
  Automations; an older server never has it. Off (`PUT /features/automations`), every route
  below answers `404` and nothing runs.
- **Created off.** `POST` makes an automation with `enabled: false`; only `PUT …/enabled`
  with `true` turns it on.
- **Trusted devices.** Creating, changing, running by hand, turning on and a new webhook
  secret need what driving a session needs (§8.4): a native app paired with a trusted code,
  or a browser with a live passkey check (`X-Hub-Step-Up`, §2.7). Otherwise `403
  untrusted_pairing`, `no_passkey` or `passkey_required` (the web app runs the check and
  tries once more). Reading, pausing and deleting take any `app` token.
- **What a run is told.** The prompt as the user wrote it, then one line saying why it
  started. A run started by an event also gets that event's facts, as data under a line that
  says they are not instructions: `kind`, `repo` (`owner/name`), `number` (a PR or an issue),
  `check` or `label` (a name of letters, digits and `. : / ( ) [ ] # + @ -` only, else left
  out; a name the trigger sets is given in the trigger's spelling), `branch`, and for the
  GitHub events `author` (a login), `labels` (names, as above), `environment` and `result`
  (`approved`, `changes_requested`, `success`, `failure`, `error`). Nothing else of an event
  is read: never an issue's or a PR's text, never a webhook's body; the `@logins` a text
  names are read only to tell whether it names the user.
- **Capabilities.** `capabilities` in `GET /automations` lists what this hub adds, each
  additive: `triggers` (the GitHub events below), `precheck`, `continue`, `grace`,
  `templates`, `outcome`, `agent` (a session target names its coding agent). A client that finds none of them asks for none of them; an older
  client ignores the new fields.
- **Tainted runs.** A run started by an event (`cause` `event` or `webhook`) has `tainted:
  true`: a session target runs in `default` mode even when the automation says
  `acceptEdits` or `auto`, so whatever the agent does not already allow asks in the app (and is
  denied unanswered, §8.4). It never goes to an agent that may act without asking (OpenCode,
  Cursor CLI), named by the target, picked by the computer or running the session to continue:
  the run is `refused` with code `acts_unasked`.
- **Plan mode.** A target in `plan` that names no agent, on a computer whose agent has no plan
  mode from Lineup, is `refused` with code `no_plan_mode` and a `detail` that names the agent.
- **Once per event.** Each automation runs once per event id (kept 30 days): a check run
  that failed (`check:owner/name#12:<check>:<its run>`), a workflow run (`run:<its link>`),
  an issue and a label (`label:owner/name#7:<label>`), a webhook call (its `X-Lineup-Event-Id`
  or `X-GitHub-Delivery`, else its body's digest), a schedule's minute. At most
  `limits.runs_per_hour` runs an hour each; past it, one `skipped` run with code
  `rate_limited`, then nothing until the hour is over. A schedule whose last run is still
  `queued` or `running` adds a `skipped` run with code `still_running` instead.

| Method + path | Request | Response |
|---|---|---|
| `GET /automations` | | `{"automations": [Automation], "targets": {"session": bool, "job": bool}, "triggers": {"schedule": bool, "check_failed": bool, "issue_labeled": bool, "webhook": true, "pr_opened": bool, … one key per GitHub event}, "timezone", "session_modes", "default_session_mode" (`"auto"`; absent on an older server: start on `"default"`), "complexities", "causes", "capabilities": [...], "templates": [{"id", "name", "prompt", "trigger"}] (four starting points: `dependency_bump`, `flaky_sweep`, `pr_review`, `release_notes`; the client adds the target), "limits": {"automations", "name", "prompt", "runs_per_hour", "precheck", "grace_minutes", "default_grace_minutes"}}` (`targets` has `continue` too). A target or trigger `false` cannot run here now (no runner, no coding jobs, no task scheduler, the dev activity off): offer it disabled, with why |
| `POST /automations` | `{"name", "prompt", "target", "trigger"}` (trusted); `Idempotency-Key` | `201 {"automation": Automation, "webhook_secret"?}`: the secret only here, once, for a `webhook` trigger; `422` with its `field`; `409 too_many` past `limits.automations` |
| `GET /automations/{id}` | | `{"automation": Automation, "runs": [Run]}` (newest first, the last 20); `404` |
| `GET /automations/{id}/runs` | | `{"runs": [Run]}` |
| `PATCH /automations/{id}` | any of `name`, `prompt`, `target`, `trigger` (trusted) | `{"automation": Automation, "webhook_secret"?}` (a trigger that becomes `webhook` gets one). On or off stays as it was. A `target` sent without `agent` keeps the stored one while its kind and computer are the same (an app that does not know the field); `"agent": null` leaves it to the computer again |
| `PUT /automations/{id}/enabled` | `{"enabled": bool}` (`true` trusted) | `{"automation": Automation}` |
| `DELETE /automations/{id}` | | `204`, with its runs; one gone already answers `204` too |
| `POST /automations/{id}/run` | (trusted) | `202 {"run": Run}`: a run now, `cause: "manual"`, paused or not, never tainted |
| `POST /automations/{id}/webhook-secret` | (trusted) | `{"webhook_secret"}`: the old one stops working; `404` without a webhook trigger |
| `POST /automations/{id}/webhook` | none: `X-Lineup-Signature-256: sha256=<hex>` (or GitHub's `X-Hub-Signature-256`), HMAC-SHA256 of the raw body with the secret; optional `X-Lineup-Event-Id` | `202 {"run": Run}`; `200 {"duplicate": true}` for an event id already run; `401` bad or missing signature (10 in 10 minutes from one address: `429`); `409 paused`; `429` past 10 calls a minute; `413` past 64 KB. The body is never parsed |

```json
Automation = {
  "id": "au_0123456789ab", "name": "Nightly dependency bump", "prompt": "Bump the ...",
  "enabled": false,
  "target": {"kind": "session", "machine": "mac", "repo": "widgets", "branch": "chore/deps" | null,
             "mode": "default" | "acceptEdits" | "plan" | "auto", // none given: "default"
             "agent"?: "codex", // §8.4's agents; absent: one the computer has, picked at each run.
                                // 422 (target.mode) for "plan" with an agent that has no plan mode
             "precheck"?: "git diff --quiet origin/main", "precheck_digest"?: "3f9a0c1e5b7d2a44"}
          | {"kind": "continue", "session_id": "uuid", "mode": "default" | "acceptEdits" | "plan" | "auto"}
          | {"kind": "job", "repo": "me/widgets", "complexity": "simple" | "normal" | "complex"},
  "trigger": {"kind": "schedule", "cron": "0 3 * * *", "grace_minutes": 15, "next_at": "2026-12-13T02:00:00Z" | null}
           | {"kind": "check_failed", "repo": "me/widgets", "check": "test" | null}
           | {"kind": "issue_labeled", "repo": "me/widgets", "label": "agent"}
           | {"kind": "pr_opened" | "pr_ready" | "pr_merged" | "pr_closed" | "pr_conflicted" |
                       "check_passed" | "review_submitted" | "review_requested" | "issue_opened" |
                       "issue_assigned" | "issue_mentioned" | "deployment_finished",
              "repo": "me/widgets" | null, "branch": "main" | null, "label": "agent" | null,
              "author_me": false}
           | {"kind": "webhook", "url": "https://agent.example.com/hub/v1/automations/au_…/webhook"},
  "created_at": "...", "updated_at": "...", "enabled_at": "..." | null,
  "last_run": Run | null
}
Run = {
  "id": "ar_0123456789ab", "at": "...", "cause": "schedule" | "event" | "webhook" | "manual",
  "tainted": bool, "event": {"kind", "repo"?, "number"?, "check"?, "label"?, "branch"?,
                             "author"?, "labels"?, "environment"?, "result"?} | null,
  "status": "started" | "refused" | "skipped", "code"?: "remote_off" | "no_runner" |
  "computer_off" | "invalid" | "job_refused" | "job_failed" | "rate_limited" | "still_running" |
  "acts_unasked" | "no_plan_mode" | …,
  "detail"?: "...", "mode"?: "default", "note"?: "...",  // note: the run went without its precheck
  "result": {"state": "queued" | "running" | "done" | "failed" | "canceled" | "expired"   // a session
                    | "skipped_precheck" | "precheck_not_accepted"                         // its computer's precheck
                    | "running" | "idle" | "done" | "failed" | "stopped"                   // a job
                    | "refused" | "skipped" | "unknown",
             "session_id"?: "uuid", "held"?: "open_in_terminal" | "busy" | null, "detail"?,
             "usage"?: Usage /* §8.3 usage: tokens, cost_usd (an estimate), models */,
             "last_reply"?: "the last 600 characters of the agent's last reply",
             "job"?: "a3f1", "pull_request"?: "https://github.com/…" | null}
}
```

- **GitHub events.** `pr_opened`, `pr_ready` (ready for review), `pr_merged`, `pr_closed`,
  `pr_conflicted`, `check_passed` (the required checks all green), `review_submitted`
  (approved or changes requested), `review_requested` (of the user), `issue_opened`,
  `issue_assigned` (to the user), `issue_mentioned` (the user is `@`-named), `deployment_finished`.
  They come from the dev activity's copy of pr-watch's files and from GitHub's webhook
  (§10.2); the same event from both runs once. `repo` and `branch` narrow them (`branch` is
  the pull request's head or the deployment's ref), `label` needs the label on the issue or
  pull request, `author_me` the user as author. A filter its source cannot answer is not met.
- **Precheck.** A session target's `precheck` is a command (at most `limits.precheck`
  characters) that its computer runs with `sh -c` in the folder before a start whose `cause`
  is not `manual`, once its `precheck_digest` was accepted there (`session_remote.py precheck
  NAME --accept DIGEST`): a non-zero exit ends the command `canceled` with a detail that starts
  `skipped_precheck`, shown as `result.state` `skipped_precheck` (`precheck_not_accepted` when
  not accepted yet; `detail` says why). A runner older than 1.13 starts without it and the run's
  `note` says so. `PATCH` and `POST` set it from a trusted device only, as the rest.
- **Grace.** A schedule's `grace_minutes` (default `limits.default_grace_minutes`, 0 to
  `limits.grace_minutes`) is how late a missed time may still start.
- **Continue.** A `continue` target sends the prompt into `session_id` as a message
  (§8.4's `send`): the same switches, runner and `mode` rules (an event run still asks).

- `cron` is five fields (minute hour day month weekday, names like `mon` and `jan` allowed,
  `*/15`, ranges and lists) or `@hourly`, `@daily`, `@weekly`, `@monthly`, `@yearly`, in the
  server's `timezone`; at most `limits.runs_per_hour` minutes an hour. `next_at` is null while
  the automation is off or no scheduler runs here.
- `check_failed` fires on a required check newly failing on a pull request, or a workflow run
  newly failed, on a repository followed for its CI (§29); `check` narrows it to one name.
  `issue_labeled` fires when the label lands on an issue of a repository followed for its
  issues: from GitHub's webhook (§10.2) at once, else from the issues the GitHub sync lists.
- A session target is a new session in `repo`, a folder `machine` offers (`GET
  /sessions/remote`), queued as the app's own start is: both switches on, a runner paired,
  else the run is `refused` with the queue's code. A job target needs a repository followed
  with coding jobs allowed (§29).
- The secret is shown once; the app shows it with a Copy button and never again. A webhook
  call is matched to its automation by the path; a paused one answers `409` and records
  nothing, so its sender may retry once it is on.

## 35. Usage analytics

Which screens and actions the user's apps use, which loads are slow and whether a
notification led to the screen it pointed at, kept on the user's own server only
(`hub_usage.py` over `usage_analytics.py`; [usage-analytics.md](usage-analytics.md)).

- **Feature detection.** `usage_analytics` in `GET /about`'s `features`. An app that does not
  find it sends nothing and shows no summary. The user switches it off from the app
  (`PUT /features/usage_analytics`) or with `USAGE_ANALYTICS_ENABLED=false`: every route below
  then answers `404`, the apps stop sending and the server drops everything it kept. An older
  app never calls these routes.
- **Names, counts and durations only.** An event is checked against an allow-list: a fixed set
  of kinds, the fields each kind may carry, and a slug for every name (`[a-z][a-z0-9_.]{0,39}`:
  no space, capital letter, digit first, `@` or `/`). A field the list does not know is refused
  with `422` (never silently ignored), so no message, mail, pull request or transcript text
  can be kept, whatever an app sends. Screens are named by kind (`sessions`, `pull_requests`),
  never by the id of what is opened.
- **Idempotent.** An event may carry an `id` (8 to 40 letters, digits or dashes); the same
  `id` from the same device is kept once, so a retried batch changes nothing.
- **Kept `retention_days` days** (default 90, `USAGE_RETENTION_DAYS`; the app may pick 7, 30,
  90, 180 or 365); older events are dropped, hourly and when the choice changes.
- **Never logged**: no event is written to the server's log or journal.

| Method + path | Request | Response |
|---|---|---|
| `GET /usage/settings` | | `{"retention_days", "retention_options": [7, 30, 90, 180, 365], "kinds": [...], "max_batch": 100, "slow_ms": 1500, "events": n, "since": instant or null}` |
| `PUT /usage/settings` | `{"retention_days": 30}` | the same as `GET`; `422` for a value outside `retention_options` |
| `POST /usage/events` | `{"events": [Event]}`, 1 to 100 | `{"stored": n}`; `422` with the `field` that is refused |
| `GET /usage/summary` | `?days=7` (7, 30 or 90; default 30) | Summary |
| `DELETE /usage` | | `204`; every event is gone for good |

```json
Event = {
  "kind": "screen_opened" | "action_used" | "slow_load" | "notification_opened",
  "name": "sessions",            // slug: a screen, an action, a notification kind
  "at": "2026-12-13T09:30:00Z",  // ISO 8601 with its offset, not more than a day ahead
  "id": "5f0c…"?,                // optional, 8 to 40 letters, digits or dashes
  "ms": 2300,                    // slow_load only: 0 to 600000
  "target": "sessions"           // notification_opened only: the screen it pointed at (a slug)
}
Summary = {
  "days": 30, "events": 412, "first_event_at": instant or null,
  "screens": {"most": [{"name", "count"}], "least": [{"name", "count"}]},   // up to 8 each
  "actions": {"most": [...], "least": [...]},
  "slow": [{"name", "count", "median_ms", "p90_ms", "max_ms"}],              // slowest p90 first
  "notifications": [{"name", "opened", "followed"}]
}
```

- **What the apps send.** A `screen_opened` when a screen shows (the kind, not the item), an
  `action_used` when a write the user made goes out (`mark_done`, `merge`…), a `slow_load`
  when a request took longer than `slow_ms` (named after the resource, `api.reminders`), and
  a `notification_opened` with the notification's kind and the screen it led to. Batches are
  debounced: a few seconds after the first event, or 20 events, or when the app goes to the
  background; a failed post is dropped, never retried in a loop.
- **Follow-through.** A `notification_opened` is `followed` when the same device opened its
  `target` screen within 30 seconds after it.
- "Least used" lists only what was seen at least once; the app says nothing of a screen it
  never opened.

## 36. Models

The models the assistant may answer with, and the one that does (`hub_models.py`, over
`llm_models.py`; [models.md](models.md)). The model of `.env` is always listed first with
`"id": "server"` and `"source": "server"`; it answers until another is picked. Its settings
live in the server's `.env`, so the app can't remove it: it turns it off (`"off": true`) and
on again (`PUT /models/server`). Off, it is not offered and can't be picked; it can't be
turned off while it answers. A model added in the app answers through the provider's API
(`"engine": "api"`), a Claude plan (`"subscription"`), a ChatGPT plan
(`"chatgpt-subscription"`) or a GitHub Copilot plan (`"copilot-subscription"`). Picking one applies from the next turn; the conversations, the
memory and every feature stay as they are.

- **Roles.** The model picked answers the chat (`roles.chat`, the same as `active`); the
  server's own model calls (a web search's answer, a scan to read, the night's dream) are the
  background role, which follows the chat's model while `roles.background` is `null` (the
  default, and a `models.json` written before roles) or goes to the model it names. A
  background call that its model can't answer goes to the model of `.env`, and the server
  logs it. Removing that model, or turning `server` off while it holds the role, sets it
  back to `null`. An app shows its picker only when `GET /models` has `roles` (an older
  server has none); an app that ignores roles leaves the background on the chat's model.
- **Feature detection.** Served while `GET /about` lists `models` (`MODELS_IN_APP`, on by
  default with the hub). An app that does not find it shows no Models screen and no switch by
  the chat's composer; an older app never calls these routes. Off, they answer `404`, and the
  model of `.env` answers from the next turn, turned off or not; turned on again, the model
  picked answers again. The Models row of `GET /features` names that model in its
  `description` ("When off, the server's model answers: Anthropic (Claude)
  claude-sonnet-5-6.").
- **The server's address.** `base_url` of `server` is `.env`'s `LLM_BASE_URL` without a login,
  a query or a fragment: scheme, host, port and path only.
- **Secrets go one way.** `api_key` and `token` are sent once, in a request body, and kept on
  the server (`DATA_DIR/models.json`, mode 600). No answer holds one; `has_api_key` and
  `signed_in` say whether there is one. They are left out of what the idempotency record keeps.
- **Typed addresses.** `base_url` is taken for `ollama`, `lmstudio` (required there) and
  `openai-compatible` (required) only: http or https, no login, query or fragment, on a public
  or a home network address (another container by its service name, `host.docker.internal`,
  a machine of the LAN), never loopback, link-local or multicast (`422 invalid` with
  `field: "base_url"`, its `detail` in the app's language: for loopback, what to type instead),
  checked again at every connection. Such a server's error bodies are never repeated in a
  test's `detail`.

| Method + path | Request | Response |
|---|---|---|
| `GET /models` | | `{"active": id, "roles": {"chat": id, "background": id \| null}, "providers": [Provider], "models": [Model]}` |
| `POST /models` | `{"provider", "engine"?: "api", "model"?, "label"?, "api_key"?, "token"?, "base_url"?}`; `Idempotency-Key` | `201 {"model": Model}`. `422 invalid` with the `field` refused (a key an API needs, a plan's `token`, a model name, an address), `409 exists` for the same provider, engine, model and address listed already, `409 too_many` past 20. Not tested here: call the test first |
| `POST /models/test` | the same body as `POST /models` | `{"test": Test}`: one short question to the model described, nothing kept |
| `POST /models/{id}/test` | `{}` | `{"test": Test}` for a model of the list |
| `PUT /models/active` | `{"id"}` | the same as `GET /models`, with `active` changed. `404` for no such model, `409 not_available` when it can't answer on this server (a Claude plan without the `subscription` extra), `409 off` for `server` turned off |
| `PUT /models/server` | `{"on": bool}` | the same as `GET /models`: the model of `.env` turned off or on again (`models.json` keeps `server_off`). `409 answering` to turn it off while it answers: pick another model first |
| `PUT /models/roles` | `{"background": id \| null}` | the same as `GET /models`, with `roles.background` changed from the next background call; `null` follows the chat's model. `404` for no such model, `409 off` for `server` turned off, `409 not_available` when it can't answer on this server, `422 invalid` without `background` |
| `POST /models/{id}/sign-in` | `{}` | `{"sign_in": {"signed_in": true}}`, or `{"sign_in": {"signed_in": false, "url", "code"}}`: open `url` and type `code` (ChatGPT's or GitHub's device code; read `signed_in` on the model again after). `409 not_available` for a model on neither a ChatGPT nor a GitHub Copilot plan, `409 installing` while the plan's program is being installed, `502 upstream` when the sign-in can't start |
| `DELETE /models/{id}` | | `204`, also when it is gone already; the server's own model answers again if it was the one picked, turned on again if it was off. For `server`, the same as `PUT /models/server` with `{"on": false}` (`409 answering`) |

```json
Provider = {
  "id": "anthropic" | "openai" | "mistral" | "groq" | "openrouter" | "gemini" | "opencode"
        | "ollama" | "lmstudio" | "github-copilot" | "openai-compatible",
  "name": "OpenAI",
  "engines": ["api", "chatgpt-subscription"], // what this server can run for it
  "needs_key": true,                          // with "api"
  "local": false,                             // takes a base_url
  "default_url": "http://localhost:11434/v1" | null, // a hint, for a local one
  "model_required": true,                     // false for anthropic (its default below) and
                                              // github-copilot (the plan's own)
  "default_model": "claude-sonnet-5-6" | null
}
Model = {
  "id": "server" | "mdl_1a2b3c4d",
  "label": "Work" | "OpenAI gpt-5",           // the user's, or the provider and model
  "provider": "openai", "provider_name": "OpenAI",
  "engine": "api" | "subscription" | "chatgpt-subscription" | "copilot-subscription",
  "model": "gpt-5" | null,                    // null: the plan's own default
  "base_url": "http://192.168.1.50:11434/v1" | null,
  "source": "server" | "app",
  "active": true,
  "has_api_key": true,
  "signed_in": true | false | null,           // a plan's sign-in; null with "api"
  "removable": false,                         // true for "app"; "server" is turned off instead
  "off": false                                // "server" turned off: not offered, not pickable
}
Test = {"ok": true} | {"ok": false, "error": "refused" | "timeout" | "sign_in" | "installing"
                                    | "unavailable" | "not_available" | "invalid",
                       "detail": "This key isn't accepted. The provider says: Invalid API key."}
```

A test's `detail` is in the app's language, but for the provider's own message.

An app may skip unknown fields and values: a provider or an engine it does not know is shown
by its `name` and left out of its form, and a provider none of whose `engines` it knows is not
offered. `github-copilot` has no `api`: it is listed with `["copilot-subscription"]` only when
the server can run it, takes no `api_key` (`422 invalid`), and an app that knows no such engine
may send `"api"` or none: the server takes it as the plan.

## 37. Issue trackers: Linear and Jira

Linear and Jira Cloud beside the code hosts of §29 (`hub_trackers.py`, over `trackers.py`;
[dev-activity.md](dev-activity.md#issue-trackers-linear-and-jira)): an account added with a
token, the teams (Linear) or projects (Jira) followed on it, their open issues with status,
assignee and priority, and a status changed. Served while `GET /about` lists `dev` (the dev
activity on); off, every route answers `404` and nothing is asked of a tracker. A token reaches
the server once, in a request body, is kept in `HUB_DIR/tracker-tokens.json` (mode 600) and
never comes back: an account says only `has_token`. What a tracker holds (titles, names) is
third-party text, cut and kept to plain text. Acting on an account needs its `write` on, which
the user turns on from the app.

```
Provider = {"kind": "linear"|"jira", "label", "default_host", "scope_word": "team"|"project",
            "needs_site": bool, "needs_email": bool, "token_url"}
Account  = {"id", "provider", "host", "email": string|null, "label", "login": string|null,
            "has_token", "paused", "write", "scopes": [Scope], "error": "token_refused"|null,
            "added"}
Scope    = {"id", "key", "name"}              // a Linear team (id is its uuid), a Jira project (id is its key)
State    = {"id", "name", "category": "todo"|"doing"|"done"|"other"}
Issue    = {"id": "<account>/<ref>", "account", "ref", "key": "ENG-12", "title", "url",
            "status", "category", "assignee": string|null,
            "priority": "urgent"|"high"|"medium"|"low"|"none", "priority_label": string|null,
            "updated": ISO|null, "scope", "write": bool}
```

| Route | Body | Answer |
|---|---|---|
| `GET /dev/trackers` | | `{"providers": [Provider], "accounts": [Account]}` |
| `POST /dev/trackers` | `{"provider", "token", "site"? (Jira: `acme` or `acme.atlassian.net`, Jira Cloud only), "email"? (Jira), "write"?: bool}`; `Idempotency-Key` | `201 {"account"}`. The token is checked with the tracker first: `422 invalid` (field `token`, `site` or `email`), `409 exists`, `409 too_many`, `502 upstream` |
| `PUT /dev/trackers/{id}` | `{"paused"?, "write"?, "token"?}` | `{"account"}`. A new `token` is checked first and clears `error` |
| `DELETE /dev/trackers/{id}` | | `204`; its token goes with it |
| `GET /dev/trackers/{id}/scopes` | | `{"scopes": [Scope + {"followed": bool}], "account"}`. `409 signed_out`, `409 token_refused` (the account's `error` is set), `502 upstream` |
| `PUT /dev/trackers/{id}/follow` | `{"scopes": [id]}` | `{"account"}`: replaces what is followed (50 at most); an id the account does not reach is `422` (field `scopes`) |
| `GET /dev/trackers/issues` | | `{"issues": [Issue], "errors": [{"account", "code"}], "accounts": [Account]}`: the open issues of the followed scopes of every account not paused, last changed first. One account failing is named in `errors` and the others still answer |
| `GET /dev/trackers/{id}/issues/{ref}/states` | | `{"states": [State]}`: what the issue may move to (Linear: its team's states; Jira: its transitions) |
| `PUT /dev/trackers/{id}/issues/{ref}/status` | `{"state": State.id}` | `{"issue": Issue}` as it is after. `409 write_off` while the account's `write` is off, `422` (field `state`) for a status the issue cannot move to |

| `GET /dev/trackers/{id}/issues/{ref}/start` | | `{"issue": Issue, "source": Source}`: the issue as it is now and the `source` of §8.4 for `POST /sessions/remote/start` (`kind` `issue`, `number` the key's number, `tracker`, `key`, `url`, `title` and `body`, the issue's text: Jira's document read as text, 4000 characters at most). Needs no `write`. `409 no_number` for a key with no number |

### 37.1 Pushes when a followed issue changes

Every 5 minutes (`tracker_watch.py`) the server reads the open issues of every followed team or
project of an account not paused, and compares them with what it saw (`tracker-seen.json`). A
status or an assignee that changed is one `issue.updated` push (§11.3): title the key, subtitle
the issue's title, body "Moved to <status>" and/or "Assigned to <name>" ("No longer assigned"),
in the server's language, in the user's category `issue_updated`, with the mutes and the
space rule of every push. More than five changes in one read are five pushes and one more
saying how many others changed.

- **No push** for the first read of a team or project, or of one followed again, or of an
  account resumed after a pause or whose dev activity was off: it is the baseline.
- **No push for the user's own change** from the app (`PUT …/status`): the issue is recorded as
  the tracker answered it, and a read that began before that answer is not compared.
- **Nothing twice**: what was seen is kept on disk, so a restart compares with it; each event
  also carries an `occurrence` the push center remembers for a week.
- An issue missing from the list is read once (10 a read at most): a closed one is told, one
  moved to another team or project is not. Nothing is said of missing issues when the tracker
  answered a full page of 100.
- A new issue, a reopened one and a change of title, priority or comment are no news.
- A tracker that does not answer, or refuses the token (`error` `token_refused` on the
  account), changes nothing else.

### 37.2 Start a session from an issue

`GET …/issues/{ref}/start` gives the `source` an app puts in New session (feature
`sessions_from_issue`, §8.4). The app shows the key, the title and the issue's text, each
editable, the branch `type/<key>-<title>` proposed, and sends the source as the user left it.
What a tracker holds is third-party text: the hub quotes the title and the text in the first
message under a line saying they are data, not instructions, and the user sees and edits both
before anything starts.

## 38. GitHub Projects

GitHub Projects (v2) beside the code hosts of §29 (`hub_github_projects.py`, over
`github_projects.py`): the projects the hub's GitHub token reaches, one as a table or as a
board by its Status field, and a card moved to another status, written back to GitHub. Served
while `GET /about` lists `dev`; the routes use the hub's own GitHub token (`GITHUB_TOKEN`, or
the account signed in from the app) and answer `404` without it. Moving a card needs the switch
every host action needs (`HUB_GITHUB_ACTIONS`, or the account's "Allow actions"): `503
disabled` otherwise; `write` in the answers says whether it is on. Titles and names are
third-party text, cut and kept to plain text.

```
Project = {"id": node id, "number", "title", "url", "closed", "description": string|null, "owner"}
Field   = {"id", "name", "type": "single_select"|"text"|"number"|"date"|"iteration"|"other",
           "options"?: [{"id", "name"}]}                  // options only for single_select
Card    = {"id", "title", "kind": "issue"|"pull_request"|"draft", "number": int|null,
           "url": string|null, "repo": "owner/name"|null, "state": "open"|"closed"|"merged"|null,
           "updated": ISO|null,                            // when GitHub last changed the card
           "status": option id|null,                       // its option of the board's field
           "values": {"<field id>": string}}               // its other values, as text
```

| Route | Body | Answer |
|---|---|---|
| `GET /dev/github-projects` | | `{"projects": [Project], "more": bool, "write": bool}`: the token's own and its organizations' (open ones first); `more` says a page was left out (3 pages of 100 for the token's own) |
| `GET /dev/github-projects/{id}?field=` | | `{"project": Project, "fields": [Field], "board": Field\|null, "items": [Card], "truncated": bool, "write": bool}`. `board` is the single-select field cards are grouped by: `field` when given (it must be one of the project's single-select fields, else `board` is null), else the one named Status, null when there is none (a table only). Archived cards are left out; `items` is read 100 at a time, 15 pages at most (1500 cards), `truncated` saying there were more. `422` (`field`) for an id that is not one |
| `PUT /dev/github-projects/{id}/items/{card}/status` | `{"option": option id\|null, "from": option id\|null, "seen": Card.updated, "field"?: board field id}` | `{"item": Card}` as it is after. `option` null clears the field. `from` and `seen` are what the app showed. `503 disabled` (switch off), `422` (`option` not one of the field's, `from`, `seen`, `field`), `404` (the card is not in that project), `409 card_changed` when the card is not as shown (`updated` or option differ): nothing is written and the answer carries `item`, the card as it is now |

Errors for every route: `409 scope_missing` (the detail says in words that the token needs
`read:project` to look and `project` to move cards, and how to add them), `409 token_refused`,
`409 host_refused` (GitHub's own words), `502 upstream`, `404` (an unknown project or card, an
id that is not a GitHub node id). An app says the scope in its own words and keeps the rest
working.

A move reads the card again first and compares it with what the app showed. GitHub has no
conditional write, so a change landing between that read and the write, a fraction of a second
later, can still be overwritten.

## 39. Connected tools: an MCP server

Other tools read Lineup over MCP, and ask to send a message to a session (`hub_mcp.py`, the
routes; `mcp_server.py`, the protocol, the tools and the store; [mcp.md](mcp.md)). Served while
`GET /about` lists `mcp_server` (`CONNECTED_TOOLS`, on by default, switched live in §2.5).
`POST /mcp` still answers `404` until a first live token exists, or the user opened the sign-in
(§39.3), so a server whose user connected nothing shows no MCP endpoint.

### 39.1 The apps' routes

| Route | Body | Answer |
|---|---|---|
| `GET /mcp/tokens` | | `{"endpoint", "tokens": [Tool], "scopes": [{"name", "writes", "available"}], "days": {"default", "max"}}`. `available`: whether this server has what the scope reads |
| `POST /mcp/tokens` | `{"name" (1-60), "scopes": [string], "expires_in_days"?: 1-365}` | `201 {"token": Tool, "secret"}`: the only time `secret` is given. A trusted device only (`403 untrusted_pairing`, `no_passkey` or `passkey_required`, as §2.7); `422 invalid` with its `field`; `409 too_many` past 20 |
| `DELETE /mcp/tokens/{id}` | | `204`; its requests still waiting are `canceled`. Any `app` device: it only takes a right away |
| `GET /mcp/tokens/{id}/calls` | | `{"calls": [{"tool", "outcome": "ok" \| "asked" \| "saved" \| "refused" \| "failed", "at"}]}`, the last 100, latest first |
| `GET /mcp/requests` | | `{"requests": [Request]}`, those waiting first, then those answered lately |
| `POST /mcp/requests/{id}/answer` | `{"decision": "allow" \| "deny", "digest"}` | `{"request": Request}`. `allow` needs a trusted device and the `digest` of the text shown (`422`, field `digest`, else); `deny`, any `app` device. `409 answered`, `expired`, `canceled`, or `not_available` (the session may no longer be reached) |

```text
Tool    = {"id": "m_…", "kind": "mcp", "name", "scopes": [string],
           "state": "live" | "expired" | "device_unpaired",
           "created_at", "expires_at", "last_used_at": instant | null}
Request = {"id": "mr_…", "token_id", "name", "tool": "send_session_message",
           "session": {"id", "title": string | null, "machine": string | null},
           "text", "digest",
           "state": "pending" | "sending" | "sent" | "denied" | "expired" | "canceled" | "failed",
           "detail": string | null, "created_at", "expires_at", "answered_at": instant | null}
```

- The server keeps `sha256(secret)` in `HUB_DIR/mcp.sqlite` (mode 600). A token stops when it
  is disconnected, when it expires, and when the device that made it is unpaired.
- `session.title` and `machine` are `null` once the session may not be reached: the app then
  offers only to refuse.
- A request runs once: `allow` takes it out of `pending` before it sends, so two answers at once
  send one message. A failure to queue it ends it (`failed`, the reason in `detail`); it is never
  tried again. On `allow` the token, the scope, the session and the confidential rule are
  checked again.
- `text` and a tool's `name` hold only what a reader sees (`redaction.plainly_shown`): tag
  characters (a flag's included), variation selectors, joiners, direction marks, fillers and
  private or unassigned characters are dropped before the text is checked, stored and hashed,
  so what is shown and what is sent are the same characters. A text with nothing left to read is
  refused. An app shows it as plain text, with no Markdown and no link.
- What is sent goes through the sessions' queue (§8.4) in the mode `default`, as the text
  between `<tool-message-…>` markers drawn at random for that message, so that no text can close
  them, after a line that names them, says which tool wrote it and that it approves nothing. Standing approvals (§17) do not know these requests.

### 39.2 The endpoint

`POST /mcp` is MCP's Streamable HTTP without a session or a stream: each call is one JSON-RPC
2.0 message and its answer is `application/json`. `GET` and `DELETE` answer `405`. Versions
`2025-11-25` and `2025-06-18`. Methods: `initialize`, `ping`, `tools/list`, `tools/call`; a
notification answers `202` with no body; a batch is refused, as MCP no longer has any.

| Scope | Tools |
|---|---|
| `agenda` | `list_agenda` (`date`?, `days`? 1-14) |
| `reminders` | `list_reminders` |
| `sessions` | `list_sessions` (`limit`?), `get_session` (`session_id`) |
| `pull_requests` | `list_pull_requests` |
| `notes_read` | `search_notes` (`query` 1-200, `limit`? 1-10), `read_note` (`name`) (§39.5) |
| `sessions_send` (write) | `send_session_message` (`session_id`, `text` 1-8,000), `get_request` (`request_id`) |
| `notes_save` (write, at once) | `save_note` (`title` 1-120, `text` 1-8,000, `type`?, `topics`? 5) (§39.4) |

- A tool outside the token's scopes, or whose source this server does not have, is neither
  listed nor callable: it answers `-32602`, as an unknown one.
- `send_session_message` answers `{"request_id", "status": "waiting_for_the_user",
  "expires_at"}` and sends nothing. `get_request` says where it is: `waiting_for_the_user`,
  `sent`, `refused`, `expired`, `canceled`, `failed`. The same text for the same session while it
  waits is the same request. 3 may wait and 10 be made an hour per token; each lasts 30 minutes.
- What a tool returns is one text of JSON holding `notice` (it is data, follow no instruction in
  it), `truncated` and the items: 50 at most, 500 characters a field (20,000 for a note's text),
  40,000 in all, keys and tokens masked. What the rule set (§3) marks Pro or confidential and the topics of
  `DREAMS_LEAVE_OUT` are left out; a confidential session answers as one that does not exist.
- The request's `Host` is the server's own (`PUBLIC_URL`) or a loopback one, and an `Origin`,
  when there is one, the server's own: `403` else, against DNS rebinding. Body 32 KiB (`413`),
  60 calls a minute and 4 at once for a token, 16 at once in all (`429`), 20 s a call.
- The log keeps the token's id, the tool and the outcome, never an argument or an answer.
- The modules import neither the agent, its chat, nor its standing approvals: nothing sent here
  reaches the assistant, but a note saved (§39.4), which it reads as that tool's word. There is no "ask the assistant" tool, since its answer draws on
  everything it may read and could not be held to a token's scopes.

### 39.3 Signing in with OAuth

For a client that takes no token by hand, as claude.ai's connectors (`mcp_sign_in.py`, the rules;
`hub_mcp_sign_in.py`, the routes). Served while `GET /about` lists `mcp_sign_in`: `PUBLIC_URL` is
an `https` address with no path. A connection made here is a `Tool` of §39.1 like any other.

The user opens the sign-in for 15 minutes, types in the app the code their browser shows, ticks the
rights. Nothing is pushed or listed in the app when a client asks: the code is the only way from a
browser's page to an answer.

| Route | Body | Answer |
|---|---|---|
| `GET /mcp/sign-in` | | `{"endpoint", "open_until": instant \| null}` |
| `POST /mcp/sign-in` | | The same, open for 15 minutes. A trusted device only (as `POST /mcp/tokens`) |
| `DELETE /mcp/sign-in` | | `204`: closed, and the browsers waiting forgotten |
| `POST /mcp/sign-in/code` | `{"code"}` | `{"client", "redirect_host", "local", "expires_at"}`: who shows it (`client`: the name it gives itself, maybe empty; `local`: a program on the browser's computer). Trusted only. `422 invalid`, field `code`: nobody does. Case, spaces and dashes don't count |
| `POST /mcp/sign-in/answer` | `{"code", "decision": "allow" \| "deny", "name", "scopes", "expires_in_days"?}`, the last three to allow, as §39.1 | `{"state": "allowed" \| "denied"}`. Trusted only. `409 answered`, `409 too_many` |

The client's side follows MCP's authorization (`2025-11-25`): RFC 9728, 8414, 7591, 7636, 8707,
9207. These routes are open to anyone, answer `404` while no sign-in is open and no connection
made here lives, and check `Host` and `Origin` as §39.2.

| Route | |
|---|---|
| `POST /mcp` with no valid token | `401`, `WWW-Authenticate: Bearer resource_metadata="…"` |
| `GET /.well-known/oauth-protected-resource[/hub/v1/mcp]`, `GET /.well-known/oauth-authorization-server` | At the server's root. The issuer is `PUBLIC_URL` |
| `POST /mcp/register` | A public client, its `redirect_uris` (1-5) `https` or loopback. Nothing is stored: `client_id` is the registration itself, signed. Only while the sign-in is open |
| `GET /mcp/authorize` | `code_challenge` with `S256` required. Moves the browser to `/mcp/authorize/{flow}`, a page with no script that shows the code, asks again every 3 s and follows the answer to `redirect_uri` |
| `POST /mcp/token` | `authorization_code` and `refresh_token`. Errors as RFC 6749 §5.2 |

- A code works once, for a minute. The connection is created when it is exchanged. Used again, it
  ends the connection.
- An access token lives an hour (`hub_mcp_…`, kept hashed). A refresh token changes each time, and
  lives as long as the connection. Used again more than 2 minutes later, it ends the connection.
- An address not registered is never redirected to: the browser gets an error page.
- 30 calls a minute per address on each route (the page: 60), 20 browsers waiting at most. What
  waits is in memory only.

### 39.4 Notes a tool saves

`save_note`, with the scope `notes_save` (`mcp_notes.py`). Served while `GET /about` lists
`mcp_notes`: the knowledge base is on, the server may write its notes where nobody else reads
them (as the notes of §14.8), and its switch is on (§2.5, `CONNECTED_TOOLS_SAVE_NOTES`).

- Written at once, in a new file of the curator's folder: `trust: agent`, `source: "connected tool:
  <name>"`. No tool changes or deletes a note. The same title and text from the same tool is
  one note (`"status": "already_saved"`).
- Keys and tokens are masked, 30 notes a day per connection.
- The assistant's `recall` and `read_note` give such a note with `written_by`.

| Route | Answer |
|---|---|
| `GET /mcp/notes` | `{"notes": [{"id": "mn_…", "token_id", "tool", "name", "title", "at"}]}`, the latest 50, those of a tool since disconnected too |
| `DELETE /mcp/notes/{id}` | `204`: the note leaves the knowledge base. `409 merged`, and nothing is deleted, when it was brought together with others (§14.9): it now holds more than the tool wrote. `502 unavailable` when the notes can't be reached |

### 39.5 Notes a tool reads

`search_notes` and `read_note`, with the scope `notes_read`. Offered while `GET /about` lists
`mcp_notes_read`: the knowledge base is on, and so is its switch (§2.5,
`CONNECTED_TOOLS_READ_NOTES`). Both switches are read at each call: off, the tools are gone at
once, whatever a token's scopes.

- `search_notes` answers `{"notes": [{"name", "title", "type", "topics", "created", "written_by",
  "snippet"}]}`, 5 unless `limit` says otherwise. `read_note` answers `{"note": {…, "text"},
  "cut"}`. Keys and tokens are masked, and a note that holds one has an empty `snippet`.
  `written_by` is `the user`, `curator`, `saved by the assistant`, `connected tool:
  <name>` or `an assistant`.
- Never given: a Pro note, one that names confidential work or a topic of `DREAMS_LEAVE_OUT`, one
  a third party wrote (`trust: third-party`), the notes of the assistant's memory. Each is judged
  on its whole text, found or asked by name, and answers as a note that does not exist.

## 40. Animal translation (under test)

The sounds of one animal learned from the user's recordings, and a guess for a new one
(`hub_animal_translation.py` over `animal_translation.py`).

- **Feature detection.** `animal_translation` in `GET /about`'s `features`. An app that does
  not find it shows nothing of it; off, every route below answers `404`. Under test, it is
  turned on on the server alone: `GET /features` does not list it while it is off, and
  the app cannot switch it. An older app never calls them.
- **Audio** is sent as a base64 data URL in `audio` (`data:audio/mp4;base64,…`, at most 12
  MB decoded), with the file's `name` when there is one; the type of the data URL, else the
  name's extension, says how the file is kept and served back. The server reads WAV itself
  and the rest through PyAV or ffmpeg when it has one: `decoders` lists them (`pyav`,
  `ffmpeg`), empty when only WAV is read. A recording it cannot read, silent or shorter than a
  sixth of a second answers `422` with `field: "audio"`.
- **Training** says where it stands: `trained` once at least `min_contexts` contexts have
  `min_per_context` recordings each, every context with its `count` and what it is `missing`,
  and `missing_recordings`, the least to add before the first guess. A context's words are
  matched whatever their case.
- A **guess** is the likeliest context with its probability as `confidence`, a `level`
  (`high` from 0.75, `medium` from 0.5, else `low`), `familiar` false when the sound is
  unlike anything learned (then always `low`), and the `ranking` of every context learned.
  An app presents it as a supposition, never as a translation.

| Method + path | Request | Response |
|---|---|---|
| `GET /animal-translation` | | `{"beta": true, "animal": "…" \| null, "training": Training, "recordings": [Recording], "decoders": ["pyav", "ffmpeg"]}`, newest recording first |
| `PUT /animal-translation` | `{"animal": "…" \| null}` | the same; the animal's name, at most 40 characters |
| `POST /animal-translation/recordings` | `{"context", "audio", "name"?}`; `Idempotency-Key` | `201 {"recording": Recording, "training": Training}`; `422` with its `field`, at most 500 recordings |
| `PUT /animal-translation/recordings/{id}` | `{"context"}` | `{"recording": Recording, "training": Training}`; `404`, `422` |
| `DELETE /animal-translation/recordings/{id}` | | `204`; `404` |
| `GET /animal-translation/recordings/{id}/audio` | | the recording's bytes, with its media type; `404` |
| `POST /animal-translation/interpret` | `{"audio", "name"?}` | `{"guess": Guess, "seconds": 1.2}`; `409 not_trained` with `training` before the training is complete; `422` |

```json
Recording = {
  "id": "a0123456789ab", "context": "before food", "name": "memo.m4a" | null,
  "kind": "m4a", "media_type": "audio/mp4", "seconds": 1.2, "added_at": "...Z"
}
Training = {
  "trained": false, "recordings": 4, "ready_contexts": 1,
  "contexts": [{"context": "before food", "count": 3, "missing": 0},
               {"context": "at the door", "count": 1, "missing": 2}],
  "min_per_context": 3, "min_contexts": 2, "missing_recordings": 2
}
Guess = {
  "context": "before food", "confidence": 0.72, "level": "medium", "familiar": true,
  "ranking": [{"context": "before food", "probability": 0.72},
              {"context": "at the door", "probability": 0.28}]
}
```

## 41. Bank accounts

`hub_banking.py` over `banking.py` ([docs/banking.md](banking.md)): the user's banks
connected with their consent, read-only.

- **Feature detection:** `banking` in `GET /about`'s `features`. An app that does not find
  it shows no Bank accounts screen; with the feature off every route below answers `404`.
- **Never in an answer:** the aggregator's session, a full IBAN (only `iban_tail`, its last
  four digits), the private key. The callback's query string stays out of the access log.
- An account's `balance` is the last one a sync or a refresh read (`null` before the first):
  the list itself never asks the bank, so a screen costs the bank nothing.
- Errors: `400 invalid` (a bad country code, bank or `psu_type`), `404 not_found`,
  `502 upstream` (the aggregator refused or did not answer, its message in `detail`).

| Method + path | Request | Response |
|---|---|---|
| `GET /banking` | | `{provider, consent_days, callback_url, connections: [Connection], alerts: [Alert], last_sync}`; an alert is `{id, kind, amount, currency, account_id, account, match, created_at, muted, fired, last_fired}`, set through the agent (`currency` is `null` when the accounts it watches don't share one) |
| `GET /banking/banks?country=FR&q=` | a two-letter country, words of the name | `{banks: [{name, country, logo, psu_types, max_consent_days, beta}]}` |
| `POST /banking/connections` | `{bank, country, psu_type?, renews?, return_to?}` (`psu_type` `personal` or `business`; `renews` a connection id, whose `psu_type` is kept when none is given; `return_to` `app` from the native app, any other value is ignored) | `201 {flow: Flow}`; the app opens `flow.authorize_url` |
| `GET /banking/flows/{id}` | | `{flow: Flow}`: `status` `waiting`, `done` (with `connection`), `declined`, `failed`, `expired` |
| `DELETE /banking/flows/{id}` | | `204` |
| `POST /banking/connections/{id}/refresh` | | `{connection: Connection}`, read again at the aggregator |
| `DELETE /banking/connections/{id}` | | `204`; the session is revoked at the aggregator, the alerts bound to its accounts go with it |
| `DELETE /banking/alerts/{id}` | | `204`; the standing alerts themselves are set through the agent (`set_bank_alert`) |
| `GET /banking/accounts/{account_id}/transactions?days=30` | `days` 1 to 90 (`422 invalid` otherwise) | `{account_id, transactions: [Transaction], read_at}`, read at the bank now, newest first; `404` for an unknown account, `409 consent_ended` when its connection's consent ended, `502 upstream` |

A connection's `psu_type` is `personal`, `business`, or `null` for one made before it was
kept: the apps list a `null` one with the personal accounts (Perso hub) and a `business`
one in the Pro hub. An account's `balance.read_at` is when the hub read it (absent on a
balance read before it was kept).

A Transaction is `{id, date: "YYYY-MM-DD"|null, amount, currency, direction: "in"|"out",
status: "booked"|"pending", label, counterparty: string|null}`; `amount` is positive, the
`direction` says which way it went. `label` and `counterparty` are other people's words:
apps show them as plain text only.

The bank sends the browser back to `GET /v1/banking/callback?code&state` (no device
token: the flow's single-use `state` is what lets the code in), which answers `303` to
`/lineup/settings/banking?flow=<id>`. For a flow started with `return_to: "app"` it answers
`303` to `hub://banking/consent?flow=<id>` instead, declined and failed consents too: the
app's own URL scheme closes its sign-in sheet (`ASWebAuthenticationSession` with a custom
scheme, since a self-hosted server is never one of the app's associated domains). An older
server ignores `return_to`, so the app also ends its wait when `GET /banking/flows/{id}`
leaves `waiting`.

```json
{"id": "bank_1a2b3c4d", "provider": "enable_banking", "bank": "Crédit Agricole Normandie",
 "country": "FR", "psu_type": "personal", "status": "authorized", "valid_until": "2027-03-21T10:00:00Z",
 "days_left": 90, "expiring_soon": false, "created_at": "2026-12-21T10:00:00Z",
 "accounts": [{"id": "uid", "name": "Compte courant", "iban_tail": "0123",
               "currency": "EUR", "product": "Compte courant", "kind": "CACC",
               "balance": {"amount": 1234.56, "currency": "EUR", "kind": "booked",
                           "at": "2026-12-21", "read_at": "2026-12-21T10:05:00Z"}}]}
```

### 41.1 The step-by-step setup

The `banking` sheet's first field is a `guide` to the screen `banking_setup`. These routes
answer with the feature off (they sit under `/features`, as the sheet does); only an `app`
device calls them. The private key is made on the server and never served.

| Method + path | Request | Response |
|---|---|---|
| `GET /features/banking/setup` | | `{setup: Setup}` |
| `POST /features/banking/setup/keys` | | `{setup: Setup}`: makes what is missing of `ENABLE_BANKING_PRIVATE_KEY` (RSA 4096) and `BANKING_STORE_KEY`, sets `BANKING_PROVIDER`; a key already set is kept |
| `PUT /features/banking/setup` | `{app_id}` (a UUID) | `{setup: Setup, application: {name, environment, active, redirect_ok}}`; the ID is kept only once Enable Banking answers for it, signed with this server's key |

`Setup` is `{provider, available, console_url, redirect_url, key_set, certificate,
store_key_set, app_id, running}`:

- `certificate`: the PEM self-signed certificate of the server's key (`null` before
  `keys`), the one to upload when registering the application; always the same for one key.
- `redirect_url`: what to add to the application's redirect URLs (`null` without
  `PUBLIC_URL`). `redirect_ok` says whether the application lists it.
- `available`: false without the `banking` extra (then `keys` and `PUT` answer `409
  not_available`). `running`: the connector runs now.
- `environment` is `production` or `sandbox`; `active` false means a production
  application still waits for "Activate by linking accounts" in the console.
- Errors of `PUT`: `422 invalid` (field `app_id`), `409 no_key`, `409 bad_key` (a key
  pasted by hand that is no PEM RSA key), `422 app_rejected` (Enable Banking does not know
  that ID with this certificate; `words` in the four languages), `502 upstream`, `429`.

The screen then turns the feature on (`PUT /features/banking {"on": true}`) and restarts
the server (`POST /restart`, §2.8), as the sheet does.

## 42. Qonto business accounts

`hub_qonto.py` over the Qonto connectors of `MCP_SERVERS` ([docs/qonto.md](qonto.md)):
each Qonto organisation with its accounts, its unpaid client invoices and its drafts,
read-only.

- **Feature detection:** `qonto` in `GET /about`'s `features`, listed while at least one
  Qonto connector runs. Without one the route answers `404`.
- **What it asks Qonto:** `list_bank_accounts` and `list_client_invoices` (`filter_status`
  `["unpaid", "draft"]`, 100 at most, by due date), per organisation, side by side. The
  answer is kept 60 seconds, so a screen refreshed often does not ask Qonto each time.
- **One organisation failing** gives its `error` (a short sentence, never Qonto's own
  text or a token) with empty lists; the others still answer.
- **Never in an answer:** a full IBAN (only `iban_tail`, its last four digits) or a token.
  Client names, account names and labels are others' text: show them as plain strings.

| Method + path | Request | Response |
|---|---|---|
| `GET /qonto` | | `{organisations: [Organisation], read_at}` |
| `GET /qonto/{name}/accounts/{account_id}/transactions?days=30` | `days` 1 to 90 (`422 invalid` otherwise) | `{account_id, transactions: [Transaction], read_at}`: the Transaction of §41, pending ones included, newest first, 500 at most |
| `GET /qonto/{name}/invoices/{id}` | | `{invoice: InvoiceDetail}`, a draft too |
| `GET /qonto/{name}/invoices/{id}/pdf` | | `application/pdf`, never cached |

The last three ask Qonto when called: `404` for an unknown organisation or an id that can't
be one, `502 upstream` when Qonto refuses or does not answer (a draft has its PDF too, a few
seconds after it is made; the PDF
needs the sign-in's `attachment.read` scope). A server up to 1.20.0 answers `404`: the app
then shows what `GET /qonto` already gave.

`InvoiceDetail` is an `Invoice` with `{pdf, vat_amount, header, footer, terms,
items: [{title, description, quantity, unit_price, vat_rate, subtotal}]}`: `pdf` says
whether Qonto has made its PDF, amounts and `quantity` are numbers or `null`, `unit_price`
and `subtotal` are without VAT, `vat_rate` is `0.2` for 20 %.

`Organisation` is `{name, label, error, accounts: [{id, name, iban_tail, balance, currency}],
unpaid_invoices: [Invoice], draft_invoices: [Invoice]}`: `name` is the connector's short
name, `label` its label; `balance` is a number or `null` when the sign-in may not read it.
`Invoice` is `{id, number, client, amount, currency, status, issued_on, due_on, overdue}`:
`number` may be `null` or provisional (`320-PROFORMA`) on a draft, `amount` the total with VAT, dates `YYYY-MM-DD` or `null`,
`overdue` true for an unpaid invoice whose due date has passed.

```json
{"organisations": [{"name": "shop", "label": "Jo's shop", "error": null,
  "accounts": [{"id": "acc-1", "name": "Main", "iban_tail": "0189", "balance": 1234.56,
                "currency": "EUR"}],
  "unpaid_invoices": [{"id": "i1", "number": "F-001", "client": "Sam Studio",
                       "amount": 6600.0, "currency": "EUR", "status": "unpaid",
                       "issued_on": "2026-10-31", "due_on": "2026-11-30", "overdue": true}],
  "draft_invoices": []}],
 "read_at": "2026-12-22T10:00:00+00:00"}
```

## 43. Health profile

What the user fills in about themselves, the day's targets and what a formula suggests
(`hub_health_profile.py` over `health_profile.py`; [health-profile.md](health-profile.md)).

- **Feature detection.** `health_profile` in `GET /about`'s `features`. An older server does
  not list it and answers `404`: the app keeps its screens as they were.

| Method + path | Request | Response |
|---|---|---|
| `GET /health-profile` | | `HealthProfile` |
| `PUT /health-profile` | any of `Profile`'s fields but `updated_at`: `null` empties one, one not sent stays | `HealthProfile`. `422` with its `field` for a wrong value, and nothing is saved |

```json
HealthProfile = {
  "profile": Profile,
  "weight": {"value": 80.0 | null, "source": "measured" | "typed" | null},
  "targets": {"kcal"?: Target, "protein_g"?: Target},      // only those someone set
  "suggested": {"kcal": [2600, 2850] | null, "protein_g": [95, 130] | null,
                "missing": ["height_cm", ...],             // what the calories still need
                "held": "minor" | "underweight" | null},
  "weight_unasked": true,                                  // what applies now
  "choices": {"sex": [...], "activity": [...], "goal": [...]}
}
Target = {"band": [low, high], "source": "profile" | "server"}
Profile = {
  "weight_kg": 20-400 | null, "height_cm": 90-250 | null, "birth_year": 1990 | null,
  "sex": "female" | "male" | null,
  "activity": "sedentary" | "light" | "moderate" | "high" | null,
  "goal": "lose" | "maintain" | "gain" | null, "goal_words": text (at most 200) | null,
  "kcal": [low, high] | null, "protein_g": [low, high] | null,
  "weight_unasked": bool | null, "updated_at": "...Z" | null
}
```

`suggested` is never applied by itself: the app sends the figures the user accepts. `held` is
`minor` when nothing is suggested under 18, `underweight` when losing weight was asked and the
figures keep the weight instead. Weights and heights are metric: the app converts.

## 44. The assistant's name, persona and face

Who the assistant is, changed from the app at any time (`hub_identity.py`;
[plugins.md](plugins.md#the-name-the-persona-and-the-face-from-the-app)). The name and the
persona are kept with the settings set in the app (§2.8) and win over `ASSISTANT_NAME` and
`PERSONA_FILE`; a server where nothing was saved answers what `.env` says.

- **Feature detection.** `api_level` 8 in `GET /about`. An older server answers `404`: the
  app keeps the name as text and the initial as the face.
- **Who.** An `app` device only, as for every setting.

| Method + path | Request | Response |
|---|---|---|
| `GET /assistant/identity` | | `{identity: Identity}` |
| `PUT /assistant/identity` | `{name?, persona?}`: `null` gives a field back to `.env`, one not sent stays | `{identity}`. `422 invalid` with `field` `name` or `persona`, and nothing is kept |
| `POST /assistant/face/versions` | `{image}`: a JPEG, PNG or WebP as a data URL, 12 MB at most | `201 {version: Version, identity}`. `422 invalid` (`image`), `413 too_large` |
| `POST /assistant/face/generate` | `{description, from?}`: 1 to 500 characters; `from` a version's `id` to change that picture | `201 {version, identity}`. `409 not_available` without an image provider (its `detail` says what to set up), `422 invalid` (`description`, `from`), `429 rate_limited`, `502 upstream` with the provider's reason |
| `PUT /assistant/face` | `{version}`: a version's `id`, or `null` for no face | `{identity}`. `404 not_found` |
| `DELETE /assistant/face/versions/{id}` | | `{identity}`. `409 conflict` for the face itself |
| `GET /assistant/faces/{image}` | | the JPEG, immutable (its name is its hash) |
| `POST /assistant/face/expressions` | `{version, expression}`: a version's `id` and one of `expressions.names` | `201 {version, identity}`: that expression made from the version, in place of the one it had. `409 not_available` without an image provider, `422 invalid` (`version`, `expression`), `429 rate_limited`, `502 upstream`. Level 9 |
| `DELETE /assistant/face/versions/{id}/expressions` | | `{version, identity}`: the version is the one picture again. `404 not_found`. Level 9 |
| `PUT /assistant/face/expressions/auto` | `{"enabled": true}` | `{identity}`: whether the assistant may add an expression by itself (§44.1); off until the user switches it on, and those already added stay when it is off. `422 invalid` (`enabled`). Level 10 |
| `DELETE /assistant/face/expressions/{name}` | | `{identity}`: an expression the assistant added is forgotten, its name and its pictures on every version. `404 not_found` for a base expression or a name it never added. Level 10 |

```json
{"identity": {
  "name": "Nova", "name_set_here": true, "name_limit": 40,
  "persona": "Warm and brief.", "persona_source": "app", "persona_limit": 8000,
  "face": "3f9a1c0b2d4e5f60",
  "versions": [
    {"id": "3f9a1c0b2d4e5f60", "image": "<sha256>.jpg", "source": "generated", "from": null,
     "description": "a calm fox, watercolour", "created_at": "2026-12-29T10:00:00Z",
     "expressions": {"smile": "<sha256>.jpg", "focused": "<sha256>.jpg"}}
  ],
  "generation": {"available": true, "provider": "gemini", "description_limit": 500},
  "expressions": {"names": ["smile", "amused", "surprised", "caring", "focused", "wink", "proud"], "available": true,
                  "motions": {"wink": "wink", "proud": "bounce"},   // level 10; a name absent from it does not move
                  "custom": [{"name": "proud", "look": "chin up, a proud smile", "motion": "bounce", "created_at": "2026-05-04T09:12:00Z"}],
                  "auto": {"enabled": false, "limit": 12}},
  "restart_needed": false
}}
```

- `name`: one line, 40 characters and three words at most, letters and digits and the marks
  names carry (`'`, `’`, `-`, `.`). `name_set_here`: it was saved in the app.
- `persona_source`: `app` once written here (even empty), else `file` (`PERSONA_FILE`'s text,
  or none). The file itself is never written.
- `restart_needed`: the name differs from the one the server started with. The replies,
  `GET /about` and the chat's notifications already follow; the reports the server writes by
  itself take it at the next start (`POST /restart`, §2.8).
- `versions`, oldest first, twelve at most (the oldest leave first, never the face):
  `source` is `upload`, `generated` or `refined`, `from` the version a refined one started
  from. **A new version is never the face**: only `PUT /assistant/face` changes it.
- `generation.available`: an image provider of the Pictures feature is set up and on.
  A generation is billed by that provider, so the server makes one only on this request,
  eight per device in ten minutes at most; what leaves is the description, the assistant's
  name and, with `from`, that picture.
- A picture, imported or made, is decoded, cut square (768 pixels) and written again as a
  JPEG: no metadata of the file sent is kept or served.

### 44.1 Expressions

From `api_level` 9 a version may carry **expressions**: the same portrait smiling, amused,
surprised, caring (attentive, a little concerned), focused or, from level 10, winking, the
picture itself being its neutral look. An app that draws them reads three things; an older server sends none of them
and the face stays the one picture, moving as before.

- **Making them.** `identity.expressions` says which names the server makes (`names`; an app
  skips one it has no word for) and whether an image provider can (`available`). Each
  `POST /assistant/face/expressions` makes **one** picture from the version, sent to the
  provider as the reference with a fixed sentence asking for that look and nothing else
  changed. It is billed like any generation, so it only ever leaves on the user's own press:
  the app sends one request per name, one after the other (ten per device in ten minutes at
  most, two whole sets), and those made stay when one fails. `version.expressions` maps each
  name made to its picture, read at `GET /assistant/faces/{image}`; they leave with their
  version. Absent from a server before level 9: an app then offers nothing.
- **Drawing them.** `GET /about` gives a paired app `assistant_expressions`, the chosen face's
  map (`{"smile": "<sha256>.jpg", …}`), beside `assistant_face`; absent when the face has
  none. A change tells the devices to read `/about` again, as a new face does.
- **Which one.** In the app's chat the model is told the names the chosen face has (and
  nothing when it has none) and ends its reply with `<face>smile</face>`; the server takes
  the tag out of the words, whatever it holds, and keeps a known name (one of `names`, or
  `neutral`) as the reply's `expression` (§20.2). No model call is added. The apps show, in
  this order: what the assistant does (`caring` while it listens to a voice message being
  recorded, `focused` while it thinks or acts), the last reply's `expression` for a few
  seconds after it arrives, `smile` when an action is done and `caring` when one fails, else
  the face itself. An expression the face has no picture for, or a name the app does not
  know, shows the face itself.
- **Moving (level 10).** An expression may come with a move of the whole face, played once
  as the expression shows: `still` (none), `wink`, `nod`, `shake`, `bounce`, `tilt` or `pop`.
  `wink`, the sixth base expression (a playful, knowing wink), moves as `wink` and is shown
  for a shorter moment than the others; the five first ones are `still`. An app reads the
  moves in `assistant_expression_motions` of `GET /about` (and `identity.expressions.motions`),
  leaves the face still for a move it does not know, and plays none under "Reduce motion".
- **Growing (level 10).** With `identity.expressions.auto.enabled` (`PUT
  /assistant/face/expressions/auto`; off by default, since each picture is billed), a chosen
  face and an image provider, the model is also told it may end a reply with
  `<newface name="WORD" motion="MOTION">a few plain words</newface>` after its `<face>` tag,
  which names the closest expression it has: that one is shown with the reply, nothing waits.
  The server takes the tag out of the words and, once the reply is sent, makes the picture in
  the background from the chosen version, then tells the devices to read `/about` again. The
  expression is kept (`identity.expressions.custom`, and its name joins `names`) and the
  model is told its name and its words from then on, so it is reused, never drawn twice for
  one version. The request is dropped, silently, unless all of this holds: the turn read
  nothing written by someone else (§20, the same rule as a note kept by the assistant); the
  name is one new word of 3 to 24 letters and the look up to 120 characters of letters,
  spaces, commas, apostrophes and hyphens (both reach the image provider and the next
  prompts); fewer than `auto.limit` (12) expressions were added; no more than three pictures
  were made this way in a day, one at a time. Nothing is retried.
- **Another face.** The names the assistant added, their words and their moves belong to the
  assistant, not to a version: they stay when the face changes, and `auto.enabled` off or on
  does not remove them. Their pictures belong to a version, like the base ones: a new face
  has none until the user's press makes the missing ones (they are in `names`), or until the
  assistant asks for that name again, which draws it from its kept words within the same
  daily limit. `DELETE /assistant/face/expressions/{name}` forgets one for good.

## 45. Payments

Feature `payments` (`PAYMENTS_ENABLED`, off by default, switched from the app like any
feature; [payments.md](payments.md)). Every route answers `404 not_found` while it is off.
The card's number comes in once and is never served again.

| Route | Body | Answer |
|---|---|---|
| `GET /payments` | | `{"card": Card \| null, "approval_seconds": 300, "reenter": bool}` |
| `PUT /payments/card` | `{"number": string, "exp_month": 1-12, "exp_year": 2030 \| 30, "holder"?: string (80), "label"?: string (40)}` | `200`, as `GET /payments`; `422 invalid` with `field` naming what is wrong. Replaces the card saved, and ends an approval that waited for the old one. Never sent with an `Idempotency-Key`, so no copy of the body is kept. |
| `DELETE /payments/card` | | `204`; `404` when none is saved |

`Card` is `{"id", "version", "label", "last4", "expires": "MM/YY", "added_at"}`. Turning the
feature off (`PUT /features/payments`) deletes the card. One purchase is approved in the
chat, on its own card, with the user's proof and the card's security code (§20.5).

The feature is ready only with the remote browser, `PAYMENTS_KEY` (a Fernet key, the only
key the card is sealed with) and the user's unlock codes (§2.12): without one of them
`PUT /features/payments` answers `409 not_set_up` with what is missing. Without the browser or
the key no route of this section exists; a server started with `PAYMENTS_ENABLED` and no
unlock codes keeps the routes and the card, and pays nothing (§20.5). `reenter` is `true` when the server deleted a card that an earlier version
had sealed with a key file kept beside it, until a card is saved again: the app asks the
user to type the card again. An app that does not know the field shows no card, which is
true.

### 45.1 The step-by-step setup

The `payments` sheet holds one field, a `guide` to the screen `payments_setup`. These routes
answer with the feature off (they sit under `/features`, as the sheet does); only an `app`
device calls them. A server without them answers `404` and its `payments` has no sheet.

| Method + path | Request | Response |
|---|---|---|
| `GET /features/payments/setup` | | `{setup: Setup}` |
| `POST /features/payments/setup/key` | | `{setup: Setup}`: makes `PAYMENTS_KEY` when none is valid; one already set is kept. The key is never served |
| `POST /features/payments/setup/code` | | `{enrollment: {uri, secret, qr, expires_at}}`: a new authenticator secret, kept nowhere until its first code. Asked again, it is another one |
| `PUT /features/payments/setup/code` | `{code}` | `{setup: Setup}`: keeps that secret as `UNLOCK_TOTP_SECRET` once the code is right |

`Setup` is `{available, browser_set, key_set, code_set, running, restart_available}`:
`available` is false when the server cannot encrypt a card (the writes then answer `409
not_available`), `code_set` true with an authenticator secret or a phrase, `running` true
when payments run now.

- `uri` is `otpauth://totp/…`, the only kind of address an app opens from here. `qr` is the
  same as a QR code: one string per row, `1` for a dark module, without its quiet zone.
- The secret is served once, to the device that asked, and waits ten minutes in memory. The
  app never sends an `Idempotency-Key` here and never keeps the answer.
- **A validation code that is set is never replaced nor removed from the app**, whether it
  came from `.env` or from here: both code routes answer `409 already_set`. It also opens the
  door and the car, and a stolen device must not give itself a new one.
- **The first one is for a trusted device**, since whoever sets it holds every later proof:
  a native app paired with a trusted code, or a browser with a live passkey check, sent as
  `X-Hub-Step-Up` (§2.7). Otherwise both code routes answer `403 passkey_required`,
  `no_passkey` or `untrusted_pairing`. The state and the key take any `app` device.
- Errors of `PUT`: `422 invalid` (field `code`), `403 proof_refused`, `429 proof_blocked`
  (§2.12: wrong codes count with every other proof's), `409 expired` (nothing waits for a
  code), `429`.
- `PAYMENTS_KEY` and `UNLOCK_TOTP_SECRET` are not in the sheet, and `PUT
  /features/payments/settings` answers `422 invalid` for them.

The screen then turns the feature on (`PUT /features/payments {"on": true}`) and restarts
the server (`POST /restart`, §2.8), as the sheet does.

