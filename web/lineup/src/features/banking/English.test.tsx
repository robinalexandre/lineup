import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { aboutStore } from '../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(new Date('2026-12-21T14:35:00Z'));
  inEnglish();
  aboutStore.set({ ...aboutStore.get(), features: ['banking'] });
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

const main = () => document.querySelector('main')!;

describe('Bank accounts in English', () => {
  it('lists the banks and walks the connect sheet with no French left', async () => {
    signIn();
    mockFetch({
      'GET /hub/v1/overview': { body: fixtures.overview },
      'GET /hub/v1/banking': { body: fixtures.banking },
      'GET /hub/v1/banking/banks': { body: fixtures.bankingBanks },
    });
    renderApp('/settings/banking');
    expect(await screen.findByRole('heading', { level: 1, name: 'Bank accounts' })).toBeInTheDocument();
    await screen.findByTestId(`bank-${fixtures.banking.connections[0]!.id}`);
    expect(screen.getByText(/Balance at or under €500 on Compte courant/)).toBeInTheDocument();
    const data = dataStrings(fixtures.banking, fixtures.overview, fixtures.bankingBanks);
    expect(frenchLeft(main(), data)).toEqual([]);

    await userEvent.click(screen.getByRole('button', { name: 'Connect a bank' }));
    expect(screen.getByRole('dialog', { name: 'Connect a bank' })).toBeInTheDocument();
    await screen.findByRole('button', { name: /Normandie/ });
    expect(frenchLeft(document.body, data)).toEqual([]);
    await userEvent.click(screen.getByRole('button', { name: /Normandie/ }));
    expect(within(screen.getByRole('dialog')).getByRole('radio', { name: 'Personal' })).toBeChecked();
    expect(frenchLeft(document.body, data)).toEqual([]);
  });
});
