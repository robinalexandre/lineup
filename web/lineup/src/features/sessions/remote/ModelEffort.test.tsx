/**
 * The model and the effort of each message, and the context gauge (docs/hub-api.md §8.4):
 * the pickers offer what the computer's runner reports, a pick is sent only when changed,
 * a message shows what it ran with, and "Compact" sends `/compact` near the limit.
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readCommand, readMachine } from '../../../api/sessionsRemote';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { agentPicks, contextPercent, latestPick, pickedLine } from './model';
import { commands, NEW_SESSION_ID, remoteStatus } from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');
const EVERYTHING = { prompts: true, questions: true, session_rules: true, images: true, send_now: true, shell: true };
const CLAUDE = {
  id: 'claude',
  supports: { ...EVERYTHING, compact: true },
  models: ['opus', 'sonnet'],
  efforts: ['low', 'medium', 'high'],
};
const mac = remoteStatus.machines[0]!;
const offering = (agents: unknown[]) => ({
  ...remoteStatus,
  machines: [{ ...mac, runner_version: '1.14', shell: 'on', agents }, remoteStatus.machines[1]],
});

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function withContext(tokens: number) {
  const detail = sessionFixtures.session as unknown as { session: Record<string, unknown> };
  return { ...detail, session: { ...detail.session, usage: { context: { tokens, window: 200_000 } } } };
}

function open(path: string, extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    'GET /hub/v1/sessions/remote': { body: offering([CLAUDE]) },
    'GET /hub/v1/sessions/remote/commands': { body: { commands: [] } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [] } },
    ...extra,
  });
  return { ...renderApp(path), calls };
}

const posted = (calls: FetchCall[], path: string) => calls.filter((call) => call.method !== 'GET' && call.path === path);
const queued = { status: 201, body: { command: { ...commands[0], state: 'queued', held: null } } };

describe('the model', () => {
  it('reads the efforts and the compact support, and none from an older runner', () => {
    const machine = readMachine(offering([CLAUDE]).machines[0])!;
    expect(agentPicks(machine, 'claude')).toEqual({ models: ['opus', 'sonnet'], efforts: ['low', 'medium', 'high'], modes: [] });
    expect(machine.agents[0]?.supports.compact).toBe(true);
    expect(agentPicks(readMachine(mac)!, 'claude')).toEqual({ models: [], efforts: [], modes: [] });
    expect(agentPicks(machine, 'codex')).toEqual({ models: [], efforts: [], modes: [] });
  });

  it('shows what a message ran with, and starts the pickers from the latest one', () => {
    const sent = readCommand({ ...commands[0], kind: 'send', model: 'sonnet', effort: 'high', created_at: '2026-11-26T14:00:00Z' })!;
    const older = readCommand({ ...commands[0], id: 'rc_old', kind: 'send', model: 'opus', effort: null, created_at: '2026-11-26T13:00:00Z' })!;
    expect(pickedLine(sent)).toBe('sonnet · High');
    expect(pickedLine({ model: null, effort: null })).toBeNull();
    expect(latestPick([older, sent])).toEqual({ model: 'sonnet', effort: 'high', agentMode: '' });
    expect(latestPick([])).toEqual({ model: '', effort: '', agentMode: '' });
  });

  it('reads the context share in whole percent, never over 100, and nothing from an odd answer', () => {
    expect(contextPercent({ tokens: 150_000, window: 200_000 })).toBe(75);
    expect(contextPercent({ tokens: 300_000, window: 200_000 })).toBe(100);
    expect(contextPercent({ tokens: 'x', window: 200_000 })).toBeNull();
    expect(contextPercent({ tokens: 10, window: 0 })).toBeNull();
    expect(contextPercent(null)).toBeNull();
  });
});

describe('the composer', () => {
  it('offers no picker where the runner reports nothing', async () => {
    open(`/session/${SESSION_ID}`, { 'GET /hub/v1/sessions/remote': { body: offering([{ id: 'claude', supports: EVERYTHING }]) } });
    await screen.findByRole('textbox', { name: 'Message to the session' });
    expect(screen.queryByRole('combobox', { name: 'Model' })).toBeNull();
    expect(screen.queryByRole('combobox', { name: 'Effort' })).toBeNull();
  });

  it('sends a pick with the message only when it was changed', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, { 'POST /hub/v1/sessions/remote/send': queued });
    const field = await screen.findByRole('textbox', { name: 'Message to the session' });
    await user.type(field, 'First');
    await user.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(posted(calls, '/hub/v1/sessions/remote/send')).toHaveLength(1));
    const first = posted(calls, '/hub/v1/sessions/remote/send')[0]?.body as Record<string, unknown>;
    expect(first).not.toHaveProperty('model');
    expect(first).not.toHaveProperty('effort');
    await user.selectOptions(screen.getByRole('combobox', { name: 'Model' }), 'sonnet');
    await user.selectOptions(screen.getByRole('combobox', { name: 'Effort' }), 'high');
    await user.type(field, 'Again');
    await user.click(screen.getByRole('button', { name: 'Send' }));
    await waitFor(() => expect(posted(calls, '/hub/v1/sessions/remote/send')).toHaveLength(2));
    expect(posted(calls, '/hub/v1/sessions/remote/send')[1]?.body).toMatchObject({ model: 'sonnet', effort: 'high' });
  });

  it('shows the model and effort a sent message ran with', async () => {
    open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote/commands': {
        body: { commands: [{ ...commands[0], state: 'done', model: 'opus', effort: 'low' }] },
      },
    });
    expect(await screen.findByText(/opus · Low/)).toBeInTheDocument();
  });

  it('shows the gauge, and offers Compact only near the limit', async () => {
    open(`/session/${SESSION_ID}`, { [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: withContext(120_000) } });
    await screen.findByRole('textbox', { name: 'Message to the session' });
    expect(await screen.findByRole('img', { name: 'Context used: 60%' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Compact' })).toBeNull();
  });

  it('warns near the limit and sends /compact from the button', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: withContext(170_000) },
      'POST /hub/v1/sessions/remote/send': queued,
    });
    expect(await screen.findByRole('img', { name: /Context used: 85%. The context is nearly full./ })).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Compact' }));
    await waitFor(() => expect(posted(calls, '/hub/v1/sessions/remote/send')).toHaveLength(1));
    expect(posted(calls, '/hub/v1/sessions/remote/send')[0]?.body).toMatchObject({ session_id: SESSION_ID, text: '/compact' });
  });
});

describe('a new session', () => {
  it('starts with the model and effort picked, and with none by default', async () => {
    const user = userEvent.setup();
    const { calls } = open('/session', {
      'POST /hub/v1/sessions/remote/start': {
        status: 201,
        body: { command: { ...commands[0], kind: 'start', state: 'queued', held: null, session_id: NEW_SESSION_ID } },
      },
    });
    await user.click(await screen.findByRole('button', { name: 'New session' }));
    const dialog = screen.getByRole('dialog', { name: 'New session' });
    await user.selectOptions(within(dialog).getByRole('combobox', { name: 'Model' }), 'opus');
    await user.selectOptions(within(dialog).getByRole('combobox', { name: 'Effort' }), 'medium');
    await user.type(within(dialog).getByRole('textbox', { name: 'First message' }), 'Hello');
    await user.click(within(dialog).getByRole('button', { name: 'Start' }));
    await waitFor(() => expect(posted(calls, '/hub/v1/sessions/remote/start')).toHaveLength(1));
    expect(posted(calls, '/hub/v1/sessions/remote/start')[0]?.body).toMatchObject({ model: 'opus', effort: 'medium' });
  });
});
