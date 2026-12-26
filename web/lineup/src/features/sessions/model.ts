/**
 * What the Sessions screens show, as pure functions: titles and context lines, the list's tree
 * (computer, repo, worktree or branch), the sub-agents' tree and counts, the
 * resume command, spans and durations, search snippets and query tokens (the native
 * `SessionsCopy`, `SessionDays`, `ResumeCommand`, `SessionSearchQuery`).
 */

import type { Message, MessageRole, SearchScope, SessionAgent, SessionFacets, SessionsFilter, SessionKind, ToolCall } from '../../api/sessions';
import type { WorkStatus } from '../../shared/workStatus';
import type { SessionSummary } from '../../api/overview';
import type { SessionsFreshness } from '../../api/types';
import type { ContextPart } from '../../design/components';
import { agoAge, clock, parseInstant, shortDate } from '../../shared/format';
import { sessionsCopy } from './copy';
import { speakerName } from './remote/model';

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

/**
 * `lineup@hub-app · feat/hub/native-app · mac`; without `place` only where a coder session
 * stands, for a row whose group headers already say the computer, repo and branch.
 */
/** The session's link in the Claude app: an https link on claude.ai, or nothing. The hub
 * checks it too; a link shown to open is checked where it is shown as well. */
export function claudeAppLink(session: Pick<SessionSummary, 'remote_control_url'>): string | null {
  const raw = session.remote_control_url;
  if (typeof raw !== 'string') return null;
  try {
    const url = new URL(raw);
    return url.protocol === 'https:' && url.hostname === 'claude.ai' ? url.toString() : null;
  } catch {
    return null;
  }
}

export function sessionContext(session: SessionSummary, place = true): ContextPart[] {
  const parts: ContextPart[] = [];
  const where = place ? placeOf(session) : null;
  if (where) parts.push({ text: where, mono: true });
  if (place && session.branch) parts.push({ text: session.branch, mono: true });
  if (place) parts.push({ text: session.machine });
  const state = session.state ? sessionsCopy.row.state[session.state] : undefined;
  if (state) parts.push({ text: state });
  return parts;
}

/**
 * Why a terminal session waits for the user ("Attend ton accord · Bash"); null unless its live state (`sessions_live_state`) is needs you.
 */
export function liveWaitLine(session: SessionSummary): string | null {
  const live = session.live;
  if (!live || live.state !== 'needs_you') return null;
  const copy = sessionsCopy.live;
  const why = (live.reason ? copy.reason[live.reason] : undefined) ?? copy.fallback;
  const tool = live.tool?.trim();
  return [why, tool].filter(Boolean).join(' · ');
}

/** Where to answer it, on a line of its own so it is never cut; null when nothing waits. */
export function answerLine(session: SessionSummary): string | null {
  return session.live?.state === 'needs_you' ? sessionsCopy.live.answerOn(session.machine) : null;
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

/** What reopens a session by its id, per agent; the other CLIs take no id Lineup knows. */
const RESUME: Record<string, string | undefined> = {
  claude: 'claude --resume ',
  codex: 'codex resume ',
  gemini: 'gemini --resume ',
  copilot: 'copilot --resume=',
};

/**
 * `claude --resume <id>`, `codex resume <thread>`… (the agent's own id when the hub named the
 * session first), with `cd <folder> &&` before it when the session's folder is known;
 * offered only for a real session id (a UUID), never anything else.
 */
export function resumeCommand(
  id: string,
  cwd?: string | null,
  agent?: string | null,
  nativeId?: string | null,
): string | null {
  const line = RESUME[agent || 'claude'];
  if (!line) return null;
  const target = agent && agent !== 'claude' && nativeId ? nativeId : id;
  if (!UUID.test(target)) return null;
  const resume = line + target.toLowerCase();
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

export function roleLabel(role: MessageRole, inAgent = false, agent?: string | null): string {
  if (role === 'user') return inAgent ? sessionsCopy.transcript.brief : sessionsCopy.transcript.you;
  if (role === 'assistant') return speakerName(agent);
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

// --- Computer › repo › worktree/branch -----------------------------------------------------

export interface BranchNode {
  key: string;
  branch: string | null;
  worktree: string | null;
  /** The most urgent state of its sessions. */
  status: WorkStatus;
  sessions: SessionSummary[];
}

export interface RepoNode {
  key: string;
  repo: string | null;
  branches: BranchNode[];
}

export interface ComputerNode {
  machine: string;
  count: number;
  repos: RepoNode[];
}

const URGENCY: Record<WorkStatus, number> = { needsYou: 0, failed: 0, working: 1, done: 2, idle: 2 };
const MOST_URGENT: readonly WorkStatus[] = ['needsYou', 'failed', 'working', 'done', 'idle'];

function activityOf(session: SessionSummary): number {
  return (parseInstant(session.last_at) ?? parseInstant(session.started_at))?.getTime() ?? 0;
}

export function mostUrgent(statuses: readonly WorkStatus[]): WorkStatus {
  return MOST_URGENT.find((status) => statuses.includes(status)) ?? 'idle';
}

/**
 * The list from top to bottom: what waits for the user, a question before a failure, then the
 * pinned ones, then the rest for the tree. A session is in one of them only; archived ones are
 * all in the tree. `SessionSections` on Apple.
 */
export function splitSessions(
  sessions: readonly SessionSummary[],
  status: (session: SessionSummary) => WorkStatus,
  archived: boolean,
): { waiting: SessionSummary[]; pinned: SessionSummary[]; rest: SessionSummary[] } {
  if (archived) return { waiting: [], pinned: [], rest: [...sessions] };
  const having = (wanted: WorkStatus) => sessions.filter((session) => status(session) === wanted);
  const waiting = [...having('needsYou'), ...having('failed')];
  const others = sessions.filter((session) => !waiting.includes(session));
  return { waiting, pinned: others.filter((session) => session.pinned), rest: others.filter((session) => !session.pinned) };
}

interface Ranked {
  rank: number;
  latest: number;
}

function byUrgency(a: Ranked, b: Ranked): number {
  return a.rank !== b.rank ? a.rank - b.rank : b.latest - a.latest;
}

function ranked<T extends Ranked>(items: readonly T[]): Ranked {
  return { rank: Math.min(...items.map((item) => item.rank)), latest: Math.max(...items.map((item) => item.latest)) };
}

/**
 * The list as a tree: each computer, its repos, then one node per worktree and branch with its
 * sessions, newest first. At every level the group holding the most urgent session comes first
 * (needs you or failed, then working, then the rest), ties by latest activity. `size` counts a
 * session with those shown under it (its workers).
 */
export function groupByPlace(
  sessions: readonly SessionSummary[],
  status: (session: SessionSummary) => WorkStatus,
  size: (session: SessionSummary) => number = () => 1,
): ComputerNode[] {
  type Branch = BranchNode & Ranked;
  type Repo = { key: string; repo: string | null; branches: Map<string, Branch> };
  const computers = new Map<string, Map<string, Repo>>();
  for (const session of sessions) {
    const machine = session.machine || '';
    const repos = computers.get(machine) ?? new Map<string, Repo>();
    computers.set(machine, repos);
    const repoName = session.repo || null;
    const repoKey = `${machine}\u0000${repoName ?? ''}`;
    const repo = repos.get(repoKey) ?? { key: repoKey, repo: repoName, branches: new Map<string, Branch>() };
    repos.set(repoKey, repo);
    const branchName = session.branch || null;
    const worktree = session.worktree || null;
    const branchKey = `${repoKey}\u0000${worktree ?? ''}\u0000${branchName ?? ''}`;
    const state = status(session);
    const node = repo.branches.get(branchKey);
    if (node) {
      node.sessions.push(session);
      if (MOST_URGENT.indexOf(state) < MOST_URGENT.indexOf(node.status)) node.status = state;
      node.rank = Math.min(node.rank, URGENCY[state]);
      node.latest = Math.max(node.latest, activityOf(session));
    } else {
      repo.branches.set(branchKey, {
        key: branchKey,
        branch: branchName,
        worktree,
        status: state,
        sessions: [session],
        rank: URGENCY[state],
        latest: activityOf(session),
      });
    }
  }
  return [...computers.entries()]
    .map(([machine, repos]) => {
      const repoNodes = [...repos.values()].map((repo) => {
        const branches = [...repo.branches.values()].sort(byUrgency);
        for (const branch of branches) branch.sessions.sort((a, b) => activityOf(b) - activityOf(a));
        return { key: repo.key, repo: repo.repo, branches, ...ranked(branches) };
      });
      repoNodes.sort(byUrgency);
      return {
        machine,
        count: repoNodes.flatMap((repo) => repo.branches.flatMap((branch) => branch.sessions)).reduce((sum, session) => sum + size(session), 0),
        ...ranked(repoNodes),
        repos: repoNodes.map(({ key, repo, branches }) => ({
          key,
          repo,
          branches: branches.map(({ key: branchKey, branch, worktree, status: state, sessions: list }) => ({
            key: branchKey,
            branch,
            worktree,
            status: state,
            sessions: list,
          })),
        })),
      };
    })
    .sort(byUrgency)
    .map(({ machine, count, repos }) => ({ machine, count, repos }));
}

// --- Sub-agents ----------------------------------------------------------------------------

/**
 * A sub-agent's state in the shared vocabulary: null when the hub sent none (an older hub, so
 * no glyph), idle for `stopped` and for a state this app does not know.
 */
export function agentWorkStatus(state: unknown): WorkStatus | null {
  if (typeof state !== 'string' || !state) return null;
  if (state === 'working' || state === 'done' || state === 'failed') return state;
  return 'idle';
}

export interface AgentRow {
  agent: SessionAgent;
  depth: number;
}

/**
 * The sub-agents as an indented list, each under the one that launched it. An agent whose
 * `parent` is missing, unknown or part of a loop sits at the root, so an older hub gives a flat list.
 */
export function agentTree(agents: readonly SessionAgent[]): AgentRow[] {
  const streams = new Set(agents.map((agent) => agent.stream));
  const parentOf = (agent: SessionAgent): string | null =>
    typeof agent.parent === 'string' && agent.parent !== agent.stream && streams.has(agent.parent) ? agent.parent : null;
  const children = new Map<string | null, SessionAgent[]>();
  for (const agent of agents) {
    const parent = parentOf(agent);
    children.set(parent, [...(children.get(parent) ?? []), agent]);
  }
  const rows: AgentRow[] = [];
  const seen = new Set<string>();
  const walk = (parent: string | null, depth: number) => {
    for (const agent of children.get(parent) ?? []) {
      if (seen.has(agent.stream)) continue;
      seen.add(agent.stream);
      rows.push({ agent, depth });
      walk(agent.stream, depth + 1);
    }
  };
  walk(null, 0);
  for (const agent of agents) {
    if (seen.has(agent.stream)) continue;
    seen.add(agent.stream);
    rows.push({ agent, depth: 0 });
    walk(agent.stream, 1);
  }
  return rows;
}

export interface AgentsSummary {
  total: number;
  working: number;
  done: number;
  failed: number;
  /** The most active one's state: working, else failed, else done, else idle; null with no state at all. */
  lead: WorkStatus | null;
}

export function agentsSummary(agents: readonly SessionAgent[]): AgentsSummary {
  const states = agents.map((agent) => agentWorkStatus(agent.state));
  const count = (state: WorkStatus) => states.filter((value) => value === state).length;
  const summary = { total: agents.length, working: count('working'), done: count('done'), failed: count('failed') };
  const known = states.some((state) => state !== null);
  const lead: WorkStatus | null = !known ? null : summary.working ? 'working' : summary.failed ? 'failed' : summary.done ? 'done' : 'idle';
  return { ...summary, lead };
}

/** "1 en cours · 2 terminés", or "3 sous-agents" when the hub sent no state. */
export function agentsSummaryLine(summary: AgentsSummary): string {
  const copy = sessionsCopy.agent;
  const parts = [
    summary.working ? copy.working(summary.working) : null,
    summary.failed ? copy.failed(summary.failed) : null,
    summary.done ? copy.done(summary.done) : null,
  ].filter((part): part is string => part !== null);
  return parts.length > 0 ? parts.join(' · ') : copy.count(summary.total);
}

/** A row's "3 sous-agents · 1 en cours"; null for a session without sub-agents. */
export function agentsLine(session: Pick<SessionSummary, 'agents' | 'agents_working'>): string | null {
  const total = typeof session.agents === 'number' ? session.agents : 0;
  if (total <= 0) return null;
  const working = typeof session.agents_working === 'number' ? Math.min(session.agents_working, total) : 0;
  const copy = sessionsCopy.agent;
  return working > 0 ? `${copy.count(total)} · ${copy.working(working)}` : copy.count(total);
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
  /** Only the archived sessions (feature `sessions_manage`). */
  archived?: boolean;
}

export const DEFAULT_FILTER: ListFilter = { kind: 'interactive', repo: null, machine: null, period: 'all' };

export function isDefaultFilter(filter: ListFilter): boolean {
  return filter.kind === 'interactive' && !filter.repo && !filter.machine && filter.period === 'all' && !filter.archived;
}

export function listEndpointFilter(filter: ListFilter, now: Date): SessionsFilter {
  const days = filter.period === 'week' ? 7 : filter.period === 'month' ? 30 : null;
  return {
    kind: filter.kind,
    repo: filter.repo,
    machine: filter.machine,
    from: days ? addDays(localDay(now), -(days - 1)) : null,
    archived: filter.archived ? 'only' : undefined,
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
    ...(params.get('archived') === '1' ? { archived: true } : {}),
  };
}

export function filterParams(filter: ListFilter): Record<string, string> {
  const params: Record<string, string> = {};
  if (filter.kind !== 'interactive') params.kind = filter.kind;
  if (filter.repo) params.repo = filter.repo;
  if (filter.machine) params.machine = filter.machine;
  if (filter.period !== 'all') params.period = filter.period;
  if (filter.archived) params.archived = '1';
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
