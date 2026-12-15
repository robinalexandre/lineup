import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { SessionAlertDevice } from '../../api/sessionAlerts';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

afterEach(() => {
  vi.unstubAllGlobals();
});

const PHONE: SessionAlertDevice = {
  id: 'd_phone',
  name: 'iPhone d’Alex',
  platform: 'ios',
  machine: null,
  is_me: false,
  needs_you: true,
  done: true,
  failed: true,
  only_away: false,
  skip_viewed: true,
};

function open(features: string[], routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/about': { body: { assistant_name: 'Sam', languages: ['fr'], features } },
    ...routes,
  });
  renderApp('/settings');
  return calls;
}

function hubKeeping(start: SessionAlertDevice[]): MockRoutes {
  let devices = start;
  return {
    'GET /hub/v1/sessions/alerts': () => ({ body: { devices } }),
    'PUT /hub/v1/sessions/alerts/d_phone': (init) => {
      devices = devices.map((device) => ({ ...device, ...(JSON.parse(String(init.body)) as Partial<SessionAlertDevice>) }));
      return { body: { device: devices[0] } };
    },
  };
}

describe('Réglages › Notifications des sessions', () => {
  it('shows each device with its five switches', async () => {
    open(['devices', 'settings', 'sessions_alerts'], hubKeeping([PHONE]));
    const section = await screen.findByRole('region', { name: 'Notifications des sessions' });
    expect(within(section).getByText('iPhone d’Alex')).toBeInTheDocument();
    expect(within(section).getByRole('switch', { name: 'Une session a besoin de toi' })).toBeChecked();
    expect(within(section).getByRole('switch', { name: 'Une session a terminé' })).toBeChecked();
    expect(within(section).getByRole('switch', { name: 'Une session a échoué ou a été arrêtée' })).toBeChecked();
    expect(within(section).getByRole('switch', { name: 'Seulement quand je suis loin de l’ordinateur' })).not.toBeChecked();
    expect(within(section).getByRole('switch', { name: 'Pas pour la session que je regarde' })).toBeChecked();
  });

  it('sets one rule of one device, the others kept', async () => {
    const calls = open(['devices', 'settings', 'sessions_alerts'], hubKeeping([PHONE]));
    const section = await screen.findByRole('region', { name: 'Notifications des sessions' });
    await userEvent.click(within(section).getByRole('switch', { name: 'Seulement quand je suis loin de l’ordinateur' }));
    await waitFor(() => expect(calls.find((call) => call.method === 'PUT')?.body).toEqual({ only_away: true }));
    await waitFor(() =>
      expect(within(section).getByRole('switch', { name: 'Seulement quand je suis loin de l’ordinateur' })).toBeChecked(),
    );
    await userEvent.click(within(section).getByRole('switch', { name: 'Une session a terminé' }));
    await waitFor(() => expect(calls.filter((call) => call.method === 'PUT').at(-1)?.body).toEqual({ done: false }));
  });

  it('says so when no device gets notifications', async () => {
    open(['devices', 'settings', 'sessions_alerts'], hubKeeping([]));
    const section = await screen.findByRole('region', { name: 'Notifications des sessions' });
    expect(within(section).getByText('Aucun appareil ne reçoit encore de notifications.')).toBeInTheDocument();
  });

  it('is hidden on a hub that does not list the feature', async () => {
    const calls = open(['devices', 'settings'], hubKeeping([PHONE]));
    await waitFor(() => expect(calls.some((call) => call.path.includes('/hub/v1/about'))).toBe(true));
    await screen.findByRole('region', { name: 'À toi' }).catch(() => undefined);
    expect(screen.queryByRole('region', { name: 'Notifications des sessions' })).toBeNull();
  });
});
