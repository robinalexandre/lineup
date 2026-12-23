# Qonto: your business accounts and their paperwork

| | |
|---|---|
| **What it does** | Reads one or several Qonto business accounts (balances, transactions, invoices, quotes, clients) and, if you allow it, does their paperwork on your yes: a receipt attached to a payment, a client invoice drafted, changed, finalized or marked paid. If you turn it on, it also prepares transfer requests that you approve in Qonto. It never sends money or approves anything. |
| **What you need** | A Qonto account and Qonto's own MCP server, signed in once per organisation from the app (Settings > Features > Connectors > Sign in to a service) or with `scripts/mcp_login.py`. |
| **Settings** | One `MCP_SERVERS` entry per organisation, at `https://mcp.qonto.com/mcp`; `"writes": "confirm"` for the paperwork; `QONTO_TRANSFERS` for [transfer requests](#transfer-requests). See [connectors.md](connectors.md). |
| **Check it works** | `<name>_read` and `<name>_invoice_pdf` are in the startup log's tools (and the paperwork tools with writes); ask "what is the balance of my Qonto account?". |
| **Verified** | Not run against the real service in this repository yet: the test suite only, against a simulated Qonto server. |

An entry of `MCP_SERVERS` whose address is Qonto's gets tools of its own instead of the
three every [connector](connectors.md) has. They are named after the entry's short name,
so each organisation you sign in has its own, and its label tells the agent whose account
it is:

```bash
MCP_SERVERS=[{"name":"shop","label":"Jo's shop","url":"https://mcp.qonto.com/mcp","writes":"confirm",...},{"name":"holding","label":"Jo Holding","url":"https://mcp.qonto.com/mcp",...}]
```

(the login keys, written by the sign-in, are left out here). With these two, the agent has
`shop_read`, `shop_attach_file`, `shop_finalize_invoice`... and `holding_read`,
`holding_invoice_pdf`, the second one read-only.

The app shows each organisation too (`GET /hub/v1/qonto`, [hub-api.md §42](hub-api.md)):
its accounts with their balances, its unpaid client invoices (overdue ones marked) and its
drafts, read only and kept a minute between two reads. An account opens its last 30 days of
movements; an invoice or a draft opens its PDF, or its lines, VAT and total when Qonto
gives none. The PDF needs the `attachment.read` scope below.

## Signing in

Sign in from the app, or run once on a computer with a browser:

```bash
python scripts/mcp_login.py shop https://mcp.qonto.com/mcp --label "Jo's shop" \
  --scope "offline_access organization.read client.read client_invoices.read supplier_invoice.read cash_flow_category.read attachment.read attachment.write client_invoice.write"
```

The last three scopes are for the paperwork; leave them out, and `"writes"` off, for an
account the agent only reads. An action the sign-in has no scope for is refused with
"sign in again with the write scopes": disconnect the connector and sign in again. Qonto
offers this server no scope that sends money: the closest, `request_transfers.write`, only
creates requests ([below](#transfer-requests)).

## What the agent may do

- **Read** (`<name>_read`, `<name>_help`): only a fixed list of Qonto's read tools
  (organization, bank accounts, transactions, client and supplier invoices, quotes, credit
  notes, clients, labels, a transaction's files, cash-flow categories), described in the
  agent's own words: what Qonto's server says of its tools never reaches the prompt, only
  the names and types of their arguments. Card, transfer and approval tools are not on the
  list. A transactions search without an account goes through every account, each under
  its name. Reading taints the request, as a payment's label or a client's name is others'
  text: nothing writes, acts on the home or leaves it for the rest of the request without
  your go.
- **An invoice's PDF** (`<name>_invoice_pdf`): kept in the conversation, to share, save on
  a drive (`save_file_to_drive`, on your go) or attach to a payment.

With `"writes": "confirm"`, the paperwork. Each call is parked, as every write that waits
for you is: the code writes what it will do under the reply, and only your next message
runs it.

- **A receipt attached to a payment** (`<name>_attach_file`): a PDF, JPEG or PNG of up to
  15 MB that you sent or the agent kept (an email's attachment). Shown as "attach
  `F1.pdf` to the payment Example Hosting −12.99 EUR on Tuesday 20 Oct 2026". A file the
  agent made itself (a PDF from `create_pdf`, a drawing, pages copied, a script's output)
  is refused before you are asked: a receipt is only what the vendor issued.
- **A client invoice drafted or changed** (`<name>_create_invoice_draft`,
  `<name>_update_invoice_draft`): every field and line is shown, and a change names the
  draft by its number, client and total; the account's IBAN is added by itself. A 0 % line
  sent again without its VAT exemption code keeps the one it had, and the summary shows it.
- **An invoice finalized** (`<name>_finalize_invoice`): numbered, and it can't change
  after, so only on a request of yours: a scheduled task never finalizes one, even with an
  earlier yes. Qonto doesn't send it to the client; the agent shares its PDF with you once
  Qonto has rendered it (a few seconds).
- **An invoice marked paid** (`<name>_mark_invoice_paid`), on the day it was paid.

Finalizing and marking paid can't be undone, so the summary shows the whole invoice
(number, client, status, dates, the IBAN it is paid to, lines, total) and the digest of
the whole record (payment details, client, header, footer and terms, performance dates
too; only signed links and its update time left out) is pinned in what you approve: if
the invoice changed in Qonto between the summary and your yes, nothing is done and the
agent shows it to you again.

## Transfer requests

Off by default. Once on, "pay this invoice" prepares a transfer that **you approve in
Qonto**, with Qonto's own strong authentication: the agent never sends money and never
approves a request.

To turn it on for one organisation:

1. Set up the proof the door and the car use, if you have not: `python
   scripts/unlock_codes_setup.py --totp --phrase` ([settings.md](settings.md),
   `UNLOCK_TOTP_SECRET`, `UNLOCK_PHRASE`). Without it, there are no transfer tools at all: a
   plain "yes" is never enough.
2. Name its connector in `QONTO_TRANSFERS` (`shop`), and set the limits if the defaults
   don't suit you: `QONTO_TRANSFER_MAX` (1000 € per request) and `QONTO_TRANSFER_DAILY_MAX`
   (2000 € over 24 hours, requests you declined in Qonto included).
3. Sign in again with `request_transfers.write` added to the scopes, unless the sign-in
   already has it. It only creates requests. Never grant `request_review.write` for this.

Then, for each transfer:

1. **The agent prepares it** (`<name>_prepare_transfer`). Nothing leaves the server, which
   checks the IBAN's check digits and the limits and freezes the transfer for 15 minutes.
2. **You check it.** The code, not the model, writes under the reply the account it leaves,
   the beneficiary, the whole IBAN, the amount and the reference, with what it found in your
   last 100 transfers of each account: this IBAN was already paid; no earlier transfer to
   this name; **the IBAN changed** since the last one (how invoice fraud works); or the same
   amount to the same beneficiary in the last 25 days, or with the same reference.
3. **You prove it is you**: your authenticator's code, or the letters asked of your secret
   phrase. The answer counts for that one transfer: a changed one is a new draft with a new
   question, an answer asked for the door never sends a transfer, and one asked for a
   transfer never opens the door or the car. In a version of the Lineup app that shows
   proof cards, the transfer has [a card of its own](home-devices.md#in-the-lineup-app) and
   you answer there, not in the chat.
4. **The request is created** (`<name>_request_transfer`, which takes only the draft and
   your answer, never an amount or an IBAN), and you approve it in Qonto.

A draft works once. If Qonto's answer is lost on the way, the agent looks for the request in
your pending ones; when it can't tell, it says so and never tries again by itself. A
scheduled task never prepares or requests a transfer, nor does a message sent from a locked
device, and no standing approval covers one. The server keeps the requests made for 60 days
(name, amount, reference, never the IBAN), for the limits and the warning about repeats.

## What it can't do

Send money, approve a request, create or change a card, write a note
or a label on a transaction (Qonto's server has no tool for those; the agent gives you the
text to paste in the Qonto app instead). Standing approvals never cover these writes: each
one waits for your yes.
