# Usage analytics

| | |
|---|---|
| **What it does** | Keeps, on your own server, which screens and actions of the Lineup apps you use, which loads are slow and whether a notification led you to the screen it pointed at. Settings has a simple summary: the screens and actions you use most and least, the slowest screens, and what became of your notifications. |
| **What you need** | The hub for the Lineup app ([hub.md](hub.md)): `HUB_ENABLED=true`. Nothing else: it is on by default and you switch it off in the app. |
| **Settings** | `USAGE_ANALYTICS_ENABLED` (default `true`) and `USAGE_RETENTION_DAYS` (default `90`). All of them: [settings.md](settings.md#usage-analytics). |
| **Check it works** | Use the app for a few minutes, then open Settings > Usage summary: the screens you opened are listed, and `GET /hub/v1/usage/summary` answers with the same counts. The summary reads well after a few days of use. |
| **Verified** | The test suite only, against a simulated app: the allow-list, the store, the summary and the switch. The apps' side was not run against a real server from this repository. |

## What is kept, and what never is

- **Names, counts and durations only.** An event is a kind (a screen opened, an action used, a
  slow load, a notification opened), a short name such as `sessions`, `mark_done` or
  `api.reminders`, a time and, for a slow load, how many milliseconds it took.
- **Never content.** No message, mail, pull request, note, transcript or search text, no item
  title and no id of what you opened. The server checks every event against a fixed list
  (`usage_analytics.py`): the kinds, the fields of each kind, and a name that must be a short
  lowercase slug. A field the list does not know is refused with `422`, not ignored, so a
  mistake in an app cannot slip text in. `tests/test_usage_analytics.py` tries free text in
  every field and name.
- **Only on this server.** The apps send their events to the server they are paired with and
  to nothing else: not to Lineup's relay, not to us, not to a model provider. They are kept in
  `HUB_DIR/usage.sqlite` (mode 600, next to the hub's other databases and in its backup). No
  event is written to the log or the journal, and the assistant does not read them.
- **Which events.** A screen shows (by kind, `sessions`, never one session), a write you made
  goes out (`mark_done`, `merge`), a load took longer than 1.5 seconds (`api.reminders`), a
  notification was opened and the screen it led to. The web app has no notifications and
  sends none of the last kind.
- **Few and light.** The apps queue events and send them together a few seconds later, up to
  100 at a time, and also when they go to the background. A post that fails is dropped, never
  retried in a loop; one sent twice is kept once.

## The off switch and the purge

- **Off switch.** Settings > Usage summary has "Collect usage" (or Settings > Features, like
  any feature). Off: the apps stop sending, the routes answer `404` and **the server drops
  everything it kept**. Turning it on again starts from nothing. `USAGE_ANALYTICS_ENABLED=false`
  does the same at start, and deletes the file.
- **Purge.** Events older than `USAGE_RETENTION_DAYS` (90 by default) are dropped, hourly and
  whenever you change the choice. The app offers 7, 30, 90, 180 and 365 days.
- **Clear now.** "Clear the summary" in the same screen deletes every event at once
  (`DELETE /hub/v1/usage`).

## How to read the summary

- **Most and least used.** The screens and actions seen at least once in the window you pick
  (7, 30 or 90 days). A screen you never opened is not listed: the server does not know the
  names of what you did not use.
- **Slow.** For each resource that took more than 1.5 seconds: how often, the median and the
  slowest tenth.
- **Notifications.** For each kind of notification you opened: how many times, and how often
  the screen it pointed at opened within 30 seconds after, on the same device.

An older app, or a server that does not list `usage_analytics`, sends and shows nothing; this
app works with an older server the same way ([compat.md](compat.md)).

## The API

[hub-api.md §35](hub-api.md#35-usage-analytics): `GET` and `PUT /usage/settings`,
`POST /usage/events`, `GET /usage/summary`, `DELETE /usage`.
