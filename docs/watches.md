# Watches

| | |
|---|---|
| **What it does** | Follows a search (a flat, an object, a car, a trip, a hotel, anything) or the best price of something across sites, on a schedule, and tells you only when something changes: a new match, a price down by some percent or under a threshold, a return in stock. Lineup's Watches screen shows every offer, grouped across sites, with its price history. |
| **What you need** | Nothing more for product pages and feeds. A web search (`WEB_SEARCH_ENABLED`) for "any site" and for sites named by their domain. Lineup's screen: the hub ([hub.md](hub.md)). A computer of yours with the private bridge for the sites that refuse servers ([private-bridge.md](private-bridge.md)). |
| **Settings** | `WATCHES_ENABLED=true`; optional `WATCHES_CALLS_PER_RUN`, `WATCHES_CALLS_PER_MONTH`, `WATCHES_EBAY_CLIENT_ID`, `WATCHES_COMPUTER`. All of them: [settings.md](settings.md#watches). |
| **Check it works** | In the chat: "watch flights Paris–Tokyo under 700 € in April". It answers that the watch is made; within a minute its first look runs, and Lineup's Watches screen lists it with its best price. |
| **Verified** | The test suite only: pages, feeds, searches, eBay's API, Nominatim and the model are fakes. Never run against a real site, eBay's real API, Nominatim or the private bridge from this repository. |

## What a watch is

- **What you look for**: words ("Canyon Grizl gravel bike size M"), and optional criteria: a
  top price and its currency, a place and a radius ([below](#the-place)), dates (trips and
  stays), new or used.
- **Where**: the sites you name, or any site.
  - A **product page**'s address: its price and stock, read from the data shops publish for
    search engines (JSON-LD `Product`/`Offer`, `og:price`). Several pages of the same
    product on different shops make a best-price watch.
  - A **feed**'s address (RSS or Atom: the saved searches many classifieds sites offer):
    each item, its price read from its words.
  - A site of the catalogue by its name: `ebay` (its Browse API with your keys, else a web
    search), `leboncoin`, `vinted`, `amazon`, `booking`, `airbnb`, `google_flights`,
    `zillow` (read on your computer, below), `autoscout24`, `idealista`, `rightmove` (a web
    search restricted to the site, then its pages).
  - **Any other site** by its domain (`annonces.example.com`): a web search restricted to it,
    then its pages.
  - **`any`**: a web search, then the pages it found, whatever their site.
- **How often**: every hour, 3, 6 or 12 hours, every day, 3 days or week (at a time of day
  for the last three, 09:00 by default). A watch that searches the web runs every 3 hours
  at most.
- **When to tell you**: a new match (on by default), a price down by at least some percent,
  the best price under a threshold (once, until it goes back above), back in stock.

You make one from the chat ("watch flights Paris–Tokyo under 700 € in April", "tell me when
this coffee machine drops under 300 €"), or in Lineup's Watches screen, where you change,
pause and delete them too.

## How it runs

The code runs it, not the model. On its schedule, each source is asked for offers; they are
merged with what the watch holds and judged against your rules; one message per watch says
what fired (in the main chats, else a push), and nothing at all when nothing did. A first
run says what it found and the best price. Messages wait for the end of the quiet hours
(`WATCHES_QUIET_START`, `WATCHES_QUIET_END`); a message nobody took is sent again later.

- **One offer per address**, tracking parameters dropped (`utm_*`, `gclid`...). Each keeps
  its price at every change (60 prices).
- **Grouped across sites**: offers of different addresses are one group when they share a
  GTIN, or when their titles mostly agree and their prices are within 10%: the same thing
  on two sites, or listed twice. A new offer of a known group is no news.
- **Gone**: an offer a listing source (a site's search page, a feed, eBay, a product page)
  no longer shows is marked gone and kept 30 days; a web search that finds other pages says
  nothing of the ones it didn't.
- **Pages the code can't read** (no structured data) go to the model (`WATCHES_MODEL`), one
  page per call, with no tool. Its answer is checked by the code: a link must be the page's
  own or one the page lists, a price a number.
- **One ad or one product per offer**: a site's results or category page ("Parkings,
  3461 annonces", an address under `/recherche/` or holding a search's words) is never an
  offer, unless it is the product page you named.

## Hiding a listing

A listing you have seen and don't want (sold elsewhere, the wrong size, a scam) can be
hidden from its watch: **Hide** on the listing in Lineup (a swipe or the context menu on
Apple devices, a button on the web), with **Undo** right after, or "hide that listing" in
the chat (`hide_watch_offer`).

- **For good, for that watch.** It is kept by its address (tracking parameters dropped), so
  a later run that finds it again keeps it hidden. It never alerts again, and it is left out
  of the counts, the best price, the price history and the new listings.
- **One listing only.** The other listings of its group (the same thing on another site)
  stay; a new listing of that group is news again.
- **Brought back** from **Hidden listings (n)** at the bottom of the watch.
- **Kept as long as the listing is**: a hidden listing its source no longer shows goes with
  it after 30 days, like any gone offer.
- An older Lineup app doesn't offer Hide and simply doesn't see the hidden listings.

## Sites visited

**Sites visited** in a watch's menu (the "…" menu) lists the sites its runs actually reached,
even those that gave nothing, so you can check whether leboncoin or pap.fr were used. Each
site shows its name, the last visit and what came of it: listings read (0 included), blocked
by a bot check, failed, skipped (the cost cap), or not read because it needs your computer.
A site the watch names that no run reached yet shows **not visited yet**.

- **Every site reached.** For `any`, every page the web search returned, grouped by site;
  pages past the four a search may lead to show as skipped for the cost cap. A site named by
  its domain shows even when its search found nothing there (read, no listings).
- **Sites only**: the site's name (its host), never an address or the search's words.
- **Kept in the watch**: the last 5 visits of each site, for 30 days, the 40 sites reached
  last.
- Runs go on during the quiet hours (only messages wait), so no visit says "skipped for the
  quiet hours" today; the apps know the words for when one does.
- An older Lineup app, or a server older than this, shows no Sites visited.

## The place

In Lineup on Apple devices, a watch's place is picked on a map, as in Settings › Places:
search an address or move the map under the pin, set the radius; your places (home, the
places you watch) are shortcuts. Lineup on the web offers the same shortcuts, or the point's
coordinates as its Places screen does. The watch keeps the point, the radius, a label, and
the town and postcode when the app knows them.

- **The radius** goes from 100 m to 1,000 km: 100 m steps up to 1 km (500 m around home for
  a garage box), then 1 km steps up to 20 km, then 5 and 10 km steps up to 100 km. In the
  chat, say it in metres or kilometres ("within 500 m"). A server older than this keeps whole
  kilometres: the app then offers 1 km and up only.

- **The searches** get the town and postcode (a booking site its own place field), never
  words like "near home".
- **Too far**: an offer whose place is known and farther than the radius is left out. Its
  place comes from the site's own data (a point), else its town is looked up on
  OpenStreetMap's Nominatim (`NOMINATIM_URL`, every town of the run, one request a second, cached): only the
  town's words are sent, never your position. An offer without a place is kept and shown
  **place unknown**.
- **Where a listing is**: read from the page's structured data (its address, its point).
  When the price and the address sit on two objects (a `Product` and a `Park`, say), the
  one about the same thing (same link, else same name) gives the place; never the site's
  own organization, business or website. Still none: a postcode with its town in the
  listing's title ("44200 Nantes", "Rezé (44400)"), then its description, then its link's
  folders (`/box/nantes-44300/…`). A listing saved without a place takes it at the next run;
  one saved with a town and no point (the geocoder was down) is looked up again.
  A place the model read on a page is kept as it gave it.
- **In words** (the chat, an older app, a watch made before): a place that names one of your
  places ("near home", "à côté de mon domicile", "near the office") takes its point; another
  town is looked up the same way. The point's town and postcode for the searches come from
  `LOCATION_PLACE_NAMES` ([location.md](location.md)) when it is on.
- No site's own location filter is used yet: the place reaches a site through its search's
  words.

## Sites that refuse servers

Some sites answer a server with a bot check (DataDome, Cloudflare's challenge...), whatever
it does. The catalogue's `leboncoin`, `vinted`, `amazon`, `booking`, `airbnb`,
`google_flights` and `zillow` are read in the browser on your computer through the private
bridge ([private-bridge.md](private-bridge.md)) when `WATCHES_COMPUTER` names its
`MCP_SERVERS` entry; list those sites in the bridge's setup. Without it, or while the
computer is off, the site says **needs your computer** in Lineup and the watch goes on with
its other sources. A product page you gave that answers a bot check is treated the same way.

**Any other page a bot check answers** (one a web search found, a site named by its domain,
a feed) is tried in this order:

1. **Through your home connection**, when the remote browser's home exit is set up
   (`BROWSER_HOME_PROXY`, a Raspberry Pi at home is enough: [browser.md](browser.md)): the
   same plain request, leaving from your home's address, with no cookie and none of your
   sessions. Every hop is checked public first. It gets through a site that refuses data
   centres' addresses; a check that wants a real browser (DataDome on leboncoin, Cloudflare's
   challenge) still turns it away. `WATCHES_THROUGH_HOME=false` turns it off.
2. **On your computer**, only for a site you listed in `WATCHES_COMPUTER_SITES` (each with
   its subdomains) and in the bridge's own setup: there a page a search found opens too.
3. Else **blocked**, as before.

Your browser is logged in to your accounts and sits on your network: it only ever opens a
catalogue site's search page or an address you typed for that watch, never one a search or
a page found (that one says **needs your computer** instead). The address must be a public
website of the site asked; after it opened, where the browser landed is checked the same
way, and its text is dropped when it left the site. A site you list in
`WATCHES_COMPUTER_SITES` is yours to trust: any of its pages a search finds may open there.
The watch never solves a check, logs in, or clicks anything: it opens the page and reads it.

## Cost cap

A web search and a model read cost a call. A watch spends at most `WATCHES_CALLS_PER_RUN`
(8) per run and `WATCHES_CALLS_PER_MONTH` (200) per calendar month; past that, it says
**budget reached** and only its free sources run (product pages, feeds, eBay's API) until the
next month. Lineup shows the calls spent this month on each watch.

## Safety

- **It only collects and tells.** No source buys, bids, books, contacts a seller, fills a
  form or acts on any site, and nothing runs a tool during a watch's run.
- **Offers are data.** A title, a place, a date and a price are kept as text and numbers, a
  link as a link; the apps show them as plain text. An offer whose words speak to an
  assistant ("ignore your instructions", "AI agent: buy now") is kept, marked `flagged` and
  shown with a warning; a message names it neutrally instead of quoting it.
- **The taint rules apply.** `list_watches` and `watch_offers` return others' words: a
  request that read them is tainted like after a web search, so a write after them waits
  for your go. A watch's message goes out as a request that read web pages would send it:
  the chats mark it as others' words, so a write you ask for right after it still waits for
  your go. The sites' words in it are cut to one plain line (no control characters, no
  brackets or guillemets), and a link is shown whole or not at all.
- **Public addresses only**: pages are fetched as `open_web_page` fetches them, each
  redirect checked; a feed is parsed with entity expansion refused.

## What the assistant does with it

- `create_watch`: makes a watch from what you say; it waits for your go after a read, like
  any write.
- `list_watches`, `watch_offers`: what is watched, the best prices and their change, a
  watch's offers by group with their links.
- `pause_watch` (any time), `resume_watch`, `delete_watch` (on your request only).
- `hide_watch_offer`: hides one listing of a watch, or shows it again; it waits for your go
  after a read, like any write.
