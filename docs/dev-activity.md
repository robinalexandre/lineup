# Dev activity

| | |
|---|---|
| **What it does** | Your pull requests, review requests, pipeline runs and followed issues in the Lineup app, from the repositories you choose on GitHub, GitLab and Azure DevOps, with what each waits for: read, acknowledge, park, stop watching, track a review request; if you allow it, approve, merge and re-run on GitHub. Push notifications when a PR needs you, gets a comment, is ready to merge or ends, a review is asked of you, a run fails or an issue moves. |
| **What you need** | The hub for the Lineup app ([hub.md](hub.md)): `HUB_ENABLED=true` and `PUBLIC_URL`. A notes repository (`NOTES_REPO`, `GITHUB_TOKEN`) that the pr-watch skill of [claude-code-kit](https://github.com/robinalexandre/claude-code-kit) syncs its `pr-watch/` folder to from your computers. |
| **Settings** | `HUB_DEV=true`; `HUB_GITHUB_ACTIONS`, `HUB_GITHUB_POLL_SECONDS`, `HUB_GITHUB_RESYNC_SECONDS`, `HUB_WEBHOOK_SECRET`; for signing in from the app, `GITHUB_OAUTH_CLIENT_ID`, `GITLAB_OAUTH_CLIENT_ID`, `DEV_OAUTH_CLIENTS`; `DEV_PROVIDER_POLL_SECONDS`, `DEV_LOCAL_HOSTS`. Whether dev items are Pro is the rule set's kinds `pr`, `review`, `build`, `issue` (`HUB_PRO_KINDS`, or the app's settings). All of them: [settings.md](settings.md#dev-activity). |
| **Check it works** | `GET /hub/v1/about` lists `dev` in `features` and says `api_level` 4 or more. Open Lineup's dev pane: your tracked PRs show, and `sources.github.refreshed_by` reads `assistant` within three minutes of the start. Settings > Followed repositories lists your accounts. |
| **Verified** | The test suite only, against recorded answers of GitHub, GitLab and Azure DevOps and copies of the notes repository. The GitHub part is ported from a private deployment where it runs every day; the GitLab and Azure DevOps reads and the device sign-in were never run against the real services. |

The hub reads pr-watch's files from its copy of the notes repository
([hub-api.md](hub-api.md#7-dev-activity-prs-review-requests-runs-issues)), applies
pr-watch's rules itself, and writes back the same files the pr-watch script writes, so
every computer sees what you did in the app at its next sync.

## Followed repositories

You choose, in the Lineup app, which repositories the dev activity follows, on which
provider, and for what. Settings > Followed repositories (also at the top of the dev pane),
and once on the app's first run: "Do you code? Follow your repositories", which you can skip.

- **Accounts.** One per provider and host: GitHub (github.com or a GitHub Enterprise
  Server), GitLab (gitlab.com or self-managed), Azure DevOps (one per organization).
  Bitbucket Cloud and Gitea or Forgejo are planned: each is one more adapter in
  `src/lineup_agent/dev_providers.py`.
- **Signing in, without a secret in a chat.** Where the provider has OAuth's device flow
  (GitHub, GitLab) and the server knows an OAuth application for that host, the app shows a
  short code to type on the provider's own page. Otherwise you paste a personal access
  token in the app's form: it is sent once to your server, kept there in
  `HUB_DIR/dev-tokens.json` (readable by the agent only), checked with the host, and never
  sent back to any app. Azure DevOps may also stay "through your computers": the server
  then never calls it (below).
- **Only where it should connect.** A self-managed host is a name reached over https, on
  port 443 or 8443. The server checks the addresses it resolves to at every connection and
  never calls itself, the cloud's metadata address or anything link-local. A server on
  your own network needs two things: its name in `DEV_LOCAL_HOSTS` on the server
  (`git.example.com`, or `git.example.com:3443` for another port), and "On my local
  network" ticked for that account in the app.
- **Read-only by default.** A sign-in asks for reading only. Approve, merge and re-run are
  a separate switch per account ("Allow actions"), off by default; with the device flow,
  turning it on asks you to sign in again with the write scopes.
- **What each repository is followed for.** Pull requests (and review requests), CI runs,
  issues, the security watch ([jobs.md](jobs.md#tasks-allowed-to-start-jobs)) and coding
  jobs ([jobs.md](jobs.md)). A new one follows its PRs, runs and issues; the security watch
  and coding jobs are yours to tick.
- **Pause and remove.** A repository or a whole account can be paused: nothing of it is
  asked of the host, shown or pushed, and it comes back as it was when resumed. Removing an
  account removes its token. Turning the whole dev activity off (Settings > Features)
  stops everything: no host is called.
- **Your older setup keeps working.** On the first start with this list, `GITHUB_TOKEN`
  becomes a GitHub account that follows every repository, as before, with actions allowed
  when `HUB_GITHUB_ACTIONS` was on, and each Azure DevOps organization pr-watch names
  becomes an account followed through your computers. The repositories pr-watch already
  shows are listed, ticked. Untick "Follow every repository" to keep only the ones you pick.

### OAuth applications for the device sign-in

Without them the app asks for a token, which works everywhere.

- **GitHub**: create a GitHub App (Settings > Developer settings > GitHub Apps), tick
  "Enable Device Flow", give it read-only permissions (Metadata, Contents, Pull requests,
  Issues, Actions, Checks), install it on your account or organization, and set its client
  id as `GITHUB_OAUTH_CLIENT_ID`. Untick "Expire user authorization tokens": the server
  holds no client secret to renew them. A GitHub App ignores OAuth scopes: it gets exactly
  its permissions. GitHub's classic OAuth apps have no read-only scope for private
  repositories, which is why the app is the better choice; actions then need the app's
  write permissions (Pull requests, Actions) too.
- **GitLab**: create an application (User settings > Applications, or the admin area of a
  self-managed instance), not confidential, scopes `read_api`, `read_user` and `api`
  (the last one is asked only when you allow actions), and set its id as
  `GITLAB_OAUTH_CLIENT_ID`. A self-managed GitLab needs a version with the device flow
  (gitlab.com has it); the app falls back on a token otherwise.
- **Other hosts**: `DEV_OAUTH_CLIENTS=git.example.com=Iv1.abc,gitlab.example.com=1234`.

## What the server does by itself

- **GitHub sync.** Every `HUB_GITHUB_POLL_SECONDS` (180 by default; `0` turns it off), the
  server asks GitHub, with `GITHUB_TOKEN` (or the token of the GitHub account signed in
  from the app), what a computer's `pr_watch.py check` would: every tracked GitHub PR, the
  new open PRs involving you, the review requests, the followed issues and the pipeline
  runs of your repositories, of the followed ones only. The records that changed are
  written in one commit per poll, as the computer `assistant`. Every request is
  conditional, and a rate limit is waited out before asking again.
- **GitLab, and Azure DevOps with a token.** Every `DEV_PROVIDER_POLL_SECONDS` (300), the
  followed repositories' open PRs you opened, the review requests, your pipeline runs and
  (GitLab) the issues assigned to you. They show beside GitHub's; your PRs are records the
  server keeps itself (`HUB_DIR/dev-provider-sync.json`), not in the notes repository.
  A GitLab sign-in, whose tokens last two hours, is renewed before it ends.
- **Shared snapshot.** What the computers' PR panes fetched since their last `check` is in
  pr-watch's snapshot on the `pr-cache` branch; the server reads it at most once a minute,
  when the app asks.
- **Pushes.** A change of `pr-watch/` (a poll, a webhook, a computer's sync, a write from
  the app) is compared with the copy before it, and the news of the followed repositories
  is pushed ([hub-api.md](hub-api.md#113-what-triggers-a-push)). An acknowledgement that
  ends with its day brings the PR back at midnight.
- **The rest of the assistant** reads the same list: the pull requests the briefing and
  the chat list (all of them, or one repository's), the security watch, and the repositories a coding job may run on.

## Webhooks

Optional: they make the app follow GitHub within seconds instead of the poll's minutes.

1. Set `HUB_WEBHOOK_SECRET` to a long random string (`openssl rand -hex 32`) and restart.
2. In each repository (or organization) you want followed, add a webhook: payload URL
   `<PUBLIC_URL>/hub/v1/github/webhook`, content type `application/json`, the same
   secret. Pick the events `Pull requests`, `Pull request reviews`, `Pull request review
   comments`, `Issue comments`, `Issues`, `Check runs`, `Check suites`, `Statuses` and
   `Workflow runs`.
3. On the notes repository, add one with `Pushes` too: the hub then reads the files a
   computer's sync pushed at once, instead of at its next 10-minute read.

GitHub's `ping` answers `204` and a good delivery `202`. Every delivery's signature is
checked over the raw body; a bad one answers `401`, and an address that sends too many is
held back without delaying the deliveries that are signed right
([hub-api.md](hub-api.md#102-webhook)). A repository whose webhook spoke in the last day
is then read on each delivery, and by the poll only every `HUB_GITHUB_RESYNC_SECONDS`.
With the dev activity turned off in the app (Settings > Features), a signed delivery
answers `404` and is not read.

## Host actions

"Allow actions" on the GitHub account (or `HUB_GITHUB_ACTIONS=true` before the account
existed) lets the app approve, merge, re-run a failed check and re-run a pipeline run on
GitHub. Off by default: the token then reads and writes only the notes repository's files.
The token needs to be allowed those actions on the repositories concerned (pull requests
and Actions write access); GitHub's refusal shows in the app as the host's own reason. A
merge is refused unless the PR waits for the merge, whatever the token could bypass, and
names the commit it read so a push in between makes GitHub refuse it. GitLab and Azure
DevOps actions are not built yet: their switch is kept for when they are.

**Merging without waiting.** When GitHub lets you merge a PR that still waits for something (a
check, a review, a rule of the branch you may bypass), its menu shows "Merge without
waiting…". It names what is missing before you confirm, and merges the commit you saw: a push,
or a check that fails in between, and the server refuses. Only a trusted device can do it: the
iPhone or Mac app, or a browser with a passkey. The assistant and the automations never can. A
draft and a PR with conflicts are never merged this way
([hub-api.md §7.4](hub-api.md#74-a-pull-requests-conversation-and-its-actions-github-only)).
Verified against a fake GitHub only.

A GitHub PR also shows its conversation: the comments and review threads as GitHub has them
now. With actions allowed you can reply in a review thread, add a comment to the
conversation or to a line of its files, add a reaction, mark it ready for review or back to
draft, and close or reopen it. Each is one tap, with a confirmation for the ones that change
the PR's state, and carries the head commit the app showed: a push in between and the server
refuses, nothing done ([hub-api.md §7.4](hub-api.md#74-a-pull-requests-conversation-and-its-actions-github-only)).
GitHub only: Azure DevOps and GitLab PRs show none of these. Verified against recorded
GitHub answers only; the GraphQL calls for ready and draft were never run against GitHub
from here.

**Reviewers, title and description, failed jobs.** On an open GitHub PR the menu also asks
people to review it (their GitHub logins) and stops asking the ones already asked, and edits
the PR's title and description. Same rules: the head commit shown goes with it, a push in
between refuses, GitHub's own refusal is shown as is. The description is edited as GitHub has
it: when it is too long or looks like it holds a key, it is left alone and edited on GitHub.
On a failed GitHub Actions run, "Re-run failed jobs" runs again only what failed, where the
run's "Re-run" runs it all
([hub-api.md §7.3 and §7.4](hub-api.md#74-a-pull-requests-conversation-and-its-actions-github-only)).
Verified against recorded GitHub answers only; never run against GitHub from here.

**Files viewed, merge queue, stacked PRs, threads resolved after a push.** In a GitHub PR's
files, each file has a "Viewed" box that is GitHub's own state (your token's user), so it
follows you to GitHub's page and back. Where the repository has a merge queue for the PR's
base branch, the menu adds the PR to it (or takes it out) after a confirmation, as GitHub's
own button does; elsewhere nothing is offered. A PR shows the stack it is in (the PR its base
branch belongs to, and the PRs based on its own branch; a merged or closed base, a fork of
two PRs on one branch and a loop of branches are said, and a long stack is cut), and "Open a
PR on top" opens a PR whose base is this PR's branch. On a review thread you can opt in to
"Resolve after the next push": once the PR's head is another commit than the one you saw, the
hub resolves that thread on GitHub, once, and never one you did not opt in for; a thread
someone answers meanwhile stays open. The choice is kept in the hub's folder, so it survives a
restart, and waits while host actions are off. The hub cannot tell that the new commit comes
from the session: any new head commit counts. All four carry the head commit shown, as above
([hub-api.md §7.4](hub-api.md#74-a-pull-requests-conversation-and-its-actions-github-only)).
Verified against a fake GitHub only; the GraphQL calls (viewed, merge queue, review threads)
were never run against GitHub from here.

**Deployments waiting for you.** A GitHub Actions run deploying to a protected environment
waits for one of the reviewers the environment names. Lineup lists those runs in the
repositories you follow for CI, with what they deploy (workflow, branch, commit), and, when
GitHub says you are one of the reviewers, lets you approve or reject them with a comment,
after a confirmation; the run's head commit goes with it, so a push in between is refused.
Others' runs show who may review them. With pushes on, a deployment you may review is pushed
once ([hub-api.md §7.5](hub-api.md#75-deployments-waiting-for-a-review-github-only)). GitHub
only; verified against recorded GitHub answers only.

**Runs to approve.** GitHub holds the workflows of an outside contributor's PR until someone who
can write to the repository approves them. Lineup lists those runs above the pipelines, on the
PR and on the run's own page; "Approve and run" lets them start, after a confirmation that names
the PR and its commit. It runs that PR's code in your GitHub Actions: read its changes first,
above all to the workflows. A push in between is refused, and no push notification is sent for
these runs. GitHub only; verified against a fake GitHub only.

## Related items

A pull request, a CI run and an issue show what they are related to, in a "Related" section of
their page. One tap opens an item the app lists on its own page; another opens it on GitHub,
GitLab or Azure DevOps. An item the app does not list (an issue of another repository, a PR
nobody follows) opens on its host.

- **A CI run**: its pull request, with its number, title and state. A run with no PR (on the
  default branch, a tag, started by hand) shows its branch or tag.
- **A pull request**: the issues it closes or mentions (`Closes #12`, `acme/api#3`, an issue's
  link; on Azure DevOps `#12` is a work item), its latest runs, and the deployment waiting for
  a review on its branch.
- **An issue**: the pull requests that close or mention it, open ones first, with their state.

Nothing is asked of a host when you open a page: the server builds the links from what it
already read: a PR's description, a run's branch (and a `refs/pull/12` or
`refs/merge-requests/12` ref), and the PRs GitHub names on a run. On GitHub, a followed
issue's timeline is read too, once each time the issue changes, for the PRs that mention it.
GitLab issues get their merge requests from the descriptions of the merge requests the server
reads; GitLab's own "related merge requests" and a GitHub project board's status are not read.
Verified against recorded GitHub, GitLab and Azure DevOps answers only
([hub-api.md §7.1](hub-api.md#71-read), `related`).

## The sessions working on a PR

With coding sessions on too ([sessions.md](sessions.md#a-session-and-its-pull-requests)),
each PR lists the Claude Code sessions working on it: those that linked it, and those that
were on its branch in a folder of that repository. A session that opened two PRs shows on
both.

## Sending a failure to the PR's session

With coding sessions driven from the app ([sessions.md](sessions.md#from-the-app)), a
failed check, a review comment and a conflict with the base branch show "Send to the
session" on the PR, and a failed run on the Pipelines screen; the PR's and the run's
pushes carry it too. The server writes the message from what the PR already shows: the
failed job and its log's tail (redacted, capped), the comment with its file and lines, the
base branch. It picks the newest session of that branch and repository on a computer turned
on for it, or offers to start one there. You read the message, may change it, and send it:
nothing goes to a session without your tap, and the hosts are asked nothing more than the
check's log and the comment's lines, once
([hub-api.md §8.5](hub-api.md#85-a-pull-requests-or-a-runs-news-sent-to-its-session)).

## A GitHub PR's files, and a question about a change

A GitHub PR shows "Files changed": each file's diff at the PR's head commit, read on GitHub
with the server's token when you open it (no poll reads them; the first 300 files, capped
lines). On any hunk, "Explain" and "Ask…" prepare a message for the PR's session: the file,
the lines, the code (redacted, as data) and your question, telling it to answer only. It is
sent in plan mode, where Claude Code reads and answers but changes no file, and only on your
tap; its answer comes back in the session's transcript. A push between reading the files and
asking is refused: read the files again. Azure DevOps and GitLab PRs have no files view
([hub-api.md §7.1](hub-api.md#71-read)). Verified against recorded GitHub answers only.

## Review notes pinned on the diff

On "Files changed", select a line or a range of lines (up to 40) and add a note: what
should change there, in your words. Notes stay pinned on the diff and are kept on the
server per PR, so your phone, Mac and browser show the same. After a push a note follows
its lines; when they changed or left the diff it is marked outdated and shown with the code
it was written on. "Send notes…" puts every unresolved note in one message for the PR's
session (or a new one on its branch): your notes numbered with their lines, then each
note's file and code as data, redacted. The session is asked to address them on the
branch. You read the message, may change it, and send it on your tap, from a trusted
device only, as for any message to a session. Mark a note resolved once you checked the
fix: it no longer goes out, and the unresolved ones go again with the next send. Nothing
reaches GitHub; the notes are yours, not review comments
([hub-api.md §7.6](hub-api.md#76-review-notes-pinned-on-a-prs-files-github-only)).
Verified against recorded GitHub answers only, never against a real session end to end.

## Several items at once, and auto-merge

On a PR, "Select" lets you tick several of its failed checks, review comments and its
conflict, then "Send N to the session": one message, each item numbered with its own facts
and what others wrote quoted as data, the PR said once. The same message screen, the same
session choice and the same rules as a single item: you read it, may change it, and send it
on your tap, from a trusted device only. If a ticked item is gone when the message is
prepared (a comment deleted, a conflict fixed), the whole message is refused and nothing is
sent. At most 12 items; logs and comments share the room of one send
([hub-api.md §8.5](hub-api.md#85-a-pull-requests-or-a-runs-news-sent-to-its-session)). A
failed run on the Pipelines screen already carries all its failed steps in one message.

With actions allowed, a GitHub PR's menu turns GitHub's auto-merge on or off: the PR then
merges by itself once the checks and reviews its branch rules ask for pass. It names the head
commit you saw, so a push in between is refused; the merge method is the one the repository
allows, and GitHub's own refusal (auto-merge not enabled on the repository, for instance) is
shown as is. The conversation lists review threads newest first by default, with a switch to
read them oldest first. Verified against recorded GitHub answers only; the GraphQL calls were
never run against GitHub from here
([hub-api.md §7.4](hub-api.md#74-a-pull-requests-conversation-and-its-actions-github-only)).

## A session's PR in its transcript, and fixing failed checks by itself

The transcript of a session linked to a pull request shows that PR's news as lines: a check
failed or passed, a review (approved, changes requested, new comments), a conflict, the merge
or the close. They come from the PR records the server already holds, with no new poll.

A switch on the session, off by default, can fix failed checks by itself: "Fix failing checks
by itself, at most N times" (2 by default, 1 to 5). Only a trusted device turns it on. Each
newly failed check is then sent to the session as the same message as a tap would send (the
facts, the log's tail quoted as data, secrets masked), in the mode where Claude Code asks
before it changes anything, and counts an attempt. The server keeps the count: past the cap,
on a conflict with the base branch, or when the message cannot reach the session, the switch
turns itself off and you get a "needs you" push. It also turns itself off when the PR merges
or closes. The session lists every automatic send with its reason
([hub-api.md §8.14](hub-api.md#814-a-sessions-pull-request-watched)).

## Azure DevOps

The pr-watch skill follows Azure DevOps PRs and pipelines too. By default the server never
calls Azure DevOps: it shows what the computers that reach it wrote, `POST /refresh` skips
it (`pc_only`), and its host actions answer `409`. Run pr-watch on a computer that reaches
your Azure DevOps to keep them current. An Azure DevOps account added in the app with a
personal access token (Code: Read, Build: Read) is read by the server itself instead,
when it can reach your organization.

## Issue trackers: Linear and Jira

Beside the code hosts, the app can read the issues of Linear and Jira Cloud. Add an account
with a token (Linear: a personal API key; Jira: your Atlassian email, your site such as
`acme.atlassian.net`, and an API token), pick the teams or projects to follow, and their open
issues come with status, assignee and priority. Moving an issue to another status needs the
account's "Allow actions", off by default. Tokens stay on the server (`tracker-tokens.json`,
readable by its user only) and are never sent back to an app; a Jira site is only ever a
`*.atlassian.net` address, and what a tracker holds is read as plain text. Routes:
[hub-api.md §37](hub-api.md#37-issue-trackers-linear-and-jira).

- **Pushes.** Every 5 minutes the server compares the open issues of what you follow with what it
  saw last time. A status that moved or an assignee that changed is one push in your "followed
  issue updated" category, with your mutes and the confidential-work rule applied like any other
  push. Never news: the first read of a team or project (and of one followed again, or of an
  account resumed after a pause), a change you made yourself from the app, and anything already
  told, even after a restart. An issue that left the list is read once: a closed one is news, one
  moved elsewhere is not. A burst past five issues becomes five pushes and one summary.
- **Start a session.** Each issue has "Start a session", on a hub that starts sessions from
  issues ([sessions.md](sessions.md#starting-from-an-issue-or-a-pull-request)). New session opens
  with the issue's key and title, a branch named after its key and the issue's text, which you
  can edit or clear. The first message carries the key and address as facts, the title and the
  text only as quoted data under a line saying so: an issue asks nothing of the session.

## GitHub Projects

The projects your GitHub token reaches (yours and your organizations') open as a board by their
Status field, or as a table of every field. A card is moved from a menu on it and the new status
is written back to GitHub, once host actions are allowed on the server (`HUB_GITHUB_ACTIONS`, or
the GitHub account's "Allow actions"). The app sends what it showed with the move; if the card
changed on GitHub since, nothing is written and the card is shown again. GitHub has no
conditional write, so a change landing in the same instant, between the server's check and its
write, can still be overwritten. Projects need a token with the `project` scope (`read:project`
to look only): without it the app says so in words and the rest keeps working. A project longer
than 1500 cards is cut and says so; a project with no single-select Status field is a table only.
Routes: [hub-api.md §38](hub-api.md#38-github-projects). Verified against recorded answers only
(the tests).

## What it may not do

- No host action without the account's "Allow actions", and none on GitLab or Azure
  DevOps yet.
- No merge before the PR's rules are met but the one you confirm on a trusted device, where
  GitHub gives you that right.
- Nothing is asked of a host for a repository that is not followed or is paused, for a
  paused account, or while the dev activity is off.
- No token is ever sent back to an app, written in the notes repository or logged.
- Third-party text (titles, comments, descriptions, logs) is data, kept to plain text and
  cut to its limit; what looks like a key or token is written `[redacted]` in the records
  and the step logs.
- A note, a reason or a reminder you type that looks like a key or token is refused, and
  nothing is written.
- A dev item is Perso until you make its kind Pro; a Pro item's push carries no text.
