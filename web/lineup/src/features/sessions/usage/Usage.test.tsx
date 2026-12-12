/**
 * The Claude plan's gauges above Sessions and each session's estimated cost (docs/hub-api.md
 * §8.3, §8.6): the tightest window first, the chip from 80 %, « Usage unavailable » rather
 * than 0, and nothing on a hub without `sessions_usage` or where no computer ever reported.
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { PlanUsage } from '../../../api/sessions';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../../test/renderApp';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { planState, running, usageLine } from './model';

const NOW = new Date('2026-11-26T14:35:00Z');
const at = (hours: number) => new Date(NOW.getTime() + hours * 3_600_000).toISOString();

const usage: PlanUsage = {
  warn_at: 80,
  warning: true,
  machines: [
    {
      machine: 'mac',
      observed_at: at(-0.1),
      source: 'statusline',
      windows: [
        { kind: 'seven_day', used_percentage: 84, resets_at: at(50) },
        { kind: 'five_hour', used_percentage: 31, resets_at: at(2) },
      ],
      warning: true,
    },
    { machine: 'windows', observed_at: at(-30), source: 'stream', windows: [], warning: false },
  ],
  overall: {
    windows: [
      { kind: 'seven_day', used_percentage: 84, resets_at: at(50), machine: 'mac' },
      { kind: 'five_hour', used_percentage: 31, resets_at: at(2), machine: 'mac' },
    ],
  },
};

const counted = {
  input_tokens: 1200,
  output_tokens: 45000,
  cache_read_tokens: 2_000_000,
  cache_write_tokens: 300_000,
  cost_usd: 2.31,
  estimated: true,
  unpriced: false,
  partial: false,
  models: ['claude-opus-5-5'],
  lines_added: 120,
  lines_removed: 40,
};

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function open(path: string, extra: MockRoutes = {}) {
  signIn();
  const page = sessionFixtures.sessions;
  const sessions = { ...page, sessions: page.sessions.map((s, i) => (i === 0 ? { ...s, usage: counted } : s)) };
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: {
      body: { ...sessionFixtures.session, session: { ...sessionFixtures.session.session, usage: counted } },
    },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    'GET /hub/v1/sessions/usage': { body: usage },
    ...extra,
  });
  return { ...renderApp(path), calls };
}

describe('the model', () => {
  it('drops a window past its reset and puts the fullest first', () => {
    const windows = running(
      [
        { kind: 'five_hour', used_percentage: 99, resets_at: at(-1) },
        { kind: 'five_hour', used_percentage: 20, resets_at: at(1) },
        { kind: 'seven_day', used_percentage: 20, resets_at: at(9) },
      ],
      NOW,
    );
    expect(windows.map((w) => w.kind)).toEqual(['seven_day', 'five_hour']);
  });

  it('is off with no computer, unavailable with no running window, never 0', () => {
    expect(planState(null, NOW)).toEqual({ kind: 'off' });
    expect(planState({ ...usage, machines: [] }, NOW)).toEqual({ kind: 'off' });
    expect(planState({ ...usage, overall: null }, NOW)).toEqual({ kind: 'unavailable' });
    expect(planState(usage, NOW)).toMatchObject({ kind: 'windows', warning: true });
  });

  it('reads a session’s cost and lines, and nothing from an older hub', () => {
    expect(usageLine(counted)).toEqual({ cost: '≈ $2.31', lines: '+120 −40' });
    expect(usageLine(undefined)).toBeNull();
    expect(usageLine({ ...counted, cost_usd: null, unpriced: true, lines_added: 0, lines_removed: 0 })).toEqual({
      cost: 'cost unknown',
      lines: null,
    });
  });
});

describe('the plan above Sessions', () => {
  it('shows the tightest window first, its reset and the chip from 80 %', async () => {
    open('/sessions');
    const strip = await screen.findByRole('region', { name: 'Claude plan' });
    const meters = within(strip).getAllByRole('meter');
    expect(meters[0]).toHaveAccessibleName(/^Week: 84% used, resets /);
    expect(meters[1]).toHaveAccessibleName(/^5-hour window: 31% used, resets at /);
    expect(within(strip).getByText('Near limit')).toBeInTheDocument();
  });

  it('lists each computer on demand, one without a running window as unavailable', async () => {
    open('/sessions');
    const strip = await screen.findByRole('region', { name: 'Claude plan' });
    await userEvent.click(within(strip).getByRole('button', { expanded: false }));
    const computers = within(strip).getByRole('list', { name: 'By computer' });
    const rows = within(computers).getAllByRole('listitem');
    expect(rows[0]).toHaveTextContent('mac');
    expect(rows[1]).toHaveTextContent('windows');
    expect(rows[1]).toHaveTextContent('Usage unavailable');
    expect(rows[1]).toHaveTextContent('session started from Lineup');
  });

  it('says « Usage unavailable » when no window is running, never 0', async () => {
    open('/sessions', { 'GET /hub/v1/sessions/usage': { body: { ...usage, overall: null, warning: false } } });
    expect(await screen.findByText('Usage unavailable')).toBeInTheDocument();
    expect(screen.queryByRole('meter')).toBeNull();
    expect(screen.queryByText(/0%/)).toBeNull();
  });

  it('shows nothing when no computer ever reported', async () => {
    open('/sessions', { 'GET /hub/v1/sessions/usage': { body: { ...usage, machines: [], overall: null } } });
    await screen.findAllByText('Fix the statement importer dates');
    await waitFor(() => expect(screen.queryByRole('region', { name: 'Claude plan' })).toBeNull());
    expect(screen.queryByText('Usage unavailable')).toBeNull();
  });

  it('shows nothing and asks nothing on a hub without the feature', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions'] });
    const { calls } = open('/sessions');
    await screen.findAllByText('Fix the statement importer dates');
    expect(screen.queryByRole('region', { name: 'Claude plan' })).toBeNull();
    expect(calls.some((call) => call.path === '/hub/v1/sessions/usage')).toBe(false);
  });
});

describe('a session’s cost', () => {
  it('shows the estimated cost and the lines on the row and in the transcript', async () => {
    open(`/session/${SESSION_ID}`);
    const costs = await screen.findAllByText('≈ $2.31');
    expect(costs[0]).toHaveAttribute('title', expect.stringMatching(/Estimated/));
    expect(await screen.findByText('≈ $2.31 · +120 −40')).toBeInTheDocument();
  });
});
