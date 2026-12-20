/**
 * Rewind a session to one of its messages and fork it (docs/hub-api.md §8.25, feature
 * `sessions_rewind`). Every call goes to the session's computer: the conversation continues from
 * before the message (Claude Code's own resume-at-a-message), the files may go back to what they
 * were then, and a fork starts a new session from that point. Putting files back and forking are a
 * trusted device's; the hub keeps nothing of a list, the runner checks it again at confirmation.
 */

import { aboutStore } from '../shared/assistant';
import type { HubClient } from './client';

export type RewindBusy = 'running' | 'open_elsewhere' | null;
/** `ok`: a list to confirm; `none`: no copy of the files was kept; `off`: the computer does not put files back. */
export type RewindFiles = 'ok' | 'none' | 'off';

export interface FileChange {
  path: string;
  action: 'restore' | 'delete';
}

export interface RewindPreview {
  busy: RewindBusy;
  files: RewindFiles;
  checkpoint: { n: number; at: number } | null;
  changes: FileChange[];
  /** How many files change in all (the list may be cut). */
  total: number;
  /** What the confirmation carries so the runner can check the list is the one shown. */
  digest: string | null;
}

export interface Undo {
  n: number;
  changes: FileChange[];
  total: number;
  digest: string | null;
}

export interface Rewound {
  restored: number;
  undo: Undo | null;
}

export interface Forked {
  sessionId: string;
}

type Raw = Record<string, unknown>;
const obj = (value: unknown): Raw => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Raw) : {});
const str = (value: unknown): string | null => (typeof value === 'string' ? value : null);
const num = (value: unknown): number => (typeof value === 'number' && Number.isFinite(value) ? value : 0);
const enc = encodeURIComponent;

// A request waits for the computer's runner, and a rewind for the session's process to end.
const WAIT_MS = 70_000;

function readChanges(raw: unknown): FileChange[] {
  return (Array.isArray(raw) ? raw : [])
    .map((item): FileChange | null => {
      const path = str(obj(item).path);
      const action = obj(item).action;
      return path && (action === 'restore' || action === 'delete') ? { path, action } : null;
    })
    .filter((change): change is FileChange => change !== null);
}

export function readPreview(raw: unknown): RewindPreview {
  const r = obj(raw);
  const checkpoint = obj(r.checkpoint);
  return {
    busy: r.busy === 'running' || r.busy === 'open_elsewhere' ? r.busy : null,
    files: r.files === 'ok' || r.files === 'off' ? r.files : 'none',
    checkpoint: num(checkpoint.n) > 0 ? { n: num(checkpoint.n), at: num(checkpoint.at) } : null,
    changes: readChanges(r.changes),
    total: num(r.total),
    digest: str(r.digest),
  };
}

export function readRewound(raw: unknown): Rewound {
  const r = obj(raw);
  const undo = obj(r.undo);
  return {
    restored: num(r.restored),
    undo:
      num(undo.n) > 0
        ? {
            n: num(undo.n),
            changes: readChanges(undo.changes),
            total: num(undo.total),
            digest: str(undo.digest),
          }
        : null,
  };
}

/** The server rewinds and forks: only when `/about` lists it (an older one answers 404). */
export function offersRewind(): boolean {
  return aboutStore.get().features?.includes('sessions_rewind') === true;
}

/** What rewinding to this message would do now, read on the session's computer; nothing changes. */
export async function previewRewind(
  client: HubClient,
  sessionId: string,
  messageUuid: string,
  signal?: AbortSignal,
): Promise<RewindPreview> {
  return readPreview(
    await client.request<unknown>(`/sessions/${enc(sessionId)}/rewind/preview`, {
      method: 'POST',
      body: { message_uuid: messageUuid },
      etag: false,
      timeoutMs: WAIT_MS,
      signal,
    }),
  );
}

/** Continues the session from before the message; with `files`, puts them back first (a trusted device). */
export async function rewindTo(
  client: HubClient,
  sessionId: string,
  messageUuid: string,
  files: { digest: string } | null,
  key: string,
): Promise<Rewound> {
  return readRewound(
    await client.request<unknown>(`/sessions/${enc(sessionId)}/rewind`, {
      method: 'POST',
      body: {
        message_uuid: messageUuid,
        ...(files ? { restore_files: true, digest: files.digest, confirmed: true } : {}),
      },
      idempotencyKey: key,
      timeoutMs: WAIT_MS,
    }),
  );
}

/** Puts the files back to what they were before a restore (a trusted device, after the user confirmed). */
export async function undoRestore(
  client: HubClient,
  sessionId: string,
  undo: { n: number; digest: string },
  key: string,
): Promise<Rewound> {
  return readRewound(
    await client.request<unknown>(`/sessions/${enc(sessionId)}/rewind/undo`, {
      method: 'POST',
      body: { checkpoint: undo.n, digest: undo.digest, confirmed: true },
      idempotencyKey: key,
      timeoutMs: WAIT_MS,
    }),
  );
}

export interface ForkInput {
  messageUuid: string;
  where: 'same' | 'worktree';
  branch?: string;
  text: string;
}

/** A new session that continues this one up to just before the message (a trusted device's start). */
export async function forkFrom(client: HubClient, sessionId: string, input: ForkInput, key: string): Promise<Forked> {
  const r = obj(
    await client.request<unknown>(`/sessions/${enc(sessionId)}/fork`, {
      method: 'POST',
      body: {
        message_uuid: input.messageUuid,
        where: input.where,
        ...(input.where === 'worktree' ? { branch: input.branch } : {}),
        text: input.text,
      },
      idempotencyKey: key,
      timeoutMs: WAIT_MS,
    }),
  );
  return { sessionId: str(obj(r.command).session_id) ?? '' };
}
