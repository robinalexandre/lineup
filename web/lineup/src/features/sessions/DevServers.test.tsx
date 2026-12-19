import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readDevServers } from '../../api/devServers';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';
import { SESSION_ID, sessionFixtures } from './testFixtures';

const API = '/hub/v1';

describe('a session’s dev servers, read', () => {
  it('keeps the good servers, opens only a web address and says why one has none', () => {
    const read = readDevServers({
      servers: [
        { port: 3000, process: 'node', bind: 'all', url: 'http://mac.local:3000/', open_blocked: null, stop: null },
        { port: 5173, process: 'vite', bind: 'local', url: null, open_blocked: 'local_only', stop: { state: 'sent', code: null } },
        { port: 8000, bind: 'local', url: 'javascript:alert(1)', open_blocked: 'whatever' },
        { port: 'x' },
        { port: 70000 },
      ],
    });
    expect(read.servers.map((server) => server.port)).toEqual([3000, 5173, 8000]);
    expect(read.servers[0]?.url).toBe('http://mac.local:3000/');
    expect(read.servers[1]?.openBlocked).toBe('local_only');
    expect(read.servers[2]).toMatchObject({ url: null, openBlocked: 'no_address', process: null });
    expect(readDevServers(null).servers).toEqual([]);
  });
});

describe('the strip above a session’s transcript', () => {
  beforeEach(() => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features: ['sessions', 'sessions_dev_servers'] });
  });
  afterEach(() => vi.unstubAllGlobals());

  function open(servers: unknown[]) {
    signIn();
    const calls = mockFetch({
      [`GET ${API}/overview`]: { body: fixtures.overview },
      [`GET ${API}/sessions`]: { body: sessionFixtures.sessions },
      [`GET ${API}/sessions/facets`]: { body: sessionFixtures.facets },
      [`GET ${API}/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
      [`GET ${API}/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
      [`GET ${API}/sessions/${SESSION_ID}/dev-servers`]: { body: { servers } },
      [`POST ${API}/sessions/${SESSION_ID}/dev-servers/3000/stop`]: { status: 202, body: { stop: { id: 's1', state: 'queued', code: null } } },
    });
    return { ...renderApp(`/session/${SESSION_ID}`), calls, user: userEvent.setup() };
  }

  it('offers Open at the computer’s address and Stop after a confirmation', async () => {
    const { user, calls } = open([
      { port: 3000, process: 'node', bind: 'all', url: 'http://mac.local:3000/', open_blocked: null, stop: null },
      { port: 5173, process: 'vite', bind: 'local', url: null, open_blocked: 'no_address', stop: null },
    ]);
    const strip = await screen.findByRole('region', { name: 'Serveurs de dev' });
    const link = within(strip).getByRole('link', { name: 'Ouvrir' });
    expect(link.getAttribute('href')).toBe('http://mac.local:3000/');
    expect(within(strip).getAllByRole('link')).toHaveLength(1);
    expect(within(strip).getByText('Aucune adresse définie sur cet ordinateur')).toBeTruthy();

    await user.click(within(strip).getAllByRole('button', { name: 'Arrêter' })[0]!);
    const dialog = screen.getByRole('alertdialog');
    expect(calls.some((call) => call.method === 'POST')).toBe(false);
    await user.click(within(dialog).getByRole('button', { name: 'Arrêter' }));
    await vi.waitFor(() => expect(calls.find((call) => call.method === 'POST')?.body).toEqual({ confirmed: true }));
  });

  it('shows nothing while the computer reports none', async () => {
    const { calls } = open([]);
    await vi.waitFor(() => expect(calls.some((call) => call.path.endsWith('/dev-servers'))).toBe(true));
    await vi.waitFor(() => expect(screen.queryByRole('region', { name: 'Serveurs de dev' })).toBeNull());
  });
});
