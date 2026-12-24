/**
 * The agents' stats card above Sessions (docs/hub-api.md §8.27, `sessions_stats`): agent time,
 * sessions started from the app and PRs opened by sessions, per week, computer and repository,
 * with what is counted said in words, and nothing on a hub without the feature.
 */

import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readSessionStats } from '../../../api/sessionStats';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../../test/renderApp';
import { sessionFixtures } from '../testFixtures';
import { durationText, weekText } from './StatsCard';

const NOW = new Date('2026-12-01T09:00:00Z');

const stats = {
  since: '2026-11-23T00:00:00Z',
  weeks: [
    { start: '2026-11-23', agent_seconds: 7500, sessions: 3, prs: 1 },
    { start: '2026-11-30', agent_seconds: 1200, sessions: 1, prs: 0 },
  ],
  totals: { agent_seconds: 8700, sessions: 4, prs: 1 },
  machines: [{ machine: 'mac', agent_seconds: 8700, sessions: 4, prs: 1 }],
  repos: [
    { repo: 'widgets', space: 'perso', agent_seconds: 6000, sessions: 3, prs: 1 },
    { repo: 'secret', space: 'pro', agent_seconds: 2700, sessions: 1, prs: 0 },
  ],
  repos_left: 2,
  idle_gap_seconds: 600,
  space: 'all',
};

beforeEach(() => {
  window.localStorage.setItem('lineup.sessions.overview', 'open');
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
  aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'sessions_stats'] });
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function open(extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    'GET /hub/v1/sessions/stats': { body: stats },
    ...extra,
  });
  return { ...renderApp('/sessions'), calls };
}

/** The query of each call to the stats route. */
const asks = (calls: { path: string }[]) =>
  calls
    .filter((call) => call.path.startsWith('/hub/v1/sessions/stats'))
    .map((call) => Object.fromEntries(new URL(call.path, 'http://localhost').searchParams));

describe('the stats card', () => {
  it('stays closed until it is opened, then counts per week, computer and repository', async () => {
    const { calls } = open();
    const toggle = await screen.findByRole('button', { name: 'Agent activity' });
    expect(asks(calls)).toEqual([]);
    await userEvent.click(toggle);
    const card = (await screen.findByText('Sessions started from the app')).closest('section')!;
    expect(card).toHaveTextContent('Agent time');
    expect(card).toHaveTextContent('2 h 25');
    expect(card).toHaveTextContent('PRs opened by sessions');
    expect(card).toHaveTextContent('Week of Nov 30');
    expect(card).toHaveTextContent('Week of Nov 23');
    expect(card).toHaveTextContent('mac');
    expect(card).toHaveTextContent('widgets');
    expect(card).toHaveTextContent('secret · confidential');
    expect(card).toHaveTextContent('And 2 more repositories.');
    expect(asks(calls)).toContainEqual({ weeks: '8', space: 'all' });
  });

  it('says what is counted and that idle time is not', async () => {
    open();
    await userEvent.click(await screen.findByRole('button', { name: 'Agent activity' }));
    const note = await screen.findByText(/Agent time: from each message of the session/);
    expect(note).toHaveTextContent('Gaps longer than 10 min');
    expect(note).toHaveTextContent('Weeks start on Monday, in UTC');
    expect(note).toHaveTextContent('nothing more is sent');
  });

  it('asks for another period', async () => {
    const { calls } = open();
    await userEvent.click(await screen.findByRole('button', { name: 'Agent activity' }));
    await userEvent.selectOptions(await screen.findByRole('combobox', { name: 'Weeks shown' }), '26');
    await screen.findByText('Sessions started from the app');
    expect(asks(calls)).toContainEqual({ weeks: '26', space: 'all' });
  });

  it('says there is nothing to count rather than showing zeros', async () => {
    const none = { ...stats, weeks: [], totals: { agent_seconds: 0, sessions: 0, prs: 0 }, machines: [], repos: [], repos_left: 0 };
    open({ 'GET /hub/v1/sessions/stats': { body: none } });
    await userEvent.click(await screen.findByRole('button', { name: 'Agent activity' }));
    expect(await screen.findByText('Nothing to count over this period.')).toBeInTheDocument();
  });

  it('says it failed and offers to try again', async () => {
    open({ 'GET /hub/v1/sessions/stats': { status: 500, body: { code: 'boom', detail: 'no' } } });
    await userEvent.click(await screen.findByRole('button', { name: 'Agent activity' }));
    const failure = await screen.findByText(/The statistics do not load\./);
    expect(within(failure).getByRole('button', { name: 'Try again' })).toBeInTheDocument();
  });

  it('is absent from a hub without the feature', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions'] });
    open();
    await screen.findByRole('heading', { name: 'Sessions', level: 1, hidden: true });
    expect(screen.queryByRole('button', { name: 'Agent activity' })).not.toBeInTheDocument();
  });
});

describe('what the app reads', () => {
  it('writes times as hours and minutes, never idle seconds', () => {
    expect(durationText(0)).toBe('0 min');
    expect(durationText(59)).toBe('1 min');
    expect(durationText(3600)).toBe('1 h 00');
    expect(durationText(7500)).toBe('2 h 05');
    expect(durationText(-5)).toBe('0 min');
  });

  it('names a week by its Monday, in UTC', () => {
    expect(weekText('2026-11-23')).toBe('Week of Nov 23');
    expect(weekText('not a date')).toBe('not a date');
  });

  it('keeps what it knows and drops the rest', () => {
    const read = readSessionStats({
      weeks: [{ start: '2026-11-23', agent_seconds: 'x', sessions: 2.4 }, { agent_seconds: 5 }],
      totals: { agent_seconds: -3, sessions: 1, prs: null },
      machines: [{ machine: 'mac', agent_seconds: 60 }, { agent_seconds: 1 }],
      repos: [{ repo: null, space: 'perso', agent_seconds: 1 }, { repo: 'a', space: 'weird', agent_seconds: 2 }],
    });
    expect(read.weeks).toEqual([{ start: '2026-11-23', agent_seconds: 0, sessions: 2, prs: 0 }]);
    expect(read.totals).toEqual({ agent_seconds: 0, sessions: 1, prs: 0 });
    expect(read.machines).toHaveLength(1);
    expect(read.repos.map((r) => [r.repo, r.space])).toEqual([
      [null, 'perso'],
      ['a', 'pro'],
    ]);
    expect(read.idle_gap_seconds).toBe(600);
  });
});
