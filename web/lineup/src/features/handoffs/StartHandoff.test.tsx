/**
 * An open handoff for someone without Claude Code: started as a session with the agent the computer
 * has, or copied as a prompt, never a line only Claude Code understands (docs/hub-api.md §6.2).
 */

import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { renderHook, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Handoff } from '../../api/handoffs';
import type { RemoteMachine } from '../../api/sessionsRemote';
import { aboutStore } from '../../shared/assistant';
import { inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { remoteStatus } from '../automations/testFixtures';
import { canSendToAssistant, resumeCommand } from './handoffsModel';
import { useHandoffComputers } from './useHandoffComputers';

const PLAIN = '2026-11-25-payments-review';
const note = fixtures.handoffs.handoffs.find((item) => item.id === PLAIN)!;
const [mac, windows] = remoteStatus.machines;
const withAgents = (...agents: object[]) => ({ ...remoteStatus, machines: [{ ...mac, agents }, windows] });
const PLAN = { id: 'plan', name: 'Plan', kind: 'plan' };
const codexOnly = withAgents({ id: 'codex' }, { id: 'gemini', modes: [PLAN] });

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

  it.each([
    ['opencode', 'OpenCode'],
    ['cursor', 'Cursor CLI'],
  ])('never starts %s read only, and lets it edit only once accepted', async (agent, name) => {
    const user = userEvent.setup();
    const { calls } = open(withAgents({ id: agent }), {
      [`POST /hub/v1/handoffs/${PLAIN}/session`]: {
        status: 201,
        body: { handoff: { ...note, coding_session: 's-1', for: 'mac' }, session_id: 's-1', started: true },
      },
    });
    await user.click(await screen.findByRole('button', { name: 'Start a session' }));
    const dialog = screen.getByRole('dialog', { name: 'Start this handoff' });
    const start = within(dialog).getByRole('button', { name: /^Start/ });
    expect(dialog).toHaveTextContent(`${name} may edit files and run commands without asking you`);
    expect(dialog).toHaveTextContent('cannot hold this agent to reading only');
    expect(start).toBeDisabled();
    await user.selectOptions(within(dialog).getByRole('combobox', { name: 'What it may do' }), 'edit');
    expect(start).toBeDisabled();
    await user.click(within(dialog).getByRole('checkbox', { name: 'I accept that it acts without asking me' }));
    await user.click(start);
    await waitFor(() => expect(calls.some((call) => call.method === 'POST')).toBe(true));
    expect(calls.find((call) => call.method === 'POST')!.body).toMatchObject({ agent, scope: 'edit', confirm_unasked: true });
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

it('is not sent to a job while a coding session works on it', () => {
  const plain = { ...note, repo: 'acme/widgets', assistant_job: null, coding_session: null } as Handoff;
  expect(canSendToAssistant(plain)).toBe(true);
  expect(canSendToAssistant({ ...plain, coding_session: 's-1' })).toBe(false);
});

it('offers a computer whose handoff runner is known though it never drove a session', async () => {
  signIn();
  aboutStore.set({ ...aboutStore.get(), features: ['handoffs', 'handoff_signing', 'sessions', 'sessions_remote'] });
  mockFetch({
    'GET /hub/v1/sessions/remote': { body: { ...remoteStatus, machines: [{ ...mac, machine: 'studio' }] } },
    'GET /hub/v1/handoff-trust': {
      body: {
        computers: [
          { computer: 'windows', published: true },
          { computer: 'nas', published: false },
        ],
      },
    },
  });
  const wrapper = ({ children }: { children: ReactNode }) => (
    <QueryClientProvider client={new QueryClient()}>{children}</QueryClientProvider>
  );
  const { result } = renderHook(() => useHandoffComputers(), { wrapper });
  await waitFor(() => expect(result.current.computers).toEqual(['studio', 'windows']));
  expect(result.current.runsByItself('windows')).toBe(true);
  expect(result.current.runsByItself('studio')).toBe(false);
});
