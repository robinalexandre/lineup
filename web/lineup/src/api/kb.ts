/** The knowledge base behind Savoir (docs/hub-api.md §14). */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient, HubResponse } from './client';
import type { Instant, LocalDay, Scope, Space, SourceFreshness } from './types';

export type KBRoot = 'knowledge' | 'memory' | 'assistant' | 'memory-repos' | 'memory-folders' | '';
export type KBTrust = 'user' | 'agent' | 'third-party';
export type KBPoint = [number, number, number];

export type KBMediaKind = 'image' | 'video';

/** One picture or video of a fiche (§14.7); `n` names it in its path. */
export interface KBMedia {
  n: number;
  kind: KBMediaKind;
  mime: string;
  bytes: number;
  rev: string;
  name: string;
}

export interface KBNode {
  id: string;
  title: string;
  type: string;
  space: Space;
  trust: KBTrust;
  root: KBRoot;
  folder: string;
  project: string;
  topics: string[];
  created: LocalDay | null;
  valid_until: LocalDay | null;
  expired: boolean;
  chars: number;
  rev: string;
  degree: number;
  weight: number;
  cluster: string | null;
  /** Null while the layout is building. */
  pos: KBPoint | null;
  /** The kinds of media the fiche holds; missing on a server older than them. */
  media?: KBMediaKind[];
}

export interface KBCluster {
  id: string;
  label: string;
  topics: string[];
  size: number;
  centroid: KBPoint;
  radius: number;
  spaces?: Partial<Record<Space, number>>;
}

export interface KBGraph {
  rev: string;
  layout: { method: string; version: number; status: 'ready' | 'building' | string; computed_at: Instant | null };
  nodes: KBNode[];
  /** Index pairs `[from, to]` into `nodes`. */
  links: [number, number][];
  /** `[a, b, score]`, each pair once. */
  similar: [number, number, number][];
  clusters: KBCluster[];
  facets: {
    types: Record<string, number>;
    spaces: Partial<Record<Space, number>>;
    folders: { root: KBRoot; folder: string; project: string; notes: number }[];
    topics: { topic: string; notes: number }[];
  };
  counts: { notes: number; links: number; similar: number; dangling: number; skipped: number };
}

export interface KBGraphResponse {
  graph: KBGraph;
  sources?: { kb?: SourceFreshness & { notes?: number } };
}

export interface NoteRef {
  id: string;
  title: string;
  type: string;
  space: Space;
  expired: boolean;
}

export interface KBNote {
  id: string;
  title: string;
  type: string;
  space: Space;
  trust: KBTrust;
  source: string | null;
  root: KBRoot;
  folder: string;
  project: string;
  topics: string[];
  created: LocalDay | null;
  valid_from: LocalDay | null;
  valid_until: LocalDay | null;
  expired: boolean;
  rev: string;
  body: string;
  truncated: boolean;
  /** Missing on a server older than the pictures of fiches. */
  media?: KBMedia[];
}

export interface KBNoteDetail {
  note: KBNote;
  links: { out: NoteRef[]; in: NoteRef[]; missing: string[] };
  similar: { note: NoteRef; score: number }[];
  same_topic: { topic: string; notes: NoteRef[] }[];
}

export interface KBSearchHit extends NoteRef {
  score: number;
  /** Matches between `«` and `»`, or plain text. */
  snippet: string;
  media?: KBMediaKind[];
}

export interface KBSearchResults {
  q: string;
  hits: KBSearchHit[];
}

/** The app asks for every space and filters on the device, so the map never reloads (§14.3). */
export function getGraph(client: HubClient): Promise<HubResponse<KBGraphResponse>> {
  return client.send<KBGraphResponse>('/kb/graph', { query: { space: 'all' } });
}

export function graphQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['kb', 'graph'] as const,
    queryFn: () => getGraph(client),
    staleTime: 60_000,
    refetchInterval: 5 * 60_000,
  });
}

export function getNote(client: HubClient, id: string): Promise<KBNoteDetail> {
  return client.request<KBNoteDetail>(`/kb/notes/${encodeURIComponent(id)}`);
}

export function noteQuery(client: HubClient, id: string, rev: string | undefined) {
  return queryOptions({
    // The node's rev in the graph: a new rev asks again, an unchanged one reuses the copy.
    queryKey: ['kb', 'note', id, rev ?? ''] as const,
    queryFn: () => getNote(client, id),
    staleTime: Infinity,
    gcTime: 30 * 60_000,
  });
}

/** The fiche's pictures and videos this app can show; a kind it does not know is left out. */
export function mediaOf(note: Pick<KBNote, 'media'> | undefined): KBMedia[] {
  return Array.isArray(note?.media) ? note.media.filter((item) => item.kind === 'image' || item.kind === 'video') : [];
}

/** A picture or video as an API path. Its rev is in it, so a file replaced is asked again. */
export function noteMediaPath(id: string, item: KBMedia): string {
  return `/kb/notes/${encodeURIComponent(id)}/media/${item.n}?v=${encodeURIComponent(item.rev)}`;
}

export interface SearchParams {
  q: string;
  space: Scope;
  expired: boolean;
  limit?: number;
}

export type NotesChoice = 'auto' | 'server' | 'computer';

/** A computer that sends its coding sessions, and who writes the notes they teach (§14.8). */
export interface NotesComputer {
  machine: string;
  writer: 'server' | 'computer';
  choice: NotesChoice;
}

/** The server's own notes from the coding sessions, and where they stand. */
export interface SessionNotes {
  state: 'on' | 'off' | 'no_sessions' | 'not_ready' | string;
  at: string;
  last_day: LocalDay | null;
  error: string | null;
  days: { day: LocalDay; sessions: number; created: number; completed: number }[];
  professional: { include: boolean; left_out: number };
  computers: NotesComputer[];
  /** Absent from an older hub, which has neither limits to set nor runs to ask for. */
  limits?: { calls?: NotesLimit<number>; days_back?: NotesLimit<number>; at?: NotesLimit<string> };
  running?: boolean;
}

export interface NotesLimit<T> {
  value: T;
  default: T;
  min: T;
  max: T;
}

/** A limit left out keeps its value; null goes back to the server's default. */
export interface NotesChange {
  computers?: Record<string, NotesChoice>;
  professional?: boolean;
  limits?: { calls?: number | null; days_back?: number | null; at?: string | null };
}

export const sessionNotesKey = ['kb', 'session-notes'] as const;
const RUNNING_POLL_MS = 3_000;

export function sessionNotesQuery(client: HubClient) {
  return queryOptions({
    queryKey: sessionNotesKey,
    queryFn: () => client.request<SessionNotes>('/kb/session-notes'),
    staleTime: 60_000,
    retry: false,
    refetchInterval: (query) => (query.state.data?.running ? RUNNING_POLL_MS : false),
  });
}

export function chooseSessionNotes(client: HubClient, body: NotesChange): Promise<SessionNotes> {
  return client.request<SessionNotes>('/kb/session-notes', { method: 'PUT', body });
}

/** Asks for a run now; the answer says it is running, not how it went. */
export function runSessionNotes(client: HubClient): Promise<SessionNotes> {
  return client.request<SessionNotes>('/kb/session-notes/run', { method: 'POST' });
}

/** Notes on one subject brought together (§14.9): the note that stayed, and the titles of all it was made of. */
export interface NoteMerge {
  id: string;
  at: string;
  name: string;
  title: string;
  notes: string[];
}

export const noteMergesKey = ['kb', 'merges'] as const;

export function noteMergesQuery(client: HubClient) {
  return queryOptions({
    queryKey: noteMergesKey,
    queryFn: () => client.request<{ merges: NoteMerge[] }>('/kb/merges'),
    staleTime: 60_000,
    retry: false,
  });
}

/** Puts the notes back as they were. `409 changed` when the merged note was changed since. */
export function undoNoteMerge(client: HubClient, id: string): Promise<{ merges: NoteMerge[] }> {
  return client.request<{ merges: NoteMerge[] }>(`/kb/merges/${encodeURIComponent(id)}/undo`, { method: 'POST' });
}

/** Never cached by the app (§14.5). */
export function searchKnowledge(client: HubClient, params: SearchParams, signal?: AbortSignal): Promise<KBSearchResults> {
  return client.request<KBSearchResults>('/kb/search', {
    query: { q: params.q.slice(0, 200), space: params.space, expired: params.expired ? 1 : 0, limit: params.limit ?? 12 },
    etag: false,
    signal,
  });
}
