/** `GET /overview` (docs/hub-api.md §5): what Aujourd'hui and the sidebar counts need. */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient, HubResponse } from './client';
import type { WorkoutSchedule } from './guides';
import type { Host, Instant, LocalDay, LocalMoment, Scope, Sources, Space } from './types';

export type AttentionKind =
  | 'pr'
  | 'review'
  | 'build'
  | 'issue'
  | 'reminder'
  | 'handoff'
  | 'task'
  // With "Needs you" (§5.1): a session's prompt, a deployment waiting for a review.
  | 'prompt'
  | 'deployment'
  // A chat channel that needs the user (WhatsApp stuck or unlinked), with "Needs you".
  | 'channel'
  // With "Needs you": a connected tool asks to send a message (§39).
  | 'tool'
  // With the live state (`live=1`): a terminal session that waits for the user, answered there.
  | 'terminal';
export type Tone = 'attention' | 'pending' | 'ok' | 'quiet';

/**
 * `reason` values the server emits today; an unknown one renders with no phrase, so a newer
 * server never breaks the row.
 */
export type AttentionReason =
  | 'conflict_fix'
  | 'ci_requeue'
  | 'ci_fix'
  | 'changes_from_us'
  | 'unread_comment'
  | 'run_failed'
  | 'review_requested'
  | 'due'
  | 'needs_you'
  | 'failed'
  | 'open_elsewhere'
  | 'running'
  | 'voted'
  | 'ci_green'
  | 'commented'
  | 'run_done'
  | 'merged'
  | 'closed'
  | 'updated'
  | 'estimated'
  | 'merge'
  | 'prompt'
  | 'question'
  | 'plan'
  | 'deploy_waiting'
  | 'channel_stuck'
  | 'channel_relink'
  | 'channel_failed'
  | 'tool_request'
  | (string & {});

export interface AttentionItem {
  kind: AttentionKind | (string & {});
  id: string;
  space: Space;
  title: string;
  ref: string | null;
  reason: AttentionReason;
  severity: number;
  tone: Tone;
  host: Host | null;
  at: Instant | null;
  unread: boolean;
  // Absent on an older server (§5, §5.1).
  repo?: string | null;
  machine?: string | null;
  /** Waits for the user's answer: it leaves once answered, never dismissed. */
  needs_answer?: boolean;
  /** In `attention`: what the row says now, whether it was opened at that, on any device. */
  version?: string;
  seen?: boolean;
  /** Its repository or computer is muted: no push, still here. */
  muted?: boolean;
  /** A prompt's session, or a terminal session's. */
  session_id?: string;
  /** A deployment's run on GitHub. */
  url?: string;
  /** A terminal row: shown to inform, never answered here (`answer_in: "terminal"`). */
  informational?: boolean;
  answer_in?: 'terminal' | (string & {});
  /** A terminal row: the tool Claude asks about, when it names one. */
  tool?: string | null;
  /** A channel row: the chat channel (`whatsapp`) and the server's restarts of it in 24 hours. */
  channel?: string;
  restarts?: number;
}

/** Whether a row is a terminal session waiting there: read here, answered in the terminal. */
export function isTerminalRow(item: Pick<AttentionItem, 'kind' | 'answer_in'>): boolean {
  return item.kind === 'terminal' || item.answer_in === 'terminal';
}

/** A reminder as `/reminders` and the overview's `today.reminders_later` give it (§6.1). */
export interface Reminder {
  id: string;
  rev: string;
  space: Space;
  state: string;
  title: string;
  on: LocalMoment | null;
  until: LocalDay | null;
  every: string | null;
  times: string[] | null;
  next: LocalMoment | null;
  done: string | null;
  closed: string | null;
  group: string | null;
  where: string | null;
  machine: string | null;
  editable: boolean;
  details: string;
}

/** An assistant's task (§6.3). */
export interface AssistantTask {
  id: string;
  rev: string;
  space: Space;
  agent: string;
  state: string;
  title: string;
  on: LocalMoment | null;
  until: LocalDay | null;
  every: string | null;
  times: string[] | null;
  next: LocalMoment | null;
  done: string | null;
  digest: boolean;
  digest_of: number | null;
  folded_into: string | null;
  closed: string | null;
  details: string;
}

export interface MealsToday {
  date: LocalDay;
  meals: number;
  protein_g: number;
  kcal: number;
  targets: { protein_g: [number, number]; kcal: [number, number] };
  /** As in `GET /meals`; absent from an older server. */
  targets_set?: string[];
}

export interface LastWorkout {
  log_id: string;
  day: LocalDay | null;
  guide_title: string;
  session: string;
}

/** A session as the list and the overview give it (§8.3). */
export interface SessionSummary {
  id: string;
  space: Space;
  kind: string;
  machine: string;
  repo: string | null;
  worktree: string | null;
  branch: string | null;
  /** The session's folder on its computer (feature `sessions_quick_commands`); null or absent on an older hub. */
  cwd?: string | null;
  title: string | null;
  last_prompt: string | null;
  /** The start of Claude's latest reply (§8.3, feature `sessions_last_reply`); absent on an older hub. */
  last_reply?: string | null;
  entrypoint: string | null;
  version: string | null;
  started_at: Instant | null;
  last_at: Instant | null;
  messages: number;
  prompts: number;
  prs: SessionPR[];
  /** The latest of `prs`, the one the session is named after; absent on an older server. */
  pr?: SessionPR | null;
  /** `open` while one of its PRs is open, `done` once all are merged or closed. */
  pr_state?: 'open' | 'done' | null;
  open: boolean;
  /** Where the session stands, as its computer reports it (a coder); null otherwise. */
  state?: SessionState | null;
  /**
   * What a terminal session's hooks said last (`sessions_live_state`): null when nothing fresh,
   * absent on an older hub. A state or reason this app does not know is ignored.
   */
  live?: SessionLive | null;
  agents: number;
  /** How many of its sub-agents still work; absent on an older hub. */
  agents_working?: number | null;
  /** Tokens, estimated cost and edited lines (§8.3); null or absent when not counted. */
  usage?: SessionUsage | null;
  /** The coding agent (`sessions_agents`): `claude` or `codex`; absent on an older hub (Claude Code). */
  agent?: string | null;
  /** The agent's own id when the hub named the session first (`codex resume <native_id>`). */
  native_id?: string | null;
  /** Where the session opens in the Claude app, once its runner opened it under Remote Control;
   * absent on an older hub. */
  remote_control_url?: string | null;
  /** Kept on the hub (feature `sessions_manage`); absent on an older one. */
  pinned?: boolean;
  archived?: boolean;
  /** What the user said done means for this piece of work, given to the agent with the first message. */
  done_means?: string | null;
  /** What the session says of itself (`sessions_status`): one line of text and a phase (todo,
   * in_progress, in_review, done). Written by the agent: shown as text only. Absent on an older hub. */
  status_line?: string | null;
  phase?: string | null;
  status_at?: string | null;
  has_note?: boolean;
  /** The issue or pull request the session was started from (`sessions_from_issue`); its pull
   * request, once one is opened on its branch, is in `prs`. Absent on an older hub. */
  source?: SessionSource | null;
  /** The session that started this one as a worker, and how many workers it started itself
   * (`sessions_workers`, §8.24); null for neither, absent on an older hub. */
  worker_of?: { id: string; title: string | null; state: string } | null;
  workers?: { running: number; total: number } | null;
}

export interface SessionSource {
  kind: 'issue' | 'pr';
  number: number;
  url: string;
  title: string;
  host?: 'github' | 'gitlab';
  head?: string;
  /** A pull request whose head may come from a fork: no setup, asks before every action. */
  fork?: boolean;
}

/** A session's tokens and lines, counted by its computer; the cost is an estimate at list price. */
export interface SessionUsage {
  input_tokens: number;
  output_tokens: number;
  cache_read_tokens: number;
  cache_write_tokens: number;
  /** Null when no model of the session has a price. */
  cost_usd: number | null;
  estimated: boolean;
  /** Some tokens are of a model without a price. */
  unpriced: boolean;
  /** Part of the session was sent before its computer counted. */
  partial: boolean;
  models: string[];
  lines_added: number;
  lines_removed: number;
  /** The session's estimated share of each plan window; null or absent when no reading covers it. */
  quota?: Partial<Record<'five_hour' | 'seven_day', QuotaShare>> | null;
  /** The prompt of the session's last response and the context window it counts against. */
  context?: { tokens: number; window: number } | null;
}

/** Percentage points of one plan window, split from its rises by price-weighted tokens. */
export interface QuotaShare {
  share: number;
  /** Some of the session's responses no reading covers. */
  partial: boolean;
}

export type SessionState = 'running' | 'waiting' | 'silent' | 'cut';

export type LiveState = 'working' | 'needs_you' | 'done' | 'failed';
/** Why a terminal session needs the user. */
export type LiveReason = 'permission' | 'question' | 'plan' | 'auth' | 'input';

export interface SessionLive {
  state: LiveState | (string & {});
  reason: LiveReason | (string & {}) | null;
  tool: string | null;
  at: Instant;
  since: Instant;
}

/** A PR a session works on (§8.3); `id`, `status` and `title` only from a newer server. */
export interface SessionPR {
  repo: string;
  number: number;
  url: string;
  id?: string | null;
  status?: 'open' | 'merged' | 'closed' | null;
  title?: string | null;
  /** Linked by hand (§8.8). */
  manual?: boolean;
}

export interface Overview {
  space: Scope;
  generated_at: Instant;
  counts: {
    attention: number;
    pro_attention: number;
    perso_attention: number;
    /** The rows of `attention` not opened yet (§5.1); absent on an older server. */
    unseen?: number;
    pro_unseen?: number;
    perso_unseen?: number;
  };
  attention: AttentionItem[];
  running: AttentionItem[];
  news: AttentionItem[];
  since_yesterday: AttentionItem[];
  ready: AttentionItem[];
  today: {
    reminders_later: Reminder[];
    tasks: AssistantTask[];
    meals: MealsToday | null;
    last_workout: LastWorkout | null;
    /**
     * The planned sessions; absent on an older server, where the next session is always offered.
     * Null without guides or outside Perso.
     */
    workout_schedule?: WorkoutSchedule | null;
  };
  recent_sessions: SessionSummary[];
  sources: Sources;
}

export function getOverview(
  client: HubClient,
  scope: Scope = 'all',
  needsYou = false,
  live = false,
): Promise<HubResponse<Overview>> {
  const query: Record<string, string> = { space: scope };
  if (needsYou) query.needs_you = '1';
  // The terminal sessions waiting there join "Needs you" only with it (§5.1, `live=1`).
  if (needsYou && live) query.live = '1';
  return client.send<Overview>('/overview', { query });
}

/**
 * The overview of every space, fetched once: the scope filters it on the client, so the
 * picker switches at once and the sidebar counts both spaces. `needsYou` asks for the whole
 * "Needs you" (§5.1), only from a hub that lists it; `live` adds the terminal sessions waiting
 * there, only from a hub that lists `sessions_live_state`.
 */
export function overviewQuery(client: HubClient, needsYou = false, live = false) {
  const terminal = needsYou && live;
  return queryOptions({
    queryKey: ['overview', { needsYou, live: terminal }] as const,
    queryFn: () => getOverview(client, 'all', needsYou, terminal),
    staleTime: 30_000,
    refetchInterval: 60_000,
  });
}
