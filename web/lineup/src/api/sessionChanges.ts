/**
 * A session's changes in its folder, and the user's notes on them (docs/hub-api.md §8.11,
 * feature `sessions_changes`): what the session committed since its base and what it has not
 * committed yet, read on its computer by its runner, in the PR files' shape (§7.1). The notes
 * follow the PR review notes' rules (§7.6); "Send notes…" drafts one message, which goes to the
 * session through `POST /sessions/remote/send` only on the user's tap.
 */

import { queryOptions } from '@tanstack/react-query';
import { aboutStore } from '../shared/assistant';
import type { ChangedFile } from './dev';
import { isHubError } from './errors';
import type { HubClient } from './client';
import { readNote, type NoteSide, type PrNote } from './prNotes';
import { readChangedFile } from './sessionsRemote';

export type ChangeListName = 'committed' | 'uncommitted';
export type RunnerState = 'ready' | 'needs_update' | 'offline' | 'none';
export type ChangeRequestState = 'queued' | 'sent' | 'done' | 'failed' | 'expired';

export interface ChangeImage {
  type: string;
  /** base64, without the `data:` prefix. */
  before: string | null;
  after: string | null;
}

export interface ChangeFile extends ChangedFile {
  image: ChangeImage | null;
}

export interface ChangeList {
  additions: number;
  deletions: number;
  changed_files: number;
  truncated: boolean;
  files: ChangeFile[];
}

export interface Changes {
  /** A digest of the rest: a note names the changes it was written on. */
  id: string;
  base: string | null;
  /** `start`: since the worktree was made; another value is the branch it counts from. */
  base_ref: string | null;
  head: string;
  branch: string | null;
  reported_at: string | null;
  committed: ChangeList;
  uncommitted: ChangeList;
}

export interface ChangeRequest {
  id: string;
  state: ChangeRequestState;
  detail: string | null;
  created_at: string | null;
}

export interface ChangeNote extends PrNote {
  list: ChangeListName;
}

export interface SessionChanges {
  changes: Changes | null;
  request: ChangeRequest | null;
  runner: RunnerState;
  notes: ChangeNote[];
  unresolved: number;
}

export interface NewChangeNote {
  list: ChangeListName;
  path: string;
  side: NoteSide;
  start_line: number;
  end_line: number;
  /** The `Changes.id` the user read. */
  changes: string;
  text: string;
}

export interface ChangeNotesDraft {
  session_id: string;
  text: string;
  notes: string[];
  can_send: boolean;
  refusal: string | null;
}

type Raw = Record<string, unknown>;
const obj = (value: unknown): Raw => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Raw) : {});
const str = (value: unknown): string | null => (typeof value === 'string' ? value : null);
const num = (value: unknown): number => (typeof value === 'number' && Number.isFinite(value) ? value : 0);
const enc = encodeURIComponent;

const RUNNERS: readonly RunnerState[] = ['ready', 'needs_update', 'offline', 'none'];
const REQUEST_STATES: readonly ChangeRequestState[] = ['queued', 'sent', 'done', 'failed', 'expired'];

function readImage(raw: unknown): ChangeImage | null {
  const r = obj(raw);
  const type = str(r.type);
  if (!type || !type.startsWith('image/')) return null;
  const before = str(r.before);
  const after = str(r.after);
  if (before === null && after === null) return null;
  return { type, before, after };
}

function readFile(raw: unknown): ChangeFile | null {
  const file = readChangedFile(raw);
  return file ? { ...file, image: readImage(obj(raw).image) } : null;
}

export function readChangeList(raw: unknown): ChangeList {
  const r = obj(raw);
  const files = (Array.isArray(r.files) ? r.files : []).map(readFile).filter((f): f is ChangeFile => f !== null);
  return {
    additions: num(r.additions),
    deletions: num(r.deletions),
    changed_files: Math.max(num(r.changed_files), files.length),
    truncated: r.truncated === true,
    files,
  };
}

export function readChanges(raw: unknown): Changes | null {
  const r = obj(raw);
  const id = str(r.id);
  if (!id) return null;
  return {
    id,
    base: str(r.base),
    base_ref: str(r.base_ref),
    head: str(r.head) ?? '',
    branch: str(r.branch),
    reported_at: str(r.reported_at),
    committed: readChangeList(r.committed),
    uncommitted: readChangeList(r.uncommitted),
  };
}

function readRequest(raw: unknown): ChangeRequest | null {
  const r = obj(raw);
  const id = str(r.id);
  if (!id) return null;
  const state = REQUEST_STATES.find((s) => s === r.state) ?? 'queued';
  return { id, state, detail: str(r.detail), created_at: str(r.created_at) };
}

export function readChangeNote(raw: unknown): ChangeNote | null {
  const note = readNote(raw);
  if (!note) return null;
  return { ...note, list: obj(raw).list === 'committed' ? 'committed' : 'uncommitted' };
}

export function readSessionChanges(raw: unknown): SessionChanges {
  const r = obj(raw);
  const notes = (Array.isArray(r.notes) ? r.notes : []).map(readChangeNote).filter((n): n is ChangeNote => n !== null);
  return {
    changes: readChanges(r.changes),
    request: readRequest(r.request),
    runner: RUNNERS.find((s) => s === r.runner) ?? 'none',
    notes,
    unresolved: notes.filter((n) => !n.resolved).length,
  };
}

/** The server reads a session's changes: only when `/about` lists it (an older one answers 404). */
export function offersSessionChanges(): boolean {
  return aboutStore.get().features?.includes('sessions_changes') === true;
}

export const changesKey =(sessionId: string) => ['sessions', 'changes', sessionId] as const;

/** The session's changes, or null where the server has none of these routes (`404`). */
export async function getSessionChanges(client: HubClient, sessionId: string, signal?: AbortSignal): Promise<SessionChanges | null> {
  try {
    return readSessionChanges(await client.request<unknown>(`/sessions/${enc(sessionId)}/changes`, { signal }));
  } catch (error) {
    if (isHubError(error, 'not_found')) return null;
    throw error;
  }
}

export function sessionChangesQuery(client: HubClient, sessionId: string) {
  return queryOptions({
    queryKey: changesKey(sessionId),
    queryFn: ({ signal }) => getSessionChanges(client, sessionId, signal),
    staleTime: 15_000,
    refetchOnWindowFocus: true,
  });
}

/** Asks the runner to read the folder again; answers once it did or `wait` seconds ran out. */
export async function refreshSessionChanges(client: HubClient, sessionId: string, wait = 20): Promise<SessionChanges> {
  return readSessionChanges(
    await client.request<unknown>(`/sessions/${enc(sessionId)}/changes/refresh`, {
      method: 'POST',
      body: { wait },
      idempotencyKey: false,
    }),
  );
}

const notesPath = (sessionId: string) => `/sessions/${enc(sessionId)}/changes/notes`;

function noteOf(answer: unknown): ChangeNote {
  const note = readChangeNote(obj(answer).note);
  if (!note) throw new Error('The hub answered without the note.');
  return note;
}

export async function addChangeNote(client: HubClient, sessionId: string, note: NewChangeNote, key: string): Promise<ChangeNote> {
  return noteOf(await client.request<unknown>(notesPath(sessionId), { method: 'POST', body: note, idempotencyKey: key }));
}

export async function updateChangeNote(
  client: HubClient,
  sessionId: string,
  noteId: string,
  change: { text?: string; resolved?: boolean },
): Promise<ChangeNote> {
  return noteOf(
    await client.request<unknown>(`${notesPath(sessionId)}/${enc(noteId)}`, { method: 'PUT', body: change, idempotencyKey: false }),
  );
}

export async function deleteChangeNote(client: HubClient, sessionId: string, noteId: string): Promise<void> {
  await client.request<void>(`${notesPath(sessionId)}/${enc(noteId)}`, { method: 'DELETE', idempotencyKey: false });
}

export async function draftChangeNotes(client: HubClient, sessionId: string): Promise<ChangeNotesDraft> {
  const r = obj(await client.request<unknown>(`${notesPath(sessionId)}/draft`, { method: 'POST', idempotencyKey: false }));
  return {
    session_id: str(r.session_id) ?? sessionId,
    text: str(r.text) ?? '',
    notes: (Array.isArray(r.notes) ? r.notes : []).filter((id): id is string => typeof id === 'string'),
    can_send: r.can_send === true,
    refusal: str(r.refusal),
  };
}

export async function markChangeNotesSent(client: HubClient, sessionId: string, ids: string[]): Promise<void> {
  await client.request<unknown>(`${notesPath(sessionId)}/sent`, { method: 'POST', body: { ids }, idempotencyKey: false });
}
