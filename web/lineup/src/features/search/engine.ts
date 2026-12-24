/**
 * The engine of Recherche and the palette (DESIGN §3.5, §8; the native `SearchIndex`,
 * `SearchMatcher` and `PaletteEngine`): the cached items of every resource with the words they
 * are found by, a fuzzy match that ignores case and accents, the verbs, and the sections a
 * query shows, grouped by kind in the design's order. Prefixes: `>` for the verbs only, `#412`
 * for a PR or an issue by number, `@repo` to keep one repo.
 */

import type { AttentionItem, Overview, Reminder } from '../../api/overview';
import type { Scope, Space } from '../../api/types';
import { paths } from '../../app/links';
import { itemStatusOf, type ItemStatus } from '../../design/components';
import type { IconName } from '../../design/Icon';
import { offers } from '../../shared/assistant';
import { parseInstant, parseMoment, timeOfDay } from '../../shared/format';
import { locale } from '../../shared/i18n';
import { handoffRunWorkStatus, runWorkStatus } from '../../shared/workStatus';
import { ALL_PLACES, offered, type PlaceId } from '../../shell/places';
import { shortcutsCopy } from '../../shell/shortcutsCopy';
import { itemLink, itemStatus } from '../today/todayModel';
import { addDays, displayTitle, localDay, placeOf, prLabel, resumeCommand } from '../sessions/model';
import { searchCopy } from './copy';
import type { Corpus } from './corpus';

// --- Groups --------------------------------------------------------------------------------

export type SearchGroup =
  | 'actions'
  | 'reminders'
  | 'handoffs'
  | 'tasks'
  | 'pullRequests'
  | 'pipelines'
  | 'issues'
  | 'programmes'
  | 'recipes'
  | 'guides'
  | 'notes'
  | 'meals'
  | 'sessions';

/** The order of DESIGN §8. */
export const GROUPS: SearchGroup[] = [
  'actions',
  'reminders',
  'handoffs',
  'tasks',
  'pullRequests',
  'pipelines',
  'issues',
  'programmes',
  'recipes',
  'guides',
  'notes',
  'meals',
  'sessions',
];

export const QUICK_FILTERS: SearchGroup[] = ['pullRequests', 'sessions', 'reminders', 'recipes'];

export const GROUP_LOOK: Record<SearchGroup, { icon: IconName; color: string }> = {
  actions: { icon: 'command', color: 'var(--tint)' },
  reminders: { icon: 'reminders', color: 'var(--domain-reminders)' },
  handoffs: { icon: 'handoffs', color: 'var(--domain-handoffs)' },
  tasks: { icon: 'tasks', color: 'var(--assistant-text)' },
  pullRequests: { icon: 'pullRequests', color: 'var(--tint)' },
  pipelines: { icon: 'pipelines', color: 'var(--tint)' },
  issues: { icon: 'issues', color: 'var(--tint)' },
  programmes: { icon: 'sport', color: 'var(--domain-sport)' },
  recipes: { icon: 'recipes', color: 'var(--domain-recipes)' },
  guides: { icon: 'guides', color: 'var(--domain-guides)' },
  notes: { icon: 'knowledge', color: 'var(--tint)' },
  meals: { icon: 'meals', color: 'var(--domain-meals)' },
  sessions: { icon: 'sessions', color: 'var(--tint)' },
};

export function groupTitle(group: SearchGroup): string {
  return searchCopy.group[group];
}

// --- The matcher ---------------------------------------------------------------------------

/** Lower case, no accents, curly apostrophes and dashes made plain. */
export function normalize(text: string): string {
  return text
    .normalize('NFD')
    .replace(/\p{M}/gu, '')
    .toLowerCase()
    .replace(/’/g, "'")
    .replace(/[–—]/g, '-');
}

export function tokens(query: string): string[] {
  return normalize(query).split(/\s+/).filter(Boolean);
}

export interface Field {
  text: string;
  /** Title 3, refs 3, context 2, keywords 1. */
  weight: number;
}

function isSeparator(char: string): boolean {
  return !/[\p{L}\p{N}]/u.test(char);
}

/** The letters of `token` in order inside one word of `text`, closer letters scoring higher. */
function subsequence(token: string, text: string): number {
  let best = 0;
  for (const word of text.split(/[^\p{L}\p{N}]+/u)) {
    if (word.length < token.length || word[0] !== token[0]) continue;
    let gaps = 0;
    let at = 0;
    let matched = true;
    for (const char of token) {
      const found = word.indexOf(char, at);
      if (found === -1) {
        matched = false;
        break;
      }
      gaps += found - at;
      at = found + 1;
    }
    if (matched) best = Math.max(best, Math.max(10, 18 - gaps));
  }
  return best;
}

/** 0 when absent; 100 for the whole field, 70 at its start, 60 at a word start, 30 inside. */
export function quality(token: string, text: string): number {
  if (text === token) return 100;
  if (text.startsWith(token)) return 70;
  let found = false;
  let from = 0;
  for (;;) {
    const at = text.indexOf(token, from);
    if (at === -1) break;
    if (at === 0 || isSeparator(text[at - 1]!)) return 60;
    found = true;
    from = at + 1;
  }
  if (found) return 30;
  return token.length >= 3 ? subsequence(token, text) : 0;
}

/** Every word must be found in a field; `null` when one is missing. Higher is better. */
export function score(words: string[], fields: Field[]): number | null {
  if (words.length === 0) return null;
  let total = 0;
  for (const word of words) {
    let best = 0;
    for (const field of fields) if (field.text) best = Math.max(best, quality(word, field.text) * field.weight);
    if (best === 0) return null;
    total += best;
  }
  const title = fields[0];
  if (words.length > 1 && title && title.text.includes(words.join(' '))) total += 20 * title.weight;
  return total;
}

// --- Items ---------------------------------------------------------------------------------

export interface SearchItem {
  /** `pr:<id>`, `reminder:<id>`: unique across kinds, kept by the recents. */
  id: string;
  group: SearchGroup;
  title: string;
  ref?: string;
  context: string[];
  keywords: string[];
  space: Space;
  status?: ItemStatus;
  date: Date | null;
  unread?: boolean;
  /** PR titles are English. */
  english?: boolean;
  to: string;
  linkState?: unknown;
  webUrl?: string | null;
  repo?: string | null;
  number?: number | null;
  resume?: string | null;
  fields: Field[];
}

type Draft = Omit<SearchItem, 'fields'>;

function indexed(item: Draft): SearchItem {
  const fields: Field[] = [{ text: normalize(item.title), weight: 3 }];
  if (item.ref) fields.push({ text: normalize(item.ref), weight: 3 });
  if (item.number !== null && item.number !== undefined) fields.push({ text: String(item.number), weight: 3 });
  for (const text of item.context) fields.push({ text: normalize(text), weight: 2 });
  for (const text of item.keywords) if (text) fields.push({ text: normalize(text), weight: 1 });
  return { ...item, fields };
}

function toneStatus(tone: string): ItemStatus {
  switch (tone) {
    case 'attention':
      return 'attention';
    case 'pending':
      return 'waiting';
    case 'ok':
      return 'ready';
    default:
      return 'quiet';
  }
}

/** "aujourd’hui 9 h 00", "demain", "jeu. 3 déc. 18 h 00". */
export function when(moment: string, now: Date): string {
  const parsed = parseMoment(moment);
  if (!parsed) return moment;
  const today = localDay(now);
  const day = localDay(parsed.date);
  const name =
    day === today
      ? searchCopy.day.today
      : day === addDays(today, 1)
        ? searchCopy.day.tomorrow
        : day === addDays(today, -1)
          ? searchCopy.day.yesterday
          : new Intl.DateTimeFormat(locale(), { weekday: 'short', day: 'numeric', month: 'short' }).format(parsed.date);
  return parsed.hasTime ? `${name} ${timeOfDay(parsed.hour, parsed.minute)}` : name;
}

function waiting(code: string | null, text: string | null, after: number | null): string | null {
  if (code === 'merge_first' && after !== null) return searchCopy.mergeFirst(after);
  if (code && searchCopy.waiting[code]) return searchCopy.waiting[code]!;
  return text;
}

function reminderItem(reminder: Reminder, now: Date): SearchItem {
  const context: string[] = [];
  const moment = reminder.next ?? reminder.on;
  if (moment) context.push(when(moment, now));
  if (reminder.group) context.push(reminder.group);
  if (reminder.every) context.push(searchCopy.context.repeats);
  return indexed({
    id: `reminder:${reminder.id}`,
    group: 'reminders',
    title: reminder.title,
    context,
    keywords: [reminder.details, reminder.where ?? '', reminder.machine ?? ''],
    space: reminder.space,
    status: reminder.state === 'due' ? 'attention' : reminder.state === 'past' ? 'ready' : 'quiet',
    date: null,
    to: paths.reminder(reminder.id),
    linkState: { space: reminder.space },
  });
}

export function buildItems(corpus: Corpus, now: Date = new Date()): SearchItem[] {
  const items: SearchItem[] = [];
  for (const reminder of corpus.reminders) items.push(reminderItem(reminder, now));
  for (const handoff of corpus.handoffs) {
    const run = handoffRunWorkStatus(handoff.status);
    const status: ItemStatus =
      handoff.state === 'open'
        ? handoff.waits_for_you && run === 'idle'
          ? 'attention'
          : run === 'idle'
            ? 'waiting'
            : itemStatusOf(run)
        : handoff.state === 'done'
          ? 'ready'
          : 'quiet';
    const context: string[] = [];
    if (handoff.repo) context.push(handoff.repo.split('/').pop() ?? handoff.repo);
    if (handoff.for) context.push(searchCopy.context.for(handoff.for));
    items.push(
      indexed({
        id: `handoff:${handoff.id}`,
        group: 'handoffs',
        title: handoff.title,
        context,
        keywords: [handoff.branch ?? '', handoff.from ?? '', handoff.repo ?? ''],
        space: handoff.space,
        status,
        date: parseMoment(handoff.date)?.date ?? null,
        to: paths.handoff(handoff.id),
      }),
    );
  }
  for (const task of corpus.tasks) {
    const context = [task.agent.charAt(0).toUpperCase() + task.agent.slice(1)];
    if (task.next) context.push(when(task.next, now));
    items.push(
      indexed({
        id: `task:${task.id}`,
        group: 'tasks',
        title: task.title,
        context,
        keywords: [task.details],
        space: task.space,
        status: task.state === 'due' ? 'waiting' : 'quiet',
        date: null,
        to: paths.tasks(),
      }),
    );
  }
  for (const pr of corpus.prs) {
    const status: ItemStatus = pr.parked
      ? 'parked'
      : pr.ack && !pr.attention
        ? 'acknowledged'
        : pr.tone === 'attention' && pr.waiting_code === 'ci_fix'
          ? 'failed'
          : toneStatus(pr.tone);
    const phrase = waiting(pr.waiting_code, pr.waiting, pr.after);
    items.push(
      indexed({
        id: `pr:${pr.id}`,
        group: 'pullRequests',
        title: pr.title,
        ref: `${pr.repo} #${pr.number}`,
        context: phrase ? [phrase] : [],
        keywords: [pr.repo, pr.source ?? '', pr.target ?? ''],
        space: pr.space,
        status,
        date: parseInstant(pr.updated),
        unread: pr.unread > 0,
        english: true,
        to: paths.pr(pr.id),
        webUrl: pr.url,
        repo: pr.repo,
        number: pr.number,
      }),
    );
  }
  for (const review of corpus.reviews) {
    items.push(
      indexed({
        id: `review:${review.id}`,
        group: 'pullRequests',
        title: review.title,
        ref: `${review.repo} #${review.number}`,
        context: [searchCopy.context.review(review.author)],
        keywords: [review.repo, review.author],
        space: review.space,
        status: 'attention',
        date: parseInstant(review.updated),
        english: true,
        to: paths.review(review.id),
        webUrl: review.url,
        repo: review.repo,
        number: review.number,
      }),
    );
  }
  for (const build of corpus.builds) {
    items.push(
      indexed({
        id: `build:${build.id}`,
        group: 'pipelines',
        title: build.pipeline,
        ref: `${build.repo} · ${build.branch}`,
        context: [searchCopy.build[build.status.replace(/ /g, '_')] ?? searchCopy.build.unknown!],
        keywords: [build.repo, build.number, build.commit ?? '', build.requested_by ?? ''],
        space: build.space,
        status: build.ack && !build.attention ? 'acknowledged' : itemStatusOf(runWorkStatus(build.status)),
        date: parseInstant(build.ended ?? build.started ?? build.queued),
        to: paths.run(build.id),
        webUrl: build.url,
        repo: build.repo,
      }),
    );
  }
  for (const issue of corpus.issues) {
    items.push(
      indexed({
        id: `issue:${issue.id}`,
        group: 'issues',
        title: issue.title,
        ref: `${issue.repo} #${issue.number}`,
        context: [issue.state === 'closed' ? searchCopy.issue.closed : searchCopy.issue.open, issue.author],
        keywords: [issue.repo, issue.owner, ...issue.labels],
        space: issue.space,
        status: issue.unread > 0 ? 'waiting' : 'quiet',
        date: parseInstant(issue.updated),
        unread: issue.unread > 0,
        english: true,
        to: paths.issue(issue.id),
        webUrl: issue.url,
        repo: issue.repo,
        number: issue.number,
      }),
    );
  }
  for (const guide of corpus.guides) {
    const group: SearchGroup | null =
      guide.kind === 'workout' ? 'programmes' : guide.kind === 'recipe' ? 'recipes' : guide.kind === 'guide' ? 'guides' : null;
    if (!group) continue;
    const context: string[] = [];
    if (group === 'programmes' && guide.sessions) context.push(searchCopy.context.sessions(guide.sessions.length));
    if (group !== 'programmes' && guide.steps) context.push(searchCopy.context.steps(guide.steps));
    items.push(
      indexed({
        id: `guide:${guide.id}`,
        group,
        title: guide.title,
        context,
        keywords: [guide.description ?? '', ...(guide.sessions ?? [])],
        space: guide.space,
        date: parseInstant(guide.updated_at),
        to: paths.guide(guide.id),
      }),
    );
  }
  for (const note of corpus.notes) {
    const folder = note.folder.split('/').pop() ?? note.folder;
    items.push(
      indexed({
        id: `note:${note.id}`,
        group: 'notes',
        title: note.title,
        ref: note.id,
        context: [folder, ...note.topics.slice(0, 2)].filter(Boolean),
        keywords: [...note.topics, note.folder, note.project ?? '', note.type],
        space: note.space,
        status: note.expired ? 'quiet' : undefined,
        date: null,
        to: paths.note(note.id),
      }),
    );
  }
  const today = localDay(now);
  for (const meal of corpus.meals) {
    items.push(
      indexed({
        id: `meal:${meal.id}`,
        group: 'meals',
        title: meal.text,
        context: [searchCopy.context.meal(meal.time), meal.date === today ? searchCopy.day.today : meal.date],
        keywords: [],
        space: meal.space,
        date: null,
        to: paths.meals(meal.date),
      }),
    );
  }
  for (const session of corpus.sessions) items.push(sessionItem(session));
  return items;
}

export function sessionItem(session: Corpus['sessions'][number], message?: number): SearchItem {
  return indexed({
    id: `session:${session.id}`,
    group: 'sessions',
    title: displayTitle(session) ?? searchCopy.untitled,
    context: [placeOf(session), session.machine].filter((part): part is string => !!part),
    keywords: [session.branch ?? '', session.last_prompt ?? '', ...session.prs.map(prLabel)],
    space: session.space,
    date: parseInstant(session.last_at),
    to: paths.session(session.id, message ?? null),
    repo: session.repo,
    resume: resumeCommand(session.id),
  });
}

/** "À traiter" of the overview as items: the five first rows of an empty palette. */
export function inboxItems(overview: Overview | undefined, items: SearchItem[], limit = 5): SearchItem[] {
  if (!overview) return [];
  const byId = new Map(items.map((item) => [item.id, item]));
  const out: SearchItem[] = [];
  for (const row of overview.attention.slice(0, limit)) {
    const known = byId.get(`${row.kind}:${row.id}`);
    if (known) {
      out.push({ ...known, status: itemStatus(row) });
      continue;
    }
    const item = attentionItem(row);
    if (item) out.push(item);
  }
  return out;
}

const KIND_GROUP: Record<string, SearchGroup> = {
  pr: 'pullRequests',
  review: 'pullRequests',
  build: 'pipelines',
  issue: 'issues',
  reminder: 'reminders',
  handoff: 'handoffs',
  task: 'tasks',
};

function attentionItem(row: AttentionItem): SearchItem | null {
  const group = KIND_GROUP[row.kind];
  const link = itemLink(row);
  const to = link?.to;
  if (!group || !link || !to) return null;
  return indexed({
    id: `${row.kind}:${row.id}`,
    group,
    title: row.title,
    ref: row.ref ?? undefined,
    context: [],
    keywords: [],
    space: row.space,
    status: itemStatus(row),
    date: parseInstant(row.at),
    unread: row.unread,
    to,
    linkState: link.state,
  });
}

// --- Verbs and sections --------------------------------------------------------------------

export type Command =
  | { kind: 'open'; to: string; state?: unknown }
  | { kind: 'scope'; scope: Scope }
  | { kind: 'refresh' }
  | { kind: 'help' }
  | { kind: 'sessions'; q: string }
  | { kind: 'web'; url: string }
  | { kind: 'copy'; text: string; done: string };

export interface Entry {
  id: string;
  title: string;
  ref?: string;
  context: string[];
  group: SearchGroup;
  icon?: IconName;
  status?: ItemStatus;
  space?: Space;
  date?: Date | null;
  unread?: boolean;
  english?: boolean;
  command: Command;
  item?: SearchItem;
  score: number;
}

export interface Section {
  kind: 'inbox' | 'recents' | 'group' | 'fallback' | 'itemActions';
  group?: SearchGroup;
  entries: Entry[];
  /** How many matched in all, when more than the entries shown. */
  total: number;
}

export function itemEntry(item: SearchItem, score = 0): Entry {
  return {
    id: item.id,
    title: item.title,
    ref: item.ref,
    context: item.context,
    group: item.group,
    status: item.status,
    space: item.space,
    date: item.date,
    unread: item.unread,
    english: item.english,
    command: { kind: 'open', to: item.to, state: item.linkState },
    item,
    score,
  };
}

/** Other words a place is found by, in French and English whatever the app's language. */
const PLACE_ALIASES: Partial<Record<PlaceId, string[]>> = {
  today: ['inbox', 'accueil', 'home'],
  pullRequests: ['pr'],
  reviews: ['revue', 'review'],
  pipelines: ['ci', 'build'],
  knowledge: ['fiches', 'carte', 'kb', 'notes', 'map'],
  sport: ['programme', 'séance', 'workout', 'training'],
  meals: ['repas', 'food'],
  recipes: ['cuisine', 'cooking'],
  activity: ['objectifs', 'goals', 'pas', 'steps'],
  healthProfile: ['santé', 'health', 'poids', 'weight', 'calories'],
  tasks: ['assistant', 'tâches', 'tasks'],
  places: ['zones', 'positions', 'maison', 'spots', 'house'],
  settings: ['préférences', 'paramètres', 'preferences', 'options'],
  help: ['aide', 'documentation', 'docs'],
};

interface Verb {
  id: string;
  title: string;
  icon: IconName;
  aliases: string[];
  command: Command;
}

function verbs(scope: Scope): Verb[] {
  const list: Verb[] = [
    ...(offers('sessions')
      ? [
          {
            id: 'sessions.search',
            title: searchCopy.verb.sessionsSearch,
            icon: 'sessions' as const,
            aliases: ['sessions', 'chercher', 'transcript', 'search'],
            command: { kind: 'open' as const, to: paths.sessions() },
          },
          {
            id: 'sessions.new',
            title: shortcutsCopy.newSession,
            icon: 'sessions' as const,
            aliases: ['nouvelle', 'new', 'start', 'démarrer', 'session'],
            command: { kind: 'open' as const, to: paths.sessions(), state: { newSession: true } },
          },
          {
            id: 'computers',
            title: shortcutsCopy.computers,
            icon: 'settings' as const,
            aliases: ['ordinateurs', 'machines', 'devices', 'computers', 'mac'],
            command: { kind: 'open' as const, to: paths.devices() },
          },
        ]
      : []),
    {
      id: 'shortcuts',
      title: shortcutsCopy.help,
      icon: 'command',
      aliases: ['raccourcis', 'clavier', 'keyboard', 'shortcuts', 'aide', 'help'],
      command: { kind: 'help' },
    },
    { id: 'refresh', title: searchCopy.verb.refresh, icon: 'refresh', aliases: ['rafraîchir', 'synchroniser', 'recharger', 'reload', 'sync'], command: { kind: 'refresh' } },
  ];
  for (const target of ['all', 'pro', 'perso'] as Scope[]) {
    if (target === scope) continue;
    const title = target === 'all' ? searchCopy.verb.scopeAll : target === 'pro' ? searchCopy.verb.scopePro : searchCopy.verb.scopePerso;
    list.push({ id: `scope.${target}`, title, icon: 'command', aliases: ['espace', 'passer', 'space', 'switch'], command: { kind: 'scope', scope: target } });
  }
  for (const place of ALL_PLACES.filter(offered)) {
    list.push({
      id: `go.${place.id}`,
      title: searchCopy.verb.go(place.title),
      icon: place.icon,
      aliases: [place.title, 'aller', 'go', ...(PLACE_ALIASES[place.id] ?? [])],
      command: { kind: 'open', to: place.to },
    });
  }
  return list;
}

function verbEntry(verb: Verb, score = 0): Entry {
  return { id: `verb:${verb.id}`, title: verb.title, context: [], group: 'actions', icon: verb.icon, command: verb.command, score };
}

export interface Query {
  mode: 'everything' | 'actions' | 'number';
  number?: string;
  repo?: string;
  text: string;
}

export function parsePaletteQuery(raw: string): Query {
  let text = raw.trim();
  if (text.startsWith('>')) return { mode: 'actions', text: text.slice(1).trim() };
  const number = /^#(\d+)(?:\s+(.*))?$/.exec(text);
  if (number) return { mode: 'number', number: number[1]!, text: (number[2] ?? '').trim() };
  if (text.startsWith('@')) {
    const [repo = '', ...rest] = text.slice(1).split(/\s+/);
    return { mode: 'everything', repo: normalize(repo), text: rest.join(' ') };
  }
  text = text.replace(/\s+/g, ' ');
  return { mode: 'everything', text };
}

function inScope(space: Space | undefined, scope: Scope): boolean {
  return scope === 'all' || space === undefined || space === scope;
}

export function matchingItems(items: SearchItem[], query: Query, scope: Scope): Entry[] {
  const words = tokens(query.text);
  const results: Entry[] = [];
  for (const item of items) {
    if (!inScope(item.space, scope)) continue;
    if (query.repo && !(item.repo && normalize(item.repo).startsWith(query.repo))) continue;
    let total = 0;
    if (query.mode === 'number') {
      if (item.number === undefined || item.number === null || !String(item.number).startsWith(query.number!)) continue;
      total = String(item.number) === query.number ? 1000 : 500;
    }
    if (words.length > 0) {
      const matched = score(words, item.fields);
      if (matched === null) continue;
      total += matched;
    } else if (query.mode === 'everything' && !query.repo) {
      continue;
    }
    if (item.status === 'attention') total += 5;
    results.push(itemEntry(item, total));
  }
  return results.sort((a, b) => b.score - a.score || (b.date?.getTime() ?? 0) - (a.date?.getTime() ?? 0));
}

export interface EngineInput {
  items: SearchItem[];
  inbox: SearchItem[];
  recents: string[];
  scope: Scope;
  /** Rows per group before "Voir les n résultats". */
  limit?: number;
}

/**
 * What a query shows. Empty: "À traiter", "Récents", the starter verbs. Typed: the verbs that
 * match, every group in order, then "Chercher « q » dans les sessions".
 */
export function sections(raw: string, input: EngineInput): Section[] {
  const { items, inbox, recents, scope } = input;
  const limit = input.limit ?? 5;
  const query = parsePaletteQuery(raw);
  const out: Section[] = [];
  if (query.mode === 'everything' && !query.repo && !query.text) {
    const shownInbox = inbox.filter((item) => inScope(item.space, scope));
    if (shownInbox.length > 0) out.push({ kind: 'inbox', entries: shownInbox.map((item) => itemEntry(item)), total: shownInbox.length });
    const seen = new Set(shownInbox.map((item) => item.id));
    const byId = new Map([...items, ...inbox].map((item) => [item.id, item]));
    const recent = recents
      .map((id) => byId.get(id))
      .filter((item): item is SearchItem => !!item && inScope(item.space, scope) && !seen.has(item.id))
      .slice(0, limit);
    if (recent.length > 0) out.push({ kind: 'recents', entries: recent.map((item) => itemEntry(item)), total: recent.length });
    const starters = verbs(scope).filter((verb) => verb.id === 'sessions.search' || verb.id === 'refresh');
    out.push({ kind: 'group', group: 'actions', entries: starters.map((verb) => verbEntry(verb)), total: starters.length });
    return out;
  }
  if (query.mode !== 'number' && !query.repo) {
    const words = tokens(query.text);
    const matched: Entry[] = [];
    for (const verb of verbs(scope)) {
      if (words.length === 0) {
        if (query.mode === 'actions') matched.push(verbEntry(verb));
        continue;
      }
      const fields = [{ text: normalize(verb.title), weight: 3 }, ...verb.aliases.map((alias) => ({ text: normalize(alias), weight: 2 }))];
      const value = score(words, fields);
      if (value !== null) matched.push(verbEntry(verb, value));
    }
    const shown = matched.sort((a, b) => b.score - a.score).slice(0, query.mode === 'actions' ? 40 : 4);
    if (shown.length > 0) out.push({ kind: 'group', group: 'actions', entries: shown, total: shown.length });
  }
  if (query.mode === 'actions') return out;
  const matches = matchingItems(items, query, scope);
  for (const group of GROUPS) {
    if (group === 'actions') continue;
    const entries = matches.filter((entry) => entry.group === group);
    if (entries.length > 0) out.push({ kind: 'group', group, entries: entries.slice(0, limit), total: entries.length });
  }
  const text = query.text.trim();
  if (query.mode === 'everything' && !query.repo && text.length >= 2) {
    out.push({
      kind: 'fallback',
      entries: [{ id: 'verb:sessions.query', title: searchCopy.verb.sessionsQuery(text), context: [], group: 'actions', icon: 'sessions', command: { kind: 'sessions', q: text }, score: 0 }],
      total: 1,
    });
  }
  return out;
}

/** All the matches of one group, for "Voir les n résultats". */
export function entriesIn(group: SearchGroup, raw: string, items: SearchItem[], scope: Scope): Entry[] {
  return matchingItems(items, parsePaletteQuery(raw), scope).filter((entry) => entry.group === group);
}

/** An item's own actions (Ctrl/⌘ ↩ in the palette), "Ouvrir" first. */
export function itemActions(item: SearchItem, origin: string): Entry[] {
  const entries: Entry[] = [
    { id: `${item.id}#open`, title: searchCopy.action.open, context: [], group: 'actions', icon: 'chevronRight', command: { kind: 'open', to: item.to, state: item.linkState }, score: 0 },
  ];
  if (item.resume) {
    entries.push({
      id: `${item.id}#resume`,
      title: searchCopy.action.copyResume,
      context: [item.resume],
      group: 'actions',
      icon: 'command',
      command: { kind: 'copy', text: item.resume, done: searchCopy.action.resumeCopied },
      score: 0,
    });
  }
  if (item.webUrl) {
    entries.push({ id: `${item.id}#web`, title: searchCopy.action.browser, context: [], group: 'actions', icon: 'chevronRight', command: { kind: 'web', url: item.webUrl }, score: 0 });
  }
  entries.push({
    id: `${item.id}#link`,
    title: searchCopy.action.copyLink,
    context: [],
    group: 'actions',
    icon: 'command',
    command: { kind: 'copy', text: `${origin}/lineup${item.to}`, done: searchCopy.action.linkCopied },
    score: 0,
  });
  return entries;
}

// --- Recents -------------------------------------------------------------------------------

const ITEMS_KEY = 'lineup.search.recent.items';
const QUERIES_KEY = 'lineup.search.recent.queries';
const RECENTS_LIMIT = 8;

function read(key: string): string[] {
  try {
    const value: unknown = JSON.parse(window.localStorage.getItem(key) ?? '[]');
    return Array.isArray(value) ? value.filter((v): v is string => typeof v === 'string').slice(0, RECENTS_LIMIT) : [];
  } catch {
    return [];
  }
}

function write(key: string, values: string[]): void {
  try {
    window.localStorage.setItem(key, JSON.stringify(values));
  } catch {
    // Not remembered on this browser.
  }
}

export const recents = {
  items: () => read(ITEMS_KEY),
  queries: () => read(QUERIES_KEY),
  opened(id: string) {
    write(ITEMS_KEY, [id, ...read(ITEMS_KEY).filter((v) => v !== id)].slice(0, RECENTS_LIMIT));
  },
  searched(query: string) {
    const text = query.trim();
    if (text.length < 2) return;
    write(QUERIES_KEY, [text, ...read(QUERIES_KEY).filter((v) => normalize(v) !== normalize(text))].slice(0, RECENTS_LIMIT));
  },
  clearQueries() {
    try {
      window.localStorage.removeItem(QUERIES_KEY);
    } catch {
      // Nothing kept.
    }
  },
};
