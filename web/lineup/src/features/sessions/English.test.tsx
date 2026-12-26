import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { sessionContext } from './model';
import { SESSION_ID, sessionFixtures } from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');

const data = dataStrings(sessionFixtures, fixtures.overview);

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
  mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    'GET /hub/v1/sessions/search': { body: sessionFixtures.search },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: (_init, url) => ({
      body: url.searchParams.get('stream') === 'agent-a7c1' ? sessionFixtures.agentMessages : sessionFixtures.messages,
    }),
    'POST /hub/v1/handoffs/draft': { body: sessionFixtures.draft },
    ...extra,
  });
  return renderApp(path);
}

const main = () => document.querySelector('main')!;

describe('Sessions in English', () => {
  it('lists the sessions by computer, repo and branch', async () => {
    window.localStorage.setItem('lineup.sessions.grouped', '1');
    open('/session');
    const mac = await screen.findByRole('region', { name: 'mac' });
    expect(within(mac).getByRole('link', { name: 'Open PR #412' })).toBeInTheDocument();
    expect(within(mac).getByLabelText('5 sessions')).toBeInTheDocument();
    expect(within(mac).getByText('worktree hub-app')).toBeInTheDocument();
    expect(screen.getByRole('region', { name: 'windows' })).toBeInTheDocument();
    expect(await screen.findByText(/^Indexed since (22 Nov|Nov 22) · 8 sessions$/)).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'Filter' }));
    expect(screen.getByRole('button', { name: 'Automations' })).toBeInTheDocument();
    expect(screen.getByRole('checkbox', { name: 'Group by computer and repo' })).toBeChecked();
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('says where a coder session stands', () => {
    const job = { ...sessionFixtures.sessions.sessions[2]!, machine: 'coder', state: 'waiting' as const };
    expect(sessionContext(job).at(-1)?.text).toBe('waiting for your answer');
  });

  it('says when nothing was uploaded', async () => {
    open('/session', { 'GET /hub/v1/sessions': { body: sessionFixtures.empty } });
    expect(await screen.findByText('No session uploaded.')).toBeInTheDocument();
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('shows the search results and the English tokens', async () => {
    open('/session?q=importer');
    expect(await screen.findByText('1 result in 1 session')).toBeInTheDocument();
    expect(screen.getByText('importers').tagName).toBe('MARK');
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('says when no message matches', async () => {
    open('/session?q=zzz', { 'GET /hub/v1/sessions/search': { body: sessionFixtures.searchEmpty } });
    expect(await screen.findByText('No message contains “zzz”.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Search the automations too' })).toBeInTheDocument();
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('renders a transcript, its outline, its sub-agents and its info', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`);
    expect(await screen.findByRole('heading', { level: 1, name: 'Fix the statement importer dates' })).toBeInTheDocument();
    await screen.findByText('Open on mac');
    expect(screen.getAllByText(/^You · /).length).toBeGreaterThan(0);
    expect(screen.getByText('Context compacted')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Copy the resume command' })).toHaveAttribute(
      'title',
      `Copy the resume command: claude --resume ${SESSION_ID}`,
    );
    expect(frenchLeft(main(), data)).toEqual([]);

    await user.click(screen.getByRole('button', { name: /^5 tools/ }));
    expect(screen.getByText('Tool outputs aren’t kept.')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Outline' }));
    expect(screen.getByRole('complementary', { name: 'Outline' })).toBeInTheDocument();
    expect(frenchLeft(main(), data)).toEqual([]);
    const strip = screen.getByRole('region', { name: 'Sub-agents' });
    await user.click(within(strip).getByRole('button', { expanded: false }));
    expect(strip).toHaveTextContent('3 messages');
    expect(frenchLeft(main(), data)).toEqual([]);
    await user.click(screen.getByRole('button', { name: 'More' }));
    await user.click(screen.getByRole('menuitem', { name: 'Session info' }));
    expect(document.querySelector('dl.transcript-info')).toHaveAttribute('aria-label', 'Session info');
    expect(screen.getByText('Started from')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Find' }));
    expect(screen.getByRole('textbox', { name: 'Find in the session' })).toBeInTheDocument();
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('opens a sub-agent’s transcript', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`);
    await user.click(await screen.findByRole('button', { name: /Agent: Check the other importers/ }));
    expect(await screen.findByRole('link', { name: 'Back to the session' })).toBeInTheDocument();
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('drafts a handoff in English around the hub’s text', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`);
    await user.click(await screen.findByRole('button', { name: 'Hand off to an agent' }));
    const dialog = screen.getByRole('dialog', { name: 'Hand off to an agent' });
    await within(dialog).findByDisplayValue(sessionFixtures.draft.title);
    expect(within(dialog).getByRole('radio', { name: 'Edit' })).toBeInTheDocument();
    expect(within(dialog).getByRole('button', { name: 'Create the handoff' })).toBeInTheDocument();
    expect(frenchLeft(dialog, data)).toEqual([]);
  });
});
