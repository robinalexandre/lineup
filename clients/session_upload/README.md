# Session uploader

`session_upload.py` sends the transcripts of each computer's coding agents to the hub, so the
Lineup app can list, read and search every session (`docs/hub-api.md` §8,
[docs/sessions.md](../../docs/sessions.md)). Claude Code, Codex, Gemini CLI, Copilot CLI, OpenCode
and Cursor are read alike, and any one of them is enough.

It is one Python 3 file, standard library only, running with Python 3.9 or later on macOS,
Linux and Windows (Git Bash). This repository is its source of truth. With Claude Code,
installing it as a hook (below) changes that computer's setup: do it one computer at a time.

## What leaves the computer

For every transcript that changed (`~/.claude/projects/<dir>/<session>.jsonl` and the
sub-agents' `<session>/subagents/**/agent-<id>.jsonl`), the lines after the stored offset
become messages, as in API §8.1. Only sessions named by a lower-case UUID, as Claude Code
names them, are read: the Hub refuses any other session id. The other agents' files, and what is
never opened beside them, are in
[docs/sessions.md](../../docs/sessions.md#other-coding-agents); the table below holds for all, as
far as each writes it. An agent whose session ids are no UUID (OpenCode) gets one made from its id,
always the same.

| Sent | Never sent |
|---|---|
| Typed prompts, slash commands (`/name args`), `!` shell commands | Tool output, of any kind (a tool result is only `ok: true/false`) |
| The output of a shell command sent from the Lineup app, which the runner wrote into the transcript with its mark (`lineup.shell`), read back by its lengths: stdout then stderr, redacted, and whether it exited 0 (API §8.4) | The output of a `!` typed in a terminal |
| Claude's text replies | Thinking blocks |
| Tool calls as name plus a short label, 120 characters at most: the description, else the file, notebook or folder path, the search pattern, the URL (scheme, host and path: no user part, query or fragment), the skill name, else the first command line | Tool inputs beyond that label (file contents, edits, full commands, URL queries) |
| Questions (`AskUserQuestion`) and plans (`ExitPlanMode`) | Images (only their count) |
| Compaction, turn duration and away-summary markers | Claude Code's own framing: caveats, reminders, task notifications, `!` and local command output (`<bash-stdout>`, `<local-command-stdout>`), IDE context (`<ide_opened_file>`, `<ide_selection>`), and any other element named with a hyphen or an underscore that opens as Claude Code's wrappers do, with no attribute at the start of a line (a wrapper it may add later; `<app-nav [items]="x">` or a `<router-outlet>` mid-sentence is typed markup and stays), `isMeta` lines, interrupts. Framing is dropped block by block, whatever its length: the typed text next to it is kept. A command output left open takes the rest of the text with it, and so does any tag past the first MiB of a line |
| | Compaction summaries (`isCompactSummary`): written by the model, the compaction marker stands for them |
| Claude's plan: each step of its to-do list or its tasks, what it says while on one, and where each stands (API §8.2 `plan`) | A task's description, the tool calls' results |
| The session's names (its `/rename`, AI title and agent name) and the title they give, last prompt, PR links, cwd, branch (and the last 20 branches it was on), version, entry point | |
| Per model response: its message id, model, token counts and the line's timestamp; per file edit that worked: the lines added and removed (API §8.2 `usage`, `edits`) | The file, the edit, the patch, the response |
| The plan's 5-hour and weekly windows Claude Code showed: the share used, the reset, when seen (API §8.6) | The rest of the status line's input (cost, paths, model, session) |
| What a session does now (working, needs you, done, failed), the reason of a wait (permission, question, plan, auth, input), the waiting tool's name, the folder's name and the time (API §8.7) | The hook's prompt, message, command, tool input and paths |
| The computer's battery percentage and whether it charges or is plugged in, CPU busy share and cores, memory and disk as byte counts, uptime, the system's name (macOS, Linux, Windows) and the uploader's own version (1.6 and later, so the app can say "needs update"), at most every 15 minutes (API §8.9) | Processes, files, volume, user and network names |

Every text is redacted here before it is sent, then cut at 20 000 characters; the server
redacts again. Both run the same rules: they live in `src/lineup_agent/redaction.py`, and
this script carries a byte-for-byte copy of them between its two `shared redaction` lines
(it runs alone, so it cannot import them). Change the rules there, then run
`python3 scripts/vendor_redaction.py`; `tests/test_redaction.py` fails while the copies
differ, and tests both on the corpus in `tests/fixtures/redaction/`.

The session's title is picked the same way: the rule lives in
`src/lineup_agent/session_titles.py` and this script carries a copy between its two
`shared session title` lines, which the same command refreshes and
`tests/test_session_titles.py` checks (the rule: [docs/sessions.md](../../docs/sessions.md#the-sessions-title)).
So is Claude's plan: `src/lineup_agent/session_plan.py`, copied between the two `shared
session plan` lines and checked by `tests/test_session_plan.py`; the runner uses this copy
for a run's live plan ([docs/sessions.md](../../docs/sessions.md#claudes-plan)).

The rules fail closed: a value is masked unless it is known to be harmless, and an error
while redacting masks the whole text. Redaction replaces the value with `[secret]` and
keeps the name around it (`GITHUB_TOKEN=[secret]`, `Authorization: Bearer [secret]`):

- Private key blocks (PEM, OpenSSH, PGP, encrypted), whole: up to their END line; without
  one, the header and the key lines right after it (base64, PEM's `Proc-Type` and
  `DEK-Info`, written out or as `\n` in JSON), so a text that only names the header keeps
  the rest; the base64 before an END line left alone; PuTTY's private lines.
- Known token shapes: Anthropic, OpenAI, GitHub (from 8 characters; the config sync
  refuses them from 30, and its shapes are masked wherever they start, `\nghp_…` or
  `TOKEN_ghp_…` too), GitLab, Azure DevOps PATs, Slack tokens, app tokens (`xapp-…`) and
  webhook URLs, AWS access keys, Google API keys, OAuth tokens (`ya29.…`, `1//0…`) and
  client secrets (`GOCSPX-…`), Stripe (keys and `whsec_…`), Paddle
  (`pdl_live_apikey_…`), Doppler (`dp.st.…`, `dp.pt.…`, `dp.sa.…`), Hub tokens
  (`hub_…`), npm, PyPI, Hugging Face, DigitalOcean (`dop_v1_…`), Tailscale (`tskey-…`),
  Telegram bot tokens, Brevo (`xkeysib-…`), SendGrid (`SG.…`), age keys
  (`AGE-SECRET-KEY-1…`), JWTs, Discord and Office webhook URLs.
- `Authorization` and `Proxy-Authorization` whatever their scheme (`Bearer`, `ApiKey`,
  `Bot`, `SSWS`, `$(echo … | base64)`): everything after the scheme, to the closing quote
  or the end of the line. `X-Api-Key`, `Private-Token` and the other token headers,
  `Bearer` / `Basic` values; `Cookie` and `Set-Cookie` headers whole; signatures and
  tokens in URL queries (`sig=`, `X-Amz-Signature=`, `access_token=`).
- Passwords in URLs, with or without a user, an `@` in the password included
  (`postgres://app:[secret]@db`, `redis://:[secret]@cache`), and a generated-looking user
  part alone (`https://[secret]@dev.azure.com/…`).
- Assignments whose name, of any length, holds a secret word anywhere (`token`, `secret`,
  `password`, `passphrase`, `credential`, `apikey`, `dsn`: `GITHUB_TOKEN_2`,
  `DB_PASSWORD_PROD`, `SECRET_KEY_BASE`, `accessToken`) or ends in `pass` or `pwd`, in
  shell, `.env`, JSON (escaped `\"` JSON too), YAML, Markdown (`**Password:** …`,
  `` `DB_PASSWORD`: `…` ``), Python, JavaScript, R, Perl or PHP form, typed or not
  (`password: str = …`), keyed too (`os.environ["DB_PASSWORD"] = …`,
  `$_ENV['DB_PASSWORD'] = …`, `headers['X-Api-Key'] = …`). A quoted value (`$'…'` too) is
  masked to its closing quote, or to the end of its line when it has none, with what is
  glued after it (`'it'\''s…'`); a literal further in the statement (`"abc" + "…"`,
  `args.password or "…"`, `x if prod else "…"`) masks the statement, over a trailing
  backslash too. A bare value starts on anything but a space or a quote
  (`PASSWORD=;Zx9…`), takes what is glued after a comma, a quote or a bracket
  (`Zx9,hunter2`), and when its name starts the line (after `export` or a list mark), the
  rest of the line, less a trailing `# comment`. A name ending in `key`, `pat`,
  `auth`, `pw` or `cred` (`OPENAI_KEY`, `AZURE_DEVOPS_EXT_PAT`, `ICLOUD_PW`) has its
  value masked when the value looks generated. An unquoted `name: value` counts when the
  value looks generated, stands alone on its line or its name starts the line
  (`password: hunter2`). So do XML elements (`<password>…</password>`), name and value
  pairs (`<add key="ApiKey" value="…"/>`, Kubernetes `env`), `SetEnv`, `setenv`, `setx`,
  the Dockerfile's `ENV` and `aws configure set`, and a connection string's `Pwd=` (`PWD`
  holding a path is the working directory). A setting about a secret is no secret
  (`TOKEN_TTL`, `PASSWORD_MIN_LENGTH`, `SECRET_NAME`), nor is a number under 6 digits
  after a weak name or `pass` (`tests pass: 4025`); a strong name's PIN is masked.
- Any flag named like a secret, given with `=` or a space (`--db-password`,
  `-storepass`; not `--password-stdin` nor `--ask-pass`), `-passin pass:…`, `-u` /
  `-U` / `--user` / `--proxy-user name:value` on any command, an empty user, an email
  user, joined flags (`-sSu`), a quoted value with spaces, a quoted user or password
  (`jane:'…'`, `"jane":"…"`) and a quote or `\ ` inside the password included (but `sort -u`,
  `id -u`, `date -u`, `rsync -u`, the container tool's own `-u` (not a `curl -u` run
  inside a container), and `uid:gid` digits), `-p` of `docker login`, `az login`,
  `mongosh` and `sshpass`, `mysql -p<password>`, `redis-cli -a`, `gh secret set --body`,
  `security add-generic-password -w`, `.netrc` passwords.
- `doppler secrets set NAME=value` and `doppler secrets set NAME value`: the values, every
  name kept (the first bare word is the name, the next ones are values).
- "mot de passe : …", "mdp : …".

Left alone: real references to a value kept elsewhere (`$GITHUB_TOKEN`, `${DB_PASSWORD}`,
`${{ secrets.X }}`, `<your key>`, `$(cat file)`, `process.env.API_KEY`,
`os.environ["X"]`, `env("X")`) with nothing after them but the end of their statement (a
fallback such as `|| "…"`, `or "…"` or `?? '…'`, or a conditional's `else "…"`, masks the
statement; a `$(…)` that runs `echo`, `printf` or a `<<<` here-string is no reference),
placeholders (`none`, `changeme`, `***`), and code such as `max_tokens=4096`,
`token = self.token` or `fetch(token=token)` when nothing in it looks generated and no
literal comes after it in the statement. A text a mask was written into is read again
(three times at most), so what comes back is one the rules leave as it is. The shapes
still known to leak are listed in `tests/fixtures/redaction/README.md`. A complete call is left alone only after a name that may be a key
(`*_KEY`): `password = input(…)` is masked. A password written as prose ("the password is
…") is not recognised. Line conversion and redaction take time linear in the line,
whatever its shape (tests time the worst shapes found). Lone surrogates (half an emoji, as
a writer cutting a string leaves them) become `�`. To see exactly what a transcript would
send:

```sh
python3 session_upload.py preview ~/.claude/projects/<dir>/<session>.jsonl --limit 50
```

## Files

All local to each computer, never synced. The folder is kept at mode 700 and every file
in it at mode 600 (where the system has modes): the state names every session's folder,
branch, title and last prompt.

| Path | What |
|---|---|
| `~/.claude/session-upload/token` | The uploader token (`hub_…`) and, on the next line, the Hub origin it was paired with |
| `~/.claude/session-upload/config.json` | Hub URL, machine name, device id |
| `~/.claude/session-upload/state.json` | Per transcript: lines and bytes sent, a hash of its first line, the session facts seen so far, a smaller batch size after a timeout, failures; the last run, the last error, a pause |
| `~/.claude/session-upload/running.json` | The transcript a hook run is working on, while it works on it |
| `~/.claude/session-upload/upload.log` | Errors, one line each, rotated at 256 KiB |
| `~/.claude/session-upload/rate-limits.json` | The plan's windows as Claude Code last showed them (`statusline.py`, or the runner's `rate_limit_event`): when, from where, each window's share and reset |
| `~/.claude/session-upload/statusline.json` | The status line command `statusline.py` runs for you |
| `~/.claude/session-upload/live.json` | The live state last sent per session (a day at most), the sends of the last minute, a pause after a hub without the route |
| `~/.claude/session-upload/codex-sessions.json`, `acp-sessions.json` | The agent's own id of each session the app started |
| `~/.claude/session-upload/codex-prompts.json` | A hash of the last messages the app sent to each Codex thread, to tell them from a script's |
| `~/.claude/session-upload/acp-transcripts/` | What the runner saw of an OpenCode or Cursor session it drove, sent when the agent's own transcript is not found; 90 days |

The folder is the same without Claude Code: it is made, and holds only what is above and the
scripts in `hooks/`. `CLAUDE_CONFIG_DIR` moves `~/.claude`; `CODEX_HOME`, `GEMINI_CLI_HOME`,
`COPILOT_HOME` and `XDG_DATA_HOME` say where the others keep their sessions, and
`service install` writes them into the background program. `SESSION_UPLOAD_HOME` moves the uploader's folder
for the commands run by hand; the hooks ignore it, so the hook's environment cannot point
them at another token. `SESSION_UPLOAD_HUB_URL` overrides the paired URL (a name of its
own, so a project's `HUB_URL` never redirects the token), within the origin the token was
paired with: the token is never sent to another origin, whatever the environment or the
config say. A token file from before origins were kept gets the configured URL's origin
written next to it the first time the Hub takes the token there; until then, with no
config URL either, the override is refused and the uploader asks to pair again. A Hub URL with a user part, a query or a fragment is refused. The machine
name is `~/.claude-sync/.machine` (`mac`, `windows`), else `--machine` at pairing, else
the platform. (`~/.claude-sync/.machine` is where the config sync of
[claude-code-kit](https://github.com/robinalexandre/claude-code-kit) names a computer.)

## Install on a computer

**One command.** In the Lineup app, Settings › Devices › **Add a computer** gives one code and
one command to paste in a terminal on the computer (macOS, Linux, or Git Bash on Windows):

```sh
curl -fsSL https://agent.example.com/hub/v1/computers/install.sh | sh -s -- ABCDE-FGHJK
```

It does every step below, and the runner's when asked ([The runner](#the-runner)); in the
Mac app, **Set up this Mac** copies it and opens Terminal. Running it again is safe (nothing
is paired twice, the scripts are updated); without the code it only updates, and with
`--uninstall` in its place it takes everything out but the pairing. Claude Code's hooks and
status line are left out where there is no Claude Code, and `service install` keeps the other
agents' sessions going up. `install.sh`
finds Python and runs `install.py`, both served by the hub with its address and the scripts'
digests written in (`src/lineup_agent/hub_computer_setup.py`,
[docs/sessions.md](../../docs/sessions.md#adding-a-computer)).

**By hand**, without the app or step by step:

1. Mint an `uploader` pairing code on the hub (`POST /hub/v1/pairing-codes` with
   `{"kind": "uploader"}`, with `AGENT_API_TOKEN`).
2. Copy the script next to the other hooks and pair (your agent's `PUBLIC_URL`):

   ```sh
   cp clients/session_upload/session_upload.py ~/.claude/hooks/session_upload.py
   python3 -I ~/.claude/hooks/session_upload.py pair --url https://agent.example.com/hub/v1 --code <CODE>
   ```

3. For the agents other than Claude Code, copy `session_remote.py` beside it and run
   `python3 -I ~/.claude/hooks/session_remote.py service install`: not paired as a runner, it
   only sends what they write. For Claude Code, add the hooks to `~/.claude/settings.json`, next
   to yours:

   ```sh
   python3 -I ~/.claude/hooks/session_upload.py hooks install
   ```

   It adds the Stop, SessionStart and SessionEnd hooks below and the live state's hooks
   (`live --hook`, run in the background with `"async": true`: UserPromptSubmit, PreToolUse
   for `AskUserQuestion` and `ExitPlanMode`, PermissionRequest, PostToolUse, Notification,
   Stop, SessionEnd, and StopFailure and Interrupt when `claude --version` is 2.1.335 or
   later), each in a group of its own; your hooks stay as they are, a hook of this script
   already there is not added twice, and the file is copied to
   `settings.json.before-session-upload` first. `hooks uninstall` takes out every hook that
   runs `session_upload.py` and nothing else. Run `hooks install` again after updating
   Claude Code to 2.1.335 to add the two newer events.

   By hand instead: `-I` keeps Python from importing modules out of `~/.claude/hooks` or
   `PYTHONPATH`. On Windows, use a native Windows Python (`py -3 -I` in place of
   `python3 -I`): under an MSYS or Cygwin Python, the open sessions and the lock read
   Windows process ids as their own. The three transcript hooks (add a `live --hook`
   entry, `"async": true`, for each event above to get the live state):

   ```json
   {
     "hooks": {
       "Stop": [{"hooks": [{"type": "command", "command": "python3 -I ~/.claude/hooks/session_upload.py upload --hook", "timeout": 10}]}],
       "SessionStart": [{"hooks": [{"type": "command", "command": "python3 -I ~/.claude/hooks/session_upload.py open --hook", "timeout": 10}]}],
       "SessionEnd": [{"hooks": [{"type": "command", "command": "python3 -I ~/.claude/hooks/session_upload.py open --hook", "timeout": 10}]}]
     }
   }
   ```

4. Send the recent history once, then check:

   ```sh
   python3 -I ~/.claude/hooks/session_upload.py backfill --days 30
   python3 -I ~/.claude/hooks/session_upload.py status --check
   ```

5. Optional, for the plan's gauges in the app: wrap the status line (below).

## The status line (the plan's gauges)

`statusline.py`, beside the uploader, is a status line command that keeps the `rate_limits`
Claude Code gives its status line (for a Pro, Max or Ultra plan: the 5-hour and weekly
windows, the share used and the reset) in `rate-limits.json`, and runs your own status
line command with the same input, printing what it prints. The `upload --hook` run sends
the windows with `PUT /sessions/usage` when they changed, at most once a minute, and every
ten minutes while they stay the same; a hub without the route (`404`) is asked again a day
later. No request of its own, no model call. Standard library only, Python 3.9 or later.

```sh
cp clients/session_upload/statusline.py ~/.claude/hooks/statusline.py
python3 -I ~/.claude/hooks/statusline.py install     # or: wrap "<your command>", then set statusLine yourself
python3 -I ~/.claude/hooks/statusline.py show
python3 -I ~/.claude/hooks/statusline.py uninstall   # your status line back
```

`install` moves `settings.json`'s `statusLine.command` into `statusline.json`, puts its own
command in its place (keeping `padding` and the rest) and leaves the old file as
`settings.json.before-statusline`. Your command runs under `/bin/sh` (Git Bash on Windows,
`cmd` without it), 10 seconds at most. The file is rewritten when a window changes, else at
most once a minute. `status` shows the last windows seen.

## Commands

| Command | Used by | Does |
|---|---|---|
| `upload --hook` | Stop hook | Sends what every changed transcript gained since the last run, the hook's own session first. A transcript never seen is taken when it changed after the first run; older history is for `backfill` |
| `open --hook` | SessionStart, SessionEnd | `PUT /sessions/open` with the sessions running now (Claude Code's `~/.claude/sessions/<pid>.json` whose process is alive), minus the one ending. `send_open(…, states)` adds where each session stands; the coder calls it every minute (`coder/hub_report.py`) |
| `live --hook` | UserPromptSubmit, PreToolUse, PermissionRequest, PostToolUse, Notification, Stop, StopFailure, Interrupt, SessionEnd | `POST /sessions/live` with what the event says the session does now ([docs/sessions.md](../../docs/sessions.md#live-state-of-terminal-sessions) maps each event): a change at once, the same state again as a heartbeat only (working every two minutes, the others every ten), 60 requests a minute at most, 2 seconds of work at most. A session never uploaded also gets its transcript sent. Left to the runner in a run from the app (`LINEUP_RUNNER=1`). A hub without the route (`404`) is asked again a day later |
| `hooks install` / `hooks uninstall` | By hand | Adds this script's hooks to `settings.json` next to yours, or takes them out (above) |
| `progress [--session ID] [--line TEXT] [--phase todo\|in_progress\|in_review\|done] [--clear]` | A session, by hand | `PUT /sessions/{id}/progress`: the session's own one-line status and phase, shown on it in the app (API §8.20). The line is redacted here too; the session defaults to `$CLAUDE_SESSION_ID` |
| `backfill --days N` | By hand | Sends every transcript changed in the last N days, without a time budget |
| `status [--check] [--json]` | By hand | Last send, last run, last error, sessions sent and waiting; `--check` asks the Hub who the token is (`GET /devices/me`) |
| `pair --url URL --code CODE [--name] [--machine]` | By hand, once | `POST /devices/pair`, stores the token (mode 600) and the config |
| `preview TRANSCRIPT [--limit N]` | By hand | Prints the messages a transcript would send, one JSON per line; sends nothing |

## How it behaves

- **Never in the way.** `upload`, `open` and `live` always exit 0 and print nothing. They work for
  5 seconds (`--budget`, checked between requests and every 200 lines read), and a
  watchdog ends the process one second after the budget whatever it is doing (a Hub that
  trickles its answer, a slow name lookup). They log errors to `upload.log` and pick up
  where they stopped at the next run.
- **One run at a time.** A lock file holds the running process's id. A second run while
  one is working leaves at once. The lock is taken over when its process has ended (a run
  stopped by the watchdog), or when it was not refreshed for two minutes: it is first
  moved aside in one step, so of two runs that both find it stale only one takes it. A
  long `backfill` refreshes it after every request, and a run only removes a lock that
  still holds its own id.
- **Incremental.** Each transcript keeps its line and byte offset. A request carries
  `from_line` (lines the Hub has) and `to_line` (complete lines read); a last line still
  being written waits. Requests are gzipped and hold at most 2000 messages; a `413` halves
  the batch for that transcript, for the rest of the run.
- **Slow uplink.** A request that times out halves that transcript's batch for the next
  runs (it grows back with each answer that comes within a second), and the transcript
  goes after the others next time, so it never holds them back. After two runs in a row
  that could not reach the Hub at all, the hooks pause for a minute, then two, up to five,
  so each Stop does not wait its whole budget while the Hub is away; `backfill` does not
  wait out that pause.
- **Gap.** A `409 gap` answer names the line the Hub expects: the uploader rebuilds its
  state up to that line from the file and sends again from there.
- **Rewritten transcript.** A file shorter than its offset, or whose first line changed, is
  sent again from line 0 with `"reset": true`. The reset stays in the state until a
  request carrying it succeeds.
- **Quiet transcripts.** A transcript with no message yet (only snapshots or titles) is not
  sent until it has one.
- **Only the Hub's answer counts.** Redirects are refused (the token never follows one),
  and a `2xx` answer without an integer `next_line` at least `to_line` stores nothing.
- **Token refused** (`401`, `403`), Hub unreachable, redirecting or failing (`429`, `5xx`):
  the run stops, offsets stay, the error shows in `status`. A `Retry-After` pauses the
  next runs until then.
- **A transcript that fails** (the Hub refuses it with a `422` or another `4xx`, a line
  the uploader cannot convert, a file it cannot read, or the watchdog ending a hook while
  it was on that transcript): the others go on, and it goes after them next time; after
  three failures in a row it waits a day before it is tried again (`status` counts them).
- **State.** `state.json` is written every two seconds of work and at the end of a run,
  and drops the records of transcripts Claude Code has deleted. A record of the wrong
  shape is dropped and rebuilt from its transcript (the Hub upserts what it already has).

## The runner

`session_remote.py`, beside the uploader, runs on this computer what the Lineup app sends
to its sessions: a message to a session, or a new session ([docs/sessions.md](../../docs/sessions.md#from-the-app),
API §8.4). Standard library only, Python 3.9 or later, macOS, Linux and Windows (Git Bash
with a native Windows Python). It loads `session_upload.py` from its own folder (for the
hub client, the files and the redaction), so the two are installed together. The one command
of [Install on a computer](#install-on-a-computer), made with "Let Lineup drive its sessions"
on in the iPhone or Mac app, runs `pair`, `allow`, `on` and `service install` for you.

| Command | Does |
|---|---|
| `pair --url URL --code CODE [--machine] [--name]` | Pairs with a `runner` code (never an uploader's), stores `runner-token` (mode 600). Still off here afterwards |
| `on` / `off` | This computer's own switch (`remote.json`); says it to the hub once. Off, `run` asks the hub for nothing |
| `allow FOLDER [--name ID] [--default]` / `disallow ID` | The folders the app may start a session in, by name (`[A-Za-z0-9._-]`); a message goes only to a session that started inside one. The first is the default |
| `status` | The switch, the hub, the folders, the shell commands' switch |
| `shell [on \| off]` | This computer's own switch for `!` shell commands from the app (`remote.json` `shell`, off by default; the hub never writes it); says it to the hub. No state: shows it ([docs/sessions.md](../../docs/sessions.md#shell-commands-from-the-app)) |
| `sleep [allow \| deny]` | This computer's own switch for Sleep from the app (`remote.json` `sleep`, off by default; the hub never writes it); says it to the hub. Allowed, the runner runs `pmset sleepnow`, `systemctl suspend` or `SetSuspendState` on a trusted app's request, refused while one of its runs goes on unless the user confirmed. No state: shows it ([docs/sessions.md](../../docs/sessions.md#sleep-from-the-app)). Runner 1.8 |
| `run [--once]` | Long-polls the hub and runs what comes. Keep it running with `service install` (below); not paired or off, it looks again every minute. Beside that, on a thread of its own and whatever the switch, it looks every 15 seconds at the transcripts of the agents that call no hook and sends what changed, by a separate `upload` process ([docs/sessions.md](../../docs/sessions.md#the-background-program); runner 1.24). Every ten minutes it also tidies its worktrees (below) |
| `service [install \| uninstall]` | Keeps `run` running at login and restarts it if it stops: a LaunchAgent (`~/Library/LaunchAgents/tech.lineup.session-remote.plist`) on macOS, a systemd user unit (`~/.config/systemd/user/lineup-session-remote.service`) on Linux, a scheduled task "Lineup session runner" at logon on Windows (when that is refused for lack of administrator rights, a launcher `Lineup session runner.cmd` in your Startup folder, `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`, and the runner starts at once, detached; `uninstall` removes both). It uses the Python that runs it, this script's path and a `PATH` that finds `claude`, `codex` and `git`; run it again after moving either or changing Python. No argument: says whether it is installed and running, and on Windows which form (`status` shows it too). Runner 1.7 |
| `worktrees` | The worktrees this runner made, each with why it stays (`uncommitted`, `unpushed`…) or `clean` |
| `tidy [--dry-run]` | One pass now: reports its worktrees to the hub and removes those the hub says ended (after their archive script). `--dry-run`, or `cleanup off`, reports and prints what the pass would remove and keep, with why, and removes nothing |
| `manage [on \| off]` | This computer's own switch for the app's Remove now and Delete branch (`remote.json` `manage`, on by default; the hub never writes it); says it to the hub. It is not `cleanup`'s, which keeps deciding the automatic removal. Runner 1.14 ([docs/hub-api.md §8.13](../../docs/hub-api.md#813-managing-a-computers-worktrees)) |
| `clis [allow [--auto] \| deny]` | This computer's own switch for the app's "Update" of the agents' programs (`remote.json` `clis`, off by default; the hub never writes it): the runner then runs only the agent's own documented update command (`claude update`), never while a run goes on. `--auto` also updates a program behind its latest release once a day, the outcome going to the log. Says it to the hub. Runner 1.15 ([docs/hub-api.md §8.18](../../docs/hub-api.md#818-a-computers-agent-programs)) |
| `mcp [allow \| deny]` | This computer's own switch for the app's off switch of an MCP server (`remote.json` `mcp.allow`, on by default; the hub never writes it): `deny` refuses the change. The runner only reads the agents' own files to list the MCP servers and skills (no server is started; names, origin and a static health, never a command, an address or a path); a server turned off from a trusted app is kept in `remote.json` (`mcp.off`), never in the agent's configuration, and later runs leave it out (`--disallowedTools mcp__<server>` for Claude Code, `-c mcp_servers.<name>.enabled=false` for Codex). Says it to the hub. Runner 1.22 ([docs/hub-api.md §8.23](../../docs/hub-api.md#823-a-computers-mcp-servers-and-skills)) |
| `cleanup [on \| off]` | This computer's own switch for removing worktrees (`remote.json` `cleanup`, on by default; the hub never writes it); says it to the hub. Off: only the preview the app shows. No state: shows it |
| `awake [on \| off]` | This computer's own switch for staying awake while a session runs (`remote.json` `awake`, on by default; the hub never writes it): on, while the runner has a run, a shell command or a setup script going it holds the system's idle-sleep inhibitor (`caffeinate -i -w <runner pid>` on macOS, `systemd-inhibit --what=idle` on Linux, `SetThreadExecutionState` on Windows) and lets go when the last one ends or the runner stops. Display sleep and lid-close behaviour stay with the OS. Says it to the hub, which shows it on the computer in Settings > Devices. No state: shows it. Runner 1.10 ([docs/sessions.md](../../docs/sessions.md#kept-awake-while-a-session-runs)) |
| `remote-control [on \| off]` | This computer's own switch for Remote Control (`remote.json` `remote_control`, on by default; the hub never writes it): on, every Claude Code session the runner starts or continues also opens in claude.ai/code and the Claude app (it needs Claude Code signed in with a claude.ai account; otherwise the session runs in Lineup only). Says it to the hub. No state: shows it. Runner 1.9 ([docs/sessions.md](../../docs/sessions.md), "Remote Control") |
| `precheck NAME [--accept DIGEST] [--revoke DIGEST \| --revoke-all] [--timeout S]` | Which precheck commands of Lineup's automations may run in that folder before a session starts there, on this computer only: a command from the hub runs (`sh -c`, in the folder, `--timeout` 60 s by default) only once its 16-character digest, shown in the app and in the runner's log, was accepted here; a non-zero exit skips the run. Kept in `remote.json` under `precheck`. No option: shows them. Runner 1.13 ([docs/automations.md](../../docs/automations.md), "The precheck") |
| `setup NAME [--script CMD \| --no-script] [--timeout S] [--archive-script CMD \| --no-archive-script] [--archive-timeout S] [--link PATH]… [--no-link \| --auto-link] [--include \| --no-include] [--approve-repo-file \| --revoke-repo-file] [--env NAME=SOURCE]… [--no-env NAME]…` | How a new worktree of that folder is made ready, on this computer only: the ignored files `.worktreeinclude` names copied, then the setup script (none unless set here) or, without one, `node_modules` and `.venv` linked when safe (shared with the main checkout: an install in the worktree acts on both). `--approve-repo-file` shows the repository's committed `.lineup/worktree.yaml` in full and approves those exact bytes (bound to their SHA-256; a changed file is not approved again), `--env` sets a variable from the keychain, `op` or a file outside the folders, injected and never written (runner 1.16). No option: shows them ([docs/sessions.md](../../docs/sessions.md), "A new worktree is ready to work") |
| `permission --command ID --run ID [--live KEY] [--shared] --home DIR` | The `PermissionRequest` hook the runner writes into each process's settings; not for you to call |
| `shared-guard --home DIR` | The `PreToolUse` hook (matcher `Bash`) of a run in a worktree with shared `node_modules`/`.venv`: a command that would change them asks, whatever the project's allow rules say; not for you to call |
| `codex-hook [install \| uninstall] [--if-present]` | Writes (or takes out) the runner's `PermissionRequest` hook in Codex's `$CODEX_HOME/hooks.json` (`~/.codex` by default), so a Codex run's approvals reach the app; then trust it once in Codex (`/hooks`). Without it, Codex rejects every approval request of a run from the app. The one command runs it with `--if-present`: nothing without Codex, nor after an `uninstall` by hand. A hook already right is not rewritten, so Codex keeps its trust. No argument: says whether it is there |
| `codex-permission --home DIR` | That hook; answers only for a Codex thread a run of this runner holds, and lets anything else through to Codex unchanged (a session in a terminal is only said to need you, and Codex asks there at once); not for you to call |
| `models AGENT [NAME…] [--default]` | The models the app may pick for `claude` or `codex` on this computer (a race picks among them; `remote.json` `models`, the hub never writes it): Claude Code offers `opus`, `sonnet` and `haiku` by default, Codex none (its own default). Names replace the list, `--default` goes back, nothing shows it. Runner 1.6 ([docs/sessions.md](../../docs/sessions.md#racing-agents-on-one-task)) |

**The service.** `service install` writes the file above (the launchd agent logs to
`remote-service.log` beside `remote.log`) and starts it; `service uninstall` stops and removes
it. On Linux the unit starts at your login; on a server nobody logs in to, run
`loginctl enable-linger` once so it starts at boot. On Windows the task runs `pythonw.exe`
when it sits beside `python.exe`, with no console window.

**Versions.** Each poll carries the runner's `VERSION` and each status the uploader's, so the
app can say "Needs update" on a computer whose program is older than the hub expects (API
§8.9). To update, copy the new `session_upload.py` and `session_remote.py` over the old ones
(they are installed together) and restart the runner; the hub never updates a computer.

What it runs, and nothing else: `claude -p --input-format stream-json --output-format
stream-json --verbose --replay-user-messages --include-partial-messages
--permission-prompt-tool stdio --permission-mode <auto|default|acceptEdits|plan>
--settings <the run's file> --resume <id>` (a message) or `--session-id <id>` (a new
session), plus `--model <one of this computer's models>` for a race's run, and
`--append-system-prompt <a fixed note>` in a worktree where it linked
`node_modules` or `.venv`: the folders are shared with the main checkout, so no install,
upgrade or removal of dependencies there without asking. There, its `PreToolUse` hook
also makes every Bash command that would change them (`npm i`, `pnpm add`, `pip install`,
`uv sync`, `poetry add`, `rm -rf node_modules`…, chained with `&&`, `;`, `|` or inside
`bash -c` included) ask the app, with the reason "changes node_modules/.venv shared with
your main checkout", even when the project's rules allow it; a line it cannot read asks
too. "Always for this session" still applies; a session without links is unchanged
([docs/sessions.md](../../docs/sessions.md), "Shared folders ask first"). With `remote-control`
on (the default), the first line on standard input is Claude Code's own `remote_control`
control request (named `Lineup · <folder> · <branch>`, never the message; reattached to the
remote session kept in `remote-control.json`, a fresh one when that fails), and its answer is
logged; the session's claude.ai link, and nothing else of it, goes to a hub that lists
`remote_control` among the activity it takes, so Lineup can offer to open the session in the
Claude app. Each message goes on standard input as one stream-json user message under the
uuid the hub gave it, with its images (checked again here on their bytes); the stdin stays
open while the process runs, so a later message to the same session goes into the same
process (after an interrupt request for "send now"), and the process stays
`keep_alive_seconds` (180) after its last turn. After a restart, a message the hub queues
again is looked for in the session's transcript by its uuid before it is sent again. While
a run lasts, it tells the hub what Claude is doing (`activity` events, at most once a
second: a line per tool call, the reply's text up to its last whole word, each turn's
end), redacted. The
`claude` found on `PATH`, or `remote.json`'s `claude`. With a branch: `git check-ref-format
--branch`, then `git worktree add` under `<folder>/.claude/worktrees/lineup-<branch>` when
the branch has no worktree yet. Each command it gets is checked again here (ids, mode,
folder, branch) whatever the hub said. As a run starts, it tells the hub the rights the
session gets in that folder (the permission rules, the default mode and the hooks of
`.claude/settings.json` and `.claude/settings.local.json`, its own hooks and, with shared
folders, its ask on what would change them), each with
its file, redacted, for the app's page about them. A worktree it adds is recorded; it is
removed (`git worktree remove`, never `--force`, then `git branch -D` for a branch it made
whose commits are all on a remote) only when the hub says every pull request of its sessions
and of its branch ended and none of them runs, and when, looked at again just before, its
path is exactly `<allowed folder>/.claude/worktrees/lineup-<branch>` with no link on the
way, git lists it on that branch, and it has no change, untracked file, unpushed commit,
ignored file outside the regenerable folders ([docs/sessions.md](../../docs/sessions.md)
lists them) or Claude Code process in it. That last look and the removal hold the lock a
run holds while it picks its folder, and wait for a pass where no run is still picking. The hub gets an id (`wt_` and a digest of the path), the
folder's id, the branch and the sessions, never a path. The run carries `LINEUP_RUNNER=1`, so
the coder's own permission hook leaves its prompts to the runner; Claude Code starts in a
process group of its own (`claude.exe` before `claude.cmd` on Windows) and a stop ends its
whole tree.

**Codex** ([docs/sessions.md](../../docs/sessions.md#other-coding-agents)). With `codex` on
`PATH` (or `remote.json`'s `codex`), the runner also reports Codex to the hub and runs what
comes for it: `codex exec --json --sandbox <read-only|workspace-write> -c
approval_policy="<on-request|never>" -c approvals_reviewer="<user|auto_review>" -c
features.hooks=true -` (a new session), or the same with `resume <thread> -` (a message), the
message on standard input, in the same folders, worktrees and process groups as Claude Code.
Auto mode is Codex's own "approve for me": `workspace-write`, `on-request`, `auto_review` and
`features.guardian_approval=true`, the runner's hook answering nothing so the reviewer decides.
No Remote Control for Codex (its `remote-control` serves the app-server daemon, not `exec`). Never
`danger-full-access`, `--full-auto`, `--dangerously-bypass-approvals-and-sandbox` or
`--dangerously-bypass-hook-trust`. It takes no images, no "send now", no `!` command and no
worktree sharing `node_modules` or `.venv` (a new Codex worktree is made without links), and
refuses them with why. The thread a session became is kept in `codex-sessions.json`. The
uploader reads Codex's rollouts under `$CODEX_HOME/sessions/` and sends them as sessions
with `coding_agent: "codex"`.

A shell command (`kind: "shell"`, only with `shell on` here) never reaches Claude Code: it
runs `sh -c <command>` (Git's `sh` on Windows) with the session's own folder as working
directory (the folder of its transcript, inside an allowed folder), stdin closed,
`LINEUP_RUNNER=1` and `LINEUP_SHELL=1` set, in a process group of its own, stopped with
its whole group (Windows: `taskkill /T`) at its time limit (60 s by default, 600 at most) or
a stop from the app. It runs alone in its session: it waits while a message runs there or
the session is open in a terminal, and ends a kept Claude Code process first. In a worktree
with shared `node_modules`/`.venv`, a command the shared-folder guard would catch first
waits for a second answer in the app. It keeps the first 4 KB and last 20 KB of stdout and
the first 2 KB and last 4 KB of stderr, then appends to the session's transcript the two
lines Claude Code's `!` mode writes (`<bash-input>`, then `<bash-stdout>`/`<bash-stderr>`),
chained after the last message and marked `lineup` (the command's id, the output's lengths
and the exit code), and lets the uploader send them. A shell command the hub sends again
after a restart is never run twice: the hub fails it.

| Path (in `~/.claude/session-upload/`) | What |
|---|---|
| `runner-token` | The runner token and the hub origin it was paired with |
| `remote.json` | `url`, `machine`, `enabled`, `repos` (name to folder), `default`; optional `shell` (`{"enabled": true}`, written by `shell` only), `remote_control` (`{"enabled": false}` to turn it off, written by `remote-control` only), `awake` (`{"enabled": false}` to turn it off, written by `awake` only), `claude`, `max_runs` (2, processes at once), `max_minutes` (120, per turn), `keep_alive_seconds` (180), `worktree_setup` (per folder name: `include`, `link`, `script`, `timeout`; written by `setup` only) |
| `remote-setup/` | Each new worktree's setup script output (`<worktree id>.log`, mode 600) |
| `remote-runs/` | A process's settings file, its error output and the command its turn is on (for the hook), while it runs only |
| `remote-control.json` | Per session started from Lineup, its Remote Control session and link (the newest 500), to reattach the next process to |
| `remote-session-rules/` | Per session, the allow rules the user chose "always for this session" in the app; read for that session's next processes only |
| `remote-worktrees.json` | The worktrees this runner added (path, folder, branch, whether it made the branch, the sessions run there, the files its setup copied with their digests and the links it made): the only ones it may remove |
| `remote-archive/` | Each archive script's output (`<worktree id>.log`) and the folder it saves into (`LINEUP_ARCHIVE_DIR`, `<worktree id>/`); never removed by the runner |
| `remote.log` | Errors, one line each |

`tests/test_session_remote.py` runs it against a fake hub, with a stand-in for Claude Code
that calls its permission hook as Claude Code would; `tests/test_session_remote_shared_deps.py`
covers the shared folders' note, the command matching and the hook pair in a linked worktree;
`tests/test_session_shell.py` the shell commands (the switch, the folder, the time limit and
the stop of the whole group, the second confirmation, the transcript lines and what the
uploader sends of them).

## Tests

`tests/test_session_upload.py` runs the script against a fake Hub on localhost: line
conversion and its time on the worst shapes found, redaction and its time on text without
spaces, odd lines (lone surrogates, numbers out of range, wrong types), offsets, partial
lines, the gap answer, resets, batching, timeouts and pauses, the lock, the time budget
and the watchdog (a Hub that trickles), redirects and answers that are not the Hub's,
failing and refusing Hubs, transcripts that fail, a state of the wrong shape, file modes,
the token's origin, open sessions, pairing, status and Windows paths and line endings.
`tests/test_session_live_upload.py` runs the live state against the same fake Hub: what each
hook event says, the throttle, the cap, a hub without the route, a run from the app, and the
hooks installed and removed next to the user's own. `tests/test_redaction.py` runs the shared redaction corpus on this script's copy of the
rules and on the server's, checks the two copies are the same and that the script still
parses as Python 3.9.

```sh
ruff check . && ruff format --check . && pytest -q tests/test_session_upload.py tests/test_redaction.py
```
