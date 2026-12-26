import { screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it } from 'vitest';
import type { SessionNotes } from '../../api/kb';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { graphFixture, mockCanvas } from './testing';

const TITLE = 'Notes de tes sessions de code';

function notes(changes: Partial<SessionNotes> = {}): SessionNotes {
  return {
    state: 'on',
    at: '05:00',
    last_day: '2026-12-09',
    error: null,
    days: [
      { day: '2026-12-09', sessions: 4, created: 2, completed: 1 },
      { day: '2026-12-08', sessions: 1, created: 1, completed: 0 },
    ],
    professional: { include: false, left_out: 2 },
    computers: [{ machine: 'mac', writer: 'computer', choice: 'auto' }],
    ...changes,
  };
}

function routes(answer: MockRoutes[string]): MockRoutes {
  return {
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/kb/graph': { body: graphFixture() },
    'GET /hub/v1/kb/session-notes': answer,
  };
}

describe('Notes from the coding sessions', () => {
  beforeEach(() => {
    signIn();
    mockCanvas();
  });

  it('says where they stand, and hands a computer to the server', async () => {
    const after = notes({ computers: [{ machine: 'mac', writer: 'server', choice: 'server' }] });
    const calls = mockFetch({ ...routes({ body: notes() }), 'PUT /hub/v1/kb/session-notes': { body: after } });
    renderApp('/note');
    expect(await screen.findByRole('heading', { name: TITLE })).toBeInTheDocument();
    expect(screen.getByText(/Dernier jour lu : 9 décembre 2026 · 3 fiches créées, 1 complétée/)).toBeInTheDocument();
    const choice = screen.getByRole('combobox', { name: 'mac' });
    expect(screen.getByRole('option', { name: 'Automatique (l’ordinateur)' })).toBeInTheDocument();
    await userEvent.setup().selectOptions(choice, 'server');
    await waitFor(() => expect(screen.getByRole('combobox', { name: 'mac' })).toHaveValue('server'));
    const put = calls.find((call) => call.method === 'PUT' && call.path === '/hub/v1/kb/session-notes');
    expect(put?.body).toEqual({ computers: { mac: 'server' } });
  });

  it('tells an error, and that Pro sessions are left out', async () => {
    mockFetch(routes({ body: notes({ error: 'signed out' }) }));
    renderApp('/note');
    expect(await screen.findByText(/n’a pas abouti : signed out/)).toBeInTheDocument();
    expect(screen.getByRole('switch', { name: 'Lire aussi les sessions Pro' })).not.toBeChecked();
    expect(screen.getByText(/2 sessions Pro laissées de côté/)).toBeInTheDocument();
  });

  it('recommends writing them on the computer when no session arrives', async () => {
    mockFetch(routes({ body: notes({ state: 'no_sessions', computers: [], days: [], last_day: null }) }));
    renderApp('/note');
    const link = await screen.findByRole('link', { name: 'Écrire les fiches sur l’ordinateur' });
    expect(link).toHaveAttribute('href', expect.stringContaining('skills/kb'));
    expect(screen.queryByRole('combobox', { name: 'mac' })).toBeNull();
  });

  it('shows nothing on a server without the route', async () => {
    mockFetch(routes({ status: 404, body: { code: 'not_found', detail: 'No.' } }));
    renderApp('/note');
    await screen.findByRole('application');
    expect(screen.queryByRole('heading', { name: TITLE })).toBeNull();
  });
});
