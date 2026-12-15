/**
 * Réglages › Appareils (docs/hub-api.md §2.3, §8.9, §8.11): the phones and apps, and each computer once
 * with what it does and its page; Wake only for a computer set up in WAKE_DEVICES, Sleep only where
 * the computer allowed it, asked first and warned when a session runs; nothing of either from a hub
 * without `computers_power`; Add a computer with the hub's one command, on a hub with `computers_setup`.
 */

import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Device } from '../../../api/devices';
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
    const list = await screen.findByRole('list', { name: 'Devices' });
    const links = await within(list).findAllByRole('link');
    expect(links[0]).toHaveTextContent('mac');
    expect(links[0]).toHaveTextContent('Online · macOS');
    expect(links[1]).toHaveTextContent('Offline · Linux');
    await userEvent.click(links[0]!);
    expect(await screen.findByRole('heading', { name: 'mac', level: 1 })).toBeInTheDocument();
    expect(screen.getByText('Session uploader 1.7 · Runner 1.8')).toBeInTheDocument();
    expect(screen.getByText('87%')).toBeInTheDocument();
  });

  it('says whether the computer is kept awake while a session runs, and says nothing when it does not know', async () => {
    const { unmount } = open('/settings/devices/mac', [{ ...mac, awake: 'on' }]);
    expect(await screen.findByText('Kept awake while a session runs')).toBeInTheDocument();
    expect(screen.getByText('On')).toBeInTheDocument();
    unmount();
    const off = open('/settings/devices/mac', [{ ...mac, awake: 'off' }]);
    expect(await screen.findByText(/Off · turn it on there with session_remote\.py awake on/)).toBeInTheDocument();
    off.unmount();
    open('/settings/devices/mac', [{ ...mac, awake: null }]);
    expect(await screen.findByText('Session uploader 1.7 · Runner 1.8')).toBeInTheDocument();
    expect(screen.queryByText('Kept awake while a session runs')).not.toBeInTheDocument();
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

  it('says so for a computer Lineup does not know', async () => {
    open('/settings/devices/pc', [mac]);
    expect(await screen.findByText('Lineup doesn’t know this computer.')).toBeInTheDocument();
  });
});

function device(id: string, kind: string, extra: Partial<Device> = {}): Device {
  return {
    id,
    name: id,
    kind,
    platform: 'macos',
    machine: null,
    app_version: null,
    created_at: ago(60 * 24),
    last_seen_at: ago(5),
    revoked_at: null,
    paired_by: 'agent',
    ...extra,
  };
}

const phone = device('d_phone', 'app', { name: 'Sam’s iPhone', platform: 'ios', is_me: false });
const browser = device('d_web', 'app', { name: 'PC', platform: 'linux', client: 'web', is_me: true });
const macSends = device('d_up_mac', 'uploader', { name: 'mac', machine: 'mac' });
const macDrives = device('d_run_mac', 'runner', { name: 'mac runner', machine: 'mac' });
const laptopSends = device('d_up_laptop', 'uploader', { name: 'laptop', machine: 'laptop', platform: 'windows' });

const macApp = device('d_mac_app', 'app', { name: 'Sam’s Mac', machine: 'mac', last_seen_at: ago(2), is_me: false });

describe('Settings › Devices, one list', () => {
  beforeEach(() => {
    aboutStore.set({ ...aboutStore.get(), features: [...FEATURES, 'computers_setup'] });
  });

  it('lists every device in one list, this one first, with what each does, and never revokes this one', async () => {
    open('/settings/devices', [mac], { 'GET /hub/v1/devices': { body: { devices: [phone, browser, macSends, macDrives] } } });
    const list = await screen.findByRole('list', { name: 'Devices' });
    await within(list).findByText('Sam’s iPhone');
    const rows = within(list).getAllByRole('listitem');
    expect(rows).toHaveLength(3);
    expect(rows[0]).toHaveTextContent('PC');
    expect(rows[0]).toHaveTextContent('This device');
    expect(rows[0]).toHaveTextContent('Browser · Linux');
    expect(within(rows[0]!).queryByRole('button', { name: 'Revoke' })).toBeNull();
    expect(rows[1]).toHaveTextContent('mac');
    expect(rows[1]).toHaveTextContent('Runs sessions');
    expect(rows[1]).toHaveTextContent('Uploads sessions');
    expect(rows[2]).toHaveTextContent('Sam’s iPhone');
    expect(rows[2]).toHaveTextContent('App');
    expect(rows[2]).not.toHaveTextContent('Uploads sessions');
    expect(within(list).queryByText('mac runner')).toBeNull();
    expect(screen.queryByRole('heading', { name: 'Phones and apps' })).toBeNull();
  });

  it('shows a computer and its Lineup app as one row, linked by the app’s machine', async () => {
    open('/settings/devices', [mac], { 'GET /hub/v1/devices': { body: { devices: [macApp, macSends, macDrives, phone] } } });
    const list = await screen.findByRole('list', { name: 'Devices' });
    await within(list).findByText('Sam’s iPhone');
    const rows = within(list).getAllByRole('listitem');
    expect(rows).toHaveLength(2);
    expect(rows[0]).toHaveTextContent('mac');
    expect(rows[0]).toHaveTextContent(/AppRuns sessionsUploads sessions/);
    expect(within(rows[0]!).getByRole('link')).toHaveAttribute('href', expect.stringContaining('/settings/devices/mac'));
    expect(within(list).queryByText('Sam’s Mac')).toBeNull();
  });

  it('keeps a Mac app apart from the computer when nothing links them', async () => {
    open('/settings/devices', [mac], { 'GET /hub/v1/devices': { body: { devices: [{ ...macApp, machine: null, name: 'mac' }, macSends] } } });
    const list = await screen.findByRole('list', { name: 'Devices' });
    await vi.waitFor(() => expect(within(list).getAllByRole('listitem')).toHaveLength(2));
  });

  it('shows the computers from their status alone on a hub without the device list', async () => {
    open('/settings/devices', [mac], { 'GET /hub/v1/devices': { status: 404, body: { code: 'not_found', detail: '' } } });
    const list = await screen.findByRole('list', { name: 'Devices' });
    expect(within(list).getAllByRole('listitem')).toHaveLength(1);
    expect(within(list).getByRole('link')).toHaveTextContent('Runs sessions');
  });

  it('revokes a phone once asked', async () => {
    const { calls } = open('/settings/devices', [], {
      'GET /hub/v1/devices': { body: { devices: [phone, browser] } },
      'DELETE /hub/v1/devices/d_phone': { status: 204 },
    });
    const apps = await screen.findByRole('list', { name: 'Devices' });
    await userEvent.click(await within(apps).findByRole('button', { name: 'Revoke' }));
    const dialog = await screen.findByRole('alertdialog', { name: 'Revoke Sam’s iPhone?' });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Revoke' }));
    await vi.waitFor(() => expect(calls.some((call) => call.method === 'DELETE' && call.path === '/hub/v1/devices/d_phone')).toBe(true));
  });

  it('shows each computer once, with what it does, then Add a computer and how to set one up', async () => {
    open('/settings/devices', [mac], { 'GET /hub/v1/devices': { body: { devices: [browser, macSends, macDrives, laptopSends] } } });
    const list = await screen.findByRole('list', { name: 'Devices' });
    await within(list).findByText('laptop');
    const links = within(list).getAllByRole('link');
    expect(links.map((link) => link.textContent)).toEqual([
      expect.stringMatching(/^macRuns sessionsUploads sessions/),
      expect.stringMatching(/^laptopUploads sessionsWindows/),
    ]);
    const add = within(screen.getByRole('navigation', { name: 'Add a computer' })).getByRole('link', { name: 'Add a computer' });
    expect(add).toHaveAttribute('href', expect.stringContaining('/settings/add-computer'));
    expect(screen.getByText(/one command to paste in a terminal on that computer/)).toBeInTheDocument();
    expect(screen.getByText(/“Set up this Mac” prepares it for you/)).toBeInTheDocument();
  });

  it('offers no Add a computer on a hub without it, and still groups', async () => {
    aboutStore.set({ ...aboutStore.get(), features: FEATURES });
    open('/settings/devices', [mac], { 'GET /hub/v1/devices': { body: { devices: [macSends, macDrives] } } });
    const list = await screen.findByRole('list', { name: 'Devices' });
    await within(list).findByText('Runs sessions');
    expect(within(list).getAllByRole('link')).toHaveLength(1);
    expect(screen.queryByText('Add a computer')).toBeNull();
  });

  it('is linked from Settings on a hub without the computers', async () => {
    aboutStore.set({ ...aboutStore.get(), features: [] });
    open('/settings', [], { 'GET /hub/v1/main-channels': { status: 404, body: { code: 'not_found', detail: '' } } });
    expect(await screen.findByRole('link', { name: /Devices/ })).toHaveAttribute('href', expect.stringContaining('/settings/devices'));
  });

  it('says what runs on a computer, removes a part once asked, and sets it up again', async () => {
    const { calls } = open('/settings/devices/mac', [mac], {
      'GET /hub/v1/devices': { body: { devices: [macSends, macDrives] } },
      'DELETE /hub/v1/devices/d_run_mac': { status: 204 },
    });
    const section = (await screen.findByRole('heading', { name: 'On this computer' })).closest('section')!;
    await within(section).findByText(/^Yes · online/);
    expect(within(section).getByText('Sends its sessions to Lineup')).toBeInTheDocument();
    expect(within(section).getByText('Lets Lineup drive its sessions')).toBeInTheDocument();
    await userEvent.click(within(section).getAllByRole('button', { name: 'Remove' })[1]!);
    const dialog = await screen.findByRole('alertdialog', { name: 'Stop driving from Lineup?' });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Remove' }));
    await vi.waitFor(() => expect(calls.some((call) => call.method === 'DELETE' && call.path === '/hub/v1/devices/d_run_mac')).toBe(true));
    expect(calls.some((call) => call.path === '/hub/v1/devices/d_up_mac')).toBe(false);
    expect(screen.getByRole('link', { name: 'Set up again' })).toHaveAttribute('href', expect.stringContaining('/settings/add-computer?machine=mac'));
  });

  it('lets the Lineup app on a computer be revoked from the computer’s page, but not this device’s own', async () => {
    const { calls } = open('/settings/devices/mac', [mac], {
      'GET /hub/v1/devices': { body: { devices: [macApp, macSends] } },
      'DELETE /hub/v1/devices/d_mac_app': { status: 204 },
    });
    const section = (await screen.findByRole('heading', { name: 'On this computer' })).closest('section')!;
    await within(section).findByText('Lineup app on this computer');
    await userEvent.click(within(section).getAllByRole('button', { name: 'Remove' })[1]!);
    const dialog = await screen.findByRole('alertdialog', { name: 'Revoke Sam’s Mac?' });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Revoke' }));
    await vi.waitFor(() => expect(calls.some((call) => call.method === 'DELETE' && call.path === '/hub/v1/devices/d_mac_app')).toBe(true));
  });
});

describe('Add a computer', () => {
  const setup = {
    code: 'ABCDE-FGHJK',
    expires_at: new Date(NOW.getTime() + 10 * 60_000).toISOString(),
    machine: 'laptop',
    drive: false,
    folder: null,
    command: 'curl -fsSL https://hub.example.com/hub/v1/computers/install.sh | sh -s -- ABCDE-FGHJK',
    update_command: 'curl -fsSL https://hub.example.com/hub/v1/computers/install.sh | sh',
  };

  beforeEach(() => {
    aboutStore.set({ ...aboutStore.get(), features: [...FEATURES, 'computers_setup'] });
  });

  it('shows the hub’s command for the name given, then the computer once it checks in', async () => {
    let minted = false;
    const { calls } = open('/settings/add-computer', [], {
      'GET /hub/v1/devices': () => ({ body: { devices: minted ? [browser, { ...laptopSends, created_at: ago(0), last_seen_at: ago(0) }] : [browser] } }),
      'POST /hub/v1/computers/setup': () => {
        minted = true;
        return { status: 201, body: setup };
      },
    });
    expect(await screen.findByText(/add it from the iPhone or Mac app/)).toBeInTheDocument();
    await userEvent.type(await screen.findByLabelText('Computer name'), 'Laptop');
    await userEvent.click(screen.getByRole('button', { name: 'Get the command' }));
    expect(calls.find((call) => call.path === '/hub/v1/computers/setup')?.body).toEqual({ machine: 'laptop' });
    expect(await screen.findByText('laptop is connected')).toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'Done' })).toHaveAttribute('href', expect.stringContaining('/settings/devices/laptop'));
  });

  it('shows the command, how long it works, and waits', async () => {
    open('/settings/add-computer?machine=laptop', [], {
      'GET /hub/v1/devices': { body: { devices: [browser] } },
      'POST /hub/v1/computers/setup': { status: 201, body: setup },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Get the command' }));
    expect(await screen.findByText(setup.command)).toBeInTheDocument();
    expect(screen.getByText('On laptop, open a terminal, paste this command and press Return.')).toBeInTheDocument();
    expect(screen.getByText('Works once, for 10:00')).toBeInTheDocument();
    expect(screen.getByText('Waiting for laptop…')).toHaveAttribute('role', 'status');
  });

  it('refuses a name the hub would refuse', async () => {
    open('/settings/add-computer', []);
    await userEvent.type(await screen.findByLabelText('Computer name'), '-mac');
    expect(screen.getByRole('button', { name: 'Get the command' })).toBeDisabled();
  });

  it('says when the hub is not reached over HTTPS', async () => {
    open('/settings/add-computer?machine=mac', [], {
      'GET /hub/v1/devices': { body: { devices: [] } },
      'POST /hub/v1/computers/setup': { status: 409, body: { code: 'needs_https', detail: 'HTTPS only.' } },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Get the command' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Computers reach your server over HTTPS only');
  });
});
