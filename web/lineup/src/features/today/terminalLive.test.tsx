import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { AttentionItem, Overview } from '../../api/overview';
import { FEATURES } from '../../api/about';
import { aboutStore } from '../../shared/assistant';
import { itemWorkStatus } from '../../shared/workStatus';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';
import { itemLink, itemReasonPhrase, offeredOverview } from './todayModel';

const NOW = new Date('2026-11-26T14:35:00Z');
const SESSION = '3f2a9c1e-0000-4000-8000-000000000002';

/** A terminal session waiting there, as `GET /overview?needs_you=1&live=1` lists it (§5.1). */
const TERMINAL: AttentionItem = {
  kind: 'terminal',
  id: SESSION,
  space: 'pro',
  title: 'Fix the importer',
  ref: 'widgets · mac',
  reason: 'permission',
  severity: 1,
  tone: 'pending',
  host: null,
  at: '2026-11-26T14:31:00Z',
  unread: true,
  repo: 'widgets',
  machine: 'mac',
  needs_answer: false,
  informational: true,
  answer_in: 'terminal',
  session_id: SESSION,
  tool: 'Bash',
  version: 'permission|2026-11-26T14:31:00Z',
  seen: false,
  muted: false,
};

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
});

function served(row: AttentionItem = TERMINAL): Overview {
  const overview = clone(fixtures.overview);
  overview.attention = [
    row,
    ...overview.attention.map((item) => ({ ...item, version: `${item.reason}|${item.at ?? ''}`, seen: true, muted: false })),
  ];
  return overview;
}

function hub(overview: Overview = served()) {
  signIn();
  return mockFetch({
    'GET /hub/v1/overview': () => ({ body: overview }),
    'POST /hub/v1/overview/seen': () => ({ body: { seen: [`terminal:${SESSION}`] } }),
  });
}

const attention = () => screen.getByRole('region', { name: 'À traiter' });
const rowOf = (title: string) =>
  [...attention().querySelectorAll('.row')].find((node) => node.querySelector('.row__title')?.textContent === title) as HTMLElement;
const overviewPath = (calls: { path: string }[]) => calls.find((call) => call.path.startsWith('/hub/v1/overview'))?.path ?? '';

describe('Aujourd’hui: a terminal session waiting there', () => {
  it('is asked for with live=1, says why and where to answer, and offers no answer here', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: [...FEATURES] });
    const calls = hub();
    renderApp('/today');
    await screen.findByRole('region', { name: 'À traiter' });
    expect(overviewPath(calls)).toContain('needs_you=1');
    expect(overviewPath(calls)).toContain('live=1');
    const row = rowOf('Fix the importer');
    expect(row).toHaveTextContent('Attend ton accord');
    expect(row).toHaveTextContent(`Réponds sur ${TERMINAL.machine}`);
    expect(within(row).getByRole('img', { name: 'À toi' })).toBeInTheDocument();
    expect(within(row).getByRole('link')).toHaveAttribute('href', `/lineup/session/${SESSION}`);
    // Informational: nothing to allow or deny from the app, only to mark it handled.
    expect(within(row).getAllByRole('button').map((button) => button.getAttribute('aria-label'))).toEqual(['Marquer comme traité']);
  });

  it('is read on every device once opened, as kind terminal', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: [...FEATURES] });
    const calls = hub();
    renderApp('/today');
    await screen.findByRole('region', { name: 'À traiter' });
    await userEvent.click(within(rowOf('Fix the importer')).getByRole('link'));
    await waitFor(() => expect(calls.some((call) => call.method === 'POST')).toBe(true));
    const post = calls.find((call) => call.method === 'POST');
    expect(post?.body).toEqual({ items: [{ kind: 'terminal', id: SESSION, version: TERMINAL.version }] });
  });

  it('shows the muted mark when its computer is muted', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: [...FEATURES] });
    hub(served({ ...TERMINAL, muted: true }));
    renderApp('/today');
    await screen.findByRole('region', { name: 'À traiter' });
    expect(within(rowOf('Fix the importer')).getByRole('img', { name: 'Notifications coupées' })).toBeInTheDocument();
  });

  it('is not asked for from a hub without the live state', async () => {
    aboutStore.set({
      assistant_name: 'Sam',
      languages: ['fr', 'en'],
      features: FEATURES.filter((name) => name !== 'sessions_live_state'),
    });
    const calls = hub(clone(fixtures.overview));
    renderApp('/today');
    await screen.findByRole('region', { name: 'À traiter' });
    expect(overviewPath(calls)).toContain('needs_you=1');
    expect(overviewPath(calls)).not.toContain('live=1');
  });

  it('maps to needs you, words every reason, and goes with the sessions', () => {
    expect(itemWorkStatus(TERMINAL)).toBe('needsYou');
    expect(itemWorkStatus({ ...TERMINAL, tone: 'quiet' })).toBe('needsYou');
    expect(itemReasonPhrase({ ...TERMINAL, reason: 'question' })).toBe('Te pose une question');
    expect(itemReasonPhrase({ ...TERMINAL, reason: 'auth' })).toBe('Connexion requise');
    // A reason this app does not know still says the session waits.
    expect(itemReasonPhrase({ ...TERMINAL, reason: 'something_new' })).toBe('Attend ta réponse');
    expect(itemLink({ ...TERMINAL, session_id: undefined })).toEqual({ to: `/session/${SESSION}` });
    const kept = offeredOverview(served(), (feature) => feature !== 'sessions').attention.map((item) => item.kind);
    expect(kept).not.toContain('terminal');
  });
});
