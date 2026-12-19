/**
 * The message box's menus (docs/hub-api.md §8.26): `@` for files and folders, `/` for commands and
 * skills, and saved prompts. Each is opened by what is typed, driven by the keyboard and by a tap,
 * never hijacks an email address or a path, and only fills the box: nothing is sent.
 */

import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { forgetStepUp } from '../../../auth/passkey';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { commands, remoteStatus } from '../remote/testFixtures';

const API = '/hub/v1';
const FILES = `${API}/sessions/${SESSION_ID}/files`;
const SLASH = `${API}/sessions/${SESSION_ID}/slash-commands`;
const SAVED = `${API}/sessions/remote/saved-prompts`;
const SEND = `${API}/sessions/remote/send`;
const FEATURES = ['sessions', 'sessions_remote', 'sessions_files', 'sessions_slash', 'sessions_saved_prompts'];

const tree = {
  session_id: SESSION_ID,
  name: 'widgets',
  branch: 'main',
  truncated: false,
  files: [
    { path: 'README.md', size: 10 },
    { path: 'src/app.py', size: 40 },
    { path: 'src/util/log.py', size: 30 },
    { path: 'docs/my notes.md', size: 30 },
  ],
};

const menu = {
  session_id: SESSION_ID,
  agent: 'claude',
  token: '/',
  reported_at: '2026-12-19T10:00:00Z',
  items: [
    { name: 'compact', kind: 'command', scope: 'builtin', description: null },
    { name: 'init', kind: 'command', scope: 'builtin', description: null },
    { name: 'ship', kind: 'skill', scope: 'project', description: 'Open the <b>pull request</b>' },
    { name: 'fix-issue', kind: 'command', scope: 'user', description: 'Fix a GitHub issue' },
  ],
};

const saved = {
  all: [{ id: 'sp_00000001', label: 'Answer in French', text: 'Answer in French.', space: 'perso' }],
  repos: [{ repo: 'widgets', prompts: [{ id: 'sp_00000002', label: '', text: 'Review the diff\nand list the risks.', space: 'perso' }] }],
  limits: { per_scope: 3, repos: 100, text: 200, label: 20 },
};

beforeEach(() => {
  inEnglish();
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: FEATURES });
});

afterEach(() => {
  vi.unstubAllGlobals();
  forgetStepUp();
});

function open(extra: MockRoutes = {}): FetchCall[] {
  signIn();
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/sessions`]: { body: sessionFixtures.sessions },
    [`GET ${API}/sessions/facets`]: { body: sessionFixtures.facets },
    [`GET ${API}/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET ${API}/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    [`GET ${API}/sessions/remote`]: { body: remoteStatus },
    [`GET ${API}/sessions/remote/commands`]: { body: { commands } },
    [`GET ${API}/sessions/remote/prompts`]: { body: { prompts: [] } },
    [`GET ${FILES}`]: { body: tree },
    [`GET ${SLASH}`]: { body: menu },
    [`GET ${SAVED}`]: { body: saved },
    [`POST ${SEND}`]: { status: 201, body: { command: { ...commands[0], held: null, state: 'queued' } } },
    ...extra,
  });
  renderApp(`/session/${SESSION_ID}`);
  return calls;
}

const box = () => screen.findByRole('textbox', { name: 'Message to the session' });
const asked = (calls: FetchCall[], path: string) => calls.filter((call) => call.path.split('?')[0] === path);
const posts = (calls: FetchCall[]) => calls.filter((call) => call.method === 'POST');

describe('@ for files and folders', () => {
  it('lists what matches, picks with the arrows and Enter, and writes the path the agent expects', async () => {
    const user = userEvent.setup();
    const calls = open();
    const field = await box();
    await user.type(field, 'Look at @app');
    const list = await screen.findByRole('listbox', { name: 'Files and folders' });
    expect(within(list).getAllByRole('option').map((option) => option.textContent)).toEqual(['src/app.py']);
    expect(field).toHaveAttribute('aria-activedescendant', within(list).getAllByRole('option')[0]!.id);
    await user.keyboard('{Enter}');
    expect(field).toHaveValue('Look at @src/app.py ');
    expect(screen.queryByRole('listbox')).toBeNull();
    expect(posts(calls)).toHaveLength(0);
  });

  it('quotes a path with a space, and keeps a folder open for the next letters', async () => {
    const user = userEvent.setup();
    open();
    const field = await box();
    await user.type(field, '@notes');
    await user.click(await screen.findByRole('option', { name: /docs\/my notes\.md/ }));
    expect(field).toHaveValue('@"docs/my notes.md" ');
    await user.clear(field);
    await user.type(field, '@sr');
    await user.click(await screen.findByRole('option', { name: /^src\/\s*folder/ }));
    expect(field).toHaveValue('@src/');
    expect(await screen.findByRole('option', { name: /src\/util\/log\.py/ })).toBeInTheDocument();
  });

  it('is picked by a tap too, and moves with Up and Down without recalling a prompt', async () => {
    const user = userEvent.setup();
    open();
    const field = await box();
    await user.type(field, '@src');
    const list = await screen.findByRole('listbox');
    const options = within(list).getAllByRole('option');
    expect(options.length).toBeGreaterThan(1);
    await user.keyboard('{ArrowDown}');
    expect(options[1]).toHaveAttribute('aria-selected', 'true');
    await user.keyboard('{ArrowUp}{ArrowUp}');
    expect(options[options.length - 1]).toHaveAttribute('aria-selected', 'true');
    await user.click(options[0]!);
    expect((field as HTMLTextAreaElement).value).toMatch(/^@src\/?\S* ?$/);
  });

  it('closes with Escape and then Enter is a new line again', async () => {
    const user = userEvent.setup();
    open();
    const field = await box();
    await user.type(field, '@app');
    await screen.findByRole('listbox');
    await user.keyboard('{Escape}');
    expect(screen.queryByRole('listbox')).toBeNull();
    await user.keyboard('{Enter}');
    expect(field).toHaveValue('@app\n');
  });

  it('does not stop Ctrl+Enter from sending', async () => {
    const user = userEvent.setup();
    const calls = open();
    const field = await box();
    await user.type(field, 'Check @app');
    await screen.findByRole('listbox');
    await user.keyboard('{Control>}{Enter}{/Control}');
    await vi.waitFor(() => expect(posts(calls)).toHaveLength(1));
    expect(posts(calls)[0]!.body).toMatchObject({ text: 'Check @app' });
  });

  it('never opens on an email address, and asks the computer nothing for one', async () => {
    const user = userEvent.setup();
    const calls = open();
    const field = await box();
    await user.type(field, 'write to me@example.com or (@x');
    expect(screen.queryByRole('listbox')).toBeNull();
    expect(asked(calls, FILES)).toHaveLength(0);
    expect(field).toHaveValue('write to me@example.com or (@x');
  });

  it('says why when the computer keeps its files off, only for a bare @', async () => {
    const user = userEvent.setup();
    open({ [`GET ${FILES}`]: { status: 409, body: { code: 'files_off', detail: 'off' } } });
    const field = await box();
    await user.type(field, '@');
    expect(await screen.findByText(/Files are off on this computer/)).toBeInTheDocument();
    await user.type(field, 'alice');
    expect(screen.queryByText(/Files are off on this computer/)).toBeNull();
  });

  it('is not offered, and asks nothing, on a hub without the files', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: FEATURES.filter((name) => name !== 'sessions_files') });
    const user = userEvent.setup();
    const calls = open();
    await user.type(await box(), '@app');
    expect(screen.queryByRole('listbox')).toBeNull();
    expect(asked(calls, FILES)).toHaveLength(0);
  });
});

describe('/ for commands and skills', () => {
  it('lists the commands, shows each description as plain text and writes the command, never sending it', async () => {
    const user = userEvent.setup();
    const calls = open();
    const field = await box();
    await user.type(field, '/s');
    const list = await screen.findByRole('listbox', { name: 'Commands and skills' });
    const names = within(list).getAllByRole('option').map((option) => option.querySelector('.aids-menu__primary')?.textContent);
    // A name that starts with it first, then one that holds it.
    expect(names).toEqual(['/ship', '/fix-issue']);
    // Someone else's text is shown as text, not as markup.
    expect(screen.getByText('Open the <b>pull request</b>')).toBeInTheDocument();
    expect(list.querySelector('b')).toBeNull();
    await user.click(within(list).getByRole('option', { name: /\/ship/ }));
    expect(field).toHaveValue('/ship ');
    expect(posts(calls)).toHaveLength(0);
  });

  it('describes a built-in command in the app’s words', async () => {
    const user = userEvent.setup();
    open();
    await user.type(await box(), '/comp');
    expect(await screen.findByText('Compact the conversation to free up context')).toBeInTheDocument();
  });

  it('opens only at the start of the message, and never on a path', async () => {
    const user = userEvent.setup();
    const calls = open();
    const field = await box();
    await user.type(field, 'then /co');
    expect(screen.queryByRole('listbox')).toBeNull();
    expect(asked(calls, SLASH)).toHaveLength(0);
    await user.clear(field);
    await user.type(field, '/usr/bin/env');
    expect(screen.queryByRole('listbox')).toBeNull();
    expect(field).toHaveValue('/usr/bin/env');
    await user.keyboard('{Enter}');
    expect(field).toHaveValue('/usr/bin/env\n');
  });

  it('stays closed when nothing matches, so Enter is a new line', async () => {
    const user = userEvent.setup();
    open();
    const field = await box();
    await user.type(field, '/etc');
    await vi.waitFor(() => expect(screen.queryByText('Reading the session’s commands…')).toBeNull());
    expect(screen.queryByRole('listbox')).toBeNull();
    await user.keyboard('{Enter}');
    expect(field).toHaveValue('/etc\n');
  });

  it('says so when the runner is too old', async () => {
    const user = userEvent.setup();
    open({ [`GET ${SLASH}`]: { status: 409, body: { code: 'runner_too_old', detail: 'old' } } });
    await user.type(await box(), '/');
    expect(await screen.findByText('This computer’s runner needs an update to list commands.')).toBeInTheDocument();
  });

  it('is not offered on a hub without sessions_slash', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: FEATURES.filter((name) => name !== 'sessions_slash') });
    const user = userEvent.setup();
    const calls = open();
    await user.type(await box(), '/co');
    expect(screen.queryByRole('listbox')).toBeNull();
    expect(asked(calls, SLASH)).toHaveLength(0);
  });
});

describe('saved prompts', () => {
  it('offers the repository’s prompts and the ones for all, and only fills the box', async () => {
    const user = userEvent.setup();
    const calls = open();
    const field = await box();
    await user.type(field, 'Context:');
    await user.click(await screen.findByRole('button', { name: 'Saved prompts' }));
    const list = screen.getByRole('list', { name: 'Saved prompts' });
    expect(within(list).getByRole('list', { name: 'For widgets' })).toBeInTheDocument();
    expect(within(list).getByRole('list', { name: 'For all repositories' })).toBeInTheDocument();
    await user.click(within(list).getByRole('button', { name: 'Review the diff' }));
    expect(field).toHaveValue('Context:\n\nReview the diff\nand list the risks.');
    expect(await screen.findByText('Prompt inserted in the message. Nothing is sent.')).toBeInTheDocument();
    expect(posts(calls)).toHaveLength(0);
  });

  it('creates, edits and deletes through the dialog, one list replaced at a time', async () => {
    const user = userEvent.setup();
    const puts: unknown[] = [];
    open({
      [`PUT ${SAVED}`]: (init) => {
        const body = JSON.parse(String(init.body));
        puts.push(body);
        return { body: { repo: body.repo, prompts: body.prompts.map((p: object, i: number) => ({ id: `sp_0000010${i}`, label: '', space: 'perso', ...p })), limits: saved.limits } };
      },
    });
    await user.type(await box(), 'Always run the linter');
    await user.click(await screen.findByRole('button', { name: 'Saved prompts' }));
    await user.click(screen.getByRole('button', { name: 'Save the message as a prompt' }));
    const dialog = await screen.findByRole('dialog', { name: 'Saved prompts' });
    // The message is seeded in the repository's list; the one for all is left alone.
    expect(within(dialog).getByRole('textbox', { name: 'Text of prompt 2' })).toHaveValue('Always run the linter');
    await user.type(within(dialog).getByRole('textbox', { name: 'Name of prompt 2 (optional)' }), 'Lint');
    await user.click(within(dialog).getByRole('button', { name: 'Delete prompt 1' }));
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    await vi.waitFor(() => expect(puts).toHaveLength(1));
    expect(puts[0]).toEqual({ repo: 'widgets', prompts: [{ label: 'Lint', text: 'Always run the linter' }] });
    expect(await screen.findByText('Prompts saved.')).toBeInTheDocument();
  });

  it('checks the limits before asking, and says when the hub refuses a secret', async () => {
    const user = userEvent.setup();
    const calls = open({
      [`PUT ${SAVED}`]: { status: 422, body: { code: 'secret', detail: 'key', field: 'prompts[0]' } },
    });
    await user.click(await screen.findByRole('button', { name: 'Saved prompts' }));
    await user.click(screen.getByRole('button', { name: 'Edit' }));
    const dialog = await screen.findByRole('dialog', { name: 'Saved prompts' });
    await user.clear(within(dialog).getByRole('textbox', { name: 'Text of prompt 1' }));
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    expect(await within(dialog).findByText('A prompt cannot be empty.')).toBeInTheDocument();
    expect(calls.filter((call) => call.method === 'PUT')).toHaveLength(0);
    await user.type(within(dialog).getByRole('textbox', { name: 'Text of prompt 1' }), 'token here');
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    expect(await within(dialog).findByText('One of the prompts looks like a key or a token: nothing was saved.')).toBeInTheDocument();
  });

  it('is not offered on a hub without sessions_saved_prompts', async () => {
    aboutStore.set({
      assistant_name: 'Sam',
      languages: ['fr', 'en'],
      features: FEATURES.filter((name) => name !== 'sessions_saved_prompts'),
    });
    const calls = open();
    await box();
    expect(screen.queryByRole('button', { name: 'Saved prompts' })).toBeNull();
    expect(asked(calls, SAVED)).toHaveLength(0);
  });
});
