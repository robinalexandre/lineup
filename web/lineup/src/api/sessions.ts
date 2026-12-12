/**
 * Sessions (docs/hub-api.md §8.3): the list and its facets, one session's header, outline and
 * sub-agents, its messages by pages, and the full-text search.
 */

import type { HubClient, HubResponse } from './client';
import type { SessionSummary } from './overview';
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
}

export interface SessionDetail {
  session: SessionSummary;
  outline: OutlineEntry[];
  agents: SessionAgent[];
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
}

/** `GET /sessions/usage`. */
export interface PlanUsage {
  warn_at: number;
  machines: MachineUsage[];
  overall: { windows: UsageWindow[] } | null;
  warning: boolean;
}

export function getPlanUsage(client: HubClient, signal?: AbortSignal): Promise<PlanUsage> {
  return client.request<PlanUsage>('/sessions/usage', { signal });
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
