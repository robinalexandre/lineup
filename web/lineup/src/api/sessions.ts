/**
 * Sessions (docs/hub-api.md §8.3): the list and its facets, one session's header, outline and
 * sub-agents, its messages by pages, and the full-text search.
 */

import { aboutStore } from '../shared/assistant';
import type { HubClient, HubResponse } from './client';
import type { SessionPR, SessionSummary } from './overview';
import type { Instant, LocalDay, Sources } from './types';

export type { SessionSummary } from './overview';

export type SessionKind = 'interactive' | 'automation' | 'all';
export type SearchScope = 'all' | 'titles' | 'messages';

export interface SessionsPage {
  sessions: SessionSummary[];
  next_cursor: string | null;
  sources: Sources;
}

export interface SessionFacets {
  repos: { repo: string; sessions: number }[];
  machines: string[];
  indexed_since: LocalDay | null;
  sessions: number;
}

export interface OutlineEntry {
  index: number;
  ts: Instant | null;
  text: string;
}

export interface SessionAgent {
  stream: string;
  type: string | null;
  description: string | null;
  launched_at_index: number | null;
  messages: number;
  /** `working`, `done`, `failed` or `stopped`; null or absent on an older hub, read through `agentWorkStatus`. */
  state?: string | null;
  /** The stream of the sub-agent that launched it; null when the session itself did. */
  parent?: string | null;
  started_at?: Instant | null;
  last_at?: Instant | null;
  /** Its latest tool call in words ("Bash: npm test"). */
  activity?: string | null;
}

export type PlanStepStatus = 'pending' | 'in_progress' | 'completed';

export interface PlanStep {
  id: string | null;
  text: string;
  /** What Claude says while on the step ("Running the tests"). */
  active: string | null;
  status: PlanStepStatus;
}

/** Claude's plan in a session (§8.3, feature `sessions_plan`): its to-do list or its tasks. */
export interface SessionPlan {
  source: string;
  steps: PlanStep[];
  done: number;
  in_progress: number;
  total: number;
  /** Sent last by a run's live activity, before the uploader's next batch. */
  live: boolean;
}

export interface SessionDetail {
  session: SessionSummary;
  outline: OutlineEntry[];
  agents: SessionAgent[];
  /** Absent on a hub without `sessions_plan`; read it through `readPlan`. */
  plan?: unknown;
  /** The session's Markdown note (feature `sessions_manage`); absent on an older hub. */
  note?: string;
}

const PLAN_STATUSES: readonly string[] = ['pending', 'in_progress', 'completed'];

/** A plan as the hub sent it, or null: a step without text is skipped, an unknown status is pending. */
export function readPlan(raw: unknown): SessionPlan | null {
  if (!raw || typeof raw !== 'object') return null;
  const value = raw as Record<string, unknown>;
  if (typeof value.source !== 'string' || !Array.isArray(value.steps)) return null;
  const steps: PlanStep[] = [];
  for (const entry of value.steps) {
    if (!entry || typeof entry !== 'object') continue;
    const step = entry as Record<string, unknown>;
    if (typeof step.text !== 'string' || !step.text.trim()) continue;
    steps.push({
      id: typeof step.id === 'string' ? step.id : null,
      text: step.text,
      active: typeof step.active === 'string' && step.active.trim() ? step.active : null,
      status: typeof step.status === 'string' && PLAN_STATUSES.includes(step.status) ? (step.status as PlanStepStatus) : 'pending',
    });
  }
  return {
    source: value.source,
    steps,
    done: steps.filter((step) => step.status === 'completed').length,
    in_progress: steps.filter((step) => step.status === 'in_progress').length,
    total: steps.length,
    live: value.live === true,
  };
}

export interface MessageAgent {
  stream: string;
  type: string | null;
  description: string | null;
}

export interface ToolCall {
  name: string | null;
  label: string | null;
  ok: boolean | null;
  agent: MessageAgent | null;
}

export type MessageRole = 'user' | 'assistant' | 'marker' | (string & {});
export type MessageKind =
  | 'prompt'
  | 'command'
  | 'shell'
  | 'shell_output'
  | 'text'
  | 'tools'
  | 'question'
  | 'plan'
  | 'compact'
  | 'turn'
  | 'away'
  | (string & {});

export interface Message {
  index: number;
  ts: Instant | null;
  role: MessageRole;
  kind: MessageKind;
  text: string | null;
  origin: 'human' | 'system' | 'sdk' | null;
  images: number;
  tools: ToolCall[] | null;
  agent: MessageAgent | null;
  duration_ms: number | null;
  /** A `shell_output`'s exit status 0; null on the other kinds, absent on an older hub. */
  ok?: boolean | null;
  /** A prompt's id for a rewind or a fork (§8.25); null on the other kinds, absent on an older hub. */
  uuid?: string | null;
}

export interface MessagesPage {
  messages: Message[];
  first_index: number | null;
  last_index: number | null;
  total: number;
}

export interface SearchHit {
  index: number;
  stream: string;
  role: MessageRole;
  ts: Instant | null;
  snippet: string;
}

export interface SessionSearchResult {
  session: SessionSummary;
  hits: SearchHit[];
}

export interface SessionSearch {
  q: string;
  total_messages: number;
  total_sessions: number;
  results: SessionSearchResult[];
  next_cursor: string | null;
}

/** The filters of the list and of the search (`from`/`to` are inclusive local days). */
export interface SessionsFilter {
  kind?: SessionKind;
  repo?: string | null;
  machine?: string | null;
  branch?: string | null;
  from?: LocalDay | null;
  to?: LocalDay | null;
  /** `only` lists the archived sessions; the hub leaves them out by default (feature `sessions_manage`). */
  archived?: 'only';
}

/** Messages per transcript page; pages sit on fixed bounds (page k holds k × size … ). */
export const MESSAGE_PAGE_SIZE = 100;
/** The largest page the API gives: what find reads the rest of a stream with. */
export const WHOLE_STREAM_PAGE_SIZE = 500;
export const LIST_PAGE_SIZE = 50;
export const SEARCH_PAGE_SIZE = 20;

const enc = encodeURIComponent;

function filterQuery(filter: SessionsFilter, withBranch: boolean) {
  return {
    kind: filter.kind ?? 'interactive',
    repo: filter.repo ?? undefined,
    machine: filter.machine ?? undefined,
    branch: withBranch ? (filter.branch ?? undefined) : undefined,
    from: filter.from ?? undefined,
    to: filter.to ?? undefined,
    archived: filter.archived,
  };
}

export function listSessions(
  client: HubClient,
  filter: SessionsFilter = {},
  options: { cursor?: string | null; limit?: number; signal?: AbortSignal } = {},
): Promise<HubResponse<SessionsPage>> {
  return client.send<SessionsPage>('/sessions', {
    query: { ...filterQuery(filter, true), limit: options.limit ?? LIST_PAGE_SIZE, cursor: options.cursor ?? undefined },
    signal: options.signal,
  });
}

/** A window of the Claude plan (§8.6): the share used and when it resets. */
export interface UsageWindow {
  kind: 'five_hour' | 'seven_day' | (string & {});
  used_percentage: number;
  resets_at: Instant;
  /** On the overall gauge: the computer it was seen on. */
  machine?: string;
}

export interface MachineUsage {
  machine: string;
  observed_at: Instant;
  source: string | null;
  /** Running windows, tightest first; empty when every one has reset since. */
  windows: UsageWindow[];
  warning: boolean;
  /** The account these windows were read for, when it is not the computer's own (runner 1.23). */
  account?: string;
}

/** `GET /sessions/usage`. */
export interface PlanUsage {
  warn_at: number;
  machines: MachineUsage[];
  overall: { windows: UsageWindow[] } | null;
  warning: boolean;
  /** The Codex plan's windows, the same shape; absent until a computer reported them. */
  codex?: PlanUsage;
}

export function getPlanUsage(client: HubClient, signal?: AbortSignal): Promise<PlanUsage> {
  return client.request<PlanUsage>('/sessions/usage', { signal });
}

/** The hub lets a PR be linked to a session, or unlinked, by hand (§8.8); absent on an older one. */
export function offersManualPrLinks(): boolean {
  const features = aboutStore.get().features;
  return features !== undefined && features.includes('sessions_pr_links_manual');
}

/** The session's PRs as they stand once a link was made or taken away (§8.8). */
export interface SessionPrLinks {
  session_id: string;
  prs: SessionPR[];
  pr: SessionPR | null;
  pr_state: SessionSummary['pr_state'];
}

/** A PR as the hub takes it: `owner/name` and its number, or its id in `GET /dev` (a row's `repo` is a bare name). */
export type PrRef = { repo: string; number: number } | { id: string };

function prLinkPath(sessionId: string, pr: PrRef): string {
  const base = `/sessions/${enc(sessionId)}/pr-links`;
  return 'id' in pr ? `${base}/${enc(pr.id)}` : `${base}/${pr.repo.split('/').map(enc).join('/')}/${pr.number}`;
}

/** Links a PR to a session by hand; the same call again answers the same, so no key. */
export function linkSessionPr(client: HubClient, sessionId: string, pr: PrRef): Promise<SessionPrLinks> {
  return client.request<SessionPrLinks>(prLinkPath(sessionId, pr), { method: 'PUT', idempotencyKey: false });
}

/** Unlinks a PR from a session by hand, one found automatically included. */
export function unlinkSessionPr(client: HubClient, sessionId: string, pr: PrRef): Promise<SessionPrLinks> {
  return client.request<SessionPrLinks>(prLinkPath(sessionId, pr), { method: 'DELETE', idempotencyKey: false });
}

/** The hub keeps a rename, a pin, an archive, a note and a "done means" line per session (§8.3). */
export function offersSessionManage(): boolean {
  const features = aboutStore.get().features;
  return features !== undefined && features.includes('sessions_manage');
}

/** What `PATCH /sessions/{id}` changes; a field left out stays, `null` takes a title, note or line back. */
export interface SessionChanges {
  title?: string | null;
  pinned?: boolean;
  archived?: boolean;
  note?: string | null;
  done_means?: string | null;
}

export function manageSession(client: HubClient, sessionId: string, changes: SessionChanges): Promise<SessionDetail> {
  return client.request<SessionDetail>(`/sessions/${enc(sessionId)}`, { method: 'PATCH', body: changes, idempotencyKey: false });
}

/** Forgets the session on the hub; its transcript on the computer stays. */
export async function deleteSession(client: HubClient, sessionId: string): Promise<void> {
  await client.request<unknown>(`/sessions/${enc(sessionId)}`, { method: 'DELETE', idempotencyKey: false });
}

/** One computer's latest status (`GET /sessions/computers`, §8.9); each figure is null when unknown. */
export interface ComputerStatus {
  machine: string;
  os: string;
  observed_at: Instant;
  battery: { percent: number; charging: boolean; plugged: boolean } | null;
  cpu: { percent: number; cores: number } | null;
  memory: { total: number; available: number } | null;
  disk: { total: number; free: number } | null;
  uptime_seconds: number | null;
  /** The warnings that hold now: 'disk_low', 'battery_low', and any a newer hub adds. */
  warnings: string[];
  /** A session is open on that computer. */
  running: boolean;
  /** The versions the computer reported; absent or null from an older hub or an older client. */
  runner_version?: string | null;
  uploader_version?: string | null;
  /** Which of the computer's clients are older than the hub expects: 'uploader', 'runner'. */
  needs_update?: string[];
  /** Feature `computers_power` (§8.9); absent from an older hub. An unknown state reads as offline. */
  state?: ComputerState | string;
  last_seen_at?: Instant;
  runner_online?: boolean;
  /** Set up in WAKE_DEVICES: the app offers Wake. */
  wake?: boolean;
  /** The computer's own sleep switch; null: no runner, or one older than 1.8. */
  sleep?: 'on' | 'off' | null;
  /** Whether it keeps itself awake while a session runs (its own switch); null: no runner, or one older than 1.10. */
  awake?: 'on' | 'off' | null;
}

export type ComputerState = 'running' | 'asleep' | 'online' | 'offline';

export type SleepState = 'queued' | 'sleeping' | 'refused' | 'failed' | 'expired';

export interface SleepRequest {
  id: string;
  machine: string;
  confirmed: boolean;
  state: SleepState | string;
  detail: string | null;
  created_at: Instant;
  ended_at: Instant | null;
}

export type WakeOutcome = 'awake' | 'sent' | 'silent';

const machinePath = (machine: string) => `/sessions/computers/${encodeURIComponent(machine)}`;

/** `GET /sessions/computers/{machine}` (feature `computers_power`). */
export async function getComputer(client: HubClient, machine: string, signal?: AbortSignal): Promise<ComputerStatus> {
  return (await client.request<{ computer: ComputerStatus }>(machinePath(machine), { signal })).computer;
}

/** Wakes the computer the way the `wake_device` tool does; may take up to 90 seconds. */
export function wakeComputer(
  client: HubClient,
  machine: string,
): Promise<{ machine: string; outcome: WakeOutcome | string; minutes: number }> {
  return client.request(`${machinePath(machine)}/wake`, { method: 'POST', body: {}, idempotencyKey: false, timeoutMs: 120_000 });
}

/** Asks the computer's runner to put it to sleep; answers once the runner said, or still `queued`. */
export async function sleepComputer(client: HubClient, machine: string, confirmed: boolean): Promise<SleepRequest> {
  const answer = await client.request<{ sleep: SleepRequest }>(`${machinePath(machine)}/sleep`, {
    method: 'POST',
    body: { confirmed },
    idempotencyKey: false,
    timeoutMs: 45_000,
  });
  return answer.sleep;
}

/** The computer's latest sleep request, or null. */
export async function getSleep(client: HubClient, machine: string): Promise<SleepRequest | null> {
  return (await client.request<{ sleep: SleepRequest | null }>(`${machinePath(machine)}/sleep`)).sleep;
}

export interface ExpectedVersions {
  uploader: string | null;
  runner: string | null;
}

export interface ComputersAnswer {
  computers: ComputerStatus[];
  expected_versions?: Partial<ExpectedVersions> | null;
}

export function getComputers(client: HubClient, signal?: AbortSignal): Promise<ComputersAnswer> {
  return client.request<ComputersAnswer>('/sessions/computers', { signal });
}

export function getFacets(client: HubClient): Promise<SessionFacets> {
  return client.request<SessionFacets>('/sessions/facets');
}

export function getSession(client: HubClient, id: string, signal?: AbortSignal): Promise<SessionDetail> {
  return client.request<SessionDetail>(`/sessions/${enc(id)}`, { signal });
}

export type MessagesAnchor = { after: number } | { before: number } | { around: number } | null;

export function getMessages(
  client: HubClient,
  id: string,
  options: { stream?: string; anchor?: MessagesAnchor; limit?: number; signal?: AbortSignal } = {},
): Promise<MessagesPage> {
  const anchor = options.anchor ?? null;
  return client.request<MessagesPage>(`/sessions/${enc(id)}/messages`, {
    query: {
      stream: options.stream && options.stream !== 'main' ? options.stream : undefined,
      after: anchor && 'after' in anchor ? anchor.after : undefined,
      before: anchor && 'before' in anchor ? anchor.before : undefined,
      around: anchor && 'around' in anchor ? anchor.around : undefined,
      limit: options.limit ?? MESSAGE_PAGE_SIZE,
    },
    signal: options.signal,
  });
}

/** Page `page` of a stream on its fixed bounds, so each page is the same request every time. */
export function getMessagesPage(
  client: HubClient,
  id: string,
  stream: string,
  page: number,
  signal?: AbortSignal,
): Promise<MessagesPage> {
  const anchor = page <= 0 ? null : { after: page * MESSAGE_PAGE_SIZE - 1 };
  return getMessages(client, id, { stream, anchor, limit: MESSAGE_PAGE_SIZE, signal });
}

export function pageOf(index: number): number {
  return Math.floor(Math.max(0, index) / MESSAGE_PAGE_SIZE);
}

export function searchSessions(
  client: HubClient,
  q: string,
  options: { scope?: SearchScope; filter?: SessionsFilter; cursor?: string | null; limit?: number; signal?: AbortSignal } = {},
): Promise<SessionSearch> {
  return client.request<SessionSearch>('/sessions/search', {
    query: {
      q,
      in: options.scope ?? 'all',
      ...filterQuery(options.filter ?? {}, true),
      limit: options.limit ?? SEARCH_PAGE_SIZE,
      cursor: options.cursor ?? undefined,
    },
    signal: options.signal,
  });
}
