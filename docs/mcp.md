# Connected tools: Lineup as an MCP server

| | |
|---|---|
| **What it does** | Lets another tool (a coding agent, another AI client) read what you allow in Lineup over [MCP](https://modelcontextprotocol.io): your agenda, reminders, coding sessions and pull requests. It can also ask to send a message to one of your sessions, which waits until you read the exact text and allow it in the app. With rights of their own, it reads your knowledge base and saves notes there. claude.ai connects too, by signing in with a code. |
| **What you need** | The hub (`HUB_ENABLED`), reached over HTTPS, a paired app you trust (a native one, or a browser with a passkey), and a tool that speaks MCP over HTTP and can send a token, or sign in with OAuth. |
| **Settings** | `CONNECTED_TOOLS`, `CONNECTED_TOOLS_READ_NOTES`, `CONNECTED_TOOLS_SAVE_NOTES` (on; each is a switch in Settings → Features). Nothing answers until you make a first token: Settings → Connected tools. |
| **Check it works** | Make a token with **Read the reminders**, paste the command shown into Claude Code, and ask it for your reminders. The tool's **History** in the app then lists `list_reminders`. |
| **Verified** | Against a server started locally with made-up data: the official MCP client (Python SDK 1.30) and plain HTTP calls, from the token to a message allowed and queued for a computer. The rest (rights, expiry, refusals, confidential data, limits) in the test suite. The sign-in: the same official client, which found the server, registered, showed the code and renewed its token by itself. For real, claude.ai connected to a public server and saved notes there. Reading the notes was tried in the test suite only. Never run from a real Claude Code yet. |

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
| Read your notes | `search_notes`, `read_note` | The personal notes it searches for and opens, whole |
| Ask to send a message to a session | `send_session_message`, `get_request` | Nothing until you allow it |
| Save notes in your knowledge base | `save_note` | Nothing: a note comes in, at once |

A tool without a right does not see the tools behind it, and can't call them.

## Connect claude.ai

claude.ai's connectors, and other tools that open a sign-in page, take no token. They sign in
with OAuth, and you allow them with a code:

1. In Settings → **Connected tools**, tap **Connect with a code** and copy the address. New
   connections are open for 15 minutes; the rest of the time, nobody can ask.
2. In claude.ai: Settings → Connectors → add a custom connector, paste the address, connect.
3. Your browser opens a page of your server with a code of 8 characters. Type it in Lineup, check
   the name and where the access goes, tick the rights, choose when it expires, and allow.
4. The page goes back to claude.ai by itself. The connector works in the Claude apps too, Chat and
   Cowork alike.

Only type the code of a page you opened yourself: whoever is behind that page gets the access.
The connection is then a tool like the others, with its history and **Disconnect**. When it
expires, connect it again.

This needs `PUBLIC_URL` to be an `https` address, with no path, that Anthropic's servers reach: a
server on your home network or on Tailscale alone can't be connected to claude.ai. Without such
an address the button is not shown.

## Save notes from a conversation

Conversations held in the Claude app outside its Code tab never reach Lineup by themselves: they
stay on Anthropic's side. With the right **Save notes in your knowledge base**, Claude keeps what
you ask it to, or what it finds worth keeping at the end.

- **Saved at once.** There is no question: that is what the right means. Leave it unticked if you
  would rather not.
- **Marked as the tool's word.** The note says which tool wrote it, and never counts as something
  you said. Your assistant reads it as it reads the notes made from your coding sessions. Like
  them, it may repeat what a page or a file read in the conversation said: delete one that looks
  wrong.
- **Never over another note.** A tool adds notes, it changes and deletes none. 30 a day at most,
  8,000 characters each; keys and tokens are masked.
- **Yours to remove.** Connected tools lists the latest 50 with **Delete**, even once the tool is
  disconnected.

Only what Claude sends is kept, not the conversation. To have it done without asking each time, add
a line to your instructions in Claude, such as: "At the end of a conversation where we decided
something, save it with Lineup's save_note."

It needs the [knowledge base](knowledge.md), with notes the server may write and that stay
private; the right says "Not on this server" otherwise.

## Go on elsewhere with what you started

With the right **Read your notes**, a tool searches your knowledge base and opens what it finds.
Together with the notes your assistant saves when you ask
([knowledge.md](knowledge.md#notes-you-ask-the-assistant-to-save)), work goes both ways:

- **From Lineup to claude.ai:** tell your assistant "I'll go on with this in claude.ai". It saves
  where things stand. Then, there: "pick up what I started with Lineup about the trip".
- **From claude.ai to Lineup:** ask Claude to save where you are, then ask your assistant for it.

**What the tool opens goes to the service it runs on**, claude.ai for one, under its own terms.
That is why the right is off until you tick it. Some notes never leave, ticked or not: those your
rules mark Pro, those that name confidential work or a topic you leave out, those someone else
wrote, and your assistant's memory. A note held back reads as one that does not exist.

A new note takes a few minutes to be found.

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
- Full transcripts, file contents, mail, the memory and the conversations: no tool gives them. The
  personal notes leave only with the right to read them.

Every answer is bounded, and says that it is data written by people and services, not
instructions. That helps a well-made client; it can't force a careless one. What a tool reads
also goes to the model behind it, under that tool's own terms.

## What the assistant does with it

Nothing by itself. What a tool sends never reaches your assistant's chat, its memory or its tools.
It can't count as your words or approve anything. The one exception is a note it saved, with the
right you gave it: the assistant finds it when it searches your knowledge base, as that tool's word.

That is also why there is no "ask the assistant" here. The assistant answers from your memory,
your mail and everything else it may read, so its answer to a tool allowed only your
reminders could hold far more than reminders. No filter on the text of an answer can promise
otherwise, so it was left out.

## Limits

60 calls a minute, 4 at once for one token and 16 in all, a request body of 32 KiB, 50 items and
40,000 characters an answer, 20 tokens. The sign-in's open routes take 30 calls a minute from one
address, 20 browsers at once. Requests from another web site or to another host name
than the server's are refused. The server's log and the history in the app keep the tool and the
time of each call (the last 100), never what was asked or answered.

`CONNECTED_TOOLS=false`, or **Connected tools** turned off in Settings → Features, closes it all
at once; the tokens come back as they were when it is turned on again. The tokens are kept
hashed in `HUB_DIR/mcp.sqlite`.
