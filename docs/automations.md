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
  optional branch whose worktree it runs in, and the mode: ask before acting, accept edits,
  plan first), queued exactly as the app's own "New session" is
  ([sessions.md](sessions.md#from-the-app)); or a coding job on a GitHub repository followed
  with coding jobs allowed ([jobs.md](jobs.md)).
- **When.** A schedule, as a cron line in the server's time zone (`0 3 * * *` every night
  at 03:00, `30 8 * * mon-fri` on weekdays; the app offers the common ones), at most six
  times an hour. A check failing on a pull request or a workflow run failing, on a
  repository followed for its CI, optionally one check by name. A label landing on an issue
  of a repository followed for its issues. A call of the automation's own webhook.

## How it runs

- **The schedules use the assistant's own scheduler**: the task runner that runs your
  scheduled tasks ([tasks.md](tasks.md)) checks the automations each minute, before its
  tasks. No other scheduler runs; with no tasks set up, it runs for the automations alone. A
  time missed by up to 15 minutes (a restart) still runs; one missed longer waits for its
  next time. A schedule whose last run is still waiting or running skips that time.
- **The events come from what the hub already reads**: the dev activity's copy of
  pr-watch's files, which the server's GitHub poll (and GitHub's webhook, when set) keeps
  fresh ([dev-activity.md](dev-activity.md)), and GitHub's webhook for a label at once.
- **The targets are the existing ones**: the session queue of the app (both switches of the
  computer must be on, its runner paired; its permission prompts come to the app and are
  denied after 30 minutes unanswered), or `JobRunner`, whose report reaches you as any job's
  does.
- **What came of it**: each run shows when, why (schedule, event, webhook, by hand), the
  event's facts, and where its target stands (queued, running, done, failed...), with its
  session or its pull request. The last 20 runs of each automation are kept.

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
  spelling) and a branch. An issue's or a pull request's text, a comment, a log or a
  webhook's body are never read.
- **Event runs are tainted**, as a request that read others' content is: a session runs in
  "ask before acting" even when the automation says "accept edits", so whatever Claude Code
  does not already allow on that computer asks you in the app. A job's request is written by
  the code from your prompt and those facts, as the security watch's upgrades are
  ([jobs.md](jobs.md#tasks-allowed-to-start-jobs)); the coder works in its container,
  bounded by its GitHub token, as for every job.
- **Once per event, a few an hour.** Each automation runs once per event (a failing check's
  run, a workflow run, an issue and its label, a webhook's event id, a schedule's minute;
  remembered 30 days), and at most six times an hour whatever starts it.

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

- Other events (a pull request opened, a push, a review): only the three triggers above.
- A run's result read back into the automation (it never decides what runs next).
- GitLab and Azure DevOps events: the check and label triggers read GitHub only.
