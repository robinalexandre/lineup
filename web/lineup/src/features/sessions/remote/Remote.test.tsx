/**
 * Talking to a session from the web app (docs/hub-api.md §8.4): the computers' switches, the
 * composer and its messages, the prompts and questions, a new session, the rights page, the
 * badge, and nothing of it on a hub without `sessions_remote`.
 */

import { act, fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { forgetStepUp } from '../../../auth/passkey';
import { outbox } from '../../../shared/appOutbox';
import { aboutStore } from '../../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, unreachable, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { b64url, fakeWebAuthn } from '../../../test/webauthn';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import {
  activityPage,
  commands,
  NEW_SESSION_ID,
  newerStatus,
  permissionPrompt,
  questionPrompt,
  remoteStatus,
  rights,
  riskyPrompt,
} from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');
const data = dataStrings(
  sessionFixtures,
  fixtures.overview,
  remoteStatus,
  commands,
  permissionPrompt,
  questionPrompt,
  riskyPrompt,
  activityPage,
  rights,
);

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

const created = (extra: Record<string, unknown>) => ({
  status: 201,
  body: { command: { ...commands[0], held: null, state: 'queued', ...extra } },
});

function open(path: string, extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    'GET /hub/v1/sessions/remote': { body: remoteStatus },
    'GET /hub/v1/sessions/remote/commands': { body: { commands } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [permissionPrompt, questionPrompt] } },
    [`GET /hub/v1/sessions/${SESSION_ID}/rights`]: { body: rights },
    ...extra,
  });
  return { ...renderApp(path), calls };
}

const posted = (calls: FetchCall[], path: string) => calls.filter((call) => call.method !== 'GET' && call.path === path);
const main = () => document.querySelector('main')!;

describe('without the feature', () => {
  it('shows nothing of it on a hub that does not list sessions_remote', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions'] });
    const { calls } = open(`/session/${SESSION_ID}`);
    expect(await screen.findByRole('heading', { level: 1, name: 'Fix the statement importer dates' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'New session' })).toBeNull();
    expect(screen.queryByRole('textbox', { name: 'Message to the session' })).toBeNull();
    expect(calls.some((call) => call.path.startsWith('/hub/v1/sessions/remote'))).toBe(false);
  });

  it('hides it too when the hub answers 404', async () => {
    open(`/session/${SESSION_ID}`, { 'GET /hub/v1/sessions/remote': { status: 404, body: { code: 'not_found', detail: 'Not found.' } } });
    expect(await screen.findByRole('heading', { level: 1, name: 'Fix the statement importer dates' })).toBeInTheDocument();
    await waitFor(() => expect(screen.queryByRole('button', { name: 'New session' })).toBeNull());
    expect(screen.queryByRole('textbox', { name: 'Message to the session' })).toBeNull();
  });
});

describe('the computers’ switches', () => {
  it('lists each computer with its runner and its own switch', async () => {
    open('/settings/sessions');
    const section = await screen.findByRole('region', { name: 'Pilot sessions from Lineup' });
    expect(within(section).getByRole('switch', { name: 'mac' })).toBeChecked();
    expect(within(section).getByRole('switch', { name: 'windows' })).not.toBeChecked();
    expect(section).toHaveTextContent('Ready');
    expect(section).toHaveTextContent('Online · asked 1 min ago');
    expect(section).toHaveTextContent('Allowed folders: widgets, gadgets');
    expect(section).toHaveTextContent('No runner paired');
    expect(section).toHaveTextContent('The computer hasn’t said yet: run session_remote.py on there');
    expect(screen.getByText(/the computer’s own \(session_remote\.py on on the computer\)/)).toBeInTheDocument();
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('says when a computer’s runner needs an update, and says nothing otherwise', async () => {
    open('/settings/sessions', {
      'GET /hub/v1/sessions/remote': {
        body: { ...remoteStatus, machines: [{ ...remoteStatus.machines[0], runner_needs_update: true }, remoteStatus.machines[1]] },
      },
    });
    const section = await screen.findByRole('region', { name: 'Pilot sessions from Lineup' });
    expect(within(section).getAllByText('Runner needs an update')).toHaveLength(1);
    expect(within(section.querySelectorAll<HTMLElement>('.remote-machine')[1]!).queryByText('Runner needs an update')).toBeNull();
  });

  it('says in words why a browser’s pairing cannot turn a computer on', async () => {
    const user = userEvent.setup();
    const { calls } = open('/settings/sessions', {
      'PUT /hub/v1/sessions/remote/machines/windows': {
        status: 403,
        body: { code: 'untrusted_pairing', detail: 'This app was paired with a browser code.' },
      },
    });
    await user.click(await screen.findByRole('switch', { name: 'windows' }));
    expect(await screen.findByRole('alert')).toHaveTextContent(/^This device was paired with a browser’s code/);
    expect(posted(calls, '/hub/v1/sessions/remote/machines/windows')[0]?.body).toEqual({ enabled: true });
    await waitFor(() => expect(screen.getByRole('switch', { name: 'windows' })).not.toBeChecked());
  });

  it('turns a computer off', async () => {
    const user = userEvent.setup();
    const { calls } = open('/settings/sessions', {
      'PUT /hub/v1/sessions/remote/machines/mac': { body: { machine: { ...remoteStatus.machines[0], enabled: false, ready: false } } },
    });
    await user.click(await screen.findByRole('switch', { name: 'mac' }));
    expect(await screen.findByText('mac is no longer piloted from Lineup.')).toBeInTheDocument();
    expect(posted(calls, '/hub/v1/sessions/remote/machines/mac')[0]?.body).toEqual({ enabled: false });
  });

  it('is reached from Settings', async () => {
    open('/settings');
    expect(await screen.findByText('Pilot your coding sessions from Lineup, one computer at a time.')).toBeInTheDocument();
    expect(screen.getByText('Pilot your coding sessions from Lineup, one computer at a time.').closest('a')).toHaveAttribute('href', '/lineup/settings/sessions');
  });
});

describe('a session from Lineup', () => {
  it('shows the messages sent, the prompts, and sends one more', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      'POST /hub/v1/sessions/remote/send': created({ id: 'rc_0000000000000009', text: 'Now the docs' }),
    });
    const list = await screen.findByRole('list', { name: 'Messages from Lineup' });
    expect(list).toHaveTextContent('Waiting · the session is open in a terminal');
    expect(list).toHaveTextContent('Running on mac');
    expect(list).toHaveTextContent('Done');
    expect(list).toHaveTextContent('Expired · the computer didn’t pick it up in time');
    expect(screen.getByRole('listitem', { name: 'Claude asks to use Bash' })).toHaveTextContent('npm test');

    const box = screen.getByRole('textbox', { name: 'Message to the session' });
    await user.type(box, 'Now the docs');
    await user.selectOptions(screen.getByRole('combobox', { name: 'Mode' }), 'plan');
    await user.click(screen.getByRole('button', { name: 'Send' }));
    expect(await screen.findByText('Sent. mac runs it as soon as it can.')).toBeInTheDocument();
    const [send] = posted(calls, '/hub/v1/sessions/remote/send');
    expect(send?.body).toEqual({ session_id: SESSION_ID, text: 'Now the docs', permission_mode: 'plan', pausable: true });
    expect(send?.headers.get('Idempotency-Key')).toBeTruthy();
    expect(box).toHaveValue('');
    expect(screen.getByRole('link', { name: 'Rights granted' })).toHaveAttribute('href', `/lineup/session/${SESSION_ID}/rights`);
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('cancels a message that waits', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      'POST /hub/v1/sessions/remote/commands/rc_0000000000000001/cancel': { body: { command: { ...commands[0], state: 'canceled' } } },
    });
    const list = await screen.findByRole('list', { name: 'Messages from Lineup' });
    const [first] = within(list).getAllByRole('button', { name: 'Cancel' });
    await user.click(first!);
    expect(await screen.findByText('Message canceled.')).toBeInTheDocument();
    expect(posted(calls, '/hub/v1/sessions/remote/commands/rc_0000000000000001/cancel')).toHaveLength(1);
  });

  it('shows a cancel at once and puts the message back when the hub refuses it', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, {
      'POST /hub/v1/sessions/remote/commands/rc_0000000000000001/cancel': { status: 500, body: { code: 'internal', detail: 'Boom.' } },
    });
    const list = await screen.findByRole('list', { name: 'Messages from Lineup' });
    const before = within(list).getAllByRole('button', { name: 'Cancel' }).length;
    await user.click(within(list).getAllByRole('button', { name: 'Cancel' })[0]!);
    expect(await screen.findByText(/not saved/)).toBeInTheDocument();
    await waitFor(() => expect(within(list).getAllByRole('button', { name: 'Cancel' })).toHaveLength(before));
  });

  it('keeps a cancel waiting offline and sends it once back online', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      'POST /hub/v1/sessions/remote/commands/rc_0000000000000001/cancel': { body: { command: { ...commands[0], state: 'canceled' } } },
    });
    const list = await screen.findByRole('list', { name: 'Messages from Lineup' });
    const before = within(list).getAllByRole('button', { name: 'Cancel' }).length;
    const network = unreachable(() => true);
    await user.click(within(list).getAllByRole('button', { name: 'Cancel' })[0]!);
    await waitFor(() => expect(within(list).getAllByRole('button', { name: 'Cancel' })).toHaveLength(before - 1));
    await waitFor(() => expect(outbox.size).toBe(1), { timeout: 5000 });

    network.back();
    act(() => void window.dispatchEvent(new Event('online')));
    await waitFor(() => expect(posted(calls, '/hub/v1/sessions/remote/commands/rc_0000000000000001/cancel')).toHaveLength(1));
    expect(posted(calls, '/hub/v1/sessions/remote/commands/rc_0000000000000001/cancel')[0]?.headers.get('Idempotency-Key')).toBeTruthy();
  });

  it('says why a computer turned off on its side cannot take one', async () => {
    open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote': { body: { ...remoteStatus, machines: [{ ...remoteStatus.machines[0], computer: 'off', ready: false }] } },
    });
    expect(await screen.findByText(/mac turned it off on its side \(session_remote\.py on\)\./)).toBeInTheDocument();
    expect(screen.getByRole('textbox', { name: 'Message to the session' })).toBeDisabled();
  });

  it('allows a permission and answers a question', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      [`POST /hub/v1/sessions/remote/prompts/${permissionPrompt.id}/answer`]: { body: { prompt: { ...permissionPrompt, state: 'answered', decision: 'allow' } } },
      [`POST /hub/v1/sessions/remote/prompts/${questionPrompt.id}/answer`]: { body: { prompt: { ...questionPrompt, state: 'answered' } } },
    });
    const permission = await screen.findByRole('listitem', { name: 'Claude asks to use Bash' });
    await user.click(within(permission).getByRole('button', { name: 'Allow' }));
    expect(await screen.findByText('Allowed.')).toBeInTheDocument();
    expect(posted(calls, `/hub/v1/sessions/remote/prompts/${permissionPrompt.id}/answer`)[0]?.body).toEqual({ decision: 'allow' });

    const question = screen.getByRole('listitem', { name: 'Claude asks a question' });
    const answer = within(question).getByRole('button', { name: 'Answer' });
    expect(answer).toBeDisabled();
    await user.click(within(question).getByRole('radio', { name: /^CSV/ }));
    await user.click(within(question).getByRole('checkbox', { name: 'Date' }));
    await user.click(within(question).getByRole('checkbox', { name: 'Payee' }));
    expect(within(question).getByRole('radio', { name: /^CSV/ })).toBeChecked();
    await user.click(answer);
    expect(await screen.findByText('Answer sent.')).toBeInTheDocument();
    expect(posted(calls, `/hub/v1/sessions/remote/prompts/${questionPrompt.id}/answer`)[0]?.body).toEqual({
      decision: 'allow',
      answers: { 'Which format?': 'CSV', 'Which columns?': ['Date', 'Payee'] },
    });
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('denies with a reason', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      [`POST /hub/v1/sessions/remote/prompts/${permissionPrompt.id}/answer`]: { body: { prompt: { ...permissionPrompt, state: 'answered', decision: 'deny' } } },
    });
    const permission = await screen.findByRole('listitem', { name: 'Claude asks to use Bash' });
    await user.type(within(permission).getByRole('textbox', { name: 'Reason (optional, told to the agent)' }), 'Not on main');
    await user.click(within(permission).getByRole('button', { name: 'Deny' }));
    expect(await screen.findByText('Denied.')).toBeInTheDocument();
    expect(posted(calls, `/hub/v1/sessions/remote/prompts/${permissionPrompt.id}/answer`)[0]?.body).toEqual({
      decision: 'deny',
      message: 'Not on main',
    });
  });

  it('checks the passkey when the browser needs it, then sends', async () => {
    const webauthn = fakeWebAuthn();
    const user = userEvent.setup();
    let tries = 0;
    const { calls } = open(`/session/${SESSION_ID}`, {
      'POST /hub/v1/sessions/remote/send': () =>
        ++tries === 1 ? { status: 403, body: { code: 'passkey_required', detail: 'Check the passkey.' } } : created({}),
      'POST /hub/v1/passkeys/assertion-options': {
        body: { options: { challenge: b64url('challenge-1'), rpId: 'lineup.example.com', allowCredentials: [], userVerification: 'required' } },
      },
      'POST /hub/v1/passkeys/step-up': { body: { step_up: 'su_token', expires_at: '2026-11-26T14:40:00Z' } },
    });
    await user.type(await screen.findByRole('textbox', { name: 'Message to the session' }), 'Go on');
    await user.click(screen.getByRole('button', { name: 'Send' }));
    expect(await screen.findByText('Sent. mac runs it as soon as it can.')).toBeInTheDocument();
    const sends = posted(calls, '/hub/v1/sessions/remote/send');
    expect(sends).toHaveLength(2);
    expect(sends[1]!.headers.get('Idempotency-Key')).toBe(sends[0]!.headers.get('Idempotency-Key'));
    expect(webauthn.get).toHaveBeenCalledTimes(1);
    webauthn.restore();
  });

  it('starts a new session and opens it', async () => {
    const user = userEvent.setup();
    const { calls, router } = open('/session', {
      'POST /hub/v1/sessions/remote/start': created({ id: 'rc_000000000000000a', kind: 'start', session_id: NEW_SESSION_ID }),
    });
    await user.click(await screen.findByRole('button', { name: 'New session' }));
    const dialog = screen.getByRole('dialog', { name: 'New session' });
    expect(within(dialog).getByRole('combobox', { name: 'Computer' })).toHaveValue('mac');
    expect(within(within(dialog).getByRole('combobox', { name: 'Computer' })).queryByRole('option', { name: 'windows' })).toBeNull();
    expect(within(dialog).getByRole('combobox', { name: 'Repository' })).toHaveValue('widgets');
    await user.selectOptions(within(dialog).getByRole('combobox', { name: 'Repository' }), 'gadgets');
    const branch = within(dialog).getByRole('textbox', { name: 'Branch (optional)' });
    await user.type(branch, 'feat x');
    expect(within(dialog).getByText('A plain branch name, with no space.')).toBeInTheDocument();
    await user.clear(branch);
    await user.type(branch, 'feat/export/csv');
    await user.type(within(dialog).getByRole('textbox', { name: 'First message' }), 'Add a CSV export');
    expect(frenchLeft(dialog, data, ['feat/export/csv'])).toEqual([]);
    await user.click(within(dialog).getByRole('button', { name: 'Start' }));
    await waitFor(() => expect(router.state.location.pathname).toBe(`/lineup/session/${NEW_SESSION_ID}`));
    expect(posted(calls, '/hub/v1/sessions/remote/start')[0]?.body).toEqual({
      machine: 'mac',
      repo: 'gadgets',
      branch: 'feat/export/csv',
      text: 'Add a CSV export',
      permission_mode: 'default',
    });
  });

  it('says a computer offers no folder', async () => {
    const user = userEvent.setup();
    open('/session', {
      'POST /hub/v1/sessions/remote/start': { status: 409, body: { code: 'no_repo', detail: 'No folder.' } },
    });
    await user.click(await screen.findByRole('button', { name: 'New session' }));
    const dialog = screen.getByRole('dialog', { name: 'New session' });
    await user.type(within(dialog).getByRole('textbox', { name: 'First message' }), 'Hello');
    await user.click(within(dialog).getByRole('button', { name: 'Start' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('This computer allows no folder (session_remote.py allow <folder>).');
  });
});

describe('a hub and a runner with live activity, images and richer prompts', () => {
  const activity = (_init: RequestInit, url: URL) =>
    url.searchParams.get('after') === '0' ? { body: activityPage } : { body: { items: [], last: 4, active: true } };
  const newer = (extra: MockRoutes = {}) =>
    open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote': { body: newerStatus },
      'GET /hub/v1/sessions/remote/activity': activity,
      ...extra,
    });

  it('shows what the run does live: its tool lines and the reply as it streams', async () => {
    const { calls } = newer();
    const live = await screen.findByRole('region', { name: 'What the session is doing' });
    expect(live).toHaveTextContent('Live');
    expect(live).toHaveTextContent('Running Bash: npm test');
    expect(live).toHaveTextContent('All green so far');
    expect(live).not.toHaveTextContent(/All green(?! so far)/);
    expect(calls.find((call) => call.path.startsWith('/hub/v1/sessions/remote/activity'))?.path).toBe(
      `/hub/v1/sessions/remote/activity?session_id=${SESSION_ID}&after=0&wait=0`,
    );
    await waitFor(() => expect(calls.some((call) => call.path.includes('after=4&wait=25'))).toBe(true), { timeout: 3000 });
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('hides the live panel once nothing of the session runs', async () => {
    newer({ 'GET /hub/v1/sessions/remote/activity': { body: { ...activityPage, active: false } } });
    expect(await screen.findByRole('button', { name: 'Attach images' })).toBeInTheDocument();
    expect(screen.queryByRole('region', { name: 'What the session is doing' })).toBeNull();
  });

  it('sends now while a turn runs, with an image', async () => {
    const user = userEvent.setup();
    const { calls } = newer({ 'POST /hub/v1/sessions/remote/send': created({ id: 'rc_000000000000000b', now: true }) });
    const input = await screen.findByTestId('remote-image-input');
    const png = new File([new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a])], 'shot.png', { type: 'image/png' });
    fireEvent.change(input, { target: { files: [png] } });
    expect(await screen.findByRole('img', { name: 'shot.png' })).toBeInTheDocument();
    await user.type(screen.getByRole('textbox', { name: 'Message to the session' }), 'Stop, use pnpm');
    // A compact control in the composer's toolbar, beside Send: named, and explained by its title.
    const now = screen.getByRole('button', { name: 'Send now' });
    expect(now).toHaveAttribute('title', 'Stops the turn under way and sends this at once');
    expect(now.closest('.remote-composer__box')).toContainElement(screen.getByRole('button', { name: 'Send' }));
    await user.click(now);
    expect(await screen.findByText('Sent. mac runs it as soon as it can.')).toBeInTheDocument();
    expect(posted(calls, '/hub/v1/sessions/remote/send')[0]?.body).toEqual({
      session_id: SESSION_ID,
      text: 'Stop, use pnpm',
      permission_mode: 'default',
      attachments: [{ type: 'image', media_type: 'image/png', data: 'iVBORw0K' }],
      now: true,
      pausable: true,
    });
    expect(screen.queryByRole('img', { name: 'shot.png' })).toBeNull();
  });

  it('refuses a file that is not an image in words', async () => {
    newer();
    const input = await screen.findByTestId('remote-image-input');
    const svg = new File(['<svg xmlns="http://www.w3.org/2000/svg"/>'], 'logo.png', { type: 'image/png' });
    fireEvent.change(input, { target: { files: [svg] } });
    expect(await screen.findByRole('alert')).toHaveTextContent('logo.png isn’t a PNG, JPEG, GIF or WebP image.');
    expect(screen.queryByRole('img', { name: 'logo.png' })).toBeNull();
  });

  it('offers no "send now" while nothing runs', async () => {
    newer({ 'GET /hub/v1/sessions/remote/commands': { body: { commands: [commands[0], commands[2]] } } });
    expect(await screen.findByRole('button', { name: 'Attach images' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Send now' })).toBeNull();
  });

  it('offers neither images nor "send now" to an older runner or hub', async () => {
    open(`/session/${SESSION_ID}`, { 'GET /hub/v1/sessions/remote/activity': activity });
    expect(await screen.findByRole('region', { name: 'What the session is doing' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Attach images' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Send now' })).toBeNull();
  });

  it('shows nothing live on a hub without the route (404)', async () => {
    open(`/session/${SESSION_ID}`, { 'GET /hub/v1/sessions/remote': { body: newerStatus } });
    expect(await screen.findByRole('textbox', { name: 'Message to the session' })).toBeInTheDocument();
    await waitFor(() => expect(screen.queryByRole('region', { name: 'What the session is doing' })).toBeNull());
    expect(screen.queryByRole('button', { name: 'Attach images' })).toBeNull();
  });

  it('flags a risky prompt, preselects Deny, and allows it for the session with the rules shown', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [riskyPrompt] } },
      [`POST /hub/v1/sessions/remote/prompts/${riskyPrompt.id}/answer`]: {
        body: { prompt: { ...riskyPrompt, state: 'answered', decision: 'allow', scope: 'session' } },
      },
    });
    const card = await screen.findByRole('listitem', { name: 'Claude asks to use Bash' });
    expect(within(card).getByRole('note')).toHaveTextContent('Risky: force push');
    expect(within(card).getByRole('button', { name: 'Deny' })).toHaveClass('button--primary');
    expect(within(card).getByRole('button', { name: 'Allow' })).not.toHaveClass('button--primary');
    expect(card).toHaveTextContent('Always would allow, for this session only:Bash(git push:*)');
    await user.click(within(card).getByRole('button', { name: 'Always for this session' }));
    expect(await screen.findByText('Allowed for this session.')).toBeInTheDocument();
    expect(posted(calls, `/hub/v1/sessions/remote/prompts/${riskyPrompt.id}/answer`)[0]?.body).toEqual({
      decision: 'allow',
      scope: 'session',
      session_digest: 'a'.repeat(64),
    });
    expect(frenchLeft(main(), data, ['Bash(git push:*)', 'force push'])).toEqual([]);
  });

  it('says when the rules changed before "always" went through', async () => {
    const user = userEvent.setup();
    open(`/session/${SESSION_ID}`, {
      'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [riskyPrompt] } },
      [`POST /hub/v1/sessions/remote/prompts/${riskyPrompt.id}/answer`]: {
        status: 422,
        body: { code: 'invalid', detail: 'Not this prompt’s digest.', field: 'session_digest' },
      },
    });
    const card = await screen.findByRole('listitem', { name: 'Claude asks to use Bash' });
    await user.click(within(card).getByRole('button', { name: 'Always for this session' }));
    expect(await within(card).findByRole('alert')).toHaveTextContent('The request changed meanwhile: look again before allowing.');
  });

  it('offers no "always" on an older hub’s prompt', async () => {
    open(`/session/${SESSION_ID}`);
    const card = await screen.findByRole('listitem', { name: 'Claude asks to use Bash' });
    expect(within(card).queryByRole('button', { name: 'Always for this session' })).toBeNull();
    expect(within(card).getByRole('button', { name: 'Allow' })).toHaveClass('button--primary');
    expect(within(card).queryByRole('note')).toBeNull();
  });
});

describe('the rights granted', () => {
  it('lists the rules, the modes, the hooks and their files', async () => {
    open(`/session/${SESSION_ID}/rights`);
    expect(await screen.findByRole('heading', { level: 1, name: 'Rights granted' })).toBeInTheDocument();
    const rules = await screen.findByRole('region', { name: 'Permission rules' });
    expect(within(rules).getByRole('heading', { name: /Allowed without asking/ })).toBeInTheDocument();
    expect(within(rules).getByRole('heading', { name: /Asks first/ })).toBeInTheDocument();
    expect(within(rules).getByRole('heading', { name: /^Denied/ })).toBeInTheDocument();
    expect(rules).toHaveTextContent('Bash(npm test:*)Project');
    expect(rules).toHaveTextContent('Bash(git push:*)Local');
    const hooks = screen.getByRole('region', { name: 'Hooks' });
    expect(hooks).toHaveTextContent('PostToolUse · Edit');
    expect(hooks).toHaveTextContent('PermissionRequest · every tool');
    expect(hooks).toHaveTextContent('Added by the runner');
    expect(screen.getByRole('region', { name: 'Settings files' })).toHaveTextContent('.claude/settings.local.jsonLocalmissing');
    expect(screen.getByText('This run’s mode').nextSibling).toHaveTextContent('Ask before acting');
    expect(screen.getByText('Default mode').nextSibling).toHaveTextContent('Accept edits');
    expect(screen.getByRole('note')).toHaveTextContent('More than 200 rules or 50 hooks: the rest is left out.');
    expect(screen.getByText('Reported by mac, 4 min ago')).toBeInTheDocument();
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('says when no run reported them yet', async () => {
    open(`/session/${SESSION_ID}/rights`, {
      [`GET /hub/v1/sessions/${SESSION_ID}/rights`]: { body: { session_id: SESSION_ID, machine: null, command_id: null, reported_at: null, rights: null } },
    });
    expect(await screen.findByText('No run from Lineup has reported its rights for this session yet.')).toBeInTheDocument();
  });

  it('lists the MCP servers and skills the run loaded, and the ones turned off from the app', async () => {
    const mcp = {
      servers: [
        { name: 'notes', scope: 'user', origin: '~/.claude.json', off: false },
        { name: 'tracker', scope: 'project', origin: '.mcp.json', off: true },
      ],
      skills: [{ name: 'review', scope: 'project', origin: '.claude/skills' }],
      truncated: false,
    };
    open(`/session/${SESSION_ID}/rights`, {
      [`GET /hub/v1/sessions/${SESSION_ID}/rights`]: { body: { ...rights, rights: { ...rights.rights, mcp } } },
    });
    const section = (await screen.findByRole('heading', { name: 'MCP servers and skills loaded' })).closest('section')!;
    expect(section).toHaveTextContent('notes from ~/.claude.json');
    expect(section).toHaveTextContent('tracker off from .mcp.json');
    expect(section).toHaveTextContent('review from .claude/skills');
  });

  it('shows no MCP section for a runner that does not report it', async () => {
    open(`/session/${SESSION_ID}/rights`);
    await screen.findByRole('region', { name: 'Permission rules' });
    expect(screen.queryByRole('heading', { name: 'MCP servers and skills loaded' })).toBeNull();
  });

  it('reads « Droits accordés » in French', async () => {
    aboutStore.set({ ...aboutStore.get(), languages: ['fr'] });
    const { languageChoice } = await import('../../../shared/i18n');
    languageChoice.set(null);
    open(`/session/${SESSION_ID}/rights`);
    expect(await screen.findByRole('heading', { level: 1, name: 'Droits accordés' })).toBeInTheDocument();
    expect((await screen.findAllByText('Ajouté par le runner')).length).toBeGreaterThan(0);
  });
});

describe('the badge on Sessions', () => {
  it('counts the sessions that need the user, two prompts of one session once', async () => {
    open('/today');
    const sidebar = await screen.findByRole('complementary', { name: 'Sidebar' });
    expect(await within(sidebar).findByTitle('1 needs you')).toHaveTextContent('1');
  });
});
