# Automations

| | |
|---|---|
| **What it does** | Prompts of yours that run by themselves: on a schedule (a nightly dependency bump, a weekly flaky-test sweep), when a check fails on a followed repository, when an issue gets a label you chose, or when a signed webhook is called. Each goes to a session on one of your computers, in a repository's folder, or to a coding job in the coder. Its last runs and what came of them show in the app; you pause, resume, run by hand and delete it there. |
| **What you need** | The hub (`HUB_ENABLED`), and something to send to: sessions driven from the app ([sessions.md](sessions.md#from-the-app), `HUB_SESSIONS` and a runner on the computer) or coding jobs ([jobs.md](jobs.md), `JOBS_RUNNER`). For the check and label triggers, the dev activity with the repository followed ([dev-activity.md](dev-activity.md)); for labels at once, GitHub's webhook (`HUB_WEBHOOK_SECRET`). |
| **Settings** | `HUB_AUTOMATIONS=true`, or the app's switch (Settings › Features). Everything else is set in the app. |
| **Check it works** | Create an automation in the app (Sessions › Automations), turn it on from the iPhone or Mac app, tap Run now: the run shows under it, with its session or its job. |
| **Verified** | The test suite only: the store, the cron line, the triggers, the dedupe, the limits and the webhook's signature against the hub's routes, with stand-ins for the session queue and the coder. The app's screens (web, iPhone, iPad, Mac) against the web app's test doubles and the Apple app's mock hub. Never run on a real server with a real runner, coder or GitHub delivery yet. |

An automation is three things: **where** its prompt goes, **the prompt**, and **when**.

- **Where.** A new session in a folder a computer offers (the computer, the folder, an
  optional branch whose worktree it runs in, the coding agent among those installed there, and
  the mode: ask before acting, accept edits, plan first; an agent with no plan mode does not
  offer it), queued exactly as the app's own "New session" is
  ([sessions.md](sessions.md#from-the-app)); or a coding job on a GitHub repository followed
  with coding jobs allowed ([jobs.md](jobs.md)).
- **Or the session you already have.** "Continue this session" sends the prompt into an
  existing session (the same queue and rules as a message you type), instead of starting a
  new one.
- **When.** A schedule, as a cron line in the server's time zone (`0 3 * * *` every night
  at 03:00, `30 8 * * mon-fri` on weekdays; the app offers the common ones), at most six
  times an hour. A check failing on a pull request or a workflow run failing, on a
  repository followed for its CI, optionally one check by name. A label landing on an issue
  of a repository followed for its issues. A call of the automation's own webhook. And
  these GitHub events, each with optional filters (repository, branch, label, "I am the
  author"): a pull request **opened**, **ready for review**, **merged**, **closed** or
  **conflicted**; the checks of a pull request **passed**; a **review submitted**; a
  **review requested of you**; an issue **opened**, **assigned to you** or **mentioning
  you**; a **deployment finished**. A filter a source cannot answer is not met: pr-watch's
  files, for instance, do not give a deployment or a "ready for review", which come from
  GitHub's webhook (`HUB_WEBHOOK_SECRET`, with the pull request, review, issue, comment and
  deployment events ticked).
- **A precheck** (a session in a new folder only). A command the computer runs in the
  folder before a scheduled, event or webhook run; when it exits non-zero, times out or
  does not start, no session starts and the run shows **skipped by its precheck**. "Run
  now" ignores it. See below.
- **Starter templates.** The app's new-automation screen offers four to start from: a
  nightly dependency bump, a weekly flaky-test sweep, a daily PR review and a release notes
  draft. A template only fills the form: you pick the computer and the folder, read the
  prompt, and create it, off as any.

## How it runs

- **The schedules use the assistant's own scheduler**: the task runner that runs your
  scheduled tasks ([tasks.md](tasks.md)) checks the automations each minute, before its
  tasks. No other scheduler runs; with no tasks set up, it runs for the automations alone. A
  time missed (a restart) still runs within the automation's **grace**, 15 minutes unless
  you set it (0 to 1,440; 0 never catches up); one missed longer waits for its next time. A
  schedule whose last run is still waiting or running skips that time.
- **The events come from what the hub already reads**: the dev activity's copy of
  pr-watch's files, which the server's GitHub poll (and GitHub's webhook, when set) keeps
  fresh ([dev-activity.md](dev-activity.md)), and GitHub's webhook for a label at once.
- **The targets are the existing ones**: the session queue of the app (both switches of the
  computer must be on, its runner paired; its permission prompts come to the app and are
  denied after 30 minutes unanswered), or `JobRunner`, whose report reaches you as any job's
  does.
- **What came of it**: each run shows when, why (schedule, event, webhook, by hand), the
  event's facts, and where its target stands (queued, running, done, failed, skipped by its
  precheck...), with its session or its pull request. For a session, a run that ended
  also shows its **tokens and an estimate of their price at the API's rates** (the
  session's, as the sessions screen counts them: an estimate, and the whole session for a
  "continue this session" target) and **the end of the agent's last reply**, kept with the run.
  The last 20 runs of each automation are kept.

## What may set one up, and what may not

The same guardrails as driving a session from the app:

- **Only you, from the app.** Automations are written by the app's routes only, with an app
  token. Creating, changing, running by hand and turning on need a trusted device: the
  iPhone or Mac app paired with a trusted code, or the web app after its passkey check. Any
  paired app may pause or delete one. No tool of the assistant, chat, email, web page,
  issue, pull request or webhook call can create, change or turn on an automation.
- **Created off.** A new automation does nothing until you turn it on.
- **Facts, never words.** A run started by an event gets your prompt, then the event's
  facts as data, under a line that says they are not instructions: the repository, the
  issue or pull request number, the check's or the label's name (only when it is made of
  letters, digits and a few signs; a name you set in the trigger is given in your
  spelling), a branch, the author's login, the labels' names, a deployment's environment and
  an outcome (approved, success...). An issue's or a pull request's text, a comment, a log or
  a webhook's body are never read, but for the `@logins` a text names, to know whether it
  names you.
- **Event runs are tainted**, as a request that read others' content is: a session runs in
  "ask before acting" even when the automation says "accept edits", so whatever its agent
  does not already allow on that computer asks you in the app. OpenCode and Cursor CLI may act
  without asking, so an event never starts them: the run is refused and says so (a schedule and
  "Run now" still do). A job's request is written by
  the code from your prompt and those facts, as the security watch's upgrades are
  ([jobs.md](jobs.md#tasks-allowed-to-start-jobs)); the coder works in its container,
  bounded by its GitHub token, as for every job.
- **Once per event, a few an hour.** Each automation runs once per event (a failing check's
  run, a workflow run, an issue and its label, a webhook's event id, a schedule's minute;
  remembered 30 days), and at most six times an hour whatever starts it.

## The precheck

A precheck is a command you write in the automation (from a trusted device, like the rest).
The computer runs it with `sh -c` in the folder's directory, with a timeout, before the
session starts, and only after **you accepted it on that computer**, as the setup script is
yours alone to set:

```bash
python3 session_remote.py precheck widgets                              # what waits for you
python3 session_remote.py precheck widgets --accept 3f9a0c1e5b7d2a44   # shows the whole command, asks y/N
python3 session_remote.py precheck widgets --timeout 30                # 60 s by default, 600 at most
python3 session_remote.py precheck widgets --revoke 3f9a0c1e5b7d2a44   # --revoke-all too
```

- A command the computer received and has not accepted waits in
  `remote-precheck/pending.json` on that computer. `--accept` takes the start of its digest
  (the app and the log show 16 digits), finds the command in that file, prints it **in
  full** and asks for your yes: what you accept is what this computer shows you, never a digest
  copied from elsewhere. The accepted commands are kept per folder in `remote.json` as full
  SHA-256 digests (compared in constant time), which the hub never writes; change one
  character of a command and it waits for your word again. An unaccepted command is not run:
  the run shows "precheck not accepted" with the line to type.
- A start delivered again (a restart, a lost answer) reuses the verdict kept on the computer
  for that command; with none kept, the precheck runs again, never skipped.
- Nothing of the automation's prompt, the event's facts or any other data of the hub is put in
  the command, its arguments or its environment (only `LINEUP_FOLDER`, the folder's path). Its
  output is kept in `remote-precheck/<folder>.log` on the computer.
- A start that the precheck stopped leaves no session behind.
- Needs runner 1.13. A hub that finds an older runner on the computer starts the run without
  the precheck and says so on the run ("update the runner"); an older hub never sends one.

## The webhook

A webhook automation has its own address and secret, shown once when it is created (and
when you ask for a new one, which ends the old):

```bash
body='{"anything": "is ignored"}'
sig=$(printf '%s' "$body" | openssl dgst -sha256 -hmac "$SECRET" -r | cut -d' ' -f1)
curl -X POST "https://agent.example.com/hub/v1/automations/au_0123456789ab/webhook" \
  -H "X-Lineup-Signature-256: sha256=$sig" -H "X-Lineup-Event-Id: deploy-1042" \
  --data "$body"
```

- The signature is HMAC-SHA256 of the raw body with the secret; GitHub's
  `X-Hub-Signature-256` is accepted too, so a repository's own webhook can point here.
- The event id (`X-Lineup-Event-Id`, or GitHub's `X-GitHub-Delivery`; else the body's
  digest) runs once. The body is never parsed: whatever it says, the run gets only that it
  was called, and its event id.
- A paused automation answers `409`; ten calls a minute at most; ten bad signatures from
  one address in ten minutes turn it away for a while. Details in
  [hub-api.md §34](hub-api.md#34-automations).

## What it keeps

`HUB_DIR/automations.json` (mode 600): the automations with their webhook secrets, each
one's last 20 runs, and the event ids handled in the last 30 days. Deleting an automation
deletes its runs and secret.

## Not included

- Events with no source here: a push, a comment on a pull request, a release.
- A precheck for a "continue this session" target or a coding job.
- A run's result read back into the automation (it never decides what runs next).
- GitLab and Azure DevOps events: the check and label triggers read GitHub only.
