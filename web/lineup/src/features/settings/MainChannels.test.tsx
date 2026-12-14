import { screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { MainChannel, MainChannels } from '../../api/mainChannels';
import { aboutStore } from '../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

afterEach(() => {
  vi.unstubAllGlobals();
});

const ABOUT = ['devices', 'settings', 'followups', 'main_channels'];

function channel(id: string, label: string, extra: Partial<MainChannel> = {}): MainChannel {
  return { id, label, configured: true, main: true, missing: null, ...extra };
}

function answer(channels: MainChannel[]): MainChannels {
  return {
    channels,
    main: channels.filter((c) => c.main).map((c) => c.id),
    default: ['whatsapp', 'lineup'],
    chosen_in_app: false,
    updated_at: null,
    updated_by: null,
  };
}

const THREE = [
  channel('lineup', 'Lineup'),
  channel('whatsapp', 'WhatsApp'),
  channel('telegram', 'Telegram', { configured: false, main: false, missing: 'Il faut TELEGRAM_BOT_TOKEN sur le serveur.' }),
];

function open(routes: MockRoutes, features: string[] = ABOUT) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/about': { body: { assistant_name: 'Sam', languages: ['fr'], features } },
    ...routes,
  });
  renderApp('/settings');
  return calls;
}

/** A hub that keeps what the app chose. */
function hubKeeping(start: MainChannel[]): MockRoutes {
  let channels = start;
  return {
    'GET /hub/v1/main-channels': () => ({ body: answer(channels) }),
    'PUT /hub/v1/main-channels': (init) => {
      const { main } = JSON.parse(String(init.body)) as { main: string[] };
      channels = channels.map((c) => ({ ...c, main: main.includes(c.id) }));
      return { body: answer(channels) };
    },
  };
}

describe('Réglages › Discussion principale', () => {
  it('lists the configured chats as switches and the others greyed', async () => {
    open(hubKeeping(THREE));
    expect(await screen.findByRole('heading', { name: 'Discussion principale' })).toBeInTheDocument();
    expect(screen.getByRole('switch', { name: 'Lineup' })).toBeChecked();
    expect(screen.getByRole('switch', { name: 'WhatsApp' })).toBeChecked();
    expect(screen.getByText('Sam t’écrit et te pose ses questions ici. La première réponse compte.')).toBeInTheDocument();
    // Telegram is not set up: no switch, what it needs instead.
    expect(screen.queryByRole('switch', { name: 'Telegram' })).toBeNull();
    expect(screen.getByText('Telegram')).toBeInTheDocument();
    expect(screen.getByText('Pas configuré')).toBeInTheDocument();
    expect(screen.getByText('Il faut TELEGRAM_BOT_TOKEN sur le serveur.')).toBeInTheDocument();
  });

  it('turns one off, and keeps the last one on with its reason', async () => {
    const calls = open(hubKeeping(THREE));
    const whatsapp = await screen.findByRole('switch', { name: 'WhatsApp' });
    await userEvent.click(whatsapp);
    await waitFor(() => expect(calls.find((c) => c.method === 'PUT')?.body).toEqual({ main: ['lineup'] }));
    expect(screen.getByRole('switch', { name: 'WhatsApp' })).not.toBeChecked();
    const lineup = screen.getByRole('switch', { name: 'Lineup' });
    expect(lineup).toBeChecked();
    expect(lineup).toBeDisabled();
    expect(lineup).toHaveAccessibleDescription('Il en faut au moins une.');

    // Both on again: either can be turned off.
    await userEvent.click(screen.getByRole('switch', { name: 'WhatsApp' }));
    await waitFor(() => expect(screen.getByRole('switch', { name: 'Lineup' })).toBeEnabled());
    expect(calls.filter((c) => c.method === 'PUT').at(-1)?.body).toEqual({ main: ['lineup', 'whatsapp'] });
    expect(screen.queryByText('Il en faut au moins une.')).toBeNull();
  });

  it('puts the switch back and says why when the hub refuses', async () => {
    open({
      'GET /hub/v1/main-channels': { body: answer(THREE) },
      'PUT /hub/v1/main-channels': { status: 422, body: { detail: 'Not configured: whatsapp.', code: 'invalid', field: 'main' } },
    });
    await userEvent.click(await screen.findByRole('switch', { name: 'WhatsApp' }));
    expect(await screen.findByText(/Le hub a refusé ce choix/)).toBeInTheDocument();
    await waitFor(() => expect(screen.getByRole('switch', { name: 'WhatsApp' })).toBeChecked());
  });

  it('is hidden with a single chat configured', async () => {
    const calls = open({
      'GET /hub/v1/main-channels': {
        body: answer([channel('lineup', 'Lineup'), channel('telegram', 'Telegram', { configured: false, main: false })]),
      },
    });
    await waitFor(() => expect(calls.some((c) => c.path.startsWith('/hub/v1/main-channels'))).toBe(true));
    expect(await screen.findByRole('heading', { name: 'Réglages' })).toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: 'Discussion principale' })).toBeNull();
  });

  it('is hidden, and never asked for, when the hub does not offer it', async () => {
    // What the last /about said, kept on this device.
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['devices', 'settings'] });
    const calls = open(hubKeeping(THREE), ['devices', 'settings']);
    expect(await screen.findByRole('heading', { name: 'Réglages' })).toBeInTheDocument();
    await waitFor(() => expect(calls.some((c) => c.path === '/hub/v1/about')).toBe(true));
    expect(screen.queryByRole('heading', { name: 'Discussion principale' })).toBeNull();
    expect(calls.some((c) => c.path.startsWith('/hub/v1/main-channels'))).toBe(false);
  });

  it('is hidden on an older hub that answers 404', async () => {
    const calls = open({}, ABOUT);
    await waitFor(() => expect(calls.some((c) => c.path.startsWith('/hub/v1/main-channels'))).toBe(true));
    expect(screen.queryByRole('heading', { name: 'Discussion principale' })).toBeNull();
  });

  it('says when WhatsApp needs the user, and nothing for a state it does not know', async () => {
    const since = '2026-12-14T09:00:00Z';
    open(
      hubKeeping([
        channel('lineup', 'Lineup'),
        channel('whatsapp', 'WhatsApp', { problem: { state: 'relink', since, status: 'SCAN_QR_CODE', restarts: 0 } }),
        channel('telegram', 'Telegram', { problem: { state: 'later', since } }),
      ]),
    );
    expect(await screen.findByRole('switch', { name: 'WhatsApp' })).toBeChecked();
    const lines = [...document.querySelectorAll('.main-channel__problem')].map((line) => line.textContent);
    expect(lines).toEqual(['WhatsApp demande son QR code : relie le téléphone à nouveau (WhatsApp › Appareils connectés).']);
  });

  it('shows a chat a later hub adds, with its own label', async () => {
    open(hubKeeping([channel('lineup', 'Lineup'), channel('signal', 'Signal', { main: false })]));
    expect(await screen.findByRole('switch', { name: 'Signal' })).not.toBeChecked();
  });

  it('speaks English, and asks the hub for its labels in English', async () => {
    inEnglish();
    const calls = open(hubKeeping(THREE));
    expect(await screen.findByRole('heading', { name: 'Main chat' })).toBeInTheDocument();
    expect(screen.getByText('Not set up')).toBeInTheDocument();
    await userEvent.click(screen.getByRole('switch', { name: 'WhatsApp' }));
    expect(await screen.findByText('At least one is needed.')).toBeInTheDocument();
    const section = screen.getByRole('heading', { name: 'Main chat' }).closest('section') ?? document.body;
    expect(frenchLeft(section, dataStrings(answer(THREE)))).toEqual([]);
    expect(calls.find((c) => c.path.startsWith('/hub/v1/main-channels'))?.path).toContain('lang=en');
  });
});
