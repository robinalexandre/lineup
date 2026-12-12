import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { tokenStore } from '../../auth/tokenStore';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';
import { b64url, decoded, fakeWebAuthn, notAllowed, type FakeWebAuthn } from '../../test/webauthn';
import { defaultMachine, detectPlatform, normalizeCode, parsePairingInput } from './pairingInput';

const WINDOWS_EDGE =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36 Edg/142.0.0.0';

beforeEach(() => {
  vi.spyOn(navigator, 'userAgent', 'get').mockReturnValue(WINDOWS_EDGE);
});

afterEach(() => {
  vi.unstubAllGlobals();
});

describe('pairing input', () => {
  it('normalizes a typed code', () => {
    expect(normalizeCode(' abcd-efgh 23 ')).toBe('ABCDEFGH23');
  });

  it('reads a code, a hub://pair link or its web twin', () => {
    expect(parsePairingInput('abcde-12345')).toEqual({ code: 'ABCDE12345', host: null });
    expect(parsePairingInput('hub://pair?host=assistant-agent.cloud&code=abcde12345')).toEqual({
      code: 'ABCDE12345',
      host: 'assistant-agent.cloud',
    });
    expect(parsePairingInput('https://assistant-agent.cloud/lineup/pair?host=assistant-agent.cloud&code=ABCDE12345')).toEqual({
      code: 'ABCDE12345',
      host: 'assistant-agent.cloud',
    });
    expect(parsePairingInput('hello?')).toEqual({ error: 'invalid' });
    expect(parsePairingInput('hub://pair?host=x')).toEqual({ error: 'invalid' });
  });

  it('knows the platform and the sync name of the computer', () => {
    expect(detectPlatform({ userAgent: WINDOWS_EDGE })).toBe('windows');
    expect(detectPlatform({ userAgent: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)' })).toBe('macos');
    expect(detectPlatform({ userAgent: 'Mozilla/5.0 (X11; Linux x86_64)' })).toBe('linux');
    expect(defaultMachine('windows')).toBe('windows');
    expect(defaultMachine('macos')).toBe('mac');
    expect(defaultMachine('linux')).toBeNull();
  });
});

describe('PairingScreen', () => {
  it('sends an unpaired browser to pairing, pairs it with its default name, then opens Aujourd’hui', async () => {
    const calls = mockFetch({
      'POST /hub/v1/devices/pair': { status: 201, body: fixtures.devicePair },
      'GET /hub/v1/overview': { body: fixtures.overview, headers: { ETag: 'W/"1"' } },
    });
    renderApp('/today');

    expect(await screen.findByRole('heading', { name: 'Appairer cet appareil' })).toBeInTheDocument();
    expect(screen.getByLabelText('Nom de cet appareil')).toHaveValue('Navigateur');
    expect(screen.getByLabelText('Cet ordinateur est')).toHaveValue('windows');

    await userEvent.type(screen.getByLabelText('Code d’appairage'), 'abcde-12345');
    await userEvent.click(screen.getByRole('button', { name: 'Appairer' }));

    expect(await screen.findByRole('heading', { level: 1, name: '13 choses t’attendent.' })).toBeInTheDocument();
    const pair = calls.find((call) => call.path === '/hub/v1/devices/pair')!;
    expect(pair.method).toBe('POST');
    expect(pair.headers.has('Authorization')).toBe(false);
    expect(pair.body).toEqual({
      code: 'ABCDE12345',
      name: 'Navigateur',
      platform: 'windows',
      machine: 'windows',
      app_version: `web ${__APP_VERSION__}`,
      client: 'web',
    });
    expect(tokenStore.token()).toBe(fixtures.devicePair.token);
    // The test hub lists every feature, "Needs you" and the terminal sessions' live state
    // included (docs/hub-api.md §5.1).
    const overview = calls.find((call) => call.path === '/hub/v1/overview?space=all&needs_you=1&live=1')!;
    expect(overview.headers.get('Authorization')).toBe(`Bearer ${fixtures.devicePair.token}`);
  });

  describe('the passkey right after pairing', () => {
    let webauthn: FakeWebAuthn;
    beforeEach(() => {
      webauthn = fakeWebAuthn();
    });
    afterEach(() => webauthn.restore());

    const status = (extra: Record<string, unknown> = {}) => ({
      client: 'web',
      trusted: true,
      available: true,
      reason: null,
      rp_id: 'lineup.example.com',
      enroll_until: '2026-11-26T09:10:00Z',
      passkeys: [],
      step_up: false,
      ...extra,
    });

    const pairNow = async () => {
      renderApp('/today');
      await userEvent.type(await screen.findByLabelText('Code d’appairage'), 'abcde-12345');
      await userEvent.click(screen.getByRole('button', { name: 'Appairer' }));
    };

    it('makes this browser’s passkey with the hub’s options, then opens Aujourd’hui', async () => {
      const calls = mockFetch({
        'POST /hub/v1/devices/pair': { status: 201, body: fixtures.devicePair },
        'GET /hub/v1/passkeys/me': { body: status() },
        'POST /hub/v1/passkeys/registration-options': {
          body: {
            options: {
              rp: { id: 'lineup.example.com', name: 'Lineup · Sam' },
              user: { id: b64url('user-handle'), name: 'Navigateur', displayName: 'Navigateur' },
              challenge: b64url('challenge-1'),
              pubKeyCredParams: [{ type: 'public-key', alg: -7 }],
              timeout: 60000,
              excludeCredentials: [{ id: b64url('old'), type: 'public-key' }],
              authenticatorSelection: { residentKey: 'preferred', userVerification: 'required' },
              attestation: 'none',
            },
          },
        },
        'POST /hub/v1/passkeys': { status: 201, body: { passkey: { id: 'pk_1' } } },
        'GET /hub/v1/overview': { body: fixtures.overview },
      });
      await pairNow();

      const step = await screen.findByTestId('passkey-step');
      expect(within(step).getByRole('heading', { name: 'Une clé d’accès pour tes positions' })).toBeInTheDocument();
      expect(step.textContent).toContain('Sans clé d’accès, l’historique des positions reste dans l’app.');
      await userEvent.click(within(step).getByRole('button', { name: 'Créer une clé d’accès' }));

      expect(await within(step).findByText(/^Clé d’accès créée/)).toBeInTheDocument();
      const options = webauthn.create.mock.calls[0]![0].publicKey;
      expect(decoded(options.challenge)).toBe('challenge-1');
      expect(decoded(options.user.id)).toBe('user-handle');
      expect(decoded(options.excludeCredentials[0].id)).toBe('old');
      expect(options.authenticatorSelection.userVerification).toBe('required');
      const sent = calls.find((call) => call.method === 'POST' && call.path === '/hub/v1/passkeys')!;
      expect(sent.headers.get('Authorization')).toBe(`Bearer ${fixtures.devicePair.token}`);
      expect(sent.body).toEqual({
        credential: {
          id: b64url('credential-1'),
          rawId: b64url('credential-1'),
          type: 'public-key',
          authenticatorAttachment: 'platform',
          response: {
            clientDataJSON: b64url('{"type":"webauthn.create"}'),
            attestationObject: b64url('attestation'),
            transports: ['internal', 'hybrid'],
          },
          clientExtensionResults: {},
        },
      });

      await userEvent.click(within(step).getByRole('button', { name: 'Continuer' }));
      expect(await screen.findByRole('heading', { level: 1, name: '13 choses t’attendent.' })).toBeInTheDocument();
    });

    it('goes on without a passkey, and the hub closes the window at once', async () => {
      const calls = mockFetch({
        'POST /hub/v1/devices/pair': { status: 201, body: fixtures.devicePair },
        'GET /hub/v1/passkeys/me': { body: status() },
        'DELETE /hub/v1/passkeys/enrollment': { status: 204 },
        'GET /hub/v1/overview': { body: fixtures.overview },
      });
      await pairNow();
      await userEvent.click(await screen.findByRole('button', { name: 'Plus tard' }));
      expect(await screen.findByRole('heading', { level: 1, name: '13 choses t’attendent.' })).toBeInTheDocument();
      expect(calls.some((call) => call.method === 'DELETE' && call.path === '/hub/v1/passkeys/enrollment')).toBe(true);
      expect(webauthn.create).not.toHaveBeenCalled();
    });

    it('says the passkey was not made when the browser’s sheet is closed', async () => {
      webauthn.create.mockRejectedValueOnce(notAllowed());
      const calls = mockFetch({
        'POST /hub/v1/devices/pair': { status: 201, body: fixtures.devicePair },
        'GET /hub/v1/passkeys/me': { body: status() },
        'POST /hub/v1/passkeys/registration-options': {
          body: { options: { challenge: b64url('c'), user: { id: b64url('u'), name: 'n', displayName: 'n' }, rp: { id: 'x', name: 'x' } } },
        },
      });
      await pairNow();
      await userEvent.click(await screen.findByRole('button', { name: 'Créer une clé d’accès' }));
      expect(await screen.findByRole('alert')).toHaveTextContent('La clé d’accès n’a pas été créée. Réessaie, ou continue sans.');
      expect(calls.some((call) => call.path === '/hub/v1/passkeys')).toBe(false);
    });

    it('skips the step where no passkey can be made: a hub reached by an IP address', async () => {
      mockFetch({
        'POST /hub/v1/devices/pair': { status: 201, body: fixtures.devicePair },
        'GET /hub/v1/passkeys/me': { body: status({ available: false, reason: 'needs_domain', rp_id: null }) },
        'GET /hub/v1/overview': { body: fixtures.overview },
      });
      await pairNow();
      expect(await screen.findByRole('heading', { level: 1, name: '13 choses t’attendent.' })).toBeInTheDocument();
      expect(screen.queryByTestId('passkey-step')).toBeNull();
    });
  });

  it('says when a code expired or was already used', async () => {
    mockFetch({ 'POST /hub/v1/devices/pair': { status: 404, body: { detail: 'Unknown code.', code: 'not_found' } } });
    renderApp('/pair');
    await userEvent.type(await screen.findByLabelText('Code d’appairage'), 'ABCDE12345');
    await userEvent.click(screen.getByRole('button', { name: 'Appairer' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Ce code a expiré ou a déjà servi. Demande-en un nouveau.');
    expect(tokenStore.token()).toBeNull();
  });

  it('fills the code in from a pairing link, and refuses one for another server', async () => {
    const calls = mockFetch({});
    renderApp('/pair?host=other.example&code=ABCDE12345');
    const field = await screen.findByLabelText('Code d’appairage');
    expect(field).toHaveValue('ABCDE12345');
    await userEvent.click(screen.getByRole('button', { name: 'Appairer' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Ce lien vise un autre serveur (other.example).');
    expect(calls).toHaveLength(0);
  });

  it('goes back to pairing when the server answers 401, and forgets the token', async () => {
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { status: 401, body: fixtures.errorUnauthorized } });
    renderApp('/today');
    expect(await screen.findByText('Cet appareil n’est plus appairé.')).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: 'Appairer cet appareil' })).toBeInTheDocument();
    expect(tokenStore.token()).toBeNull();
  });

  it('signs out from Réglages: the server forgets the device, the browser its token', async () => {
    signIn();
    vi.spyOn(window, 'confirm').mockReturnValue(true);
    const calls = mockFetch({
      'GET /hub/v1/overview': { body: fixtures.overview },
      'DELETE /hub/v1/devices/d_162d8f3f': { status: 204 },
    });
    renderApp('/settings');
    await userEvent.click(await screen.findByRole('button', { name: 'Déconnecter' }));
    expect(await screen.findByRole('heading', { name: 'Appairer cet appareil' })).toBeInTheDocument();
    expect(screen.getByText('Déconnecté. Appaire à nouveau ce navigateur avec un nouveau code.')).toBeInTheDocument();
    await waitFor(() => expect(calls.some((call) => call.method === 'DELETE')).toBe(true));
    expect(tokenStore.token()).toBeNull();
  });
});
