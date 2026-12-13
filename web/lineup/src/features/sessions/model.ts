/**
 * What the Sessions screens show, as pure functions: titles and context lines, day groups, the
 * resume command, spans and durations, search snippets and query tokens (the native
 * `SessionsCopy`, `SessionDays`, `ResumeCommand`, `SessionSearchQuery`).
 */

import type { Message, MessageRole, SearchScope, SessionFacets, SessionsFilter, SessionKind, ToolCall } from '../../api/sessions';
import type { SessionSummary } from '../../api/overview';
import type { SessionsFreshness } from '../../api/types';
import type { ContextPart } from '../../design/components';
import { agoAge, clock, parseInstant, shortDate } from '../../shared/format';
import { locale } from '../../shared/i18n';
import { sessionsCopy } from './copy';

// --- A session -----------------------------------------------------------------------------

/** `lineup@hub-app`: the repo, with its worktree when there is one. */
export function placeOf(session: Pick<SessionSummary, 'repo' | 'worktree'>): string | null {
  if (!session.repo) return null;
  return session.worktree ? `${session.repo}@${session.worktree}` : session.repo;
}

/** The session's own title, else its last prompt, else its place; null when it has none. */
export function displayTitle(session: SessionSummary): string | null {
  for (const candidate of [session.title, session.last_prompt, placeOf(session)]) {
    const text = candidate?.trim();
    if (text) return text;
  }
  return null;
}

export function sessionTitle(session: SessionSummary): string {
  return displayTitle(session) ?? sessionsCopy.untitled;
}

/** `lineup@hub-app · feat/hub/native-app · mac`. */
export function sessionContext(session: SessionSummary): ContextPart[] {
  const parts: ContextPart[] = [];
  const place = placeOf(session);
  if (place) parts.push({ text: place, mono: true });
  if (session.branch) parts.push({ text: session.branch, mono: true });
  parts.push({ text: session.machine });
  const state = session.state ? sessionsCopy.row.state[session.state] : undefined;
  if (state) parts.push({ text: state });
  return parts;
}

/**
 * Why a terminal session waits for the user, and where to answer it ("Attend ton accord · Bash ·
 * Réponds dans le terminal"); null unless its live state (`sessions_live_state`) is needs you.
 */
export function liveWaitLine(session: SessionSummary): string | null {
  const live = session.live;
  if (!live || live.state !== 'needs_you') return null;
  const copy = sessionsCopy.live;
  const why = (live.reason ? copy.reason[live.reason] : undefined) ?? copy.fallback;
  const tool = live.tool?.trim();
  return [why, tool, copy.answerThere].filter(Boolean).join(' · ');
}

/** The last prompt on the row's third line, unless it is already the title. */
export function lastPromptLine(session: SessionSummary): string | null {
  const prompt = session.last_prompt?.trim();
  if (!prompt || prompt === displayTitle(session)) return null;
  return prompt;
}

/** The start of Claude's latest reply (feature `sessions_last_reply`); none from an older hub. */
export function lastReplyLine(session: SessionSummary): string | null {
  const reply = session.last_reply?.trim();
  return reply || null;
}

export function prLabel(pr: { number: number }): string {
  return `#${pr.number}`;
}

/** A PR link the app may open: a plain https URL (the server stores anything else as null). */
export function safeUrl(url: string | null | undefined): string | null {
  if (!url) return null;
  try {
    const parsed = new URL(url);
    return parsed.protocol === 'https:' && !parsed.username && !parsed.password ? parsed.href : null;
  } catch {
    return null;
  }
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const WINDOWS_PATH = /^[a-z]:[\\/]|\\/i;

/** A folder quoted for the shell it most likely came from: double quotes for Windows paths, else single. */
export function quotedFolder(folder: string): string {
  if (WINDOWS_PATH.test(folder)) return `"${folder.replace(/"/g, '')}"`;
  return `'${folder.replace(/'/g, `'\\''`)}'`;
}

/**
 * `claude --resume <id>` (or `codex resume <thread>` for a Codex session, its own id when the
 * hub named it first), with `cd <folder> &&` before it when the session's folder is known;
 * offered only for a real session id (a UUID), never anything else.
 */
export function resumeCommand(
  id: string,
  cwd?: string | null,
  agent?: string | null,
  nativeId?: string | null,
): string | null {
  if (agent && agent !== 'claude' && agent !== 'codex') return null;
  const target = agent === 'codex' && nativeId ? nativeId : id;
  if (!UUID.test(target)) return null;
  const resume = agent === 'codex' ? `codex resume ${target.toLowerCase()}` : `claude --resume ${target.toLowerCase()}`;
  const folder = cwd?.trim();
  return folder ? `cd ${quotedFolder(folder)} && ${resume}` : resume;
}

export function entrypointLabel(value: string | null): string | null {
  switch (value) {
    case null:
      return null;
    case 'cli':
      return sessionsCopy.info.cli;
    case 'claude-desktop':
      return sessionsCopy.info.desktop;
    case 'sdk-cli':
    case 'sdk-py':
      return sessionsCopy.info.sdk;
    default:
      return value;
  }
}

export function kindLabel(kind: string): string {
  if (kind === 'interactive') return sessionsCopy.info.kindInteractive;
  if (kind === 'automation') return sessionsCopy.info.kindAutomation;
  return sessionsCopy.info.kindUnknown;
}

export function roleLabel(role: MessageRole, inAgent = false): string {
  if (role === 'user') return inAgent ? sessionsCopy.transcript.brief : sessionsCopy.transcript.you;
  if (role === 'assistant') return sessionsCopy.transcript.claude;
  return sessionsCopy.transcript.system;
}

// --- Days, spans, durations ----------------------------------------------------------------

export function localDay(date: Date): string {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, '0');
  const d = String(date.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

export function dayDate(day: string): Date {
  const [y, m, d] = day.split('-').map(Number);
  return new Date(y ?? 1970, (m ?? 1) - 1, d ?? 1);
}

export function addDays(day: string, n: number): string {
  const date = dayDate(day);
  date.setDate(date.getDate() + n);
  return localDay(date);
}

/** "Aujourd’hui", "Hier", "Mardi 24 novembre", with the year outside the current one. */
export function dayTitle(day: string, now: Date): string {
  const today = localDay(now);
  if (day === today) return sessionsCopy.day.today;
  if (day === addDays(today, -1)) return sessionsCopy.day.yesterday;
  const date = dayDate(day);
  const text = new Intl.DateTimeFormat(locale(), {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    ...(date.getFullYear() === now.getFullYear() ? {} : { year: 'numeric' }),
  }).format(date);
  return text.charAt(0).toUpperCase() + text.slice(1);
}

export interface DayGroup {
  day: string;
  sessions: SessionSummary[];
}

/** Days of the list, newest first, from each session's last activity. */
export function groupByDay(sessions: readonly SessionSummary[]): DayGroup[] {
  const groups = new Map<string, SessionSummary[]>();
  for (const session of sessions) {
    const at = parseInstant(session.last_at) ?? parseInstant(session.started_at) ?? new Date(0);
    const day = localDay(at);
    const group = groups.get(day);
    if (group) group.push(session);
    else groups.set(day, [session]);
  }
  return [...groups.entries()].map(([day, list]) => ({ day, sessions: list })).sort((a, b) => (a.day < b.day ? 1 : -1));
}

/** "Indexé depuis le 1er oct." (the French ordinal for the first of the month). */
export function indexedSince(day: string, now: Date): string {
  const date = dayDate(day);
  const text = shortDate(date, now);
  return sessionsCopy.footer.indexedSince(date.getDate() === 1 ? sessionsCopy.footer.firstOfMonth(text) : text);
}

/** "mac · il y a 5 min · windows · il y a 3 j". */
export function uploadsLine(freshness: SessionsFreshness | undefined, now: Date): string | null {
  const machines = freshness?.machines ?? [];
  if (machines.length === 0) return null;
  return machines
    .map((machine) => {
      const at = parseInstant(machine.last_upload_at);
      return `${machine.machine} · ${at ? agoAge(at, now) : sessionsCopy.footer.never}`;
    })
    .join(' · ');
}

/** "26 nov., 14:02 – 14:24", or two dates when it ran over midnight. */
export function spanText(start: Date | null, end: Date | null, now: Date): string | null {
  if (!start) return null;
  const startText = `${shortDate(start, now)}, ${clock(start)}`;
  if (!end || end.getTime() - start.getTime() < 60_000) return startText;
  if (localDay(start) === localDay(end)) return `${startText} – ${clock(end)}`;
  return `${startText} – ${shortDate(end, now)}, ${clock(end)}`;
}

/** "45 s", "4 min 12", "2 h 05", "3 h" (HubCore `Formatters.duration`). */
export function formatDuration(totalSeconds: number): string {
  const seconds = Math.max(0, Math.floor(totalSeconds));
  const copy = sessionsCopy.duration;
  if (seconds < 60) return copy.seconds(seconds);
  const minutes = Math.floor(seconds / 60);
  const rest = seconds % 60;
  if (minutes < 60) return rest > 0 ? copy.minutesSeconds(minutes, String(rest).padStart(2, '0')) : copy.minutes(minutes);
  const hours = Math.floor(minutes / 60);
  const mins = minutes % 60;
  return mins > 0 ? copy.hoursMinutes(hours, String(mins).padStart(2, '0')) : copy.hours(hours);
}

export function sessionDuration(start: Date | null, end: Date | null): string | null {
  if (!start || !end) return null;
  const seconds = Math.floor((end.getTime() - start.getTime()) / 1000);
  if (seconds < 60) return null;
  return formatDuration(seconds - (seconds % 60));
}

// --- Messages ------------------------------------------------------------------------------

export const SECRET_MARK = '[secret]';

export type TextPart = { text: string; secret?: boolean; match?: boolean };

/** Redacted secrets become a quiet "secret masqué" mark. */
export function splitSecrets(text: string): TextPart[] {
  const parts: TextPart[] = [];
  let rest = text;
  for (;;) {
    const at = rest.indexOf(SECRET_MARK);
    if (at === -1) break;
    if (at > 0) parts.push({ text: rest.slice(0, at) });
    parts.push({ text: sessionsCopy.transcript.secret, secret: true });
    rest = rest.slice(at + SECRET_MARK.length);
  }
  if (rest) parts.push({ text: rest });
  return parts;
}

/** Copied text says "secret masqué" as the screen does, never the server's mark. */
export function plainRedacted(text: string): string {
  return text.split(SECRET_MARK).join(sessionsCopy.transcript.secret);
}

/** "Bash 6 · Edit 4": each tool name with how often it ran, most used first. */
export function toolCounts(tools: readonly ToolCall[] | null): { name: string; count: number }[] {
  const counts = new Map<string, number>();
  for (const tool of tools ?? []) {
    const name = tool.name ?? '';
    counts.set(name, (counts.get(name) ?? 0) + 1);
  }
  const order = [...counts.keys()];
  return order
    .map((name) => ({ name, count: counts.get(name) ?? 0 }))
    .sort((a, b) => (a.count !== b.count ? b.count - a.count : order.indexOf(a.name) - order.indexOf(b.name)));
}

/** A long MCP tool name reads by its last part: `mcp__plugin_x__complete_authentication`. */
export function shortToolName(name: string | null): string {
  if (!name) return '?';
  if (!name.startsWith('mcp__')) return name;
  const parts = name.split('__').filter(Boolean);
  return parts.length > 2 ? `${parts[1]} · ${parts.slice(2).join('__')}` : name;
}

export function toolSummary(message: Message): string {
  const tools = message.tools ?? [];
  const names = toolCounts(tools)
    .slice(0, 4)
    .map((tool) => `${tool.name ? shortToolName(tool.name) : '?'} ${tool.count}`);
  return [sessionsCopy.transcript.tools(tools.length), ...names].join(' · ');
}

/** What find and copy read of a message: its text, or its tools' names and labels. */
export function searchableText(message: Message): string | null {
  if (message.kind === 'tools') {
    return (message.tools ?? []).map((tool) => [tool.name, tool.label].filter(Boolean).join(' ')).join(' ');
  }
  return message.text;
}

export function isPrompt(message: Message): boolean {
  return message.role === 'user' && (message.kind === 'prompt' || message.kind === 'command' || message.kind === 'shell');
}

/** Lower case, no accents: find and filters ignore both. */
export function fold(text: string): string {
  return text.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase();
}

// --- Search snippets -----------------------------------------------------------------------

/** The server's `«` `»` marks as runs; the marks themselves are never shown. */
export function highlightRuns(marked: string): TextPart[] {
  const parts: TextPart[] = [];
  let rest = marked;
  for (;;) {
    const open = rest.indexOf('«');
    if (open === -1) break;
    const close = rest.indexOf('»', open + 1);
    if (close === -1) break;
    if (open > 0) parts.push({ text: rest.slice(0, open) });
    const hit = rest.slice(open + 1, close);
    if (hit) parts.push({ text: hit, match: true });
    rest = rest.slice(close + 1);
  }
  if (rest) parts.push({ text: rest });
  return parts;
}

/** A snippet without the inline markdown of its message: backticks, stars, heading marks. */
export function plainSnippet(text: string): string {
  return text
    .replace(/`/g, '')
    .replace(/\*\*/g, '')
    .replace(/^\s{0,3}#{1,6}\s+/gm, '')
    .replace(/(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])/g, '$1')
    .replace(/\s*\n\s*/g, ' ');
}

// --- The search field ----------------------------------------------------------------------

export interface SessionQuery {
  text: string;
  scope: SearchScope;
  repo: string | null;
  branch: string | null;
  machine: string | null;
  /** Exclusive bounds, as typed: `avant:2026-11-01`, `après:2026-10-01`. */
  before: string | null;
  after: string | null;
}

const DAY = /^\d{4}-\d{2}-\d{2}$/;

/**
 * The field split into words and tokens: `repo:widgets`, `branche:feat/x`, `sur:mac`,
 * `avant:2026-11-01`, `après:2026-10-01`. A date token that is not a date stays a word, so
 * it is visibly searched for instead of silently dropped.
 */
export function parseQuery(raw: string, scope: SearchScope = 'all'): SessionQuery {
  const query: SessionQuery = { text: '', scope, repo: null, branch: null, machine: null, before: null, after: null };
  const words: string[] = [];
  for (const word of raw.split(/\s+/).filter(Boolean)) {
    const colon = word.indexOf(':');
    const value = colon > 0 ? word.slice(colon + 1) : '';
    if (colon <= 0 || !value) {
      words.push(word);
      continue;
    }
    switch (fold(word.slice(0, colon))) {
      case 'repo':
      case 'depot':
        query.repo = value;
        break;
      case 'branche':
      case 'branch':
        query.branch = value;
        break;
      case 'sur':
      case 'on':
        query.machine = value.toLowerCase();
        break;
      case 'avant':
      case 'before':
        if (DAY.test(value)) query.before = value;
        else words.push(word);
        break;
      case 'apres':
      case 'after':
        if (DAY.test(value)) query.after = value;
        else words.push(word);
        break;
      default:
        words.push(word);
    }
  }
  query.text = words.join(' ');
  return query;
}

export function hasTokens(query: SessionQuery): boolean {
  return query.repo !== null || query.branch !== null || query.machine !== null || query.before !== null || query.after !== null;
}

/** Both date tokens are exclusive, the API's `from` and `to` inclusive. */
export function queryFilter(query: SessionQuery, kind: SessionKind): SessionsFilter {
  return {
    kind,
    repo: query.repo,
    machine: query.machine,
    branch: query.branch,
    from: query.after ? addDays(query.after, 1) : null,
    to: query.before ? addDays(query.before, -1) : null,
  };
}

/** One example of each token, from the facets and the latest sessions. */
export function tokenSuggestions(facets: SessionFacets | undefined, sessions: readonly SessionSummary[], now: Date): string[] {
  const repo = facets?.repos[0]?.repo ?? 'widgets';
  const machine = facets?.machines[0] ?? 'mac';
  const branch = sessions.map((s) => s.branch).find((b): b is string => !!b && b !== 'main') ?? 'feat/x';
  const firstOfMonth = localDay(new Date(now.getFullYear(), now.getMonth(), 1));
  const names = sessionsCopy.search.tokenNames;
  return [`repo:${repo}`, `${names.branch}:${branch}`, `${names.on}:${machine}`, `${names.before}:${firstOfMonth}`];
}

// --- The list's filter ---------------------------------------------------------------------

export type Period = 'week' | 'month' | 'all';

export interface ListFilter {
  kind: SessionKind;
  repo: string | null;
  machine: string | null;
  period: Period;
}

export const DEFAULT_FILTER: ListFilter = { kind: 'interactive', repo: null, machine: null, period: 'all' };

export function isDefaultFilter(filter: ListFilter): boolean {
  return filter.kind === 'interactive' && !filter.repo && !filter.machine && filter.period === 'all';
}

export function listEndpointFilter(filter: ListFilter, now: Date): SessionsFilter {
  const days = filter.period === 'week' ? 7 : filter.period === 'month' ? 30 : null;
  return {
    kind: filter.kind,
    repo: filter.repo,
    machine: filter.machine,
    from: days ? addDays(localDay(now), -(days - 1)) : null,
  };
}

/** The filter the URL carries: `?kind=automation&repo=widgets&machine=coder&period=week`. */
export function filterFromParams(params: URLSearchParams): ListFilter {
  const kind = params.get('kind');
  const period = params.get('period');
  return {
    kind: kind === 'automation' || kind === 'all' ? kind : 'interactive',
    repo: params.get('repo') || null,
    machine: params.get('machine') || null,
    period: period === 'week' || period === 'month' ? period : 'all',
  };
}

export function filterParams(filter: ListFilter): Record<string, string> {
  const params: Record<string, string> = {};
  if (filter.kind !== 'interactive') params.kind = filter.kind;
  if (filter.repo) params.repo = filter.repo;
  if (filter.machine) params.machine = filter.machine;
  if (filter.period !== 'all') params.period = filter.period;
  return params;
}

// --- Recent searches -----------------------------------------------------------------------

const RECENTS_KEY = 'lineup.sessions.recentSearches';
const RECENTS_LIMIT = 8;

export function recentSearches(): string[] {
  try {
    const value: unknown = JSON.parse(window.localStorage.getItem(RECENTS_KEY) ?? '[]');
    return Array.isArray(value) ? value.filter((v): v is string => typeof v === 'string').slice(0, RECENTS_LIMIT) : [];
  } catch {
    return [];
  }
}

export function rememberSearch(text: string): string[] {
  const trimmed = text.trim();
  if (!trimmed) return recentSearches();
  const next = [trimmed, ...recentSearches().filter((r) => fold(r) !== fold(trimmed))].slice(0, RECENTS_LIMIT);
  try {
    window.localStorage.setItem(RECENTS_KEY, JSON.stringify(next));
  } catch {
    // Not remembered on this browser: the search still runs.
  }
  return next;
}

export function clearRecentSearches(): void {
  try {
    window.localStorage.removeItem(RECENTS_KEY);
  } catch {
    // Nothing kept to clear.
  }
}
