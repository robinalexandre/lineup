import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { FeatureList, FeatureState } from '../../api/features';
import { readEnrollment } from '../../api/paymentsSetup';
import { forgetStepUp } from '../../auth/passkey';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import features from '../../test/responses/features.json';
import { b64url, fakeWebAuthn, notAllowed, type FakeWebAuthn } from '../../test/webauthn';

afterEach(() => {
  vi.unstubAllGlobals();
});

const ABOUT = { assistant_name: 'Sam', languages: ['fr'], features: ['devices', 'settings'], api_level: 7 };
const SETUP = '/hub/v1/features/payments/setup';
const SECRET = 'JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP';
const URI = `otpauth://totp/Lineup:Sam?secret=${SECRET}&issuer=Lineup&digits=6`;
const QR = Array.from({ length: 21 }, (_, y) => Array.from({ length: 21 }, (_, x) => ((x + y) % 2 ? '0' : '1')).join(''));
const ENROLLMENT = { enrollment: { uri: URI, secret: SECRET, qr: QR, expires_at: '2027-01-02T10:10:00Z' } };

const list = features as unknown as FeatureList;
const telegram = list.features.find((f) => f.name === 'telegram') as FeatureState;
const payments: FeatureState = {
  ...telegram,
  name: 'payments',
  label: 'Paiements',
  setting: 'PAYMENTS_ENABLED',
  configure: { what: 'Le navigateur distant, une clé et ton code.', configured: false, available: true, test: false, applies: 'restart' },
};
const withPayments = (feature: FeatureState = payments): FeatureList => ({
  ...list,
  features: [...list.features.filter((f) => f.name !== 'payments'), feature],
  restart: { available: true, needed: false },
});

const state = (over: Record<string, boolean> = {}) => ({
  setup: { available: true, browser_set: true, key_set: false, code_set: false, running: false, restart_available: true, ...over },
});

function open(routes: MockRoutes, path = '/settings/payments/setup') {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/about': { body: ABOUT },
    'GET /hub/v1/features': { body: withPayments() },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

const step = (name: string) => screen.findByTestId(`payments-setup-${name}`);

describe('payments, set up step by step', () => {
  it('opens from the guide of the Configure sheet', async () => {
    open(
      {
        'GET /hub/v1/features/payments/settings': {
          body: {
            settings: {
              name: 'payments', what: '', configured: false, available: true, test: false, applies: 'restart', one_of: [],
              fields: [{ key: 'PAYMENTS_SETUP', kind: 'guide', label: 'Configurer pas à pas', help: null, required: false, from: null, target: 'payments_setup' }],
            },
          },
        },
        [`GET ${SETUP}`]: { body: state() },
      },
      '/settings/features',
    );
    await userEvent.click(await screen.findByRole('button', { name: /Où lui parler/ }));
    await userEvent.click(await screen.findByRole('button', { name: 'Configurer Paiements' }));
    const guide = await within(await screen.findByRole('dialog', { name: 'Paiements' })).findByTestId('setting-PAYMENTS_SETUP');
    await userEvent.click(within(guide).getByRole('button', { name: 'Commencer' }));
    expect(await screen.findByRole('heading', { level: 1, name: 'Configurer les paiements' })).toBeInTheDocument();
  });

  it('makes the key only when asked', async () => {
    const { calls } = open({ [`GET ${SETUP}`]: { body: state() }, [`POST ${SETUP}/key`]: { body: state({ key_set: true }) } });
    const key = await step('key');
    expect(calls.some((c) => c.method === 'POST')).toBe(false);
    await userEvent.click(within(key).getByRole('button', { name: 'Créer la clé' }));
    expect(await within(key).findByText('La clé est créée.')).toBeInTheDocument();
    expect(within(key).queryByRole('button')).toBeNull();
  });

  it('shows a code to scan, opens it on this device, and keeps it once the first code is right', async () => {
    let right = false;
    const { calls } = open({
      [`GET ${SETUP}`]: { body: state({ key_set: true }) },
      [`POST ${SETUP}/code`]: { body: ENROLLMENT },
      [`PUT ${SETUP}/code`]: () => (right ? { body: state({ key_set: true, code_set: true }) } : { status: 403, body: { code: 'proof_refused', detail: 'wrong' } }),
    });
    const code = await step('code');
    await userEvent.click(within(code).getByRole('button', { name: 'Commencer' }));
    expect(await within(code).findByRole('img', { name: 'Code QR à scanner' })).toBeInTheDocument();
    expect(within(code).getByRole('link', { name: 'Ajouter sur cet appareil' })).toHaveAttribute('href', URI);

    const field = within(code).getByLabelText('Le code affiché par l’app');
    await userEvent.type(field, '000000');
    await userEvent.click(within(code).getByRole('button', { name: 'Valider' }));
    expect(await within(code).findByText(/Ce n’est pas le bon code/)).toBeInTheDocument();
    expect(field).toHaveValue('');

    right = true;
    await userEvent.type(field, '123456');
    await userEvent.click(within(code).getByRole('button', { name: 'Valider' }));
    expect(await within(code).findByText(/Ton code est réglé/)).toBeInTheDocument();
    expect(calls.filter((c) => c.method === 'PUT').map((c) => c.body)).toEqual([{ code: '000000' }, { code: '123456' }]);
    expect(within(code).queryByRole('img')).toBeNull();
    expect(document.body.innerHTML).not.toContain(SECRET);
  });

  it('asks for another code to scan once this one expired', async () => {
    open({
      [`GET ${SETUP}`]: { body: state() },
      [`POST ${SETUP}/code`]: { body: ENROLLMENT },
      [`PUT ${SETUP}/code`]: { status: 409, body: { code: 'expired', detail: 'expired' } },
    });
    const code = await step('code');
    await userEvent.click(within(code).getByRole('button', { name: 'Commencer' }));
    await userEvent.type(await within(code).findByLabelText('Le code affiché par l’app'), '123456');
    await userEvent.click(within(code).getByRole('button', { name: 'Valider' }));
    expect(await within(code).findByText(/a expiré/)).toBeInTheDocument();
    expect(within(code).getByRole('button', { name: 'Commencer' })).toBeInTheDocument();
  });

  describe('the first code, for a trusted browser only', () => {
    let webauthn: FakeWebAuthn;
    beforeEach(() => {
      forgetStepUp();
      webauthn = fakeWebAuthn();
    });
    afterEach(() => {
      webauthn.restore();
      forgetStepUp();
    });
    const needsPasskey = { status: 403, body: { code: 'passkey_required', detail: 'check' } };
    const ceremony = {
      'POST /hub/v1/passkeys/assertion-options': {
        body: { options: { challenge: b64url('challenge-1'), rpId: 'lineup.example.com', allowCredentials: [], userVerification: 'required' } },
      },
      'POST /hub/v1/passkeys/step-up': { body: { step_up: 'su_token', expires_at: '2027-01-02T10:10:00Z' } },
    };

    it('checks the passkey, then shows the code to scan', async () => {
      let tries = 0;
      const { calls } = open({
        ...ceremony,
        [`GET ${SETUP}`]: { body: state() },
        [`POST ${SETUP}/code`]: () => (++tries === 1 ? needsPasskey : { body: ENROLLMENT }),
      });
      const code = await step('code');
      await userEvent.click(within(code).getByRole('button', { name: 'Commencer' }));
      expect(await within(code).findByRole('img', { name: 'Code QR à scanner' })).toBeInTheDocument();
      expect(webauthn.get).toHaveBeenCalledTimes(1);
      const asked = calls.filter((c) => c.method === 'POST' && c.path === `${SETUP}/code`);
      expect(asked.map((c) => c.headers.get('X-Hub-Step-Up'))).toEqual([null, 'su_token']);
    });

    it('shows nothing when the check is cancelled', async () => {
      webauthn.get.mockRejectedValueOnce(notAllowed());
      open({ ...ceremony, [`GET ${SETUP}`]: { body: state() }, [`POST ${SETUP}/code`]: needsPasskey });
      const code = await step('code');
      await userEvent.click(within(code).getByRole('button', { name: 'Commencer' }));
      expect(await within(code).findByText(/Vérification annulée/)).toBeInTheDocument();
      expect(within(code).queryByRole('img')).toBeNull();
    });

    it('sends a browser without a passkey to the app', async () => {
      open({ [`GET ${SETUP}`]: { body: state() }, [`POST ${SETUP}/code`]: { status: 403, body: { code: 'no_passkey', detail: 'none' } } });
      const code = await step('code');
      await userEvent.click(within(code).getByRole('button', { name: 'Commencer' }));
      expect(await within(code).findByText(/depuis l’app iPhone ou Mac/)).toBeInTheDocument();
      expect(webauthn.get).not.toHaveBeenCalled();
    });
  });

  it('offers no way to replace a code that is set', async () => {
    open({ [`GET ${SETUP}`]: { body: state({ code_set: true }) } });
    const code = await step('code');
    expect(code).toHaveTextContent('il faut passer par le serveur');
    expect(within(code).queryByRole('button')).toBeNull();
  });

  it('says what to do without a remote browser, and does not turn payments on', async () => {
    open({ [`GET ${SETUP}`]: { body: state({ browser_set: false, key_set: true, code_set: true }) } });
    expect(await step('browser')).toHaveTextContent(/il manque à ce serveur/);
    const last = await step('turn-on');
    expect(last).toHaveTextContent('Termine les étapes ci-dessus.');
    expect(within(last).queryByRole('button')).toBeNull();
  });

  it('turns payments on, restarts the server, then leads to the card', async () => {
    let on = false;
    let running = false;
    const { calls } = open({
      'GET /hub/v1/features': () => ({ body: withPayments({ ...payments, on, switchable: true, missing: null, restart_needed: on && !running }) }),
      [`GET ${SETUP}`]: () => ({ body: state({ key_set: true, code_set: true, running }) }),
      'PUT /hub/v1/features/payments': () => {
        on = true;
        return { body: { feature: { ...payments, on: true, switchable: true, missing: null, restart_needed: true } } };
      },
      'POST /hub/v1/restart': () => {
        running = true;
        return { status: 202, body: { restarting: true } };
      },
    });
    const last = await step('turn-on');
    await userEvent.click(await within(last).findByRole('button', { name: 'Allumer' }));
    await userEvent.click(within(await screen.findByTestId('payments-setup-restart')).getByRole('button', { name: 'Redémarrer' }));
    await userEvent.click(within(await screen.findByRole('alertdialog')).getByRole('button', { name: 'Redémarrer' }));
    await waitFor(() => expect(calls.some((c) => c.method === 'POST' && c.path.startsWith('/hub/v1/restart'))).toBe(true));
    expect(await screen.findByRole('link', { name: 'Enregistrer ma carte' }, { timeout: 6000 })).toHaveAttribute('href', '/lineup/settings/payments');
  }, 10_000);
});

describe('what the server answers', () => {
  it('never opens an address that is not an authenticator’s', () => {
    expect(readEnrollment({ enrollment: { uri: 'javascript:alert(1)', secret: SECRET, qr: ['10', '1'] } })).toEqual({ uri: null, secret: SECRET, qr: [] });
  });
});
