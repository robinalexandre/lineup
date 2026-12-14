/**
 * Réglages › Appareils (docs/hub-api.md §8.9): the computers the Sessions screen shows, each with its
 * page; Wake only for a computer set up in WAKE_DEVICES, Sleep only where the computer allowed it,
 * asked first and warned when a session runs; nothing of either from a hub without `computers_power`.
 */

import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { ComputerStatus } from '../../../api/sessions';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../../test/renderApp';

const NOW = new Date('2026-12-13T10:00:00Z');
const GIB = 2 ** 30;
const ago = (minutes: number) => new Date(NOW.getTime() - minutes * 60_000).toISOString();

const mac: ComputerStatus = {
  machine: 'mac',
  os: 'macos',
  observed_at: ago(4),
  battery: { percent: 87, charging: false, plugged: false },
  cpu: { percent: 23.5, cores: 8 },
  memory: { total: 16 * GIB, available: 6 * GIB },
  disk: { total: 500 * GIB, free: 212 * GIB },
  uptime_seconds: 3 * 86400,
  warnings: [],
  running: false,
  uploader_version: '1.7',
  runner_version: '1.8',
  needs_update: [],
  state: 'online',
  last_seen_at: ago(1),
  runner_online: true,
  wake: true,
  sleep: 'on',
};

const tower: ComputerStatus = {
  ...mac,
  machine: 'tower',
  os: 'linux',
  battery: null,
  state: 'offline',
  runner_online: false,
  wake: false,
  sleep: null,
};

const FEATURES = ['sessions', 'computers_status', 'computers_power'];

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
  aboutStore.set({ ...aboutStore.get(), features: FEATURES });
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function open(path: string, computers: ComputerStatus[], extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({ 'GET /hub/v1/sessions/computers': { body: { computers } }, ...extra });
  return { ...renderApp(path), calls };
}

describe('Settings › Devices', () => {
  it('lists each computer with its state and system, and opens its page', async () => {
    open('/settings/devices', [mac, tower]);
    const list = await screen.findByRole('navigation', { name: 'Computers' });
    const links = await within(list).findAllByRole('link');
    expect(links[0]).toHaveTextContent('mac');
    expect(links[0]).toHaveTextContent('Online · macOS');
    expect(links[1]).toHaveTextContent('Offline · Linux');
    await userEvent.click(links[0]!);
    expect(await screen.findByRole('heading', { name: 'mac', level: 1 })).toBeInTheDocument();
    expect(screen.getByText('Session uploader 1.7 · Runner 1.8')).toBeInTheDocument();
    expect(screen.getByText('87%')).toBeInTheDocument();
  });

  it('is linked from Settings', async () => {
    open('/settings', [mac], { 'GET /hub/v1/main-channels': { status: 404, body: { code: 'not_found', detail: '' } } });
    const link = await screen.findByRole('link', { name: /Devices/ });
    expect(link).toHaveAttribute('href', expect.stringContaining('/settings/devices'));
  });

  it('wakes a computer set up for waking and says it answered', async () => {
    const { calls } = open('/settings/devices/mac', [mac], {
      'POST /hub/v1/sessions/computers/mac/wake': { body: { machine: 'mac', outcome: 'awake', minutes: 15 } },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Wake' }));
    expect(await screen.findByText('Awake: it answers on the network.')).toHaveAttribute('role', 'status');
    expect(calls.some((call) => call.method === 'POST' && call.path === '/hub/v1/sessions/computers/mac/wake')).toBe(true);
  });

  it('says when the computer did not answer', async () => {
    open('/settings/devices/mac', [mac], {
      'POST /hub/v1/sessions/computers/mac/wake': { body: { machine: 'mac', outcome: 'silent', minutes: 15 } },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Wake' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('No answer');
  });

  it('asks before sleeping, then says the computer goes to sleep', async () => {
    const { calls } = open('/settings/devices/mac', [mac], {
      'POST /hub/v1/sessions/computers/mac/sleep': (init) => ({
        status: 201,
        body: { sleep: { id: 'sl_1', machine: 'mac', confirmed: JSON.parse(String(init.body)).confirmed, state: 'sleeping', detail: null, created_at: ago(0), ended_at: ago(0) } },
      }),
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Sleep' }));
    const dialog = await screen.findByRole('alertdialog', { name: 'Put mac to sleep?' });
    expect(dialog).toHaveTextContent('It stops until you wake it.');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Sleep' }));
    expect(await screen.findByText('It is going to sleep.')).toHaveAttribute('role', 'status');
    const sent = calls.find((call) => call.method === 'POST' && call.path.endsWith('/sleep'));
    expect(sent?.body).toEqual({ confirmed: false });
  });

  it('warns when a session runs there and confirms for the user', async () => {
    const { calls } = open('/settings/devices/mac', [{ ...mac, running: true, state: 'running' }], {
      'POST /hub/v1/sessions/computers/mac/sleep': {
        status: 201,
        body: { sleep: { id: 'sl_1', machine: 'mac', confirmed: true, state: 'queued', detail: null, created_at: ago(0), ended_at: null } },
      },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Sleep' }));
    const dialog = await screen.findByRole('alertdialog');
    expect(dialog).toHaveTextContent('A session runs on this computer: it stops with it.');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Cancel' }));
    expect(calls.some((call) => call.path.endsWith('/sleep'))).toBe(false);
    await userEvent.click(screen.getByRole('button', { name: 'Sleep' }));
    await userEvent.click(within(await screen.findByRole('alertdialog')).getByRole('button', { name: 'Sleep' }));
    expect(await screen.findByText(/its runner has not answered yet/)).toHaveAttribute('role', 'status');
    expect(calls.find((call) => call.path.endsWith('/sleep'))?.body).toEqual({ confirmed: true });
  });

  it('says a refusal in words', async () => {
    open('/settings/devices/mac', [mac], {
      'POST /hub/v1/sessions/computers/mac/sleep': { status: 409, body: { code: 'sleep_off', detail: 'Sleep is off on mac.' } },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Sleep' }));
    await userEvent.click(within(await screen.findByRole('alertdialog')).getByRole('button', { name: 'Sleep' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('run session_remote.py sleep allow there');
  });

  it('offers neither button where the computer allows neither', async () => {
    open('/settings/devices/tower', [tower]);
    expect(await screen.findByRole('heading', { name: 'tower', level: 1 })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Wake' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Sleep' })).toBeNull();
  });

  it('disables Sleep while the runner does not answer', async () => {
    open('/settings/devices/mac', [{ ...mac, runner_online: false }]);
    expect(await screen.findByRole('button', { name: 'Sleep' })).toBeDisabled();
    expect(screen.getByText(/Its runner is not answering right now/)).toBeInTheDocument();
  });

  it('shows the computers without state or buttons on an older hub', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'computers_status'] });
    const { state: _s, wake: _w, sleep: _l, runner_online: _r, last_seen_at: _a, ...old } = mac;
    open('/settings/devices/mac', [old]);
    expect(await screen.findByText('macOS')).toBeInTheDocument();
    expect(screen.queryByText('Online')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Wake' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Sleep' })).toBeNull();
  });

  it('says so for a computer that never reported', async () => {
    open('/settings/devices/pc', [mac]);
    expect(await screen.findByText('This computer never reported.')).toBeInTheDocument();
  });
});
