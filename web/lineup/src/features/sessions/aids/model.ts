/**
 * The logic of the message box's menus (docs/hub-api.md §8.26): when `@` or `/` opens one and when
 * it must not (an email address, a path), how a path is filtered quickly and written the way each
 * agent expects, and the prompts saved per repository or for all. Nothing here sends a message.
 */

import type { SavedPrompt, SavedPrompts, SlashItem } from '../../../api/sessionAids';
import type { FileEntry } from '../../../api/sessionFiles';
import { foldersOf } from '../files/tree';

export type TriggerKind = 'file' | 'command';

/** The word under the caret that opens a menu: its place in the box and what was typed after the sign. */
export interface Trigger {
  kind: TriggerKind;
  start: number;
  end: number;
  query: string;
}

/** A command or skill name is typed after its sign, so it has no space and no slash. */
const COMMAND_QUERY = /^[A-Za-z0-9_.:@-]*$/;

/**
 * The menu the caret is in, if any. `@` opens the files menu on a word that starts with it (so an
 * email address, where `@` follows other characters, never does); the command sign opens the
 * commands menu only at the very start of the message and only while what follows could still be a
 * name (so a path such as `/usr/bin` or a price such as `$5 for` closes it). The caret must end the
 * word: in the middle of one nothing opens.
 */
export function triggerAt(
  text: string,
  caret: number,
  options: { files: boolean; command: '/' | '$' | null },
): Trigger | null {
  if (caret < 1 || caret > text.length) return null;
  if (caret < text.length && !/\s/.test(text.charAt(caret))) return null;
  let start = caret;
  while (start > 0 && !/\s/.test(text.charAt(start - 1))) start -= 1;
  const word = text.slice(start, caret);
  const sign = word.charAt(0);
  if (options.files && sign === '@') {
    const query = word.slice(1).replace(/^"/, '');
    return { kind: 'file', start, end: caret, query };
  }
  if (options.command && sign === options.command && text.slice(0, start).trim() === '') {
    const query = word.slice(1);
    if (COMMAND_QUERY.test(query)) return { kind: 'command', start, end: caret, query };
  }
  return null;
}

/** The box with the word the menu was opened on replaced by what was picked. */
export function replaceTrigger(text: string, trigger: Trigger, insert: string): { text: string; caret: number } {
  const after = text.slice(trigger.end);
  const next = `${text.slice(0, trigger.start)}${insert}${after}`;
  return { text: next, caret: trigger.start + insert.length };
}

// --- Files and folders -------------------------------------------------------------------------

export interface PathHit {
  path: string;
  folder: boolean;
}

/** Paths tried at most: a listing is capped by the hub at 5 000 anyway. */
const SEARCHED = 20_000;

function subsequence(haystack: string, needle: string): boolean {
  let at = 0;
  for (let i = 0; i < haystack.length && at < needle.length; i += 1) if (haystack.charCodeAt(i) === needle.charCodeAt(at)) at += 1;
  return at === needle.length;
}

/** The folders of a listing, found once: every folder that holds a listed file. */
export function foldersIn(files: readonly FileEntry[]): string[] {
  return foldersOf(files, 3000);
}

/**
 * The best paths for what was typed after `@`, files and folders together: a name that starts with
 * it, a name that holds it, a path that holds it, then the letters in order. With nothing typed,
 * the top of the folder. One pass over the list and a sort of the few that match, so a large
 * repository stays quick.
 */
export function searchPaths(files: readonly string[], folders: readonly string[], query: string, limit = 40): PathHit[] {
  const needle = query.trim().toLowerCase();
  const scored: { hit: PathHit; score: number }[] = [];
  const consider = (path: string, folder: boolean) => {
    const plain = path.toLowerCase();
    const name = plain.slice(plain.lastIndexOf('/') + 1);
    // A folder is typed with its closing slash while narrowing the search inside it.
    const lower = folder ? `${plain}/` : plain;
    let score: number;
    if (!needle) score = path.includes('/') ? -1 : folder ? 0 : 1;
    else if (name.startsWith(needle)) score = 0;
    else if (name.includes(needle)) score = 1;
    else if (lower.includes(needle)) score = 2;
    else if (needle.length > 1 && subsequence(lower, needle)) score = 3;
    else return;
    if (score >= 0) scored.push({ hit: { path, folder }, score: score * 2 + (folder ? 0 : 1) });
  };
  let seen = 0;
  for (const path of folders) if (seen++ < SEARCHED) consider(path, true);
  for (const path of files) if (seen++ < SEARCHED) consider(path, false);
  scored.sort(
    (a, b) =>
      a.score - b.score || (needle ? a.hit.path.length - b.hit.path.length : 0) || a.hit.path.localeCompare(b.hit.path),
  );
  return scored.slice(0, limit).map((item) => item.hit);
}

/** Agents that take a file written `@path` in a message; Codex takes the path alone. */
const AT_AGENTS: ReadonlySet<string> = new Set(['claude', 'gemini', 'opencode', 'copilot', 'cursor']);

const PLAIN_PATH = /^[A-Za-z0-9_./+@%=,:~#-]+$/;

/**
 * A path as the session's agent expects it in a message: `@path` for Claude Code, Gemini CLI,
 * OpenCode, Copilot CLI and Cursor CLI, the path alone for Codex, in double quotes when it holds a
 * space or an odd character, a folder with its closing slash. Null for a path that cannot be
 * quoted (a double quote, a backslash or a control character): it is not offered.
 */
export function mentionToken(agent: string, path: string, folder: boolean): string | null {
  const target = folder ? `${path}/` : path;
  if (/[\u0000-\u001f\u007f"\\]/.test(target)) return null;
  const written = PLAIN_PATH.test(target) ? target : `"${target}"`;
  return AT_AGENTS.has(agent) ? `@${written}` : written;
}

/**
 * What replaces the typed word for a hit: the mention, with a space after it, except for a plain
 * folder, which stays open so the next letters narrow the search inside it.
 */
export function mentionInsert(agent: string, hit: PathHit): string | null {
  const token = mentionToken(agent, hit.path, hit.folder);
  if (token === null) return null;
  return hit.folder && !token.endsWith('"') ? token : `${token} `;
}

// --- Commands and skills -----------------------------------------------------------------------

const MENU_SCOPES: Record<string, number> = { builtin: 0, project: 1, user: 2, plugin: 3 };

/** The commands and skills that fit what was typed after the sign: names first, then descriptions. */
export function filterSlash(items: readonly SlashItem[], query: string, limit = 50): SlashItem[] {
  const needle = query.trim().toLowerCase();
  if (!needle) return items.slice(0, limit);
  const scored: { item: SlashItem; score: number }[] = [];
  for (const item of items) {
    const name = item.name.toLowerCase();
    const bare = name.slice(name.lastIndexOf(':') + 1);
    let score: number;
    if (name.startsWith(needle) || bare.startsWith(needle)) score = 0;
    else if (name.includes(needle)) score = 1;
    else if (item.description?.toLowerCase().includes(needle)) score = 2;
    else continue;
    scored.push({ item, score });
  }
  scored.sort((a, b) => a.score - b.score || (MENU_SCOPES[a.item.scope] ?? 9) - (MENU_SCOPES[b.item.scope] ?? 9));
  return scored.slice(0, limit).map((entry) => entry.item);
}

/** What replaces the typed word for a command or skill: its sign and name, and a space. */
export function slashInsert(token: '/' | '$', item: SlashItem): string {
  return `${token}${item.name} `;
}

// --- Saved prompts -----------------------------------------------------------------------------

export interface PromptRow {
  prompt: SavedPrompt;
  /** "repo": kept for this session's repository; "all": kept for every repository. */
  scope: 'repo' | 'all';
}

/** The prompts to offer a session: its repository's first, then the ones for all. */
export function promptsFor(saved: SavedPrompts | null | undefined, repo: string | null | undefined): PromptRow[] {
  if (!saved) return [];
  const own = repo ? (saved.repos.find((entry) => entry.repo === repo)?.prompts ?? []) : [];
  return [
    ...own.map((prompt): PromptRow => ({ prompt, scope: 'repo' })),
    ...saved.all.map((prompt): PromptRow => ({ prompt, scope: 'all' })),
  ];
}

/** What a row says: the label, else the prompt's first line. */
export function promptLabel(prompt: Pick<SavedPrompt, 'label' | 'text'>): string {
  return prompt.label.trim() || prompt.text.split('\n')[0]!.trim();
}

/**
 * The box with a saved prompt put at the caret, on a line of its own after what was typed. It
 * never sends: the user reads it, may change it, and sends it with a tap.
 */
export function withPrompt(text: string, caret: number, prompt: string): { text: string; caret: number } {
  const at = Math.min(Math.max(caret, 0), text.length);
  const before = text.slice(0, at).trimEnd();
  const after = text.slice(at).trimStart();
  const head = before ? `${before}\n\n` : '';
  const tail = after ? `\n\n${after}` : '';
  return { text: `${head}${prompt}${tail}`, caret: head.length + prompt.length };
}

export interface PromptDraft {
  key: string;
  id?: string;
  label: string;
  text: string;
}

export function promptDrafts(prompts: readonly SavedPrompt[]): PromptDraft[] {
  return prompts.map((prompt) => ({ key: prompt.id, id: prompt.id, label: prompt.label, text: prompt.text }));
}

export function promptInputs(drafts: readonly PromptDraft[]) {
  return drafts.map((draft) => ({
    ...(draft.id ? { id: draft.id } : {}),
    ...(draft.label.trim() ? { label: draft.label.trim() } : {}),
    text: draft.text.trim(),
  }));
}

export type PromptProblem = { index: number; field: 'label' | 'text'; code: 'labelLong' | 'textEmpty' | 'textLong' };

/** The first row that breaks a limit, named by its place. */
export function promptProblem(drafts: readonly PromptDraft[], limits: { text: number; label: number }): PromptProblem | null {
  for (const [index, draft] of drafts.entries()) {
    if (draft.label.trim().length > limits.label) return { index, field: 'label', code: 'labelLong' };
    const text = draft.text.trim();
    if (!text) return { index, field: 'text', code: 'textEmpty' };
    if (text.length > limits.text) return { index, field: 'text', code: 'textLong' };
  }
  return null;
}
