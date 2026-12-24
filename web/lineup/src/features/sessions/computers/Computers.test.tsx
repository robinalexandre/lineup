/**
 * The computers under the plan (docs/hub-api.md §8.9): each one's battery, CPU, memory, free disk,
 * uptime and "last seen" on demand, a chip for what warns, an unknown figure left out rather than
 * shown as 0, and nothing on a hub without `computers_status` or where no computer reported.
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { ComputerStatus } from '../../../api/sessions';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../../test/renderApp';
import { sessionFixtures } from '../testFixtures';
import { figures, needsUpdate, sizeText, summary, versionTexts, warningNames } from './model';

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
  running: true,
};

const tower: ComputerStatus = {
  machine: 'tower',
  os: 'linux',
  observed_at: ago(200),
  battery: null,
  cpu: null,
  memory: { total: 32 * GIB, available: 30 * GIB },
  disk: { total: 500 * GIB, free: 10 * GIB },
  uptime_seconds: null,
  warnings: ['disk_low', 'future_warning'],
  running: false,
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

function open(computers: ComputerStatus[] | null, extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    'GET /hub/v1/sessions/usage': { body: { warn_at: 80, warning: false, machines: [], overall: null } },
    'GET /hub/v1/sessions/computers':
      computers === null ? { status: 404, body: { code: 'not_found', detail: 'Not found.' } } : { body: { computers } },
    ...extra,
  });
  return { ...renderApp('/sessions'), calls };
}

describe('the model', () => {
  it('writes sizes in the units people know', () => {
    expect(sizeText(212 * GIB)).toBe('212 GB');
    expect(sizeText(6.5 * GIB)).toBe('6.5 GB');
    expect(sizeText(2 * 2 ** 40)).toBe('2 TB');
  });

  it('gives each known figure and leaves an unknown one out, never 0', () => {
    expect(figures(mac).map((f) => [f.key, f.value])).toEqual([
      ['battery', '87%'],
      ['cpu', '24% of 8 cores'],
      ['memory', '63% used, 6 GB free of 16 GB'],
      ['disk', '212 GB free of 500 GB'],
      ['uptime', '3 days'],
    ]);
    expect(figures(tower).map((f) => f.key)).toEqual(['memory', 'disk']);
  });

  it('says whether the battery charges or is plugged in', () => {
    const charging = { ...mac, battery: { percent: 50, charging: true, plugged: true } };
    expect(figures(charging)[0]!.value).toBe('50%, charging');
    const plugged = { ...mac, battery: { percent: 100, charging: false, plugged: true } };
    expect(figures(plugged)[0]!.value).toBe('100%, plugged in');
  });

  it('marks a low battery and a full disk, not one that is plugged in', () => {
    const low = { ...mac, battery: { percent: 9, charging: false, plugged: false } };
    expect(figures(low)[0]!.high).toBe(true);
    expect(figures({ ...low, battery: { ...low.battery, plugged: true } })[0]!.high).toBe(false);
    expect(figures(tower).find((f) => f.key === 'disk')!.high).toBe(true);
  });

  it('names the warnings it has words for and skips the others', () => {
    expect(warningNames(tower)).toEqual(['Disk almost full']);
    expect(summary([mac, tower])).toEqual({ count: '2 computers', warnings: ['Disk almost full on tower'] });
  });

  it('lists the reported versions and flags what needs an update', () => {
    const reported = { ...mac, uploader_version: '1.6', runner_version: '1.3', needs_update: ['runner'] };
    expect(versionTexts(reported)).toEqual(['Session uploader 1.6', 'Runner 1.3']);
    expect(needsUpdate(reported)).toBe(true);
    expect(versionTexts(mac)).toEqual([]);
    expect(needsUpdate({ ...mac, needs_update: [] })).toBe(false);
    expect(needsUpdate(mac)).toBe(false);
  });

  it('reads an older hub’s answer without a field', () => {
    const bare = { machine: 'old', observed_at: ago(1) } as unknown as ComputerStatus;
    expect(() => figures({ ...bare, warnings: [] })).not.toThrow();
    expect(warningNames(bare)).toEqual([]);
  });
});

describe('the computers under the plan', () => {
  it('counts them and chips the one that warns', async () => {
    open([mac, tower]);
    const strip = await screen.findByRole('region', { name: 'Computers' });
    expect(within(strip).getByText('2 computers')).toBeInTheDocument();
    expect(within(strip).getByText('Disk almost full on tower')).toBeInTheDocument();
  });

  it('lists each computer on demand with its figures and when it was seen', async () => {
    open([mac, tower]);
    const strip = await screen.findByRole('region', { name: 'Computers' });
    expect(within(strip).queryByRole('list')).toBeNull();
    await userEvent.click(within(strip).getByRole('button', { expanded: false }));
    const rows = within(within(strip).getByRole('list', { name: 'By computer' })).getAllByRole('listitem');
    expect(rows[0]).toHaveTextContent('mac');
    expect(rows[0]).toHaveTextContent('seen 4 min ago');
    expect(rows[0]).toHaveTextContent('session running');
    expect(rows[0]).toHaveTextContent('Battery87%');
    expect(rows[0]).toHaveTextContent('Disk212 GB free of 500 GB');
    expect(rows[0]).toHaveTextContent('Up for3 days');
    expect(rows[1]).toHaveTextContent('tower');
    expect(rows[1]).toHaveTextContent('Disk almost full');
    expect(rows[1]).not.toHaveTextContent('Battery');
    expect(rows[1]).not.toHaveTextContent('CPU');
  });

  it('shows the versions and a "Needs update" badge with its hint, and nothing for an unknown version', async () => {
    const old = { ...tower, uploader_version: '1.5', runner_version: null, needs_update: ['uploader'] };
    const current = { ...mac, uploader_version: '1.6', runner_version: '1.3', needs_update: [] };
    open([current, old]);
    const strip = await screen.findByRole('region', { name: 'Computers' });
    await userEvent.click(within(strip).getByRole('button', { expanded: false }));
    const rows = within(within(strip).getByRole('list', { name: 'By computer' })).getAllByRole('listitem');
    expect(rows[0]).toHaveTextContent('Session uploader 1.6 · Runner 1.3');
    expect(rows[0]).not.toHaveTextContent('Needs update');
    expect(rows[1]).toHaveTextContent('Session uploader 1.5');
    expect(rows[1]).not.toHaveTextContent('Runner');
    expect(rows[1]).toHaveTextContent('Needs update');
    expect(rows[1]).toHaveTextContent('Update clients/session_upload on this computer.');
  });

  it('shows no version line from an older hub', async () => {
    open([mac]);
    const strip = await screen.findByRole('region', { name: 'Computers' });
    await userEvent.click(within(strip).getByRole('button', { expanded: false }));
    const [row] = within(within(strip).getByRole('list', { name: 'By computer' })).getAllByRole('listitem');
    expect(row).not.toHaveTextContent('Runner');
    expect(row).not.toHaveTextContent('Needs update');
  });

  it('shows nothing when no computer ever reported', async () => {
    open([]);
    await screen.findAllByText('Fix the statement importer dates');
    await waitFor(() => expect(screen.queryByRole('region', { name: 'Computers' })).toBeNull());
  });

  it('shows nothing on a hub that answers not found', async () => {
    open(null);
    await screen.findAllByText('Fix the statement importer dates');
    expect(screen.queryByRole('region', { name: 'Computers' })).toBeNull();
    expect(screen.queryByText('The computers’ status could not be read.')).toBeNull();
  });

  it('says so when the status cannot be read, and tries again', async () => {
    open(null, { 'GET /hub/v1/sessions/computers': { status: 500, body: { code: 'internal', detail: 'Oops.' } } });
    expect(await screen.findByText('The computers’ status could not be read.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Try again' })).toBeInTheDocument();
  });

  it('asks nothing on a hub without the feature', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions'] });
    const { calls } = open([mac]);
    await screen.findAllByText('Fix the statement importer dates');
    expect(screen.queryByRole('region', { name: 'Computers' })).toBeNull();
    expect(calls.some((call) => call.path === '/hub/v1/sessions/computers')).toBe(false);
  });

  it('links each computer to its page in Settings › Devices', async () => {
    open([mac]);
    const strip = await screen.findByRole('region', { name: 'Computers' });
    await userEvent.click(within(strip).getByRole('button', { expanded: false }));
    const link = within(strip).getByRole('link', { name: 'mac' });
    expect(link).toHaveAttribute('href', '/lineup/settings/devices/mac');
  });
});
