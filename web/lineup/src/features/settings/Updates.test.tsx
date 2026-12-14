import { screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { Updates } from '../../api/updates';
import { aboutStore } from '../../shared/assistant';
import { inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

afterEach(() => {
  vi.unstubAllGlobals();
  aboutStore.clear();
});

const FEATURES = ['devices', 'settings', 'main_channels'];

function updates(extra: Partial<Updates> = {}): Updates {
  return {
    mode: 'ask',
    default_mode: 'ask',
    current: '1.3.0',
    latest: { version: '1.4.0', published_at: '2026-12-15T10:00:00Z', notes: ['Ton serveur se met à jour.', 'Des réglages plus clairs.'] },
    installable: true,
    installing: false,
    status: null,
    checked_at: '2026-12-15T11:00:00Z',
    ...extra,
  };
}

/** `level` null: a server of 1.3.0 or before, which says none. */
function open(routes: MockRoutes, level: number | null = 2) {
  signIn();
  const about = { assistant_name: 'Sam', languages: ['fr'], features: FEATURES, ...(level === null ? {} : { api_level: level }) };
  aboutStore.set(about);
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/about': { body: about },
    ...routes,
  });
  renderApp('/settings');
  return calls;
}

describe('Réglages › Mises à jour', () => {
  it('shows the mode, the version and what is new, and installs it', async () => {
    let state = updates();
    const calls = open({
      'GET /hub/v1/updates': () => ({ body: state }),
      'POST /hub/v1/updates/install': () => {
        state = updates({ installing: true });
        return { status: 202, body: state };
      },
    });
    expect(await screen.findByRole('heading', { name: 'Mises à jour' })).toBeInTheDocument();
    expect(screen.getByRole('combobox', { name: 'Nouvelle version' })).toHaveValue('ask');
    expect(screen.getByText('Ton serveur se met à jour.')).toBeInTheDocument();
    await userEvent.click(screen.getByRole('button', { name: 'Installer' }));
    await waitFor(() => expect(calls.find((c) => c.method === 'POST')?.body).toEqual({ version: '1.4.0' }));
    expect(await screen.findByRole('button', { name: 'Installation en cours…' })).toBeDisabled();
  });

  it('saves the mode chosen', async () => {
    const calls = open({
      'GET /hub/v1/updates': { body: updates() },
      'PUT /hub/v1/updates': (init) => ({ body: updates({ mode: (JSON.parse(String(init.body)) as { mode: string }).mode }) }),
    });
    await userEvent.selectOptions(await screen.findByRole('combobox', { name: 'Nouvelle version' }), 'never');
    await waitFor(() => expect(calls.find((c) => c.method === 'PUT')?.body).toEqual({ mode: 'never' }));
    expect(screen.getByRole('combobox', { name: 'Nouvelle version' })).toHaveValue('never');
  });

  it('says a server updated by hand, and how the last update went', async () => {
    open({
      'GET /hub/v1/updates': {
        body: updates({
          installable: false,
          status: { state: 'rolled_back', version: '1.4.0', from: '1.3.0', reason: 'unhealthy', at: 't' },
        }),
      },
    });
    expect(await screen.findByText('Ce serveur se met à jour à la main.')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Installer' })).toBeNull();
    expect(screen.getByText(/est revenu à la version d’avant/)).toBeInTheDocument();
    expect(screen.getByText(/La nouvelle version n’a pas répondu à temps\./)).toBeInTheDocument();
  });

  it('while the daily limit holds, says why and when Install works again', async () => {
    const retry = new Date(Date.now() + 2 * 3600 * 1000);
    retry.setSeconds(0, 0);
    const retryAt = retry.toISOString().replace(/\.\d{3}Z$/, 'Z');
    const calls = open({
      'GET /hub/v1/updates': {
        body: updates({
          retry_at: retryAt,
          status: { state: 'failed', version: '1.4.0', from: '1.3.0', reason: 'daily_limit', retry_at: retryAt, at: 't' },
        }),
      },
    });
    // French times keep their parts together with no-break spaces: "11 h 20".
    const time = `${retry.getHours()}\\sh${retry.getMinutes() ? `\\s${String(retry.getMinutes()).padStart(2, '0')}` : ''}`;
    const button = await screen.findByRole('button', { name: new RegExp(`^Possible .+ à ${time}$`) });
    expect(button).toBeDisabled();
    expect(screen.getByText(new RegExp(`Trois mises à jour ont déjà échoué ces dernières 24 heures\\. Tu pourras réessayer .+ à ${time}\\.`))).toBeInTheDocument();
    expect(calls.some((c) => c.method === 'POST')).toBe(false);
  });

  it('says only that it failed when an older server gives no reason, and installs again', async () => {
    open({
      'GET /hub/v1/updates': {
        body: updates({ status: { state: 'failed', version: '1.4.0', from: '1.3.0', reason: null, at: 't' } }),
      },
    });
    expect(await screen.findByText('La mise à jour vers la 1.4.0 n’a pas pu se faire. Rien n’a changé.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Installer' })).toBeEnabled();
  });

  it('says the daily limit when the server refuses the install', async () => {
    open({
      'GET /hub/v1/updates': { body: updates() },
      'POST /hub/v1/updates/install': { status: 409, body: { code: 'daily_limit', message: 'x' } },
    });
    await userEvent.click(await screen.findByRole('button', { name: 'Installer' }));
    expect(await screen.findByText(/réessaie plus tard/)).toBeInTheDocument();
  });

  it('is hidden, and never asked for, on a server below API level 2', async () => {
    const calls = open({ 'GET /hub/v1/updates': { body: updates() } }, null);
    expect(await screen.findByRole('heading', { name: 'Réglages' })).toBeInTheDocument();
    await waitFor(() => expect(calls.some((c) => c.path === '/hub/v1/about')).toBe(true));
    expect(screen.queryByRole('heading', { name: 'Mises à jour' })).toBeNull();
    expect(calls.some((c) => c.path.startsWith('/hub/v1/updates'))).toBe(false);
  });

  it('is hidden when the hub answers 404', async () => {
    const calls = open({});
    await waitFor(() => expect(calls.some((c) => c.path.startsWith('/hub/v1/updates'))).toBe(true));
    expect(screen.queryByRole('heading', { name: 'Mises à jour' })).toBeNull();
  });

  it('keeps a mode a later hub adds out of the way', async () => {
    open({ 'GET /hub/v1/updates': { body: updates({ mode: 'weekly' }) } });
    expect(await screen.findByRole('combobox', { name: 'Nouvelle version' })).toHaveValue('ask');
  });

  it('speaks English', async () => {
    inEnglish();
    open({ 'GET /hub/v1/updates': { body: updates({ latest: null }) } });
    expect(await screen.findByRole('heading', { name: 'Updates' })).toBeInTheDocument();
    expect(screen.getByText('The server is up to date.')).toBeInTheDocument();
    expect(screen.getByRole('option', { name: 'Ask each time' })).toBeInTheDocument();
  });
});
