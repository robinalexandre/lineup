/** What GitHub Projects derives from the hub's answers, and its failures in words. */

import type { ProjectCard, ProjectView } from '../../api/githubProjects';
import { isHubError } from '../../api/errors';
import { aboutStore, offers } from '../../shared/assistant';
import { assistantErrorText } from '../settings/AssistantParts';
import { githubProjectsCopy as copy } from './copy';

/** The dev activity is on (`dev` in `/about`); an older server without projects answers 404. */
export function useProjectsOffered(): boolean {
  aboutStore.use();
  return offers('dev');
}

export function codeOf(error: unknown): string {
  if (!isHubError(error)) return 'unknown';
  const raw = error.body?.code;
  return typeof raw === 'string' ? raw : error.code;
}

export function projectErrorText(error: unknown): string {
  switch (codeOf(error)) {
    case 'scope_missing':
      return copy.errors.scope;
    case 'token_refused':
      return copy.errors.token;
    case 'upstream':
    case 'host_refused':
      return copy.errors.upstream;
    case 'not_found':
      return copy.errors.notFound;
    default:
      return assistantErrorText(error, copy.off);
  }
}

export interface Column {
  /** The option's id; null for the cards with none, or one the board no longer lists. */
  id: string | null;
  name: string;
  cards: ProjectCard[];
}

/** The board's columns: its options in order, and first the cards that have none (when there are). */
export function columnsOf(view: ProjectView): Column[] {
  const options = view.board?.options ?? [];
  const known = new Set(options.map((option) => option.id));
  const loose = view.items.filter((card) => card.status === null || !known.has(card.status));
  const columns: Column[] = options.map((option) => ({
    id: option.id,
    name: option.name,
    cards: view.items.filter((card) => card.status === option.id),
  }));
  return loose.length > 0 ? [{ id: null, name: copy.project.noStatus, cards: loose }, ...columns] : columns;
}

/** A GitHub address is opened only when it is https. */
export function httpsUrl(url: string | null | undefined): string | null {
  if (!url) return null;
  try {
    return new URL(url).protocol === 'https:' ? url : null;
  } catch {
    return null;
  }
}

export function cardLabel(card: ProjectCard): string {
  return card.repo && card.number ? `${card.repo}#${card.number}` : (copy.project.kinds[card.kind] ?? card.kind);
}
