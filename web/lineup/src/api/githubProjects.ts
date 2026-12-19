/**
 * GitHub Projects (docs/hub-api.md §38, `hub_github_projects.py`): the projects the hub's GitHub
 * token reaches, one project as a board by its Status field or a table, and a card moved to
 * another status. Served with `dev` in `/about`; a server without them answers `404`.
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';

export interface GithubProject {
  id: string;
  number: number;
  title: string;
  url: string;
  closed: boolean;
  description: string | null;
  owner: string;
}

export interface ProjectField {
  id: string;
  name: string;
  type: 'single_select' | 'text' | 'number' | 'date' | 'iteration' | 'other' | (string & {});
  options?: { id: string; name: string }[];
}

export interface ProjectCard {
  id: string;
  title: string;
  kind: 'issue' | 'pull_request' | 'draft' | (string & {});
  number: number | null;
  url: string | null;
  repo: string | null;
  state: 'open' | 'closed' | 'merged' | null;
  /** When GitHub last changed the card: sent back with a move, to detect a change in between. */
  updated: string | null;
  /** The id of the card's option of the board's field. */
  status: string | null;
  /** The text of each other field, by field id. */
  values: Record<string, string>;
}

export interface ProjectView {
  project: GithubProject;
  fields: ProjectField[];
  /** The single-select field the board groups by; null when the project has none (a table only). */
  board: ProjectField | null;
  items: ProjectCard[];
  truncated: boolean;
  write: boolean;
}

export const githubProjectsKey = ['dev-github-projects'] as const;

export function githubProjectsQuery(client: HubClient) {
  return queryOptions({
    queryKey: githubProjectsKey,
    queryFn: () =>
      client.request<{ projects: GithubProject[]; more: boolean; write: boolean }>('/dev/github-projects', {
        etag: false,
      }),
    retry: false,
  });
}

export function githubProjectKey(id: string, field: string | null) {
  return ['dev-github-project', id, field] as const;
}

export function githubProjectQuery(client: HubClient, id: string, field: string | null) {
  const query = field ? `?field=${encodeURIComponent(field)}` : '';
  return queryOptions({
    queryKey: githubProjectKey(id, field),
    queryFn: () => client.request<ProjectView>(`/dev/github-projects/${encodeURIComponent(id)}${query}`, { etag: false }),
    retry: false,
  });
}

/**
 * Moves a card to another option (null: none). `from` and `seen` are what the app showed: the hub
 * writes nothing when the card is no longer so (`409 card_changed`).
 */
export function moveCard(
  client: HubClient,
  project: string,
  card: ProjectCard,
  option: string | null,
  field: string,
) {
  return client.request<{ item: ProjectCard }>(
    `/dev/github-projects/${encodeURIComponent(project)}/items/${encodeURIComponent(card.id)}/status`,
    { method: 'PUT', body: { option, from: card.status, seen: card.updated ?? '', field } },
  );
}
