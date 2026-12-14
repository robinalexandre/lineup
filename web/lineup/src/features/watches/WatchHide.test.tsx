import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { WatchDetail } from '../../api/watches';
import { aboutStore } from '../../shared/assistant';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { withHidden } from './watchesModel';

const bike = fixtures.watchBike.watch;
const offer = bike.groups[0]!.offers[0]!;
const path = `/hub/v1/watches/${bike.id}/hidden/${offer.id}`;

afterEach(() => {
  vi.unstubAllGlobals();
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
});

function serve(features: string[]) {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features });
}

function open(routes: MockRoutes = {}) {
  signIn();
  const hidden: WatchDetail = withHidden(clone(bike), offer, true, new Date('2026-12-09T10:00:00Z'));
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/watches': { body: fixtures.watches },
    [`GET /hub/v1/watches/${bike.id}`]: { body: fixtures.watchBike },
    [`POST /hub/v1/watches/${bike.id}/seen`]: { body: { watch: fixtures.watches.watches[0] } },
    [`PUT ${path}`]: { body: { watch: hidden } },
    [`DELETE ${path}`]: { body: fixtures.watchBike },
    ...routes,
  });
  renderApp(`/watch/${bike.id}`);
  return calls;
}

const toast = () => document.querySelector('.toast-region') as HTMLElement;
const sent = (calls: ReturnType<typeof mockFetch>, method: string) => calls.filter((c) => c.method === method && c.path === path);

describe('hiding a listing', () => {
  it('hides it at once, and Undo brings it back', async () => {
    serve(['watches', 'watches_hide']);
    const calls = open();
    const row = await screen.findByTestId(`offer-${offer.id}`);
    await userEvent.click(within(row).getByRole('button', { name: `Masquer « ${offer.title} » de cette veille` }));
    await waitFor(() => expect(sent(calls, 'PUT')).toHaveLength(1));
    expect(await screen.findByTestId('hidden-listings')).toHaveTextContent('Annonces masquées (1)');
    await waitFor(() => expect(toast()).toHaveTextContent('Annonce masquée'));
    await userEvent.click(within(toast()).getByRole('button', { name: 'Annuler' }));
    await waitFor(() => expect(sent(calls, 'DELETE')).toHaveLength(1));
  });

  it('lists the hidden listings at the bottom, each one can come back', async () => {
    serve(['watches', 'watches_hide']);
    const detail = { watch: withHidden(clone(bike), offer, true) };
    const calls = open({ [`GET /hub/v1/watches/${bike.id}`]: { body: detail } });
    const hidden = await screen.findByTestId('hidden-listings');
    await userEvent.click(within(hidden).getByText('Annonces masquées (1)'));
    await userEvent.click(within(hidden).getByRole('button', { name: `Réafficher « ${offer.title} »` }));
    await waitFor(() => expect(sent(calls, 'DELETE')).toHaveLength(1));
  });

  it('offers no Hide on a server without watches_hide', async () => {
    serve(['watches']);
    open();
    const row = await screen.findByTestId(`offer-${offer.id}`);
    expect(within(row).queryByRole('button', { name: /Masquer/ })).toBeNull();
  });
});
