# Siri

| | |
|---|---|
| **What it does** | Talk to the assistant with Siri on an iPhone, an iPad, a Mac, a HomePod or CarPlay; briefings and a "leaving home" check as Shortcuts. |
| **What you need** | The Lineup app paired with the hub, its chat on ([hub-api.md §20](hub-api.md#20-chat)). Without the app: the agent reachable from the phone ([setup.md, step 4](setup.md#4-reaching-the-agent)) and a Shortcut (below). |
| **Settings** | None on the agent's side; `ASSISTANT_NAME` is the name the app says. Optional, in the app's build: `LINEUP_ASSISTANT_NAME`. |
| **Check it works** | "Hey Siri, ask Lineup" → "What do you want to tell <name>?" → your request → a spoken reply, and the exchange in the app's chat. |
| **Verified** | The app's intent is tested against the hub's mock (send, bounded wait, reply, long turn, no network) and builds for iOS and macOS; the phrases and the name synonym were not tried with Siri on a device. The Assistant widget was neither built nor run where it was written (no Xcode there). The Shortcut path below was not run against the real service: `scripts/build_shortcuts.py` needs macOS, which was not at hand. |

Siri can't pass free text in its trigger phrase, so the exchange is two steps:
"Hey Siri, ask Lineup" → "What do you want to tell <name>?" → your request → spoken reply.

## With the Lineup app

The app gives Siri an action, **Envoyer un message à l'assistant** (*Send a message to the
assistant*), with ready phrases that need no setup: "Dis Siri, demande à Lineup", "Dis à
Lineup", "Message pour Lineup"; in English "Ask Lineup", "Tell Lineup", "Message for
Lineup". The same action runs from the Shortcuts app, Spotlight and the Action button, on
the iPhone, the iPad and the Mac.

- The message goes to the app's chat, as if typed there. Siri waits up to 20 seconds and
  reads the reply; a longer one arrives in the app, with a notification.
- Actions the assistant proposes are never approved by voice. Siri says how many wait and
  offers to open the chat on their card, where each one is ticked by hand.
- From a locked device Siri only sends: it never says the reply there ("C'est envoyé, je te
  réponds dans Lineup"), which comes as the usual notification, and the hub lets that turn
  write nothing without your tap in the app (`locked`, hub-api §20.3).
- The control **Parler à <name>** (Control Center, the Lock Screen, the Action button)
  opens the chat with a voice message already recording.
- The widget **Assistant** (Home Screen, Lock Screen, the Mac's desktop) shows the assistant's
  name and two buttons: **Question** opens the chat with the keyboard up, **Vocal** (*Voice*)
  opens it with a voice message already recording. Apple lets no widget take text or use the
  microphone, so both open the app. On the Lock Screen the round widget asks a question, the
  rectangular one has both buttons, and the phone unlocks first.

**Saying the assistant's name.** Apple only lets an app's phrases name the app. Two ways
around it:

1. In the app's build, set `LINEUP_ASSISTANT_NAME` (in `apple/Config/Signing.xcconfig`, or the
   Xcode Cloud workflow's environment): the name becomes a synonym of "Lineup" for Siri, and
   "Hey Siri, ask <name>" works. It is fixed at build time.
2. Without rebuilding: in the app, the chat's title (the assistant's card) › **Parler avec Siri** shows the
   steps: in the Shortcuts app, a new shortcut with the action *Envoyer un message à
   l'assistant*, named after the assistant; then "Hey Siri, <name>" runs it. No app can
   create that shortcut for you.

## Without the app: a Shortcut calling the agent

The rest of this page builds Shortcuts that call the agent's API directly (`/v1/ask`), for a
HomePod, CarPlay, or a phone without the app. They keep working alongside the app.

## Ready-made Shortcuts (macOS)

```bash
python scripts/build_shortcuts.py --url https://agent.example.com --token "$AGENT_API_TOKEN" \
  --name "$ASSISTANT_NAME" --language en \
  --quick "My day=What's on my calendar today?" \
  --quick "Weather=Do I need an umbrella today?"
open shortcuts/*.shortcut
```

This builds the main Shortcut (named after `--name`, which is also the Siri phrase),
**Briefing**, **Recap** and one Shortcut per `--quick`, signed with your Apple ID; adding
them on the Mac syncs them to the iPhone. `--language fr` gives French prompts and
requests. The files contain the token: don't share them. The sections below explain how to
build them by hand.

- After each reply the API adds `"follow_up": true`, unless you closed the conversation
  ("no thanks", "that's all"), and the Shortcut runs itself with the reply as its input:
  Siri reads it and listens again, without "Hey Siri". Stay silent to stop too.
- Frequent questions get their own Shortcut (`--quick`), so one phrase asks them.
- Briefing and Recap send every open reminder with its due date and `"display":
  "notification"`: the agent writes the reply to be read (digits, no questions) and the
  Shortcut posts it as a notification instead of speaking it, so it can't be missed.

## Build the Shortcut (iPhone, Shortcuts app)

1. New Shortcut, named after your assistant (the name is the Siri phrase; pick something
   easy to say).
2. **Ask for Input**: type *Text*, prompt `Yes?`.
3. **Get Contents of URL**
   - URL: `https://agent.example.com/v1/ask`
   - Method: `POST`
   - Headers: `Authorization` = `Bearer <AGENT_API_TOKEN>`, `Content-Type` = `application/json`
   - Request Body: *JSON*
     - `text` = *Provided Input*
     - `conversation_id` = `siri`
4. **Get Dictionary Value**: key `actions` from *Contents of URL*.
5. **Repeat with Each** item in *Dictionary Value* (the agent's phone actions):
   - **Get Dictionary Value** `type` from *Repeat Item*.
   - **If** *Dictionary Value* is `reminder`:
     - **Get Dictionary Value** `title` from *Repeat Item*, then `due` from *Repeat Item*.
     - **If** `due` has any value: **Get Dates from Input** (*due*), then **Add New
       Reminder** with the title, *Remind Me* on, alert at *Dates*.
       **Otherwise**: **Add New Reminder** with the title only.
   - End If.
6. **Get Dictionary Value**: key `reply` from *Contents of URL*.
7. **Show Result**: *Dictionary Value* (Siri reads it aloud).

Plain reminders ("Hey Siri, remind me to...") are faster through Siri itself. The agent's
reminders help when they come out of a conversation ("remind me to answer Sam's email
tonight").

## Morning briefing

A second Shortcut, **Briefing**, sends open reminders along with the request. That is
the way that needs nothing but the iPhone; with an iCloud login the agent can also read
and change Apple Reminders by itself, from any client ([apple.md](apple.md)). By hand:

1. **Find Reminders** where *Is Not Completed*, sorted by due date.
2. **Repeat with Each**: **Text**: *Repeat Item* (title) `·` *Due Date*.
3. **Combine Text**: *Repeat Results* with *New Lines*.
4. **Text**: `Open reminders (title · due):` followed by *Combined Text*.
5. **Get Contents of URL** as above, with JSON body:
   - `text` = `Give me the morning briefing`
   - `conversation_id` = `siri`
   - `context` = *Text*
   - `display` = `notification`
6. Same `actions` loop as the main Shortcut, then **Show Notification** with the reply.

What the briefing covers follows `BRIEF_SECTIONS` and `WEATHER_DETAIL`.

To get it without asking: Shortcuts > Automation > **When my alarm is stopped** > Run
*Briefing*, with *Run Immediately* on.

## Evening recap

Duplicate **Briefing** as **Recap** and change `text` to `Give me the evening recap`. It
covers what is still open today and what is coming tomorrow. Automation > **Time of Day**
(e.g. 21:00) > Run *Recap*.

## Leaving home

`python scripts/build_shortcuts.py ... --departure` also builds a **Leaving home**
Shortcut. Then on the iPhone: Shortcuts > Automation > **Leave** > your home address,
**Any Time**, **Run Immediately** (not *Run After Confirmation*) > Run Shortcut *Leaving
home*. By hand, the Shortcut is:

1. **Get Contents of URL**
   - URL: `https://agent.example.com/v1/departure`
   - Method: `POST`
   - Header: `Authorization` = `Bearer <AGENT_API_TOKEN>`
   - Request Body: *JSON*, `conversation_id` = `siri`
2. **Get Dictionary Value**: key `reply` from *Contents of URL*.
3. **If** *Dictionary Value* has any value: **Show Notification** with it.

The agent checks the devices that are set up
([home-devices.md](home-devices.md#leaving-home)). Nothing comes when everything is
locked and off; otherwise the notification lists what was left and what the agent can do
about it. To have it done: "Hey Siri, <assistant name>" → "Yes" (or "Yes except 2"). Both
Shortcuts use the conversation `siri`, which is what links the two; this one is kept for
`CHAT_CONVERSATION_TTL_SECONDS` (12 hours), so the yes can wait until you have parked.

## Leaving the car

With a connected car set up ([home-devices.md](home-devices.md#leaving-the-car)), the agent
can check the car when your phone lets go of it. Add these personal automations on the
iPhone, each **Run Immediately** with its notification off, each with one action, **Get
Contents of URL** (Method `POST`, Header `Authorization` = `Bearer <AGENT_API_TOKEN>`,
Request Body *JSON* with `push` = `true` and `conversation_id` = `siri`, or `deliver` =
`chat`):

- **CarPlay** > **Disconnects**: `https://agent.example.com/v1/car-left?link=carplay`;
- **Bluetooth** > your car > **Is Disconnected**: `.../v1/car-left?link=bluetooth`;
- **CarPlay** > **Connects**: `.../v1/car-connected?link=carplay`;
- **Bluetooth** > your car > **Is Connected**: `.../v1/car-connected?link=bluetooth`.

Either link going down counts (wired or wireless CarPlay, or Bluetooth alone); the two
"connects" ones keep a phone that only switched from Bluetooth to CarPlay from counting as
leaving. A few minutes later, the notification says what was left (nothing when the car is
locked and shut); "Hey Siri, <assistant name>" → "Yes" locks it.

## HomePod

- Home app > Home Settings > your profile > enable **Personal Requests** for the HomePod.
- HomePod runs the Shortcut through your iPhone, so the iPhone must be nearby and online.

## Confirmations

Locks, alarm and covers need a yes in a *second* request:

> "Hey Siri, Assistant" → "Lock the front door" → "Do you want me to lock the front door?"
> "Hey Siri, Assistant" → "Yes" → "Done."

Using the same `conversation_id` (`siri`) is what links the two. Conversations expire after
`CONVERSATION_TTL_SECONDS` (5 minutes by default).

## Security

The token in the Shortcut opens your house to whoever has it: don't share the Shortcut
as-is (sharing includes the header). Rotate `AGENT_API_TOKEN` in `.env` if it leaks.
