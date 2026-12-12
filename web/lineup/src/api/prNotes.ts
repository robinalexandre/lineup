/**
 * Review notes pinned on a GitHub PR's files (docs/hub-api.md §7.6, feature `dev_pr_notes`): the
 * user's own notes on lines of `GET /dev/prs/{id}/files`, kept on the hub per PR so every device
 * shows them. The unresolved ones go to the PR's session as one message through
 * `POST /sessions/remote/draft` (topic `notes`), only on the user's tap.
 */

import { queryOptions } from '@tanstack/react-query';
import { aboutStore } from '../shared/assistant';
import type { HubClient } from './client';

export type NoteSide = 'RIGHT' | 'LEFT';

export interface PrNote {
  id: string;
  path: string;
  side: NoteSide;
  start_line: number;
  end_line: number;
  text: string;
  /** The lines it was written on, with their marks, as they were then. */
  code: string[];
  /** The head commit it was written at. */
  head: string;
  outdated: boolean;
  resolved: boolean;
  resolved_at: string | null;
  sent_at: string | null;
  sent_count: number;
  created_at: string;
  updated_at: string;
  /** Client only: written here and not yet confirmed by the hub. */
  pending?: boolean;
}

export interface PrNotes {
  notes: PrNote[];
  /** The head the notes were placed at; null when the files could not be read. */
  head: string | null;
  unresolved: number;
}

export interface NewNote {
  path: string;
  side: NoteSide;
  start_line: number;
  end_line: number;
  head: string;
  text: string;
}

/** A note covers at most this many lines (§7.6). */
export const NOTE_LINES = 40;
export const NOTE_CHARS = 2000;

/** The server keeps review notes on a GitHub PR's files. */
export function offersPrNotes(): boolean {
  const features = aboutStore.get().features;
  return features !== undefined && features.includes('dev_pr_files') && features.includes('dev_pr_notes');
}

const enc = encodeURIComponent;
const str = (value: unknown, fallback = ''): string => (typeof value === 'string' ? value : fallback);
const num = (value: unknown, fallback = 0): number => (typeof value === 'number' && Number.isFinite(value) ? value : fallback);
const instant = (value: unknown): string | null => (typeof value === 'string' ? value : null);

/** One note as the server sent it, unknown fields skipped and odd values given a fallback. */
export function readNote(raw: unknown): PrNote | null {
  if (typeof raw !== 'object' || raw === null) return null;
  const r = raw as Record<string, unknown>;
  if (typeof r.id !== 'string' || typeof r.path !== 'string') return null;
  const start = num(r.start_line, 1);
  return {
    id: r.id,
    path: r.path,
    side: r.side === 'LEFT' ? 'LEFT' : 'RIGHT',
    start_line: start,
    end_line: Math.max(start, num(r.end_line, start)),
    text: str(r.text),
    code: Array.isArray(r.code) ? r.code.filter((line): line is string => typeof line === 'string') : [],
    head: str(r.head),
    outdated: r.outdated === true,
    resolved: r.resolved === true,
    resolved_at: instant(r.resolved_at),
    sent_at: instant(r.sent_at),
    sent_count: num(r.sent_count),
    created_at: str(r.created_at),
    updated_at: str(r.updated_at),
  };
}

export function readNotes(raw: unknown): PrNotes {
  const r = (typeof raw === 'object' && raw !== null ? raw : {}) as Record<string, unknown>;
  const notes = (Array.isArray(r.notes) ? r.notes : []).map(readNote).filter((n): n is PrNote => n !== null);
  return { notes, head: typeof r.head === 'string' ? r.head : null, unresolved: notes.filter((n) => !n.resolved).length };
}

export const notesKey = (prId: string) => ['dev', 'notes', prId] as const;

export function prNotesQuery(client: HubClient, prId: string) {
  return queryOptions({
    queryKey: notesKey(prId),
    queryFn: async () => readNotes(await client.request<unknown>(`/dev/prs/${enc(prId)}/notes`)),
    staleTime: 15_000,
    refetchOnWindowFocus: true,
    refetchInterval: 60_000,
  });
}

export async function addNote(client: HubClient, prId: string, note: NewNote, key: string): Promise<PrNote> {
  const answer = await client.request<{ note: unknown }>(`/dev/prs/${enc(prId)}/notes`, {
    method: 'POST',
    body: note,
    idempotencyKey: key,
  });
  const read = readNote(answer.note);
  if (!read) throw new Error('The hub answered without the note.');
  return read;
}

export async function updateNote(
  client: HubClient,
  prId: string,
  noteId: string,
  change: { text?: string; resolved?: boolean },
): Promise<PrNote> {
  const answer = await client.request<{ note: unknown }>(`/dev/prs/${enc(prId)}/notes/${enc(noteId)}`, {
    method: 'PUT',
    body: change,
    idempotencyKey: false,
  });
  const read = readNote(answer.note);
  if (!read) throw new Error('The hub answered without the note.');
  return read;
}

export async function deleteNote(client: HubClient, prId: string, noteId: string): Promise<void> {
  await client.request<void>(`/dev/prs/${enc(prId)}/notes/${enc(noteId)}`, { method: 'DELETE', idempotencyKey: false });
}

export async function markNotesSent(client: HubClient, prId: string, ids: string[]): Promise<PrNotes> {
  return readNotes(
    await client.request<unknown>(`/dev/prs/${enc(prId)}/notes/sent`, { method: 'POST', body: { ids }, idempotencyKey: false }),
  );
}
