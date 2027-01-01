# Compatibility between versions

The Lineup app from the App Store updates itself; a server updates when its owner says so,
or later. So at any time some apps are newer than their server and some servers are newer
than their apps. Both must keep working: **an older app with a newer server, and a newer app
with an older server.** This page is the rule, how the code keeps it, and how it is checked.

## The rule for the server

- **Add, never take away in one go.** A route, a field of an answer, a value of a field, an
  error code: once a release served it, the next releases serve it too.
- **Deprecate before removing, for two releases at least.** A route or field on its way out
  is listed in `tests/compat/deprecated.json` with the release that deprecated it, marked
  "deprecated since x.y.z" in [hub-api.md](hub-api.md), and still served. It may go once two
  releases served it deprecated: the compat test counts them.
- **Never change what a field means or its type.** A new meaning is a new field; the old one
  stays, filled as before, until it is deprecated and removed as above.
- **A new request field is optional.** Without it, the route does what it did before.
- **A new feature an app may look for raises the API level** (`API_LEVEL` in
  `src/lineup_agent/hub.py`, below), or is a name in `features` of `GET /about` (a feature the
  user can turn off, [hub-api.md §2.5](hub-api.md#25-optional-features)).

## The rule for the apps

- **Feature-detect, never assume a route exists.** Before a screen calls something a level
  brought, it checks `api_level` (`apiLevel()` in the web app, `HubAbout.level` in the native
  one) or `features`. A route answering `404 not_found` means "not on this server": the app
  hides what needs it, says nothing alarming, and never retries in a loop.
- **Ignore what you do not know.** An unknown field is skipped; a field of a shape the app
  does not expect is left out, never a failure of the whole answer; an unknown value of a
  field falls back to a neutral display; an unknown error `code` shows the generic error.
- **Keep the old path while servers may still need it.** An app that moves to a new route
  falls back to the old one on a server below the level that brought the new one.

## API levels

`GET /hub/v1/about` says `api_level` to anyone, and the server's release (`version`) to a
paired app only, so a stranger cannot tell which release runs there
([hub-api.md §2.4](hub-api.md#24-about-the-hub)).

| Level | First release | What an app may rely on |
|---|---|---|
| 0 (no `api_level`) | 1.0.0 to 1.3.0 | What `features` lists; anything else may answer `404` |
| 1 | 1.4.0 | `api_level` and, to a paired app, `version` in `GET /about` |
| 2 | 1.4.0 | The server's updates: `GET`/`PUT /updates`, `POST /updates/install` ([hub-api.md §24](hub-api.md#24-updates-of-the-server)) |
| 3 | 1.5.0 | With `location`: `GET /location`, the `continuous` and `visit` sources (`sources` in `GET /location/zones`), `tracking` and `battery` on a position, moves in the history and `lost_phone_hours` in the location settings ([hub-api.md §15](hub-api.md#15-where-the-user-is)) |
| 4 | 1.5.0 | With `dev`: the followed repositories, `/dev/accounts` and `/dev/repos`, and `gitlab` as a dev item's `host` ([hub-api.md §29](hub-api.md#29-followed-repositories)) |
| 5 | 1.5.0 | Each feature's settings set from the app: `configure` and `not_in_app` in `GET /features`, `GET`/`PUT /features/{name}/settings`, `POST /features/{name}/test`, `POST /restart`, and error `detail` in the caller's language ([hub-api.md §2.8](hub-api.md#28-a-features-settings)) |
| 6 | 1.5.0 | With `server_bricks`: `server_add` in `GET /features`, `GET`/`POST /server/bricks` and `POST /server/restart`, a part added to the server by root's supervisor ([hub-api.md §2.9](hub-api.md#29-adding-a-part-to-the-server)) |
| 7 | 1.5.0 | A connector signed in from the app (`/features/connectors/sign-in`, [hub-api.md §2.10](hub-api.md#210-a-connector-signed-in-from-the-app)), and asking a computer to allow self-running handoffs (`/handoff-trust`, [§6.2](hub-api.md#62-handoffs)) |
| 9 | 1.35.0 | The face's expressions: `POST /assistant/face/expressions`, `expressions` in the identity and on a version, `assistant_expressions` in `GET /about`, `expression` on a reply of the chat ([hub-api.md §44.1](hub-api.md#441-expressions)) |
| 10 | 1.35.0 | The wink and the moves of an expression (`assistant_expression_motions` in `GET /about`, `expressions.motions`), expressions the assistant adds by itself (`expressions.custom` and `expressions.auto`, `PUT /assistant/face/expressions/auto`, `DELETE /assistant/face/expressions/{name}`) ([hub-api.md §44.1](hub-api.md#441-expressions)) |
| 8 | 1.33.0 | The assistant's name, persona and face set from the app: `/assistant/identity`, `/assistant/face` and `assistant_face` in `GET /about` ([hub-api.md §44](hub-api.md#44-the-assistants-name-persona-and-face)) |

A level is never lowered. Each new level adds a row here and a line in hub-api.md where its
routes are described.

A feature the user can turn off needs no level: an app finds it by its name in `features`,
which an older server simply does not list. The Watches screen is one (`watches`,
[hub-api.md §26](hub-api.md#26-watches)): its routes are new, so an older app never calls
them, and a newer app shows no Watches screen on a server without the name. Hiding one of a
watch's listings (`watches_hide`, listed with `watches`) is two new routes and two optional
fields (`hidden_count`, `hidden`): an older app never calls the routes, skips the fields and
simply never sees the hidden listings, which the server leaves out of everything it already
served; a newer app on an older server finds no name and shows no Hide. The sites a watch's
runs reached (`watches_visited`, listed with `watches`) are one optional field (`visited`) on
a watch's detail and new data in `watches.json`: an older app skips the field, an older server
ignores what a newer one kept there, and a newer app on an older server finds no name and
shows no Sites visited; an unknown `outcome` or `how` reads as a neutral word. Talking to a
session from the app is another (`sessions_remote`, listed with `sessions`,
[hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app)): without the name the
app shows the sessions read-only, as before. Its token kind `runner` is new too: an older
app lists such a device as it lists an uploader, and an older uploader never sees a
command, since only a `runner` token reads the queue. The Claude plan's gauges and each
session's API-price equivalent and quota share (`sessions_usage`, listed with `sessions`,
[hub-api.md §8.6](hub-api.md#86-the-claude-plans-limits)) add two routes and an optional
`usage` field on a session: an older app skips the field and never calls the routes, an
older uploader sends no counts (its sessions show no figure) and an older hub ignores the
counts a newer uploader sends. A response's `at` is optional (the hub falls back to its
message's time) and `usage.quota` may be missing or null: the app then shows no share. Sending a pull request's failed CI,
review comment or conflict to its session (`dev_to_session`, listed with `sessions`,
[hub-api.md §8.5](hub-api.md#85-a-pull-requests-or-a-runs-news-sent-to-its-session)) adds
one read-only route; the send itself is §8.4's, so an app without the name shows the Pull
requests and Pipelines screens as before. A GitHub PR's files (`dev_pr_files`, listed with
`dev`, [hub-api.md §7.1](hub-api.md#71-read)) add one more read-only route, and the draft's
topic `hunk` and its optional `permission_mode` answer field: an older server lists no such
name, so the app shows no files and no question; an older app never asks. A GitHub PR's
conversation and its actions (`dev_pr_actions`, listed with `dev`,
[hub-api.md §7.4](hub-api.md#74-a-pull-requests-conversation-and-its-actions-github-only))
are new routes only: an app shows them where the name is listed, and an older app never calls
them. So are the deployments waiting for a review (`dev_deployments`,
[hub-api.md §7.5](hub-api.md#75-deployments-waiting-for-a-review-github-only)); their push
kind `deploy.waiting` is a new category, on by default: an older app shows it as a plain
notification, and a relay older than this release refuses it (the server logs it, nothing
else is affected). The review notes pinned on a PR's files (`dev_pr_notes`, listed with
`dev_pr_files`, [hub-api.md §7.6](hub-api.md#76-review-notes-pinned-on-a-prs-files-github-only))
are new routes, the draft's topic `notes` and its optional `notes` answer field: an older
server lists no such name, so the app offers no notes; an older app never calls them. A
session's PR news as lines in its transcript, and the per-session switch that fixes failed
checks by itself (`sessions_ci_watch`, listed with `sessions`,
[hub-api.md §8.14](hub-api.md#814-a-sessions-pull-request-watched)) are one new route: an app
shows the lines and the switch only where the name is listed, and an older app never calls it,
so nothing is ever sent by itself to a session it did not turn it on for. Handing a session
to another agent or model, and continuing one after its usage limit resets
(`sessions_handoff`, listed with `sessions`,
[hub-api.md §8.16](hub-api.md#816-handing-a-session-over-and-continuing-after-a-reset)) are
new routes and an optional `continuations` list on `GET /sessions/usage`: an app offers
them only where the name is listed, an older app never calls them and ignores the list, and
the runner is unchanged.
An open handoff started as a session (`handoff_sessions`, listed with `handoffs`,
[hub-api.md §6.2](hub-api.md#62-handoffs)) is one new route and an optional `coding_session`
on a handoff, and an automation's agent (the capability `agent` in `GET /automations`) an
optional field of its target: an app offers each only where its name is listed, an older app
never sends them, and a start that names no agent now takes one the computer has, where it
was refused without Claude Code.
A coordinator session's workers (`sessions_workers`, listed with `sessions`,
[hub-api.md §8.24](hub-api.md#824-a-coordinator-session-and-its-workers)) are new routes,
two optional fields on a session (`worker_of`, `workers`) and on a claimed message
(`coordinator`, `workers`), and an optional `workers` on the runner's poll, off until turned on
for a computer: an app shows the dock and the settings only where the name is listed, and an
older app never calls them and shows workers as plain sessions. A runner older than 1.23 ignores
the fields and gives no session the `lineup` command; the settings say it needs an update. An
older hub sends no such field, so runner 1.23 offers the command to nobody.
Several items of a PR sent in one message (`dev_batch_send`, listed with `sessions`,
[hub-api.md §8.5](hub-api.md#85-a-pull-requests-or-a-runs-news-sent-to-its-session)) is the
draft's new topic `batch` with its optional `items`: an older server lists no such name, so the
app offers one send per item as before; an older app never asks. GitHub's auto-merge
(`dev_auto_merge`, listed with `dev`, [hub-api.md §7.4](hub-api.md#74-a-pull-requests-conversation-and-its-actions-github-only))
adds one route and an optional `auto_merge` field on the conversation: an older app skips
the field, an older server lists no name and the app shows no auto-merge toggle. Reviewers
asked and removed, a PR's title and description edited, and only a run's failed jobs re-run
(`dev_pr_manage`, listed with `dev`, same section) add two routes, the optional `failed_only`
of the run re-run and the optional `title`, `description` and `reviewers` of the conversation:
an older app skips the fields, an older server lists no name and the app offers none of it.
Files viewed (`dev_pr_viewed`), the merge queue (`dev_merge_queue`), stacked PRs
(`dev_pr_stacks`) and review threads resolved after a push (`dev_thread_resolve`), all listed
with `dev`, add only new routes, none changes an existing answer: an older app never asks, an
older server lists no name and the app shows no viewed box, no queue entry, no stack and no
thread choice. A merge before the branch rules are met (`dev_force_merge`) is two new routes,
the plain merge unchanged; the runs GitHub holds for an approval (`dev_run_approvals`) are the
optional `runs` of the deployments and one new route: an older app skips the field and shows
such a run as failed, as before, an older server lists neither name and the app offers neither.

A watch's radius in metres (`watches_radius_m`, listed with `watches`,
[hub-api.md §26](hub-api.md#26-watches)) is one new field, `radius_m`, beside `radius_km`.
The server keeps sending `radius_km` as an integer (whole kilometres rounded up, 1 at least),
so an older app decodes it as before; an older app that sends back the `radius_km` it was
shown keeps the metres. A newer app sends `radius_m` only where the name is listed, else
whole kilometres from 1, as an older server takes them.

Today's one "Needs you" inbox (`needs_you`, [hub-api.md §5.1](hub-api.md#51-needs-you)) is
the same: the rows it adds (a session's prompt, a deployment waiting) come only with
`GET /overview?needs_you=1`, which an older app never sends, so its Today, counts and badge
stay what they were. The fields it adds to every row (`repo`, `machine`, `needs_answer`,
and `version`, `seen`, `muted` in `attention`) are new fields an older app skips. A newer
app on a server without the name sends no `needs_you=1`, shows every row as before (no
read state, no mutes), and hides Réglages › À toi. The app icon's badge follows: an app that
finds `needs_you` registers its pushes with `badge_unread: true` and counts the unread rows,
and the server then sends that number in every push carrying a badge; an older app never
sends the field and keeps the count of every row, and an older server ignores it (the app
then still sets its own badge from the overview).

The live state of terminal sessions (`sessions_live_state`, listed with `sessions`,
[hub-api.md §8.7](hub-api.md#87-the-live-state-of-terminal-sessions)) follows the same rule:
one new uploader route and an optional `live` field on a session, which an older app skips
(it shows the session's state as before). Its "Needs you" rows (kind `terminal`) come only
with `GET /overview?needs_you=1&live=1`, so an app released with `needs_you` alone never
meets the new kind. Its push is the existing `session.prompt` kind, in the `session_prompt`
category an older app already knows. An older uploader sends no state (its sessions show as
before); a newer uploader on an older hub gets `404` and asks again a day later, and its
`hooks install` only adds hooks Claude Code knows (`StopFailure` and `Interrupt` from 2.1.335
on).

Computers at a glance (`computers_status`, listed with `sessions`,
[hub-api.md §8.9](hub-api.md#89-computers-at-a-glance)) is two new routes and one optional
`status` object in the runner's poll body, which an older hub ignores. An older app never
calls the routes (it checks the name) and a newer app on an older hub hides the section; a
newer uploader on an older hub gets `404` and asks again a day later, an older uploader sends
nothing and its computer simply never appears. Its push is the existing `session.prompt`
kind, in the `session_prompt` category (and under the computer's mute) an older app already
knows.

Adding a computer in one line (`computers_setup`, listed with `sessions`, [hub-api.md §8.11](hub-api.md#811-adding-a-computer-in-one-line))
is one new app route and four routes without a token: an older app never calls them, and a
newer app on an older hub finds no name and offers no "Add a computer" (the computers it lists
stay, grouped by the app from `GET /devices`). The tokens it pairs are the usual `uploader` and
`runner` kinds, so computers paired by hand keep working, and an older app lists the new ones as
it lists those. A setup code is a row of the pairing codes with kind `computer`, which `POST
/devices/pair` refuses (a new column, `setup`, an older server never reads).

Wake and sleep (`computers_power`, listed with `computers_status`, same §8.9) adds fields to
each computer of `GET /sessions/computers`, which an older app skips, four app routes and one
runner route. A newer app on an older hub finds neither the name nor the fields and shows the
computers without state or buttons. The runner's `sleep` switch is one more optional field of
its poll, which an older hub ignores; the poll's answer carries `sleep` only to a runner that
sent `sleep: "on"` (1.8 and later), so an older runner never gets a request, and the hub
refuses to queue one for it (`409 sleep_unsupported`, which the app says as "update the
runner").

Keeping a computer awake while a session runs (runner 1.10) is the same kind of change: the
runner's `awake` switch is one more optional field of its poll, which an older hub ignores and
the hub stores only to show it on the computer as `awake` (`"on"`, `"off"` or `null`), a field an
older app skips and a newer app on an older hub never finds (it shows no line). An older runner
sends none, so its computer shows none, and the hub's expected runner version rises to 1.10 so
that it shows "Needs update".

Local usage analytics (`usage_analytics`, [hub-api.md §35](hub-api.md#35-usage-analytics)) is
a feature the user can turn off with five new routes and nothing else: an older app never
calls them, an older hub does not list the name so a newer app sends nothing and shows no
summary, and a hub that has it switched off answers `404`, which the app reads as "off" and
stops sending (never retried in a loop).

The push when a session ends and each device's delivery rules (`sessions_alerts`, listed with
`sessions` while pushes are on, [hub-api.md §11.3](hub-api.md#113-what-triggers-a-push)) are
two new routes and three new push kinds, `session.done`, `session.failed` and
`session.stopped`, which an older app shows as any other alert (its `PushKind` falls back on
`unknown`; the tap opens the Sessions list). Their sound categories default on; their real
switches are the rules the new routes keep per device, so an older app, which has none, gets
every kind with the defaults (the user can change them from a newer app). A newer app on an
older hub finds no `sessions_alerts` and hides the section. The `presence` an uploader or a
runner adds to its report is an optional field an older hub ignores; an older uploader or
runner sends none and "only when I'm away" then holds nothing back.

The start of Claude's latest reply on each row of the sessions list (`sessions_last_reply`,
[hub-api.md §8.3](hub-api.md#83-list-read-search)) is one optional field, `last_reply`, which
an older app skips; an app that finds the field absent (an older hub) draws no such line.
Messages typed offline to a session need nothing new of the hub: the app keeps them in its
own outbox, on the device, and each one is sent with its `Idempotency-Key`, which every hub
with `sessions_remote` already honours ([hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app)).

Shell commands in a session (`sessions_shell`, listed with `sessions`,
[hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app)) are one new route, a new
command kind, optional fields (`RemoteMachine.shell`, `Command.timeout_seconds`, the rights'
`shell`, a message's `ok`) and one new message kind, `shell_output`, which an older app skips.
An older app never calls the route (it checks the name). The hub sends a `shell` command
only to a runner that reports its `shell` switch (1.3 and later): an older runner never sees
one (and would skip a kind it does not know), and what was queued for it ends `failed` with
why. A newer runner on an older hub reports a field the hub ignores and never gets one. A
newer uploader sends `shell_output` to an older hub, which skips an unknown kind without
refusing the batch.

Saved quick commands (`sessions_quick_commands`, same section) are two new routes and no new
way to run anything: an app fills the `!` box and sends the existing shell route. An older app
never calls them (it checks the name), and an older hub answers `404`, so no chips show. The
resume line uses `SessionSummary.cwd`, an optional field an older hub does not send: the line
is then `claude --resume <id>` alone. Each computer's versions are optional fields of
`GET /sessions/computers` and `GET /sessions/remote` (`uploader_version`, `runner_version`,
`needs_update`, `expected_versions`, `runner_needs_update`): an app that finds them absent
shows no version and no "needs update". An uploader 1.6 sends `uploader_version` in its
status, which an older hub skips as an unknown field; an older uploader sends none, and the
hub then never claims it is outdated.

Gemini CLI, OpenCode, GitHub Copilot CLI and Cursor's CLI (`gemini`, `opencode`, `copilot`, `cursor`, runner 1.22) use the same fields: a runner older than 1.22 never reports them, so no command for them is queued for it, and an older hub leaves them out of the agents a runner reports (it skips an agent it does not know), so an older hub or runner shows what it always showed. Their models, modes (`agents[].modes`, `Command.agent_mode`) and the minimum release shown with their program (`Cli.minimum`, `Cli.meets_minimum`) come with runner 1.23: an older runner reports no mode, so the hub refuses one in words, and an older hub or app skips the fields and shows no picker. An app or hub that sends only `auto` for one of these agents gets `default`: `auto` never selects a mode that approves everything by itself (`agents[].modes[].allowed`, `confirm_skip_all`, `Command.skip_confirmed`: an explicit, confirmed choice, on a computer that allowed it).

Other coding agents (`sessions_agents`, same section) are optional fields only: `agent` and
`native_id` on a session, `agents` on a computer and `agent` on a command and on a start's
body. An older app never sends `agent` (it checks the name) and shows every session as Claude
Code's, as before; the hub's default is Claude Code, so a start without the field is what it
always was. A runner older than 1.5 sends no `agents`: the hub takes it to run Claude Code
alone, never queues another agent for it, and ends `failed` what was queued for one, so an
older runner never runs a Codex command as Claude Code (it would not know the field). A
runner 1.5 sends `agents` to an older hub, which skips the field and only ever sends Claude
Code commands. An uploader 1.7 sends `coding_agent` and `native_id`, which an older hub skips
as unknown fields: there, a Codex session is listed like any other, without its agent's name,
and its resume line is Claude Code's.

Starting from an issue or a pull request (`sessions_from_issue`,
[sessions.md](sessions.md#starting-from-an-issue-or-a-pull-request)) adds optional `source` and
`base` fields to a start, two routes (`/sessions/remote/issue-templates`) and `source` on a
session; `base` and `pr` on a runner's command, and `start_source` in an agent's `supports`.
An app offers the source and base fields only on a hub that lists the feature, and sends a base
or a pull request only to a computer whose runner says `start_source`; an older hub never sees
the fields, and a hub refuses them with `422 agent_unsupported` for an older runner. An older
runner ignores unknown command fields, which is why the hub never sends them there.

Racing agents (`sessions_race`, [hub-api.md §8.10](hub-api.md#810-racing-agents-on-one-task))
are new routes and optional fields: `models` on a computer's agents, `model` on a command and
on a start's body, `model` and `diff` on a runner's command, `diff` on a runner's ending event.
An app shows "Race" only on a hub that lists the feature; an older hub answers `404` on the
routes. A runner older than 1.6 sends no `models` (only the agent's default is offered there)
and ignores `model` and `diff` on a command: a race still runs on it, each run on its agent's
default model and with no diff to show, which the app says. A runner 1.6 sends `models` to an
older hub, which skips them, and sends a `diff` only for a command that asked for one, so an
older hub never receives one. A discarded run's worktree may go without a PR: an older runner
removes it by the hub's answer as for any other, after its own look that nothing can be lost.

A message's model and effort and the context gauge ([hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app))
are optional fields only: `efforts` and `supports.compact` on a computer's agents, `effort` on a start
and a command, `model` and `effort` on a send, `usage.context` on a session. The hub's expected runner
version rises to 1.14. A runner older than 1.14 reports no `efforts`: the hub refuses an effort for it
with `422 agent_unsupported` and an app shows no effort picker or Compact (it shows the models it lists
from 1.6), and an older runner ignores the fields of a command, which the hub sends only when set. A
runner 1.14 sends `efforts` to an older hub, which skips it; an older app never sends the fields, and
the session keeps what its last message used. An app shows the gauge only for a session whose hub sends
`usage.context`.

A session's changes (`sessions_changes`, [hub-api.md §8.12](hub-api.md#812-a-sessions-changes-and-notes-on-them))
are new routes, a new runner route and a new optional field on the runner's poll answer
(`changes`, the requests waiting). An app shows "Changes" only on a hub that lists the
feature; an older hub answers `404` on the routes. A runner older than 1.11 ignores
`changes` in the poll answer: the hub reports it as `runner: "needs_update"`, refuses a
refresh with `409 runner_too_old` and the apps say the computer needs an update. A runner
1.11 sends changes only to a hub whose poll answer lists `changes` (even empty), so an older
hub never receives the new route's calls.

The worktree clean-up's preview and archive script are optional fields only
([hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app), "Worktrees"):
`RemoteMachine.cleanup`, a runner's `cleanup` poll field and a worktree's `archive` report
field, and the reason `archive_failed`. An older hub skips the new fields it receives and
shows no preview, which an app then hides; a runner older than 1.4 sends none, so the hub
shows `removal: null` and no archive state, and its removals go on as before. An app meeting
a `kept` reason it does not know shows a generic "kept". Nothing the hub answers can start a
script or flip the removal switch: both are set on the computer only.

Managing the worktrees from the app (`sessions_worktrees`, [hub-api.md §8.13](hub-api.md#813-managing-a-computers-worktrees))
adds routes, a runner route, a new optional field on the runner's poll (`manage`, its own
switch) and a new optional field on the poll answer (`worktree_requests`, the requests
waiting). An app shows the worktree list only on a hub that lists the feature; an older hub
answers `404` on the routes. A runner older than 1.14 ignores `worktree_requests`: the hub
reports it as `runner: "needs_update"`, refuses a request with `409 runner_too_old` and the
apps say the computer needs an update. A runner 1.14 on an older hub simply never receives a
request. Nothing the hub answers can name a path, a branch or a command: a request holds an
id the runner gave, and the runner re-checks its own record, its folder and its `manage`
switch (on by default, separate from `cleanup`, which keeps deciding the automatic removal).

A computer's MCP servers and skills (`computers_mcp`, [hub-api.md §8.23](hub-api.md#823-a-computers-mcp-servers-and-skills))
adds routes, a runner route, one new optional field on the runner's poll (`mcp_set`: its own
switch), one on the poll answer (`mcp_requests`) and an optional `mcp` object in a run's `rights`.
An app shows the list and the off switch only on a hub that lists the feature, and a session's
rights page shows the section only when `rights.mcp` is there; an older hub answers `404` on the
routes and an older app ignores the field. A runner older than 1.22 ignores `mcp_requests`: the
hub reports it as `runner: "needs_update"` and refuses a request with `409 runner_too_old`. A
runner 1.22 on an older hub never receives a request. The hub's expected runner version rises to
1.22. Nothing the hub answers can name a command, an address or a path: a request holds an agent
and a name from the last scan, the runner reads only the agents' own files, starts nothing, and
keeps the off list in its own `remote.json`, never in the agents' configuration. A real check of
one server (`POST …/agent-mcp/health`, `probe` and `checked` on the computer's MCP answer) needs
runner 1.23 and its own switch `mcp --health allow` (off by default): an older app ignores the
new fields, an older runner is refused with `409 runner_too_old`.

Several accounts per agent on a computer (`computers_accounts`, [hub-api.md §8.27](hub-api.md#827-several-accounts-per-agent-and-what-the-agents-did))
adds routes, two runner routes, one new field on the poll answer (`account_requests`) and an optional
`account` (an id) on `PUT /sessions/usage` and on each machine of `GET /sessions/usage`. An app shows the
accounts only on a hub that lists the feature; an older hub answers `404`, and an older app ignores
the new fields. A runner older than 1.23 ignores `account_requests`: the hub reports it as
`runner: "needs_update"` and refuses a request with `409 runner_too_old`. A runner 1.23 on an older hub
never receives a request, and an older hub ignores the `account` it is sent. The hub's expected runner
version rises to 1.23. A computer with one account behaves exactly as before. Nothing the hub
answers can name a path, an email or a token: a request holds an agent and an id the runner declared,
and the runner checks it again. The agents' stats (`sessions_stats`, `GET /sessions/stats`) add one
route and nothing to upload.

A computer's agent programs (`computers_clis`, [hub-api.md §8.18](hub-api.md#818-a-computers-agent-programs))
adds routes, a runner route, two new optional fields on the runner's poll (`cli_update`,
`cli_auto`: its own switches) and a new optional field on the poll answer (`cli_requests`). An
app shows the agents, the checks and the log only on a hub that lists the feature; an older
hub answers `404` on the routes. A runner older than 1.15 ignores `cli_requests`: the hub
reports it as `runner: "needs_update"` and refuses a request with `409 runner_too_old`. A
runner 1.15 on an older hub simply never receives a request. The hub's expected runner version
rises to 1.15. Nothing the hub answers can name a command or a path: a request holds an agent
id, the runner runs only its own fixed commands with no shell, tells the hub signed in or not
as yes or no, and updates only with its own switch `clis allow` on (off by default) and for a
request the hub took from a trusted device.

A repository's setup file, sparse presets and per-folder variables (runner 1.16, `repo_setup`
in an agent's `supports`) add only optional fields: `repos[].sparse` on the runner's poll,
`base.sparse` on a start (alone, or with a `kind`), `rights.setup` on the `started` event and
in `GET /sessions/{id}/rights`. An older hub drops the fields it does not know; a runner older
than 1.16 never says `repo_setup`, so the hub refuses a preset for it with `422
agent_unsupported` and the apps show no preset picker; an older app ignores `sparse` and
`setup`. The hub's expected runner version rises to 1.16. Nothing the hub answers can name a
command, a path or a variable: it carries a preset's name, the runner checks it against the
file approved on the computer, and only names and a status come back.

A session's dev servers (`sessions_dev_servers`, [hub-api.md §8.15](hub-api.md#815-a-sessions-dev-servers))
adds routes, two runner routes, two optional fields on the runner's poll (`dev_servers`, its own
switch, and `dev_host`) and one on the poll answer (`dev_server_requests`). An app shows a
session's servers only on a hub that lists the feature; an older hub answers `404`. A runner
older than 1.18 ignores `dev_server_requests` and never reports: the hub shows nothing and
refuses a stop with `409 runner_too_old`. A runner 1.18 on an older hub gets no request. The
hub's expected runner version rises to 1.18. Nothing the hub answers names a process or a
path: a stop holds a session id and a port, the runner looks the process up again and ends it
only when it still belongs to that session's folder and its own switch `ports allow` (off by
default) is on. No preview goes through the hub: an app opens the address the user set on the
computer.

Commit, push and open a pull request from a session (`sessions_git`,
[hub-api.md §8.19](hub-api.md#819-commit-push-and-open-a-pull-request-from-a-session)) adds
routes, one runner route, one optional field on the runner's poll (`git_writes`, its own switch)
and one on the poll answer (`git_requests`). An app offers it only on a hub that lists the
feature; an older hub answers `404`. A runner older than 1.21 ignores `git_requests`: the hub
refuses with `409 runner_too_old`. The hub's expected runner version rises to 1.21. A write
holds a session id and what the user read (a message, a fingerprint, a head commit), never a
path, a branch or a command; the computer's own switch `git on` is off by default.
Drafted texts (`POST …/git/draft`, `GET …/git/fix-draft`, a `draft` request kind and `scope`)
need runner 1.23: an older runner makes the hub answer `409 runner_too_old` and an app hides
"Draft from the changes"; a hub without a model answers `503 no_model`.
A terminal in a session's folder (`sessions_terminal`, [hub-api.md §8.22](hub-api.md#822-a-terminal-in-a-sessions-folder))
adds routes, two runner routes, one optional field on the runner's poll (`terminal`, its own
switch), one on the poll answer (`terminal_requests`), a `terminal` field on each computer of
`GET /sessions/remote` and a `terminal` block on `GET /sessions/{id}/rights`. An app offers a
terminal only on a hub that lists the feature; an older hub answers `404`. A runner older than
1.22 never says `terminal`, so the hub refuses to open one for it (`409 terminal_off`,
`runner_too_old`) and ignores `terminal_requests`; a runner 1.22 on an older hub gets no
request. The hub's expected runner version rises to 1.22. Nothing the hub sends names a
command, a path or a program: a request holds a session id and a size, and the runner runs
the user's own shell in the folder it already knows for that session, only with its own
switch `terminal on` (off by default) and never on Windows.

A session's queue under the user's hand (`sessions_queue`, [hub-api.md §8.17](hub-api.md#817-a-sessions-queue-under-the-users-hand))
adds routes, an optional `pausable` field on a send, four optional fields on a command
(`editable`, `paused`, `retryable`, `cut_off`), an optional `cut_off` on the runner's `done`
event, `task_stops` on the runner's poll answer and `stop_task` among an agent's `supports`. An
app shows the queue's controls only on a hub that lists the feature, and sends `pausable` only
there; an older hub answers `404` on the routes and ignores `pausable`. A message from an app
that does not say `pausable` is never held back by a failure, so an older app behaves as
before. A runner older than 1.19 never says `stop_task` (the hub refuses `409 unsupported`),
never tells `cut_off` and ignores `task_stops`; a runner 1.19 on an older hub never receives
one. The hub's expected runner version rises to 1.19. Editing, reordering, merging, Retry and
Stop take the trust sending takes; none of them queues a message that was not sent.

Payments (`payments`, hub-api.md §45) add the `/payments` routes, the `"payment"` name in
`cards` and the `{"cvc", "code"}` proof of a payment's card: an older app, web or Apple, sends none of them and is
only told, in the chat, to open an app that draws the card; an older server lists no
`payments`, so a newer app shows none of it. The first web app that drew the card sent
`{"cvc"}` alone: the server now refuses it (`422`) and that app is reloaded; nothing is
paid meanwhile. `reenter` in `GET /payments` is new and optional.

The user's proof on a card (`proof_cards`, hub-api.md §2.12 and §20.5) adds the `/proof`
routes, `POST /chat/proposals/proof`, an optional `cards` on a message, a choice and an
approval, an optional `proof` on an approved item, and `proof` and the status `replaced` on a
card's item. An app sends `cards` only to a hub that lists the feature; one that does not send
it is asked for the code in the chat, as before. An older app that meets such a card (another
device asked for it) gets `409 proof_required` when it approves, and nothing runs.

Emoji reactions in the chat (`chat_reactions`, hub-api.md §20.9) add a route, `reaction` on a
message and an optional `reactions` on a message sent. An app offers the emojis and sends
`reactions` only on a hub that lists the feature. An older app ignores `reaction`; since it
does not say it shows them, an answer that is only a reaction reaches it as a message holding
the emoji.

The screen a chat message is written from (`chat_context`, hub-api.md §20.10) adds an optional
`context` on a message sent. An app sends it only to a hub that lists the feature; on an older
hub the floating face still opens the chat over the page, and the message goes without it. An
older app sends none and is answered as before.

Taking a session over from a terminal (`sessions_take_over`, hub-api.md §8.17) adds an optional
`take_over` on a send, the route `send-now`, a `take_over` field on a command and the `held`
values `terminal_busy` and `terminal_stays`. A send that does not say `take_over` waits for the
terminal as before, so an older app never closes one. A runner older than 1.20 never says it
supports it: the hub then drops the field (`409 unsupported` on `send-now`). A runner 1.20
reports the new `held` values only for a command that carries `take_over`, which an older hub
never sends. An older app shows those two values as a plain "waiting". The hub's expected runner
version rises to 1.20.

A session's own status (`sessions_status`, hub-api.md §8.20) adds a route and three summary
fields (`status_line`, `phase`, `status_at`); an older hub sends none and the apps show nothing.
Connected tools (`mcp_server`, [hub-api.md §39](hub-api.md#39-connected-tools-an-mcp-server)) are
new routes, a row kind (`tool`) sent to an app that asks for `needs_you=1`, and a push kind
(`tool.request`) with its category. An app that does not know them skips the row and shows the
push as its text; the request then waits for another app, or expires with nothing sent. A push
relay older than this release refuses the kind, so that push is lost and the row still shows. An
older hub lists no `mcp_server` and the apps show no screen.
Signing a tool in with a code (`mcp_sign_in`, [hub-api.md §39.3](hub-api.md#393-signing-in-with-oauth))
and the notes tools save (`mcp_notes`, §39.4) are new routes, a scope (`notes_save`) and a call's
outcome (`saved`). An older app shows those two by their own name, and can tick the scope; it has no
button to open the sign-in, so no tool can ask. On an older hub the routes answer `404` and the
apps show neither.
A tool that reads the notes (`mcp_notes_read`, §39.5) is a scope (`notes_read`), shown by its own
name in an older app, which can tick it. Notes brought together (`kb_merge_notes`,
[hub-api.md §14.9](hub-api.md#149-get-kbmerges-post-kbmergesidundo)) are new routes: an older app
shows no list of them, and an older hub lists no such feature, so the apps show nothing.
A session's files (`sessions_files`, [hub-api.md §8.21](hub-api.md#821-a-sessions-files)) adds
three app routes, one runner route, two optional fields on the runner's poll (`files` and
`files_upload`, its own switches) and one on the poll answer (`file_requests`). An app shows a
session's files only on a hub that lists the feature; an older hub answers `404`. A runner older
than 1.22 ignores `file_requests` and never answers: the hub refuses with `409 runner_too_old`.
The hub's expected runner version rises to 1.22. Nothing is stored on the hub and no path or
command is ever sent to be run: a request names a session and a relative path, the runner checks
it against its own folders, never reads a `.env`-like or key file, a link or an ignored file, and
adds a file only with its second switch (`files --upload allow`, off by default), never over an
existing one.

Rewinding a session to a message and forking it (`sessions_rewind`,
[hub-api.md §8.25](hub-api.md#825-rewind-to-a-message-and-fork-a-session)) adds four app routes,
one runner route, a `fork` field on a start command, a `uuid` on the user messages of
`GET /sessions/{id}/messages`, a `rewind` flag in an agent's `supports`, two poll fields
(`rewind`, `rewind_files`) and `rewind_requests` on the poll answer. An older hub lists no
feature and the apps show no action; an agent or a runner older than 1.23 reports no `rewind`
support, and the routes refuse in words (`409 agent_unsupported`, `409 runner_too_old`). An
older app ignores the new fields. The hub's expected runner version rises to 1.23. The runner
never trusts the hub for what it writes: files only after a list the user saw and that still
holds, only with its own second switch (`rewind --files allow`, off by default), a copy of the
current files kept first, nothing while the session works, and no fork of code that may come
from a fork.

The message box's menus (`sessions_slash` and `sessions_saved_prompts`,
[hub-api.md §8.26](hub-api.md#826-the-message-box--files--commands-and-skills-saved-prompts)) add
one app route for a session's commands and skills, two for saved prompts, a `slash` flag in an
agent's `supports` and a `commands` kind on the request channel of §8.23, which also gains the
`not_allowed` code. An older hub lists neither feature and the apps show no `/` menu and no saved
prompts; a runner older than 1.23 reports no `slash` support and the route answers `409
runner_too_old`, which the apps say in words. `@` reuses the files routes of §8.21 and needs
nothing new. An older app ignores the new fields and the two new features. The runner reads
names and one line of description only, from folders the computer offers to the app, and the hub
cleans and redacts them again.

Automations (`automations`, [hub-api.md §34](hub-api.md#34-automations)) are new routes only,
off by default (`HUB_AUTOMATIONS`): an app shows its Automations screen where the name is
listed, and an older app never calls them. A session an automation starts is an ordinary
`start` command of the queue (§8.4), so an older runner runs it as it runs the app's own,
and an older app lists it in the Sessions screens as any other. A job it starts is an
ordinary job. Turned off from the app, the routes answer `404` and nothing runs; turned on
again, the automations come back as they were (paused or on).

The short line of an action that waits (`short`, [hub-api.md
§20.5](hub-api.md#205-what-waits-for-the-users-go)) is one optional field on a card's item and
on a proposal; `summary` stays the exact line. An older app skips it and shows the exact line,
as before; a newer app on an older hub finds none and does the same. It is made when it is
read and never saved, so an older server started on the same folder reads what waits as
before.

The pictures and videos of notes ([hub-api.md §14.7](hub-api.md#147-get-kbnotesidmedian)) are
one optional field, `media`, on a node of the graph, on a note and on a search hit, and one new
route, called only for an entry a note lists. An older app skips the field and shows the note's
text, which describes the picture; a newer app on an older hub, or a hub whose kb is older,
finds no `media` and shows no picture, no mark and no filter.

The limits of the notes from the coding sessions and a run asked for now
([hub-api.md §14.8](hub-api.md#148-get-kbsession-notes-put-kbsession-notes-post-kbsession-notesrun))
are two optional fields, `limits` and `running`, an optional `limits` in the `PUT`, and one new
route. An older app skips the fields and changes no limit; a newer app on an older hub finds
neither and shows no limit and no "Read now". An older server started on the same state file
ignores the limits kept there.

Settings that an app can now change keep working from `.env` both ways too. The accounts
(feature `accounts`, [accounts.md](accounts.md)) are the first: `.env`'s mailboxes,
calendars and contacts are copied into `DATA_DIR/accounts.json` at each start and never
rewritten in `.env`, so an older server started on the same folder still reads `.env` alone
(the accounts added in the app are then left out, not lost), and an app that does not find
`accounts` in `GET /about` shows no Accounts screen. A mailbox's send switch in Accounts is
the one of the sending screen (`mail_send`, `DATA_DIR/mail-send.json`): an app with only
one of the two screens sets the same switch.

## How it is checked

- **The server against every past release:** each release leaves the API it served in
  `tests/compat/api-<version>.json` (`scripts/api_snapshot.py`: every route under `/hub/v1`
  and `/v1`, and the fields of the answers it read with a paired app). `tests/test_api_compat.py`
  replays every snapshot against the code as it is now and fails for a route or a field gone
  without its two releases of deprecation.
- **The apps against an older server:** the web app reads a 1.3.0 server's `/about`
  (`web/lineup/src/test/responses/about-1.3.0.json`) in `src/shared/compat.test.tsx`, and a
  newer one with fields it does not know; the native app does the same in
  `HubFeatureTests` (HubKit).
- **A release tag:** `scripts/release_check.py` runs before the images are published
  (`.github/workflows/images.yml`) and refuses a tag whose version the code does not name,
  whose API snapshot is missing, or whose notes for users are missing or not ready.

## Making a release

Merges are batched into releases; a server that updates itself only ever follows a release
tag, never a merge ([updates.md](updates.md)). So a release is worth the restart it asks of
every server: a few features or fixes together, not each merge.

1. A pull request named `chore(release): x.y.z` raises `__version__` in
   `src/lineup_agent/__init__.py`, `version` in `pyproject.toml` and `MARKETING_VERSION` in
   `apple/Config/Base.xcconfig` (the apps carry the server's number), adds the API snapshot
   (`python scripts/api_snapshot.py --version x.y.z`) and the notes users read
   (`python3 scripts/release_notes.py draft x.y.z`, then rewritten by a person: three to six
   plain lines in English, French, Spanish and Simplified Chinese, the `"draft"` mark
   removed; `python3 scripts/release_notes.py check` says what is still wrong).
2. Once it is merged, tag that commit `vx.y.z` and push the tag. The images workflow checks
   it (`scripts/release_check.py`), publishes the images, then the GitHub release with its
   notes: servers see the release only once its images are there.
3. A major version (2.0.0) is for a change an older app or an older setup cannot follow
   (a setting that must be added by hand): say what to do in the release.
