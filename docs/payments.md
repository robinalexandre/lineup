# Payments: paying on a shop's site

| | |
|---|---|
| **What it does** | The assistant prepares a purchase in the remote browser; when you approve it on a card in the Lineup app, by typing your card's security code there and confirming it is you (Face ID, Touch ID or your validation code), the code fills the shop's payment form with the card you saved and presses the shop's button, once. |
| **What you need** | The [remote browser](browser.md), a key that encrypts your card, your validation code (the one that opens the door) and the Lineup web app or the Apple app (iPhone, Mac), up to date. The app sets up the key and the code ([below](#set-it-up-from-the-app)). Without one of them Payments can't be turned on, and the app's switch says what is missing. A virtual card with a spending limit is strongly advised. |
| **Settings** | `PAYMENTS_ENABLED` (off by default; the app's switch "Payments" sets it), `PAYMENTS_KEY` (required), `UNLOCK_TOTP_SECRET` or `UNLOCK_PHRASE` (required). All of them: [settings.md](settings.md#remote-browser). |
| **Check it works** | Turn "Payments" on in the app's settings, save a card there, then ask in the app's chat to buy something small on a shop's site: a card under the reply shows the amount, the shop and the card used, and waits for your security code and your proof. |
| **Verified** | Only against a fake shop in the test suite (`tests/test_payments.py`): no real card, no real payment, no real browser and no real shop's form was ever driven. Never run: a real checkout, a payment provider's frames (Stripe, Adyen, PayPal...), 3-D Secure, a real Face ID or Touch ID on a purchase, the Apple app against a real server (its Payments screen, approval card and setup are tested in the iPhone simulator, against the app's mock server only). |

Off by default, and new: try it with a virtual card that has a low limit.

## Set it up from the app

Settings, Features, Payments, Configure, then "Set it up step by step" (the web app, the
iPhone and the Mac):

1. **The remote browser**: the screen says whether the server has it. If not, set it up as in
   [browser.md](browser.md).
2. **The card's key**: one tap, and the server makes it. It is never shown.
3. **Your validation code**: scan the QR code with your authenticator app, or open it on this
   device, then type the six digits it shows. The code is kept only once they are right. The
   same code is then asked for your door and your car.
4. **Turn it on**: the server restarts, and you save your card. You can then turn on Face ID
   or Touch ID in the Apple app (Settings, Security) instead of typing the code each time.

**The first code is for a trusted device only**: the iPhone or Mac app paired with a code from
the server or from a trusted device, or a browser with a passkey, checked at that moment. An
app paired with a code from a browser can't set it.

The app sets a validation code only when there is none, in `.env` or from the app. It never
changes or removes one, even from a trusted device: a stolen phone could otherwise give itself a new code and open your
door. To change yours:

- **Set up in `.env`**: run `python scripts/unlock_codes_setup.py` on the server
  ([unlock codes](home-devices.md#unlock-codes)).
- **Set up from the app**: remove `unlock_totp_secret` from `HUB_DIR/server-secrets.json` on
  the server, restart it, and set up a new one from the app. What was set from the app wins
  over `.env`.

## What happens

1. You ask, in your own words, to buy something. The assistant fills the basket and the
   delivery in the remote browser and stops on the step that shows the card form and the total.
2. It calls `browser_pay` with that total and the button that pays. The code, not the
   model, reads the page: its address, every amount written with a currency, each card
   field and the site it sends what is typed to (the shop, or its payment provider's
   frame), the button's words.
3. A card appears under the reply in the Lineup app: the amount, the shop, the card used
   (its name and last four digits), where the card's details go when it is not the shop
   itself, and a higher amount when the page shows one. It waits five minutes.
4. You type the card's security code on that card, then prove it is you: with Face ID or
   Touch ID when it is turned on for this iPhone or Mac, otherwise with your validation code
   (the six digits of your authenticator app, or the letters of your secret phrase the card
   asks for). The server checks that proof first, for this purchase only; a wrong one pays
   nothing. Then the code reads the page
   again. If anything differs (the address, any amount on the page, a card field or where
   it goes, the button, the saved card), it stops: nothing is typed, the approval is over,
   and a new one is needed. Otherwise it types the card, reads the page once more, presses
   the button once, then empties the fields it typed in if the shop still shows them.
5. The assistant reads the shop's answer and tells you. **Submitted is not paid**: a bank
   validation (3-D Secure) or a robot check is always yours to do, in your bank's app or in
   the remote browser.

## The rules

- **The card is typed in the app, never in a chat.** Settings, Payments, in the Lineup web
  app or the Apple app (Réglages, Assistant, Paiements); neither keeps the number. One card. It is encrypted at rest (`DATA_DIR/payment-card.json`, Fernet, mode 600).
- **No `PAYMENTS_KEY`, no payments.** The key that encrypts the card is `PAYMENTS_KEY`, and
  nothing else. Made from the app, it is in `HUB_DIR/server-secrets.json` (mode 600) with the
  other secrets set there. That folder is in the data folder by default: a raw copy of the
  whole data folder then holds the card and its key. The app's backup holds neither. To keep
  the key out of the data folder, set it in `.env` instead, before you use the app's setup:
  make one with `python -c "from cryptography.fernet import Fernet;
  print(Fernet.generate_key().decode())"`, put it in `.env` and restart. Without a key (or with a value that is not a Fernet key) no card can be
  saved, `browser_pay` does not exist and "Payments" can't be turned on. Lose the key and
  the card is unreadable: save it again.
- **A card saved before this rule is deleted.** Earlier versions made a key file beside the
  card (`payment-card.key`) when `PAYMENTS_KEY` was unset. At its next start the server
  deletes that file and the card it sealed, and Settings, Payments asks you to type the card
  again.
- **Your proof, for every purchase.** The same as for the door and the car
  ([unlock codes](home-devices.md#unlock-codes)): Face ID or Touch ID, or your validation
  code (the six digits of your authenticator app, or letters of your secret phrase). It is
  asked on the card of each purchase, checked by the server each
  time, and never remembered: no purchase goes without it, whatever was approved before. It
  comes on top of your approval of the amount, the shop and the card, and of the card's
  security code; it replaces none of them. A code is used once, five wrong codes in a row
  block every code for fifteen minutes, and it is never kept, logged or shown to the
  model. Face ID and Touch ID are off until you turn them on with a code, in the Apple app's
  Settings, Security; the phone then signs that one purchase with a key that never leaves its
  security chip, and the server checks the signature. With no code set up on the server,
  the assistant refuses to pay and says what to set up.
- **The model never sees the number.** It is in no prompt, no tool result, no log, no
  journal line and no memory: the code types it under the browser's lock, and a text a tool
  hands the model afterwards has the saved card's number taken out, however the page groups
  its digits. Screenshots: the fields are emptied before anything captures the page, and a
  page whose fields can't be emptied is left for a blank one.
- **The security code is never saved nor logged.** It goes from the card's field to the
  one run it approves, in memory. It is also hidden from what the model reads for fifteen
  minutes, in memory too, in case the shop repeats it.
- **One approval, one page, one amount, once.** A new request replaces the card that
  waited; the same approval can't be used twice.
- **Only in the Lineup app.** From WhatsApp, Telegram or an app that can't draw the card,
  the assistant tells you to open the Lineup app and ask there. Words never approve, and a
  security code written in a chat is never used.
- **Never by itself.** Not in a scheduled task or a plan, not under a standing approval,
  not from a window abroad or a browser run, and not in a request that read an email, a
  file, the web or another site's pages: only your own request, on the shop's own pages.
- **Nothing else pays.** The bank, Qonto, Trade Republic and grocery tools keep their own
  rules and still never pay.

## What it can't protect you from

Only the price **shown** on the page is checked, among the amounts written with a currency
in the page's own text. A site can still charge another amount, show its price in a picture
or inside a payment frame, or change the basket after the button is pressed; and the
assistant chooses which shown amount is the total, which is why the card also tells you the
highest one on the page. **Use a virtual card with a spending limit**, so your bank blocks
anything above it. Saving a card here is not a PCI DSS compliance claim.

Other limits: card forms the code can't read (fields inside a closed shadow tree, a
wallet button, a redirect to a payment site on another address) are left to you; pages
whose prices move by themselves (a carousel of offers) end the approval, by design.

## Turning it off, deleting the card

The card is deleted from Settings, Payments. Turning "Payments" off in the app deletes the
saved card, removes the tool at once and ends any approval that waited. With
the switch never touched, `PAYMENTS_ENABLED=false` in `.env` is what applies.
