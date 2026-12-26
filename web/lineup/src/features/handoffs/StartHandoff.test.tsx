/**
 * An open handoff for someone without Claude Code: started as a session with the agent the computer
 * has, or copied as a prompt, never a line only Claude Code understands (docs/hub-api.md §6.2).
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Handoff } from '../../api/handoffs';
import type { RemoteMachine } from '../../api/sessionsRemote';
import { aboutStore } from '../../shared/assistant';
import { inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { remoteStatus } from '../automations/testFixtures';
import { resumeCommand } from './handoffsModel';

const PLAIN = '2026-11-25-payments-review';
const note = fixtures.handoffs.handoffs.find((item) => item.id === PLAIN)!;
const [mac, windows] = remoteStatus.machines;
const codexOnly = { ...remoteStatus, machines: [{ ...mac, agents: [{ id: 'codex' }, { id: 'gemini' }] }, windows] };

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(new Date('2026-11-26T14:35:00Z'));
  inEnglish();
  aboutStore.set({
    ...aboutStore.get(),
    features: ['handoffs', 'handoff_sessions', 'sessions', 'sessions_remote', 'sessions_agents'],
  });
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function open(remote: unknown, extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/handoffs': { body: fixtures.handoffs },
    'GET /hub/v1/sessions/remote': { body: remote },
    ...extra,
  });
  return { ...renderApp(`/handoff/${PLAIN}`), calls };
}

const card = () => document.querySelector('.state-card') as HTMLElement;

describe('an open handoff where only another agent is installed', () => {
  it('starts a session with that agent, read only unless asked for more', async () => {
    const user = userEvent.setup();
    const { calls } = open(codexOnly, {
      [`POST /hub/v1/handoffs/${PLAIN}/session`]: {
        status: 201,
        body: { handoff: { ...note, coding_session: 's-1', for: 'mac' }, session_id: 's-1', started: true },
      },
    });
    await waitFor(() => expect(card()).toHaveTextContent('Copy the note as a prompt'));
    expect(card()).not.toHaveTextContent('claude');
    await user.click(within(card()).getByRole('button', { name: 'Start a session' }));
    const dialog = screen.getByRole('dialog', { name: 'Start this handoff' });
    expect(within(dialog).getByRole('combobox', { name: 'Agent' })).toHaveValue('codex');
    expect(within(dialog).queryByRole('option', { name: 'Claude Code' })).toBeNull();
    await user.selectOptions(within(dialog).getByRole('combobox', { name: 'Agent' }), 'gemini');
    await user.selectOptions(within(dialog).getByRole('combobox', { name: 'Folder' }), 'gadgets');
    await user.click(within(dialog).getByRole('button', { name: /^Start/ }));
    await waitFor(() => expect(calls.some((call) => call.method === 'POST')).toBe(true));
    const post = calls.find((call) => call.method === 'POST')!;
    expect(post.body).toEqual({ for: 'mac', agent: 'gemini', folder: 'gadgets', scope: 'read' });
    expect(post.headers.get('If-Match')).toBe(`"${note.rev}"`);
    expect(post.headers.get('Idempotency-Key')).toMatch(/\S+/);
  });

  it('keeps the dialog open with why the hub refused', async () => {
    const user = userEvent.setup();
    open(codexOnly, {
      [`POST /hub/v1/handoffs/${PLAIN}/session`]: { status: 409, body: { code: 'runs_by_itself', detail: 'No.' } },
    });
    await user.click(await screen.findByRole('button', { name: 'Start a session' }));
    const dialog = screen.getByRole('dialog', { name: 'Start this handoff' });
    await user.click(within(dialog).getByRole('button', { name: /^Start/ }));
    expect(await within(dialog).findByText(/already runs by itself/)).toBeInTheDocument();
  });
});

describe('an older hub', () => {
  it('keeps the pick-up line and offers no session', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['handoffs', 'sessions', 'sessions_remote'] });
    open(remoteStatus);
    await waitFor(() => expect(card()).toHaveTextContent(`claude "pick up the handoff ${PLAIN}"`));
    expect(screen.queryByRole('button', { name: 'Start a session' })).toBeNull();
  });
});

it('looks at the computer the note is for, when it is known', () => {
  const machine = (name: string, agent: string) => ({ machine: name, runner: true, agents: [{ id: agent }] }) as unknown as RemoteMachine;
  const machines = [machine('mac', 'codex'), machine('windows', 'claude')];
  const plain = { ...note, for: null } as Handoff;
  expect(resumeCommand(plain)).toContain('claude');
  expect(resumeCommand(plain, machines)).toContain('claude');
  expect(resumeCommand({ ...plain, for: 'mac' }, machines)).toBeNull();
});
