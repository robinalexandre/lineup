/**
 * Linear and Jira (docs/hub-api.md §37, `hub_trackers.py`): the accounts the dev activity
 * reads issues with, the teams or projects followed, their open issues and a status changed.
 * Served with `dev` in `/about`; a server without them answers `404`, which the app reads as
 * "not on this server". A token is sent once, in a write's body, and never comes back.
 */

import { queryOptions } from '@tanstack/react-query';
import { newIdempotencyKey, type HubClient } from './client';
import type { StartSourceInput } from './sessionsRemote';

export type Category = 'todo' | 'doing' | 'done' | 'other';
export type Priority = 'urgent' | 'high' | 'medium' | 'low' | 'none';

export interface TrackerProvider {
  kind: string;
  label: string;
  default_host: string;
  scope_word: string;
  needs_site: boolean;
  needs_email: boolean;
  token_url: string | null;
}

export interface Scope {
  id: string;
  key: string;
  name: string;
}

export interface TrackerAccount {
  id: string;
  provider: string;
  host: string;
  email: string | null;
  label: string;
  login: string | null;
  has_token: boolean;
  paused: boolean;
  write: boolean;
  scopes: Scope[];
  error: 'token_refused' | (string & {}) | null;
  added: string | null;
}

export interface TrackerIssue {
  id: string;
  account: string;
  ref: string;
  key: string;
  title: string;
  url: string;
  status: string;
  category: Category | (string & {});
  assignee: string | null;
  priority: Priority | (string & {});
  priority_label: string | null;
  updated: string | null;
  scope: string;
  write?: boolean;
}

export interface IssueState {
  id: string;
  name: string;
  category: Category | (string & {});
}

export interface NewTracker {
  provider: string;
  token: string;
  site?: string;
  email?: string;
  write?: boolean;
}

export const trackersKey = ['dev-trackers'] as const;
export const trackerIssuesKey = ['dev-tracker-issues'] as const;

export function trackersQuery(client: HubClient) {
  return queryOptions({
    queryKey: trackersKey,
    queryFn: () =>
      client.request<{ providers: TrackerProvider[]; accounts: TrackerAccount[] }>('/dev/trackers'),
    retry: false,
  });
}

export function trackerIssuesQuery(client: HubClient) {
  return queryOptions({
    queryKey: trackerIssuesKey,
    queryFn: () =>
      client.request<{ issues: TrackerIssue[]; errors: { account: string; code: string }[]; accounts: TrackerAccount[] }>(
        '/dev/trackers/issues',
        { etag: false },
      ),
    retry: false,
  });
}

export function scopesQuery(client: HubClient, account: string, enabled: boolean) {
  return queryOptions({
    queryKey: ['dev-tracker-scopes', account] as const,
    queryFn: () =>
      client.request<{ scopes: (Scope & { followed: boolean })[]; account: TrackerAccount }>(
        `/dev/trackers/${encodeURIComponent(account)}/scopes`,
        { etag: false },
      ),
    enabled,
    retry: false,
  });
}

export function statesQuery(client: HubClient, issue: TrackerIssue, enabled: boolean) {
  return queryOptions({
    queryKey: ['dev-tracker-states', issue.id] as const,
    queryFn: () =>
      client.request<{ states: IssueState[] }>(
        `/dev/trackers/${encodeURIComponent(issue.account)}/issues/${encodeURIComponent(issue.ref)}/states`,
        { etag: false },
      ),
    enabled,
    retry: false,
  });
}

/**
 * What "Start a session" from an issue begins with: the issue as it is now and the `source` for
 * `POST /sessions/remote/start`. Its `body` is the issue's text, third-party words the session
 * only gets quoted as data; the user edits it before the start.
 */
export function issueStart(client: HubClient, issue: TrackerIssue) {
  return client.request<{ issue: TrackerIssue; source: StartSourceInput }>(
    `/dev/trackers/${encodeURIComponent(issue.account)}/issues/${encodeURIComponent(issue.ref)}/start`,
    { etag: false },
  );
}

/** Adds an account; a retry passes the same `key`. The token is only in this call's body. */
export function addTracker(client: HubClient, body: NewTracker, key = newIdempotencyKey()) {
  return client.request<{ account: TrackerAccount }>('/dev/trackers', { method: 'POST', body, idempotencyKey: key });
}

export function updateTracker(client: HubClient, id: string, body: { paused?: boolean; write?: boolean; token?: string }) {
  return client.request<{ account: TrackerAccount }>(`/dev/trackers/${encodeURIComponent(id)}`, { method: 'PUT', body });
}

export function removeTracker(client: HubClient, id: string) {
  return client.request<void>(`/dev/trackers/${encodeURIComponent(id)}`, { method: 'DELETE' });
}

/** Replaces what the account follows with these ids. */
export function followScopes(client: HubClient, id: string, scopes: string[]) {
  return client.request<{ account: TrackerAccount }>(`/dev/trackers/${encodeURIComponent(id)}/follow`, {
    method: 'PUT',
    body: { scopes },
  });
}

export function setIssueStatus(client: HubClient, issue: TrackerIssue, state: string) {
  return client.request<{ issue: TrackerIssue | null }>(
    `/dev/trackers/${encodeURIComponent(issue.account)}/issues/${encodeURIComponent(issue.ref)}/status`,
    { method: 'PUT', body: { state } },
  );
}
