/**
 * A session's files (docs/hub-api.md §8.21, feature `sessions_files`): the tree of its folder
 * (what git tracks or does not ignore), a file opened read-only and a file added from a trusted
 * device. The hub keeps nothing: each call is read live on the session's computer by its runner,
 * which has its own switches (`files allow`, `files --upload allow`) and never lists, reads or
 * writes a `.env`-like or key file.
 */

import { queryOptions } from '@tanstack/react-query';
import { aboutStore } from '../shared/assistant';
import type { HubClient } from './client';

export type FileKind = 'text' | 'image' | 'pdf' | 'binary' | 'too_large';

export interface FileEntry {
  path: string;
  size: number;
}

export interface FileTree {
  name: string | null;
  branch: string | null;
  truncated: boolean;
  files: FileEntry[];
}

export interface FileContent {
  path: string;
  size: number;
  kind: FileKind;
  /** The image's or the PDF's media type. */
  type: string | null;
  text: string | null;
  /** base64, without the `data:` prefix. */
  data: string | null;
  truncated: boolean;
  /** Secrets were masked in the text. */
  redacted: boolean;
}

export interface UploadedFile {
  path: string;
  size: number;
}

/** What the viewer may ask of the upload's folder and name, as the hub checks them. */
export const UPLOAD_MAX_BYTES = 4_000_000;

type Raw = Record<string, unknown>;
const obj = (value: unknown): Raw => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Raw) : {});
const str = (value: unknown): string | null => (typeof value === 'string' ? value : null);
const num = (value: unknown): number => (typeof value === 'number' && Number.isFinite(value) ? value : 0);
const enc = encodeURIComponent;

const KINDS: readonly FileKind[] = ['text', 'image', 'pdf', 'binary', 'too_large'];

export function readFileTree(raw: unknown): FileTree {
  const r = obj(raw);
  const files = (Array.isArray(r.files) ? r.files : [])
    .map((item): FileEntry | null => {
      const path = str(obj(item).path);
      return path ? { path, size: num(obj(item).size) } : null;
    })
    .filter((f): f is FileEntry => f !== null);
  return { name: str(r.name), branch: str(r.branch), truncated: r.truncated === true, files };
}

export function readFileContent(raw: unknown): FileContent {
  const r = obj(raw);
  return {
    path: str(r.path) ?? '',
    size: num(r.size),
    kind: KINDS.find((k) => k === r.kind) ?? 'binary',
    type: str(r.type),
    text: str(r.text),
    data: str(r.data),
    truncated: r.truncated === true,
    redacted: r.redacted === true,
  };
}

/** The server shows a session's files: only when `/about` lists it (an older one answers 404). */
export function offersSessionFiles(): boolean {
  return aboutStore.get().features?.includes('sessions_files') === true;
}

export const filesKey = (sessionId: string, search = '') => ['sessions', 'files', sessionId, search] as const;
export const fileKey = (sessionId: string, path: string) => ['sessions', 'file', sessionId, path] as const;

// A request waits for the computer's runner: longer than the client's default.
const WAIT_MS = 40_000;

export async function getFileTree(client: HubClient, sessionId: string, search: string, signal?: AbortSignal): Promise<FileTree> {
  return readFileTree(
    await client.request<unknown>(`/sessions/${enc(sessionId)}/files`, {
      query: { q: search.trim() || null },
      etag: false,
      timeoutMs: WAIT_MS,
      signal,
    }),
  );
}

export async function getFileContent(client: HubClient, sessionId: string, path: string, signal?: AbortSignal): Promise<FileContent> {
  return readFileContent(
    await client.request<unknown>(`/sessions/${enc(sessionId)}/files/content`, {
      query: { path },
      etag: false,
      timeoutMs: WAIT_MS,
      signal,
    }),
  );
}

export function fileTreeQuery(client: HubClient, sessionId: string, search: string) {
  return queryOptions({
    queryKey: filesKey(sessionId, search.trim()),
    queryFn: ({ signal }) => getFileTree(client, sessionId, search, signal),
    staleTime: 20_000,
    retry: false,
    // Nothing of a session's folder is kept once the view is closed.
    gcTime: 0,
  });
}

export function fileContentQuery(client: HubClient, sessionId: string, path: string) {
  return queryOptions({
    queryKey: fileKey(sessionId, path),
    queryFn: ({ signal }) => getFileContent(client, sessionId, path, signal),
    staleTime: 20_000,
    retry: false,
    gcTime: 0,
  });
}

/** Adds one file to a folder of the worktree (a trusted device, after the user confirmed). */
export async function uploadSessionFile(
  client: HubClient,
  sessionId: string,
  upload: { dir: string; name: string; data: string },
  key: string,
): Promise<UploadedFile> {
  const r = obj(
    await client.request<unknown>(`/sessions/${enc(sessionId)}/files/upload`, {
      method: 'POST',
      body: { ...upload, confirmed: true },
      idempotencyKey: key,
      timeoutMs: WAIT_MS,
    }),
  );
  return { path: str(r.path) ?? `${upload.dir}/${upload.name}`, size: num(r.size) };
}
