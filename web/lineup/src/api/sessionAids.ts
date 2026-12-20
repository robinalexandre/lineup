/**
 * What helps to write to a session (docs/hub-api.md §8.26): the commands and skills for the `/`
 * (Claude Code) or `$` (Codex) menu, read on the session's computer, and the prompts saved per
 * repository or for all. Neither sends anything: an item only fills the message box.
 */

import { aboutStore } from '../shared/assistant';
import type { HubClient } from './client';

export type SlashKind = 'command' | 'skill';
export type SlashScope = 'builtin' | 'project' | 'user' | 'plugin';

export interface SlashItem {
  name: string;
  kind: SlashKind;
  scope: SlashScope;
  /** One line written by whoever made the command or skill: shown as plain text, never sent. */
  description: string | null;
}

export interface SlashMenu {
  /** "/" for Claude Code, "$" for Codex, null for an agent without commands. */
  token: '/' | '$' | null;
  items: SlashItem[];
}

export interface SavedPrompt {
  id: string;
  label: string;
  text: string;
  space: 'pro' | 'perso';
}

export interface SavedPromptList {
  /** The repository, or null for the list kept for all. */
  repo: string | null;
  prompts: SavedPrompt[];
}

export interface SavedPromptLimits {
  per_scope: number;
  repos: number;
  text: number;
  label: number;
}

export interface SavedPrompts {
  all: SavedPrompt[];
  repos: { repo: string; prompts: SavedPrompt[] }[];
  limits: SavedPromptLimits;
}

export interface SavedPromptInput {
  id?: string;
  label?: string;
  text: string;
}

type Raw = Record<string, unknown>;
const obj = (value: unknown): Raw => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Raw) : {});
const str = (value: unknown): string | null => (typeof value === 'string' ? value : null);
const list = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const positive = (value: unknown, fallback: number): number =>
  typeof value === 'number' && Number.isFinite(value) && value > 0 ? value : fallback;

const KINDS: readonly SlashKind[] = ['command', 'skill'];
const SCOPES: readonly SlashScope[] = ['builtin', 'project', 'user', 'plugin'];
/** What a name is: typed right after the `/` or `$`, so no space. */
const NAME = /^[A-Za-z0-9][A-Za-z0-9_.:@-]{0,79}$/;

export function readSlashMenu(raw: unknown): SlashMenu {
  const r = obj(raw);
  const items: SlashItem[] = [];
  for (const entry of list(r.items)) {
    const e = obj(entry);
    const name = str(e.name);
    const kind = KINDS.find((k) => k === e.kind);
    const scope = SCOPES.find((s) => s === e.scope);
    if (!name || !NAME.test(name) || !kind || !scope) continue;
    const description = str(e.description)?.replace(/[\u0000-\u001f\u007f]+/g, ' ').trim().slice(0, 200) || null;
    items.push({ name, kind, scope, description });
  }
  return { token: r.token === '/' || r.token === '$' ? r.token : null, items };
}

function readPrompt(raw: unknown): SavedPrompt | null {
  const p = obj(raw);
  const id = str(p.id);
  const text = str(p.text);
  if (!id || !text) return null;
  return { id, label: str(p.label) ?? '', text, space: p.space === 'perso' ? 'perso' : 'pro' };
}

const readPrompts = (raw: unknown): SavedPrompt[] => list(raw).map(readPrompt).filter((p): p is SavedPrompt => p !== null);

export function readSavedPrompts(raw: unknown): SavedPrompts {
  const r = obj(raw);
  const limits = obj(r.limits);
  return {
    all: readPrompts(r.all),
    repos: list(r.repos)
      .map((entry) => ({ repo: str(obj(entry).repo), prompts: readPrompts(obj(entry).prompts) }))
      .filter((entry): entry is { repo: string; prompts: SavedPrompt[] } => entry.repo !== null),
    limits: {
      per_scope: positive(limits.per_scope, 30),
      repos: positive(limits.repos, 100),
      text: positive(limits.text, 4000),
      label: positive(limits.label, 40),
    },
  };
}

/** The hub reads a session's commands and skills for the menu: only when `/about` lists it. */
export function offersSlashMenu(): boolean {
  return aboutStore.get().features?.includes('sessions_slash') === true;
}

/** The hub keeps saved prompts: only when `/about` lists it. */
export function offersSavedPrompts(): boolean {
  return aboutStore.get().features?.includes('sessions_saved_prompts') === true;
}

// A request waits for the computer's runner: longer than the client's default.
const WAIT_MS = 20_000;
const enc = encodeURIComponent;

export async function getSlashMenu(client: HubClient, sessionId: string, signal?: AbortSignal): Promise<SlashMenu> {
  return readSlashMenu(
    await client.request<unknown>(`/sessions/${enc(sessionId)}/slash-commands`, { etag: false, timeoutMs: WAIT_MS, signal }),
  );
}

export async function getSavedPrompts(client: HubClient, signal?: AbortSignal): Promise<SavedPrompts> {
  return readSavedPrompts(await client.request<unknown>('/sessions/remote/saved-prompts', { signal }));
}

/** Replaces one list (a repository's, or the one for all with `repo: null`); an empty list forgets it. Trusted app only. */
export async function putSavedPrompts(client: HubClient, repo: string | null, prompts: SavedPromptInput[]): Promise<SavedPromptList> {
  const answer = obj(
    await client.request<unknown>('/sessions/remote/saved-prompts', { method: 'PUT', body: { repo, prompts } }),
  );
  return { repo: str(answer.repo), prompts: readPrompts(answer.prompts) };
}
