import { fireEvent, screen, waitFor, within } from '@testing-library/react';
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

  it('sets the limits within what the server allows, and goes back to its defaults', async () => {
    const limited = (calls: number, at = '05:00') =>
      notes({
        limits: {
          calls: { value: calls, default: 10, min: 2, max: 12 },
          days_back: { value: 7, default: 7, min: 1, max: 30 },
          at: { value: at, default: '05:00', min: '00:00', max: '23:59' },
        },
        running: false,
      });
    const calls = mockFetch({ ...routes({ body: limited(10) }), 'PUT /hub/v1/kb/session-notes': { body: limited(12, '06:30') } });
    const puts = () => calls.filter((call) => call.method === 'PUT').map((call) => call.body);
    renderApp('/note');
    const user = userEvent.setup();
    const picker = await screen.findByRole('combobox', { name: 'Appels au modèle par passage' });
    expect(within(picker).getAllByRole('option').map((option) => option.textContent)).toEqual(['2', '3', '4', '5', '6', '7', '8', '9', '10', '11', '12']);
    expect(screen.getByText(/consomment plus de ton forfait ou de ta clé API/)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Revenir aux valeurs par défaut' })).toBeNull();
    await user.selectOptions(picker, '12');
    await waitFor(() => expect(screen.getByLabelText('Heure')).toHaveValue('06:30'));
    const hour = screen.getByLabelText('Heure');
    fireEvent.change(hour, { target: { value: '07:00' } });
    expect(puts()).toHaveLength(1);
    fireEvent.blur(hour);
    await waitFor(() => expect(puts()).toHaveLength(2));
    await user.click(screen.getByRole('button', { name: 'Revenir aux valeurs par défaut' }));
    await waitFor(() => expect(puts()).toHaveLength(3));
    expect(puts()).toEqual([{ limits: { calls: 12 } }, { limits: { at: '07:00' } }, { limits: { at: null, calls: null, days_back: null } }]);
  });

  it('asks for a run now, one at a time', async () => {
    const calls = mockFetch({
      ...routes({ body: notes({ running: false }) }),
      'POST /hub/v1/kb/session-notes/run': { status: 202, body: notes({ running: true }) },
    });
    renderApp('/note');
    await userEvent.setup().click(await screen.findByRole('button', { name: 'Lire maintenant' }));
    expect(await screen.findByRole('button', { name: 'Lecture en cours…' })).toBeDisabled();
    expect(calls.filter((call) => call.method === 'POST' && call.path.endsWith('/run'))).toHaveLength(1);
  });

  it('offers Pro sessions with none left out, and nothing an older server lacks', async () => {
    const calls = mockFetch({
      ...routes({ body: notes({ professional: { include: false, left_out: 0 } }) }),
      'PUT /hub/v1/kb/session-notes': { body: notes({ professional: { include: true, left_out: 0 } }) },
    });
    renderApp('/note');
    const pro = await screen.findByRole('switch', { name: 'Lire aussi les sessions Pro' });
    expect(screen.queryByText('Limites')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Lire maintenant' })).toBeNull();
    await userEvent.setup().click(pro);
    await waitFor(() => expect(screen.getByRole('switch', { name: 'Lire aussi les sessions Pro' })).toBeChecked());
    expect(screen.getByText(/^Ton modèle d’arrière-plan les lit/)).toBeInTheDocument();
    expect(calls.find((call) => call.method === 'PUT')?.body).toEqual({ professional: true });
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
