import { screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { CiWatchEvent, CiWatchState } from '../../api/ciWatch';
import type { SessionSummary } from '../../api/overview';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';
import { eventLine } from './ciWatch';
import { SESSION_ID, sessionFixtures } from './testFixtures';

const API = '/hub/v1';
const PR = { repo: 'acme/widgets', number: 412, url: 'https://github.com/acme/widgets/pull/412', id: 'widgets-412-117f2240', status: 'open', title: 'fix' };
const event = (change: Partial<CiWatchEvent>): CiWatchEvent => ({ id: 1, at: '2026-12-15T10:00:00Z', kind: 'check_failed', ...change });

const state = (enabled: boolean, events: CiWatchEvent[]): CiWatchState => ({
  watch: { enabled, max_attempts: 2, attempts: 1, since: null, stopped: null, has_open_pr: true },
  events,
});

describe('the lines of a PR’s news', () => {
  it('say each kind in the app’s own words, the host’s names as text', () => {
    expect(eventLine(event({ check: 'build' }))).toContain('build');
    expect(eventLine(event({ kind: 'review', verdict: 'approved', author: 'jane' }))).toContain('jane');
    expect(eventLine(event({ kind: 'review', verdict: 'commented', count: 2 }))).toContain('2');
    expect(eventLine(event({ kind: 'auto_send', check: 'build', attempt: 1, max_attempts: 2 }))).toContain('1');
    expect(eventLine(event({ kind: 'auto_stop', reason: 'cap_reached' }))).toContain('plafond');
  });
});

describe('the strip above a session’s transcript', () => {
  beforeEach(() => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: ['sessions', 'sessions_ci_watch'] });
  });
  afterEach(() => vi.unstubAllGlobals());

  function open(answer: CiWatchState) {
    signIn();
    const session = { ...sessionFixtures.session, session: { ...sessionFixtures.session.session, prs: [PR] as SessionSummary['prs'] } };
    const calls = mockFetch({
      [`GET ${API}/overview`]: { body: fixtures.overview },
      [`GET ${API}/sessions`]: { body: sessionFixtures.sessions },
      [`GET ${API}/sessions/facets`]: { body: sessionFixtures.facets },
      [`GET ${API}/sessions/${SESSION_ID}`]: { body: session },
      [`GET ${API}/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
      [`GET ${API}/sessions/${SESSION_ID}/ci-watch`]: { body: answer },
      [`PUT ${API}/sessions/${SESSION_ID}/ci-watch`]: { body: state(false, answer.events) },
    });
    return { ...renderApp(`/session/${SESSION_ID}`), calls, user: userEvent.setup() };
  }

  it('shows the latest line and lets the switch be turned off, never on', async () => {
    const { user, calls } = open(state(true, [event({ check: 'build' })]));
    expect((await screen.findAllByText(/build/)).length).toBeGreaterThan(0);
    const toggle = screen.getByRole('switch');
    await user.click(toggle);
    await vi.waitFor(() => expect(calls.some((call) => call.method === 'PUT')).toBe(true));
  });

  it('keeps the switch disabled while it is off', async () => {
    open(state(false, [event({ kind: 'checks_passed' })]));
    const toggle = await screen.findByRole('switch');
    expect((toggle as HTMLInputElement).disabled).toBe(true);
  });
});
