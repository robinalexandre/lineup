import { fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const NOW = new Date('2026-11-26T14:35:00Z'); // 15:35 in Paris, the fixtures' day
const NNBSP = ' ';

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/followups': { body: fixtures.followUps },
    'GET /hub/v1/followups/settings': { body: fixtures.followUpsSettings },
    'GET /hub/v1/sentinel': { body: fixtures.sentinel },
    'GET /hub/v1/sentinel/devices': { body: fixtures.sentinelDevices },
    'GET /hub/v1/autonomy': { body: fixtures.autonomy },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

const writes = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.method !== 'GET');
const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';
const row = (id: string) => document.querySelector(`[data-testid="${id}"]`) as HTMLElement;

describe('Réglages › Sam', () => {
  it('links the three screens from Réglages', async () => {
    open('/settings');
    const nav = await screen.findByRole('navigation', { name: 'Sam' });
    await userEvent.click(within(nav).getByRole('link', { name: /Relances/ }));
    expect(await screen.findByRole('heading', { level: 1, name: 'Relances' })).toBeInTheDocument();
    await userEvent.click(screen.getByRole('link', { name: 'Réglages' }));
    await userEvent.click(within(await screen.findByRole('navigation', { name: 'Sam' })).getByRole('link', { name: /Autorisations/ }));
    expect(await screen.findByRole('heading', { level: 1, name: 'Autorisations' })).toBeInTheDocument();
  });
});

describe('Relances', () => {
  it('lists the follow-ups where they stand, subjects as plain text', async () => {
    open('/settings/followups');
    expect(await screen.findByText('Léa Martin')).toBeInTheDocument();
    expect(row('followup-8').textContent).toContain('Attend une réponse · Sam te demande le dim. 29 nov.');
    expect(row('followup-9').textContent).toContain('Attend que le mail parte, puis 5 jours sans réponse');
    expect(row('followup-7').textContent).toContain(`Sans réponse${NNBSP}: Sam t’a demandé s’il faut relancer`);
    // Markdown and markup in a subject stay as they were written.
    expect(within(row('followup-7')).getByText('Fuite au parking **niveau -2** <urgent>')).toBeInTheDocument();
    expect(row('followup-7').querySelector('strong, urgent')).toBeNull();
    // A closed one has no action.
    expect(within(row('followup-5')).queryByRole('button')).toBeNull();
    expect(screen.getByRole('switch', { name: 'Relancer les mails sans réponse' })).toBeChecked();
  });

  it('turns the polls off and sets the default wait', async () => {
    let kept = clone(fixtures.followUpsSettings);
    const { calls } = open('/settings/followups', {
      'PUT /hub/v1/followups/settings': (init) => {
        kept = { ...kept, ...JSON.parse(String(init.body)) };
        return { body: kept };
      },
    });
    await userEvent.click(await screen.findByRole('switch', { name: 'Relancer les mails sans réponse' }));
    await userEvent.selectOptions(screen.getByRole('combobox', { name: 'Attente par défaut' }), '7');
    await waitFor(() =>
      expect(writes(calls).map((call) => [call.method, call.path, call.body])).toEqual([
        ['PUT', '/hub/v1/followups/settings', { enabled: false }],
        ['PUT', '/hub/v1/followups/settings', { default_days: 7 }],
      ]),
    );
    expect(screen.getByText(/Coupé, Sam ne lit aucune boîte/)).toBeInTheDocument();
  });

  it('moves the day of a sent follow-up, and drops one', async () => {
    const dropped = { followup: { ...clone(fixtures.followUps.followups[1]!), status: 'dropped', closed_at: '2026-11-26T14:35:00Z' } };
    const { calls } = open('/settings/followups', {
      'PATCH /hub/v1/followups/8': (init) => ({
        body: JSON.parse(String(init.body)).status ? dropped : fixtures.followUpUpdated,
      }),
    });
    await screen.findByText('Léa Martin');
    await userEvent.click(within(row('followup-8')).getByRole('button', { name: 'Changer le jour' }));
    const dialog = screen.getByRole('dialog', { name: 'Changer le jour' });
    fireEvent.change(within(dialog).getByLabelText('Me demander le'), { target: { value: '2026-12-01' } });
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(row('followup-8').textContent).toContain('le mar. 1 déc.'));

    await userEvent.click(within(row('followup-8')).getByRole('button', { name: 'Laisser tomber' }));
    await userEvent.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Laisser tomber' }));
    await waitFor(() => expect(toastText()).toContain('Relance laissée tomber'));
    expect(writes(calls).map((call) => [call.method, call.path, call.body])).toEqual([
      ['PATCH', '/hub/v1/followups/8', { due: '2026-12-01' }],
      ['PATCH', '/hub/v1/followups/8', { status: 'dropped' }],
    ]);
    expect(within(row('followup-8')).queryByRole('button')).toBeNull();
  });

  it('says why a change was refused, and when the hub keeps no follow-ups', async () => {
    open('/settings/followups', {
      'PATCH /hub/v1/followups/9': { status: 409, body: { detail: 'This follow-up is over.', code: 'closed' } },
    });
    await screen.findByText('contact@plomberie.example.com');
    await userEvent.click(within(row('followup-9')).getByRole('button', { name: 'Changer le jour' }));
    await userEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(toastText()).toContain(`Cette relance est terminée${NNBSP}: il n’y a plus rien à attendre.`));
  });

  it('says the feature is off on a 404', async () => {
    open('/settings/followups', { 'GET /hub/v1/followups/settings': { status: 404, body: { detail: 'Not set up.', code: 'not_found' } } });
    expect(await screen.findByRole('alert')).toHaveTextContent('Les relances ne sont pas en place sur le hub.');
  });
});

describe('Sentinelle', () => {
  it('shows the rules, why one cannot run, the alerts and the devices as plain text', async () => {
    open('/settings/sentinel');
    expect(await screen.findByRole('switch', { name: 'Nouvel appareil sur le Wi-Fi' })).toBeChecked();
    expect(screen.getByRole('switch', { name: 'Batteries et appareils hors ligne' })).not.toBeChecked();
    expect(screen.getByText(/il faut le contrôle de départ allumé/)).toBeInTheDocument();
    expect(screen.getByText('La dernière vérification a échoué.')).toBeInTheDocument();
    expect(screen.getByText('Tu es à la maison, d’après le contrôle de départ.')).toBeInTheDocument();
    expect(screen.getByText(/« Pixel de Léa » \(Wi-Fi, 192.168.1.42\)/)).toBeInTheDocument();
    const flagged = await screen.findByTestId('device-BB:00:00:00:00:0C');
    expect(flagged.textContent).toContain('*android* [7f3e](http://x.invalid)');
    expect(flagged.querySelector('a, em')).toBeNull();
    expect(row('device-AA:00:00:00:00:01').textContent).toContain('iPhone-de-Jo');
    expect(row('device-BB:00:00:00:00:09').textContent).toContain('nouveau');
  });

  it('switches a rule, marks, renames and forgets a device', async () => {
    // The MAC is one path segment, its colons percent-encoded; the hub reads it either way.
    let lea = clone(fixtures.sentinelDevices.devices[0]!);
    const { calls } = open('/settings/sentinel', {
      'PATCH /hub/v1/sentinel/rules/batteries': { body: { rule: { ...fixtures.sentinel.rules[2], enabled: true } } },
      'PATCH /hub/v1/sentinel/devices/BB%3A00%3A00%3A00%3A00%3A09': (init) => {
        lea = { ...lea, ...JSON.parse(String(init.body)) };
        return { body: { device: lea } };
      },
      'DELETE /hub/v1/sentinel/devices/BB%3A00%3A00%3A00%3A00%3A0C': { status: 204 },
    });
    await userEvent.click(await screen.findByRole('switch', { name: 'Batteries et appareils hors ligne' }));
    const leaRow = await screen.findByTestId('device-BB:00:00:00:00:09');
    await userEvent.click(within(leaRow).getByRole('button', { name: 'Je le connais' }));
    await waitFor(() => expect(row('device-BB:00:00:00:00:09').querySelector('.assistant-status')).toHaveTextContent('connu'));
    await userEvent.click(within(row('device-BB:00:00:00:00:09')).getByRole('button', { name: 'Renommer' }));
    const dialog = screen.getByRole('dialog', { name: 'Renommer' });
    await userEvent.type(within(dialog).getByRole('textbox', { name: 'Ton nom pour cet appareil' }), 'Téléphone de Léa');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(row('device-BB:00:00:00:00:09').textContent).toContain('Téléphone de Léa'));

    await userEvent.click(within(row('device-BB:00:00:00:00:0C')).getByRole('button', { name: 'Oublier' }));
    await userEvent.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Oublier' }));
    await waitFor(() => expect(row('device-BB:00:00:00:00:0C')).toBeNull());
    expect(writes(calls).map((call) => [call.method, call.path, call.body])).toEqual([
      ['PATCH', '/hub/v1/sentinel/rules/batteries', { enabled: true }],
      ['PATCH', '/hub/v1/sentinel/devices/BB%3A00%3A00%3A00%3A00%3A09', { status: 'known' }],
      ['PATCH', '/hub/v1/sentinel/devices/BB%3A00%3A00%3A00%3A00%3A09', { label: 'Téléphone de Léa' }],
      ['DELETE', '/hub/v1/sentinel/devices/BB%3A00%3A00%3A00%3A00%3A0C', undefined],
    ]);
  });

  it('puts a switch back when the hub refuses it', async () => {
    open('/settings/sentinel', { 'PATCH /hub/v1/sentinel/rules/new_device': { status: 404, body: { detail: 'Off.', code: 'not_found' } } });
    const sw = await screen.findByRole('switch', { name: 'Nouvel appareil sur le Wi-Fi' });
    await userEvent.click(sw);
    await waitFor(() => expect(toastText()).toContain('La sentinelle est coupée sur le hub'));
    expect(screen.getByRole('switch', { name: 'Nouvel appareil sur le Wi-Fi' })).toBeChecked();
  });

  it('shows a device as known at once, and takes it back when the network fails', async () => {
    let shownWhileSending: string | null | undefined;
    open('/settings/sentinel', {
      'PATCH /hub/v1/sentinel/devices/BB%3A00%3A00%3A00%3A00%3A09': () => {
        shownWhileSending = row('device-BB:00:00:00:00:09').querySelector('.assistant-status')?.textContent;
        throw new TypeError('Failed to fetch');
      },
    });
    const leaRow = await screen.findByTestId('device-BB:00:00:00:00:09');
    const status = leaRow.querySelector('.assistant-status')?.textContent;
    await userEvent.click(within(leaRow).getByRole('button', { name: 'Je le connais' }));
    await waitFor(() => expect(toastText()).toContain('pas enregistré'));
    expect(shownWhileSending).toBeDefined();
    expect(row('device-BB:00:00:00:00:09').querySelector('.assistant-status')?.textContent).toBe(status);
  });
});

describe('Autorisations', () => {
  it('shows the explainer, the grants, what is counted and what was declined', async () => {
    open('/settings/approvals');
    expect(await screen.findByText(/Seulement des actions réversibles, dans tes propres comptes/)).toBeInTheDocument();
    expect(screen.getByRole('switch', { name: 'Agir sans demander' })).toBeChecked();
    expect(screen.getByRole('combobox', { name: 'Proposer après' })).toHaveValue('3');
    const grant = row('grant-g_3f9a1c2b');
    expect(grant.textContent).toContain('Classer un mail dans « Factures » (iCloud)');
    expect(grant.textContent).toContain('Utilisée 4 fois, la dernière hier');
    expect(row('grant-g_7c1e5d20').textContent).toContain('Pas encore utilisée');
    expect(screen.getByText('2/3 validations')).toBeInTheDocument();
    expect(screen.getByText('Classer un mail dans « Newsletters » (Gmail)')).toBeInTheDocument();
  });

  it('grants a declined pattern with an idempotency key, revokes a grant, sets the threshold', async () => {
    const { calls } = open('/settings/approvals', {
      'POST /hub/v1/autonomy/grants': { status: 201, body: fixtures.autonomyGrant },
      'DELETE /hub/v1/autonomy/grants/g_7c1e5d20': { status: 204 },
      'PUT /hub/v1/autonomy/settings': { body: { enabled: true, threshold: 5 } },
    });
    await screen.findByText('2/3 validations');
    await userEvent.click(screen.getByRole('button', { name: 'Autoriser' }));
    await userEvent.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Autoriser' }));
    await waitFor(() => expect(toastText()).toContain('Autorisation donnée'));
    await userEvent.click(within(row('grant-g_7c1e5d20')).getByRole('button', { name: 'Retirer' }));
    await userEvent.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Retirer' }));
    await waitFor(() => expect(toastText()).toContain('Autorisation retirée'));
    await userEvent.selectOptions(screen.getByRole('combobox', { name: 'Proposer après' }), '5');
    await waitFor(() => expect(writes(calls)).toHaveLength(3));
    const [post, del, put] = writes(calls);
    expect(post).toMatchObject({
      method: 'POST',
      path: '/hub/v1/autonomy/grants',
      body: { tool: 'move_email', pattern: { account: 'Gmail', folder: 'Newsletters', to_account: 'Gmail' } },
    });
    expect(post!.headers.get('Idempotency-Key')).toBeTruthy();
    expect(del).toMatchObject({ method: 'DELETE', path: '/hub/v1/autonomy/grants/g_7c1e5d20' });
    expect(put).toMatchObject({ method: 'PUT', path: '/hub/v1/autonomy/settings', body: { threshold: 5 } });
  });

  it('says why a grant was refused', async () => {
    open('/settings/approvals', {
      'POST /hub/v1/autonomy/grants': { status: 409, body: { detail: '50 at most.', code: 'too_many' } },
    });
    await screen.findByText('2/3 validations');
    await userEvent.click(screen.getByRole('button', { name: 'Autoriser' }));
    await userEvent.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Autoriser' }));
    await waitFor(() => expect(toastText()).toContain(`50 autorisations au plus${NNBSP}: retires-en une d’abord.`));
  });

  it('says the hub keeps none on a 503 disabled', async () => {
    open('/settings/approvals', { 'GET /hub/v1/autonomy': { status: 503, body: { detail: 'No store.', code: 'disabled' } } });
    expect(await screen.findByRole('alert')).toHaveTextContent('Le hub ne garde pas d’autorisations.');
  });
});
