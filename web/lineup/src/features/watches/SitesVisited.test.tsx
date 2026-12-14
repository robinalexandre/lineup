import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { VisitedSite, WatchDetail } from '../../api/watches';
import { aboutStore } from '../../shared/assistant';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';
import { visitOutcome } from './watchesModel';

const bike = fixtures.watchBike.watch;
const recent = new Date(Date.now() - 2 * 3600_000).toISOString();

const visited: VisitedSite[] = [
  {
    host: 'leboncoin.fr',
    label: 'leboncoin',
    named: true,
    visits: [
      { at: recent, source: 'leboncoin', how: 'computer', outcome: 'needs_computer', count: 0 },
      { at: recent, source: 'leboncoin', how: 'computer', outcome: 'read', count: 3 },
    ],
  },
  { host: 'velo.example.com', label: 'velo.example.com', named: false, visits: [{ at: recent, source: 'any', how: 'search', outcome: 'read', count: 0 }] },
  { host: 'pap.fr', label: 'pap.fr', named: true, visits: [] },
];

afterEach(() => {
  vi.unstubAllGlobals();
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
});

function open(features: string[], watch: WatchDetail) {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features });
  signIn();
  mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/watches': { body: fixtures.watches },
    [`GET /hub/v1/watches/${bike.id}`]: { body: { watch } },
    [`POST /hub/v1/watches/${bike.id}/seen`]: { body: { watch: fixtures.watches.watches[0] } },
  });
  renderApp(`/watch/${bike.id}`);
}

describe('Sites visited', () => {
  it('lists each site reached, even with nothing, and the named ones not reached yet', async () => {
    open(['watches', 'watches_visited'], { ...clone(bike), visited });
    await userEvent.click(await screen.findByRole('button', { name: 'Plus' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Sites visités' }));
    const dialog = await screen.findByRole('dialog', { name: 'Sites visités' });
    const lbc = within(dialog).getByTestId('visited-leboncoin.fr');
    expect(lbc).toHaveTextContent('leboncoin');
    expect(lbc).toHaveTextContent('Pas lu, il faut ton ordinateur');
    expect(lbc).toHaveTextContent('Dernière visite');
    expect(within(lbc).getByRole('list', { name: 'Visites précédentes' })).toHaveTextContent('3 annonces lues');
    expect(within(dialog).getByTestId('visited-velo.example.com')).toHaveTextContent('Lu, aucune annonce');
    expect(within(dialog).getByTestId('visited-pap.fr')).toHaveTextContent('Pas encore visité');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Fermer' }));
    expect(screen.queryByRole('dialog')).toBeNull();
  });

  it('is not offered on a server without watches_visited', async () => {
    open(['watches'], clone(bike));
    await screen.findByRole('button', { name: 'Modifier' });
    expect(screen.queryByRole('button', { name: 'Plus' })).toBeNull();
  });

  it('says an outcome a newer hub adds in neutral words', () => {
    expect(visitOutcome({ outcome: 'teleported', count: 2 })).toBe('Visité');
  });
});
