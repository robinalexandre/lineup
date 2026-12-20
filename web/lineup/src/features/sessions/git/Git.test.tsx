/**
 * A session's Git dialog (docs/hub-api.md §8.19, `sessions_git`): offered only where the hub lists
 * it, every write confirmed on its exact text first and carrying what the screen read, a drafted
 * text only after the user agreed to send the diff, a failed hook's output shown as data and sent
 * to the session only after the user saw the message, and a force push as its own action.
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { FEATURES } from '../../../api/about';
import { forgetStepUp } from '../../../auth/passkey';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../../test/renderApp';
import { terminalRights, terminalStatus } from '../remote/testFixtures';
import { SESSION_ID, sessionFixtures } from '../testFixtures';

const GIT = `/hub/v1/sessions/${SESSION_ID}/git`;
const HEAD = 'a'.repeat(40);
const PRINT = 'b'.repeat(32);

const folder = (extra: Record<string, unknown> = {}) => ({
  branch: 'feat/x',
  upstream: 'origin/feat/x',
  ahead: 0,
  behind: 0,
  head: HEAD,
  fingerprint: PRINT,
  files: [
    { path: 'src/a.py', status: 'M' },
    { path: 'notes.md', status: '?' },
  ],
  truncated: false,
  repo: 'acme/widgets',
  default_branch: 'main',
  commits: ['feat: add a'],
  ...extra,
});

const view = (extra: Record<string, unknown> = {}) => ({
  session_id: SESSION_ID,
  machine: 'mac',
  runner: 'ready',
  writes: 'on',
  state: folder(),
  read_at: '2026-12-19T10:00:00Z',
  requests: [],
  ...extra,
});

beforeEach(() => {
  inEnglish();
  aboutStore.set({ ...aboutStore.get(), features: [...FEATURES] });
});
afterEach(() => {
  vi.unstubAllGlobals();
  forgetStepUp();
});

function open(path: string, git: unknown, extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    'GET /hub/v1/sessions/remote': { body: terminalStatus },
    'GET /hub/v1/sessions/remote/commands': { body: { commands: [] } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [] } },
    [`GET /hub/v1/sessions/${SESSION_ID}/rights`]: { body: terminalRights },
    [`GET ${GIT}`]: typeof git === 'function' ? (git as never) : { body: git },
    ...extra,
  });
  return { ...renderApp(path), calls };
}

const posted = (calls: ReturnType<typeof open>['calls'], path: string) => calls.filter((call) => call.method === 'POST' && call.path === path);

async function openGit(user: ReturnType<typeof userEvent.setup>) {
  await user.click(await screen.findByRole('button', { name: 'Git' }));
  return await screen.findByRole('dialog');
}

describe('the Git button', () => {
  it('is not offered on a hub without sessions_git', async () => {
    aboutStore.set({ ...aboutStore.get(), features: FEATURES.filter((name) => name !== 'sessions_git') });
    open(`/session/${SESSION_ID}`, view());
    await screen.findByRole('textbox', { name: 'Message to the session' });
    expect(screen.queryByRole('button', { name: 'Git' })).toBeNull();
  });

  it('shows the branch and the files a commit would take', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, view());
    const dialog = await openGit(user);
    expect(await within(dialog).findByText('Branch feat/x')).toBeInTheDocument();
    expect(within(dialog).getByText('src/a.py')).toBeInTheDocument();
    expect(within(dialog).getByText('notes.md')).toBeInTheDocument();
  });

  it('says how to turn writes on when the computer has not', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, view({ writes: 'off', state: null }));
    const dialog = await openGit(user);
    expect(await within(dialog).findByText('Git writes are off on this computer: run session_remote.py git on there.')).toBeInTheDocument();
    expect(within(dialog).queryByRole('textbox', { name: 'Commit message' })).toBeNull();
  });
});

describe('committing', () => {
  it('confirms the exact action first, then sends the message and the fingerprint it read', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, view(), {
      [`POST ${GIT}/commit`]: { status: 202, body: { request: { id: 'gw_1', kind: 'commit', state: 'queued' } } },
    });
    const dialog = await openGit(user);
    await user.type(await within(dialog).findByRole('textbox', { name: 'Commit message' }), 'feat: add a');
    await user.click(within(dialog).getByRole('button', { name: 'Commit…' }));
    const confirm = await screen.findByRole('alertdialog', { name: 'Commit these changes?' });
    expect(confirm).toHaveTextContent('2 file(s) will be added with “git add -A”');
    expect(confirm).toHaveTextContent('feat/x');
    expect(posted(calls, `${GIT}/commit`)).toHaveLength(0);
    await user.click(within(confirm).getByRole('button', { name: 'Commit' }));
    await waitFor(() => expect(posted(calls, `${GIT}/commit`)).toHaveLength(1));
    expect(posted(calls, `${GIT}/commit`)[0]?.body).toEqual({ message: 'feat: add a', fingerprint: PRINT, confirmed: true });
  });

  it('shows a refusing hook’s output as text and sends the fix message only after it was seen', async () => {
    const user = userEvent.setup();
    const hook = { id: 'gw_2', kind: 'commit', state: 'failed', code: 'hook_failed', detail: 'lint failed\n<img src=x onerror=alert(1)>' };
    const { calls } = open(`/session/${SESSION_ID}`, view({ requests: [hook] }), {
      [`GET ${GIT}/fix-draft`]: { body: { request: 'gw_2', kind: 'commit', text: 'The commit did not go through.\n=====OUTPUT 1\nlint failed\n=====OUTPUT 1' } },
      'POST /hub/v1/sessions/remote/send': { status: 202, body: { command: { id: 'cmd_1', state: 'queued', session_id: SESSION_ID } } },
    });
    const dialog = await openGit(user);
    const output = await within(dialog).findByText(/lint failed/);
    expect(output.tagName).toBe('PRE');
    expect(output.querySelector('img')).toBeNull();
    await user.click(within(dialog).getByRole('button', { name: 'Ask the session to fix' }));
    const field = await within(dialog).findByRole('textbox', { name: 'Message to the session' });
    expect((field as HTMLTextAreaElement).value).toContain('=====OUTPUT 1');
    expect(calls.some((c) => c.path === '/hub/v1/sessions/remote/send')).toBe(false);
    await user.click(within(dialog).getByRole('button', { name: 'Send to the session' }));
    await waitFor(() => expect(posted(calls, '/hub/v1/sessions/remote/send')).toHaveLength(1));
    const body = posted(calls, '/hub/v1/sessions/remote/send')[0]?.body as { session_id: string; text: string };
    expect(body.session_id).toBe(SESSION_ID);
    expect(body.text).toContain('lint failed');
  });
});

describe('drafting', () => {
  it('sends nothing to the model before the user agrees, then fills the message', async () => {
    const user = userEvent.setup();
    let asked = false;
    const { calls } = open(
      `/session/${SESSION_ID}`,
      () => ({
        body: view({
          requests: asked ? [{ id: 'gw_3', kind: 'draft', scope: 'commit', state: 'done', draft: { message: 'feat(core): add a' } }] : [],
        }),
      }),
      {
        [`POST ${GIT}/draft`]: () => {
          asked = true;
          return { status: 202, body: { request: { id: 'gw_3', kind: 'draft', scope: 'commit', state: 'queued' } } };
        },
      },
    );
    const dialog = await openGit(user);
    await user.click(await within(dialog).findByRole('button', { name: 'Draft from the changes' }));
    const confirm = await screen.findByRole('alertdialog', { name: 'Send the changes to the server’s model?' });
    expect(confirm).toHaveTextContent('no tool and no write access');
    expect(posted(calls, `${GIT}/draft`)).toHaveLength(0);
    await user.click(within(confirm).getByRole('button', { name: 'Send and draft' }));
    await waitFor(() => expect(posted(calls, `${GIT}/draft`)).toHaveLength(1));
    expect(posted(calls, `${GIT}/draft`)[0]?.body).toEqual({ scope: 'commit', fingerprint: PRINT, confirmed: true });
    await waitFor(() => expect((screen.getByRole('textbox', { name: 'Commit message' }) as HTMLTextAreaElement).value).toBe('feat(core): add a'));
  });
});

describe('pushing', () => {
  const ahead = view({ state: folder({ ahead: 2, files: [] }) });

  it('confirms, then pushes the head it read without forcing', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, ahead, {
      [`POST ${GIT}/push`]: { status: 202, body: { request: { id: 'gw_4', kind: 'push', state: 'queued' } } },
    });
    const dialog = await openGit(user);
    await user.click(await within(dialog).findByRole('button', { name: 'Push the branch…' }));
    const confirm = await screen.findByRole('alertdialog', { name: 'Push the branch?' });
    await user.click(within(confirm).getByRole('button', { name: 'Push' }));
    await waitFor(() => expect(posted(calls, `${GIT}/push`)).toHaveLength(1));
    expect(posted(calls, `${GIT}/push`)[0]?.body).toEqual({ head: HEAD, force: false, confirmed: true });
  });

  it('keeps a force push apart, with its own warning and confirmation', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, ahead, {
      [`POST ${GIT}/push`]: { status: 202, body: { request: { id: 'gw_5', kind: 'push', state: 'queued' } } },
    });
    const dialog = await openGit(user);
    expect(await within(dialog).findByText(/--force-with-lease/)).toBeInTheDocument();
    await user.click(within(dialog).getByRole('button', { name: 'Force push (with lease)…' }));
    const confirm = await screen.findByRole('alertdialog', { name: 'Force the push?' });
    expect(posted(calls, `${GIT}/push`)).toHaveLength(0);
    await user.click(within(confirm).getByRole('button', { name: 'Force the push' }));
    await waitFor(() => expect(posted(calls, `${GIT}/push`)).toHaveLength(1));
    expect(posted(calls, `${GIT}/push`)[0]?.body).toEqual({ head: HEAD, force: true, confirmed: true });
  });

  it('offers no force push on a default branch', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, view({ state: folder({ branch: 'main', upstream: 'origin/main' }) }));
    const dialog = await openGit(user);
    expect(await within(dialog).findByRole('button', { name: 'Force push (with lease)…' })).toBeDisabled();
    expect(within(dialog).getByText('Never on main, master, trunk or develop.')).toBeInTheDocument();
  });
});

describe('the pull request', () => {
  it('waits for a pushed branch, then opens it with the edited title and the base, after a confirmation', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, view(), {
      [`GET ${GIT}/pull-request/draft`]: {
        body: { repo: 'acme/widgets', head: 'feat/x', base: 'main', draft: false, template: true, title: 'feat: add a', body: '- feat: add a\n\nCloses #12' },
      },
      [`POST ${GIT}/pull-request`]: { status: 201, body: { repo: 'acme/widgets', number: 77, url: 'https://github.com/acme/widgets/pull/77', draft: true } },
    });
    const dialog = await openGit(user);
    await user.click(await within(dialog).findByRole('button', { name: 'Open a pull request…' }));
    const title = await within(dialog).findByRole('textbox', { name: 'Title' });
    expect(within(dialog).getByRole('textbox', { name: 'Description' })).toHaveValue('- feat: add a\n\nCloses #12');
    await user.clear(title);
    await user.type(title, 'feat: add a, properly');
    await user.click(within(dialog).getByRole('checkbox', { name: 'Open as a draft' }));
    await user.click(within(dialog).getByRole('button', { name: 'Open the pull request' }));
    const confirm = await screen.findByRole('alertdialog', { name: 'Open the pull request' });
    expect(posted(calls, `${GIT}/pull-request`)).toHaveLength(0);
    await user.click(within(confirm).getByRole('button', { name: 'Open the pull request' }));
    await waitFor(() => expect(posted(calls, `${GIT}/pull-request`)).toHaveLength(1));
    expect(posted(calls, `${GIT}/pull-request`)[0]?.body).toEqual({
      title: 'feat: add a, properly',
      body: '- feat: add a\n\nCloses #12',
      base: 'main',
      head: 'feat/x',
      draft: true,
      confirmed: true,
    });
  });

  it('asks to push first when the branch is not on the remote', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, view({ state: folder({ upstream: null, ahead: null }) }));
    const dialog = await openGit(user);
    expect(await within(dialog).findByText('Push the branch first.')).toBeInTheDocument();
    expect(within(dialog).getByRole('button', { name: 'Open a pull request…' })).toBeDisabled();
  });
});
