# The project's site: lineup-agent.tech

| | |
|---|---|
| **What it does** | A static site in `site/`: the landing page and the page of every feature in English, French, Spanish and Simplified Chinese (the browser's language at `/` and `/features/`, a switch to `/en/`, `/fr/`, `/es/` and `/zh/`), with the App Store badge of the published app, the docs at `/docs/` (README.md, every `docs/*.md` and `docs/design/*.md`, CONTRIBUTING.md and SECURITY.md, with a search), the page of a shared link (`/h/<hub host>/<kind>/<rest>`), and the `apple-app-site-association` that hands those links to the published app ([hub.md](hub.md#universal-links)). No cookie, no tracker, nothing loaded from elsewhere. |
| **What you need** | Only whoever publishes the app runs it: a domain whose `A` record points to a server, Docker Compose, and a Traefik already running there with the Docker provider and a certificate resolver. A hub does not run it. |
| **Settings** | `site/site.env` (copied from `site/site.env.example`): `SITE_DOMAIN`, `LINEUP_SITE_APP_IDS`, `LINEUP_SITE_APP_STORE_ID`, `LINEUP_SITE_GITHUB_SPONSORS`, `LINEUP_SITE_BUY_ME_A_COFFEE`, optionally `LINEUP_SITE_REPO_URL` and the Traefik names. |
| **Check it works** | `curl -sI https://lineup-agent.tech/.well-known/apple-app-site-association` answers `200` with `content-type: application/json` and no redirect; `https://lineup-agent.tech/h/hub.example.com/meals` shows "Open meals in the Lineup at hub.example.com?"; `https://lineup-agent.tech/docs/setup/` shows the setup guide and the search finds "Ollama"; `https://www.lineup-agent.tech/` redirects to the apex. |
| **Verified** | Built and served by its container on a computer (pages, headers, the association file, the `/h/` page, the docs and their search and the features page in a browser, light, dark and on a phone's width); `tests/test_site.py`, `tests/test_site_docs.py`, `site/tests/h.test.js` and `site/tests/docs.test.js`. Not yet checked by Apple's CDN: that happens once the domain is live and the app's build names it. |

## What it serves

| Path | What |
|---|---|
| `/` | The landing page in the browser's language (French, Spanish or Chinese when it comes first, else English), `Vary: Accept-Language`. |
| `/en/`, `/fr/`, `/es/`, `/zh/` | The landing page in one language; the language switch links there. |
| `/features/`, `/en/features/`, `/fr/features/`, `/es/features/`, `/zh/features/` | Every feature, by category, from [features.md](features.md) and its twins `features.fr.md`, `features.es.md` and `features.zh.md`; `/features/` in the browser's language. The Spanish and Chinese pages link to the English docs. |
| `/start/`, `/en/start/`, `/fr/start/`, `/es/start/`, `/zh/start/` | "Before you start": what a server and an AI account are, and the steps, in plain words. The app's first screen opens it, so it shows no price, no offer and no affiliate link (App Review 3.1.1(a)); those stay in the landing page's "Get it". `/start/` in the browser's language |
| `/docs/`, `/docs/<page>/` | The docs: the README at `/docs/`, `docs/<page>.md` at `/docs/<page>/`, a design note `docs/design/<page>.md` at `/docs/design-<page>/`, `/docs/contributing/` and `/docs/security/`; the docs' images under `/docs/images/`. |
| `/fr/docs/`, `/fr/docs/<page>/` | The French twin of a page, `docs/fr/<page>.md` (the README's is `docs/fr/README.md`), with French words around it; a page with no twin (the developer pages and the design notes) is listed in the French sidebar under "Pour les techniciens (en anglais)" and leads to the English page. A missing page under `/fr/` answers the French 404. |
| `/h/<hub host>/<kind>/<rest>` | The page of a shared link, when the app is not installed. It shows the hub's host and the address it would open, `https://<hub host>/lineup/<kind>/<rest>`, behind a button, and never moves on by itself. Not logged: the hub's host is in the path. |
| `/.well-known/apple-app-site-association`, `/apple-app-site-association` | `application/json`, no redirect: every `/h/*` path for the app ids of `LINEUP_SITE_APP_IDS`, except `/h/*/pair` (a pairing link never opens the app from a link). Not served without an app id. |

The shared link's page reads the link in the browser (`site/src/assets/h.js`), with the same
rules as the agent's `link_host.hub_url`; `tests/fixtures/shared-links.json` holds the cases
both are tested against. It refuses, with no button: a host that is not a plain DNS name (an
IP address, a port, a user or password, a name that is not ASCII, the site's own domain), a
kind that is not plain letters, `pair`, and any path segment with other characters than the
hub's link builders write (`.` and `..` included). The query keeps only `m` and `new` with
their expected values; everything else is dropped. The address it shows is always `https`.

The pages load only their own stylesheets, scripts and icon. The server sends a strict
Content-Security-Policy (`default-src 'none'`, scripts, styles and images from the site
itself, no frames, no forms), HSTS, `nosniff`, `Referrer-Policy: no-referrer` and a
Permissions-Policy that turns the sensors off.

## The docs and the features page

`site/docsite.py` writes them at build time from the repository's Markdown, with
markdown-it-py and Pygments (`site/requirements.txt`, pinned by hash; the image installs
them, `pip install -e ".[dev]"` does on a computer):

- **Every doc is a page.** `site/src/docs-nav.json` places each one in the sidebar under its
  topic; a doc missing there still builds, under "More", and `tests/test_site_docs.py`
  fails until it has its place. Each page has its contents (its `##` and `###` headings),
  an "Edit on GitHub" link, the previous and next pages, and the same anchors as on GitHub.
- **French twins.** `docs/fr/<page>.md` is the French page of `docs/<page>.md`, for the pages
  someone who does not code reads (the list is in `docs/fr/`; the developer pages stay
  English). Its headings follow the English page's one for one, so an English anchor maps
  to the French one: a link to a page that has a twin, from a French page or from
  features.fr.md, lands on the twin at the same heading. Every page has an English /
  Français switch to its twin (to `/fr/docs/` when it has none) and `hreflang` alternates
  between twins. Its front matter records the hash of the English text it was translated
  from; [CONTRIBUTING.md](../CONTRIBUTING.md#translations) says how to keep it in step.
- **Links lead to the site.** A link to another doc becomes `/docs/<page>/#anchor`, one to
  features.md the features page, one to an image of `docs/` the copy next to the pages, one
  to any other file of the repository its page on GitHub. The tests follow every link of
  the built pages to a page and a heading that exist.
- **Raw HTML is not trusted.** The docs are ours, but pull requests from anyone change them.
  HTML in a doc goes through an allow-list (`p`, `a`, `img`, `br`, `sub`, `sup`, `b`, `i`,
  `em`, `strong`, `code`, `kbd`, `details`, `summary`), with only a link's `href` and an
  image's `src`, `alt` and size, rewritten like every link; any other tag is dropped, a
  script or a frame with what it holds, and every other attribute with it. An image from
  elsewhere becomes a link (the pages load nothing from elsewhere), a `javascript:` or
  `data:` address no link at all.
- **Code is coloured on the server**, by Pygments' classes and the site's stylesheet: no
  script for it.
- **Every code block has a Copy button** (`site/src/assets/copy.js`, also on the landing
  page's cloud config and install command). It copies the block's text exactly, through
  the Clipboard API or, where that is missing, a selected text area and `execCommand`; it
  reads "Copied ✓" for two seconds and a live region says it. On the landing page, "Copy
  the block" pressed before "Make my block" makes the block first, and the block cannot be
  selected by hand until it holds the hash: no block without one reaches the clipboard.
- **Search runs in the browser.** The build writes an index of every section, one per
  language (`/assets/docs-index.<en|fr>.<hash>.js`; the French one also holds the pages
  with no twin), which `site/src/assets/docs.js` loads the first time the
  search field is used; results are built as text, never as HTML. `/` focuses the field.
  The Content-Security-Policy stays `script-src 'self'`.
- **The features page** reads [features.md](features.md) (and its French, Spanish and
  Chinese twins, line for line, which the tests hold to the same lines, links and keys): a
  title, an intro, then per category a heading, one summary line and one line per
  feature, `- **Name**: what it does. _Built in._` or `_Optional: what it needs._` (or
  `_Coming soon._`), a link to its doc, and a comment naming the tool modules and hub
  features it covers. The README's "What it does" is written from it by
  `python3 site/docsite.py readme` (and the French README's from features.fr.md), and the
  landing page lists its categories.

## Settings

`site/build.py` writes the pages from `site/src/` and these settings (from the environment,
or `--env site/site.env`); a value that could send a visitor anywhere unexpected stops the
build.

| Setting | Default | What |
|---|---|---|
| `SITE_DOMAIN` | `lineup-agent.tech` | The domain; `www.<domain>` redirects to it. |
| `LINEUP_SITE_APP_IDS` | empty | `<team id>.<bundle id>` of the published app, comma-separated. Empty: no association file. |
| `LINEUP_SITE_APP_STORE_ID` | `6840442493` | The app's number on the App Store: Apple's "Download on the App Store" badge, in the page's language (`site/src/assets/app-store-<lang>.svg`, unaltered), and Safari's app banner. `off`: neither. |
| `LINEUP_SITE_REPO_URL` | the project's repository | Where GitHub, "Edit on GitHub" and the docs' links to other files of the repository lead. |
| `LINEUP_SITE_GITHUB_SPONSORS` | `robinalexandre` | The GitHub Sponsors account of the Support button. `off`: no button. |
| `LINEUP_SITE_BUY_ME_A_COFFEE` | `robinalexandre` | The Buy Me a Coffee handle of the second button. `off`: no button. |
| `LINEUP_SITE_HOSTINGER_REFERRAL` | empty | The project's Hostinger referral code. Set, "How to get it" shows a "Deploy on Hostinger" button carrying it ([Hostinger's format](https://www.hostinger.com/support/deploy-on-hostinger-button)), with an affiliate notice right under it. Empty: no button. |
| `LINEUP_SITE_HOSTINGER_COMPOSE_URL` | `deploy/hostinger.yml` on `main` | The raw `https://` address of the Compose file the button deploys ([install.md](install.md#in-one-click-at-hostinger)). |
| `TRAEFIK_ENTRYPOINT`, `TRAEFIK_CERTRESOLVER`, `TRAEFIK_NETWORK` | `websecure`, `letsencrypt`, `lineup-site_default` | The Traefik in front. The default network suits a Traefik on the host network. |

## Sponsors

The Support section lists the sponsors from one file, `site/src/sponsors.json`, by the
GitHub Sponsors tiers it names (monthly amounts in dollars): from `name` a sponsor's name
is listed, from `logo` their logo, from `featured` a featured place with logo and name.
With no sponsor it says "No sponsors yet: become the first."; with
`LINEUP_SITE_GITHUB_SPONSORS=off` the block is not shown.

```json
{
  "tiers": {"name": 10, "logo": 25, "featured": 100},
  "sponsors": [
    {"name": "Acme", "tier": "featured", "url": "https://acme.example", "logo": "acme.svg"},
    {"name": "Sam", "tier": "name"}
  ]
}
```

A logo is a file in `site/src/sponsors/` (`.svg`, `.png` or `.webp`, lowercase name), served
from the site itself like everything else; a link must be `https://`. A sponsor without a
valid tier, name, link or logo file stops the build. The README's Sponsors section lists the
same people and tiers, and `tests/test_site.py` checks the two agree: add a sponsor to both.

## Deploying it

`site/compose.yml` is a stack of its own (`lineup-site`), not an overlay of the agent's
`docker-compose.yml`. Its one container serves the built pages with nginx as an
unprivileged user, on a read-only file system with `/tmp` in memory, every capability
dropped and `no-new-privileges`; it opens no port, Traefik reaches it.

1. Point the domain's `A` record (and `www`) to the server.
2. On the server, in the folder you keep stacks in:

   ```bash
   git clone https://github.com/robinalexandre/lineup.git lineup-site
   cd lineup-site
   cp site/site.env.example site/site.env      # then fill it in
   docker compose -f site/compose.yml --env-file site/site.env up -d --build
   ```

3. Check it (the table at the top), then turn on the app's side: its build names
   `applinks:<domain>` (`LINEUP_LINK_HOST` in its xcconfig, `LINEUP_UNIVERSAL_LINKS = YES`),
   and each hub that wants its links to open that app sets `LINEUP_LINK_HOST=<domain>`.

To update: `git pull --ff-only` and the same `docker compose … up -d --build`. To try it on
a computer: `python3 site/build.py --out site/public` writes the pages; serving them with
`site/nginx.conf` needs the container (the language and `/h/` routes live there).

### After a change to the docs

The docs and the features page are written when the image is built, from the checkout on
the server: **a change to README.md, `docs/` or `site/` shows on the site only after a
redeploy** (the update above). Nothing does it by itself yet. Two ways to, neither built:

- **A timer on the server (the simpler one).** A systemd timer, every 10 minutes, runs a
  script that does `git fetch`, and only when `origin/main` moved, `git pull --ff-only` and
  the `docker compose … up -d --build` above. Nothing reaches in: no secret in GitHub, no
  port opened. A merge shows within the interval.
- **A workflow on merge.** A GitHub Actions job on a push to `main` touching `README.md`,
  `docs/**`, `site/**`, `CONTRIBUTING.md` or `SECURITY.md` connects over SSH with a key
  that `authorized_keys` ties to a forced command (`command="…/redeploy-site.sh",restrict`),
  so the key can only redeploy the site. Immediate, but the key lives in the repository's
  secrets.

The timer is the one to start with; a workflow can come later if minutes matter.
