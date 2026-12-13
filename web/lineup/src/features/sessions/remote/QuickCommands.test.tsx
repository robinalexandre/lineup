/**
 * Quick commands of the "!" mode (docs/hub-api.md §8.4, "Quick commands"): the chips of the
 * session's repo, a tap that opens the very confirmation of a typed command (nothing is sent
 * before it), the editing dialog with its limits and refusals, and a hub without them.
 */

import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { FEATURES } from '../../../api/about';
import { forgetStepUp } from '../../../auth/passkey';
import { aboutStore } from '../../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { quickLabel, quickProblem } from './model';
import { quickCommands, shellCommands, shellRights, shellStatus } from './testFixtures';

const data = dataStrings(sessionFixtures, fixtures.overview, shellStatus, shellCommands, shellRights, quickCommands);
const SHELL_PATH = '/hub/v1/sessions/remote/shell';
const QUICK_PATH = '/hub/v1/sessions/remote/quick-commands';

beforeEach(() => {
  inEnglish();
});

afterEach(() => {
  vi.unstubAllGlobals();
  forgetStepUp();
});

const created = { status: 201, body: { command: { ...shellCommands[0], id: 'rc_0000000000000019', text: 'npm test', state: 'queued' } } };

function open(extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    'GET /hub/v1/sessions/remote': { body: shellStatus },
    'GET /hub/v1/sessions/remote/commands': { body: { commands: [] } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [] } },
    [`GET /hub/v1/sessions/${SESSION_ID}/rights`]: { body: shellRights },
    [`GET ${QUICK_PATH}`]: { body: quickCommands },
    ...extra,
  });
  return { ...renderApp(`/session/${SESSION_ID}`), calls };
}

const posted = (calls: FetchCall[], path: string) => calls.filter((call) => call.method !== 'GET' && call.path === path);

async function enterShell(user: ReturnType<typeof userEvent.setup>) {
  await user.type(await screen.findByRole('textbox', { name: 'Message to the session' }), '!');
  return screen.getByRole('textbox', { name: 'Shell command to run' });
}

const bar = () => screen.findByRole('group', { name: 'Quick commands' });

describe('the chips', () => {
  it('shows the session’s repo commands above the box, the label on the chip and the whole command as its title', async () => {
    const user = userEvent.setup();
    open();
    await enterShell(user);
    const chips = within(await bar());
    expect(chips.getByRole('button', { name: 'Tests' })).toHaveAttribute('title', 'npm test');
    expect(chips.getByRole('button', { name: 'npm run lint -- --fix' })).toHaveAttribute('title', 'npm run lint -- --fix\nnpm run format');
    expect(chips.queryByRole('button', { name: 'Build' })).toBeNull();
    expect(chips.getByRole('button', { name: 'Edit' })).toBeInTheDocument();
    expect(frenchLeft(document.querySelector('main')!, data)).toEqual([]);
  });

  it('is not shown in the message mode', async () => {
    open();
    await screen.findByRole('textbox', { name: 'Message to the session' });
    expect(screen.queryByRole('group', { name: 'Quick commands' })).toBeNull();
  });

  it('is not offered, and asks nothing, on a hub without sessions_quick_commands', async () => {
    aboutStore.set({ ...aboutStore.get(), features: FEATURES.filter((name) => name !== 'sessions_quick_commands') });
    const user = userEvent.setup();
    const { calls } = open();
    await enterShell(user);
    expect(screen.queryByRole('group', { name: 'Quick commands' })).toBeNull();
    expect(calls.some((call) => call.path === QUICK_PATH)).toBe(false);
  });

  it('is not shown when the hub answers not found', async () => {
    const user = userEvent.setup();
    open({ [`GET ${QUICK_PATH}`]: { status: 404, body: { code: 'not_found', detail: 'Not found.' } } });
    await enterShell(user);
    expect(screen.queryByRole('group', { name: 'Quick commands' })).toBeNull();
  });

  it('is not shown for a session without a repo', async () => {
    const user = userEvent.setup();
    open({
      [`GET /hub/v1/sessions/${SESSION_ID}`]: {
        body: { ...sessionFixtures.session, session: { ...sessionFixtures.session.session, repo: null } },
      },
    });
    await enterShell(user);
    expect(screen.queryByRole('group', { name: 'Quick commands' })).toBeNull();
  });

  it('says what it is for when the repo has none yet', async () => {
    const user = userEvent.setup();
    open({ [`GET ${QUICK_PATH}`]: { body: { ...quickCommands, repos: [] } } });
    await enterShell(user);
    expect(within(await bar()).getByText('No quick commands for widgets.')).toBeInTheDocument();
  });
});

describe('running one', () => {
  it('opens the confirmation with the exact command, sends nothing before it, and posts with confirmed after Run', async () => {
    const user = userEvent.setup();
    const { calls } = open({ [`POST ${SHELL_PATH}`]: created });
    const box = await enterShell(user);
    await user.type(box, 'git status');
    await user.selectOptions(screen.getByRole('combobox', { name: 'Time limit' }), '120');
    await user.click(within(await bar()).getByRole('button', { name: 'npm run lint -- --fix' }));

    const dialog = screen.getByRole('alertdialog', { name: 'Run this command on mac?' });
    expect(within(dialog).getByLabelText('Command').textContent).toBe('npm run lint -- --fix\nnpm run format');
    expect(dialog).toHaveTextContent('Time limit2 min');
    expect(within(dialog).getByRole('button', { name: 'Cancel' })).toHaveFocus();
    expect(posted(calls, SHELL_PATH)).toHaveLength(0);

    await user.keyboard('{Enter}');
    expect(screen.queryByRole('alertdialog')).toBeNull();
    expect(posted(calls, SHELL_PATH)).toHaveLength(0);
    expect(screen.getByRole('textbox', { name: 'Shell command to run' })).toHaveValue('git status');

    await user.click(within(await bar()).getByRole('button', { name: 'Tests' }));
    await user.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Run' }));
    expect(await screen.findByText('Command sent. mac runs it as soon as it can.')).toBeInTheDocument();
    const [shell] = posted(calls, SHELL_PATH);
    expect(shell?.body).toEqual({ session_id: SESSION_ID, command: 'npm test', timeout_seconds: 120, confirmed: true });
    expect(shell?.headers.get('Idempotency-Key')).toBeTruthy();
    expect(posted(calls, SHELL_PATH)).toHaveLength(1);
    expect(screen.getByRole('textbox', { name: 'Shell command to run' })).toHaveValue('git status');
  });

  it('keeps the same refusals as a typed command, in words', async () => {
    const user = userEvent.setup();
    open({ [`POST ${SHELL_PATH}`]: { status: 409, body: { code: 'shell_off', detail: 'No.' } } });
    await enterShell(user);
    await user.click(within(await bar()).getByRole('button', { name: 'Tests' }));
    await user.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Run' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Shell commands are off on this computer: run session_remote.py shell on there.');
  });
});

describe('editing', () => {
  const put = (body?: unknown) => ({ [`PUT ${QUICK_PATH}`]: { body: body ?? { repo: 'widgets', commands: quickCommands.repos[0]!.commands } } });

  async function openEditor(user: ReturnType<typeof userEvent.setup>) {
    await enterShell(user);
    await user.click(within(await bar()).getByRole('button', { name: 'Edit' }));
    return screen.getByRole('dialog', { name: 'Quick commands for widgets' });
  }

  it('adds a command and saves the repo’s whole list with a toast', async () => {
    const user = userEvent.setup();
    const { calls } = open(put());
    const dialog = await openEditor(user);
    expect(within(dialog).getByRole('textbox', { name: 'Command 1' })).toHaveValue('npm test');
    expect(dialog).toHaveTextContent('2 / 3');
    await user.click(within(dialog).getByRole('button', { name: 'Add a command' }));
    await user.type(within(dialog).getByRole('textbox', { name: 'Name of command 3 (optional)' }), 'Build');
    await user.type(within(dialog).getByRole('textbox', { name: 'Command 3' }), 'make build');
    expect(within(dialog).getByRole('button', { name: 'Add a command' })).toBeDisabled();
    expect(dialog).toHaveTextContent('At most 3 commands for this repo.');
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));

    expect(await screen.findByText('Quick commands for widgets saved.')).toBeInTheDocument();
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(posted(calls, QUICK_PATH)[0]?.body).toEqual({
      repo: 'widgets',
      commands: [
        { id: 'qc_1a2b3c4d', label: 'Tests', command: 'npm test' },
        { id: 'qc_5e6f7a8b', command: 'npm run lint -- --fix\nnpm run format' },
        { label: 'Build', command: 'make build' },
      ],
    });
    expect(posted(calls, SHELL_PATH)).toHaveLength(0);
  });

  it('renames, reorders and deletes', async () => {
    const user = userEvent.setup();
    const { calls } = open(put());
    const dialog = await openEditor(user);
    expect(within(dialog).getByRole('button', { name: 'Move command 1 up' })).toBeDisabled();
    expect(within(dialog).getByRole('button', { name: 'Move command 2 down' })).toBeDisabled();
    await user.click(within(dialog).getByRole('button', { name: 'Move command 2 up' }));
    const name = within(dialog).getByRole('textbox', { name: 'Name of command 2 (optional)' });
    await user.clear(name);
    await user.type(name, 'All tests');
    await user.click(within(dialog).getByRole('button', { name: 'Delete command 1' }));
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    await screen.findByText('Quick commands for widgets saved.');
    expect(posted(calls, QUICK_PATH)[0]?.body).toEqual({
      repo: 'widgets',
      commands: [{ id: 'qc_1a2b3c4d', label: 'All tests', command: 'npm test' }],
    });
  });

  it('saves what is typed in the box as a quick command, and never runs it', async () => {
    const user = userEvent.setup();
    const { calls } = open(put());
    const box = await enterShell(user);
    await user.type(box, 'npm run build');
    await user.click(within(await bar()).getByRole('button', { name: 'Save as quick command' }));
    const dialog = screen.getByRole('dialog', { name: 'Quick commands for widgets' });
    expect(within(dialog).getByRole('textbox', { name: 'Command 3' })).toHaveValue('npm run build');
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    await screen.findByText('Quick commands for widgets saved.');
    expect(posted(calls, QUICK_PATH)[0]?.body).toMatchObject({ commands: [{}, {}, { command: 'npm run build' }] });
    expect(posted(calls, SHELL_PATH)).toHaveLength(0);
    expect(screen.getByRole('textbox', { name: 'Shell command to run' })).toHaveValue('npm run build');
  });

  it('forgets the repo with an empty list, and explains what quick commands are', async () => {
    const user = userEvent.setup();
    const { calls } = open(put({ repo: 'widgets', commands: [] }));
    const dialog = await openEditor(user);
    expect(dialog).toHaveTextContent('nothing runs without your confirmation');
    await user.click(within(dialog).getByRole('button', { name: 'Delete command 1' }));
    await user.click(within(dialog).getByRole('button', { name: 'Delete command 1' }));
    expect(within(dialog).getByText('No quick commands yet. Add one below.')).toBeInTheDocument();
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    await screen.findByText('Quick commands for widgets saved.');
    expect(posted(calls, QUICK_PATH)[0]?.body).toEqual({ repo: 'widgets', commands: [] });
  });

  it('refuses a label or a command over its limit, a blank one, before asking the hub', async () => {
    const user = userEvent.setup();
    const { calls } = open(put());
    const dialog = await openEditor(user);
    await user.type(within(dialog).getByRole('textbox', { name: 'Name of command 1 (optional)' }), ' and far too long');
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('A name of 10 characters at most.');
    await user.clear(within(dialog).getByRole('textbox', { name: 'Name of command 1 (optional)' }));
    await user.clear(within(dialog).getByRole('textbox', { name: 'Command 1' }));
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('A command cannot be empty.');
    await user.type(within(dialog).getByRole('textbox', { name: 'Command 1' }), 'x'.repeat(201));
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('A command of 200 characters at most.');
    expect(posted(calls, QUICK_PATH)).toHaveLength(0);
  });

  it.each([
    [403, 'untrusted_pairing', undefined, /^This device was paired with a browser’s code/],
    [403, 'no_passkey', undefined, /^This browser has no passkey/],
    [409, 'too_many', undefined, 'Too many quick commands for this repo or for this hub.'],
    [422, 'invalid', 'commands[0].command', 'One of the commands is not accepted.'],
  ])('keeps the dialog open and says why in words (%s %s)', async (status, code, field, words) => {
    const user = userEvent.setup();
    open({ [`PUT ${QUICK_PATH}`]: { status, body: { code, detail: 'No.', ...(field ? { field } : {}) } } });
    const dialog = await openEditor(user);
    await user.click(within(dialog).getByRole('button', { name: 'Save' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent(words);
    expect(screen.getByRole('dialog', { name: 'Quick commands for widgets' })).toBeInTheDocument();
    expect(within(dialog).getByRole('textbox', { name: 'Command 1' })).toHaveValue('npm test');
  });
});

describe('the model', () => {
  it('names a chip by its label, else by the first line of its command', () => {
    expect(quickLabel({ label: 'Tests', command: 'npm test' })).toBe('Tests');
    expect(quickLabel({ label: null, command: 'npm run lint\nnpm run format' })).toBe('npm run lint');
    expect(quickLabel({ label: '  ', command: 'make' })).toBe('make');
  });

  it('finds the first row over a limit', () => {
    const limits = { command: 5, label: 3 };
    const row = (label: string, command: string) => ({ key: label + command, label, command });
    expect(quickProblem([row('ok', 'make')], limits)).toBeNull();
    expect(quickProblem([row('ok', 'make'), row('long!', 'make')], limits)).toMatchObject({ index: 1, field: 'label' });
    expect(quickProblem([row('', '  ')], limits)).toMatchObject({ index: 0, field: 'command' });
    expect(quickProblem([row('', 'make all')], limits)).toMatchObject({ index: 0, field: 'command' });
  });
});
