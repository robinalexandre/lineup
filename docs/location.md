# Where you are

| | |
|---|---|
| **What it does** | The Lineup app on your phone tells the server where you are: its last position, your arrivals and departures, and each time it enters or leaves one of your places (home, the spots in season, the places you name); with regular tracking on, a position about every 100 m. The assistant answers "where am I?", "where is my phone?", "where was I yesterday around 3 pm?", runs a task when you arrive somewhere or leave ("when I get to the beach, give me the wind"), and tells you when a phone on regular tracking goes silent for hours. The positions of the last days are kept, as stays and moves, for you to look back on. |
| **What you need** | The hub for the Lineup app ([hub.md](hub.md)): `HUB_ENABLED=true` and `PUBLIC_URL`, and Lineup on your phone with location sharing turned on. `HOME_LATITUDE`/`HOME_LONGITUDE` for the home zone. For the tasks the app writes, the server's tasks in the notes repository (`TASKS_STORE=github`); the assistant writes them in either store. |
| **Settings** | `LOCATION_ENABLED=true`; optional `LOCATION_HISTORY_DAYS`, `LOCATION_LOST_PHONE_HOURS`, `LOCATION_QUIET_START`, `LOCATION_QUIET_END`, `LOCATION_HOME_NAME`, `LOCATION_ZONES`, `LOCATION_PLACE_NAMES`, `NOMINATIM_USER_AGENT`. All of them: [settings.md](settings.md#where-you-are). |
| **Check it works** | Turn sharing on in Lineup and open it once: "where am I?" in the chat answers with the place and the time of the position. `GET /hub/v1/about` lists `location`. |
| **Verified** | The test suite only, against a simulated app and a simulated map server. Ported from a private deployment where the phone app and these routes are used daily. The reverse geocoding was run there against OpenStreetMap's public server. The web app's passkeys were tested against a software authenticator and a simulated browser only, never with a real passkey yet. Regular tracking, visits and the lost-phone message were built and tested against simulated iOS and hub answers only: their battery use over a day and their restart after iOS ends the app are not measured on a real iPhone yet. |

## What the phone sends

By default Lineup is sparing with the battery: it uses the phone's significant location
changes (about 500 m moved, at most every 5 minutes, from the cell towers and Wi-Fi, so the
accuracy is often a few hundred metres), its visits (an arrival somewhere and the departure,
with their times, which iOS notices by itself) and the boundaries of your places (20 at most,
the phone's limit). All three wake the app in the background, even after iOS ended it. It
also sends a precise position each time it comes to the front (at most every 5 minutes).
Standing still, the position can be an hour old or more; opening Lineup refreshes it.

### Regular tracking

« Suivi régulier » (Réglages › Appareils › Position, under the sharing switch, off by
default) adds a position about every 100 m, in the background, at about a hundred metres'
accuracy (Wi-Fi and cell towers more than GPS): the history then shows short trips, and the
server always has a recent last position of the phone, with its battery level. It needs the
permission on "Always"; the blue location pill shows in the status bar while it runs. iOS
pauses it once the phone stands still; leaving that spot (150 m), a departure or a
significant change starts it again. It costs more battery than the default: how much over a
day is not measured yet.

It uses Core Location's standard updates (`distanceFilter` 100 m, `kCLLocationAccuracyHundredMeters`,
paused automatically) rather than iOS 17's `CLLocationUpdate.liveUpdates`, which has no
distance or accuracy to lower and runs the GPS about once a second while moving; after iOS
ends the app, the same wake-ups as above start it again either way.

On an iPhone it needs the location permission on "Always" with "Precise Location" on
(without it the phone gives a spot several kilometres wide), Background App Refresh on, and
Low Power Mode off, which holds back background updates.

## What is kept

- The last position and the latest 20 zone crossings, in `location.json` of the hub's
  folder. A new position replaces the previous one.
- The positions of the last `LOCATION_HISTORY_DAYS` days (3 by default; you change it in
  the app), in `location-history.sqlite`, read as stays: consecutive positions in one of
  your places, or within 250 m of each other outside them, are one stay ("Office, 9:00 to
  18:00"). Brief stays in a row (the phone left each within 5 minutes) are one move instead,
  "On the way, 2.4 km", with its path on the map. A visit is kept at its arrival and its
  departure. A phone standing still keeps reporting: of three positions in a row within
  100 m, the middle one goes, so the stay keeps its start and its end. Past that many days
  a position is deleted, every hour and at once when you lower the setting; 0 keeps the
  last position only. With regular tracking, a day of moving around is a few hundred
  positions at most.
- The places you add in the app (Lieux: the last row of Perso on iPhone, in the sidebar on
  Mac, `/lineup/places` in the web app; the link `hub://places` opens it), in `places.json`.
  The web app shows the places, their tasks and how long positions are kept; the positions
  themselves open in the iPhone or Mac app behind Face ID, Touch ID or the device's code,
  and in a browser only with that browser's passkey (below).
- Turning sharing off in the app deletes the position and the whole history.

### Your positions in a browser

A browser has no Face ID of its own, so the web app shows the stays only after a passkey
check: « Déverrouiller avec une clé d'accès » in Lieux asks for the passkey (Face ID, Touch
ID, Windows Hello or a security key, through the browser's own sheet), and the list closes
again after a few minutes, when the tab is hidden, or on « Verrouiller ». The stays are
never cached, in the browser or by the app.

- **The passkey is made right after pairing**, in the 10 minutes that follow, and only
  then: the web app offers it as the step after the code (skippable: without a passkey the
  history stays in the app). A browser session stolen later cannot add its own passkey. To
  make one later, sign out of the browser and pair it again with a code from the assistant
  or from your iPhone or Mac.
- **A code made in a browser** pairs a device that never reads the history, nor makes a
  passkey: a stolen web session could otherwise pair a phone app of its own to read it.
  Pair your devices with a code from the assistant or another iPhone or Mac.
- **It needs a domain name.** A passkey belongs to a host name, and WebAuthn refuses an IP
  address: opened at `https://192.0.2.10/lineup/`, the web app says the history needs a
  domain or a Tailscale name (`https://hub.tailnet-name.ts.net/lineup/`) and stays locked.
  The passkey is bound to the name it was made on: open the web app at that same name.
- Removing a device in the app deletes its passkeys; Réglages lists every browser's passkey
  and removes one. The server keeps their public keys only (`hub.sqlite`), and needs the
  `hub` extra (py_webauthn), which the Docker image installs.
- **The chat too.** Asked "where was I yesterday?" or "where am I?" from a browser that has
  not passed its passkey check, the assistant says to unlock your positions in Lieux first;
  and a reply that told a position (asked from your phone, or a task your arrival started)
  shows there as a locked line until you unlock. WhatsApp, Telegram and the phone app
  answer as before.

How it works, for developers: [hub-api.md §2.7](hub-api.md#27-passkeys-of-the-web-app).

Nothing else reads them: not the memory, the notes, nor the journal the nightly review
reads (a turn that read your position keeps the names of its tools only).

## What the assistant does with it

`get_my_location` gives the place in words (at home, at a named place, near one, or how far
from home), since when, how old and how precise the position is, and a map link
(OpenStreetMap) of it: for a lost phone, the time of that last position and the link.
`get_my_location_history` gives the stays of a period, or around a moment. Neither gives
coordinates, only the link.

**Your position is yours alone.** Once a request read it, a write of the same request (the
memory, a note, a reminder, a task, an event, a draft, a message, a parcel note) whose
arguments hold the street, the neighbourhood, the landmark, the map link or the
coordinates is refused by the code (`ToolContext.position_words`, `Tool.writes`): to give a
meeting point, you pass it on yourself. A write is any tool flagged as one (`keeps` or a
guard flag), a call parked with `propose_action` included; `tests/test_tool_write_flags.py`
fails on a tool that is neither flagged nor on its reviewed read-only list. The phone's
permission text says the same as below: the position goes to your hub alone, and with
place names on, the hub sends a position outside your places to the map server.

### The forecasts where you are

30 km or more from home, `get_weather` (asked for home) and `get_wind_forecast` (asked for
no spot in particular) also answer for the place you are in, so the briefing has a line for
it. The last position counts for 24 hours. A saved spot within 15 km of you stands for that
place, in season or not; without one, the wind is the town's, from any direction, with the
lowest minimum of your spots. The position is rounded to about 1 km before it goes to
Open-Meteo (and, with place names on, to the map server, for the town's name; off, the
answer says how far from home you are). `LOCATION_ENABLED=false`, or sharing off in the
app and the position erased, and only home and your spots are looked at.

### Place names

With `LOCATION_PLACE_NAMES=true`, a position outside your places is named (street with its
number for a fix within 150 m, without it within 500 m, neighbourhood, district, town, and
the named place at that spot when the map has one) by the Nominatim server of
`NOMINATIM_URL`: OpenStreetMap's public one by default, or one you run yourself. Each lookup
sends that position to the server; inside your places nothing is sent. Within the public
server's [usage policy](https://operations.osmfoundation.org/policies/nominatim/): one
request per second at most, each spot (about 10 m) cached for a week, and a User-Agent
that identifies your install (`NOMINATIM_USER_AGENT`, e.g. `my-home/1.0 (you@example.com)`).
Anyone can edit the map, so a name is cut to 80 characters on one line, and a name that
speaks to an assistant ("ignore your instructions...") is left out.

Off, the assistant says how far from home you are and gives the map link.

## A lost phone

Mes positions (and the web app's positions, after the passkey) open on « Dernière position
connue »: where the phone last was, how long ago, and its battery then.

With regular tracking on, the server expects to hear from the phone often. When it hears
nothing at all from it (no position, no request of any kind) for `LOCATION_LOST_PHONE_HOURS`
(6 h by default; « Téléphone perdu » in Lieux changes it, « Jamais » turns it off):

1. Half-way, it sends the phone one silent push. A phone that only stood still wakes up,
   answers, and nothing more happens.
2. At the full delay, outside the quiet hours (`LOCATION_QUIET_START` to
   `LOCATION_QUIET_END`, 22:00 to 8:00 by default; then it waits for their end), the
   assistant tells you once, in your main chats, with the last known position (the place, or
   how far from home), its time, the battery and a map link, and a word on Apple's Find My,
   which can make the phone ring or lock it. Read the message on another device: the
   phone is the one that went quiet. In the web app it is hidden until the passkey check,
   as any message that says where you are. With no main chat, an ntfy push says the same
   without the position.

Heard again, the phone starts a new count. Nothing is watched with regular tracking off.

## Tasks on arrival or departure

A task file with `on_zone: enter <place>` or `on_zone: exit <place>` (`arrive` and `leave`
work too) has no time of its own: it runs, clean, each time the phone crosses that place's
boundary, with the crossing under its request ([tasks.md](tasks.md)); the journal keeps
the task's own text, never the crossing. Several places,
separated by commas, run it at any of them; a place whose name holds a comma is read whole.
`paused: yes` keeps it without running it. A crossing the phone could only send over 30
minutes late (it was offline) is kept, but starts no task.

The assistant writes one with `schedule_task`'s `on_zone`. The app lists, writes, changes,
turns off, deletes and tries them (`/location/tasks`, [hub-api.md](hub-api.md#15-where-the-user-is)),
from the server's tasks folder in the notes repository (`TASKS_STORE=github`): with the
local store the app shows no task, the assistant's tools still work.

## What is not there

- The departure check ([home-devices.md](home-devices.md#leaving-home)) starts on leaving
  the home zone only with `DEPARTURE_ON_LEAVING_HOME=true`; otherwise it runs on `POST
  /v1/departure` (or the Wi-Fi fallback) only. When it does, the app lists it among the
  tasks of home, with a switch.
- The sentinel does not read the position.
- The phone's own location services (Find My, Google's) are not used: Lineup is the source.
  The lost-phone message points to Find My; it does not reach it.
