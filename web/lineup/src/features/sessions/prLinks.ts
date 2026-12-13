/**
 * Linking a PR and a session by hand (docs/hub-api.md §8.8): the pure changes of the cached
 * answers, and the two writers, one from a session's screen and one from a PR's. Both are
 * optimistic (DESIGN §4.5): the screen changes at once, the hub's answer replaces it, a refusal
 * puts it back with its toast.
 */

import { DEV_KEY, type DevActivity, type PullRequest, type RecentPR, type SessionLink } from '../../api/dev';
import { hub } from '../../api/hub';
import type { SessionPR, SessionSummary } from '../../api/overview';
import { linkSessionPr, unlinkSessionPr, type PrRef, type SessionDetail, type SessionPrLinks } from '../../api/sessions';
import { inResponse, useOptimistic } from '../../shared/optimistic';
import { prLabel } from './model';
import { prLinksCopy } from './prLinksCopy';
import type { HubResponse } from '../../api/client';

const SESSIONS_KEY = ['sessions'] as const;

/** A PR as the lists of Dev give it: what the picker offers. */
export type KnownPr = Pick<PullRequest, 'id' | 'repo' | 'number' | 'url' | 'title' | 'status'>;

export function sameRef(a: { repo: string; number: number }, b: { repo: string; number: number }): boolean {
  return a.number === b.number && a.repo.toLowerCase() === b.repo.toLowerCase();
}

/** The session's state with its PRs: open while one is, done once all are merged or closed. */
export function prState(prs: SessionPR[]): SessionSummary['pr_state'] {
  if (prs.some((pr) => pr.status === 'open')) return 'open';
  if (prs.length > 0 && prs.every((pr) => pr.status === 'merged' || pr.status === 'closed')) return 'done';
  return null;
}

function withPrs(session: SessionSummary, prs: SessionPR[]): SessionSummary {
  return { ...session, prs, pr: prs.at(-1) ?? null, pr_state: prState(prs) };
}

/** Whether the session already lists this PR of Dev (by id or link, its `repo` being a bare name). */
export function listsPr(session: Pick<SessionSummary, 'prs'>, pr: Pick<KnownPr, 'id' | 'url'>): boolean {
  return session.prs.some((item) => item.id === pr.id || (item.url !== '' && item.url === pr.url));
}

/** The entry the session shows for a PR just linked, until the hub's answer replaces it. */
export function entryOf(pr: KnownPr): SessionPR {
  const status = ['merged', 'completed'].includes(pr.status) ? 'merged' : ['closed', 'abandoned'].includes(pr.status) ? 'closed' : 'open';
  return { repo: pr.repo, number: pr.number, url: pr.url, id: pr.id, status, title: pr.title, manual: true };
}

export function sessionWithPr(session: SessionSummary, entry: SessionPR): SessionSummary {
  return withPrs(session, [...session.prs.filter((item) => !sameRef(item, entry) && (!entry.id || item.id !== entry.id)), entry]);
}

export function sessionWithoutPr(session: SessionSummary, pr: Pick<SessionPR, 'repo' | 'number' | 'id'>): SessionSummary {
  return withPrs(
    session,
    session.prs.filter((item) => !(sameRef(item, pr) || (pr.id && item.id === pr.id))),
  );
}

export function sessionSettled(session: SessionSummary, answer: SessionPrLinks): SessionSummary {
  return { ...session, prs: answer.prs, pr: answer.pr, pr_state: answer.pr_state };
}

/** The row a PR shows for a session working on it. */
export function linkOf(session: SessionSummary): SessionLink {
  return {
    id: session.id,
    machine: session.machine,
    title: session.title,
    branch: session.branch,
    kind: session.kind,
    last_at: session.last_at,
    open: session.open,
    state: session.state ?? null,
  };
}

type Row = PullRequest | RecentPR;

function mapRows(data: DevActivity, prId: string, change: (row: Row) => Row): DevActivity {
  const swap = <T extends Row>(rows: T[]): T[] => rows.map((row) => (row.id === prId ? (change(row) as T) : row));
  return { ...data, prs: swap(data.prs), recent: swap(data.recent) };
}

export function prWithSession(data: DevActivity, prId: string, link: SessionLink): DevActivity {
  return mapRows(data, prId, (row) => ({ ...row, sessions: [link, ...(row.sessions ?? []).filter((item) => item.id !== link.id)] }));
}

export function prWithoutSession(data: DevActivity, prId: string, sessionId: string): DevActivity {
  return mapRows(data, prId, (row) => ({ ...row, sessions: (row.sessions ?? []).filter((item) => item.id !== sessionId) }));
}

/** Whether `text` names a repository the hub takes: `owner/name`. */
export function validRepo(text: string): boolean {
  return /^[A-Za-z0-9._-]{1,100}\/[A-Za-z0-9._-]{1,100}$/.test(text.trim());
}

/** The number typed, or null when it is not a positive whole number the hub takes. */
export function typedNumber(text: string): number | null {
  const value = text.trim().replace(/^#/, '');
  if (!/^\d{1,7}$/.test(value)) return null;
  const number = Number(value);
  return number >= 1 ? number : null;
}

/** The repository to offer first for a session: where its own PRs are, else none. */
export function guessRepo(session: Pick<SessionSummary, 'prs'>): string {
  return session.prs.at(-1)?.repo.includes('/') ? session.prs.at(-1)!.repo : '';
}

/** The PRs of Dev, those of the session's repository (its folder's name) first. */
export function candidates(session: Pick<SessionSummary, 'repo' | 'prs'>, data: DevActivity | undefined): KnownPr[] {
  if (!data) return [];
  const rows: KnownPr[] = [...data.prs, ...data.recent].filter((pr, index, all) => all.findIndex((other) => other.id === pr.id) === index);
  const folder = session.repo?.toLowerCase() ?? null;
  const here = (pr: KnownPr) => folder !== null && pr.repo.toLowerCase() === folder;
  return rows.filter((pr) => !listsPr(session, pr)).sort((a, b) => Number(here(b)) - Number(here(a)));
}

/** The writer of a session's screen: it changes that session's cached detail. */
export function useSessionPrLinks(sessionId: string) {
  const optimistic = useOptimistic();
  const key = ['sessions', 'detail', sessionId] as const;
  const change = (label: string, apply: (session: SessionSummary) => SessionSummary, send: () => Promise<SessionPrLinks>) =>
    optimistic(label, {
      key,
      apply: (detail: SessionDetail) => ({ ...detail, session: apply(detail.session) }),
      send,
      settle: (detail: SessionDetail, answer: SessionPrLinks) => ({ ...detail, session: sessionSettled(detail.session, answer) }),
      invalidate: [[...SESSIONS_KEY, 'list'], DEV_KEY],
    });
  return {
    /** A PR the app lists. */
    link: (pr: KnownPr) =>
      change(prLinksCopy.writeLink(prLabel(pr)), (session) => sessionWithPr(session, entryOf(pr)), () => linkSessionPr(hub, sessionId, { id: pr.id })),
    /** A PR named by its repository and number: a typed one. */
    linkTyped: (repo: string, number: number) =>
      change(
        prLinksCopy.writeLink(prLabel({ number })),
        (session) => sessionWithPr(session, { repo, number, url: '', id: null, status: null, title: null, manual: true }),
        () => linkSessionPr(hub, sessionId, { repo, number }),
      ),
    unlink: (pr: SessionPR) =>
      change(
        prLinksCopy.writeUnlink(prLabel(pr)),
        (session) => sessionWithoutPr(session, pr),
        () => unlinkSessionPr(hub, sessionId, { repo: pr.repo, number: pr.number }),
      ),
  };
}

/** The writer of a PR's screen: it changes that PR's rows in the cached dev activity. */
export function usePrSessionLinks(pr: { id: string }) {
  const optimistic = useOptimistic();
  const change = (label: string, apply: (data: DevActivity) => DevActivity, send: () => Promise<SessionPrLinks>) =>
    optimistic(label, {
      key: DEV_KEY,
      apply: inResponse(apply) as (data: HubResponse<DevActivity>) => HubResponse<DevActivity>,
      send,
      invalidate: [SESSIONS_KEY],
    });
  const ref: PrRef = { id: pr.id };
  return {
    link: (session: SessionSummary, title: string) =>
      change(prLinksCopy.session.writeLink(title), (data) => prWithSession(data, pr.id, linkOf(session)), () => linkSessionPr(hub, session.id, ref)),
    unlink: (session: SessionLink, title: string) =>
      change(prLinksCopy.session.writeUnlink(title), (data) => prWithoutSession(data, pr.id, session.id), () => unlinkSessionPr(hub, session.id, ref)),
  };
}
