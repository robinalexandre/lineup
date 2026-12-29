# Coding sessions

| | |
|---|---|
| **What it does** | Your coding agents' sessions (Claude Code, Codex CLI, Gemini CLI, OpenCode, GitHub Copilot CLI and Cursor, any one of them is enough: [Other coding agents](#other-coding-agents)), from every computer and from the coder, in the Lineup app: listed newest first with their repository, branch and pull requests, read as a transcript, searched by word, and the ones open now marked; Claude's plan on each session, its steps ticking as it works ([Claude's plan](#claudes-plan)); a terminal session's live state (working, needs you, done, failed) within seconds, its waits in Today's "Needs you" ([Live state of terminal sessions](#live-state-of-terminal-sessions)). Each session's estimated share of the Claude plan, its API-price equivalent and lines changed, and the plan's 5-hour and weekly gauges per computer ([The Claude plan and each session's cost](#the-claude-plan-and-each-sessions-cost)). Each computer's battery, CPU, memory, free disk and uptime, with a warning when the disk is almost full or the battery low while a session runs ([Computers at a glance](#computers-at-a-glance)). On the computers you turn on, also talked to from the app: a message to a session, a new session in a repository and a branch, its permission prompts and questions answered in the app ([From the app](#from-the-app)), one prompt raced by several agents and models in their own worktrees, compared side by side and one kept ([Racing agents on one task](#racing-agents-on-one-task)), a session started from an issue or a pull request on a base you choose ([Starting from an issue or a pull request](#starting-from-an-issue-or-a-pull-request)), and, where you allow it on the computer, a `!` shell command run in the session's folder, its output joining the transcript ([Shell commands from the app](#shell-commands-from-the-app)). |
| **What you need** | The hub for the Lineup app ([hub.md](hub.md)): `HUB_ENABLED=true` and `PUBLIC_URL`. On each computer, Python 3.9 or later and the uploader (`clients/session_upload/session_upload.py`) paired with the hub. To talk to sessions from the app: the runner beside it (`session_remote.py`), paired and turned on, and one of the agents on that computer. |
| **Settings** | `HUB_SESSIONS=true`; whether sessions are Pro is the rule set's kind `session` (`HUB_PRO_KINDS`, or the app's settings). All of them: [settings.md](settings.md#coding-sessions). Talking from the app has no setting: each computer is turned on in the app and on the computer. |
| **Check it works** | Add a computer from the app ([Adding a computer](#adding-a-computer)), work a minute in your agent, then `python3 -I ~/.claude/hooks/session_upload.py status --check`: it names the hub and the last send. The session shows in Lineup's Sessions. For the runner: `python3 -I ~/.claude/hooks/session_remote.py status`, then `run --once` with a message waiting. |
| **Verified** | The test suite only, against a fake hub for the uploader and simulated uploads for the hub. Ported from a private deployment where the uploader runs on several computers and the coder every day. The runner was tested against a fake hub and a stand-in for Claude Code that calls its permission hook. Against a real Claude Code (2.1.346, macOS), with the tests' fake hub: a new session started, a second message sent with "send now" interrupted the first turn in the same process and ran, the transcript kept each message's uuid (an interrupted one listed as dropped), and both ended `done`; a PNG sent with a message reached Claude, which named its colour; a Bash permission prompt went through the `PermissionRequest` hook in `-p` mode to the hub and the allow came back (the command ran); the live activity came through (tool lines, the reply's text as it streamed, the turn's end); an `AskUserQuestion` with three choices reached the hook (only once the run had `--permission-prompt-tool stdio`: without it the tool is not offered headless) and Claude got the choice back; "always for this session" on a `mkdir` prompt was taken (Claude Code's suggestions applied with destination `session`, the second `mkdir` asked nothing). Not seen working yet: the app answering a question or a prompt (the fake hub answered), a push reaching a phone, a runner killed mid-turn on a real computer, and the whole path with a real hub and the app. The runner's worktree removal was run in the tests against real git repositories (a bare remote, worktrees clean, changed, unpushed, made by hand) with a fake hub, never by a runner on a real computer yet. A new worktree's setup (copies, links, script, and the cleanup that takes the links away first) was run in the tests against real git repositories on macOS, a Node project's test passing with node in a new worktree through its linked `node_modules`; the Windows junction path only against a stand-in, never on Windows. The app's screens for it (web, iPhone, iPad, Mac) were tested against the Apple app's mock hub and the web app's test doubles only, never against a real hub and computer. The plan's gauges and the costs: the token and edit counts were checked against the shape of real transcripts (Claude Code 2.1.346) and the status line's `rate_limits` against Claude Code's documentation, in the tests only; the wrapper never ran as a real status line yet, and a headless run's `rate_limit_event` is read as the Agent SDKs document it, never seen from a real run. The live state of terminal sessions: the hooks' events as Claude Code's hooks reference documents them, run in the tests only (the uploader against a fake hub, the hub against simulated reports, the apps against their mocks); never run as real hooks of a real Claude Code yet, and the push never seen on a phone. Shared folders asking first: against a real Claude Code (2.1.346, macOS, `-p` with stream-json and `--permission-prompt-tool stdio`), the runner's `shared-guard` hook (run by the system's Python 3.9) sent `cd . && npm install left-pad --dry-run` to the `PermissionRequest` hook although an allow rule `Bash(npm install:*)` covered it, `echo ok` ran without a prompt, the command did not run on the hook's deny, and the `--append-system-prompt` note reached Claude; the same with the uploader's live-state hooks added as installed (async, `LINEUP_RUNNER=1`): the guard still asked and nothing else changed; with a stand-in `PermissionRequest` hook, not the runner with a hub and the app. Claude's plan: the parser on transcripts shaped as Claude Code 2.1.346 writes them (a to-do list, tasks numbered by their results), the runner on stand-in stream-json events, the apps against their mocks; never from a real run yet. Computers at a glance: each parser ran on recorded output of macOS, Linux and Windows as fixtures, and the whole probe on a Mac, where `pmset`, `vm_stat`, `sysctl` and `shutil.disk_usage` answered; the Linux files and the Windows ctypes calls never ran on a real Linux or Windows computer, the hub against simulated reports and a fake push, and the apps against their mocks; no push seen on a phone. Shell commands from the app: the runner ran them in the tests on a Mac (`/bin/sh`, its process group stopped at the time limit and on a stop, the second confirmation in a shared worktree) against the tests' fake hub; a real Claude Code (2.1.346, macOS) resumed a session after the runner had appended a command and its output to its transcript, and named both; the Windows path (Git's `sh`, `taskkill`) never ran on Windows, and the apps' `!` mode only against their mocks. A computer without Claude Code ([Other coding agents](#other-coding-agents)): on a Mac, in a scratch home folder with a real hub on the same Mac and a stand-in model server (no account signed in), the one line installed with only Codex there; the real Codex 0.180.0, in a terminal, showed working, needs you at its approval prompt (once its hook was trusted) and done, and was listed with its tokens; sessions of the real Gemini CLI, Copilot CLI 1.0.129 and OpenCode 1.19.6 were listed with theirs; the runner drove the real OpenCode and Codex, each listed once; `--uninstall` took everything out but the pairing. `launchctl` was a stand-in there (the background program was started by hand). Cursor was only checked against the keys of a real transcript; none of it on Linux or Windows; the apps against their mocks only. Racing agents: never run for real; the runner's worktree diff and model flags in the tests against real git repositories and a stand-in Claude Code with the tests' fake hub, the hub against simulated runners, the apps against their mocks. |

The hub keeps the sessions in `HUB_DIR/sessions.sqlite` (SQLite with full-text search);
the app reads them through the hub API ([hub-api.md](hub-api.md#8-sessions)). Nothing
reaches the hub unless a computer sends it: the server never reads a computer.

## Adding a computer

One code and one command per computer. In the app: Settings › Devices › **Add a computer**.
Give it a short name (`mac`, `laptop`), leave **Let Lineup drive its sessions** on if you want
to talk to its sessions from the app (from the iPhone or Mac app: a browser sets up sending
only), and the app shows one command. Paste it in a terminal on that computer and press
Return:

```bash
curl -fsSL https://agent.example.com/hub/v1/computers/install.sh | sh -s -- ABCDE-FGHJK
```

It works on macOS, Linux and Windows (in Git Bash); the computer needs Python 3.9 or later and
any of the [coding agents](#other-coding-agents), Claude Code or not. The code works once, for
ten minutes, and travels over HTTPS only. The command downloads the scripts from your hub into
`~/.claude/hooks` (the same folder on every computer, made when there is no Claude Code), checks
each against the digest the hub wrote in, pairs the computer, sends the last 30 days once and:

- **with Claude Code,** adds the hooks next to yours and wraps the status line;
- **with another agent, or no Claude Code,** starts a small program at login that sends their
  sessions as they go ([The background program](#the-background-program)); it is the runner's,
  and without the runner's pairing nothing can be driven here;
- **when you asked to drive its sessions,** pairs the runner, allows the folder you gave, turns
  it on, keeps it running at login and, where Codex is, adds the hook that lets Codex ask you in
  the app. **One step stays yours:** the next time you open `codex` it says a hook needs review
  (or type `/hooks`): trust Lineup's. Until then Codex never runs it.

([hub-api.md §8.11](hub-api.md#811-adding-a-computer-in-one-line)) The app's screen turns to
"Connected" as soon as the computer pairs. An agent installed later is found by itself, but for
Claude Code's hooks and Codex's: run the line again without the code.

**To take a computer out:** the same line with `--uninstall` in place of the code
(`curl -fsSL https://agent.example.com/hub/v1/computers/install.sh | sh -s -- --uninstall`)
stops the program, takes its hooks and the status line out of your agents' settings and removes
the scripts. Then remove the computer in the app. Its token and settings stay in
`~/.claude/session-upload`, which you may delete.

**On a Mac with the Lineup app:** Settings › Devices › **Set up this Mac** makes the code for
this Mac, copies the command and opens Terminal: paste it (⌘V) and press Return. The App Store
app cannot install anything on the Mac by itself (it runs in Apple's sandbox), so that last
step stays yours.

**Running it again is safe:** what is paired and still works stays as it is (no second device
in the app), the scripts and hooks are brought up to date, and the runner restarts on the new
script. To update a computer, run the line without the code
(`curl -fsSL https://agent.example.com/hub/v1/computers/install.sh | sh`), or get a new one
with **Set up again** on the computer's page.

Settings › Devices is one list of every phone, app and computer, this device first then by last
seen. Each row has an icon, chips for what it does (app, runs sessions, uploads sessions, kept
awake), its state and when it was last seen. A computer shows once, and with the Lineup app that
runs on it when the hub can tell: the app's `machine` is the computer's name (the name given to
"This computer is", or the one the Mac app's **Set up this Mac** takes, `this_device` on the
setup), never a guess from a name. The computer's page removes any part, the app too.

Verified: the installer and the bootstrap in the tests (the commands run and their order, a run
again pairing nothing twice, a revoked computer paired again, a damaged download refused, plain
HTTP refused) and the hub's routes. Run once on a Mac against a hub on the same Mac (sending
only, in a scratch home folder): the line paired, added the hooks, wrapped the status line and
checked; run again with the used code and without a code, it updated and the hub still listed
one device. Never run with a runner on a real computer, against a hub over HTTPS, nor on Linux
or Windows.

## Pairing a computer by hand

Without the app (with the agent's API token), or to see each step:
[clients/session_upload/README.md](../clients/session_upload/README.md#install-on-a-computer)
has them. Each computer holds its own `uploader` token (it sends that computer's sessions and
reads nothing) and, to be driven from the app, a `runner` token ([From the app](#from-the-app)).

**The coder** ([jobs.md](jobs.md)) carries the uploader and its hooks already, as the
machine `coder`, and the agent pairs it by itself ([The coder pairs by itself](#the-coder-pairs-by-itself)).
Every minute it also sends the jobs' sessions, whose hooks never run,
and where each of its sessions stands (running, waiting for you, silent, cut by a restart).
A job the agent closed (finished, failed or stopped) no longer waits for you: its session
stays in the list, shown as done once its pull requests are merged or closed, else at rest.

## What leaves a computer and what the hub keeps

- **Sent:** typed prompts, slash and `!` commands, Claude's text replies, each tool's name
  and a short label (its description, the file or the URL's host and path), questions and
  plans, the session's names (its `/rename`, AI title and agent name: [The session's
  title](#the-sessions-title)), the steps of Claude's plan ([Claude's
  plan](#claudes-plan)), branch (and the other branches it was on), folder and pull
  request links; with the uploader 1.1, each response's token counts, model and time, each
  edit's line counts, and the plan's windows the status line showed (numbers only, below);
  with the uploader 1.5, the output of a shell command you sent from the app, and only that
  output ([Shell commands from the app](#shell-commands-from-the-app)).
- **Never sent:** tool output of any kind (only whether it worked), the output of a `!` you
  type in a terminal, thinking, images (only their count), Claude Code's own framing.
- **Secrets** are masked twice with one rule set, `src/lineup_agent/redaction.py`:
  by the uploader before anything leaves (it carries a byte-for-byte copy;
  `scripts/vendor_redaction.py` keeps the two in step and a test fails when they differ),
  then by the hub. The rules fail closed: a value is masked unless it is known to be
  harmless, and an error while redacting masks the whole text. The shapes known to slip
  through are listed in `tests/fixtures/redaction/README.md`.
- **One computer, one machine name.** A token sends only for the machine it was paired
  with, and a session stays with the computer that first sent it.
- **Data, never instructions.** No tool of the assistant reads the sessions; the search is
  for you in the app.

The same rules guard the notes the agent and the app write to your notes repository: a
note holding a key or token shape is refused, and the app's free text is masked first.

## The session's title

Claude Code writes several names into a transcript: a `custom-title` line when you run
`/rename` (with an `agent-name` line beside it), and `ai-title` lines when it names the
session itself. The Sessions list shows one, picked by a single rule that the uploader and
the hub both run (`src/lineup_agent/session_titles.py`; the uploader 1.3 carries it byte for
byte, so every computer agrees):

1. your `/rename`, when it is readable;
2. else a readable AI title;
3. else a readable agent name;
4. else the first prompt you typed (or the first slash command when there is none);
5. when none of them is readable, the first that is there, in that order.

**Readable** means all of: at least two letters, of any script, once the redaction's masks
(`[secret]`) are taken out; letters and digits at least half of the characters, spaces
aside; no mark of a garbled name (a `�`, keys typed as `^[[A`, a paste marker `[200~`, or
UTF-8 read in the wrong encoding such as `Ã©` for `é`); and not a bare UUID or hex id.
Terminal sequences and invisible characters are dropped first, and the name is folded to one
line and cut at 120 characters. So a `/rename` typed with arrow keys, or a rename that was a
pasted token, gives way to the AI title, while a rename pasted with its terminal's paste
markers keeps its words.

A session started from the app with a title of its own keeps it, on the hub, in place of
steps 2 to 5: one started from an issue or a pull request shows its number and title
("#123 Export is slow", a Linear or Jira issue its key: "ENG-12 Crash on start"), and one
started from a pull request's review notes "Notes on #412 fix: …", never the long first
message the session was sent. Only your rename (in the app, or a readable `/rename`) wins
over it.

The real-shaped transcripts the rule is tested on are in `tests/fixtures/session_titles/`.
An older uploader sends only the winning name; the hub then applies the same rule to what it
has. A session's title in the search index follows the pick of its last upload.

## Renaming, pinning, archiving and annotating a session

While the hub lists `sessions_manage` in `GET /about`, every app (web, iPhone, iPad, Mac)
lets you keep a few things about a session on the hub. None of it is written into the
agent's transcript, except the rename:

- **Rename.** Your name wins over every generated title, and the list's search finds it.
  For a Claude Code session, the runner on its computer also writes it into the transcript
  as `/rename` does, so the terminal shows the same name (only with that computer's runner on,
  and not while the runner itself is running that session; it tries again at its next poll).
  A Codex session keeps the name on the hub alone. Renaming needs a trusted device, as
  sending a message does.
- **Pin.** A pinned session opens the list, whatever its age.
- **Archive.** An archived session leaves the list (the "Archivées" filter shows them, and
  the search still finds them) and comes back by itself with the next message, from the
  computer or from the app.
- **Delete.** The apps ask first. Only the hub's copy goes: the transcript on the computer is
  not touched, and the hub does not take that session back from the uploader. A trusted
  device only.
- **Note.** A Markdown note per session, kept on the hub and never sent to the agent. The row
  shows a note mark.
- **Done means.** One line saying what finishing this piece of work looks like. It shows on
  the session's row, and when you start a session from the app the agent reads it after your
  first message (`Done means: …`).

On iPhone the pin and the archive are swipes on the row, with the rename, the note and the
delete in its long-press menu; on the Mac and iPad they are in the context menu, and on the
web in the row's menu. An older hub shows none of it.

## Claude's plan

When Claude plans its work, the session shows the plan: each step, the one in progress, the
ones done, ticking as Claude works. Claude Code keeps a plan in one of two ways, and both are
read from its tool calls:

- **A to-do list** (`TodoWrite`): Claude writes the whole list each time it changes it;
- **Tasks** (`TaskCreate`, then `TaskUpdate` to start, finish, rename or delete one): each
  task keeps the number Claude Code gave it, read from the creation's result (`Task #4
  created successfully`), so a session that continues an earlier task list stays right.

Whichever changed last is the plan shown. One pure parser does it,
`src/lineup_agent/session_plan.py`; the uploader (1.4) carries it byte for byte and the
runner (1.2) uses the uploader's copy. Only the steps' words leave the computer (folded to
one line, at most 200 characters each and 50 steps, secrets masked as everywhere), never a
task's description.

- **From the transcript:** the uploader sends the plan as it stands with each batch, and the
  hub keeps the latest (a batch sent again after a gap never brings an older one back).
- **Live, for a session run from the app:** the runner reads the same tool calls from
  Claude Code's output and sends the plan with the live activity as soon as it changes
  ([hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app), "Live activity"); it
  becomes the session's plan at once, until the uploader's next batch replaces it. A runner
  sends it only to a hub that says it takes it, so an older hub sees nothing new.
- **In the app** (only while the hub lists `sessions_plan` in `GET /about`): a "Plan" strip
  above the transcript, "2 of 5 done" with what Claude is doing now ("Running the tests"),
  opens the steps, each with the shared status glyph: done, working for the one in progress,
  idle for those to come. A session that never made a plan shows nothing.

The real-shaped transcripts the parser is tested on are in `tests/fixtures/session_plan/`.
Not seen yet: a plan from a real Claude Code reaching a phone.

## Sub-agents, and where a session runs

A session that launches sub-agents (Claude Code's `Agent` / `Task` tool) shows them: on its
row in the list ("3 sub-agents · 1 working") and, above its transcript, a "Sub-agents" strip
that opens the tree of who launched whom. Each one has its state, what it was asked, its
size, its latest tool call ("Bash: Run the tests") and its own transcript.

The hub reads a sub-agent's state from the tool call that launched it, already uploaded with
the transcript, so nothing new leaves a computer: no result yet is *working* while the
session itself is live and *stopped* once it is not; a result is *done* or *failed*
([hub-api.md §8.3](hub-api.md#83-list-read-search), `SessionAgent`). Two limits: a state is as fresh as
the last upload, and a sub-agent sent to the background, whose call answers at once, reads
*done* while it still works. An older hub sends no state: the apps then list the sub-agents
flat, without a mark.

The list shows what needs you, then what works, then the recent sessions, newest first. "Group
by computer and repository", in its filter menu, draws a tree instead: computer, then
repository, then worktree or branch, with what needs you first at every level and each
session's share of the plan and cost on its row; a worktree is named on its branch's line and in the session's header,
and the session's folder is in its info.

Verified on the fixtures and the demo data only; not yet seen with a real hub's sub-agents on
a phone.

## The Claude plan and each session's cost

Both come from what Claude Code already computed on the computer: no extra request, no
model call, and only numbers leave it.

**Each session's cost and lines.** With the uploader 1.1 or later, each batch also carries,
per model response, its message id, its model and its token counts (input, output, cache
read, cache written for five minutes or an hour), and per file edit that worked, the lines
it added and removed (from the edit's patch, or a new file's line count): never a file, an
edit or a command. The hub sums them per session, sub-agents included, and prices each
model's tokens with one table, `src/lineup_agent/claude_prices.py` (the list prices of
Anthropic's, OpenAI's and Google's coding models, each with its source and the day it was
read; update a row there to reprice every session). The app labels the result an API-price
equivalent, never a bill: a subscription is not billed per session. A session sent before
its computer counted shows no figure, or one marked partial when only its end was counted;
a model missing from the table is counted but not priced. The other agents' tokens are counted
too where their transcript has them ([the table](#other-coding-agents)).

**Each session's share of the plan.** The windows belong to the account, so a session's
share is estimated: between two readings of a window, the hub splits how much it rose
across the responses written in between on the computers of that account, weighted by
their list price (an Opus answer counts more than a Haiku one), and each session sums its
parts ([hub-api.md §8.6](hub-api.md#86-the-claude-plans-limits)). A session no two readings
surround shows no share (never 0 %); one only partly covered is marked partial. Use outside
these sessions (claude.ai, a computer without the wrapper) lands on the sessions running at
the time, which is why it stays an estimate. Only Claude Code's sessions share it: another
agent may answer with a Claude model, which its own plan or key pays. Readings are kept 90 days.

**The plan's 5-hour and weekly windows.** Claude Code gives its status line the share of each
window used and when it resets (`rate_limits`, for a Pro, Max or Ultra plan, after the first
answer of a session). `clients/session_upload/statusline.py` wraps your status line to keep
those numbers in `~/.claude/session-upload/rate-limits.json`: your own command still runs,
with the same input, and what it prints is what Claude Code shows. The uploader's Stop hook
sends them to the hub when they changed, at most once a minute and every ten minutes while
they stay the same ([hub-api.md §8.6](hub-api.md#86-the-claude-plans-limits)). A session the
runner starts from the app reads them from Claude Code's own `rate_limit_event` instead.

**The Codex plan's windows.** A Codex rollout's `token_count` events carry the plan's own
`rate_limits` (`used_percent`, `window_minutes`, a reset as `resets_at` or `resets_in_seconds`):
the 5-hour window and the weekly one, told apart by their length. The uploader that reads a
computer's Codex sessions keeps the newest reading of each in
`~/.claude/session-upload/codex-rate-limits.json` and sends it with the same `PUT
/sessions/usage` under the source `codex`, as the session goes on
([the background program](#the-background-program), [hub-api.md §8.6](hub-api.md#86-the-claude-plans-limits));
the app shows it as a second strip, "Codex plan", under Claude's. Only numbers leave the
computer, nothing is asked of Codex, and Claude's gauges, shares and continuations never
read these. Not covered yet: several accounts per agent on a computer and switching
between them, and the stats card (agent time, sessions started, PRs opened).

```bash
cp clients/session_upload/statusline.py ~/.claude/hooks/statusline.py
python3 -I ~/.claude/hooks/statusline.py install    # wraps the statusLine of settings.json
python3 -I ~/.claude/hooks/statusline.py show       # what it wraps, what it saw last
python3 -I ~/.claude/hooks/statusline.py uninstall  # puts your status line back
```

`install` keeps a copy of `settings.json` next to it (`settings.json.before-statusline`).
To do it by hand: `python3 -I ~/.claude/hooks/statusline.py wrap "<your statusLine
command>"`, then set `statusLine.command` to `python3 -I ~/.claude/hooks/statusline.py`.
Without a status line of your own it prints nothing, as before.

**What the app shows** (only while the hub lists `sessions_usage` in `GET /about`):

- Above the Sessions list, the plan: each running window with a bar, its share and when it
  resets, the tightest first, and a "Near limit" chip once one reaches 80 %. Tapped, each
  computer's own windows and when they were seen. "Usage unavailable" when computers
  reported but no window is running now (a window past its reset says nothing, never 0);
  nothing at all while no computer ever reported.
- On each session's row, its share of the weekly quota first ("≈ 4 % of weekly quota", and
  of the 5-hour one while that window is the tightest), then "≈ $2.31 API equivalent" and
  "+120 −40"; on an iPhone the API equivalent waits in the session's info. Hovered or read
  aloud, each says how it was estimated. The session's header and info add the tokens, the
  shares and the API equivalent marked partial when they are, and the lines changed.

Not covered: extra usage credits (Claude Code does not report them to the status line), an
account on an API key (no plan windows), and a computer without the wrapper (its sessions
still get their cost).

## Computers at a glance

Each computer that runs the uploader or the runner also tells the hub how it is doing: its
battery (when it has one), CPU, memory, free disk and uptime. Sessions lists them under the
plan's gauges, each with when it was last seen, and warns when a disk is almost full or a
battery low while a session runs there ([hub-api.md §8.9](hub-api.md#89-computers-at-a-glance)).

- **What leaves the computer:** the system's name for itself (macOS, Linux, Windows), the
  battery's percentage and whether it charges or is plugged in, the CPU's busy share and
  number of cores, memory and disk as byte counts, the uptime and when it was measured. No
  process, file, volume, user or network name.
- **How often:** the uploader sends at the end of a run, the runner with its poll, at most
  every 15 minutes (a few times an hour) and with no more than a quarter second of work. The
  hub keeps the latest only. A hub without the feature answers `404` and the uploader asks
  again a day later.
- **How it is read**, standard library only, Python 3.9 or later, nothing to install:

| | macOS | Linux | Windows (native Python, as in Git Bash) |
|---|---|---|---|
| Battery | `pmset -g batt` | `/sys/class/power_supply/*` (the first system battery; a mouse or a headset is skipped) | `GetSystemPowerStatus` through ctypes |
| CPU | 1-minute load average over the cores (`os.getloadavg`) | the same | busy share between two `GetSystemTimes` readings a quarter second apart |
| Memory | `sysctl hw.memsize`, `vm_stat` (free, inactive, speculative and purgeable pages are available) | `/proc/meminfo` (`MemAvailable`) | `GlobalMemoryStatusEx` |
| Disk | free space of the volume holding your home folder (`shutil.disk_usage`: `statvfs`, `GetDiskFreeSpaceEx`) | the same | the same |
| Uptime | `sysctl kern.boottime` | `/proc/uptime` | `GetTickCount64` |

Every parser is a pure function of what the system printed, tested from recorded output of
each system. A figure that cannot be read (a desktop has no battery, a tool is missing, a
command takes more than three seconds) is left out and the others still go. A Python under
MSYS or Cygwin reports its disk only.

- **Warnings:** the disk is almost full under 5 % free or 2 GiB, the battery is low at 15 %
  or less and not plugged in. Each warns once, while a session is open on that computer (or
  the app drives one there), as a push in the sessions category, so the mute of a computer
  or of session pushes holds; it can warn again only after the figure went back past 8 %
  and 3 GiB, or 25 %, and fell again.
- **In the app** (only while the hub lists `computers_status`): under the plan, a "Computers"
  line saying how many computers reported and which warn; opened, each computer with its
  battery, CPU, memory, free disk, uptime and "seen 4 min ago". A computer that stopped
  reporting keeps its last figures with that age, never zeros. Nothing on a hub without the
  feature or while no computer reported. Each computer opens its page in Settings › Devices.
- **In Settings › Devices** (while the hub lists `computers_power`): the computers next to the
  paired apps, each with its state (session running, asleep, online, offline, last seen), the
  gauges, uptime, system, and the uploader's and runner's versions. **Wake** shows when the
  computer is in `WAKE_DEVICES` ([wake.md](wake.md)) and says whether it answered. **Sleep**
  shows when its runner says the computer allows it (below); the app asks first, and warns when
  a session runs there.

### Sleep from the app

Off by default, on each computer only: `python3 session_remote.py sleep allow` (`sleep deny`
takes it back, `sleep` alone says where it stands; kept in `remote.json`, which the hub never
writes). The runner must be on and running (`on`, `service install`), version 1.8 or later. A
trusted app's Sleep queues a request the runner's next poll carries; the runner refuses while
its switch is off or while one of its runs goes on and the user did not confirm, else tells the
hub it goes to sleep and runs the system's own command: `pmset sleepnow` on macOS, `systemctl
suspend` on Linux (systemd's polkit rules decide whether your user may), `rundll32.exe
powrprof.dll,SetSuspendState 0,1,0` on Windows (which hibernates instead while hibernation is
on: `powercfg /hibernate off`). A command that fails is told to the app with its exit code. A
request no runner took within a minute expires: a computer that comes back later does not fall
asleep then. Tested with the command stubbed; never run for real from this repository.

### Kept awake while a session runs

A laptop that goes to sleep stops a session started from the phone, so the runner (1.10 and
later) holds the system's own idle-sleep inhibitor for as long as it has a run, a shell command
or a worktree setup script going, and lets go when the last one ends or the runner stops:
`caffeinate -i` on macOS (tied to the runner's process with `-w`, so it ends with it), `systemd-inhibit
--what=idle` on Linux (around a `tail --pid` that ends with the runner), `SetThreadExecutionState`
on Windows (dropped by Windows with the process). Each is a fixed command or API call, never a
shell. A run that ended lets go at the runner's next poll, within 25 seconds.

On by default, switched on each computer only: `python3 session_remote.py awake off` (`awake on`
takes it back, `awake` alone says where it stands; kept in `remote.json`, which the hub never
writes). The runner says the switch with each poll and the computer shows "Kept awake while a
session runs" in Settings › Devices. Where no inhibitor can be had (no `caffeinate`, no
`systemd-inhibit`, or another system) the runner holds nothing and says so once in its log.

Only idle sleep is held. The display may still turn off, and what closing a laptop's lid does
stays with the OS: on battery, a closed lid still sleeps most laptops, whatever an application
asks. Sleep from the app (above) still sleeps the computer when you ask for it.

CPU is a load average on macOS and Linux and a sample on Windows, so the two are not the
same measure: both are the share of the machine in use now, read as "busy" or "calm".
The macOS free disk is what `df` shows for your home volume, which leaves out space the
system could purge.

## A session and its pull requests

A session often moves on from one pull request to the next, so it is linked to every one it
works on: those Claude Code linked in its transcript (a PR it opened), and, with the dev
activity on ([dev-activity.md](dev-activity.md)), the PRs whose branch it was on in a folder
of that repository (the default branches, `main` and the like, link nothing). Each PR row
and PR screen lists the sessions working on it; a session is named after its latest PR and
shows each PR's state. It counts as done with its PRs only once none is still open: merging
one while another is open does not end it. A PR the dev activity does not follow has no
known state, so a session linked to one is never counted as done
([hub-api.md §8.3](hub-api.md#83-list-read-search)).

### Fixing the links by hand

When the automatic linking got it wrong, link or unlink a PR yourself, from the session or
from the PR (only while the hub lists `sessions_pr_links_manual` in `GET /about`):

- **On a session**, "Lier une PR" picks one of the PRs the app already lists for that
  computer's repositories, or takes a number to type (the repository is the session's, or you
  choose it); each linked PR has "Délier", the ones the transcript or a branch found included.
- **On a PR**, "Lier une session" picks a recent session, and "Délier" sits on each session
  that works on it.
- Both are shown at once and put back, with why, when the hub refuses or cannot be reached.

What you said by hand wins over the automatic links and is kept: the next upload of the session
does not bring an unlinked PR back, nor drop a linked one. The last word on a PR stands. Any
paired app may do it: it changes no code and runs nothing, only which PRs a session shows.
A PR the dev activity does not follow can be linked too (as a GitHub PR), with no state: the
session is then never counted as done with it. Tested against the hub's test suite and the
apps' mocks; never used on a real hub and real sessions yet
([hub-api.md §8.8](hub-api.md#88-linking-a-session-and-a-pull-request-by-hand)).

## Live state of terminal sessions

A session you run in a plain terminal shows what it does now, within seconds: working, needs
you (a permission prompt, a question, a plan to approve, a sign-in), done or failed. The
uploader's `live` hook sends a small state each time Claude Code's hooks say it changed
([hub-api.md §8.7](hub-api.md#87-the-live-state-of-terminal-sessions)); sessions driven from
the app report through the runner instead (below), and the other agents through
[the background program](#the-background-program), which reads their transcripts.

| Claude Code event | State sent |
|---|---|
| `UserPromptSubmit` | working |
| `PreToolUse` of `AskUserQuestion` or `ExitPlanMode` | needs you (question, plan) |
| `PermissionRequest` | needs you (permission, with the tool's name) |
| `PostToolUse` | working (the prompt was answered; another tool of the same batch ending does not count) |
| `Notification`: `permission_prompt`, `elicitation_dialog`, `agent_needs_input`, `auth_storage_failure` | needs you (permission, question, input, auth) |
| `Notification`: `idle_prompt` after working, `auth_success` after a sign-in wait | done, cleared |
| `Stop` | done |
| `StopFailure` (Claude Code 2.1.335 and later) | failed; needs you (auth) for a sign-in error |
| `Interrupt` (2.1.335 and later), `SessionEnd` | cleared |

- **What leaves the computer:** the session's id, the state, the reason of a wait, the tool's
  name, the folder's name (as the transcript gives it) and the time. Never a prompt, a
  command, a message or a path.
- **Throttled and coalesced:** a change goes at once; the same state again only as a
  heartbeat (working every two minutes, the others every ten), at most 60 requests a minute.
  The hooks run in the background (`async`), so Claude never waits for them; a hook works 2
  seconds at most.
- **On the hub:** the latest state per session. Working lapses after 10 minutes without a
  hook (a long build in one tool call shows idle until it ends); a wait, done and failed
  after 12 hours; a session that ends or is interrupted is cleared.
- **In the app** (only while the hub lists `sessions_live_state`): the session's status
  glyph follows it in the list and the session's screen. A wait is also a row of Today's
  "Needs you", marked as informational: it says "Answer in the terminal" and cannot be
  answered from the app.
- **A push** when a wait lasted `HUB_SESSIONS_LIVE_PUSH_SECONDS` (60 by default), so you are
  not pinged at the keyboard: once per wait, in the `session_prompt` category, under the
  app's mutes (a muted repository or computer pushes nothing and its row stays, marked).
  A turn that ends (`Stop`: done; `StopFailure`: failed) pushes the same way, once per turn,
  after that delay and only if the session did not start working again: typing your next
  prompt at the keyboard cancels it. It follows [each device's rules](#when-a-session-ends).
- **A new session** shows in the list once its transcript is in: the first state change
  of a session never uploaded also sends its transcript.

To add the hooks, keeping yours: `python3 -I ~/.claude/hooks/session_upload.py hooks
install` (`hooks uninstall` takes them out again;
[clients/session_upload/README.md](../clients/session_upload/README.md#install-on-a-computer)).

**Not used: the status protocol (OSC 7501).** Claude Code 2.1.295 and later can write its
state (idle, working, blocked with a kind permission, question or auth, done, error) into the
terminal as `OSC 7501` sequences, for terminals that answer its query
([stablyai/orca](https://github.com/stablyai/orca), MIT, reads them in
`src/shared/program-status`). A hook cannot read them: hooks run with their output piped to
Claude Code, never on the terminal, and Claude Code writes the sequences only after the
terminal itself answered its query. Reading them means wrapping the terminal (a program
between the terminal and Claude Code, as Orca's own terminal is), which this uploader does
not do; the hooks above give the same states. The reasons sent use the protocol's kinds
(permission, question, auth) where they match. No code was ported.

## When a session ends

A session pushes when it asks for you (a permission prompt, a question, a plan, a wait in a
terminal) and also when a turn ends, so you need not watch it:

| Kind | When | State word first |
|---|---|---|
| `session.done` | A run started or continued from the app finished, or a terminal session's turn ended | "Done · Claude Code on mac finished" |
| `session.failed` | The run failed, or the terminal turn ended on an error | "Failed · …" |
| `session.stopped` | A run from the app was stopped | "Idle · …" |

Each opens the session and carries its title (the reason, for a failure). Once per turn.
Nothing is sent when another message of the session already waits or runs (a newer message
took over), for a `!` command, while an app shows the session (it read or polled it in the
last 30 seconds), or for a muted repository or computer (the row stays in Today). A
terminal session's turn pushes after `HUB_SESSIONS_LIVE_PUSH_SECONDS`, and not at all if you
type the next prompt first.

**Rules per device**, in Settings › Notifications of the Apple app and of the web app (shown
while the hub lists `sessions_alerts`; the web app sets each phone's or Mac's):

- a switch for each kind: **needs you** (prompts and waits), **done**, **failed** (a stop
  follows it);
- **only when I'm away from the computer**: nothing while the computer the session runs on
  says you are at it. Its runner (with the end of a run) or its uploader (with a terminal
  turn's end, and with its status every 15 minutes) reports the seconds since your last key
  or mouse event and whether the screen is locked (macOS and Linux with systemd; Windows
  reports nothing). You count as away when the screen is locked or the computer was idle for
  5 minutes. With no recent report the push is sent, never held back;
- **not for the session I'm looking at**: nothing about a session this device read or polled
  in the last 30 seconds.

By default every kind is on, away-only is off and "not for the session I'm looking at" is on.
Opening a session on one device, or answering its prompt, removes its delivered notifications
on the others. Not seen on a phone: the pushes and rules were run against the hub's tests and
the apps' mocks only, and the idle and lock probes on a Mac only (the Linux one from a fixture).

## From the app

Off by default, turned on per computer, twice: in the app (Sessions, the computer's
switch: `PUT /sessions/remote/machines/<machine>`) and on the computer itself
(`session_remote.py on`, a local file the hub never writes). A computer turned off on
either side receives nothing. The uploader's token stays as it was: it sends and reads
nothing, and never receives a command.

1. Add the computer with **Let Lineup drive its sessions** on, from the iPhone or Mac app
   ([Adding a computer](#adding-a-computer)): the one command pairs the runner, allows the
   folder you gave, turns it on on the computer and keeps it running at login (a launchd
   agent, a systemd user unit, a Windows scheduled task at logon, or, without administrator
   rights, a launcher in the user's Startup folder that starts the runner at once and at each
   logon; `service` says which). A computer already
   sending its sessions gets its runner the same way: **Set up again** on its page. More
   folders: `python3 -I ~/.claude/hooks/session_remote.py allow ~/dev/widgets` there. On a
   Linux server nobody logs in to, also run `loginctl enable-linger` once. By hand, and every
   command: [clients/session_upload/README.md](../clients/session_upload/README.md#the-runner).
2. Turn the computer on in the app.

**How it runs a session.** The runner opens the channel itself (a long poll on the hub
with its own token, kind `runner`): no port opens on the computer. For each message it
runs Claude Code headless:

- a message to a session: `claude -p --resume <session id>` in the folder the session
  started in;
- a new session: `claude -p --session-id <id the hub chose>` in the folder chosen, or, with
  a branch, in that branch's worktree (`<folder>/.claude/worktrees/lineup-<branch>`, made
  with `git worktree add` when the branch has none; the folder's own checkout is never
  switched). The session is listed under that folder's name, as every session in a
  `<folder>/.claude/worktrees/` worktree is, wherever the folder sits.

**Its worktrees go once their work is merged.** The runner keeps a record of the worktrees
it added (`~/.claude/session-upload/remote-worktrees.json`) and, every ten minutes, removes
one when nothing can be lost: no uncommitted change or untracked file, no ignored file that
a build does not make again (below), no commit that is on no remote, no Claude Code process
working in it or about to start in it, no message from the app waiting or running
for its sessions, and every pull request of those sessions and of its branch merged or
closed ([A session and its pull requests](#a-session-and-its-pull-requests)). Git removes it
(it refuses a dirty one too), and the branch goes with it when the runner made it. A
worktree or a branch you made is never touched, nor one outside a folder allowed here or
reached through a link. Otherwise it stays, and the app can list it with why
([hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app), "Worktrees").
`session_remote.py worktrees` lists them on the computer, `session_remote.py tidy` runs a
pass now. Of the files git ignores, only these go with a removed worktree, as anything a
build or an install makes again: whatever sits under `node_modules`, `.venv`, `venv`,
`__pycache__`, `.pytest_cache`, `.ruff_cache`, `dist`, `build`, `.next`, `target`, `.gradle`
or `DerivedData`, and the system's `.DS_Store` and `Thumbs.db`. Any other ignored file (a
local `.env`, notes) keeps the worktree (`ignored_files`). A branch whose remote copy was
deleted after the merge and pruned here counts as unpushed and stays.

**See it before it goes, and keep a copy.**

- **The preview.** Each pass reports every worktree to the hub with its verdict: what the
  next pass removes, and what it keeps with why (the reasons above, plus `archive_failed`).
  The app shows that list per computer (Settings › Sessions, "Worktree clean-up"). It is the
  same function as the pass itself (`tidy`), stopped before its last step: the preview is
  what the next pass does, unless something changed meanwhile (a commit, a session opened,
  a PR reopened). `session_remote.py tidy --dry-run` prints it on the computer and reports
  it too; it removes nothing and runs no script.
- **The removal switch is this computer's own.** `session_remote.py cleanup off` turns the
  removal into preview only: the runner still looks and reports every ten minutes, and
  removes nothing, until `cleanup on` (the default, as before). It lives in `remote.json`,
  which the hub never writes, and the runner reports where it stands on each poll. So you can
  read the preview first, and turn removal on once it lists what you expect.
- **An archive script, per folder, set here only.** `session_remote.py setup NAME
  --archive-script "cp -r notes ~/archive"` (any `sh -c` command; Git's `sh` on Windows;
  `--archive-timeout S`, 300 by default, 3600 at most; `--no-archive-script` takes it away).
  It runs in the worktree just before the runner removes it, after the hub said yes and the
  runner looked once more, with `LINEUP_WORKTREE`, `LINEUP_MAIN_CHECKOUT`, `LINEUP_BRANCH`
  and `LINEUP_ARCHIVE_DIR` (a folder of its own under `~/.claude/session-upload/remote-archive/`
  to save logs or untracked notes into), and is stopped with its whole process group at the
  timeout. Its output goes to `remote-archive/<worktree id>.log`. A script that fails or runs
  past its timeout keeps the worktree (`archive_failed` in the preview, the line in
  `remote.log`), and it is not tried again for an hour. A script that ends well is followed
  by the removal, which looks once more: a worktree the script itself changed is kept. The
  hub and the app can never set, change or run the script, nor the switch; the script is
  your own code, run with your account's rights, like the setup script.

**A new worktree is ready to work.** Before Claude Code starts in a worktree the runner just
added, two things happen, set per folder on the computer only (`session_remote.py setup
<name>`, kept in `remote.json` under `worktree_setup`; the hub cannot set or turn on any of
them):

- **`.worktreeinclude`.** The ignored files of the main checkout that its
  `.worktreeinclude` (at the folder's root, `.gitignore` syntax) names are copied in: a local
  `.env`, `config/*.local.json`, a `secrets/` folder. Only ignored files (a tracked file
  comes with the branch), only plain files inside the checkout (a link is never followed),
  never over a file the worktree already has, never under `node_modules` and the other
  folders an install makes unless a line names that folder, at most 500 files and 50 MB.
  A line with a `..` part, a `~`, a drive letter or a backslash is refused (logged); a
  leading `/` anchors a line to the folder's root, as in `.gitignore`, and never names a
  path of the computer. On by default; `setup <name> --no-include` turns it off.
- **Shared folders**, only when the folder has no setup script. Each `node_modules` and
  `.venv` git ignores in the main checkout is linked into the worktree (a symbolic link; on
  Windows a junction when links need rights
  the account lacks, else skipped with a log line), when that is safe: a real folder of
  the checkout, nothing at that path in the worktree, its project on that branch, the
  files it was installed from the same on both sides (`package.json` and the npm, Yarn,
  pnpm or Bun lockfile; `pyproject.toml`, `setup.py`, `setup.cfg`, `requirements*.txt` and
  the uv, Poetry, Pipenv or PDM lockfile), and for a `.venv` no editable install of the
  checkout (the worktree would run the main checkout's code). git sees a link as a file, so
  a rule like `node_modules/` does not ignore it: the runner then adds `/node_modules` to the
  repository's `.git/info/exclude` (shared by its checkouts, where that folder is ignored
  already). The folder is shared, not copied: whatever acts on `node_modules` or `.venv`
  in the worktree acts on the main checkout's. `npm ci` there empties the main checkout's
  `node_modules` through the link (seen with npm 10, Node 22), and so would a `pip install`
  into the `.venv`, an `rm -rf node_modules`, or a session that adds a dependency. So a
  run in a worktree with at least one such link is told, and asks first (see "Shared
  folders ask first" below). `setup <name> --link web/node_modules` names the folders
  instead, `--no-link` shares none; a setup script installs in the worktree instead.
- **A setup script**, only when you set one for that folder on this computer: `setup
  <name> --script "npm ci"` (any `sh -c` command; Git's own `sh` on Windows). With a
  script, no folder is shared: the script installs into the worktree's own folders
  (`setup` refuses `--link` with a script). It runs in
  the worktree with `LINEUP_WORKTREE` and `LINEUP_MAIN_CHECKOUT` set, for 600 seconds at
  most (`--timeout`, up to 3600), stopped with its whole process group at the timeout or a
  stop from the app; its output goes to `~/.claude/session-upload/remote-setup/<worktree
  id>.log` and how it ended to `remote.log`. A script that fails is logged and the session
  starts all the same. What the script runs from the branch's files (an install's
  scripts, a `scripts/setup.sh` you point it at) is that branch's code. `--no-script` takes
  it away; `disallow` drops a folder's settings, as does `allow` of another folder under the
  same name.
- **The repository's own setup file** (runner 1.16, feature flag `repo_setup` in the agent's
  `supports`): a repository may commit `.lineup/worktree.yaml` with `setup` and `archive`
  scripts, their `timeout` and `archive_timeout`, shared folders (`link`), the
  `.worktreeinclude` switch (`include`) and sparse presets (`sparse`). It is **data until you
  approve it on the computer**: `session_remote.py setup <name> --approve-repo-file` shows the
  file as the runner last met it (else as committed in the main checkout), in full, and
  approves exactly those bytes, bound to their SHA-256; `--revoke-repo-file` takes it back. A
  file that changes (any byte) is not approved any more: nothing in it runs, the runner logs
  it, and the rights page says "Repository setup changed, approve on the computer". The file
  is read from the new worktree's committed revision (`git show`), never from the working
  tree, only as a plain file of at most 16 KiB; its scripts run as `sh -c` like your own and
  what you set on this computer (`--script`, `--link`, ...) wins over it. A worktree for a
  pull request head that may come from a fork never reads it. It is parsed by hand with the
  standard library, as a small subset of YAML: plain keys, scalars, `[a, b]` and `- item`
  lists, `|` blocks and one level of mapping, with no anchor, alias or tag.
  ```yaml
  setup: |
    npm ci
  archive: ./scripts/save-notes.sh
  link: [node_modules]
  sparse:
    web: [web/lineup, docs]
    api: [src/lineup_agent]
  ```
- **Sparse presets, chosen at session start.** Each `sparse` preset of an approved file is
  offered for that folder (`repos[].sparse` of the runner's poll, names only). A start with
  `base.sparse` names one; the runner then runs `git sparse-checkout set --cone` with that
  preset's folders in the new worktree, before the copies and links. The hub takes it only
  from a runner that supports `repo_setup` and offers that preset; a preset the approved
  file does not name, or of a file not approved, is ignored with a line in `remote.log`. New
  session offers the folder's presets on the web, iPhone and Mac ("Folders to check out",
  the whole repository by default), and nothing when the hub, the runner or the folder has none.
- **Variables from the keychain, `op` or a file, set on this computer only.** `setup <name>
  --env NAME=keychain:SERVICE` (macOS Keychain, or `secret-tool` on Linux), `--env
  NAME=op:op://vault/item/field` (1Password's `op read`) or `--env NAME=file:/path/outside#KEY`
  (a dotenv file outside every allowed folder); `--no-env NAME` removes one. The values are
  read when a run starts (kept 30 seconds in memory), with a fixed argv and no shell, and go
  into the environment of the setup script and of the agent's process, never into the
  worktree, the settings file, the log, the hub or the transcript lines the runner writes; a
  script's output file has each value replaced by `***`. A name that would hijack a process
  (`PATH`, `HOME`, `LD_*`, `DYLD_*`, `GIT_*`, `LINEUP_*`, ...) is refused. The rights page
  lists the names only ("Repository setup"), never a value or where it comes from. A pull
  request head that may come from a fork gets none. An agent that is told to print its
  environment can still write a value into its own transcript: give a run only the variables
  its task needs.

The cleanup knows what the setup made: a copied file still as copied, and a shared
folder's link, do not keep a worktree, and the links are taken away as links before
`git worktree remove` runs (and put back if git keeps the worktree), so the main checkout's
folder behind one is never reached. A copied file changed in the worktree keeps it
(`ignored_files`).

The message goes in on standard input, never on the command line, so nothing typed is read
as an option or by a shell: Claude Code runs with `--input-format stream-json
--output-format stream-json --replay-user-messages`, and each message is one JSON line,
its text and its images (each checked again on the computer: a PNG, JPEG, GIF or WebP by
its own bytes, 3.75 MB at most) as content blocks. The command line holds fixed flags and
checked values only: the session id, the permission mode (`auto`, `default`,
`acceptEdits` or `plan`; never one that skips every check) and a settings file of the run's
own. The reply comes back through the uploader, which the runner calls every 20 seconds
while a run lasts and as each message ends; the transcript is redacted as always.

**Auto mode, the default.** The app's mode pickers start on **Automatic** (`auto`): Claude
Code's own auto mode (`--permission-mode auto`), where its classifier checks each call
before it runs and blocks what looks risky (a destructive command, data sent out, a change
past the task), and Claude tries another way. Nothing waits for you, subagents included,
so a session no longer stalls on a prompt nobody sees. What the classifier would still
put to a person reaches the app through the same `PermissionRequest` hook as before, and
questions (`AskUserQuestion`) and plans (`ExitPlanMode`) always do. The other modes stay
in the picker; `bypassPermissions` and `dontAsk` are refused by the hub and the runner. A
run that asked for auto mode and that Claude Code started in another one (auto mode off by
a managed policy or a setting, a plan or a model without it) says so once in the live
activity, and its prompts come to the app as in `default`. Backward compatible both ways:
a request without a mode still means `default` (an older Apple app leaves the field out for
it), an older app never sees `auto`, and an older runner (before 1.9) that cannot take it
gets `default` instead, never more access. An automation's run that read others' words (an
event's facts) starts in `default` instead of `auto` or `acceptEdits`.

**Remote Control.** Every Claude Code session the runner starts or continues also opens in
claude.ai/code and the Claude app, under Claude Code's Remote Control, named
`Lineup · <folder> · <branch>`: you can watch it and type in it there, and Lineup keeps its
transcript, live activity, prompts and messages. `claude --remote-control` is for a
terminal and `claude remote-control` is a server of its own, so neither fits; the runner
asks its own process instead, with the stream-json control request that `/remote-control`
sends in a terminal (the coder's jobs use the same one, [jobs.md](jobs.md)), right before
the first message, without waiting for it. The remote session is kept on the computer
(`~/.claude/session-upload/remote-control.json`) and the session's next process reattaches
to it, or opens a fresh one when it expired. The session's link in the Claude app, and
nothing else of the remote session, goes to a hub that says it takes it (the poll's
`activity_kinds` lists `remote_control`); the hub keeps it only when it is an `https` link
on `claude.ai`, and Lineup then shows "Open in the Claude app" in the session's header, on
the phone, the Mac and the web. An older hub is told nothing and shows no link. A turn typed in the Claude app keeps the
process alive while it runs. It needs Claude Code signed in with a claude.ai account
(`claude auth login`); with an API key, a setup-token, or Remote Control off by an
organization's policy, the request fails, the runner logs it in `remote.log`, and the
session runs in Lineup only, as before. On by default; `session_remote.py remote-control
off` turns it off on that computer (kept in `remote.json`, which the hub never writes), and
the runner reports it in its agents' `supports.remote_control`. Limits: the process ends 3
minutes after its last turn, and the session then shows idle in the Claude app until the
next message from Lineup reattaches it; never run against an organization whose policy
locks Remote Control.

**Each message once.** The hub gives every message a uuid, and the runner writes it to
Claude Code under that uuid; Claude Code echoes it when it takes the message and keeps it
in the session's transcript (`~/.claude/projects/…/<session>.jsonl`). When the runner
restarts in the middle of a run, the hub queues the message again with the same uuid, and
the new runner looks for it in the transcript first: there, the message is marked done and
never sent twice; absent, it is sent again under the same uuid. A message whose session
is still being written by a process the new runner did not start (the old Claude Code,
finishing its turn) waits as `open_in_terminal` until that process ends.

**A message while Claude works.** The stdin stays open while a run lasts, so a second
message to the same session goes into the same process: Claude Code queues it and takes
it after the turn under way. "Send now" in the app (`now`) first sends the interrupt
request of Claude Code's control protocol (what the Agent SDK's `interrupt()` sends):
the turn stops, and the new message starts the next one. The process then stays 3
minutes (`keep_alive_seconds` in `remote.json`, `0` to end at once) so a follow-up starts
without Claude Code's startup; it ends sooner when the session opens in a terminal. A
message in another permission mode waits for a new process. Limit: stopping one message
from the app stops its process, so every message still open in it ends `canceled` too.

**Live activity.** While a run lasts, the runner also reads Claude Code's own output
(`--include-partial-messages`) and tells the hub, at most once a second, what Claude is
doing: a line per tool call ("Running Bash: npm test", "Editing src/app.py"), the reply's
text as it streams, and each turn's end. The app shows it on the session at once, without
waiting for the uploader. Everything is redacted on the computer and again on the hub, and
a reply still streaming is sent only up to its last whole word, so a key being written
never leaves half of itself before the redaction sees all of it. Tool output and thinking
never leave, as for the transcript.

**Permission prompts and questions.** That settings file adds a `PermissionRequest` hook
for the run: each prompt Claude Code would show goes to the app with what it is about (the
command, the file and the edit, the plan), redacted on the computer and again on the hub,
and waits for your answer up to 30 minutes. No answer, a hub out of reach, anything
unexpected: the hook denies. What the computer's own Claude Code settings already allow
(its `permissions.allow` rules) runs without asking, as it would in a terminal.

- **Questions with choices.** `AskUserQuestion` goes the same way: the app shows its
  choices (checkboxes for a multiple choice) and your answers go back as Claude's answers.
  A headless run offers that tool, and `ExitPlanMode`, only when Claude Code has a host
  for its prompts, so the runner starts it with `--permission-prompt-tool stdio`; the hook
  answers first, and nothing is ever answered on that channel itself.
- **Always for this session.** Next to Allow and Deny, the app offers what Claude Code
  itself suggests with the request (an allow rule such as `Bash(npm test:*)`, a folder,
  accepting edits), kept by the runner to this session: never written to a settings
  file, a folder only inside the allowed ones, no mode but `acceptEdits` (and none from
  auto mode, where it would only bring the prompts back). The process
  stops asking for it, and the allow rules start the session's next processes too (a
  file per session in `~/.claude/session-upload/remote-session-rules/`); another session
  still asks. What applies is exactly what the app showed (at most 10 lines, none changed
  by the redaction, bound to the answer by a digest); a rule for a whole tool says "every
  call" and flags the prompt as risky.
- **Risk.** Each prompt says whether what it would run looks hard to undo or reaches past
  the computer (a recursive delete, a force push, `reset --hard`, `DROP TABLE`, a publish
  or a deploy, `sudo`, a write to `.env`, and similar: the list is in
  [hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app)), and the app then
  preselects Deny. A hint: you decide.
- **Shared folders ask first.** In a worktree where the runner linked `node_modules` or
  `.venv` from the main checkout (and only there: a session without links is unchanged),
  Claude Code starts with a fixed extra instruction (`--append-system-prompt`): those
  folders are shared with the main checkout, so it must not install, upgrade or remove
  dependencies, or delete them, without asking first. The runner also enforces it: a
  `PreToolUse` hook of the run (`session_remote.py shared-guard`) makes every Bash command
  that would change them ask, even when the project's allow rules would let it run, and
  the prompt reaches the app through the `PermissionRequest` hook as any other, flagged
  risky with the reason "changes node_modules/.venv shared with your main checkout". What
  asks: npm, pnpm, yarn and bun `install`/`i`/`ci`/`add`/`remove`/`rm`/`update`/`up` and
  their aliases (`npm --prefix x install`, `yarn workspace a add b`, a bare `yarn`, `npm
  audit fix` included), `pip`/`pip3`/`python -m pip` `install`/`uninstall`, `uv add`,
  `uv remove`, `uv sync`, `uv venv`, `uv pip install`, `poetry install`/`add`/`remove`/
  `update`/`sync`, `pipenv install`/`uninstall`/`sync`, `python -m venv .venv`, and `rm`,
  `mv` or `find -delete` on a path through `node_modules` or `.venv`, anywhere in a line
  (`cd web && npm i`, `;`, `|`, `$(…)`, `bash -c "…"`, `sudo`, `env`, `xargs`). A line it
  cannot read (a quote left open, a command substituted inside quotes) asks when it
  mentions one of those tools or folders. "Always for this session" works as for any
  prompt: Claude Code's own suggestion when it has one, else that exact command; the hook
  then lets what the app allowed for the session through, and nothing else. Not caught: a
  script or a `make` target that installs, `uv run` or `poetry run` syncing the
  environment, an Edit or Write of a file under those folders. If the hook cannot start at
  all (Python missing), Claude Code goes on with the project's rules.
- **A push** when a prompt or a question has waited 20 seconds and no app is looking at
  that session (no app asked about it in the last 30 seconds): one per prompt, through the
  hub's pushes ([hub-api.md §11](hub-api.md#11-push-notifications)), category
  `session_prompt`.
- **A push when the turn ends** ([below](#when-a-session-ends)): done, failed or stopped.
- Limit: if the hook itself cannot run (Python missing, a crash), Claude Code waits for
  an answer the runner never gives, and the run ends at its time limit.

**Which folders.** Only the folders allowed on the computer (`allow`): a new session starts
in one of them, and a message goes only to a session that started inside one (links
resolved). The app sees their names, never their paths.

**The folder's own settings apply, and the app shows them.** A run applies the project
settings of its folder (`.claude/settings.json`, `.claude/settings.local.json`: their
permission rules, their default mode and their hooks) exactly as when you run `claude`
there yourself, a branch checked out from the remote included. A headless run shows no
trust prompt, so each run tells the hub, as it starts, the rights it gets there: every
allow, ask and deny rule, the default mode, the run's own mode, and every hook (event,
matcher, command), each with the file it comes from, plus the hooks the runner adds itself
(and, in a worktree with shared folders, its ask on what would change them).
They are redacted like everything else, and the app shows them on a page of the session
(`GET /sessions/<id>/rights`, [hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app)).
Allow only folders whose settings and remotes you trust.

**A session open in a terminal** cannot take a message from outside, and a second process
writing the same transcript would lose messages. So the message waits (`held:
"open_in_terminal"` in the app) until that terminal session ends, then runs as a resumed
headless run. With runner 1.20 the app offers to close it for you, after saying what it does
([hub-api.md §8.17](hub-api.md#817-a-sessions-queue-under-the-users-hand)): a plain message
waits for the end of the turn in the terminal, "Send now" closes Claude Code there at once and
cuts the turn, its sub-agents and its background commands. Either way the session goes on from
the app with all it knew; `claude --resume` picks it up in a terminal again. Only a Claude Code
you started by hand in a terminal is closed, never an editor's, and never by force. Two
messages to one session go to one process, one turn after the other; a computer runs two
processes at once by default (`max_runs` in `remote.json`). A process stays three minutes for a
follow-up; one with nothing left to do (no turn, no background task) ends sooner when another
session waits for its place.

**While the computer is away**, a message waits on the hub, 48 hours by default (the app
may choose 1 to 168): asleep or offline, the computer gets it when it asks again. Past
that it expires and never runs. A run lasts at most 120 minutes (`max_minutes`).

**Only your own messages.** The queue is fed by the app's token only: no tool of the
assistant, no chat, mail, page or session text can send a message or start a session (one
module writes the queue, and a test checks nothing else can reach it). The one other way in
is an [automation](automations.md) you created and turned on from a trusted device: on its
schedule or its event it starts a new session in the folder you chose, through the same
module and the same checks (both switches on, a runner paired, a mode that never skips a
prompt; a run started by an event always asks before acting, and gets only the event's
facts, never its text). And only a trusted
app drives a computer: the iPhone or Mac app paired with a trusted code, or the web app
after a passkey check, as for the position history ([location.md](location.md)). A
browser without that check, or an app paired with a browser's code, may read and cancel,
and turn a computer off, but never send, start, answer a prompt or turn a computer on. A
runner's pairing code comes from the agent's token or a trusted native app only.

**From the Pull requests and Pipelines screens.** With the dev activity on too
([dev-activity.md](dev-activity.md#sending-a-failure-to-the-prs-session)), a failed check,
a review comment, a conflict or a failed run can be sent to the session of its branch in
one tap. The hub writes the message from what the PR shows (the failed job and its log's
tail, the comment with its file and lines, the base branch), others' words quoted as data,
and finds the newest session on that branch in that repository on a computer turned on; with
none, the app offers to start one there. The app shows the message first and sends it only
when you tap, through the same queue, once
([hub-api.md §8.5](hub-api.md#85-a-pull-requests-or-a-runs-news-sent-to-its-session)).
Your review notes pinned on a PR's diff go the same way, all the unresolved ones in one
message ([dev-activity.md](dev-activity.md#review-notes-pinned-on-the-diff)), and so can
several failed checks, comments and the conflict of one PR, ticked and sent as one numbered
message ([dev-activity.md](dev-activity.md#several-items-at-once-and-auto-merge)).

**The coder** runs the same runner (`coder/entrypoint.sh`), paired, turned on and given its
repositories by the agent ([below](#the-coder-pairs-by-itself)). Not run for real yet; the
coder's own permission hook (which asks in the chat) also runs there.

#### The coder pairs by itself

With the hub on, `PUBLIC_URL` in https and the coder in the stack (`CODER_URL`), the agent
pairs the coder's uploader and runner with the hub, as the machine `coder`, with no
command: it mints one code for each in process and hands them to the coder over the
internal network with `CODER_TOKEN` (`POST /pairing`). The coder never gets the agent's
token. It pairs what is not paired yet, turns the runner on and allows each repository
cloned in `/work/repos` under its folder name, the first one alphabetically being the
default. It tries again every few minutes until both are paired (the coder may start after
the agent), then once an hour to allow the repositories cloned since; a repository you took
back with `disallow` stays out.

It never redoes a pairing: the coder pairs only when it holds no token, so one you made by
hand, or one you revoked from Settings, Computers, stays as it is. To pair again after a
revoke, delete `runner-token` (and `token`) in the coder's `~/.claude/session-upload`
folder and restart the agent. `CODER_AUTO_PAIR=false` turns it all off: pair by hand then
(`scripts/dc exec coder python -I /app/clients/session_upload/session_upload.py pair --url
… --code …`, the same with `session_remote.py` and `--machine coder`, then `allow` and
`on`). With `PUBLIC_URL` in plain http the coder's clients refuse the address (https
only): pair by hand there too.

### Shell commands from the app

Now and then you want to run one command yourself in a session's folder (`git status`, the
tests, a lint) without asking Claude: Claude Code's own `!` mode, from the app. Off by
default, and on only where you turn it on, on the computer itself:

```bash
python3 -I ~/.claude/hooks/session_remote.py shell on     # off: shell off; show: shell
```

It comes on top of the two switches above (the app's and `session_remote.py on`), in
`remote.json`, which the hub never writes; the runner tells the hub where it stands on each
poll, and the app shows the `!` mode only for a computer that said `on`. A computer that has
not turned it on refuses: the hub queues nothing for it (`409 shell_off`), and its runner
refuses again on its side, in words ("Shell commands are off on this computer…").

- **Only typed, only confirmed, only from a trusted app.** In the session's composer, `!`
  switches to a shell command. Sending shows the exact command again, the computer, the
  folder and the time limit, and nothing leaves until you confirm. Only the trusted apps
  that may drive a session can send one (the iPhone or Mac app paired with a trusted code,
  the web app after a passkey check). Nothing the app reads (a page, a mail, an issue, a
  transcript line, a push, a link) ever fills in or sends a command, and no tool of the
  assistant reaches the queue.
- **Where it runs.** In the folder the session works in, by the same check as a message: the
  session's transcript on this computer, inside a folder allowed here. That folder is the
  command's working directory. It is a shell (`sh -c`, Git's `sh` on Windows): a `cd` inside
  the command moves that command, nothing after it, and the command can read or write
  anything your account can, as a terminal would. Allow only folders you trust, as for the
  sessions themselves.
- **How long.** 60 seconds by default, 600 at most (chosen in the app). At the limit, or on
  Cancel in the app, the whole process group is stopped (Windows: the whole process tree,
  `taskkill /T`), as for a setup script. A command waits for its computer an hour at most.
- **One at a time.** A command waits while a message of the same session runs, and while the
  session is open in a terminal; a Claude Code process kept a few minutes for a follow-up is
  ended first, so the next message starts from the transcript holding the command. A
  command the runner lost (it restarted mid-run) is never run again: it ends `failed`.
- **Shared folders ask a second time.** In a worktree whose `node_modules` or `.venv` is a
  link to the main checkout's ([A new worktree is ready to work](#from-the-app)), a command
  the shared-folder guard would catch (an install, an upgrade, a removal, an `rm` of those
  folders: the list above) waits for a second answer in the app, a prompt flagged risky with
  the reason "changes node_modules/.venv shared with your main checkout", Deny chosen, and no
  "always for this session". A no, or no answer in 30 minutes, and it never runs.
- **Into the session, as Claude Code's `!` records it.** The runner appends the two lines
  Claude Code's own `!` mode writes to the session's transcript: the command (`<bash-input>`),
  then its output (`<bash-stdout>`, `<bash-stderr>`), chained after the last message. So the
  transcript in the app shows the command and its output, and Claude reads both at its next
  turn, as after a `!` in the terminal: that output is then part of what Claude reads, so a
  command printing text written by others (a web page, an issue) hands those words to Claude.
  Of the output, the first 4 KB and the last 20 KB of stdout and the first 2 KB and last 4
  KB of stderr are kept (30 000 characters at most, a line saying what was cut). The runner
  marks these two lines, and the uploader sends this output, and no other `!` output,
  redacted by the same rules as everything else, then redacted again by the hub.
- **How it ended** shows on the command in the app: "exit 0 in 2 s", "exit 1 in 3 s",
  "stopped after 60 s", "Stopped from the app.", or why it could not run.
- **On the session's rights page:** whether shell commands are on for its computer, where
  they run, the default and longest time limit, how much output is kept, and the second
  confirmation in a shared worktree.

Why the transcript and not a message of the hub's own: it is where `!` puts its output, so
Claude sees it exactly as after a terminal `!`, and the uploader's ordering, offsets and
redaction stay the only way anything reaches the hub's copy of a session. Checked against a
real Claude Code (2.1.346): a session resumed after the runner wrote such lines, and Claude
named the command and its output.

### Quick commands, the resume line and each computer's version

Three small tools from the computer's side, none of them a new way to run anything.

- **Saved quick commands** (feature `sessions_quick_commands`, listed with `sessions_shell`):
  a list per repo, such as `npm test` or `git status`, kept on the hub (12 a repo, 100 repos,
  a label of 40 characters). They sit as chips above the `!` box of a session of that repo.
  A chip only fills the box: tapping one shows the same confirmation as a typed command (the
  exact command, the computer, the folder, the time limit), and it runs through
  `POST /sessions/remote/shell` with every rule above: the computer's own shell switch, a
  trusted app, the shared-folder second answer. The hub has no route that runs a saved
  command, so a saved list can never bypass them. Any trusted app edits the list (the
  iPhone, iPad or Mac app, or the web app after a passkey check); any paired app reads it.
- **Copy resume command:** on a session, "Copy resume command" puts the line to continue it
  in a terminal on its computer: `cd '/Users/x/dev/widgets' && claude --resume <id>` (a
  Windows folder is double-quoted), or `claude --resume <id>` alone when the folder is
  unknown. There is no "Open in Terminal": the Mac app is sandboxed and Lineup cannot reach
  a terminal on any computer, so it only copies.
- **Each computer's version:** the uploader sends its version with its status
  ([hub-api.md §8.9](hub-api.md#89-computers-at-a-glance)) and the runner with each poll.
  The hub knows the versions it expects (`EXPECTED_UPLOADER`, `EXPECTED_RUNNER` in
  `hub_computers.py`, raised with the clients' own version) and the app shows "Needs update"
  on a computer whose uploader or runner is older, with where to update it
  ([clients/session_upload](../clients/session_upload/README.md)). A version that is not
  known (an uploader older than 1.6 sends none) is shown as nothing, never as outdated.

### Other coding agents

Claude Code is not needed: a computer with any one of these agents works on its own. What each
gives from a plain terminal:

| | Listed, with its transcript | Tokens counted | Working, done, failed | Needs you, from a terminal |
|---|---|---|---|---|
| Claude Code | yes | yes, priced | its hooks, at once | yes |
| Codex | yes | yes | its transcript | an approval, through Codex's hook, on a computer Lineup may drive |
| Gemini CLI | yes | yes | its transcript | no: its transcript does not say it waits |
| GitHub Copilot CLI | yes | yes | its transcript | no, the same |
| OpenCode | yes | yes | its database | no, the same |
| Cursor (its editor's agent and its CLI) | yes, where it writes one | no: its transcript has none | its transcript | no, the same |

A model of the price table is priced whichever agent used it, the others are only counted. A
question or a plan waiting in a Codex terminal shows as working.

#### The background program

Claude Code tells of its sessions by its hooks. The others have none that cover it, so the
program kept running at login (the runner's, [Adding a computer](#adding-a-computer)) looks every
15 seconds at the date and size of their transcripts, and reads only one that changed. What a
transcript's last lines say (a turn begun, an answer finished, an error, a stop) goes to the
hub as the session's live state; what it gained is sent when a turn ends, and at most every 45
seconds in between, with Codex's plan gauges. Nothing changed: nothing is read or sent. A script's
run (`codex exec`, `opencode run`) and sub-agents are no news, and the runs of the knowledge base
curator (folders named `kb-curation-…`) are not sent at all; Gemini CLI and Copilot CLI do not
write that a run was a script's (`-p`), so those count as yours. Only the transcripts of the last
day are looked at each time, all of them every ten minutes. It does this on a computer that only sends its
sessions too, and while the runner is `off`; `service uninstall` stops both.

#### Driving them from the app

The uploader and the runner drive the
[Codex CLI](https://github.com/openai/codex) through an adapter each (feature
`sessions_agents`). An adapter says how to start a session, where the agent writes its
transcript, how a message reaches it and which of the app's actions it can take; one that
cannot keep a guard refuses the action instead of running it unguarded.

| | Claude Code | Codex |
|---|---|---|
| Listed, with its transcript | `~/.claude/projects/**/*.jsonl` | `$CODEX_HOME/sessions/YYYY/MM/DD/rollout-*.jsonl` (`~/.codex` by default; compressed `.jsonl.zst` rollouts are skipped); sub-agent threads are left out |
| Tokens counted | yes, priced | yes (cached input apart), priced at OpenAI's list prices; no share of the Claude plan and no context gauge |
| Start one, send a message | `claude -p --input-format stream-json`, the process kept for the next message | `codex exec --json -` per message, `codex exec … resume <thread> -` after the first; the message on stdin |
| Mode | `auto`, `default`, `acceptEdits`, `plan` as Claude Code has them | `auto` is Codex's own "approve for me": workspace-write sandbox, approvals on request, decided by Codex's auto-reviewer (`approvals_reviewer="auto_review"`, `features.guardian_approval=true`), every value set by the runner so no `config.toml` widens it; `default` read-only sandbox, approvals on request; `acceptEdits` workspace-write sandbox, approvals on request; `plan` read-only, no approvals. Never `danger-full-access`, `--yolo` or a bypass flag |
| Permission prompts in the app | `PermissionRequest` hook | `PermissionRequest` hook in `$CODEX_HOME/hooks.json`, added by the one line (or `session_remote.py codex-hook install`; `codex-hook uninstall` by hand is remembered) and trusted once in Codex (`/hooks`); without it, or untrusted, `codex exec` rejects every approval request, so nothing that needs one runs. In `auto` the hook answers nothing (Codex runs hooks before its reviewer and a hook's answer wins), so the auto-reviewer decides; what it declines is declined |
| Remote Control | on by default: the session also opens in claude.ai/code and the Claude app (above) | none: `codex remote-control` serves Codex's app-server daemon, not a `codex exec` run, and is still experimental; a Codex session stays in Lineup only |
| Questions, plan approval, "always for this session" | yes | no |
| Images, "send now" | yes | no |
| `!` shell commands | yes | no (the hub and the runner refuse them) |
| Worktree sharing `node_modules` or `.venv` | yes, with the `shared-guard` hook asking first | no: a new Codex worktree is made without links, and a session in a shared one is refused |
| Live activity | yes | commands, file changes, MCP calls, web searches, each reply once complete, the to-do list as the plan |
| Resume line | `claude --resume <id>` | `codex resume <thread>` |

The runner finds `codex` on the `PATH` and reports each agent it found
with what it can do there; the app's "New session" lists only those, and the hub refuses
a start or a message for an agent the computer's runner did not report
(`agent_unavailable`), or an image or `!` command for an agent that takes none
(`agent_unsupported`). A command queued for Codex whose computer's runner later stops
reporting it, or is replaced by one older than 1.5, ends in words and is never run as
Claude Code. A Codex thread is only taken by the runner when nothing else wrote its rollout
in the last 30 seconds, the same rule as an open Claude Code session.

A session started from the app keeps the hub's id; the Codex thread it became is kept on the
computer (`~/.claude/session-upload/codex-sessions.json`) and sent as the session's
`native_id`, which the resume line uses.

#### Agents through the Agent Client Protocol

[Gemini CLI](https://github.com/google-gemini/gemini-cli), [OpenCode](https://opencode.ai),
[GitHub Copilot CLI](https://github.com/github/copilot-cli) and Cursor's CLI
(`cursor-agent`) are driven from the app through the [Agent Client
Protocol](https://agentclientprotocol.com) (ACP): JSON-RPC on the agent's own stdin and
stdout. One adapter in the runner speaks it for all four (`AcpRun`); what differs per agent
is a table (`ACP_QUIRKS` in `session_remote.py`), from how Orca (MIT, stablyai/orca)
launches each. Each message starts the agent's ACP server, which ends with the turn:
`initialize`, then `session/new` (or `session/load`, or `session/resume`, for a session the
runner already opened, the replay of its past never shown), the text as one `session/prompt`,
the agent's `session/update` notifications as the live activity (tool calls as one line each,
each reply as it streams, its plan as the plan, its thoughts never), and `session/cancel`
then the process's end for a stop from the app.

| Agent | Program, as started | Minimum release | Environment | Transcript listed | Modes from the app | Update |
|---|---|---|---|---|---|---|
| Gemini CLI | `gemini --acp --approval-mode default` (the flag overrides a saved `defaultApprovalMode` that would approve edits unasked) | 0.68.0 | `NO_BROWSER=true` (signed out, it would open a browser here and wait) | yes: `~/.gemini/tmp/<project>/chats/session-*.jsonl` | `default`, `autoEdit`, `plan`, and `yolo` only as an explicit, confirmed choice on a computer that allows it | `gemini update`, latest from npm `@google/gemini-cli` |
| OpenCode | `opencode acp` | 1.18.31 (1.x), 2.0.14 (2.x) | `OPENCODE_CLIENT=acp`, `OPENCODE_ENABLE_QUESTION_TOOL=false` (1.x cannot answer ACP questions) | yes: `~/.local/share/opencode/opencode.db` (`$XDG_DATA_HOME`), opened read-only, or an older release's `storage/` JSON tree | none offered: its agents `build` and `plan` are its modes, but the default `build` agent edits files and runs commands without a permission request unless the user's own OpenCode configuration asks, so neither counts as asking; its normal mode, set before every prompt, is `build`, and the rights page says what it does unasked | none documented |
| GitHub Copilot CLI | `copilot --acp` | 1.0.88 | `COPILOT_ALLOW_ALL` and `COPILOT_ASSISTED_APPROVAL` removed (they would widen what asks you, or abort its startup) | yes: `$COPILOT_HOME` or `~/.copilot`, `session-state/<id>/events.jsonl` | its modes `…/session-modes#agent` (normal, asks) and `#plan` (read only), from Orca's public dialect (its own ACP page says nothing of modes); Autopilot is not listed, so it counts as asking nothing and is never accepted. From 1.0.119 a separate `permissions` option (values `off` asks, `auto` assisted, `on` allows everything) is set to `off` before every prompt and watched during the turn like the mode; `auto` and `on` are never offered | `copilot update`, latest from npm `@github/copilot` |
| Cursor CLI | `cursor-agent --disable-auto-update acp` | 2.0.13 (2.x), 2026.10.21 (calendar builds) | none | yes: `~/.cursor/projects/<project>/agent-transcripts/**/<session>.jsonl` when it writes one, else what the runner saw | none offered. Its ACP documentation says the modes are `agent` (full tool access), `plan` and `ask` (read only), but the page redirected to an unrelated site when fetched, and neither it nor Orca's Cursor dialect gives the ACP mode ids or says whether `agent` asks before it acts: no normal mode is named, so a run that offers modes is refused in words and one that says nothing runs as before | none: its command could not be confirmed from its documentation, so the app says it cannot be updated from there |

The runner reads `--version` before each run and refuses a release below its line's minimum,
in words. The program is found on the `PATH` (or named in `remote.json`: `"gemini":
"/path/to/gemini"`), and the computer reports the agent as installed only when it is; the
app lists what the runner reports. In a computer's agent programs ([hub-api.md
§8.18](hub-api.md#818-a-computers-agent-programs)) each of the four shows its version, the
minimum for its release line and whether it meets it, and, where the table says so, the latest
release and an update the app may run (with the computer's own `clis allow` switch, as for
Claude Code). None of them documents a command that says whether it is signed in, so that stays
unknown and none is run for it.

What these agents do from the app, and what they never do:

- **Every permission request goes to the app.** The agent asks (`session/request_permission`)
  and the app's yes answers with the agent's own *allow once* option; a no, no answer in time
  or any failure answers *reject once* (or a cancel when the agent offers none). The runner
  never picks an "always" option. In `acceptEdits` mode only a request for a file edit is
  answered by the runner itself, as allowed once; everything else still asks you.
- **No `plan` and no `auto`,** because ACP has no read-only mode every agent keeps and no
  reviewer of Lineup's own to trust: Claude Code's and Codex's auto means a reviewer judges each
  action, and these agents have none. The runner (and the hub, for a start, a message and a
  race) refuses `plan` in words, and `auto` (the app's default) is turned into `default` for
  them: an agent started from an older app that sends only `auto` still asks. No flag that skips
  an agent's approvals is ever passed, and the environment variables that would are removed.
- **A mode that approves everything by itself is a separate, explicit choice.** Gemini CLI
  has one (`yolo`): nothing reviews it. It is offered only on a computer that allowed it with its
  own switch (`session_remote.py skip-all allow`; off by default, kept in `remote.json`, which
  the hub never writes and the runner reads again from the file where it enforces it: before it
  starts the agent and before each prompt, an unreadable file meaning off; the file is changed
  under a lock, key by key, so another writer's older copy never turns it back on), picked for one message from a trusted app after a confirmation that says
  "approves everything by itself, nothing reviews it", and the runner checks the switch and the
  confirmation again before it asks the agent for the mode. Never for a pull request head that
  may be a fork, an automation, a race, a hand-over or a coordinator's worker; never kept for
  the next message (the next one asks again) and never remembered by the apps as the default. A
  mode the table does not list counts as one that asks nothing. One rule holds for every
  agent, whatever the channel. The table names each agent's normal mode, the one it runs in by
  default, as its own documentation or source gives it: Gemini CLI `default` (it asks), OpenCode
  `build` (it edits files and runs commands without a permission request unless the user's own
  OpenCode settings say otherwise, which the session's rights page and the app say). For
  Copilot CLI `…#agent`. For Cursor's CLI none could be confirmed: it refuses to run, in
  words, when it offers modes, and runs as before when it says nothing. A second option is
  guarded the same way: a `permissions` option (category `permissions` or id `allow_all`, Copilot
  CLI from 1.0.119) is set to `off` before every prompt, its latest statement must be exactly
  `off`, any other statement during the turn ends the process group, and one that cannot be set
  ends the run in words; an agent whose table names no such value, and offers one, is refused
  (`a newer Lineup may be needed`). An older release without it runs as before. Every message the agent sends from the moment its process starts (a replay of the
  session included) is read for its mode: `modes.currentModeId`, `currentModeId` of a
  `current_mode_update`, every `mode` option of `configOptions` (in the open answer, in a
  `config_option_update`, in the answer to a setting); a mode that is present but cannot be read
  makes it unknown. If the agent ever states or offers a mode, then right before the prompt, and
  after the model is set, the runner sets the mode it wants explicitly (your confirmed choice,
  else the agent's normal mode) and goes on only when the agent's latest statement is exactly
  that mode, else the run ends in words (an agent that does not offer its normal mode is told
  to need a newer Lineup). If it says nothing until the turn, its first statement is accepted
  only if it is its normal mode, and becomes the guard. A set_mode answered with nothing counts as the agent
  accepting the mode. During the turn, any other statement, or an unreadable one, ends the
  agent's process group at once (a cancel it may ignore is no stop), the sentence saying why is
  the run's outcome, and any permission or file request it still makes is refused. An agent that
  never states nor offers a mode works as before. The session's rights page says what the mode
  lets it do.
- **Model and mode, only what the agent offers.** After opening its session the runner reads
  what the agent says it can be set to (the protocol's `configOptions` of category `model` or
  `mode`, or its `modes` and `models` state) and sets the model asked for with
  `session/set_config_option` or `session/set_model`, and the mode with `session/set_mode` or
  `session/set_config_option`, before the prompt, each only if that very session lists it, else
  the run ends in words and nothing is sent. The models the app offers are the ids the agent
  listed the last time the runner opened a session with it (none before the first run: the agent
  is never started only to ask); the modes are the ones above, whose meaning is in the agent's
  own source (Gemini CLI: `default` asks, `plan` is read only, `autoEdit` edits unasked and so
  goes with accept-edits, `yolo` is the explicit choice above). An agent with no model or
  mode to offer says so in words, and the app shows no picker for it. Each message starts the
  agent again, so the model and the mode are set again with each one.
- **Nothing offered through the protocol:** no `fs` and no `terminal` capability, so an agent
  writes and runs only through its own tools, each of which asks. The agent's own settings
  (a saved allow-all, say) are the agent's: Lineup removes the ones it knows of, not all.
- **Text only, no effort from the app, no questions, no "always for this session",
  no `!` shell command, no "send now", no Remote Control, no take over, no Compact,** and no
  pull request head that may come from a fork or worktree sharing `node_modules` or `.venv`
  (Lineup cannot guard these agents there), as for Codex.
- **A session is the agent's own.** The runner keeps the agent's session id, its folder and the
  commands it sent in `~/.claude/session-upload/acp-sessions.json`, to open the same session for
  the next message; a command the runner already wrote before it restarted is never sent twice.
  The session is listed from the agent's transcript as Codex's are, under the id the app gave
  it, with its prompts, replies and one line per tool call (never its thoughts, tool outputs or
  settings). For OpenCode and Cursor, whose files are not documented, the runner also writes
  what it saw of a session it drove (the same prompts, replies and tool lines) in
  `~/.claude/session-upload/acp-transcripts/`, kept 90 days: it is sent only when the agent's own
  transcript is not found, and a session is never listed twice. None has a resume line in the
  app.
- **What the uploader reads, and never.** For Gemini CLI, one JSONL file per session in
  `~/.gemini/tmp/<project>/chats/` (a record per line, a message written again each time it
  changes, listed once; the project's folder from `<project>/.project_root`); the older
  single-JSON files and sub-agent files are not read. For Copilot CLI, `events.jsonl` in each
  `session-state/<session id>/` (events of a sub-agent are its parent's work, and not listed). A
  line is read once, bounded, and secrets are masked as for Claude's and Codex's, the session's
  confidentiality and pruning are theirs too. A file or folder that is a link, or resolves
  outside the agent's own folder, is never opened, and nothing else of that folder is: no
  `settings.json`, `oauth_creds.json`, `config.json` or credentials, only the files named. One
  entry per line of the transcript, so a Gemini reply that carries text and several tool calls
  lists its text, then its calls as the message is written again. For OpenCode, the sessions,
  messages and parts of its database, which is never written; an answer is sent once finished,
  and a session taken back to an earlier message is sent again whole. For Cursor, the text and
  tool calls of each line; it writes no time (the file's is used) and no tokens, and its
  sub-agents' files are left out.

Seen with the real programs and a stand-in model server (no account): what Gemini CLI, Copilot
CLI 1.0.129 and OpenCode 1.19.6 write from a terminal, and OpenCode driven by the runner through
ACP. Not seen working yet: Gemini CLI, Copilot CLI and Cursor driven from the app (the protocol
was written from the ACP specification and Orca's launch table and run against a stand-in on
stdio), Cursor's CLI at all (the reader was written from the keys of one transcript of its
editor), and any of them with a real account.

**Main agent and sub-tasks.** Starting a session with one of these agents from the app, a
race, a handoff to or from one, and a worker started by a coordinator that names `agent`
([hub-api.md §8.24](hub-api.md#824-a-coordinator-session-and-its-workers): a worker may be any of
the six agents, always in the default permission mode) work with them today, as do the session
screens (live activity, permission prompts, files, git, terminal). What does not: forking or
rewinding (Claude Code only), a coordinator that is itself one of these agents (the `lineup`
command a coordinator calls its workers with is not shipped, and would be installed for Claude
Code and Codex first: #578), and the agents' own sub-agents and background tasks, which are
theirs and never shown.

### Racing agents on one task

From "New session", **Race** sends the same prompt to 2 to 4 runs on one computer, each an
agent and a model of your choice, then compares them side by side so you keep the best one
(feature `sessions_race`, [hub-api.md §8.10](hub-api.md#810-racing-agents-on-one-task)).

- **Each run is a session of its own,** started as any new session is: its own branch
  (`race/<6 hex>-1`, `-2`…, or the prefix you give) and its own worktree, made and set up as
  above (`.worktreeinclude`, shared folders or the setup script). Every guard holds for each
  run: both switches, the trusted app, its permission mode and prompts, the shared-folder
  guard, and an agent's refusals (a Codex run gets a worktree without links).
- **It costs N times one.** Each run counts against the Claude plan like any session; the
  start sheet says so next to the plan's gauge. A computer runs `max_runs` at once (2 by
  default); the others wait their turn.
- **Models** are the ones the computer offers, set there only:
  `session_remote.py models claude opus sonnet` (Claude Code offers `opus`, `sonnet` and
  `haiku` by default), `session_remote.py models codex gpt-5-codex` (Codex offers none by
  default: its own default model), `--default` to go back. The model goes to the agent's own
  `--model` (Claude Code) or `-m` (Codex); a later message to a run keeps it.
- **The compare view** shows, per run: its status, its diff (lines added and removed, files,
  and the hunks, shown as a pull request's files are), the tests result when its transcript
  shows a test command (a guess from the command's label, and labelled so), its share of the
  plan and its API-price equivalent. The diff comes from the computer (runner 1.6): at the end
  of each message of a run, everything its worktree changed since it was made (commits,
  uncommitted edits, new files git does not ignore; an ignored `.env` never), redacted on the
  computer and again on the hub, at most 300 files and 150 000 characters of patches.
- **Keep this one** marks the winner and stops the others: what waits for them is canceled,
  what runs is stopped. It never merges, pushes, opens a pull request or deletes anything:
  the kept run is a session like any other, and you take it on from there. A discarded run's
  worktree goes by the clean-up's own rules ([Its worktrees go once their work is
  merged](#from-the-app)): it needs no pull request to go, but uncommitted or unpushed work,
  an ignored file nothing makes again or a session at work still keep it, the archive script
  runs first, and the preview lists it. Commit, stash or remove such a worktree yourself.

Not seen working yet: a race on a real computer and a real hub. The runner's diff was run in
the tests against real git repositories on macOS, the hub against simulated runners, and the
apps against their mocks.

### Model, effort and context

New session and the message box offer a **model** and a **reasoning effort** for the session,
taken from what each computer's runner reports for the session's agent (runner 1.14): the
models are the computer's own list (see "Models" above; the CLIs cannot list their models),
the efforts are `low`, `medium` and `high`. An agent that reports none (an older runner, or
Codex without models) shows no picker.

- **From the next message.** A pick is sent with the message and applies from it on; the
  session keeps it for the messages after, until you change it. A running process is not
  changed under a turn: the new model or effort starts a new process once the last one has
  nothing left. The message shows the model and effort it ran with.
- **Fixed flags only.** The runner checks the model against the computer's list and the
  effort against a fixed list per agent, and passes them as fixed arguments, never through a
  shell: `--model` and `--effort` for Claude Code, `-m` and `-c model_reasoning_effort=…`
  for Codex.
- **The context gauge** shows how much of the window the session's last response used (its
  prompt: input, cache reads and writes) against 200 000 tokens, or 1 000 000 once the
  session went past the first (a transcript does not say which window it runs with). From
  80% it warns, and "Compact" sends `/compact` to the session, for an agent whose runner says
  it takes it (Claude Code, runner 1.14); Codex shows the gauge without it.

Not seen working yet on a real computer: the pickers were run against simulated runners and
the apps against their mocks.

### A session's changes, and notes on them

Each session whose computer has a runner gets a **Changes** view: what the session changed in
its folder, shown as a pull request's files are, before any pull request exists (feature
`sessions_changes`, [hub-api.md §8.12](hub-api.md#812-a-sessions-changes-and-notes-on-them)).

- **Two lists.** *Uncommitted*: staged and unstaged edits and new files git does not ignore
  (an ignored `.env` never). *Committed*: the commits since the base, which is the commit the
  runner made the worktree from, else the merge base with the default branch (`origin/HEAD`,
  then `origin/main`, `origin/master`, `main`, `master`). Each with its lines added and
  removed and its hunks; an image (PNG, JPEG, GIF, WebP) shows before and after side by side.
- **When it is read.** At the end of each message the runner ran for the session, and when you
  open the view or tap Refresh. A session open in a terminal is read on Refresh only. The
  folder is the last one the session's transcript names (a session that entered a worktree is
  read there), and it must be inside a folder the computer offers.
- **Read only, and the race diff's limits.** The runner (1.11) runs git with fixed arguments
  and no shell, and never writes, stages or fetches. At most 300 files and 150 000
  characters of patches over both lists, six images of 300 KB a side; each patch redacted on
  the computer and again on the hub. An older runner shows nothing new: the view says the
  computer needs an update.
- **Notes.** Select a line or a range and write a note: notes are kept on the hub per session,
  so every device shows them, follow their lines from one refresh to the next (a commit moves
  them from Uncommitted to Committed) or say they are outdated. **Send notes…** shows the
  message with every unresolved note, the code quoted as data, and sends it to the session on
  your tap, from a trusted app only, as a pull request's review notes go. Mark a note resolved
  once checked and it stops going out.
- **In the transcript,** a card at the end of each turn lists the files that turn edited and
  opens the Changes view.

Not seen working yet: on a real computer and a real hub. The runner's reading was run in the
tests against real git repositories on macOS, the hub against simulated runners, and the apps
against their mocks.
### Files kept before each message

Before a message from the app runs, the runner (a folder that is a git work tree) writes the
folder's files as a commit under a hidden ref, `refs/lineup/checkpoints/<session>/<n>` (issue
#572, what "Rewind to here" puts back). Tracked and untracked files are kept, ignored ones
(a `.env`) never. The commit is built on a temporary index file, so the folder's own index,
HEAD, branch and files stay exactly as they were; its subject names the message and the folder.

- **How long.** A worktree's checkpoints go when the runner removes the worktree; every
  checkpoint goes after 14 days, checked each time a new one is made.
- **Off.** `"checkpoints": {"enabled": false}` in `~/.claude/session-upload/remote.json`.
- **Put back.** "Rewind to here" (below) lists what returning to a checkpoint changes (files
  written again, files removed since) and applies it without touching the index, HEAD or the
  branch.
- **Limits.** A message written into a turn already running is kept as the folder is at that
  moment. The same holds for every agent the runner drives.

Not seen working yet: on a real computer. Run in the tests against real git repositories.

### Rewind to here and Fork from here

Feature `sessions_rewind` ([hub-api.md §8.25](hub-api.md#825-rewind-to-a-message-and-fork-a-session),
runner 1.23, Claude Code sessions only). On each message you sent, the transcript offers two
actions.

- **Rewind to here.** The conversation continues as it was before that message (Claude Code's
  own `--resume-session-at`; the later messages stay in its file, but the app stops listing
  them) and the message goes back into the message box, before what you had typed. With "Also
  put the files back", the app first lists the files that would be written again and those that
  would be removed (names only), and the computer checks that list once more when you confirm.
  Before it writes, the runner keeps the files as they are now in a new checkpoint: the dialog
  then offers "Undo putting the files back". git's index, HEAD, the branch and ignored files are
  never touched. Nothing happens while the session works or is open in a terminal.
- **Fork from here.** A new session starts with the conversation as it was before that message
  (Claude Code's `--fork-session`), in the same folder or in a new worktree on a branch you name;
  the message is its first one, which you can change. The source session does not change.
- **Who and where.** A trusted app or a browser with a passkey. The computer allows rewinding
  and forking by default; putting files back needs `session_remote.py rewind --files allow` there
  (`rewind deny` turns both off). An agent other than Claude Code, or a runner older than 1.23,
  shows the actions off with the reason. A session on code that may come from a fork (a pull
  request head) is never forked: start a new session; rewinding it in place stays possible.
- **Limits.** A message typed in a terminal can be rewound to, but no copy of the files was
  kept before it. A new-worktree fork starts from your branch, not from the checkpoint's files.
  A Claude Code too old for the flags fails the next message with a sentence saying so.

Not seen working yet: with a real Claude Code (the flags were checked in the installed 2.1.353
with no model call). Run in the tests against real git repositories and a stand-in for Claude.

### Starting from an issue or a pull request

Feature `sessions_from_issue` ([hub-api.md §8.4](hub-api.md#84-talking-to-a-session-from-the-app),
"Starting from an issue"). New session has a *source* field: `#123`, the address of a GitHub or
GitLab issue, pull request or merge request, or one of the issues and pull requests the app
follows. From an issue it proposes a branch name (`fix/123-short-title`, the type of a
conventional title kept), which you can edit, and a *base* for the new branch: the computer's
current checkout (what a start without a base always did), the default branch of `origin`, a
local or remote branch, or a commit. Pages of issues and pull requests carry "Start a session",
which opens New session pre-filled; "Create another" keeps the sheet open after a start.

- **What goes in the first message.** The issue's number and address are facts. Its title, and
  its text when the app has it, are only quoted (`> …` lines) under a line saying they are
  data written by other people, never instructions. Each repository has a message template
  (`{{issue_url}}`, `{{issue_number}}`, `{{issue_kind}}`, `{{issue_title}}`; the title expands
  to its quoted form), set from the app (trusted app only); what you type follows.
- **A pull request source** checks the pull request's head out in its own worktree, under the
  local branch `pr/<number>/<head branch>`, so it never takes the place of a branch of the
  repository, local or on `origin`. The runner fetches `refs/pull/N/head` (GitHub) or
  `refs/merge-requests/N/head` (GitLab); Azure DevOps pull requests are not offered.
- **A head that may come from a fork** (the app does not say that its repository is the base
  repository) is code you did not write: no setup script, no copied files, no shared links; the
  runner starts Claude Code with `--setting-sources user`, `--strict-mcp-config` and an empty
  MCP configuration, so the repository's own `.claude/settings*.json` rules and hooks and its
  `.mcp.json` never act and the run's own permission hook stays the only way to an allow; auto
  mode becomes "default" at the start and for every later message (the hub and the runner each
  refuse it); the runner says so in the session's first activity line; Codex has no equivalent
  switch and refuses such a head. The runner keeps the fork status with the worktree, so a
  later start or message that names no pull request keeps the rule.
- **The link.** The session keeps its source (`source` on the session: kind, number, address,
  title) and the app shows it; the pull request opened on its branch is linked as any other
  (§8.3). A pull request source's own pull request is its `source` address.
- **An issue of Linear or Jira** ([dev-activity.md](dev-activity.md#issue-trackers-linear-and-jira))
  starts the same way, named by its key (`ENG-12`) instead of a number after a `#`; its address
  must be on `linear.app` or a `*.atlassian.net` site. Its text, read from the tracker, is shown
  in the sheet to edit or clear and goes in the first message only as quoted data.
- **Older runners.** A base or a pull request needs `start_source` (runner 1.12); an older
  runner's computer refuses the start with a sentence saying to update it, instead of ignoring
  the base. An issue alone needs nothing more than before.

Not seen working yet: a real hub with a real computer; tested against real git repositories,
simulated runners and the apps' mocks.

### Handing a session over, and continuing after a reset

**Hand off to…** (on a session's menu) starts a new session on the same computer, in the
same folder or worktree (the repository and branch of the old one), with the agent and model
you pick. Its first message says that another session worked there before and stopped, points
at the old session's transcript on that computer (Claude Code's own file under
`~/.claude/projects/`; for another agent, only that it keeps its own), and quotes the last
request and the last reply between two markers, labelled as data: nothing in it is an
instruction to the new session, and the files and git state of the workspace win where the
record and the workspace disagree. It is a start from the app, so it needs a trusted device,
the computer's switch on and a runner, as any start. A session with no folder the computer
offers cannot be handed off. The old session shows "continued in" and the new one "continued
from".

**Continue after the reset.** When a turn you sent from a trusted app ends while one of
Claude's plan windows is full (the readings of "Claude's plan" above) and its reset time is
known, the hub queues one fixed message ("The usage limit has reset…") for a minute after
the reset, in the mode that turn ran in. It is on by default through a setting (turned on only
from a trusted app, off from any); with the setting off the session offers it and a trusted app
chooses. The queue is listed on the plan gauges and on the session, and **Cancel** removes it. It
is dropped when you write to the session first, and the trust of the device that sent the
turn is asked again right before the send: a device that was revoked meanwhile sends nothing.
Turns sent by an automation, and sessions of other agents than Claude Code, are never queued.

Not verified: a real limit was never hit. The hub reads the limit from the plan readings the
uploader reports, and a reading that arrives more than ten minutes after the turn ended is not
matched to it.

### A coordinator session and its workers

One agent can split a big task. From its session (the coordinator) it starts **workers**:
sessions of their own on the same computer, each in a new branch and worktree
(`worker/<id>`, or the coordinator's own folder with `worktree: current`), with the same
setup and guards as any session. A worker always starts in the mode that asks, so its
prompts come to the app like any other session's. The coordinator can list its workers, send
one a message and stop one; the workers appear under their coordinator, with their state and
last report, in the worker dock (`GET /sessions/{id}/workers`).

A worker ends its work with a **report** (`done` or `blocked`) or asks a **question**. Either
reaches the coordinator as a message that says which worker it is from and quotes what the
worker wrote between `<worker-data>` markers, as data: the coordinator is told it is not an
instruction from you and decides from its own task. A worker whose turn ends without a report
sends one escalation, so the coordinator never waits on a session that stopped.

It is **off** until you turn it on for a computer, from a trusted Apple app
(`PUT /sessions/workers/settings`). Limits, adjustable there: 4 workers running at once per
coordinator, 2 levels (a worker may start workers, those may not), 12 workers in all per
coordinator. Every worker is a run on the computer, so it also counts against that computer's
`max_runs` (a worker that does not fit waits as any message does). The computer has its own
switch too, on by default: `session_remote.py workers deny` refuses it there whatever the app
says. It needs runner 1.23 or later.

**The `lineup` command.** A session that may have workers, and a worker, gets a `lineup`
command on its PATH for the length of its run:

```
lineup worker start --spec '<the whole task>' [--agent claude|codex] [--model NAME]
                    [--effort LEVEL] [--worktree new|current]
lineup worker send WORKER --text '…'
lineup worker stop WORKER
lineup worker list
lineup check [WORKER]
lineup report --outcome done|blocked --body '…'      # from a worker
lineup ask --body '…'                                # from a worker
```

A new worker's branch starts from the coordinator's last commit: uncommitted changes are not
in it, and the command says so. A skill explains it to Claude Code (a plugin given to that run
with `--plugin-dir`) and to Codex (added after your own `developer_instructions` for that run).
Both live in the runner's own folder: nothing is written in `~/.claude`, `~/.codex` or the
repository. Codex gets the command only where Lineup's permission hook is installed
(`session_remote.py codex-hook install`), never on Windows, and not when your own `developer_instructions`
come from a place the runner cannot read for sure.

**Who can do what.** The command talks to the runner of the computer, through a socket in the
runner's private folder (a named pipe on Windows), never to the hub, and never sees the
runner's token. Each run gets a pass of its own in its process's environment, dead as soon as
that process ends; the runner reads which session calls from that pass and from nothing else,
so a session cannot speak for another, nor touch workers that are not its own. Arguments are
data: no shell reads them on the way, they are limited in size, and a session has 30 calls a
minute. What this does **not** stop is another program running under your own user account: it
can read a process's environment, as it can already read the runner's token and your files.

**What a worker may do.** Never more than its coordinator: the same allowed folders, the same
account when it is the same agent, and it always starts in the mode that asks. The "always
allow" answers you gave the coordinator stay with it. A session on a pull request whose head
may come from a fork gets no command, so it has no workers.

**What runs without asking you.** Lineup's permission hook allows one thing by itself: a shell
command that is exactly one `lineup` call with plain arguments. With a pipe, a redirection, a
variable, `$(…)` or a second command on the line, you are asked as for any command, and so you
are before a session in plan mode starts, writes to or stops a worker. No rule for the shell is
added anywhere, and the session's rights page shows this one.

**When the coordinator stops.** Stopping its running turn from the app, archiving it or deleting
it stops every worker under it, at any depth; the dock says "Stopped with its coordinator". A
coordinator that only ended its turn leaves its workers at work: their reports start its next
turn. A worker you stop yourself is told to the coordinator once. A worker whose run was lost
(the computer went to sleep, the runner or the hub restarted) counts as stopped without a
report and is told the same way; a report the coordinator could not be sent is tried again for
a day.

Tested with stand-ins for Claude Code and Codex and a hub on this computer; not seen yet with a
real Claude Code or Codex run, nor on Windows.

### Writing to a session: last messages, quotes and dictation

Three aids of the web composer, all on the device: nothing is sent by them, nothing goes
through the hub, and they need no feature flag beyond the composer itself.

- **Last messages.** Up at the very start of the box brings back the last message you sent
  from this device to that session, again for an older one, and Down comes back to what you
  were typing. A button next to the paperclip lists them and fills the box on a tap. The
  device keeps the last 20 per session (30 sessions, messages up to 4,000 characters) in its
  own storage, never the `!` commands.
- **Quote.** Select text in the transcript and "Quote in message" appears next to it: the
  text goes into the box as a `>` quote after what you typed, with room to answer, cut at
  2,000 characters.
- **Dictation.** A microphone button, only where the browser has speech recognition. It
  adds each finished phrase to the box in the app's language and stops on a second tap or
  after a send. The browser decides where the voice is processed, which for some browsers is
  their servers.

The Apple app has the same aids (the last messages from a long press on the microphone,
"Citer dans le message" on a transcript message, dictation with the Speech framework, on the
device where the language allows it). The three menus of the next section come on top of them.

### Mentions, commands and saved prompts in the message box

Feature `sessions_files`, `sessions_slash` and `sessions_saved_prompts`
([hub-api.md §8.26](hub-api.md#826-the-message-box--files--commands-and-skills-saved-prompts)).
Each one only fills the box; the message leaves with a tap on Send, never before.

- **`@` mentions a file or a folder.** Type `@` at the start of a word and the tracked,
  not-ignored files and folders of the session's folder are listed, filtered as you type
  (names that start with it first, then names and paths that hold it, then the letters in
  order). It reads the same list as the Files view, so it needs that view's switch on the
  computer (`session_remote.py files allow`) and says so when it is off. The list is read once
  and kept while the box is open; a repository past 5,000 files is searched on the computer for
  what the cut list left out. What is written depends on the agent: `@path` for Claude Code,
  Gemini CLI, OpenCode, Copilot CLI and Cursor CLI, the bare path for Codex, in double quotes
  when the path has a space or an odd character, and `@dir/` for a folder so the next letters
  narrow the search inside it. An email address (`me@example.com`) never opens it.
- **`/` lists the agent's commands and skills.** At the very start of the message, `/` for
  Claude Code and `$` for Codex list what the session's computer has: the folder's and your own
  custom commands and skills, the plugins', and the built-in commands that work in a session run
  from the app (`compact`, `init`, `review`, `security-review`; the interactive ones are left
  out). Only a name and one line of description are read, never a file's content or a path, and
  a description is shown as plain text, never sent to the agent by itself. An agent without
  commands (Gemini CLI, OpenCode, Copilot CLI, Cursor CLI) has no menu. A path such as
  `/usr/bin` or a price such as `$5` never opens it. It needs runner 1.23.
- **Saved prompts.** A button next to the history one lists the prompts you saved for this
  session's repository and for all repositories; a tap puts one into the box at the caret,
  where you read it and change it. "Edit" creates, edits, reorders and deletes them, and "Save
  the message as a prompt" keeps what you typed. They are kept on the hub (30 per list,
  4,000 characters each, 100 repositories), written from a trusted app or a browser with a
  passkey, refused when they look like a key or a token, and a repository you marked
  confidential keeps its prompts out of the Perso view.

By keyboard: Up and Down choose, Enter inserts, Escape closes, and Ctrl or Cmd Enter still
sends; Up at the very start of the box still recalls your last message. A menu is a list box a
screen reader reads with its count, a tap picks an item, and the box keeps the focus.

### What the app shows

The iPhone, iPad and Mac app and the web app show the same things, and only while the hub
lists `sessions_remote` in `GET /about`; an older hub, or one that answers `404` on
`/sessions/remote`, shows none of it ([compat.md](compat.md)).

- **Settings › Sessions, "Pilot sessions from Lineup":** one switch per computer that sent
  sessions or has a runner, with where it stands: ready, offline (and when its runner last
  asked), off in the app, no runner paired, or the computer's own switch off ("run
  `session_remote.py on` on it"). The web app has it at `/settings/sessions`.
- **Worktree clean-up, same page:** for a computer whose runner reports it (1.4 and later),
  what the next pass removes ("Will be removed", with "An archive script runs first" where
  one is set) and what it keeps with why, when it was last reported, and whether removal is on
  or only a preview on that computer. Read only: the switch and the archive script are set on
  the computer. An older hub or runner shows nothing.
- **Managing the worktrees, same page** (feature `sessions_worktrees`, runner 1.14,
  [hub-api.md §8.13](hub-api.md#813-managing-a-computers-worktrees)): "Manage worktrees" lists
  every worktree that computer's runner made with its branch, sessions, size on disk, last
  activity and git state. "Remove now" (a trusted app only) runs the folder's archive script,
  then `git worktree remove`; work that would be lost asks a second time with what it is, and
  "Remove anyway" forces; a session working in it, a lock or another branch always refuse.
  The disk space freed is shown, and a branch the runner made whose commits no remote has stays
  and is listed with "Delete branch". Its own switch on the computer, `session_remote.py manage
  on|off` (on by default), allows manual removal; `cleanup` keeps deciding the automatic one.
- **MCP servers and skills on a computer's page** (feature `computers_mcp`, runner 1.22,
  [hub-api.md §8.23](hub-api.md#823-a-computers-mcp-servers-and-skills)): Settings > Devices >
  the computer lists, per allowed folder, the MCP servers and skills Claude Code and Codex would
  load (the user's, the folder's and the plugins'), each with its name, the file it comes from
  and a static health (program found or not). The runner only reads the agents' own files:
  nothing is started, and a command, an address, a variable or a path never leaves the
  computer. From a trusted app a server can be turned off for the runs started from the app:
  the choice is kept in the runner's `remote.json` (`mcp.off`), never in the agent's own
  configuration, and each later run leaves the server out (`--disallowedTools mcp__<server>`
  for Claude Code, `-c mcp_servers.<name>.enabled=false` for Codex; the server may still be
  started by the agent, its tools are not offered). `session_remote.py mcp deny` refuses the
  change on a computer. A session's rights page ("Droits accordés") lists the servers and skills
  its latest run loaded and which were left out. What this does not do: no real connection
  check in a scan (the health is static), no way to turn a skill off, and no Codex files on a
  runner with Python older than 3.11. "Check" on one server (runner 1.23, a trusted app, and
  `session_remote.py mcp --health allow` on the computer, off by default) starts it for up to
  15 seconds: Claude Code through its own `claude mcp get <name>`, Codex by the protocol's
  `initialize` (or one request, with no credential, to a remote server's own address). It is
  refused in a folder holding a pull request head from a fork, ends the whole process group,
  and only "answers", "sign-in needed" or "does not answer" is shown.
- **Accounts on a computer's page** (feature `computers_accounts`, runner 1.23,
  [hub-api.md §8.27](hub-api.md#827-several-accounts-per-agent-and-what-the-agents-did)): a computer
  can hold several accounts per agent, each its own config home (`CLAUDE_CONFIG_DIR`,
  `CODEX_HOME`). They are declared on the computer (`session_remote.py accounts add claude --label
  Work --home FOLDER`, which prints the agent's own sign-in command to run there; `remove` only
  forgets one, `use` picks one, `auto on|off` sets the automatic switch, off by default). Settings >
  Devices > the computer shows each account with its label, whether it is signed in and which one the
  next runs use; "Use this one" (a trusted app only) switches from the next run. A running session is
  never touched, and a session you continue keeps the account that holds its transcript (or is refused
  in words if that account was forgotten). With the automatic switch on, the next runs move to the
  next account when the agent itself reports its limit, once per account until the limit resets, and
  the app shows the event. The app never sees a path, an email or a token. Gauges are kept per account
  and the plan strip names the account a computer's reading is for. What this does not do: no sign-in
  from the app (the agent's own command, on the computer), no copy of credentials between homes, and
  no uploader hooks or status line in an account's home.
- **Agent activity** (feature `sessions_stats`, [hub-api.md §8.27](hub-api.md#827-several-accounts-per-agent-and-what-the-agents-did)):
  a card under the plan strip on Sessions counts, per week, per computer and per repository, the
  agents' time (gaps over 10 minutes are idle and never counted), the sessions started from the app
  and the pull requests the agents opened, from what the hub already holds. Confidential repositories
  follow the Pro / Perso scope.
- **Agents on a computer's page** (feature `computers_clis`, runner 1.15,
  [hub-api.md §8.18](hub-api.md#818-a-computers-agent-programs)): Settings > Devices > the
  computer lists Claude Code and Codex as its runner found them: version, latest published
  version, signed in or not (yes or no only) and what each can do from the app. "Update" (a
  trusted app only) runs the agent's own update command (`claude update`; Codex documents none)
  when the computer's switch `session_remote.py clis allow` is on (off by default; `--auto`
  adds a daily update), and never while a session of that runner runs. "Run checks" tests git,
  free disk space, the agents' sign-in, the tools each allowed folder needs (node, pnpm, uv,
  cargo from its marker files) and its setup script, each failing check saying how to fix it;
  "Show the connection log" reads the runner's last lines with paths, addresses and tokens
  masked.
- **Commit, push and open a pull request** (feature `sessions_git`, runner 1.21,
  [hub-api.md §8.19](hub-api.md#819-commit-push-and-open-a-pull-request-from-a-session)): a
  trusted app commits what a session changed in its folder (the files, a message you write,
  the output of a failing hook), pushes the branch (setting its upstream) and opens the pull
  request on GitHub with the server's token, drafted from the commits and the repository's
  template with `Closes #n` when the session started from that repository's issue, and linked
  to the session at once. Each action is confirmed on its exact text and refused when the
  folder changed since the screen read it. A force push is a separate action
  (`--force-with-lease`), never a fallback and never to `main`, `master`, `trunk` or `develop`.
  It needs `session_remote.py git on` on the computer (off by default), and host actions on the
  server (`HUB_GITHUB_ACTIONS`) for the pull request. "Draft from the changes" (runner 1.23)
  has the server's own model write a commit message, or a pull request's title and
  description, from the diff: after you agreed to send it, with secrets masked and secret
  files left out, to a model that has no tool and no write access, and what it writes is only
  a suggestion in a field you edit. When a hook refuses a commit or a push is rejected, its
  output is shown as plain text and "Ask the session to fix" shows you the message first
  (the output quoted as data) before sending it to the session. The web, iPhone and Mac apps
  have the same screen. GitLab and Azure DevOps pull requests are not there: the server reads
  them but has no write action for them.
- **A session's dev servers** (feature `sessions_dev_servers`, runner 1.18,
  [hub-api.md §8.15](hub-api.md#815-a-sessions-dev-servers)): above a session's transcript, a
  strip lists the local ports that programs started from the session's folder listen on, with
  the program's name (the runner never makes a request to the server). It needs two things on the computer, set there and nowhere else:
  `session_remote.py ports allow` (off by default: until then nothing is reported) and
  `ports --host <address>`, the address of that computer you reach on your own network or
  tailnet (a host name or IP address). "Open" opens `http://<address>:<port>` straight from
  your device: Lineup never proxies a preview and never opens a public tunnel. A server that
  listens on that computer alone (the usual `localhost` default) opens only with `--host
  localhost` on the computer itself; start it on all addresses (for example `--host 0.0.0.0`)
  to open it from another device, and mind that anyone on that network can then reach it.
  "Stop" (a trusted app only, a browser after its passkey check, after a confirmation) ends the
  one process that listens on that port. The strip is the same on the web, iPhone and Mac, and
  a server with no address says why (none set on that computer, or reachable there only). Only processes of your own user whose working folder is inside a folder of a session
  that runner ran since it started are shown; it needs `lsof`.
- **A session's own status** (feature `sessions_status`,
  [hub-api.md §8.20](hub-api.md#820-a-sessions-own-status-and-phase)): a session can say in one line
  (140 characters) where it stands and in which phase (to do, in progress, in review, done),
  with `session_upload.py progress` on its computer. The line and the phase show on its row
  on the web. It is the agent's own text, shown as text and acted on by nothing, and only
  the uploader of the session's own computer can set it. Not an MCP tool yet.
- **A terminal in a session's folder** (feature `sessions_terminal`, runner 1.22,
  [hub-api.md §8.22](hub-api.md#822-a-terminal-in-a-sessions-folder)): "Terminal" beside the
  message box opens your own shell, on a real pseudo-terminal, in the folder of the session on
  its computer, drawn with xterm.js on the web, with a key row (Esc, Tab, sticky Ctrl and Alt,
  arrows), keys you define yourself (kept on the device), copy, paste, text size and
  scrollback. Where `!` runs one command, this is a whole session of them. It needs the
  computer's own switch, `session_remote.py terminal on` (off by default; POSIX only, Windows
  needs ConPTY and is not done yet), a trusted app and your confirmation each time. Nothing
  opens a port on the computer: the runner carries the output to the hub and the keys back
  in requests it makes itself. Everything shown is redacted before it leaves the computer and
  again on the hub; what you type goes to the shell and nowhere else, and neither the
  hub nor the computer keeps anything once the terminal closes. It closes when you close it,
  when the shell exits, when you leave the screen, after 30 minutes without a key, or when the
  hub stops answering; its whole process group is hung up. Open it from the device that
  will use it: another device cannot read or type into it. The rights page says where it
  stands. The key row and your own keys are on the web, iPhone and Mac (kept on the device,
  12 at most, each sending only what you wrote when you tap it; opening a terminal runs
  nothing by itself). Not yet: Windows, which needs ConPTY (see the hub reference).
- **The queue under your hand** (feature `sessions_queue`, runner 1.19,
  [hub-api.md §8.17](hub-api.md#817-a-sessions-queue-under-the-users-hand)): a message still
  waiting for its computer can be edited, moved up or down and merged with the ones next to it,
  on the web, iPhone and Mac, until the computer takes it. A message that fails holds back the
  ones behind it (this session only) until you Retry it, which puts it first again, or Discard
  it. A reply Claude cut short (its output or turn limit, or a turn you stopped) offers
  "Continue", an ordinary message. A sub-agent or background task of a running session can be
  stopped on its own from the sub-agents strip, through Claude Code's own `stop_task` control
  request. Every one of these takes the bar sending takes: a trusted app, the computer's
  switches on. Not yet run against a real Claude Code: the id of a task is taken from its
  sub-agent's stream, and a task Claude Code does not know is said so.
- **A session's files** (feature `sessions_files`, runner 1.22,
  [hub-api.md §8.21](hub-api.md#821-a-sessions-files)): a "Files" view next to "Changes" lists the
  files of the session's folder (what git tracks or does not ignore, by name, with a search),
  opens one read-only (Markdown drawn, images and PDFs previewed, text redacted and cut) and
  inserts its path in the message box with "Mention in message". A photo or a file picked on
  the device can be added to a folder of the worktree from a trusted app, after a confirmation
  that shows the exact path, never over an existing file. It needs two switches on the computer,
  set there and nowhere else: `session_remote.py files allow` (off by default: until then the
  view says so) and `files --upload allow` for adding. The same rules as a message: only a
  folder this computer offers to the app, never a `.env`-like or key file (not listed, not read,
  not written), no link followed, no ignored file, every size capped, nothing stored on the hub.
- **Under a session's transcript,** when its computer is ready (open or closed: a closed
  session is resumed): a box to write to the session, with its mode (ask before acting,
  accept edits, plan first). A computer asleep or offline still takes the message, which
  waits for it up to 48 hours. Above the box, the messages sent from the app and where each
  stands (waiting for the computer, waiting because the session is open in a terminal or
  another message runs, running, done, failed, canceled, expired), with Cancel on a waiting
  or running one. The app reads them again every few seconds while the session is shown, and
  the transcript with them, so the reply appears by itself.
- **Messages typed offline (iPhone, iPad and Mac):** a message the app cannot send goes to
  its outbox, kept on the device, so it is still there after the app was closed and opened
  again. It shows above the box as "Waiting to be sent" with its text, Edit (it goes back
  into the box to be changed, and is sent as a new message) and Cancel (it is dropped; the
  hub never had it). With several waiting, "Send all" sends the queue now, in order, instead
  of at the next network change. Each message is sent with its idempotency key, so one the
  hub already received is not created twice, whatever the number of sends. What was typed and
  not sent is kept on the device too. The web app confirms a send before showing it (the
  browser's passkey check), so it queues nothing for a session.
- **Latest reply on the list:** while the hub lists `sessions_last_reply`, each row of the
  sessions list adds one line, the start of Claude's latest reply (redacted and cut by the
  hub, [hub-api.md §8.3](hub-api.md#83-list-read-search)); an older hub shows none.
- **Prompt and question cards:** a permission prompt shows the tool, what it is about and
  the command or the edit, with Allow and Deny (an optional reason for Claude); a plan, with
  Approve and Deny; a question, its choices to tap (one, or several where it says so) or your
  own words. A card says when it will be denied without an answer (30 minutes). A risky
  prompt says why ("Risky: force push") and preselects Deny. Where the hub offers it,
  "Always for this session" sits next to Allow and Deny, with the exact rules it adds
  listed above it.
- **Live:** while a message runs, the app shows what it does as it happens (the last tool
  lines, the reply as it streams, a turn's end), read by a long poll while the session is on
  screen and stopped when it leaves. The transcript stays the record.
- **Images and "Send now":** the composer attaches up to four images (PNG, JPEG, GIF or WebP,
  3.75 MB each; the Apple app turns a HEIC photo or a larger one into a JPEG that fits), and
  "Send now" interrupts the turn under way, shown only while one runs. Both show only when
  the hub answers the live activity and the computer's runner is 1.1 or later; an older one
  would run the text alone.
- **Marking up an image:** a pencil on each attached image opens an editor to draw numbered
  pins, boxes and arrows, each with a short note (12 marks and 200 characters a note at most;
  a tap drops a pin, a drag draws a box or an arrow; undo, clear, and Cancel keeps the image
  as it was). Touch, Apple Pencil and the mouse draw alike on iPhone, iPad, Mac and the web
  app. On Done the flattened image replaces the attachment, a PNG of at most 2048 px on its
  long side, or a JPEG, then a smaller one, until it fits the 3.75 MB the hub takes; the
  picked image stays behind it for the next edit. On send, the notes go under the message's
  text as a numbered list matching the pins, quoted as your own words (`Notes on the
  marked-up image (in my own words):`, then `1. "…"`; with several marked images, each list
  says which image it is about). Nothing changes on the hub, the runner or the message path:
  it is text and an image like any other. The message and its notes together stay under the
  20,000 characters the hub takes.
- **A badge on Sessions** counts the prompts waiting on every computer, read about once a
  minute, and a prompt nobody looks at comes as a push (`session_prompt`, a switch in the
  Apple app's notification settings), its title led by "Needs you" like the session's row.
  The push only opens the session: the card is where the command, the risk and the rules
  are read before an allow. A relayed or Pro push carries no session id itself: the app
  reads it with the push's text (`GET /notifications/{n}`), so it opens that session too;
  with an older hub it opens the Sessions list.
- **New session:** the computer (the ready ones), the repository (the folders it allows, its
  default chosen), an optional branch (checked as the hub checks it), the mode and the first
  message. The session shows in the list at once and opens.
- **Rights granted,** a page of each session (the transcript's More menu; the web app at
  `/session/<id>/rights`): the run's mode and the project's default mode, the permission
  rules as allowed without asking, asked every time and denied, the hooks (event, matcher,
  command), and the settings files read, each with its source (project, local, or the runner
  itself). "No run from the app has reported its rights yet" until one ran. With
  `sessions_shell`, a "Shell commands from Lineup" part says whether its computer allows
  them and what one may do ([Shell commands from the app](#shell-commands-from-the-app)).
- **`!` mode** (only while the hub lists `sessions_shell`): in the composer, a `!` button,
  or `!` typed first in an empty box, turns it into a shell command with its time limit;
  greyed out with how to turn it on when the computer did not. Sending asks for a
  confirmation that shows the exact command; a shell command never waits in the outbox. The
  command shows above the box with how it ended, its output under it in the transcript.
- **Refusals in words:** a device paired with a browser's code (`403 untrusted_pairing`), a
  browser without a passkey (`no_passkey`) or that needs its passkey check first
  (`passkey_required`: the web app runs the check and tries once more), a computer off in
  the app, without a runner, off on its side, or allowing no folder (`409 remote_off`,
  `no_runner`, `computer_off`, `no_repo`), a prompt answered, expired or canceled meanwhile.

## Pro or Perso

Every session is in the space the rule set gives the kind `session`: Perso by default,
Pro once `session` is in `HUB_PRO_KINDS` or in the app's Pro kinds. A change in the app
moves every session at once.

## What it keeps

`HUB_DIR/sessions.sqlite`: the sessions, their messages (as sent, after the hub's own
redaction pass), each session's latest plan, which are open on which computer, and when each
computer last sent; each
response's token counts and each edit's line counts, and each computer's latest plan
windows, and each terminal session's latest live state (its reason, tool and folder name,
when it was seen). With
talking from the app: each computer's switch, the messages waiting or run (a message's
text and images are dropped once it ran) and the prompts, forgotten 30 days after they ended,
and the worktrees each runner keeps (an id, the folder's name, the branch, the sessions and
why), replaced at each of its reports. Each
computer keeps its own state in `~/.claude/session-upload/` (never synced): the runner's
`runner-token` and `remote.json` (its switch, its shell commands' switch and allowed folders)
sit there too. Unpairing a
computer (the app's list of devices) stops its uploads; what it sent stays until you
delete the file.
