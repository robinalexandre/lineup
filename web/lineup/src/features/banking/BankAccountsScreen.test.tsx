import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readBankTransactions, readBanking } from '../../api/banking';
import { readQonto } from '../../api/qonto';
import { aboutStore } from '../../shared/assistant';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { totals } from './BankAccountsScreen';

const NOW = new Date('2026-12-21T14:35:00Z');

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  aboutStore.set({ ...aboutStore.get(), features: ['reminders', 'banking', 'qonto'] });
});

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/banking': { body: fixtures.banking },
    'GET /hub/v1/qonto': { body: fixtures.qonto },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

describe('Bank accounts in the hubs', () => {
  it('Perso lists the personal banks: the total per currency, then each account', async () => {
    const { calls } = open('/banks/perso');
    expect(await screen.findByRole('heading', { level: 1, name: 'Comptes bancaires' })).toBeInTheDocument();
    const account = await screen.findByTestId('bank-hub-account-acct_0a1b2c3d');
    expect(account).toHaveTextContent('Compte courant');
    expect(account).toHaveTextContent('Crédit Agricole Normandie · •••• 0123');
    expect(account).toHaveTextContent(/1.842,50.€/);
    expect(account).toHaveTextContent(/lu il y a 15 min/);
    expect(account).toHaveAttribute('href', '/lineup/banks/perso/acct_0a1b2c3d');
    expect(screen.getByTestId('bank-hub-totals')).toHaveTextContent(/1.842,50.€/);
    // The business bank and Qonto belong to Pro.
    expect(screen.queryByTestId('bank-hub-account-acct_8c9d0e1f')).toBeNull();
    expect(screen.queryByText(/Qonto/)).toBeNull();
    expect(calls.some((call) => call.path === '/hub/v1/qonto')).toBe(false);
    expect(screen.getByRole('link', { name: 'Réglages des banques' })).toHaveAttribute('href', '/lineup/settings/banking');
  });

  it('Pro lists the business banks, then each Qonto organisation with its invoices', async () => {
    open('/banks/pro');
    expect(await screen.findByTestId('bank-hub-account-acct_8c9d0e1f')).toHaveTextContent(/-120,30.€/);
    expect(screen.queryByTestId('bank-hub-account-acct_0a1b2c3d')).toBeNull();
    const studio = await screen.findByTestId('qonto-studio');
    expect(studio).toHaveTextContent('Studio Robin · Qonto');
    expect(studio).toHaveTextContent(/12.480,35.€/);
    const late = within(studio).getByTestId('qonto-invoice-qi_1');
    expect(late).toHaveTextContent('Atelier Nord');
    expect(late).toHaveTextContent(/F-2026-041 · Échéance 19 nov\. · En retard/);
    expect(late).toHaveClass('bank-hub__invoice--overdue');
    expect(within(studio).getByTestId('qonto-invoice-qi_3')).toHaveTextContent('Pas encore de numéro');
    expect(screen.getByTestId('qonto-holding')).toHaveTextContent('Qonto did not answer.');

    // An older server has no detail (404): what the list gave is shown.
    await userEvent.click(late);
    const dialog = screen.getByRole('dialog', { name: 'F-2026-041' });
    expect(await within(dialog).findByText('Atelier Nord')).toBeInTheDocument();
    expect(dialog).toHaveTextContent('Impayée');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Fermer' }));
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
  });

  it('opens a draft with its lines and totals', async () => {
    const { calls } = open('/banks/pro', { 'GET /hub/v1/qonto/studio/invoices/qi_3': { body: fixtures.qontoInvoice } });
    await userEvent.click(await screen.findByTestId('qonto-invoice-qi_3'));
    const lines = await screen.findByTestId('qonto-invoice-lines');
    expect(lines).toHaveTextContent('Carte et affiches');
    expect(lines).toHaveTextContent(/2 × 175.€/);
    const dialog = screen.getByRole('dialog');
    expect(dialog).toHaveTextContent(/Total HT350.€/);
    expect(dialog).toHaveTextContent(/TVA70.€/);
    expect(dialog).toHaveTextContent(/Qonto crée le PDF quand la facture est finalisée/);
    expect(calls.some((call) => call.path.endsWith('/pdf'))).toBe(false);
  });

  it('opens a finalized invoice on its PDF', async () => {
    Object.assign(URL, { createObjectURL: vi.fn(() => 'blob:invoice'), revokeObjectURL: vi.fn() });
    const detail = { invoice: { ...fixtures.qonto.organisations[0]!.unpaid_invoices[0], pdf: true, items: [] } };
    open('/banks/pro', {
      'GET /hub/v1/qonto/studio/invoices/qi_1': { body: detail },
      'GET /hub/v1/qonto/studio/invoices/qi_1/pdf': { body: {} },
    });
    await userEvent.click(await screen.findByTestId('qonto-invoice-qi_1'));
    expect(await screen.findByTitle('F-2026-041.pdf')).toHaveAttribute('src', 'blob:invoice');
    expect(screen.getByRole('link', { name: 'Télécharger' })).toHaveAttribute('download', 'F-2026-041.pdf');
  });

  it('opens a Qonto account on its movements, and says when the server is too old', async () => {
    const first = open('/banks/pro/qonto/studio/qa_main', {
      'GET /hub/v1/qonto/studio/accounts/qa_main/transactions': { body: fixtures.bankingTransactions },
    });
    expect(await screen.findByTestId('bank-movement-tx_5')).toHaveTextContent('NETFLIX.COM');
    expect(await screen.findByRole('heading', { level: 1, name: 'Compte principal' })).toBeInTheDocument();
    first.unmount();
    open('/banks/pro/qonto/studio/qa_main');
    expect(await screen.findByText(/Ton serveur ne sait pas encore lire ces mouvements/)).toBeInTheDocument();
  });

  it('says when a space has no bank, with the way to Réglages', async () => {
    const none = { ...clone(fixtures.banking), connections: [] };
    open('/banks/perso', { 'GET /hub/v1/banking': { body: none } });
    const empty = await screen.findByTestId('bank-hub-empty');
    expect(empty).toHaveTextContent('Aucune banque perso connectée pour l’instant');
    expect(within(empty).getByRole('link', { name: 'Connecter une banque' })).toHaveAttribute('href', '/lineup/settings/banking');
  });

  it('opens an account: its last 30 days read at the bank, newest first, pending ones marked', async () => {
    const { calls } = open('/banks/perso/acct_0a1b2c3d', {
      'GET /hub/v1/banking/accounts/acct_0a1b2c3d/transactions': { body: fixtures.bankingTransactions },
    });
    const pending = await screen.findByTestId('bank-movement-tx_5');
    expect(pending).toHaveTextContent('NETFLIX.COM');
    expect(pending).toHaveTextContent('En attente');
    expect(pending).toHaveTextContent(/-9,99.€/);
    const salary = screen.getByTestId('bank-movement-tx_4');
    expect(salary).toHaveTextContent('Acme SAS');
    expect(salary).toHaveTextContent('VIR SEPA SALAIRE NOVEMBRE');
    expect(salary).toHaveTextContent(/\+2.450.€/);
    expect(calls.some((call) => call.path === '/hub/v1/banking/accounts/acct_0a1b2c3d/transactions?days=30')).toBe(true);
    const page = screen.getByRole('heading', { level: 1 }).closest('section')!;
    expect(within(page as HTMLElement).getByRole('link', { name: /Comptes bancaires/ })).toHaveAttribute('href', '/lineup/banks/perso');
  });

  it('says a consent ended rather than failing', async () => {
    open('/banks/perso/acct_0a1b2c3d', {
      'GET /hub/v1/banking/accounts/acct_0a1b2c3d/transactions': { status: 409, body: { detail: 'ended', code: 'consent_ended' } },
    });
    expect(await screen.findByText(/Le consentement de cette banque a pris fin/)).toBeInTheDocument();
  });

  it('shows the entries in the sidebar where the hub has them', async () => {
    open('/today');
    const links = await screen.findAllByRole('link', { name: /Comptes bancaires/ });
    expect(links.map((link) => link.getAttribute('href')).sort()).toEqual(['/lineup/banks/perso', '/lineup/banks/pro']);
  });
});

describe('Reading the bank answers leniently', () => {
  it('reads the space of a connection, and an older hub’s as personal', () => {
    const read = readBanking({ connections: [{ id: 'a', psu_type: 'business' }, { id: 'b' }, { id: 'c', psu_type: 'odd' }] });
    expect(read.connections.map((c) => c.psu_type)).toEqual(['business', null, null]);
  });

  it('reads movements and Qonto, skipping what it cannot', () => {
    const moves = readBankTransactions({ transactions: [{ id: 't', direction: 'sideways', amount: -3 }, { no: 'id' }] });
    expect(moves.transactions).toEqual([expect.objectContaining({ id: 't', direction: 'out', status: 'booked', amount: 3 })]);
    const page = readQonto({ organisations: [{ name: 'x', unpaid_invoices: [{ id: 'i', overdue: 'yes' }, 3] }, { label: 'no name' }] });
    expect(page.organisations).toHaveLength(1);
    expect(page.organisations[0]!.unpaid_invoices).toEqual([expect.objectContaining({ id: 'i', overdue: false, number: null })]);
  });

  it('adds balances up per currency', () => {
    expect(totals([{ amount: 10, currency: 'EUR' }, { amount: 5, currency: null }, { amount: 100, currency: 'usd' }])).toEqual([
      { currency: 'USD', amount: 100 },
      { currency: 'EUR', amount: 15 },
    ]);
  });
});
