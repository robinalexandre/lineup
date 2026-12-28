import { act, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { browser, readBankFlow, readBanking } from '../../api/banking';
import { aboutStore } from '../../shared/assistant';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const NOW = new Date('2026-12-21T14:35:00Z');
const ALL = ['reminders', 'chat', 'banking'];

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  aboutStore.set({ ...aboutStore.get(), features: ALL });
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

function open(routes: MockRoutes = {}, path = '/settings/banking') {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/banking': { body: fixtures.banking },
    'GET /hub/v1/banking/banks': { body: fixtures.bankingBanks },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

const writes = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.method !== 'GET');
const card = (id: string) => screen.getByTestId(`bank-${id}`);
const [ca, bpgo, sparkasse] = fixtures.banking.connections;

describe('Bank accounts', () => {
  it('lists each bank with its consent, its accounts with their balance, and the alerts', async () => {
    open();
    expect(await screen.findByRole('heading', { level: 1, name: 'Comptes bancaires' })).toBeInTheDocument();
    await screen.findByTestId(`bank-${ca!.id}`);
    expect(screen.getByTestId('banking-last-sync')).toHaveTextContent(/Dernière synchronisation.: il y a 15 min/);

    const home = card(ca!.id);
    expect(home).toHaveTextContent('Crédit Agricole Normandie');
    expect(home).toHaveTextContent('Consentement actif');
    expect(home).toHaveTextContent(/Consentement jusqu’au 21 mars 2027/);
    const current = within(home).getByTestId('bank-account-acct_0a1b2c3d');
    expect(current).toHaveTextContent('Compte courant');
    expect(current).toHaveTextContent('Compte de dépôt · •••• 0123');
    expect(current).toHaveTextContent(/1.842,50.€/);
    // A balance the hub has not read yet is a dash, never a zero.
    expect(within(home).getByTestId('bank-account-acct_4e5f6a7b')).toHaveTextContent('—');

    const soon = card(bpgo!.id);
    expect(soon).toHaveTextContent(/Expire dans 4.jours/);
    expect(soon).toHaveTextContent(/-120,30.€/);
    expect(within(soon).getByRole('button', { name: 'Renouveler' })).toHaveClass('button--primary');

    const gone = card(sparkasse!.id);
    expect(gone).toHaveTextContent('Consentement expiré');
    expect(gone).toHaveTextContent('Aucun compte lu pour l’instant.');

    expect(screen.getByTestId('bank-alert-al_0a1b2c3d')).toHaveTextContent(/Solde à 500.€ ou moins sur Compte courant/);
    expect(screen.getByTestId('bank-alert-al_4e5f6a7b')).toHaveTextContent(/Virement entrant de ACME d’au moins 1.000.€ sur tous les comptes/);
    expect(screen.getByTestId('bank-alert-al_8c9d0e1f')).toHaveTextContent(/Dépense de plus de 300.€ sur tous les comptes/);
    expect(screen.getByTestId('bank-alert-al_8c9d0e1f')).toHaveTextContent('En sourdine');
    expect(screen.getByText(/Une alerte se crée en demandant à Sam dans la discussion/)).toBeInTheDocument();
  });

  it('offers to connect a bank when none is', async () => {
    const empty = { ...clone(fixtures.banking), connections: [], alerts: [], last_sync: null };
    open({ 'GET /hub/v1/banking': { body: empty } });
    expect(await screen.findByText('Aucune banque connectée pour l’instant.')).toBeInTheDocument();
    expect(screen.getByText('Pas encore synchronisé')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Connecter une banque' })).toBeInTheDocument();
  });

  it('connects a bank: country, bank by its name, personal or business, then the bank’s page in this tab', async () => {
    const go = vi.spyOn(browser, 'go').mockImplementation(() => undefined);
    const { calls } = open({ 'POST /hub/v1/banking/connections': { status: 201, body: fixtures.bankingFlowWaiting } });
    await userEvent.click(await screen.findByRole('button', { name: 'Connecter une banque' }));
    const dialog = screen.getByRole('dialog', { name: 'Connecter une banque' });
    expect(within(dialog).getByRole('combobox', { name: 'Pays' })).toHaveValue('FR');
    await userEvent.type(within(dialog).getByLabelText('Banque'), 'crédit');
    await userEvent.click(await within(dialog).findByRole('button', { name: /Crédit Agricole Normandie/ }));
    expect(calls.some((call) => call.path.startsWith('/hub/v1/banking/banks?country=FR&q='))).toBe(true);
    await userEvent.click(within(dialog).getByRole('radio', { name: 'Professionnel' }));
    await userEvent.click(within(dialog).getByRole('button', { name: 'Continuer vers la banque' }));

    await waitFor(() => expect(go).toHaveBeenCalledWith(fixtures.bankingFlowWaiting.flow.authorize_url));
    expect(writes(calls)).toHaveLength(1);
    expect(writes(calls)[0]).toMatchObject({
      method: 'POST',
      path: '/hub/v1/banking/connections',
      body: { bank: 'Crédit Agricole Normandie', country: 'FR', psu_type: 'business' },
    });
    expect(window.localStorage.getItem('lineup.banking.country.v1')).toBe('"FR"');
  });

  it('renews a bank from its connection, without the search', async () => {
    const go = vi.spyOn(browser, 'go').mockImplementation(() => undefined);
    const { calls } = open({ 'POST /hub/v1/banking/connections': { status: 201, body: fixtures.bankingFlowWaiting } });
    await screen.findByTestId(`bank-${bpgo!.id}`);
    await userEvent.click(within(card(bpgo!.id)).getByRole('button', { name: 'Renouveler' }));
    await userEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Continuer vers la banque' }));
    await waitFor(() => expect(go).toHaveBeenCalled());
    expect(writes(calls)[0]!.body).toEqual({ bank: bpgo!.bank, country: 'FR', renews: bpgo!.id });
  });

  it('reads the flow on the way back with ?flow= until it is done, and drops the query', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'Date'], shouldAdvanceTime: true });
    vi.setSystemTime(NOW);
    let reads = 0;
    const { router } = open(
      {
        'GET /hub/v1/banking/flows/bf_0123456789ab': () => {
          reads += 1;
          return { body: reads < 2 ? fixtures.bankingFlowWaiting : fixtures.bankingFlowDone };
        },
      },
      '/settings/banking?flow=bf_0123456789ab',
    );
    expect(await screen.findByText('Ta banque termine la connexion…')).toBeInTheDocument();
    expect(reads).toBe(1);
    await act(() => vi.advanceTimersByTimeAsync(3000));
    expect(reads).toBe(2);
    expect(await screen.findByText(/Crédit Agricole Normandie est connectée\. 1 compte lu\./)).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'Fermer' }));
    await waitFor(() => expect(router.state.location.search).toBe(''));
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    await act(() => vi.advanceTimersByTimeAsync(10000));
    expect(reads).toBe(2);
  });

  it('says when the bank declined, and gives a waiting flow up', async () => {
    const declined = clone(fixtures.bankingFlowWaiting);
    declined.flow.status = 'declined';
    open({ 'GET /hub/v1/banking/flows/bf_0123456789ab': { body: declined } }, '/settings/banking?flow=bf_0123456789ab');
    expect(await screen.findByText(/Tu as refusé l’accès sur la page de la banque/)).toBeInTheDocument();
  });

  it('gives a waiting flow up with Abandonner', async () => {
    const { calls } = open(
      {
        'GET /hub/v1/banking/flows/bf_0123456789ab': { body: fixtures.bankingFlowWaiting },
        'DELETE /hub/v1/banking/flows/bf_0123456789ab': { status: 204 },
      },
      '/settings/banking?flow=bf_0123456789ab',
    );
    await userEvent.click(await screen.findByRole('button', { name: 'Abandonner' }));
    await waitFor(() => expect(writes(calls).map((call) => call.method)).toEqual(['DELETE']));
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
  });

  it('disconnects a bank after asking, naming it', async () => {
    const { calls } = open({ [`DELETE /hub/v1/banking/connections/${ca!.id}`]: { status: 204 } });
    await screen.findByTestId(`bank-${ca!.id}`);
    await userEvent.click(within(card(ca!.id)).getByRole('button', { name: 'Déconnecter' }));
    const dialog = await screen.findByRole('alertdialog');
    expect(dialog).toHaveTextContent('Déconnecter « Crédit Agricole Normandie »');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Annuler' }));
    expect(writes(calls)).toHaveLength(0);
    await userEvent.click(within(card(ca!.id)).getByRole('button', { name: 'Déconnecter' }));
    const confirm = within(await screen.findByRole('alertdialog')).getByRole('button', { name: 'Déconnecter' });
    expect(confirm).toHaveClass('button--destructive');
    await userEvent.click(confirm);
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]).toMatchObject({ method: 'DELETE', path: `/hub/v1/banking/connections/${ca!.id}` });
    await waitFor(() => expect(screen.queryByTestId(`bank-${ca!.id}`)).toBeNull());
  });

  it('refreshes a bank and says under it when the aggregator does not answer', async () => {
    const after = { ...clone(ca!), accounts: ca!.accounts.map((a) => ({ ...a, balance: null })) };
    const { calls } = open({
      [`POST /hub/v1/banking/connections/${ca!.id}/refresh`]: { body: { connection: after } },
      [`POST /hub/v1/banking/connections/${bpgo!.id}/refresh`]: { status: 502, body: { detail: 'Timeout.', code: 'upstream' } },
    });
    await screen.findByTestId(`bank-${ca!.id}`);
    await userEvent.click(within(card(ca!.id)).getByRole('button', { name: 'Actualiser' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    await waitFor(() => expect(within(card(ca!.id)).getByTestId('bank-account-acct_0a1b2c3d')).toHaveTextContent('—'));
    await userEvent.click(within(card(bpgo!.id)).getByRole('button', { name: 'Actualiser' }));
    expect(await within(card(bpgo!.id)).findByRole('alert')).toHaveTextContent('L’agrégateur ne répond pas.');
  });

  it('removes an alert after asking', async () => {
    const { calls } = open({ 'DELETE /hub/v1/banking/alerts/al_4e5f6a7b': { status: 204 } });
    const row = await screen.findByTestId('bank-alert-al_4e5f6a7b');
    await userEvent.click(within(row).getByRole('button', { name: 'Supprimer' }));
    const dialog = await screen.findByRole('alertdialog');
    expect(dialog).toHaveTextContent(/Virement entrant de ACME/);
    await userEvent.click(within(dialog).getByRole('button', { name: 'Supprimer' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]).toMatchObject({ method: 'DELETE', path: '/hub/v1/banking/alerts/al_4e5f6a7b' });
    await waitFor(() => expect(screen.queryByTestId('bank-alert-al_4e5f6a7b')).toBeNull());
  });

  it('says so, with Réessayer, when the hub has the connector off', async () => {
    open({ 'GET /hub/v1/banking': { status: 404, body: { detail: 'Not found.', code: 'not_found' } } });
    const alert = await screen.findByRole('alert');
    expect(alert).toHaveTextContent('Le connecteur bancaire n’est pas en place sur ton hub.');
    expect(within(alert).getByRole('button', { name: 'Réessayer' })).toBeInTheDocument();
  });

  it('lands on the feature-off page, without calling the hub, when /about does not list it', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['reminders'] });
    const { calls } = open();
    expect(await screen.findByText('Cette fonctionnalité est coupée sur ton hub')).toBeInTheDocument();
    expect(calls.some((call) => call.path.startsWith('/hub/v1/banking'))).toBe(false);
  });
});

describe('Bank accounts in Réglages', () => {
  it('is linked on a hub that lists banking', async () => {
    open({}, '/settings');
    // The sidebar's Bank accounts entries share the name; Réglages links to its own page.
    const links = await screen.findAllByRole('link', { name: /Comptes bancaires/ });
    expect(links.map((link) => link.getAttribute('href'))).toContain('/lineup/settings/banking');
  });

  it('is hidden on a hub without it', async () => {
    aboutStore.set({ ...aboutStore.get(), features: ['reminders'] });
    open({}, '/settings');
    await screen.findByRole('heading', { level: 1, name: 'Réglages' });
    expect(screen.queryByRole('link', { name: /Comptes bancaires/ })).toBeNull();
  });
});

describe('Reading the hub’s answers leniently', () => {
  it('skips what it cannot read and falls back on unknown values', () => {
    const read = readBanking({
      connections: [
        { id: 'bank_1', status: 'sleeping', country: 'france', accounts: [{ id: 'a', iban_tail: 'FR76' }, { name: 'no id' }] },
        { bank: 'no id' },
        null,
      ],
      alerts: [{ id: 'al_1', kind: 'balance_below', amount: '500' }, 7],
    });
    expect(read.connections).toHaveLength(1);
    expect(read.connections[0]).toMatchObject({ status: 'sleeping', country: '', accounts: [{ id: 'a', iban_tail: null, balance: null }] });
    expect(read.alerts).toEqual([expect.objectContaining({ id: 'al_1', amount: null, fired: 0 })]);
    expect(readBanking('nonsense')).toMatchObject({ connections: [], alerts: [], last_sync: null });
  });

  it('never follows a consent page that is not https', () => {
    const flow = readBankFlow({ id: 'bf_1', status: 'later', authorize_url: 'javascript:alert(1)' });
    expect(flow).toMatchObject({ status: 'waiting', authorize_url: null });
  });
});
