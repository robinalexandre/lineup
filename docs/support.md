# Lineup support

Lineup is the iPhone and Mac app of a personal assistant you host yourself, on your own
server: your hub. The app shows what waits for you and lets you act on it. Both are open
source, maintained in [github.com/robinalexandre/lineup](https://github.com/robinalexandre/lineup).

## Getting started

1. Set up your hub: [install.md](install.md) puts it on a server in a few steps, then
   [hub.md](hub.md) turns on what the app needs.
2. Open Lineup and tap **I already have a server**. The same screen explains how to get a
   server when you have none: the site's step-by-step guide, the same in plain words, or the
   install command.
3. Type your hub's address: Lineup checks that a hub answers there.
4. Type the pairing code your hub gives you, scan its QR code, or open the pairing link it
   sent.
5. Confirm the server's address, then choose which notifications to allow.

Only want to look? Tap **Try the demo** on the first screen to explore the app on sample data.
Nothing is sent anywhere. Leave the demo from Settings › About › **Leave the demo**, or
from the banner at the top of the lists.

## Common questions

**The app says this device is no longer paired.** Your hub revoked it, or its token
expired. Ask your hub for a new pairing code and pair again.

**A screen says a feature is turned off on my hub.** Turn it on again in Settings ›
Features, or on the hub. Its data was kept.

**I get no notifications.** Check that notifications are allowed for Lineup in your device's
settings and in Lineup's Settings › Notifications. How notifications reach the App Store app
is explained in the privacy policy ([privacy.md](privacy.md#notifications)); a copy you
build and sign yourself receives them from your hub directly
([hub.md](hub.md#push-notifications)).

**Does the app work offline?** Yes. It shows the last copy it received, and sends what you
changed once the connection is back.

**My hub runs at home, without HTTPS.** Lineup reaches a hub at a home network address over
plain HTTP, once you allow local network access, and marks the connection as not encrypted;
anywhere else it needs HTTPS ([install.md](install.md#a-server-at-home)).

**What does the publisher see of my data?** Nothing. See the [privacy policy](privacy.md).

**Which languages?** English, French, Spanish and Simplified Chinese.

## Contact

- **A question, a bug, an idea**: open an issue on
  [github.com/robinalexandre/lineup/issues](https://github.com/robinalexandre/lineup/issues).
  Say which device, its system version and Lineup's version: Settings › About › **Copy
  diagnostics** gives them all, and holds no token and no content.
- **A security problem, or anything you would rather not write in public**: the private
  form of [SECURITY.md](../SECURITY.md). Only the maintainer reads it.

Lineup is maintained by one person in their own time: answers usually come within a few
days.
