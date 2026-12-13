/**
 * Shell commands from the composer (docs/hub-api.md §8.4, "Shell commands", #421): the "!"
 * mode, the confirmation before anything is sent, the errors in words, the commands listed,
 * their second confirmation, their output in the transcript, and the rights page.
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { FEATURES } from '../../../api/about';
import { forgetStepUp } from '../../../auth/passkey';
import { outbox } from '../../../shared/appOutbox';
import { aboutStore } from '../../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, unreachable, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { b64url, fakeWebAuthn } from '../../../test/webauthn';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { commands, remoteStatus, rights, shellCommands, shellMessages, shellPrompt, shellRights, shellStatus } from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');
const data = dataStrings(sessionFixtures, fixtures.overview, shellStatus, shellCommands, shellPrompt, shellRights, shellMessages);

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  inEnglish();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  forgetStepUp();
});

const created = {
  status: 201,
  body: { command: { ...shellCommands[0], id: 'rc_0000000000000019', text: 'npm test', state: 'queued' } },
};

function open(path: string, extra: MockRoutes = {}) {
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
    ...extra,
  });
  return { ...renderApp(path), calls };
}

const posted = (calls: FetchCall[], path: string) => calls.filter((call) => call.method !== 'GET' && call.path === path);
const main = () => document.querySelector('main')!;
const SHELL_PATH = '/hub/v1/sessions/remote/shell';

/** Types "!" in the empty message box, then the command. */
async function typeCommand(user: ReturnType<typeof userEvent.setup>, command: string) {
  await user.type(await screen.findByRole('textbox', { name: 'Message to the session' }), '!');
  await user.type(screen.getByRole('textbox', { name: 'Shell command to run' }), command);
}

describe('the "!" mode', () => {
  it('is not offered on a hub without sessions_shell', async () => {
    aboutStore.set({ ...aboutStore.get(), features: FEATURES.filter((name) => name !== 'sessions_shell') });
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`);
    const box = await screen.findByRole('textbox', { name: 'Message to the session' });
    expect(screen.queryByRole('button', { name: 'Shell command' })).toBeNull();
    await user.type(box, '!ls');
    expect(box).toHaveValue('!ls');
    expect(screen.queryByRole('textbox', { name: 'Shell command to run' })).toBeNull();
  });

  it('is not offered while the computer cannot take work', async () => {
    open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote': { body: { ...shellStatus, machines: [{ ...shellStatus.machines[0], computer: 'off', ready: false }] } },
    });
    expect(await screen.findByRole('textbox', { name: 'Message to the session' })).toBeDisabled();
    expect(screen.queryByRole('button', { name: 'Shell command' })).toBeNull();
  });

  it('is turned off on the computer: the toggle says how to turn it on, and "!" stays a message', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote': { body: { ...shellStatus, machines: [{ ...shellStatus.machines[0], shell: 'off' }] } },
    });
    const toggle = await screen.findByRole('button', { name: 'Shell command' });
    expect(toggle).toHaveAttribute('aria-disabled', 'true');
    await user.click(toggle);
    expect(screen.getByText('Shell commands are off on mac: run session_remote.py shell on on that computer.')).toHaveAttribute('role', 'status');
    expect(toggle).toHaveAttribute('aria-pressed', 'false');
    const box = screen.getByRole('textbox', { name: 'Message to the session' });
    await user.type(box, '!ls');
    expect(box).toHaveValue('!ls');
  });

  it('says what to do on an older runner that never said', async () => {
    open(`/session/${SESSION_ID}`, { 'GET /hub/v1/sessions/remote': { body: remoteStatus } });
    const user = userEvent.setup();
    await user.click(await screen.findByRole('button', { name: 'Shell command' }));
    expect(screen.getByText(/^mac hasn’t said whether it takes shell commands: update its runner \(1\.3 or later\)/)).toHaveAttribute('role', 'status');
  });

  it('enters with "!" typed first, hides what a command cannot take, and goes back', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, { 'GET /hub/v1/sessions/remote/activity': { body: { items: [], last: 0, active: false } } });
    expect(await screen.findByRole('button', { name: 'Attach images' })).toBeInTheDocument();
    await user.type(screen.getByRole('textbox', { name: 'Message to the session' }), '!');
    const box = screen.getByRole('textbox', { name: 'Shell command to run' });
    expect(box).toHaveValue('');
    expect(box).toHaveClass('t-mono');
    expect(screen.getByRole('button', { name: 'Shell command' })).toHaveAttribute('aria-pressed', 'true');
    expect(screen.queryByRole('combobox', { name: 'Mode' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Attach images' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Send now' })).toBeNull();
    expect(screen.getByRole('combobox', { name: 'Time limit' })).toHaveValue('60');
    expect(screen.getByText('Shell command, run in the session’s folder on mac.')).toBeInTheDocument();
    expect(frenchLeft(main(), data)).toEqual([]);

    await user.click(screen.getByRole('button', { name: 'Back to message' }));
    expect(screen.getByRole('textbox', { name: 'Message to the session' })).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Shell command' }));
    await user.type(screen.getByRole('textbox', { name: 'Shell command to run' }), '{Backspace}');
    expect(screen.getByRole('textbox', { name: 'Message to the session' })).toBeInTheDocument();
  });
});

describe('sending a command', () => {
  it('shows the whole command first, never runs on Return, and posts only after Run', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, { [`POST ${SHELL_PATH}`]: created });
    await typeCommand(user, 'npm test{Enter}npm run lint -- --fix');
    await user.selectOptions(screen.getByRole('combobox', { name: 'Time limit' }), '120');
    await user.click(screen.getByRole('button', { name: 'Run…' }));

    const dialog = screen.getByRole('alertdialog', { name: 'Run this command on mac?' });
    expect(within(dialog).getByLabelText('Command').textContent).toBe('npm test\nnpm run lint -- --fix');
    expect(dialog).toHaveTextContent('Computermac');
    expect(dialog).toHaveTextContent('Folderwidgets · fix/importer/paris-dates');
    expect(dialog).toHaveTextContent('Time limit2 min');
    expect(dialog).toHaveTextContent('It runs as a shell in the session’s folder. Its output joins the transcript, and Claude reads it in its next turn.');
    expect(within(dialog).getByRole('button', { name: 'Cancel' })).toHaveFocus();
    expect(frenchLeft(dialog, data)).toEqual([]);
    expect(posted(calls, SHELL_PATH)).toHaveLength(0);

    await user.keyboard('{Enter}');
    expect(screen.queryByRole('alertdialog')).toBeNull();
    expect(posted(calls, SHELL_PATH)).toHaveLength(0);
    expect(screen.getByRole('textbox', { name: 'Shell command to run' })).toHaveValue('npm test\nnpm run lint -- --fix');

    await user.click(screen.getByRole('button', { name: 'Run…' }));
    await user.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Run' }));
    expect(await screen.findByText('Command sent. mac runs it as soon as it can.')).toBeInTheDocument();
    const [shell] = posted(calls, SHELL_PATH);
    expect(shell?.body).toEqual({
      session_id: SESSION_ID,
      command: 'npm test\nnpm run lint -- --fix',
      timeout_seconds: 120,
      confirmed: true,
    });
    expect(shell?.headers.get('Idempotency-Key')).toBeTruthy();
    expect(screen.getByRole('textbox', { name: 'Message to the session' })).toHaveValue('');
    expect(posted(calls, '/hub/v1/sessions/remote/send')).toHaveLength(0);
  });

  it('opens the confirmation with Ctrl Enter too', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`);
    await typeCommand(user, 'git status');
    await user.keyboard('{Control>}{Enter}{/Control}');
    expect(screen.getByRole('alertdialog', { name: 'Run this command on mac?' })).toBeInTheDocument();
    expect(posted(calls, SHELL_PATH)).toHaveLength(0);
    await user.keyboard('{Escape}');
    expect(screen.queryByRole('alertdialog')).toBeNull();
  });

  it.each([
    [409, 'shell_off', undefined, 'Shell commands are off on this computer: run session_remote.py shell on there.'],
    [409, 'remote_off', undefined, 'This computer isn’t piloted from Lineup: turn it on in Settings › Sessions.'],
    [409, 'no_runner', undefined, 'No runner is paired on this computer.'],
    [409, 'computer_off', undefined, 'The computer turned it off on its side: run session_remote.py on there.'],
    [403, 'untrusted_pairing', undefined, /^This device was paired with a browser’s code/],
    [403, 'no_passkey', undefined, /^This browser has no passkey/],
    [422, 'invalid', 'command', 'A command of 1 to 4,000 characters.'],
    [422, 'invalid', 'timeout_seconds', 'A time limit between 1 second and 10 minutes.'],
  ])('keeps the command and says why in words (%s %s %s)', async (status, code, field, words) => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, { [`POST ${SHELL_PATH}`]: { status, body: { code, detail: 'No.', ...(field ? { field } : {}) } } });
    await typeCommand(user, 'make build');
    await user.click(screen.getByRole('button', { name: 'Run…' }));
    await user.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Run' }));
    expect(await screen.findByRole('alert')).toHaveTextContent(words);
    expect(screen.getByRole('textbox', { name: 'Shell command to run' })).toHaveValue('make build');
    expect(outbox.size).toBe(0);
  });

  it('never queues a command offline: the error stays and the command too', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, { [`POST ${SHELL_PATH}`]: created });
    await typeCommand(user, 'make build');
    unreachable((method, path) => method === 'POST' && path === SHELL_PATH);
    await user.click(screen.getByRole('button', { name: 'Run…' }));
    await user.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Run' }));
    expect(await screen.findByRole('alert')).toBeInTheDocument();
    expect(screen.getByRole('textbox', { name: 'Shell command to run' })).toHaveValue('make build');
    expect(outbox.size).toBe(0);
    expect(posted(calls, SHELL_PATH)).toHaveLength(0);
  });

  it('checks the passkey once when the browser needs it, then sends under the same key', async () => {
    const webauthn = fakeWebAuthn();
    const user = userEvent.setup();
    let tries = 0;
    const { calls } = open(`/session/${SESSION_ID}`, {
      [`POST ${SHELL_PATH}`]: () => (++tries === 1 ? { status: 403, body: { code: 'passkey_required', detail: 'Check the passkey.' } } : created),
      'POST /hub/v1/passkeys/assertion-options': {
        body: { options: { challenge: b64url('challenge-1'), rpId: 'lineup.example.com', allowCredentials: [], userVerification: 'required' } },
      },
      'POST /hub/v1/passkeys/step-up': { body: { step_up: 'su_token', expires_at: '2026-11-26T14:40:00Z' } },
    });
    await typeCommand(user, 'npm test');
    await user.click(screen.getByRole('button', { name: 'Run…' }));
    await user.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Run' }));
    expect(await screen.findByText('Command sent. mac runs it as soon as it can.')).toBeInTheDocument();
    const sends = posted(calls, SHELL_PATH);
    expect(sends).toHaveLength(2);
    expect(sends[1]!.headers.get('Idempotency-Key')).toBe(sends[0]!.headers.get('Idempotency-Key'));
    expect(webauthn.get).toHaveBeenCalledTimes(1);
    webauthn.restore();
  });

  it('sends an edited command under a new key', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      [`POST ${SHELL_PATH}`]: { status: 409, body: { code: 'no_runner', detail: 'No runner.' } },
    });
    await typeCommand(user, 'make');
    const run = async () => {
      await user.click(screen.getByRole('button', { name: 'Run…' }));
      await user.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Run' }));
      await screen.findByRole('alert');
    };
    await run();
    await run();
    await user.type(screen.getByRole('textbox', { name: 'Shell command to run' }), ' all');
    await run();
    const keys = posted(calls, SHELL_PATH).map((call) => call.headers.get('Idempotency-Key'));
    expect(keys).toHaveLength(3);
    expect(keys[1]).toBe(keys[0]);
    expect(keys[2]).not.toBe(keys[0]);
  });
});

describe('the commands sent and their prompt', () => {
  it('lists a shell command with its limit and how it ended, and cancels one that waits', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote/commands': { body: { commands: [...shellCommands, commands[2]] } },
      'POST /hub/v1/sessions/remote/commands/rc_0000000000000011/cancel': { body: { command: { ...shellCommands[0], state: 'canceled' } } },
    });
    const list = await screen.findByRole('list', { name: 'Messages from Lineup' });
    const rows = within(list).getAllByRole('listitem');
    expect(rows[0]).toHaveTextContent('Waiting for mac');
    expect(rows[0]).toHaveTextContent('limit 60 s');
    expect(rows[0]).toHaveTextContent('! npm test …');
    expect(rows[1]).toHaveTextContent('Done');
    expect(rows[1]).toHaveTextContent('limit 2 min');
    expect(rows[1]).toHaveTextContent('! Shell command');
    expect(rows[1]).toHaveTextContent('exit 0 in 2 s');
    expect(rows[2]).toHaveTextContent('Failed');
    expect(rows[2]).toHaveTextContent('stopped after 60 s');
    expect(rows[3]).not.toHaveTextContent('limit');
    expect(frenchLeft(list, data)).toEqual([]);

    await user.click(within(rows[0]!).getByRole('button', { name: 'Cancel' }));
    expect(await screen.findByText('Command canceled.')).toBeInTheDocument();
    expect(posted(calls, '/hub/v1/sessions/remote/commands/rc_0000000000000011/cancel')).toHaveLength(1);
  });

  it('asks the shared-folder confirmation through the prompt card, Deny first, no "always"', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [shellPrompt] } },
      [`POST /hub/v1/sessions/remote/prompts/${shellPrompt.id}/answer`]: { body: { prompt: { ...shellPrompt, state: 'answered', decision: 'deny' } } },
    });
    const card = await screen.findByRole('listitem', { name: 'Your shell command asks for a second confirmation' });
    expect(within(card).getByRole('note')).toHaveTextContent('Risky: changes node_modules/.venv shared with your main checkout');
    expect(card).toHaveTextContent('npm install left-pad');
    expect(within(card).getByRole('button', { name: 'Deny' })).toHaveClass('button--primary');
    expect(within(card).getByRole('button', { name: 'Allow' })).not.toHaveClass('button--primary');
    expect(within(card).queryByRole('button', { name: 'Always for this session' })).toBeNull();
    expect(within(card).queryByRole('textbox')).toBeNull();
    await user.click(within(card).getByRole('button', { name: 'Deny' }));
    expect(await screen.findByText('Denied.')).toBeInTheDocument();
    expect(posted(calls, `/hub/v1/sessions/remote/prompts/${shellPrompt.id}/answer`)[0]?.body).toEqual({ decision: 'deny' });
  });
});

describe('the transcript', () => {
  it('shows each output under its command, a failure tinted, a long one folded, and skips an unknown kind', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, { [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: shellMessages } });
    expect(await screen.findByText('The test still fails on the date.')).toBeInTheDocument();
    const outputs = document.querySelectorAll('.shell-output');
    expect(outputs).toHaveLength(2);
    const [failed, long] = [...outputs] as HTMLElement[];
    expect(failed).toHaveClass('shell-output--failed');
    expect(failed).toHaveTextContent('Output · failed');
    expect(failed!.querySelector('pre')!.textContent).toBe('FAIL src/importer.test.ts\n  expected 2 to be 3');
    expect(within(failed!).queryByRole('button', { name: 'Show the rest' })).toBeNull();
    expect(long).not.toHaveClass('shell-output--failed');
    expect(within(long!).getByText('Output')).toBeInTheDocument();
    const more = within(long!).getByRole('button', { name: 'Show the rest' });
    expect(more).toHaveAttribute('aria-expanded', 'false');
    await user.click(more);
    expect(within(long!).getByRole('button', { name: 'Fold' })).toHaveAttribute('aria-expanded', 'true');
    expect(document.querySelectorAll('.msg--shell')).toHaveLength(2);
    expect(document.querySelector('.msg--hologram')?.textContent ?? '').toBe('');
    expect(frenchLeft(main(), data)).toEqual([]);
  });
});

describe('the rights page', () => {
  it('says how shell commands run on this computer and how to turn them on', async () => {
    open(`/session/${SESSION_ID}/rights`);
    const section = await screen.findByRole('region', { name: 'Shell commands from Lineup' });
    expect(section).toHaveTextContent('Off on this computer: run session_remote.py shell on there to allow them.');
    expect(section).toHaveTextContent('Each command runs once, in the session’s folder and nowhere else.');
    expect(section).toHaveTextContent('Time limit: 60 s by default, 10 min at most.');
    expect(section).toHaveTextContent('Output kept up to 30,000 characters, secrets masked.');
    expect(section).toHaveTextContent('A command that changes node_modules or .venv shared with your main checkout asks a second time.');
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('says it is on, even before a run reported its rules', async () => {
    open(`/session/${SESSION_ID}/rights`, {
      [`GET /hub/v1/sessions/${SESSION_ID}/rights`]: {
        body: { session_id: SESSION_ID, machine: null, command_id: null, reported_at: null, rights: null, shell: { ...shellRights.shell, computer: 'on' } },
      },
    });
    expect(await screen.findByText('No run from Lineup has reported its rights for this session yet.')).toBeInTheDocument();
    expect(screen.getByRole('region', { name: 'Shell commands from Lineup' })).toHaveTextContent('On on this computer.');
  });

  it('is hidden on an older hub', async () => {
    open(`/session/${SESSION_ID}/rights`, { [`GET /hub/v1/sessions/${SESSION_ID}/rights`]: { body: rights } });
    expect(await screen.findByRole('region', { name: 'Permission rules' })).toBeInTheDocument();
    expect(screen.queryByRole('region', { name: 'Shell commands from Lineup' })).toBeNull();
  });

  it('reads in French with tu', async () => {
    aboutStore.set({ ...aboutStore.get(), languages: ['fr'] });
    const { languageChoice } = await import('../../../shared/i18n');
    languageChoice.set(null);
    open(`/session/${SESSION_ID}/rights`);
    const section = await screen.findByRole('region', { name: 'Commandes shell depuis Lineup' });
    expect(section).toHaveTextContent('Éteintes sur cet ordinateur : lance session_remote.py shell on là-bas pour les permettre.');
    expect(section).toHaveTextContent('ton checkout principal');
  });
});

describe('nothing read becomes a command', () => {
  it('ignores a command in the link the session was opened with', async () => {
    const { calls } = open(`/session/${SESSION_ID}?command=rm%20-rf%20%2F&shell=rm%20-rf%20%2F&text=!rm`);
    const box = await screen.findByRole('textbox', { name: 'Message to the session' });
    expect(box).toHaveValue('');
    expect(screen.queryByRole('alertdialog')).toBeNull();
    await waitFor(() => expect(calls.some((call) => call.path.startsWith('/hub/v1/sessions/remote/commands'))).toBe(true));
    expect(posted(calls, SHELL_PATH)).toHaveLength(0);
  });
});
