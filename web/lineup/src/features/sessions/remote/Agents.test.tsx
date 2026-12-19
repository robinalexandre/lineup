/**
 * Coding agents other than Claude Code (`sessions_agents`, docs/sessions.md "Other coding
 * agents"): the picker lists only what the computer's runner found, a Codex session says so and
 * offers only what Codex takes, and an older hub or runner shows Claude Code as before.
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { CLAUDE_ONLY, readMachine } from '../../../api/sessionsRemote';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { resumeCommand } from '../model';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { agentName, agentNotes, agentSupports, sessionAgent, startAgents } from './model';
import { commands, NEW_SESSION_ID, remoteStatus } from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');
const THREAD = '0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b';

const EVERYTHING = { prompts: true, questions: true, session_rules: true, images: true, send_now: true, shell: true };
const CODEX = { prompts: true, questions: false, session_rules: false, images: false, send_now: false, shell: false };

const mac = remoteStatus.machines[0]!;
const withAgents = (agents: unknown[]) => ({
  ...remoteStatus,
  machines: [{ ...mac, runner_version: '1.5', shell: 'on', agents }, remoteStatus.machines[1]],
});
const both = withAgents([
  { id: 'claude', supports: EVERYTHING },
  { id: 'codex', supports: CODEX },
]);

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function open(path: string, extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    'GET /hub/v1/sessions/remote': { body: both },
    'GET /hub/v1/sessions/remote/commands': { body: { commands: [] } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [] } },
    ...extra,
  });
  return { ...renderApp(path), calls };
}

const posted = (calls: FetchCall[], path: string) => calls.filter((call) => call.method !== 'GET' && call.path === path);

function codexSession() {
  const detail = sessionFixtures.session as unknown as { session: Record<string, unknown> };
  return { ...detail, session: { ...detail.session, agent: 'codex', native_id: THREAD } };
}

describe('the model', () => {
  it('reads the agents a runner found, and Claude Code alone from an older one', () => {
    expect(readMachine(withAgents([{ id: 'codex', supports: CODEX }, { supports: {} }]).machines[0])?.agents).toEqual([
      { id: 'codex', supports: CODEX },
    ]);
    expect(readMachine(mac)?.agents).toEqual(CLAUDE_ONLY);
  });

  it('names the agents and lists Claude Code first', () => {
    expect(agentName(null)).toBe('Claude Code');
    expect(agentName('codex')).toBe('Codex');
    expect(agentName('later')).toBe('later');
    expect(agentName('gemini')).toBe('Gemini CLI');
    expect(agentName('opencode')).toBe('OpenCode');
    expect(agentName('copilot')).toBe('GitHub Copilot CLI');
    expect(agentName('cursor')).toBe('Cursor CLI');
    const machine = readMachine(withAgents([{ id: 'codex', supports: CODEX }, { id: 'claude', supports: EVERYTHING }]).machines[0])!;
    expect(startAgents(machine, true).map((agent) => agent.id)).toEqual(['claude', 'codex']);
    // A hub without the feature never offers another agent.
    expect(startAgents(machine, false).map((agent) => agent.id)).toEqual(['claude']);
  });

  it('gives another agent nothing its runner does not report', () => {
    expect(sessionAgent('codex', false)).toBe('claude');
    expect(sessionAgent('codex', true)).toBe('codex');
    expect(agentSupports(readMachine(mac)!, 'codex').prompts).toBe(false);
    expect(agentSupports(readMachine(mac)!, 'claude').shell).toBe(true);
    expect(agentNotes('claude', EVERYTHING)).toEqual([]);
    expect(agentNotes('codex', CODEX)).toHaveLength(1);
    expect(agentNotes('codex', { ...CODEX, prompts: false })).toHaveLength(2);
    // An agent driven through ACP says what it takes, once, whatever its runner reports.
    expect(agentNotes('gemini', CODEX)).toHaveLength(1);
    expect(agentNotes('cursor', { ...CODEX, prompts: false })).toHaveLength(1);
  });

  it('resumes a Codex session with codex, under its own thread id', () => {
    expect(resumeCommand(SESSION_ID, '/w', 'codex', THREAD)).toBe(`cd '/w' && codex resume ${THREAD}`);
    expect(resumeCommand(THREAD, null, 'codex', null)).toBe(`codex resume ${THREAD}`);
    expect(resumeCommand(SESSION_ID, null, 'claude')).toBe(`claude --resume ${SESSION_ID}`);
    expect(resumeCommand(SESSION_ID, null, 'later')).toBeNull();
  });
});

describe('a new session', () => {
  it('offers the agents the computer found and starts one with Codex', async () => {
    const user = userEvent.setup();
    const { calls, router } = open('/session', {
      'POST /hub/v1/sessions/remote/start': {
        status: 201,
        body: { command: { ...commands[0], kind: 'start', state: 'queued', held: null, session_id: NEW_SESSION_ID, agent: 'codex' } },
      },
    });
    await user.click(await screen.findByRole('button', { name: 'New session' }));
    const dialog = screen.getByRole('dialog', { name: 'New session' });
    const picker = within(dialog).getByRole('combobox', { name: 'Agent' });
    expect(within(picker).getAllByRole('option').map((option) => option.textContent)).toEqual(['Claude Code', 'Codex']);
    await user.selectOptions(picker, 'codex');
    expect(dialog).toHaveTextContent('Codex runs in its own sandbox');
    await user.type(within(dialog).getByRole('textbox', { name: 'First message' }), 'Rename Widget');
    await user.click(within(dialog).getByRole('button', { name: 'Start' }));
    await waitFor(() => expect(router.state.location.pathname).toBe(`/lineup/session/${NEW_SESSION_ID}`));
    expect(posted(calls, '/hub/v1/sessions/remote/start')[0]?.body).toMatchObject({ agent: 'codex', text: 'Rename Widget' });
  });

  it('shows no picker and sends no agent where only Claude Code is there', async () => {
    const user = userEvent.setup();
    const { calls } = open('/session', {
      'GET /hub/v1/sessions/remote': { body: remoteStatus },
      'POST /hub/v1/sessions/remote/start': {
        status: 201,
        body: { command: { ...commands[0], kind: 'start', state: 'queued', held: null, session_id: NEW_SESSION_ID } },
      },
    });
    await user.click(await screen.findByRole('button', { name: 'New session' }));
    const dialog = screen.getByRole('dialog', { name: 'New session' });
    expect(within(dialog).queryByRole('combobox', { name: 'Agent' })).toBeNull();
    await user.type(within(dialog).getByRole('textbox', { name: 'First message' }), 'Hello');
    await user.click(within(dialog).getByRole('button', { name: 'Start' }));
    await waitFor(() => expect(posted(calls, '/hub/v1/sessions/remote/start')).toHaveLength(1));
    expect(posted(calls, '/hub/v1/sessions/remote/start')[0]?.body).not.toHaveProperty('agent');
  });

  it('shows no picker on a hub without sessions_agents', async () => {
    const user = userEvent.setup();
    aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'sessions_remote'] });
    open('/session');
    await user.click(await screen.findByRole('button', { name: 'New session' }));
    expect(within(screen.getByRole('dialog', { name: 'New session' })).queryByRole('combobox', { name: 'Agent' })).toBeNull();
    aboutStore.set({ ...aboutStore.get(), features: undefined });
  });
});

describe('a Codex session', () => {
  it('leaves a Claude Code session as it was', async () => {
    open(`/session/${SESSION_ID}`);
    expect(await screen.findByRole('textbox', { name: 'Message to the session' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Shell command' })).toBeInTheDocument();
    expect(screen.queryByText(/Codex runs in its own sandbox/)).toBeNull();
  });

  it('says it is Codex, resumes with codex and offers neither images nor a shell command', async () => {
    open(`/session/${SESSION_ID}`, { [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: codexSession() } });
    const field = await screen.findByRole('textbox', { name: 'Message to the session' });
    expect(field).toBeInTheDocument();
    expect(screen.getByText(/Codex runs in its own sandbox/)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Attach images' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Shell command' })).toBeNull();
    expect(screen.getByRole('button', { name: /resume/i })).toHaveAttribute('title', expect.stringContaining(`codex resume ${THREAD}`));
  });

  it('says Codex cannot ask for approval when its hook is not installed', async () => {
    open(`/session/${SESSION_ID}`, {
      [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: codexSession() },
      'GET /hub/v1/sessions/remote': {
        body: withAgents([
          { id: 'claude', supports: EVERYTHING },
          { id: 'codex', supports: { ...CODEX, prompts: false } },
        ]),
      },
    });
    expect(await screen.findByText(/Codex cannot ask for your approval/)).toBeInTheDocument();
  });
});
