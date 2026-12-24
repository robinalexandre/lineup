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
import { planState, quotaPartial, running, shareText, usageLine } from './model';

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

const shared = {
  ...counted,
  quota: { seven_day: { share: 4.2, partial: false }, five_hour: { share: 12.4, partial: false } },
};

beforeEach(() => {
  window.localStorage.setItem('lineup.sessions.overview', 'open');
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function open(path: string, extra: MockRoutes = {}, sessionUsage: typeof counted = counted) {
  signIn();
  const page = sessionFixtures.sessions;
  const sessions = { ...page, sessions: page.sessions.map((s, i) => (i === 0 ? { ...s, usage: sessionUsage } : s)) };
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: {
      body: { ...sessionFixtures.session, session: { ...sessionFixtures.session.session, usage: sessionUsage } },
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

  it('reads a session’s API equivalent and lines, and nothing from an older hub', () => {
    expect(usageLine(counted)).toEqual({ quota: [], cost: '≈ $2.31 API equivalent', lines: '+120 −40' });
    expect(usageLine(undefined)).toBeNull();
    expect(usageLine({ ...counted, cost_usd: null, unpriced: true, lines_added: 0, lines_removed: 0 })).toEqual({
      quota: [],
      cost: 'API equivalent unknown',
      lines: null,
    });
  });

  it('leads with the weekly share, adds the 5-hour one while it is the tightest', () => {
    expect(usageLine(shared)?.quota).toEqual(['≈ 4.2% of weekly quota']);
    expect(usageLine(shared, 'seven_day')?.quota).toEqual(['≈ 4.2% of weekly quota']);
    expect(usageLine(shared, 'five_hour')?.quota).toEqual(['≈ 4.2% of weekly quota', '≈ 12% of 5-hour quota']);
    const fiveHourOnly = { ...counted, quota: { five_hour: { share: 0.4, partial: false } } };
    expect(usageLine(fiveHourOnly)?.quota).toEqual(['≈ 0.4% of 5-hour quota']);
  });

  it('never shows a share no reading covered, and never claims more precision than it has', () => {
    expect(usageLine({ ...counted, quota: null })?.quota).toEqual([]);
    expect(usageLine({ ...counted, quota: {} })?.quota).toEqual([]);
    expect(shareText(0.03)).toBe('< 0.1%');
    expect(shareText(0)).toBe('≈ 0%');
    expect(shareText(12.4)).toBe('≈ 12%');
    expect(quotaPartial(shared)).toBe(false);
    expect(quotaPartial({ ...counted, quota: { seven_day: { share: 1, partial: true } } })).toBe(true);
  });
});

describe('the plan above Sessions', () => {
  it('stays behind one row that says what warns, and remembers it was opened', async () => {
    window.localStorage.removeItem('lineup.sessions.overview');
    open('/sessions');
    const row = await screen.findByRole('button', { name: /Usage and computers/ });
    await waitFor(() => expect(row).toHaveTextContent('Claude plan · Near limit'));
    expect(row).toHaveAttribute('aria-expanded', 'false');
    expect(screen.queryByRole('region', { name: 'Claude plan' })).toBeNull();
    await userEvent.click(row);
    expect(screen.getByRole('region', { name: 'Claude plan' })).toBeInTheDocument();
    expect(window.localStorage.getItem('lineup.sessions.overview')).toBe('open');
  });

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

describe('the Codex plan beside Claude’s', () => {
  const codex: PlanUsage = {
    warn_at: 80,
    warning: true,
    machines: [
      {
        machine: 'mac',
        observed_at: at(-0.1),
        source: 'codex',
        windows: [
          { kind: 'five_hour', used_percentage: 92, resets_at: at(1) },
          { kind: 'seven_day', used_percentage: 40, resets_at: at(60) },
        ],
        warning: true,
      },
    ],
    overall: {
      windows: [
        { kind: 'five_hour', used_percentage: 92, resets_at: at(1), machine: 'mac' },
        { kind: 'seven_day', used_percentage: 40, resets_at: at(60), machine: 'mac' },
      ],
    },
  };

  it('shows its own strip under Claude’s, with its gauges and chip', async () => {
    open('/sessions', { 'GET /hub/v1/sessions/usage': { body: { ...usage, codex } } });
    const strip = await screen.findByRole('region', { name: 'Codex plan' });
    const meters = within(strip).getAllByRole('meter');
    expect(meters[0]).toHaveAccessibleName(/^5-hour window: 92% used, resets at /);
    expect(meters[1]).toHaveAccessibleName(/^Week: 40% used, resets /);
    expect(within(strip).getByText('Near limit')).toBeInTheDocument();
    const claude = screen.getByRole('region', { name: 'Claude plan' });
    expect(within(claude).getAllByRole('meter')[0]).toHaveAccessibleName(/^Week: 84% used/);
  });

  it('shows nothing of Codex on a hub that does not report it', async () => {
    open('/sessions');
    await screen.findByRole('region', { name: 'Claude plan' });
    expect(screen.queryByRole('region', { name: 'Codex plan' })).toBeNull();
  });

  it('reads Codex when only Codex reported', async () => {
    const onlyCodex = { ...usage, machines: [], overall: null, warning: false, codex };
    open('/sessions', { 'GET /hub/v1/sessions/usage': { body: onlyCodex } });
    expect(await screen.findByRole('region', { name: 'Codex plan' })).toBeInTheDocument();
    expect(screen.queryByRole('region', { name: 'Claude plan' })).toBeNull();
  });
});

describe('a session’s share and API equivalent', () => {
  it('labels the dollar figure an API equivalent, never a bill', async () => {
    open(`/session/${SESSION_ID}`);
    const costs = await screen.findAllByText('≈ $2.31 API equivalent');
    for (const cost of costs) expect(cost).toHaveAttribute('title', expect.stringMatching(/your plan doesn’t bill per session/));
    expect(screen.getAllByText('+120 −40').length).toBeGreaterThan(0);
    expect(screen.queryByText(/of weekly quota/)).toBeNull();
  });

  it('leads the row with the weekly share, the API equivalent after it', async () => {
    window.localStorage.setItem('lineup.sessions.grouped', '1');
    open('/sessions', {}, shared);
    const share = await screen.findByText('≈ 4.2% of weekly quota');
    expect(share).toHaveAttribute('title', expect.stringMatching(/^Estimate: /));
    const line = share.parentElement!;
    expect(line.firstElementChild).toBe(share);
    expect(within(line).getByText('≈ $2.31 API equivalent')).toBeInTheDocument();
    // The week is the tightest window here: the 5-hour share stays in the session's info.
    expect(screen.queryByText(/of 5-hour quota/)).toBeNull();
  });

  it('adds the 5-hour share while that window is the tightest', async () => {
    window.localStorage.setItem('lineup.sessions.grouped', '1');
    const tight: PlanUsage = {
      ...usage,
      overall: { windows: [{ kind: 'five_hour', used_percentage: 92, resets_at: at(2), machine: 'mac' }] },
    };
    open('/sessions', { 'GET /hub/v1/sessions/usage': { body: tight } }, shared);
    expect(await screen.findByText('≈ 12% of 5-hour quota')).toBeInTheDocument();
    expect(screen.getByText('≈ 4.2% of weekly quota')).toBeInTheDocument();
  });

  it('explains both figures in the session’s info', async () => {
    open(`/session/${SESSION_ID}`, {}, shared);
    await userEvent.click(await screen.findByRole('button', { name: 'Session info' }));
    const info = document.querySelector<HTMLElement>('dl.transcript-info')!;
    expect(within(info).getByText('Public API price for these tokens; your plan doesn’t bill per session.')).toBeInTheDocument();
    expect(within(info).getByText(/^Estimate: how much the plan’s gauge rose/)).toBeInTheDocument();
    expect(within(info).getByText('≈ 12% of 5-hour quota')).toBeInTheDocument();
  });
});
