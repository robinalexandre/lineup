/**
 * The files each turn of a transcript changed, read from its edit tools (their label is the
 * file's path, often absolute), for the card at the end of the turn (docs/hub-api.md §8.12).
 */

import type { Message } from '../../../api/sessions';
import { isPrompt } from '../model';

const EDIT_TOOLS = new Set(['Edit', 'Write', 'MultiEdit', 'NotebookEdit']);

/** For each `turn` marker's index, the paths its turn's edit tools named, first seen first. */
export function turnFiles(messages: readonly Message[]): Map<number, string[]> {
  const result = new Map<number, string[]>();
  let current: string[] = [];
  for (const message of messages) {
    if (isPrompt(message)) current = [];
    if (message.kind === 'tools') {
      for (const tool of message.tools ?? []) {
        const label = tool.label?.trim();
        if (tool.name && EDIT_TOOLS.has(tool.name) && label && !current.includes(label)) current.push(label);
      }
    }
    if (message.kind === 'turn') {
      if (current.length > 0) result.set(message.index, current);
      current = [];
    }
  }
  return result;
}

/** The last part of a path, for the card. */
export function fileName(path: string): string {
  const parts = path.split(/[\\/]/).filter(Boolean);
  return parts[parts.length - 1] ?? path;
}

/**
 * The listed path a tool's label names: the same path, or the longest listed one it ends with
 * (the label is absolute, the listed paths start at the repository's top).
 */
export function matchFile(paths: readonly string[], label: string): string | null {
  const wanted = label.replace(/\\/g, '/');
  let best: string | null = null;
  for (const path of paths) {
    if (wanted === path || wanted.endsWith(`/${path}`)) {
      if (best === null || path.length > best.length) best = path;
    }
  }
  return best;
}
