/**
 * Automations in the web app (docs/hub-api.md §34): the list and its switches, the empty state,
 * creating one (the webhook's secret shown once, the passkey check, a refused field), one
 * automation with its runs, running, deleting, a new secret, and nothing of it on a hub
 * without `automations`.
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { forgetStepUp } from '../../auth/passkey';
import { aboutStore } from '../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../test/renderApp';
import { b64url, fakeWebAuthn } from '../../test/webauthn';
import { sessionFixtures } from '../sessions/testFixtures';
import { checkRun, fixer, hooked, listOf, nightly, nightlyRun, refusedRun, remoteStatus, SESSION_RUN_ID } from './testFixtures';

const NOW = new Date('2026-11-26T14:35:00Z');
const NEW_ID = 'au_00000000feed';
const data = dataStrings(listOf([nightly, fixer, hooked]), checkRun, nightlyRun, refusedRun, remoteStatus, fixtures.overview);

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

function open(path: string, extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/automations': { body: listOf([nightly, fixer, hooked]) },
    [`GET /hub/v1/automations/${nightly.id}`]: { body: { automation: nightly, runs: [checkRun, nightlyRun, refusedRun] } },
    [`GET /hub/v1/automations/${hooked.id}`]: { body: { automation: hooked, runs: [] } },
    'GET /hub/v1/sessions/remote': { body: remoteStatus },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    ...extra,
  });
  return { ...renderApp(path), calls };
}

const writes = (calls: FetchCall[], path: string) => calls.filter((call) => call.method !== 'GET' && call.path === path);
const row = (id: string) => screen.getByTestId(`automation-${id}`);
const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';
const main = () => document.querySelector('main')!;

describe('the list', () => {
  it('shows each automation’s target, trigger, next and last run, and its switch', async () => {
    open('/automations');
    expect(await screen.findByRole('heading', { level: 1, name: 'Automations' })).toBeInTheDocument();
    await screen.findByTestId(`automation-${nightly.id}`);

    expect(row(nightly.id)).toHaveTextContent('mac · widgets · chore/deps');
    expect(row(nightly.id)).toHaveTextContent(/Every day at 0?3:00/);
    expect(row(nightly.id)).toHaveTextContent('Next: ');
    expect(row(nightly.id)).toHaveTextContent('Last: Done');
    expect(within(row(nightly.id)).getByRole('switch', { name: nightly.name })).toBeChecked();

    expect(row(fixer.id)).toHaveTextContent('Job · me/widgets');
    expect(row(fixer.id)).toHaveTextContent('When the check “test” fails on me/widgets');
    expect(row(fixer.id)).toHaveTextContent('Last: Running');
    expect(within(row(fixer.id)).getByRole('switch', { name: fixer.name })).not.toBeChecked();

    expect(row(hooked.id)).toHaveTextContent('When its webhook is called');
    expect(row(hooked.id)).toHaveTextContent('Never run');
    expect(within(row(hooked.id)).getByRole('link', { name: /Deploy notes/ })).toHaveAttribute('href', `/lineup/automations/${hooked.id}`);
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('says what automations are when there are none, and offers to make one', async () => {
    open('/automations', { 'GET /hub/v1/automations': { body: listOf([]) } });
    expect(await screen.findByText(/No automations yet\./)).toBeInTheDocument();
    expect(screen.getByText(/created paused and runs only once you turn it on/)).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'New automation' }));
    expect(screen.getByRole('dialog', { name: 'New automation' })).toBeInTheDocument();
  });

  it('says so when the hub has turned automations off since', async () => {
    open('/automations', { 'GET /hub/v1/automations': { status: 404, body: { code: 'not_found', detail: 'Off.' } } });
    expect(await screen.findByText('Automations are turned off on your hub.')).toBeInTheDocument();
  });
});

describe('the switch', () => {
  it('pauses one at once and says so', async () => {
    const { calls } = open('/automations', {
      [`PUT /hub/v1/automations/${nightly.id}/enabled`]: { body: { automation: { ...nightly, enabled: false } } },
    });
    const toggle = within(await screen.findByTestId(`automation-${nightly.id}`)).getByRole('switch');
    await userEvent.click(toggle);
    expect(toggle).not.toBeChecked();
    await waitFor(() => expect(toastText()).toContain('Automation paused'));
    expect(writes(calls, `/hub/v1/automations/${nightly.id}/enabled`)[0]?.body).toEqual({ enabled: false });
    expect(toggle).not.toBeChecked();
  });

  it('takes the change back with the reason when the hub fails', async () => {
    open('/automations', {
      [`PUT /hub/v1/automations/${nightly.id}/enabled`]: { status: 500, body: { code: 'internal', detail: 'Boom.' } },
    });
    const toggle = within(await screen.findByTestId(`automation-${nightly.id}`)).getByRole('switch');
    await userEvent.click(toggle);
    await waitFor(() => expect(toastText()).toContain(`${nightly.name}: not saved · The server isn’t answering.`));
    expect(toggle).toBeChecked();
    expect(screen.getByRole('button', { name: 'Try again' })).toBeInTheDocument();
  });

  it('says on screen why this browser cannot turn one on', async () => {
    const { calls } = open('/automations', {
      [`PUT /hub/v1/automations/${fixer.id}/enabled`]: {
        status: 403,
        body: { code: 'untrusted_pairing', detail: 'Paired with a browser code.' },
      },
    });
    const toggle = within(await screen.findByTestId(`automation-${fixer.id}`)).getByRole('switch');
    await userEvent.click(toggle);
    expect(await screen.findByRole('alert')).toHaveTextContent(/^This device was paired with a browser code/);
    expect(writes(calls, `/hub/v1/automations/${fixer.id}/enabled`)[0]?.body).toEqual({ enabled: true });
    expect(toggle).not.toBeChecked();
  });
});

describe('creating one', () => {
  const made = { ...hooked, id: NEW_ID, name: 'Release notes', prompt: 'Write the notes.' };
  const routes = (post: MockRoutes[string]): MockRoutes => ({
    'POST /hub/v1/automations': post,
    [`GET /hub/v1/automations/${NEW_ID}`]: { body: { automation: made, runs: [] } },
  });

  async function fill(user: ReturnType<typeof userEvent.setup>) {
    await user.click(await screen.findByRole('button', { name: 'New automation' }));
    const dialog = screen.getByRole('dialog', { name: 'New automation' });
    await user.type(within(dialog).getByRole('textbox', { name: 'Name' }), 'Release notes');
    await user.type(within(dialog).getByRole('textbox', { name: 'Prompt' }), 'Write the notes.');
    return dialog;
  }

  it('offers the computer’s agents, and sends the one picked without a plan mode it lacks', async () => {
    const user = userEvent.setup();
    const [mac, windows] = remoteStatus.machines;
    aboutStore.set({ ...aboutStore.get(), features: ['automations', 'sessions', 'sessions_remote', 'sessions_agents'] });
    const { calls } = open('/automations', {
      ...routes({ status: 201, body: { automation: made } }),
      'GET /hub/v1/automations': { body: listOf([nightly], { capabilities: ['agent'] }) },
      'GET /hub/v1/sessions/remote': { body: { ...remoteStatus, machines: [{ ...mac, agents: [{ id: 'codex' }, { id: 'gemini' }] }, windows] } },
    });
    const dialog = await fill(user);
    const agent = await within(dialog).findByRole('combobox', { name: 'Agent' });
    expect(agent).toHaveValue('codex');
    await user.selectOptions(within(dialog).getByRole('combobox', { name: 'Mode' }), 'plan');
    await user.selectOptions(agent, 'gemini');
    expect(within(dialog).getByRole('combobox', { name: 'Mode' })).toHaveValue('default');
    await user.click(within(dialog).getByRole('radio', { name: 'When its webhook is called' }));
    await user.click(within(dialog).getByRole('button', { name: /^Create/ }));
    await waitFor(() => expect(writes(calls, '/hub/v1/automations')).toHaveLength(1));
    expect(writes(calls, '/hub/v1/automations')[0]?.body).toMatchObject({
      target: { kind: 'session', machine: 'mac', repo: 'widgets', mode: 'default', agent: 'gemini' },
    });
  });

  it('says it is created paused, and shows a webhook’s secret once', async () => {
    const user = userEvent.setup();
    const { calls, router } = open('/automations', routes({ status: 201, body: { automation: made, webhook_secret: 'whsec_fictional_0001' } }));
    const dialog = await fill(user);
    expect(within(dialog).getByText('Created paused: it runs only once you turn it on.')).toBeInTheDocument();
    // Turned off on this hub: offered, but not to pick.
    expect(within(dialog).getByRole('radio', { name: /When an issue gets a label/ })).toBeDisabled();
    expect(within(dialog).getByText('The dev activity is off on this hub.')).toBeInTheDocument();
    await waitFor(() => expect(within(dialog).getByRole('combobox', { name: 'Computer' })).toHaveValue('mac'));
    expect(within(dialog).getByRole('combobox', { name: 'Folder' })).toHaveValue('widgets');
    await user.click(within(dialog).getByRole('radio', { name: 'When its webhook is called' }));
    expect(within(dialog).getByText(/runs in “Ask before acting”, whatever mode you pick/)).toBeInTheDocument();
    await user.click(within(dialog).getByRole('button', { name: /^Create/ }));

    const secret = await screen.findByRole('dialog', { name: 'Webhook secret' });
    expect(within(secret).getByTestId('shown-secret')).toHaveTextContent('whsec_fictional_0001');
    expect(within(secret).getByTestId('shown-url')).toHaveTextContent(made.trigger.url);
    expect(secret).toHaveTextContent('It won’t be shown again.');
    const [post] = writes(calls, '/hub/v1/automations');
    expect(post?.body).toEqual({
      name: 'Release notes',
      prompt: 'Write the notes.',
      target: { kind: 'session', machine: 'mac', repo: 'widgets', branch: null, mode: 'default' },
      trigger: { kind: 'webhook' },
    });
    expect(post?.headers.get('Idempotency-Key')).toBeTruthy();
    expect(router.state.location.pathname).toBe(`/lineup/automations/${NEW_ID}`);
    await waitFor(() => expect(toastText()).toContain('Automation created, paused'));

    await user.click(within(secret).getByRole('button', { name: 'I’ve copied it' }));
    expect(screen.queryByRole('dialog', { name: 'Webhook secret' })).toBeNull();
    expect(screen.queryByText('whsec_fictional_0001')).toBeNull();
  });

  it('checks the passkey when the browser needs it, then creates with the same key', async () => {
    const webauthn = fakeWebAuthn();
    const user = userEvent.setup();
    let tries = 0;
    const { calls } = open('/automations', {
      ...routes(() =>
        ++tries === 1
          ? { status: 403, body: { code: 'passkey_required', detail: 'Check the passkey.' } }
          : { status: 201, body: { automation: { ...made, trigger: { kind: 'schedule', cron: '0 3 * * *', next_at: null } } } },
      ),
      'POST /hub/v1/passkeys/assertion-options': {
        body: { options: { challenge: b64url('challenge-1'), rpId: 'lineup.example.com', allowCredentials: [], userVerification: 'required' } },
      },
      'POST /hub/v1/passkeys/step-up': { body: { step_up: 'su_token', expires_at: '2026-11-26T14:40:00Z' } },
    });
    const dialog = await fill(user);
    await waitFor(() => expect(within(dialog).getByRole('combobox', { name: 'Computer' })).toHaveValue('mac'));
    await user.click(within(dialog).getByRole('button', { name: /^Create/ }));
    await waitFor(() => expect(toastText()).toContain('Automation created, paused'));
    const posts = writes(calls, '/hub/v1/automations');
    expect(posts).toHaveLength(2);
    expect(posts[0]?.body).toMatchObject({ trigger: { kind: 'schedule', cron: '0 3 * * *' } });
    expect(posts[1]!.headers.get('Idempotency-Key')).toBe(posts[0]!.headers.get('Idempotency-Key'));
    expect(webauthn.get).toHaveBeenCalledTimes(1);
    // A schedule has no secret to show.
    expect(screen.queryByRole('dialog', { name: 'Webhook secret' })).toBeNull();
    webauthn.restore();
  });

  it('names the field the hub refuses, and keeps what was typed', async () => {
    const user = userEvent.setup();
    open('/automations', routes({ status: 422, body: { code: 'invalid', field: 'target.repo', detail: 'repo is a GitHub repository.' } }));
    const dialog = await fill(user);
    await user.click(within(dialog).getByRole('radio', { name: 'A coding job' }));
    await user.type(within(dialog).getByRole('textbox', { name: 'Repository (owner/name)' }), 'me/widgets');
    await user.click(within(dialog).getByRole('button', { name: /^Create/ }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('A GitHub repository, as owner/name.');
    expect(screen.getByRole('dialog', { name: 'New automation' })).toBeInTheDocument();
    expect(within(dialog).getByRole('textbox', { name: 'Name' })).toHaveValue('Release notes');
  });

  it('says when there are too many already', async () => {
    const user = userEvent.setup();
    open('/automations', routes({ status: 409, body: { code: 'too_many', detail: 'At most 50 automations.' } }));
    const dialog = await fill(user);
    await waitFor(() => expect(within(dialog).getByRole('combobox', { name: 'Computer' })).toHaveValue('mac'));
    await user.click(within(dialog).getByRole('button', { name: /^Create/ }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('You already have 50 automations');
  });
});

describe('one automation', () => {
  it('shows what it does and its runs, newest first', async () => {
    open(`/automations/${nightly.id}`);
    const pane = await screen.findByRole('article', { name: nightly.name });
    expect(pane).toHaveTextContent('mac · widgets · chore/deps · Accept edits');
    expect(pane).toHaveTextContent('Server time (Europe/Paris).');
    expect(pane).toHaveTextContent(nightly.prompt);

    const event = screen.getByTestId(`run-${checkRun.id}`);
    expect(event).toHaveTextContent('Running');
    expect(within(event).getByText('Event')).toBeInTheDocument();
    expect(event).toHaveTextContent('me/widgets · #12 · check “test” · branch feat/csv');
    expect(within(event).getByRole('link', { name: 'See the PR' })).toHaveAttribute('href', checkRun.result.pull_request);

    const done = screen.getByTestId(`run-${nightlyRun.id}`);
    expect(done).toHaveTextContent('On schedule');
    expect(within(done).getByRole('link', { name: 'Open the session' })).toHaveAttribute('href', `/lineup/session/${SESSION_RUN_ID}`);
    expect(screen.getByTestId(`run-${refusedRun.id}`)).toHaveTextContent('Refused · the computer turned it off on its side');
    const runs = screen.getAllByTestId(/^run-/).map((element) => element.dataset.testid);
    expect(runs).toEqual([`run-${checkRun.id}`, `run-${nightlyRun.id}`, `run-${refusedRun.id}`]);
    expect(frenchLeft(main(), data)).toEqual([]);
  });

  it('sends only what an edit changed', async () => {
    const user = userEvent.setup();
    const renamed = { ...nightly, name: 'Weekly dependency bump' };
    const { calls } = open(`/automations/${nightly.id}`, {
      [`PATCH /hub/v1/automations/${nightly.id}`]: { body: { automation: renamed } },
    });
    await user.click(await screen.findByRole('button', { name: 'Edit' }));
    const dialog = screen.getByRole('dialog', { name: 'Edit the automation' });
    expect(within(dialog).getByRole('combobox', { name: 'How often' })).toHaveValue('daily');
    expect(within(dialog).queryByText('Created paused: it runs only once you turn it on.')).toBeNull();
    const field = within(dialog).getByRole('textbox', { name: 'Name' });
    await user.clear(field);
    await user.type(field, 'Weekly dependency bump');
    await user.click(within(dialog).getByRole('button', { name: /^Save/ }));
    await waitFor(() => expect(toastText()).toContain('Changes saved'));
    expect(writes(calls, `/hub/v1/automations/${nightly.id}`)[0]?.body).toEqual({ name: 'Weekly dependency bump' });
  });

  it('runs it now', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/automations/${nightly.id}`, {
      [`POST /hub/v1/automations/${nightly.id}/run`]: {
        status: 202,
        body: { run: { ...nightlyRun, id: 'ar_000000000009', cause: 'manual', result: { state: 'queued' } } },
      },
    });
    await user.click(await screen.findByRole('button', { name: /^Run now/ }));
    await waitFor(() => expect(toastText()).toContain('Started.'));
    expect(writes(calls, `/hub/v1/automations/${nightly.id}/run`)).toHaveLength(1);
  });

  it('asks before deleting it, then goes back to the list', async () => {
    const user = userEvent.setup();
    const { calls, router } = open(`/automations/${nightly.id}`, { [`DELETE /hub/v1/automations/${nightly.id}`]: { status: 204 } });
    await user.click(await screen.findByRole('button', { name: 'Delete' }));
    const confirm = screen.getByRole('alertdialog');
    expect(confirm).toHaveTextContent(`Delete “${nightly.name}”?`);
    await user.click(within(confirm).getByRole('button', { name: 'Cancel' }));
    expect(writes(calls, `/hub/v1/automations/${nightly.id}`)).toEqual([]);

    await user.click(screen.getByRole('button', { name: 'Delete' }));
    await user.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Delete' }));
    await waitFor(() => expect(toastText()).toContain('Automation deleted'));
    expect(writes(calls, `/hub/v1/automations/${nightly.id}`)).toHaveLength(1);
    expect(router.state.location.pathname).toBe('/lineup/automations');
    expect(screen.queryByTestId(`automation-${nightly.id}`)).toBeNull();
  });

  it('makes a new webhook secret after asking, and shows it once', async () => {
    const user = userEvent.setup();
    const { calls } = open(`/automations/${hooked.id}`, {
      [`POST /hub/v1/automations/${hooked.id}/webhook-secret`]: { body: { webhook_secret: 'whsec_fictional_0002' } },
    });
    await user.click(await screen.findByRole('button', { name: 'New secret' }));
    const confirm = screen.getByRole('alertdialog');
    expect(confirm).toHaveTextContent('The old one stops working at once');
    await user.click(within(confirm).getByRole('button', { name: 'Make the secret' }));
    const secret = await screen.findByRole('dialog', { name: 'Webhook secret' });
    expect(within(secret).getByTestId('shown-secret')).toHaveTextContent('whsec_fictional_0002');
    expect(writes(calls, `/hub/v1/automations/${hooked.id}/webhook-secret`)).toHaveLength(1);
  });

  it('says it is gone when the hub no longer has it', async () => {
    open('/automations/au_000000000000');
    expect(await screen.findByText('This automation no longer exists, or automations were turned off on the server.')).toBeInTheDocument();
  });
});

describe('from Sessions', () => {
  it('is a link above the sessions list', async () => {
    open('/session');
    expect(await screen.findByRole('link', { name: 'Automations' })).toHaveAttribute('href', '/lineup/automations');
  });

  it('is nowhere on a hub that does not list automations', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions', 'sessions_remote'] });
    const { calls } = open('/session');
    expect(await screen.findByRole('button', { name: 'New session' })).toBeInTheDocument();
    expect(screen.queryByRole('link', { name: 'Automations' })).toBeNull();
    expect(calls.some((call) => call.path.startsWith('/hub/v1/automations'))).toBe(false);
  });

  it('shows the feature turned off on a deep link to it', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['sessions'] });
    const { calls } = open('/automations');
    expect(await screen.findByRole('link', { name: /All features|features/i })).toBeInTheDocument();
    expect(screen.queryByRole('heading', { level: 1, name: 'Automations' })).toBeNull();
    expect(calls.some((call) => call.path.startsWith('/hub/v1/automations'))).toBe(false);
  });
});
