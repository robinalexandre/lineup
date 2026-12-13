/**
 * Racing agents on one task (`sessions_race`, docs/hub-api.md §8.10): New session offers the
 * race only on a hub that has it and sends each run's agent and model; the race's runs show
 * side by side with their diffs, and "Keep this one" keeps it and marks the other discarded.
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { sessionFixtures } from '../testFixtures';
import { commands, NEW_SESSION_ID, remoteStatus } from './testFixtures';

const NOW = new Date('2026-12-13T10:00:00Z');
const RACE_ID = 'race_0123456789abcdef';
const OTHER_ID = '1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d';
const EVERYTHING = { prompts: true, questions: true, session_rules: true, images: true, send_now: true, shell: true };

const mac = remoteStatus.machines[0]!;
const status = {
  ...remoteStatus,
  machines: [{ ...mac, runner_version: '1.6', agents: [{ id: 'claude', supports: EVERYTHING, models: ['opus', 'sonnet'] }] }],
};

function run(index: number, sessionId: string, extra: Record<string, unknown> = {}) {
  return {
    index,
    agent: 'claude',
    model: index === 1 ? 'opus' : null,
    branch: `race/012345-${index}`,
    session_id: sessionId,
    session: null,
    command: { ...commands[2], session_id: sessionId, kind: 'start', state: 'done' },
    state: 'done',
    outcome: null,
    diff: {
      base: '3f9c'.repeat(10),
      reported_at: '2026-12-13T09:59:00Z',
      additions: index,
      deletions: 0,
      changed_files: 1,
      truncated: false,
      files: [
        {
          path: `src/run${index}.py`,
          previous_path: null,
          status: 'added',
          additions: index,
          deletions: 0,
          no_patch: false,
          truncated: false,
          hunks: [{ index: 0, old_start: 0, old_lines: 0, new_start: 1, new_lines: 1, section: '', lines: [`+print(${index})`] }],
        },
      ],
    },
    tests: index === 1 ? { label: 'npm test', ok: false, at: null } : null,
    ...extra,
  };
}

const race = {
  id: RACE_ID,
  machine: 'mac',
  repo: 'widgets',
  title: 'Add a CSV export',
  permission_mode: 'acceptEdits',
  created_at: '2026-12-13T09:50:00Z',
  kept: null,
  kept_at: null,
  runs: [run(1, NEW_SESSION_ID), run(2, OTHER_ID)],
};

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  aboutStore.set({ ...aboutStore.get(), features: undefined });
});

function open(path: string, extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    'GET /hub/v1/sessions/remote': { body: status },
    'GET /hub/v1/sessions/remote/commands': { body: { commands: [] } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [] } },
    'GET /hub/v1/sessions/remote/races': { body: { races: [race] } },
    [`GET /hub/v1/sessions/remote/races/${RACE_ID}`]: { body: { race } },
    ...extra,
  });
  return { ...renderApp(path), calls };
}

const posted = (calls: FetchCall[], path: string) => calls.filter((call) => call.method !== 'GET' && call.path === path);

describe('a race from New session', () => {
  it('sends the same message to each run with its model, says what it costs, and opens the runs', async () => {
    const user = userEvent.setup();
    const { calls, router } = open('/session', {
      'POST /hub/v1/sessions/remote/races': { status: 201, body: { race } },
    });
    await user.click(await screen.findByRole('button', { name: 'New session' }));
    const dialog = screen.getByRole('dialog', { name: 'New session' });
    await user.click(within(dialog).getByRole('switch', { name: 'Race agents' }));
    const first = within(dialog).getByRole('combobox', { name: 'Model of run 1' });
    expect(within(first).getAllByRole('option').map((option) => option.textContent)).toEqual(['Default model', 'opus', 'sonnet']);
    await user.selectOptions(first, 'opus');
    await user.click(within(dialog).getByRole('button', { name: 'Add a run' }));
    expect(dialog).toHaveTextContent('A race of 3 runs uses about 3 times the quota of one session.');
    await user.click(within(dialog).getByRole('button', { name: 'Remove run 3' }));
    await user.type(within(dialog).getByRole('textbox', { name: 'First message' }), 'Add a CSV export');
    await user.click(within(dialog).getByRole('button', { name: 'Start the race' }));
    await waitFor(() => expect(router.state.location.pathname).toBe(`/lineup/session/race/${RACE_ID}`));
    expect(posted(calls, '/hub/v1/sessions/remote/races')[0]?.body).toEqual({
      machine: 'mac',
      repo: 'widgets',
      text: 'Add a CSV export',
      permission_mode: 'default',
      runs: [{ agent: 'claude', model: 'opus' }, { agent: 'claude' }],
    });
  });

  it('is not offered on a hub without sessions_race', async () => {
    const user = userEvent.setup();
    aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'sessions_remote', 'sessions_agents'] });
    open('/session');
    await user.click(await screen.findByRole('button', { name: 'New session' }));
    expect(within(screen.getByRole('dialog', { name: 'New session' })).queryByRole('switch', { name: 'Race agents' })).toBeNull();
  });
});

describe('the race', () => {
  it('shows its runs side by side with their diffs and a tests guess', async () => {
    open(`/session/race/${RACE_ID}`);
    const one = await screen.findByRole('article', { name: 'Run 1 · Claude Code · opus' });
    const two = screen.getByRole('article', { name: 'Run 2 · Claude Code' });
    expect(within(one).getByText('src/run1.py')).toBeInTheDocument();
    expect(within(two).getByText('src/run2.py')).toBeInTheDocument();
    expect(one).toHaveTextContent('From the transcript, best effort');
    expect(one).toHaveTextContent('Failed: npm test');
    expect(two).toHaveTextContent('No test command seen.');
    expect(within(one).getByRole('link', { name: 'Open the session' })).toHaveAttribute('href', `/lineup/session/${NEW_SESSION_ID}`);
  });

  it('keeps one after a confirmation and marks the other discarded', async () => {
    const user = userEvent.setup();
    const kept = {
      ...race,
      kept: NEW_SESSION_ID,
      kept_at: '2026-12-13T10:00:00Z',
      runs: [run(1, NEW_SESSION_ID, { outcome: 'kept' }), run(2, OTHER_ID, { outcome: 'discarded', state: 'canceled' })],
    };
    let shown: unknown = race;
    const { calls } = open(`/session/race/${RACE_ID}`, {
      [`GET /hub/v1/sessions/remote/races/${RACE_ID}`]: () => ({ body: { race: shown } }),
      [`POST /hub/v1/sessions/remote/races/${RACE_ID}/keep`]: () => {
        shown = kept;
        return { body: { race: kept } };
      },
    });
    const one = await screen.findByRole('article', { name: 'Run 1 · Claude Code · opus' });
    await user.click(within(one).getByRole('button', { name: 'Keep this one' }));
    const confirm = screen.getByRole('alertdialog', { name: 'Keep this run' });
    expect(confirm).toHaveTextContent('Nothing is merged or pushed.');
    await user.click(within(confirm).getByRole('button', { name: 'Keep' }));
    await waitFor(() => expect(posted(calls, `/hub/v1/sessions/remote/races/${RACE_ID}/keep`)).toHaveLength(1));
    expect(posted(calls, `/hub/v1/sessions/remote/races/${RACE_ID}/keep`)[0]?.body).toEqual({ session_id: NEW_SESSION_ID });
    const two = screen.getByRole('article', { name: 'Run 2 · Claude Code' });
    expect(await within(two).findByText('Discarded')).toBeInTheDocument();
    expect(within(one).getByText('Kept')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Keep this one' })).toBeNull();
  });

  it('lists the recent races above the sessions', async () => {
    open('/session');
    expect(await screen.findByRole('link', { name: /Add a CSV export · 2 runs/ })).toHaveAttribute(
      'href',
      `/lineup/session/race/${RACE_ID}`,
    );
  });
});
