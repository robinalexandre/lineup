import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { DevActivity } from '../../api/dev';
import type { SessionPR, SessionSummary } from '../../api/overview';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { devFixtures } from '../dev/testFixtures';
import { devWriteTiming } from '../dev/useDev';
import {
  candidates,
  entryOf,
  listsPr,
  prState,
  prWithSession,
  prWithoutSession,
  sessionWithPr,
  sessionWithoutPr,
  typedNumber,
  validRepo,
} from './prLinks';
import { SESSION_ID, sessionFixtures } from './testFixtures';

const API = '/hub/v1';
const PR_ID = 'widgets-412-117f2240';
const PR2_ID = 'widgets-413-dd18ed08';
const OTHER = '3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e40';
const LINKED: SessionPR = { repo: 'acme/widgets', number: 412, url: 'https://github.com/acme/widgets/pull/412', id: PR_ID, status: 'open', title: 'fix' };

const session = (prs: SessionPR[]) => ({ ...sessionFixtures.session.session, prs }) as SessionSummary;
const link = (id: string) => ({ id, machine: 'mac', title: 'Fix the importer', branch: null, kind: 'interactive', last_at: null, open: false, state: null });

describe('linking by hand, as data', () => {
  it('adds a PR after the others, once, and names the session after it', () => {
    const next = sessionWithPr(session([LINKED]), entryOf({ id: PR2_ID, repo: 'widgets', number: 413, url: 'u', title: 't', status: 'merged' }));
    expect(next.prs.map((pr) => pr.number)).toEqual([412, 413]);
    expect(next.pr?.number).toBe(413);
    expect(next.prs[1]).toMatchObject({ manual: true, status: 'merged' });
    expect(sessionWithPr(next, next.prs[1]!).prs).toHaveLength(2);
  });

  it('takes a PR away whatever the case of its repository, and the state follows', () => {
    const next = sessionWithoutPr(session([LINKED]), { repo: 'ACME/widgets', number: 412, id: null });
    expect(next.prs).toEqual([]);
    expect([next.pr, next.pr_state]).toEqual([null, null]);
  });

  it('says open while one PR is open, done once all ended', () => {
    expect(prState([])).toBeNull();
    expect(prState([{ ...LINKED, status: 'merged' }, { ...LINKED, number: 2, status: 'open' }])).toBe('open');
    expect(prState([{ ...LINKED, status: 'merged' }, { ...LINKED, number: 2, status: 'closed' }])).toBe('done');
    expect(prState([{ ...LINKED, status: null }])).toBeNull();
  });

  it('reads a typed repository and number strictly', () => {
    expect(validRepo(' acme/widgets ')).toBe(true);
    expect(['widgets', 'a/b/c', 'a b/c', '/x'].some(validRepo)).toBe(false);
    expect([typedNumber('412'), typedNumber('#7'), typedNumber(' 9 ')]).toEqual([412, 7, 9]);
    expect(['0', '-1', '1.5', 'x', '', '12345678'].map(typedNumber)).toEqual([null, null, null, null, null, null]);
  });

  it('offers the PRs of Dev not yet listed, those of the session’s repository first', () => {
    const data = devFixtures.dev;
    const offered = candidates({ repo: 'widgets', prs: [LINKED] }, data);
    expect(offered.some((pr) => pr.id === PR_ID)).toBe(false);
    expect(offered[0]?.repo).toBe('widgets');
    expect(offered.at(-1)?.repo).not.toBe('widgets');
    expect(listsPr({ prs: [LINKED] }, { id: 'x', url: LINKED.url })).toBe(true);
    expect(candidates({ repo: 'widgets', prs: [] }, undefined)).toEqual([]);
  });

  it('puts a session on a PR row and takes it off, on the followed and the recent', () => {
    const data = { ...devFixtures.dev, recent: [{ ...devFixtures.dev.recent[0]!, id: PR_ID }] } as DevActivity;
    const added = prWithSession(data, PR_ID, link(OTHER));
    expect(added.prs.find((pr) => pr.id === PR_ID)?.sessions?.map((s) => s.id)).toEqual([OTHER]);
    expect(added.recent[0]?.sessions?.map((s) => s.id)).toEqual([OTHER]);
    const removed = prWithoutSession(added, PR_ID, OTHER);
    expect(removed.prs.find((pr) => pr.id === PR_ID)?.sessions).toEqual([]);
  });
});

function served(features: string[]) {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features });
}

const ALL = ['dev', 'sessions', 'sessions_pr_links_manual'];

function open(path: string, routes: MockRoutes = {}, dev: DevActivity = devFixtures.dev) {
  signIn();
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/dev`]: { body: dev },
    [`GET ${API}/sessions`]: { body: sessionFixtures.sessions },
    [`GET ${API}/sessions/facets`]: { body: sessionFixtures.facets },
    [`GET ${API}/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET ${API}/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    ...routes,
  });
  const user = userEvent.setup();
  return { ...renderApp(path), calls, user };
}

beforeEach(() => {
  devWriteTiming.undoMs = 0;
  served(ALL);
});

afterEach(() => {
  devWriteTiming.undoMs = 5000;
  vi.unstubAllGlobals();
});

async function openLinkDialog(user: ReturnType<typeof userEvent.setup>) {
  await screen.findByText('Fix the statement importer dates', { selector: 'h1' });
  await user.click(screen.getByRole('button', { name: 'Plus' }));
  await user.click(await screen.findByRole('menuitem', { name: 'Lier une PR…' }));
  return screen.findByRole('dialog', { name: 'Pull requests de la session' });
}

describe('Lier une PR, from a session', () => {
  it('is offered only on a hub that lists sessions_pr_links_manual', async () => {
    served(['dev', 'sessions']);
    const { user } = open(`/session/${SESSION_ID}`);
    await screen.findByText('Fix the statement importer dates', { selector: 'h1' });
    await user.click(screen.getByRole('button', { name: 'Plus' }));
    expect(screen.queryByRole('menuitem', { name: 'Lier une PR…' })).toBeNull();
  });

  it('links a PR the app lists at once, and keeps what the hub answers', async () => {
    const answer = { session_id: SESSION_ID, prs: [{ ...LINKED }, { repo: 'acme/widgets', number: 413, url: 'https://github.com/acme/widgets/pull/413', id: PR2_ID, status: 'open', title: 'feat(export): csv', manual: true }], pr: null, pr_state: 'open' };
    const { user, calls } = open(`/session/${SESSION_ID}`, {
      [`PUT ${API}/sessions/${SESSION_ID}/pr-links/${PR2_ID}`]: { body: answer },
    });
    const dialog = await openLinkDialog(user);
    await user.click(await within(dialog).findByRole('button', { name: /Lier la PR #413/ }));
    expect(await within(dialog).findByText('liée à la main', { exact: false })).toBeInTheDocument();
    await waitFor(() => expect(calls.some((c) => c.method === 'PUT' && c.path === `${API}/sessions/${SESSION_ID}/pr-links/${PR2_ID}`)).toBe(true));
    expect(within(dialog).queryByRole('button', { name: /Lier la PR #413/ })).toBeNull();
  });

  it('puts the PR back with the reason when the hub refuses', async () => {
    const { user } = open(`/session/${SESSION_ID}`, {
      [`PUT ${API}/sessions/${SESSION_ID}/pr-links/${PR2_ID}`]: { status: 404, body: { detail: 'Unknown.', code: 'not_found' } },
    });
    const dialog = await openLinkDialog(user);
    await user.click(await within(dialog).findByRole('button', { name: /Lier la PR #413/ }));
    expect(await screen.findByText(/pas enregistré/)).toBeInTheDocument();
    expect(await within(dialog).findByRole('button', { name: /Lier la PR #413/ })).toBeInTheDocument();
  });

  it('links a typed number, after saying what is wrong under the field', async () => {
    const answer = { session_id: SESSION_ID, prs: [{ ...LINKED }, { repo: 'acme/gadgets', number: 9, url: 'https://github.com/acme/gadgets/pull/9', manual: true }], pr: null, pr_state: null };
    const { user, calls } = open(`/session/${SESSION_ID}`, {
      [`PUT ${API}/sessions/${SESSION_ID}/pr-links/acme/gadgets/9`]: { body: answer },
    });
    const dialog = await openLinkDialog(user);
    const repo = within(dialog).getByLabelText('Dépôt');
    expect(repo).toHaveValue('acme/widgets');
    await user.clear(repo);
    await user.type(repo, 'gadgets');
    await user.type(within(dialog).getByLabelText('Numéro'), '9');
    await user.click(within(dialog).getByRole('button', { name: 'Lier une PR' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('Le dépôt s’écrit propriétaire/nom.');
    expect(calls.some((c) => c.method === 'PUT')).toBe(false);
    await user.clear(repo);
    await user.type(repo, 'acme/gadgets');
    await user.click(within(dialog).getByRole('button', { name: 'Lier une PR' }));
    await waitFor(() => expect(calls.some((c) => c.method === 'PUT' && c.path === `${API}/sessions/${SESSION_ID}/pr-links/acme/gadgets/9`)).toBe(true));
    expect(await within(dialog).findByText('acme/gadgets · liée à la main')).toBeInTheDocument();
  });

  it('unlinks a linked PR at once', async () => {
    const answer = { session_id: SESSION_ID, prs: [], pr: null, pr_state: null };
    const { user, calls } = open(`/session/${SESSION_ID}`, {
      [`DELETE ${API}/sessions/${SESSION_ID}/pr-links/acme/widgets/412`]: { body: answer },
    });
    const dialog = await openLinkDialog(user);
    await user.click(within(dialog).getByRole('button', { name: 'Délier la PR #412' }));
    expect(await within(dialog).findByText('Aucune PR liée à cette session.')).toBeInTheDocument();
    await waitFor(() => expect(calls.some((c) => c.method === 'DELETE')).toBe(true));
  });
});

describe('Lier une session, from a PR', () => {
  const withSession = (): DevActivity => ({
    ...devFixtures.dev,
    prs: devFixtures.dev.prs.map((pr) => (pr.id === PR_ID ? { ...pr, sessions: [link(SESSION_ID)] } : pr)),
  });

  it('shows the section only on a hub that lists sessions_pr_links_manual', async () => {
    served(['dev', 'sessions']);
    open(`/pr/${PR_ID}`, {}, withSession());
    await screen.findAllByText(/widgets/);
    expect(screen.queryByRole('region', { name: /Sessions de la PR/ })).toBeNull();
  });

  it('unlinks a session at once', async () => {
    const { user, calls } = open(`/pr/${PR_ID}`, {
      [`DELETE ${API}/sessions/${SESSION_ID}/pr-links/${PR_ID}`]: { body: { session_id: SESSION_ID, prs: [], pr: null, pr_state: null } },
    }, withSession());
    const section = await screen.findByRole('region', { name: /Sessions de la PR/ });
    await user.click(within(section).getByRole('button', { name: 'Délier la session Fix the importer' }));
    expect(await within(section).findByText('Aucune session ne travaille sur cette PR.')).toBeInTheDocument();
    await waitFor(() => expect(calls.some((c) => c.method === 'DELETE')).toBe(true));
  });

  it('links a recent session and shows it on the PR', async () => {
    const { user, calls } = open(`/pr/${PR_ID}`, {
      [`PUT ${API}/sessions/${SESSION_ID}/pr-links/${PR_ID}`]: { body: { session_id: SESSION_ID, prs: [], pr: null, pr_state: null } },
    });
    const section = await screen.findByRole('region', { name: /Sessions de la PR/ });
    await user.click(within(section).getByRole('button', { name: 'Lier une session' }));
    const dialog = await screen.findByRole('dialog', { name: 'Lier une session à cette PR' });
    const first = (await within(dialog).findAllByRole('button', { name: /Lier la session/ }))[0]!;
    await user.click(first);
    await waitFor(() => expect(calls.some((c) => c.method === 'PUT' && c.path.endsWith(`/pr-links/${PR_ID}`))).toBe(true));
    expect(within(section).queryByText('Aucune session ne travaille sur cette PR.')).toBeNull();
  });
});
