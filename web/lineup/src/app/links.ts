/**
 * Every URL path of the web app, in one table, mirroring the native app's deep links
 * (`apple/App/Shared/Navigation/DeepLink.swift`, DESIGN §3.6):
 *
 *     hub://<kind>/<rest>?<query>   <->   https://<host>/lineup/<kind>/<rest>?<query>
 *
 * A link the assistant sends opens the native app where it is installed (Universal Links) and this
 * web app anywhere else, so a deep link's path here must never change. Screens with no deep
 * link (the lists, Recherche, Réglages) get a path of their own that never collides with a
 * deep link kind. `links.test.ts` checks this table against DeepLink.swift and the router.
 */

/** The path the app is served under (vite.config.ts `base`, the server's `/lineup/`). */
export const BASE_PATH = '/lineup';

/**
 * The deep link kinds of DeepLink.swift, with their path patterns (relative to BASE_PATH,
 * react-router syntax). `pair` carries `?host=&code=`, `meals` `?new=photo|text`, `session`
 * `?m=<message index>`.
 */
export const DEEP_LINKS = {
  today: 'today',
  timers: 'timers',
  meals: 'meals/:day?',
  workout: 'workout/:guideId/:session',
  pr: 'pr/:id',
  review: 'review/:id',
  run: 'run/:id',
  /** A GitHub deployment waiting for a review (the `deploy.waiting` push links here). */
  deployment: 'deployment/:id',
  issue: 'issue/:id',
  reminder: 'reminder/:id',
  handoff: 'handoff/:id',
  session: 'session/:id',
  /** The link of a session prompt's push (§11.3): the session, or the list without an id. */
  sessions: 'sessions/:id?',
  guide: 'guide/:id',
  /** A logged session, opened in its log form (`add_workout_session` links here). */
  log: 'log/:id',
  note: 'note/:id',
  pair: 'pair',
  /** What the assistant learned about the user (docs/hub-api.md §21). */
  portrait: 'portrait',
  /** What the assistant thought about at night (§22). */
  dreams: 'dreams',
  /** The chat with the assistant (the `chat.reply` and `chat.proposal` pushes link here). */
  chat: 'chat',
  /**
   * The link the hub writes under a reply asking for a login: the fill dialog over the chat,
   * for the tab the assistant opened the login on (docs/browser.md).
   */
  fill: 'fill',
  /** Lieux: the places the phone watches and their tasks (§15). */
  places: 'places',
  /** Mails: what the assistant does to the user's emails by itself (§25). */
  mails: 'mails',
  /** Veilles: searches and prices followed across sites (§26), and one watch. */
  watches: 'watches',
  watch: 'watch/:id',
  /**
   * Followed repositories (§29): `repos`, `repos/add?provider=&sign_in=1` (the add sheet), or
   * `repos/<account>?q=` (an account's repositories, searched). Opens Réglages › the screen.
   */
  repos: 'repos/:id?',
  /** Goals and this week's activity (§30). */
  activity: 'activity',
  /** My profile (§43); the screen's own path is health/profile. */
  'health-profile': 'health-profile',
  /** One plan and its steps (§33); `hub://project/<id>?space=`. */
  project: 'project/:id',
  /** The issue trackers' screen (§37), where a followed issue's push leads. */
  trackers: 'trackers',
  /** Connected tools (§39), where the push of a tool that asks to send something leads. */
  tools: 'tools',
  /** Where the bank's consent page sends the app back (`hub://banking/consent?flow=`): Réglages › Comptes bancaires. */
  banking: 'banking/:id?',
} as const;

export type DeepLinkKind = keyof typeof DEEP_LINKS;

/** Screens with no deep link: lists and the app's own pages. */
export const PAGES = {
  pullRequests: 'pr',
  reviews: 'review',
  pipelines: 'run',
  issues: 'issue',
  reminders: 'reminder',
  handoffs: 'handoff',
  sessions: 'session',
  /** What a run from the app may do in a session (docs/hub-api.md §8.4, "The rights a run has"). */
  sessionRights: 'session/:id/rights',
  /** What a session changed in its folder, and the notes on it (docs/hub-api.md §8.12). */
  sessionChanges: 'session/:id/changes',
  /** A session's files, listed and opened read-only (docs/hub-api.md §8.21). */
  sessionFiles: 'session/:id/files',
  /** One prompt raced by several agents, its runs side by side (docs/hub-api.md §8.10). */
  sessionRace: 'session/race/:id',
  /** Prompts sent on a schedule or an event to a session or a job (§34), or one of them. */
  automations: 'automations/:id?',
  sport: 'sport',
  healthProfile: 'health/profile',
  /** Projects of a space (§33). */
  projects: 'projects',
  /** A space's bank accounts (§41), and Qonto in Pro; one account's recent movements. */
  bankAccounts: 'banks/:space',
  bankAccount: 'banks/:space/:id',
  qontoAccount: 'banks/:space/qonto/:org/:id',
  recipes: 'recipes',
  guides: 'guides',
  tasks: 'tasks',
  knowledge: 'note',
  search: 'search',
  /** Pro and Perso as a list of their places: the phone's tabs. */
  space: 'space/:space',
  chat: 'chat',
  /** The assistant's card, opened from the chat's title. */
  assistantCard: 'assistant',
  /** Its name, character and face (docs/hub-api.md §44). */
  assistantIdentity: 'assistant/identity',
  settings: 'settings',
  followUps: 'settings/followups',
  sentinel: 'settings/sentinel',
  approvals: 'settings/approvals',
  /** Sending emails: which mailboxes may send after the user's tap, and the sends. */
  mailSend: 'settings/mail-send',
  /** Payments: the card the assistant may pay with, saved and deleted. */
  payments: 'settings/payments',
  /** Payments set up step by step (§45.1); open with the feature still off. */
  paymentsSetup: 'settings/payments/setup',
  accounts: 'settings/accounts',
  /** The banks connected read-only, their accounts and alerts (§41); the bank's page sends the browser back here with `?flow=`. */
  banking: 'settings/banking',
  /** The bank connector set up step by step (§41.1); open with the feature still off. */
  bankingSetup: 'settings/banking/setup',
  /** The models that may answer, and the one that does (§36). */
  models: 'settings/models',
  features: 'settings/features',
  /** The usage summary kept on the hub (§35). */
  usage: 'settings/usage',
  /** Which computers take messages and new sessions from the app (§8.4). */
  sessionsSettings: 'settings/sessions',
  /** The computers that send sessions or run the runner, with wake and sleep (§8.9). */
  devices: 'settings/devices',
  computer: 'settings/devices/:machine',
  /** The one line that sets a computer up (`computers_setup`); not under devices/, where a machine may be called "add". */
  addComputer: 'settings/add-computer',
  /** Where a service sends the browser back after a connector's sign-in (docs/hub-api.md §2.10). */
  connectorsCallback: 'connectors/callback',
  /** Which repositories the dev activity follows, on which accounts (docs/hub-api.md §29). */
  followedRepos: 'settings/repos',
  /** Linear and Jira accounts, the teams or projects followed and their issues (docs/hub-api.md §37). */
  trackers: 'settings/trackers',
  /** GitHub Projects, as a board by status or a table, and one of them (docs/hub-api.md §38). */
  githubProjects: 'settings/github-projects',
  githubProject: 'settings/github-projects/:id',
  /** Other tools reaching Lineup over MCP, and what they ask to send (docs/hub-api.md §39). */
  tools: 'settings/tools',
  /** Portrait's long lists in full: what is remembered, the guesses checked. */
  portraitFacts: 'portrait/facts',
  portraitGuesses: 'portrait/guesses',
  help: 'help',
} as const;

const enc = encodeURIComponent;

function withQuery(path: string, query: Record<string, string | number | null | undefined>): string {
  const params = new URLSearchParams();
  for (const [key, value] of Object.entries(query)) {
    if (value !== null && value !== undefined && value !== '') params.set(key, String(value));
  }
  const text = params.toString();
  return text ? `${path}?${text}` : path;
}

/**
 * Path builders, relative to the router's basename (what `<Link to>` takes). Use these, never
 * a hand-written string, so a link always matches the table above.
 */
export const paths = {
  today: () => '/today',
  timers: () => '/timers',
  meals: (day?: string | null, capture?: 'photo' | 'text') =>
    withQuery(day ? `/meals/${enc(day)}` : '/meals', { new: capture }),
  workout: (guideId: string, session: number) => `/workout/${enc(guideId)}/${session}`,
  pr: (id: string) => `/pr/${enc(id)}`,
  review: (id: string) => `/review/${enc(id)}`,
  run: (id: string) => `/run/${enc(id)}`,
  deployment: (id: string) => `/deployment/${enc(id)}`,
  issue: (id: string) => `/issue/${enc(id)}`,
  reminder: (id: string) => `/reminder/${enc(id)}`,
  handoff: (id: string) => `/handoff/${enc(id)}`,
  session: (id: string, message?: number | null) => withQuery(`/session/${enc(id)}`, { m: message }),
  /** `cooking` opens a recipe's or a guide's stepper at its saved step (web only). */
  guide: (id: string, cooking = false) => withQuery(`/guide/${enc(id)}`, { cook: cooking ? 1 : null }),
  log: (id: string) => `/log/${enc(id)}`,
  note: (id: string) => `/note/${enc(id)}`,
  pair: () => '/pair',
  portrait: () => '/portrait',
  dreams: () => '/dreams',
  places: () => '/places',
  repos: (account?: string | null, q?: string | null) => withQuery(account ? `/repos/${enc(account)}` : '/repos', { q }),

  pullRequests: () => '/pr',
  reviews: () => '/review',
  pipelines: () => '/run',
  issues: () => '/issue',
  reminders: (space: 'pro' | 'perso') => withQuery('/reminder', { space }),
  handoffs: () => '/handoff',
  sessions: () => '/session',
  sessionRights: (id: string) => `/session/${enc(id)}/rights`,
  /** `file`: the path to open and scroll to (a turn's card names it as the tool did). */
  sessionChanges: (id: string, file?: string | null) => withQuery(`/session/${enc(id)}/changes`, { file }),
  /** `file`: the path to open. */
  sessionFiles: (id: string, file?: string | null) => withQuery(`/session/${enc(id)}/files`, { file }),
  sessionRace: (id: string) => `/session/race/${enc(id)}`,
  automations: () => '/automations',
  automation: (id: string) => `/automations/${enc(id)}`,
  sport: (day?: string | null) => withQuery('/sport', { day }),
  recipes: () => '/recipes',
  activity: () => '/activity',
  healthProfile: () => '/health/profile',
  /** Animal translation, beta (§40): a web path only, the native app has no hub:// link for it yet. */
  animalTranslation: () => '/animal-translation',
  projects: (space: 'pro' | 'perso') => withQuery('/projects', { space }),
  project: (id: string) => `/project/${enc(id)}`,
  bankAccounts: (space: 'pro' | 'perso') => `/banks/${space}`,
  bankAccount: (space: 'pro' | 'perso', id: string) => `/banks/${space}/${enc(id)}`,
  qontoAccount: (org: string, id: string) => `/banks/pro/qonto/${enc(org)}/${enc(id)}`,
  guides: () => '/guides',
  tasks: () => '/tasks',
  mails: () => '/mails',
  watches: () => '/watches',
  watch: (id: string) => `/watch/${enc(id)}`,
  knowledge: () => '/note',
  search: () => '/search',
  space: (space: 'pro' | 'perso') => `/space/${space}`,
  /** `new=1` opens the screen's creation form once (`useNewParam`). */
  newReminder: (space: 'pro' | 'perso') => withQuery('/reminder', { space, new: 1 }),
  newHandoff: () => '/handoff?new=1',
  newTimer: () => '/timers?new=1',
  chat: () => '/chat',
  fill: () => '/fill',
  assistantCard: () => '/assistant',
  assistantIdentity: () => '/assistant/identity',
  settings: () => '/settings',
  followUps: () => '/settings/followups',
  sentinel: () => '/settings/sentinel',
  approvals: () => '/settings/approvals',
  mailSend: () => '/settings/mail-send',
  payments: () => '/settings/payments',
  paymentsSetup: () => '/settings/payments/setup',
  accounts: () => '/settings/accounts',
  banking: () => '/settings/banking',
  bankingSetup: () => '/settings/banking/setup',
  models: () => '/settings/models',
  features: () => '/settings/features',
  usage: () => '/settings/usage',
  sessionsSettings: () => '/settings/sessions',
  devices: () => '/settings/devices',
  computer: (machine: string) => `/settings/devices/${enc(machine)}`,
  addComputer: (machine?: string) => `/settings/add-computer${machine ? `?machine=${enc(machine)}` : ''}`,
  connectorsCallback: () => '/connectors/callback',
  followedRepos: () => '/settings/repos',
  trackers: () => '/settings/trackers',
  githubProjects: () => '/settings/github-projects',
  githubProject: (id: string) => `/settings/github-projects/${enc(id)}`,
  tools: () => '/settings/tools',
  portraitFacts: () => '/portrait/facts',
  portraitGuesses: () => '/portrait/guesses',
  help: () => '/help',
} as const;

/**
 * The web path of a `hub://` link, relative to the router's basename, or null for a link
 * this table does not know. `hub://pr/x` -> `/pr/x`; the query is kept as it is.
 */
export function webPathOf(link: string): string | null {
  const match = /^hub:\/\/([a-z-]+)(\/[^?#]*)?(\?[^#]*)?$/i.exec(link.trim());
  if (!match) return null;
  const kind = match[1]!.toLowerCase();
  if (!(kind in DEEP_LINKS)) return null;
  return `/${kind}${match[2] ?? ''}${match[3] ?? ''}`;
}

/** The absolute URL of a `hub://` link on this server: `https://<host>/lineup/pr/x`. */
export function webUrlOf(link: string, origin: string): string | null {
  const path = webPathOf(link);
  return path === null ? null : `${origin}${BASE_PATH}${path}`;
}
