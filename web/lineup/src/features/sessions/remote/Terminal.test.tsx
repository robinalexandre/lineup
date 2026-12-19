/**
 * A terminal from the composer (docs/hub-api.md §8.22, `sessions_terminal`): offered only where the
 * hub and the computer say so, a confirmation before it opens, the stream written to the screen,
 * the keys relayed and never stored, the key row, and closed when the dialog goes.
 */

import { act, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { FEATURES } from '../../../api/about';
import { forgetStepUp } from '../../../auth/passkey';
import { aboutStore } from '../../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../../test/renderApp';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { OPENED_TERMINAL, remoteStatus, terminalRights, terminalStatus } from './testFixtures';
import { parseKeys, withModifiers } from './terminalKeys';

// xterm.js draws on a canvas and measures fonts: jsdom has neither. The screen is replaced by one
// that records what the app does to it.
const screens: FakeScreen[] = [];
class FakeScreen {
  cols = 100;
  rows = 30;
  options: { fontSize: number } = { fontSize: 14 };
  written: string[] = [];
  disposed = false;
  selection = '';
  data: ((data: string) => void) | null = null;
  constructor(options: { fontSize: number }) {
    this.options = options;
    screens.push(this);
  }
  loadAddon() {}
  open() {}
  focus() {}
  reset() {
    this.written = [];
  }
  write(data: string) {
    this.written.push(data);
  }
  paste(text: string) {
    this.data?.(text);
  }
  getSelection() {
    return this.selection;
  }
  onData(handler: (data: string) => void) {
    this.data = handler;
  }
  onResize() {}
  dispose() {
    this.disposed = true;
  }
}
vi.mock('@xterm/xterm', () => ({ Terminal: FakeScreen }));
vi.mock('@xterm/xterm/css/xterm.css', () => ({}));
vi.mock('@xterm/addon-fit', () => ({ FitAddon: class { fit() {} } }));

const data = dataStrings(sessionFixtures, fixtures.overview, terminalStatus, terminalRights);
const TERMINALS = '/hub/v1/sessions/remote/terminals';
const ID_PATH = `${TERMINALS}/${OPENED_TERMINAL.id}`;

beforeEach(() => {
  screens.length = 0;
  inEnglish();
});

afterEach(() => {
  vi.unstubAllGlobals();
  forgetStepUp();
});

const reads: string[] = [];

function open(path: string, extra: MockRoutes = {}) {
  signIn();
  reads.length = 0;
  let sent = false;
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
    [`POST ${TERMINALS}`]: { status: 201, body: { terminal: { ...OPENED_TERMINAL, state: 'opening' } } },
    [`GET ${ID_PATH}`]: (_, url) => {
      reads.push(url.search);
      if (sent) return { body: { terminal: OPENED_TERMINAL, data: '', offset: 6, reset: false } };
      sent = true;
      return { body: { terminal: OPENED_TERMINAL, data: '$ ls\r\n', offset: 6, reset: false } };
    },
    [`POST ${ID_PATH}/input`]: { body: { kept: false } },
    [`POST ${ID_PATH}/close`]: { body: { terminal: { ...OPENED_TERMINAL, state: 'closed' } } },
    ...extra,
  });
  return { ...renderApp(path), calls };
}

const posted = (calls: ReturnType<typeof open>['calls'], path: string) =>
  calls.filter((call) => call.method === 'POST' && call.path === path);
const main = () => document.querySelector('main')!;

async function openTerminal(user: ReturnType<typeof userEvent.setup>) {
  await user.click(await screen.findByRole('button', { name: 'Terminal' }));
  await user.click(await screen.findByRole('button', { name: 'Open the terminal' }));
  return await screen.findByRole('toolbar', { name: 'Keys' });
}

describe('the terminal button', () => {
  it('is not offered on a hub without sessions_terminal', async () => {
    aboutStore.set({ ...aboutStore.get(), features: FEATURES.filter((name) => name !== 'sessions_terminal') });
    open(`/session/${SESSION_ID}`);
    await screen.findByRole('textbox', { name: 'Message to the session' });
    expect(screen.queryByRole('button', { name: 'Terminal' })).toBeNull();
  });

  it('says how to turn it on when the computer has not', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote': { body: { ...terminalStatus, machines: [{ ...terminalStatus.machines[0], terminal: 'off' }] } },
    });
    const button = await screen.findByRole('button', { name: 'Terminal' });
    expect(button).toHaveAttribute('aria-disabled', 'true');
    await user.click(button);
    expect(screen.getByText('Terminals are off on mac: run session_remote.py terminal on on that computer.')).toHaveAttribute('role', 'status');
    expect(screen.queryByRole('alertdialog')).toBeNull();
  });

  it('says what to do on a runner that never said', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, { 'GET /hub/v1/sessions/remote': { body: remoteStatus } });
    await user.click(await screen.findByRole('button', { name: 'Terminal' }));
    expect(screen.getByText(/^mac hasn’t said whether it takes terminals: update its runner \(1\.21 or later\)/)).toBeInTheDocument();
  });
});

describe('opening and using one', () => {
  it('asks first, and opens nothing before the user says so', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`);
    await user.click(await screen.findByRole('button', { name: 'Terminal' }));
    const dialog = await screen.findByRole('alertdialog', { name: 'Open a terminal on mac?' });
    expect(dialog).toHaveTextContent('kept nowhere');
    expect(dialog).toHaveTextContent('No port is opened');
    expect(frenchLeft(dialog, data)).toEqual([]);
    expect(posted(calls, TERMINALS)).toHaveLength(0);
    await user.click(screen.getByRole('button', { name: 'Cancel' }));
    expect(screen.queryByRole('alertdialog')).toBeNull();
    expect(posted(calls, TERMINALS)).toHaveLength(0);
    expect(screens).toHaveLength(0);
  });

  it('opens with the screen size and a confirmation, and writes what the shell says', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`);
    await openTerminal(user);
    await waitFor(() => expect(screens[0]?.written).toEqual(['$ ls\r\n']));
    const [call] = posted(calls, TERMINALS);
    expect(call?.body).toEqual({ session_id: SESSION_ID, cols: 100, rows: 30, confirmed: true });
    expect(reads[0]).toBe('?after=0&wait=20');
    await waitFor(() => expect(reads.some((search) => search === '?after=6&wait=20')).toBe(true));
  });

  it('relays what is typed in pieces, keeps no idempotency key for it, and applies Ctrl once', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`);
    await openTerminal(user);
    await waitFor(() => expect(screens[0]?.data).not.toBeNull());
    act(() => screens[0]!.data!('ls\r'));
    await waitFor(() => expect(posted(calls, `${ID_PATH}/input`)).toHaveLength(1));
    expect(posted(calls, `${ID_PATH}/input`)[0]?.body).toEqual({ data: 'ls\r' });
    expect(posted(calls, `${ID_PATH}/input`)[0]?.headers.get('Idempotency-Key')).toBeNull();

    await user.click(screen.getByRole('button', { name: 'Esc' }));
    await user.click(screen.getByRole('button', { name: 'Tab' }));
    await user.click(screen.getByRole('button', { name: 'Up' }));
    await waitFor(() => expect(posted(calls, `${ID_PATH}/input`)).toHaveLength(4));
    expect(posted(calls, `${ID_PATH}/input`).map((c) => (c.body as { data: string }).data)).toEqual(['ls\r', '\x1b', '\t', '\x1b[A']);

    const ctrl = screen.getByRole('button', { name: 'Ctrl' });
    await user.click(ctrl);
    expect(ctrl).toHaveAttribute('aria-pressed', 'true');
    act(() => screens[0]!.data!('c'));
    await waitFor(() => expect(posted(calls, `${ID_PATH}/input`)).toHaveLength(5));
    expect((posted(calls, `${ID_PATH}/input`)[4]?.body as { data: string }).data).toBe('\x03');
    expect(ctrl).toHaveAttribute('aria-pressed', 'false');

    act(() => screens[0]!.data!('x'.repeat(2500)));
    await waitFor(() => expect(posted(calls, `${ID_PATH}/input`)).toHaveLength(8));
    expect(posted(calls, `${ID_PATH}/input`).slice(5).map((c) => (c.body as { data: string }).data.length)).toEqual([1024, 1024, 452]);
  });

  it('keeps the user’s own keys on this device and sends what they stand for', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`);
    await openTerminal(user);
    await user.click(screen.getByRole('button', { name: 'Add a key' }));
    await user.type(screen.getByRole('textbox', { name: 'Key name' }), 'Quit');
    await user.type(screen.getByRole('textbox', { name: /^What it sends/ }), 'q\\n');
    await user.click(screen.getByRole('button', { name: 'Add' }));
    await user.click(screen.getByRole('button', { name: 'Quit' }));
    await waitFor(() => expect(posted(calls, `${ID_PATH}/input`)).toHaveLength(1));
    expect(posted(calls, `${ID_PATH}/input`)[0]?.body).toEqual({ data: 'q\n' });
    expect(window.localStorage.getItem('lineup.sessions.terminalKeys')).toContain('Quit');
    await user.click(screen.getByRole('button', { name: 'Remove the key Quit' }));
    expect(screen.queryByRole('button', { name: 'Quit' })).toBeNull();
  });

  it('closes the terminal and drops the screen when the dialog goes', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`);
    await openTerminal(user);
    await waitFor(() => expect(screens[0]?.written).toHaveLength(1));
    await user.click(screen.getByRole('button', { name: 'Close the terminal' }));
    await waitFor(() => expect(posted(calls, `${ID_PATH}/close`)).toHaveLength(1));
    expect(screens[0]?.disposed).toBe(true);
    expect(screen.queryByTestId('terminal-screen')).toBeNull();
  });

  it('says so when the shell ended, and takes no more keys', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, {
      [`GET ${ID_PATH}`]: { body: { terminal: { ...OPENED_TERMINAL, state: 'closed', exit_code: 3 }, data: 'bye\r\n', offset: 5, reset: false } },
    });
    await openTerminal(user);
    expect(await screen.findByText('The shell ended (code 3).')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Esc' })).toBeDisabled();
  });

  it('says why it could not open', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, {
      [`POST ${TERMINALS}`]: { status: 409, body: { code: 'terminal_off', detail: 'Terminals are off on mac: run session_remote.py terminal on there.' } },
    });
    await openTerminal(user);
    expect(await screen.findByText(/The terminal could not be opened\. Terminals are off on this computer: run session_remote\.py terminal on there\./)).toBeInTheDocument();
  });
});

describe('the rights page', () => {
  it('says how terminals work on this computer and that nothing is kept', async () => {
    open(`/session/${SESSION_ID}/rights`);
    const section = await screen.findByRole('region', { name: 'Terminal from Lineup' });
    expect(section).toHaveTextContent('On on this computer.');
    expect(section).toHaveTextContent('Nothing typed or shown is kept');
    expect(section).toHaveTextContent('trusted device only');
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('is hidden on a hub without terminals', async () => {
    open(`/session/${SESSION_ID}/rights`, { [`GET /hub/v1/sessions/${SESSION_ID}/rights`]: { body: terminalRights.terminal ? { ...terminalRights, terminal: undefined } : terminalRights } });
    expect(await screen.findByRole('region', { name: 'Permission rules' })).toBeInTheDocument();
    expect(screen.queryByRole('region', { name: 'Terminal from Lineup' })).toBeNull();
  });
});

describe('the key helpers', () => {
  it('turns Ctrl and Alt into what a terminal expects', () => {
    expect(withModifiers('c', { ctrl: true, alt: false })).toBe('\x03');
    expect(withModifiers('C', { ctrl: true, alt: false })).toBe('\x03');
    expect(withModifiers('[', { ctrl: true, alt: false })).toBe('\x1b');
    expect(withModifiers('b', { ctrl: false, alt: true })).toBe('\x1bb');
    expect(withModifiers('b', { ctrl: true, alt: true })).toBe('\x1b\x02');
    expect(withModifiers('ls', { ctrl: true, alt: false })).toBe('ls');
    expect(withModifiers('1', { ctrl: false, alt: false })).toBe('1');
  });

  it('reads the escapes a user wrote in a custom key', () => {
    expect(parseKeys('q\\n')).toBe('q\n');
    expect(parseKeys('\\e[Z')).toBe('\x1b[Z');
    expect(parseKeys('\\x03')).toBe('\x03');
    expect(parseKeys('a\\\\b')).toBe('a\\b');
    expect(parseKeys('plain')).toBe('plain');
  });
});
