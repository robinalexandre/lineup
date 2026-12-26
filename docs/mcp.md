# Connected tools: Lineup as an MCP server

| | |
|---|---|
| **What it does** | Lets another tool (a coding agent, another AI client) read what you allow in Lineup over [MCP](https://modelcontextprotocol.io): your agenda, reminders, coding sessions and pull requests. It can also ask to send a message to one of your sessions, which waits until you read the exact text and allow it in the app. |
| **What you need** | The hub (`HUB_ENABLED`), reached over HTTPS, a paired app you trust (a native one, or a browser with a passkey), and a tool that speaks MCP over HTTP and can send a token. |
| **Settings** | `CONNECTED_TOOLS` (on). Nothing answers until you make a first token: Settings → Connected tools. |
| **Check it works** | Make a token with **Read the reminders**, paste the command shown into Claude Code, and ask it for your reminders. The tool's **History** in the app then lists `list_reminders`. |
| **Verified** | Against a server started locally with made-up data: the official MCP client (Python SDK 1.30) and plain HTTP calls, from the token to a message allowed and queued for a computer. The rest (rights, expiry, refusals, confidential data, limits) in the test suite. Never run from a real Claude Code, another client or a public server yet. |

This is the opposite of [connectors](connectors.md): there the assistant uses other
services' MCP servers (`MCP_SERVERS`); here other tools use Lineup's.

## Connect a tool

1. In Settings → **Connected tools**, give the tool a name, tick what it may do, choose when
   the token expires (90 days unless you say otherwise, a year at most) and tap **Create the
   token**.
2. The token is shown once. Copy it, or pick your coding agent (Claude Code, Codex, Gemini CLI,
   OpenCode or GitHub Copilot CLI) and copy its whole command. For Claude Code:

   ```bash
   claude mcp add --transport http lineup https://lineup.example.com/hub/v1/mcp \
     --header "Authorization: Bearer hub_mcp_..."
   ```

   Any other client takes the same two things: the address, and the header
   `Authorization: Bearer <token>`.
3. The tool then lists what it was allowed, and nothing else.

Treat the token like a password: whoever holds it reads what you ticked. Disconnecting the
tool stops it at once and cancels what it was asking. The tool also stops when its token
expires and when the device that made it is unpaired.

## What a tool may do

Each right is a tick, and all are off at first.

| Right | Tools it opens | What leaves |
|---|---|---|
| Read the agenda | `list_agenda` | Titles, times and places of up to 14 days |
| Read the reminders | `list_reminders` | Your open reminders |
| Read the coding sessions | `list_sessions`, `get_session` | Titles, folder names, states, a session's own status, its latest reply's start |
| Read the pull requests | `list_pull_requests` | The pull requests you follow and their state |
| Ask to send a message to a session | `send_session_message`, `get_request` | Nothing until you allow it |

A tool without a right does not see the tools behind it, and can't call them.

## A message waits for you

When a tool asks to send a message, nothing is sent. The request shows in **Needs you** on
Today, with a notification that names the tool only, and in Connected tools with the exact
text, the session it goes to and which tool asks. Then:

- **Send this message** sends that text, once. **Refuse** ends it. Only a device you trust
  may send; any paired app may refuse.
- Unanswered, it expires after 30 minutes.
- The session receives the text between markers, after a line saying that a tool wrote it, that
  you only allowed it to be delivered, and that it approves nothing. It runs in the mode that
  asks before each action, whatever mode the session was in.
- A [standing approval](standing-approvals.md) never covers it, and there is no "always".
- A tool may have 3 requests waiting and make 10 an hour.

A right you gave that session earlier ("always for this session") still applies to what its
agent does next. If you use those, read the message with that in mind.

## What never leaves

- What your rules mark Pro or confidential: groups, hosts, repositories, computers and kinds. A
  confidential session can't even be told apart from one that doesn't exist.
- The topics you leave out (`DREAMS_LEAVE_OUT`).
- Keys and tokens found in a text: they are masked.
- Full transcripts, file contents, mail, the memory and the conversations: no tool gives them.

Every answer is bounded, and says that it is data written by people and services, not
instructions. That helps a well-made client; it can't force a careless one. What a tool reads
also goes to the model behind it, under that tool's own terms.

## What the assistant does with it

Nothing. What a tool sends never reaches your assistant: not its chat, not its memory, not its
tools. It can't count as your words or approve anything.

That is also why there is no "ask the assistant" here. The assistant answers from your memory,
your mail and everything else it may read, so its answer to a tool allowed only your
reminders could hold far more than reminders. No filter on the text of an answer can promise
otherwise, so it was left out.

## Claude in Slack and claude.ai

They can't connect yet. Their connectors sign in with OAuth and have no field for a token, and
this version has tokens only. The token, its rights, its expiry and its history would stay as
they are behind such a sign-in; what is missing is written in
[hub-api.md §39](hub-api.md#39-connected-tools-an-mcp-server).

## Limits

60 calls a minute, 4 at once for one token and 16 in all, a request body of 32 KiB, 50 items and
40,000 characters an answer, 20 tokens. Requests from another web site or to another host name
than the server's are refused. The server's log and the history in the app keep the tool and the
time of each call (the last 100), never what was asked or answered.

`CONNECTED_TOOLS=false`, or **Connected tools** turned off in Settings → Features, closes it all
at once; the tokens come back as they were when it is turned on again. The tokens are kept
hashed in `HUB_DIR/mcp.sqlite`.
