/** A computer's agents on its Settings › Devices page (docs/hub-api.md §8.18, `computers_clis`). */

import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readAgentClis } from '../../../api/agentClis';
import type { ComputerStatus } from '../../../api/sessions';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../../test/renderApp';
import { checkLine, fixLine } from './AgentClis';

const NOW = new Date('2026-12-15T10:00:00Z');
const ROUTE = '/hub/v1/sessions/computers/mac/agent-clis';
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
  runner_version: '1.15',
  needs_update: [],
  state: 'online',
  last_seen_at: NOW.toISOString(),
  runner_online: true,
  wake: false,
  sleep: null,
};

const claude = {
  id: 'claude',
  installed: true,
  version: '2.1.5',
  latest: '2.2.0',
  outdated: true,
  signed_in: true,
  can_update: true,
  supports: ['live', 'plan'],
};
const codex = { id: 'codex', installed: true, version: '0.46.0', latest: '0.46.0', outdated: false, signed_in: false, can_update: false, supports: [] };

const view = (extra: object = {}) => ({
  machine: 'mac',
  runner: 'ready',
  update: 'on',
  auto: 'off',
  reported_at: NOW.toISOString(),
  clis: [claude, codex],
  checked_at: null,
  checks: [],
  logged_at: null,
  log: [],
  requests: [],
  ...extra,
});

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
  aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'computers_status', 'computers_clis'] });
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

describe('the agents of a computer', () => {
  it('shows each program with its version, latest, sign-in and what it can do', async () => {
    open(view());
    const section = (await screen.findByText('Claude Code')).closest('section')!;
    expect(section).toHaveTextContent('Version 2.1.5 · latest: 2.2.0 · An update exists · Signed in');
    expect(section).toHaveTextContent('Can do here: live replies, plan');
    expect(section).toHaveTextContent('Version 0.46.0 · Up to date · Not signed in');
    expect(section).toHaveTextContent('This agent has no update command');
    expect(within(section).getAllByRole('button', { name: 'Update' })).toHaveLength(1);
  });

  it('names every agent, never its raw id', async () => {
    const other = (id: string) => ({ ...codex, id });
    open(view({ clis: ['gemini', 'opencode', 'copilot', 'cursor'].map(other) }));
    for (const name of ['Gemini CLI', 'OpenCode', 'GitHub Copilot CLI', 'Cursor CLI']) {
      expect(await screen.findByText(name)).toBeInTheDocument();
    }
    expect(screen.queryByText('opencode')).toBeNull();
  });

  it('asks before updating and sends the confirmation', async () => {
    const { calls } = open(view(), {
      [`POST ${ROUTE}/claude/update`]: { status: 202, body: { request: { id: 'cl_1', kind: 'update', target: 'claude', state: 'queued' } } },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Update' }));
    const dialog = await screen.findByRole('alertdialog');
    expect(dialog).toHaveTextContent('Update Claude Code?');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Update' }));
    const sent = calls.find((call) => call.method === 'POST' && call.path === `${ROUTE}/claude/update`);
    expect(sent?.body).toEqual({ confirmed: true });
  });

  it('says the computer’s switch is off and offers no update', async () => {
    open(view({ update: 'off' }));
    expect(await screen.findByText(/Updating from the app is off on this computer: run session_remote\.py clis allow there\./)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Update' })).toBeDisabled();
  });

  it('says why a program could not be updated', async () => {
    open(view({ requests: [{ id: 'cl_1', kind: 'update', target: 'claude', state: 'refused', code: 'busy' }] }));
    expect(await screen.findByText('A session is running: try again when it ends.')).toBeInTheDocument();
  });

  it('shows the checks each with how to fix it', async () => {
    open(
      view({
        checked_at: NOW.toISOString(),
        checks: [
          { id: 'git', status: 'ok' },
          { id: 'tool', status: 'fail', subject: 'widgets:pnpm' },
        ],
      }),
    );
    const section = (await screen.findByRole('heading', { name: 'Checks' })).closest('section')!;
    expect(section).toHaveTextContent('Git is installed');
    expect(section).toHaveTextContent('pnpm for widgets');
    expect(section).toHaveTextContent('Install pnpm on this computer.');
  });

  it('is absent from a hub without the feature', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'computers_status'] });
    open(view());
    await screen.findByRole('heading', { name: 'mac', level: 1 });
    expect(screen.queryByText('Agents on this computer')).not.toBeInTheDocument();
  });
});

describe('what the app reads', () => {
  it('keeps yes, no and unknown apart and drops what it does not know', () => {
    const read = readAgentClis({ runner: 'weird', clis: [{ ...claude, signed_in: 'x' }, { id: '' }], checks: [{ id: 'git', status: 'nope' }] });
    expect(read.runner).toBe('none');
    expect(read.clis).toHaveLength(1);
    expect(read.clis[0]!.signed_in).toBeNull();
    expect(read.checks[0]!.status).toBe('warn');
  });

  it('words a check and its fix', () => {
    expect(checkLine({ id: 'disk', status: 'warn', subject: null, value: 900 })).toBe('Free disk space: 900 MB');
    expect(fixLine({ id: 'agent_signed_in', status: 'fail', subject: 'codex', value: null })).toBe('Sign in on this computer: codex login.');
    expect(fixLine({ id: 'git', status: 'ok', subject: null, value: null })).toBeNull();
  });
});
