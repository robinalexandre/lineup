/** A computer's accounts per agent on its Settings › Devices page (docs/hub-api.md §8.27, `computers_accounts`). */

import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readAgentAccounts } from '../../../api/agentAccounts';
import type { ComputerStatus } from '../../../api/sessions';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../../test/renderApp';
import { eventText } from './AgentAccounts';

const NOW = new Date('2026-12-16T10:00:00Z');
const ROUTE = '/hub/v1/sessions/computers/mac/agent-accounts';
const GIB = 2 ** 30;

const mac: ComputerStatus = {
  machine: 'mac',
  os: 'macos',
  observed_at: NOW.toISOString(),
  battery: null,
  cpu: { percent: 10, cores: 8 },
  memory: { total: 16 * GIB, available: 8 * GIB },
  disk: { total: 500 * GIB, free: 200 * GIB },
  uptime_seconds: 86400,
  warnings: [],
  running: false,
  uploader_version: '1.7',
  runner_version: '1.23',
  needs_update: [],
  state: 'online',
  last_seen_at: NOW.toISOString(),
  runner_online: true,
  wake: false,
  sleep: null,
};

const own = { id: 'default', label: null, active: true, signed_in: true, limited_until: null };
const work = { id: 'work', label: 'Work', active: false, signed_in: false, limited_until: null };

const view = (extra: object = {}) => ({
  machine: 'mac',
  runner: 'ready',
  reported_at: NOW.toISOString(),
  auto: false,
  agents: [{ agent: 'claude', accounts: [own, work] }],
  events: [],
  requests: [],
  ...extra,
});

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
  aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'computers_status', 'computers_accounts'] });
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function open(body: unknown, extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/sessions/computers': { body: { computers: [mac] } },
    [`GET ${ROUTE}`]: { body },
    ...extra,
  });
  return { ...renderApp('/settings/devices/mac'), calls };
}

describe('the accounts of a computer', () => {
  it('lists each agent’s accounts with the one in use and who is signed in', async () => {
    open(view());
    const claude = (await screen.findByRole('heading', { name: 'Claude Code: accounts' })).closest('section')!;
    expect(claude).toHaveTextContent('The computer’s own account');
    expect(claude).toHaveTextContent('Signed in');
    expect(claude).toHaveTextContent('Used for the next runs');
    expect(claude).toHaveTextContent('Work');
    expect(claude).toHaveTextContent('Not signed in');
    expect(within(claude).getAllByRole('button').map((b) => b.textContent)).toEqual(['Use this one']);
  });

  it('switches on a trusted device and says it applies from the next run', async () => {
    const answer = { status: 202, body: { request: { id: 'ac_1', kind: 'switch', target: 'claude:work', state: 'queued' } } };
    const { calls } = open(view(), { [`POST ${ROUTE}/switch`]: answer });
    expect(await screen.findByText(/a running session keeps its account/)).toBeInTheDocument();
    await userEvent.click(await screen.findByRole('button', { name: 'Use this one' }));
    const sent = calls.find((call) => call.method === 'POST' && call.path === `${ROUTE}/switch`);
    expect(sent?.body).toEqual({ agent: 'claude', account: 'work' });
  });

  it('says why a switch was refused', async () => {
    open(view({ requests: [{ id: 'ac_1', kind: 'switch', target: 'claude:work', state: 'refused', code: 'not_found' }] }));
    expect(await screen.findByText('That account is no longer declared: refresh.')).toBeInTheDocument();
  });

  it('shows a held account and the automatic switch as the computer set it', async () => {
    const held = { ...work, limited_until: new Date(NOW.getTime() + 3_600_000).toISOString() };
    open(view({ auto: true, agents: [{ agent: 'claude', accounts: [own, held] }] }));
    expect(await screen.findByText(/Limit reached, resets at/)).toBeInTheDocument();
    expect(screen.getByText(/Automatic switch: on\./)).toBeInTheDocument();
  });

  it('tells how to turn the automatic switch on, since only the computer can', async () => {
    open(view());
    expect(await screen.findByText(/Automatic switch: off\. To turn it on, run session_remote\.py accounts auto on on the computer\./)).toBeInTheDocument();
  });

  it('says only the computer’s own account is declared, and how to add another', async () => {
    open(view({ agents: [{ agent: 'claude', accounts: [own] }] }));
    expect(await screen.findByText(/Only the computer’s own account is declared\./)).toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: 'Claude Code: accounts' })).not.toBeInTheDocument();
  });

  it('shows the automatic switches the computer made, named by label', async () => {
    const event = { at: new Date(NOW.getTime() - 3_600_000).toISOString(), kind: 'auto_switch', agent: 'claude', from: 'default', to: 'work', resets_at: null };
    open(view({ events: [event] }));
    expect(await screen.findByText(/Claude Code reached its limit on The computer’s own account, the next runs use Work\./)).toBeInTheDocument();
  });

  it('is absent from a hub without the feature', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'computers_status'] });
    open(view());
    await screen.findByRole('heading', { name: 'mac', level: 1 });
    expect(screen.queryByText('Accounts')).not.toBeInTheDocument();
  });

  it('is told in words that an old runner cannot', async () => {
    open(view({ runner: 'needs_update', agents: [], reported_at: null }));
    expect(await screen.findByText(/too old to read its accounts/)).toBeInTheDocument();
    const section = screen.getByRole('heading', { name: 'Accounts' }).closest('section')!;
    expect(within(section).getByRole('button', { name: 'Refresh' })).toBeDisabled();
  });
});

describe('what the app reads', () => {
  it('drops what it does not know and keeps the rest', () => {
    const read = readAgentAccounts({
      runner: 'weird',
      auto: 'yes',
      agents: [
        { agent: 'claude', accounts: [{ id: 'work', label: 'Work', signed_in: 'maybe', active: true }, { label: 'no id' }, 7] },
        { agent: 'codex', accounts: [] },
        { accounts: [{ id: 'x' }] },
      ],
      events: [{ at: '2026-12-16T09:00:00Z', kind: 'weird' }, { kind: 'auto_switch' }],
    });
    expect(read.runner).toBe('none');
    expect(read.auto).toBeNull();
    expect(read.agents).toEqual([{ agent: 'claude', accounts: [{ id: 'work', label: 'Work', active: true, signed_in: null, limited_until: null }] }]);
    expect(read.events).toMatchObject([{ kind: 'other', from: null }]);
  });

  it('names an event with the labels and never writes an unknown one', () => {
    const agents = [{ agent: 'claude', accounts: [own, work] }];
    const at = new Date(NOW.getTime() - 60_000).toISOString();
    const stuck = { at, kind: 'no_account' as const, agent: 'claude', from: 'work', to: null, resets_at: null };
    expect(eventText(stuck, agents, NOW)).toMatch(/Claude Code reached its limit on Work, no other account is available\./);
    expect(eventText({ ...stuck, kind: 'other' }, agents, NOW)).toBeNull();
  });
});
