# Bank accounts

| | |
|---|---|
| **What it does** | Reads your own bank accounts, read-only, through a PSD2 account-information aggregator: each bank's accounts and balances, the transactions of a period with the bank's categories, and your burn rate (average monthly spending and income, the net, the trend over 3, 6 and 12 months, transfers between your own accounts left out). Several banks, several accounts. Never a payment, a transfer or any change: only account information (AIS) is ever asked of the aggregator. |
| **What you need** | An application at an aggregator. Enable Banking is the first provider: it covers most banks in France and Europe, each regional bank (a Crédit Agricole regional bank, a Volksbank) listed under its own name, and is free for your own accounts. A public address for your server (`PUBLIC_URL`), since the bank sends the browser back to it. The `banking` extra (the `cryptography` library). |
| **Settings** | `BANKING_PROVIDER`, `ENABLE_BANKING_APP_ID`, `ENABLE_BANKING_PRIVATE_KEY`, `ENABLE_BANKING_URL`, `BANKING_STORE_KEY`, `BANKING_CONSENT_DAYS`. |
| **Check it works** | `list_bank_accounts` is in the startup log's tools and `banking` in `GET /about`'s features; in the app, Settings › Bank accounts lists your country's banks; connect one, then ask "what is my burn rate?". |
| **Verified** | Written against Enable Banking's published API reference and tested against a simulated provider and recorded answers only: never run against a real bank or a real Enable Banking application yet. The Lineup app's Bank accounts screen is not built yet: the routes below are ready for it. |

"What's on my accounts?", "how much did I spend last month?", "what's my burn rate?":
with a bank connected, the agent reads your accounts and answers with a few rounded
figures. It can never move money: the aggregator is only ever asked for account
information, and nothing in the code can start a payment.

## Providers

One interface, several aggregators: `banking.BankProvider` lists the banks of a country,
starts a consent, exchanges the bank's code for a session, reads balances and
transactions, revokes a session. `BANKING_PROVIDER` picks the one in use; empty, the
feature is off. Enable Banking (`enable_banking`) is the first. Another aggregator
(Powens, Salt Edge, Tink...) is a class with the same methods, named in
`banking.PROVIDERS` and built by `banking.build_provider`; nothing else changes.

## Enable Banking: the developer account

1. Sign in at [enablebanking.com/cp](https://enablebanking.com/cp) (a link by email) and
   register an application: **Production** for your real accounts (a **Sandbox**
   application only sees test banks, among them "Mock ASPSP"), a name, and under
   redirect URLs the address of your server followed by `/v1/banking/callback`
   (`https://lineup.example.com/v1/banking/callback`, from `PUBLIC_URL`). A production
   application also asks for a description, a data-protection email, a privacy page and
   terms: yours, as the owner of the server.
2. Choose "generate in the browser": the private key downloads once, as
   `<application id>.pem`. Keep it; Enable Banking never has it.
3. A production application starts inactive: in the control panel, "Activate by linking
   accounts" runs a real sign-in at your bank and the application then works for the
   accounts you linked, free, which is all this feature needs.
4. In `.env` (or Doppler, [docs/secrets.md](secrets.md)):

```
BANKING_PROVIDER=enable_banking
ENABLE_BANKING_APP_ID=<the application's id>
# the PEM, with its line breaks written as \n, or the path of the .pem file on the server
ENABLE_BANKING_PRIVATE_KEY=-----BEGIN RSA PRIVATE KEY-----\nMIIE...\n-----END RSA PRIVATE KEY-----
BANKING_STORE_KEY=<python3 -c "import base64, secrets; print(base64.urlsafe_b64encode(secrets.token_bytes(32)).decode())">
```

The requests to Enable Banking are signed with the private key (a short-lived JWT); no
password of yours is ever typed into Lineup.

## Connecting a bank

The consent is yours, given at your bank: the app lists your country's banks
(`GET /hub/v1/banking/banks?country=FR&q=agricole`; the regional banks each appear under
their own name), you pick one and the server starts a consent
(`POST /hub/v1/banking/connections`), the app opens the bank's page, you sign in there and
choose the accounts to share, and the bank sends the browser back to
`/v1/banking/callback`, which lands on the Bank accounts screen. The session the
aggregator gives is kept encrypted with `BANKING_STORE_KEY` in `DATA_DIR/banking.json`; it
never reaches the app, the model or the log.

A consent lasts `BANKING_CONSENT_DAYS` (90 by default, 180 at most; a bank may cap it
lower). Two weeks before it ends, the assistant tells you once, in your main chat or as a
push, and the screen shows the connection as expiring: "Renew" runs the same sign-in and
replaces the session. A consent the bank revoked shows as such after a refresh.

## What the agent may and may not do

- `list_bank_accounts`: each bank with its consent's state, each account with its name,
  the IBAN's last four digits and its balances. Never a full IBAN.
- `get_bank_transactions`: the transactions of a period (30 days by default, 400 at most),
  with the bank's category when it gives one.
- `get_burn_rate`: over the last 3, 6 or 12 complete months, booked movements only,
  movements between your own accounts left out (a counterparty IBAN of yours, or a debit
  and a credit of the same amount on two of your accounts within three days): average
  spending, income by kind (salary, refunds, rent, other, guessed from the labels), the net,
  each month, and how spending moves against the three months before.

All three are read-only and taint the request: transaction labels and counterparties are
written by others (a merchant, the bank), so after a read a write waits for your go, and
nothing read is kept in the memory or the notes. Figures stay in the answer only.

## The app's routes

`GET /hub/v1/banking` (the provider, the connections and their accounts),
`GET /hub/v1/banking/banks`, `POST /hub/v1/banking/connections` (`bank`, `country`,
`psu_type`, `renews` for a renewal), `GET`/`DELETE /hub/v1/banking/flows/{id}`,
`POST /hub/v1/banking/connections/{id}/refresh`, `DELETE /hub/v1/banking/connections/{id}`
(revokes the session at the aggregator too). [docs/hub-api.md §41](hub-api.md#41-bank-accounts).
