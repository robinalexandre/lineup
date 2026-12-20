/** A computer's MCP servers and skills on its Settings › Devices page (docs/hub-api.md §8.23, `computers_mcp`). */

import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readAgentMcp, readRightsMcp } from '../../../api/agentMcp';
import type { ComputerStatus } from '../../../api/sessions';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../../test/renderApp';
import { scopeGroups } from './AgentMcp';

const NOW = new Date('2026-12-16T10:00:00Z');
const ROUTE = '/hub/v1/sessions/computers/mac/agent-mcp';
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
  runner_version: '1.22',
  needs_update: [],
  state: 'online',
  last_seen_at: NOW.toISOString(),
  runner_online: true,
  wake: false,
  sleep: null,
};

const notes = { agent: 'claude', name: 'notes', scope: 'user', folder: null, origin: '~/.claude.json', transport: 'stdio', health: 'ok', off: false };
const tracker = { agent: 'claude', name: 'tracker', scope: 'project', folder: 'widgets', origin: '.mcp.json', transport: 'http', health: 'missing_program', off: true };
const search = { agent: 'codex', name: 'search', scope: 'user', folder: null, origin: '~/.codex/config.toml', transport: 'http', health: 'ok', off: false };

const view = (extra: object = {}) => ({
  machine: 'mac',
  runner: 'ready',
  allow: 'on',
  reported_at: NOW.toISOString(),
  servers: [notes, tracker, search],
  skills: [
    { agent: 'claude', name: 'review', scope: 'user', folder: null, origin: '~/.claude/skills' },
    { agent: 'claude', name: 'ship', scope: 'project', folder: 'widgets', origin: '.claude/skills' },
  ],
  truncated: false,
  requests: [],
  ...extra,
});

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
  aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'computers_status', 'computers_mcp'] });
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

describe('the MCP servers and skills of a computer', () => {
  it('lists them by agent and place, with where each comes from', async () => {
    open(view());
    const claude = (await screen.findByRole('heading', { name: 'Claude Code: MCP servers and skills' })).closest('section')!;
    expect(claude).toHaveTextContent('notes');
    expect(claude).toHaveTextContent('stdio · Program found · from ~/.claude.json');
    expect(claude).toHaveTextContent('Folder widgets');
    expect(claude).toHaveTextContent('tracker');
    expect(claude).toHaveTextContent('Program not found · from .mcp.json');
    expect(claude).toHaveTextContent('Off for the app’s sessions');
    expect(claude).toHaveTextContent('Yours: review');
    expect(claude).toHaveTextContent('Folder widgets: ship');
    const codex = screen.getByRole('heading', { name: 'Codex: MCP servers and skills' }).closest('section')!;
    expect(codex).toHaveTextContent('search');
  });

  it('turns a server off on a trusted device and back on', async () => {
    const answer = { status: 202, body: { request: { id: 'mc_1', kind: 'set', target: 'claude:notes:off', state: 'queued' } } };
    const { calls } = open(view(), { [`POST ${ROUTE}/servers`]: answer });
    const claude = (await screen.findByRole('heading', { name: 'Claude Code: MCP servers and skills' })).closest('section')!;
    const buttons = within(claude).getAllByRole('button');
    expect(buttons.map((b) => b.textContent)).toEqual(['Check', 'Turn off', 'Check', 'Turn on']);
    await userEvent.click(buttons[1]!);
    const sent = calls.find((call) => call.method === 'POST' && call.path === `${ROUTE}/servers`);
    expect(sent?.body).toEqual({ agent: 'claude', name: 'notes', off: true });
  });

  it('checks one server on a tap, naming only the server and its folder, and shows the word that came back', async () => {
    const answer = { status: 202, body: { request: { id: 'mc_2', kind: 'health', target: 'claude:widgets:tracker', state: 'queued' } } };
    const { calls } = open(view({ probe: 'on', servers: [notes, { ...tracker, checked: { state: 'sign_in', at: NOW.toISOString() } }] }), {
      [`POST ${ROUTE}/health`]: answer,
    });
    const claude = (await screen.findByRole('heading', { name: 'Claude Code: MCP servers and skills' })).closest('section')!;
    expect(claude).toHaveTextContent('Checked: sign-in needed');
    await userEvent.click(within(claude).getAllByRole('button', { name: 'Check' })[1]!);
    const sent = calls.find((call) => call.method === 'POST' && call.path === `${ROUTE}/health`);
    expect(sent?.body).toEqual({ agent: 'claude', name: 'tracker', folder: 'widgets' });
  });

  it('says a computer that does not start servers is asked nothing', async () => {
    open(view({ probe: 'off' }));
    expect(await screen.findByText(/run session_remote\.py mcp --health allow there/)).toBeInTheDocument();
    for (const button of screen.getAllByRole('button', { name: 'Check' })) expect(button).toBeDisabled();
  });

  it('says why a check was refused', async () => {
    open(view({ probe: 'on', requests: [{ id: 'mc_3', kind: 'health', target: 'claude:widgets:tracker', state: 'refused', code: 'untrusted' }] }));
    expect(await screen.findByText(/may come from a fork, or git cannot vouch for it: nothing is started there/)).toBeInTheDocument();
  });

  it('says why a server a repository defines cannot be checked', async () => {
    open(view({ probe: 'on', requests: [{ id: 'mc_4', kind: 'health', target: 'claude:widgets:tracker', state: 'refused', code: 'not_approved' }] }));
    expect(await screen.findByText(/your own agent has not approved it for this folder/)).toBeInTheDocument();
  });

  it('says the computer’s switch is denied and offers no change', async () => {
    open(view({ allow: 'off' }));
    expect(await screen.findByText(/Turning a server off from the app is denied on this computer: run session_remote\.py mcp allow there\./)).toBeInTheDocument();
    for (const button of screen.getAllByRole('button', { name: /Turn o/ })) expect(button).toBeDisabled();
  });

  it('says why a change was refused', async () => {
    open(view({ requests: [{ id: 'mc_1', kind: 'set', target: 'claude:notes:off', state: 'refused', code: 'not_found' }] }));
    expect(await screen.findByText('That server is no longer listed: refresh.')).toBeInTheDocument();
  });

  it('is absent from a hub without the feature', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'computers_status'] });
    open(view());
    await screen.findByRole('heading', { name: 'mac', level: 1 });
    expect(screen.queryByText('MCP servers and skills')).not.toBeInTheDocument();
  });
});

describe('what the app reads', () => {
  it('drops what it does not know and keeps the rest', () => {
    const read = readAgentMcp({ runner: 'weird', servers: [{ ...notes, health: 'great', scope: 'galaxy' }, { agent: 'claude' }, 7] });
    expect(read.runner).toBe('none');
    expect(read.servers).toHaveLength(1);
    expect(read.servers[0]).toMatchObject({ health: 'unknown', scope: 'user' });
  });

  it('reads the rights page section, null from an older runner', () => {
    expect(readRightsMcp(undefined)).toBeNull();
    expect(readRightsMcp({ servers: [{ name: 'notes', scope: 'user', origin: '~/.claude.json', off: true }, {}], skills: [] })).toEqual({
      servers: [{ name: 'notes', scope: 'user', origin: '~/.claude.json', off: true }],
      skills: [],
      truncated: false,
    });
  });

  it('groups yours first, then each folder, then the plugins', () => {
    const items = [
      { scope: 'plugin', folder: null },
      { scope: 'project', folder: 'b' },
      { scope: 'user', folder: null },
      { scope: 'project', folder: 'a' },
    ];
    expect(scopeGroups(items).map((g) => g.label)).toEqual(['Yours', 'Folder a', 'Folder b', 'Plugins']);
  });
});
