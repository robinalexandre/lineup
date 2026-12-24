import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { SessionSummary } from '../../../api/overview';
import type { SessionWorker, WorkersDock, WorkersSettings } from '../../../api/sessionWorkers';
import { aboutStore } from '../../../shared/assistant';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../../test/renderApp';
import { groupByPlace } from '../model';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { nestWorkers, workerLine, workerStatus } from './model';

const API = '/hub/v1';
const base = sessionFixtures.sessions.sessions[0]!;
const make = (id: string, over: Partial<SessionSummary> = {}): SessionSummary => ({ ...base, id, machine: 'mac', repo: 'widgets', branch: 'main', worktree: null, ...over });
const of = (id: string) => ({ worker_of: { id, title: 'Split it', state: 'running' } });

const worker = (over: Partial<SessionWorker> = {}): SessionWorker => ({
  id: 'w1',
  title: 'Write the tests',
  agent: 'codex',
  branch: 'worker/w1',
  there: true,
  state: 'running',
  run: 'running',
  ended: null,
  outcome: null,
  report: null,
  depth: 1,
  created_at: '2026-12-18T10:00:00Z',
  reported_at: null,
  ...over,
});

const limits = { max_parallel: 4, max_depth: 2, max_total: 12 };
const dock = (workers: SessionWorker[], over: Partial<WorkersDock> = {}): WorkersDock => ({
  coordinator: null,
  workers,
  running: workers.filter((w) => w.state === 'running').length,
  total: workers.length,
  limits,
  ...over,
});

describe('the workers in the list', () => {
  it('go under their coordinator, a worker’s own right after it', () => {
    const { roots, under } = nestWorkers([make('c'), make('w1', of('c')), make('other'), make('w2', of('c')), make('w11', of('w1'))]);
    expect(roots.map((s) => s.id)).toEqual(['c', 'other']);
    expect(under.get('c')!.map((row) => [row.session.id, row.level])).toEqual([
      ['w1', 1],
      ['w11', 2],
      ['w2', 1],
    ]);
  });

  it('keep their own place when their coordinator is not there', () => {
    const { roots } = nestWorkers([make('w1', of('gone')), make('w2', of('w2')), make('c', { machine: 'pc' }), make('w3', of('c'))]);
    expect(roots.map((s) => s.id)).toEqual(['w1', 'w2', 'c', 'w3']);
  });

  it('count in their computer', () => {
    const { roots, under } = nestWorkers([make('c'), make('w1', { ...of('c'), branch: 'worker/w1' })]);
    const tree = groupByPlace(roots, () => 'idle', (s) => 1 + (under.get(s.id)?.length ?? 0));
    expect(tree[0]!.count).toBe(2);
    expect(tree[0]!.repos[0]!.branches).toHaveLength(1);
  });
});

describe('a worker’s state', () => {
  it('says why it ended, and stands for an unknown state', () => {
    expect(workerLine(worker({ run: 'queued' }))).toBe('Attend son tour');
    expect(workerLine(worker({ state: 'silent', ended: 'ended' }))).toBe('Arrêté sans rapport');
    expect(workerLine(worker({ state: 'stopped', ended: 'coordinator_stopped' }))).toBe('Arrêté avec son coordinateur');
    expect(workerStatus(worker({ state: 'silent' }))).toBe('failed');
    expect(workerStatus(worker({ state: 'later' }))).toBe('idle');
  });
});

describe('the worker dock', () => {
  beforeEach(() => aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: ['sessions', 'sessions_workers'] }));
  afterEach(() => vi.unstubAllGlobals());

  function open(answer: WorkersDock, after = answer) {
    signIn();
    const calls = mockFetch({
      [`GET ${API}/overview`]: { body: fixtures.overview },
      [`GET ${API}/sessions`]: { body: sessionFixtures.sessions },
      [`GET ${API}/sessions/facets`]: { body: sessionFixtures.facets },
      [`GET ${API}/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
      [`GET ${API}/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
      [`GET ${API}/sessions/${SESSION_ID}/workers`]: { body: answer },
      [`POST ${API}/sessions/${SESSION_ID}/workers/stop`]: { body: after },
    });
    renderApp(`/session/${SESSION_ID}`);
    return { calls, user: userEvent.setup() };
  }

  it('shows each worker and its report as plain text, and stops one', async () => {
    const report = 'Done. <b>bold</b> [link](https://example.com)';
    const { calls, user } = open(dock([worker(), worker({ id: 'w2', title: 'Docs', state: 'done', outcome: 'done', report })]));
    const strip = await screen.findByRole('region', { name: 'Workers' });
    expect(within(strip).getByText('2 workers, 1 au travail')).toBeTruthy();
    await user.click(within(strip).getByRole('button', { expanded: false }));
    expect(within(strip).getByText(report)).toBeTruthy();
    expect(within(strip).getByRole('link', { name: 'Docs' }).getAttribute('href')).toContain('w2');
    await user.click(within(strip).getByRole('button', { name: 'Arrêter Write the tests' }));
    await vi.waitFor(() => expect(calls.find((call) => call.method === 'POST')?.body).toEqual({ worker: 'w1' }));
    expect(within(strip).queryByRole('button', { name: 'Arrêter Docs' })).toBeNull();
  });

  it('spins only the stop that was pressed while the request is held', async () => {
    const { user } = open(dock([worker(), worker({ id: 'w2', title: 'Docs' })]));
    const answered = globalThis.fetch;
    vi.stubGlobal('fetch', (input: string | URL | Request, init: RequestInit = {}) =>
      init.method === 'POST' ? new Promise<Response>(() => {}) : answered(input, init),
    );
    const strip = await screen.findByRole('region', { name: 'Workers' });
    await user.click(within(strip).getByRole('button', { expanded: false }));
    const pressed = within(strip).getByRole('button', { name: 'Arrêter Write the tests' });
    const other = within(strip).getByRole('button', { name: 'Arrêter Docs' });
    await user.click(pressed);
    await vi.waitFor(() => expect(pressed.getAttribute('aria-busy')).toBe('true'));
    expect((other as HTMLButtonElement).disabled).toBe(true);
    expect(other.getAttribute('aria-busy')).toBeNull();
  });

  it('links a worker to the session that started it', async () => {
    open(dock([], { coordinator: { id: 'coord', title: 'Split it' } }));
    expect((await screen.findByRole('link', { name: 'Split it' })).getAttribute('href')).toContain('coord');
    expect(screen.queryByRole('region', { name: 'Workers' })).toBeNull();
  });
});

describe('the settings in a browser', () => {
  beforeEach(() => aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: ['sessions', 'sessions_remote', 'sessions_workers'] }));
  afterEach(() => vi.unstubAllGlobals());

  it('turn a computer off and lower a limit, never the other way', async () => {
    signIn();
    const settings: WorkersSettings = {
      computers: ['mac'],
      machines: [
        { machine: 'mac', enabled: true, runner: 'ready', allowed: true },
        { machine: 'pc', enabled: false, runner: 'needs_update', allowed: null },
      ],
      ...limits,
      ranges: { max_parallel: { min: 1, max: 16 }, max_depth: { min: 1, max: 4 }, max_total: { min: 1, max: 100 } },
    };
    const calls = mockFetch({
      [`GET ${API}/overview`]: { body: fixtures.overview },
      [`GET ${API}/sessions/remote`]: { body: { machines: [], modes: [], pending_prompts: 0 } },
      [`GET ${API}/sessions/workers/settings`]: { body: settings },
      [`PUT ${API}/sessions/workers/settings`]: { body: settings },
    });
    renderApp('/settings/sessions');
    const user = userEvent.setup();
    const pc = (await screen.findByRole('switch', { name: 'pc' })) as HTMLInputElement;
    expect(pc.disabled).toBe(true);
    expect(screen.getByText('Son runner doit être mis à jour.')).toBeTruthy();
    const parallel = screen.getByLabelText('En même temps, par session') as HTMLSelectElement;
    expect([...parallel.options].map((o) => o.value)).toEqual(['1', '2', '3', '4']);
    await user.selectOptions(parallel, '2');
    await vi.waitFor(() => expect(calls.filter((call) => call.method === 'PUT').map((call) => call.body)).toEqual([{ max_parallel: 2 }]));
    await user.click(screen.getByRole('switch', { name: 'mac' }));
    await vi.waitFor(() => expect(calls.filter((call) => call.method === 'PUT').at(-1)?.body).toEqual({ machine: 'mac', enabled: false }));
  });
});
