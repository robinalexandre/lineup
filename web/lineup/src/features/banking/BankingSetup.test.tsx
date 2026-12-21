import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { FeatureList, FeatureSheet, FeatureState } from '../../api/features';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import features from '../../test/responses/features.json';
import bankingSheet from '../../test/responses/feature-settings-banking.json';
import setupMissing from '../../test/responses/banking-setup.json';
import setupKeys from '../../test/responses/banking-setup-keys.json';
import setupChecked from '../../test/responses/banking-setup-checked.json';
import { changesOf, localProblem } from '../settings/ConfigureSheet';

afterEach(() => {
  vi.unstubAllGlobals();
});

const ABOUT = { assistant_name: 'Sam', languages: ['fr'], features: ['devices', 'settings'], api_level: 7 };
const list = features as unknown as FeatureList;
const telegram = list.features.find((f) => f.name === 'telegram') as FeatureState;
const banking: FeatureState = {
  ...telegram,
  name: 'banking',
  label: 'Comptes bancaires',
  setting: 'BANKING_PROVIDER',
  description: 'Tes banques, en lecture seule.',
  configure: { what: 'Une application Enable Banking.', configured: false, available: true, test: false, applies: 'restart' },
};
const withBanking = (feature: FeatureState = banking): FeatureList => ({
  ...list,
  features: [...list.features.filter((f) => f.name !== 'banking'), feature],
  restart: { available: true, needed: false },
});
const APP_ID = setupChecked.setup.app_id;
const CERTIFICATE = setupKeys.setup.certificate;

function open(routes: MockRoutes, path = '/settings/banking/setup') {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/about': { body: ABOUT },
    'GET /hub/v1/features': { body: withBanking() },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

async function check(appId = APP_ID) {
  const field = await screen.findByLabelText('Identifiant de l’application');
  await userEvent.clear(field);
  await userEvent.type(field, appId);
  await userEvent.click(screen.getByRole('button', { name: 'Vérifier' }));
}

describe('the guide field of a Configure sheet', () => {
  it('shows its label, its help and a button to the step-by-step screen', async () => {
    const sheet = structuredClone(bankingSheet);
    // A kind this app does not know still says it is changed on the server, as before.
    sheet.settings.fields.push({ key: 'MYSTERY', kind: 'mystery', label: 'Mystère', help: null, required: false, from: null, value: null } as never);
    open({
      'GET /hub/v1/features/banking/settings': { body: sheet },
      'GET /hub/v1/features/banking/setup': { body: setupKeys },
    }, '/settings/features');
    await userEvent.click(await screen.findByRole('button', { name: /Où lui parler/ }));
    await userEvent.click(await screen.findByRole('button', { name: 'Configurer Comptes bancaires' }));
    const dialog = await screen.findByRole('dialog', { name: 'Comptes bancaires' });
    const guide = await within(dialog).findByTestId('setting-BANKING_SETUP');
    expect(guide).toHaveTextContent('Configurer pas à pas');
    expect(guide).toHaveTextContent('tu crées seulement l’application chez Enable Banking');
    expect(guide).not.toHaveTextContent('facultatif');
    expect(within(dialog).getByText('Ce réglage se change sur le serveur.')).toBeInTheDocument();
    // Nothing to save from the guide.
    expect(within(dialog).getByRole('button', { name: 'Enregistrer' })).toBeDisabled();

    await userEvent.click(within(guide).getByRole('button', { name: 'Commencer' }));
    expect(await screen.findByRole('heading', { level: 1, name: 'Configurer les comptes bancaires' })).toBeInTheDocument();
    expect(screen.getByRole('link', { name: /Fonctionnalités/ })).toBeInTheDocument();
  });

  it('is never checked as required nor sent', () => {
    const sheet = structuredClone(bankingSheet.settings) as FeatureSheet;
    sheet.fields = [{ ...sheet.fields[0]!, required: true }];
    expect(localProblem(sheet, {}, new Set())).toBeNull();
    expect(changesOf(sheet, { BANKING_SETUP: 'x' }, new Set())).toEqual({ values: {}, remove: [] });
  });
});

describe('the bank setup, step by step', () => {
  it('makes the keys when missing, then shows the redirect URL and the certificate to download or copy', async () => {
    const { calls } = open({
      'GET /hub/v1/features/banking/setup': { body: setupMissing },
      'POST /hub/v1/features/banking/setup/keys': { body: setupKeys },
    });
    const certificate = await screen.findByTestId('banking-setup-certificate');
    await within(certificate).findByRole('link', { name: 'Télécharger le certificat' });
    expect(calls.filter((c) => c.method === 'POST' && c.path.startsWith('/hub/v1/features/banking/setup/keys'))).toHaveLength(1);

    const download = within(certificate).getByRole('link', { name: 'Télécharger le certificat' });
    expect(download).toHaveAttribute('download', 'lineup-banking.crt');
    expect(decodeURIComponent(download.getAttribute('href')!.split(',')[1]!)).toBe(CERTIFICATE);
    expect(certificate).toHaveTextContent('-----BEGIN CERTIFICATE-----');

    expect(screen.getByRole('link', { name: 'Ouvrir la console Enable Banking' })).toHaveAttribute('href', 'https://enablebanking.com/cp/applications');
    expect(screen.getByTestId('banking-setup-redirect')).toHaveTextContent(setupKeys.setup.redirect_url);
    expect(screen.getByText(/Choisis Production/)).toBeInTheDocument();
    expect(screen.getByText(/ton e-mail et n’importe quelle page à toi suffisent/)).toBeInTheDocument();

    const writeText = vi.fn().mockResolvedValue(undefined);
    Object.defineProperty(navigator, 'clipboard', { value: { writeText }, configurable: true });
    await userEvent.click(within(certificate).getByRole('button', { name: 'Copier le certificat' }));
    await waitFor(() => expect(writeText).toHaveBeenCalledWith(CERTIFICATE));
    expect(await screen.findByText('Copié.')).toBeInTheDocument();
  });

  it('asks for no keys when they are there, and says PUBLIC_URL is missing', async () => {
    const noAddress = { setup: { ...setupKeys.setup, redirect_url: null } };
    const { calls } = open({ 'GET /hub/v1/features/banking/setup': { body: noAddress } });
    expect(await screen.findByText(/règle PUBLIC_URL sur le serveur/)).toBeInTheDocument();
    expect(calls.some((c) => c.method === 'POST')).toBe(false);
  });

  it('warns when the application is not active yet or lacks the redirect URL', async () => {
    const answer = { ...setupChecked, application: { name: 'Lineup', environment: 'production', active: false, redirect_ok: false } };
    const { calls } = open({
      'GET /hub/v1/features/banking/setup': { body: setupKeys },
      'PUT /hub/v1/features/banking/setup': { body: answer },
    });
    await check();
    const result = await screen.findByTestId('banking-setup-application');
    expect(result).toHaveTextContent('Application « Lineup », Production');
    expect(result).toHaveTextContent(/L’URL de redirection ci-dessus n’est pas dans cette application/);
    expect(result).toHaveTextContent(/choisis « Activate by linking accounts », connecte-toi à ta banque, puis vérifie à nouveau/);
    expect(calls.find((c) => c.method === 'PUT')?.body).toEqual({ app_id: APP_ID });
    expect(screen.queryByRole('button', { name: 'Allumer' })).toBeNull();
  });

  it('shows the hub’s own words when Enable Banking refuses the application', async () => {
    open({
      'GET /hub/v1/features/banking/setup': { body: setupKeys },
      'PUT /hub/v1/features/banking/setup': {
        status: 422,
        body: {
          code: 'app_rejected',
          detail: 'Enable Banking does not know this application with this server’s certificate.',
          words: {
            en: 'Enable Banking does not know this application with this server’s certificate.',
            fr: 'Enable Banking ne connaît pas cette application avec le certificat de ce serveur.',
            es: 'Enable Banking no conoce esta aplicación.',
            zh: 'Enable Banking 不认识该应用。',
          },
        },
      },
    });
    await check();
    expect(await screen.findByText('Enable Banking ne connaît pas cette application avec le certificat de ce serveur.')).toBeInTheDocument();
    expect(screen.queryByTestId('banking-setup-application')).toBeNull();
  });

  it('says what an application ID looks like on a 422 invalid', async () => {
    open({
      'GET /hub/v1/features/banking/setup': { body: setupKeys },
      'PUT /hub/v1/features/banking/setup': { status: 422, body: { code: 'invalid', field: 'app_id', detail: 'An application ID is a UUID.' } },
    });
    await check('not-an-id');
    expect(await screen.findByText(/Un identifiant d’application ressemble à 1a2b3c4d-5e6f-/)).toBeInTheDocument();
  });

  it('once checked, turns the feature on, restarts the server and links Bank accounts once it runs', async () => {
    let running = false;
    let on = false;
    const { calls } = open({
      'GET /hub/v1/features': () => ({ body: withBanking({ ...banking, on, switchable: true, missing: null, restart_needed: on && !running }) }),
      'GET /hub/v1/features/banking/setup': () => ({ body: running ? { setup: { ...setupChecked.setup, running: true } } : setupKeys }),
      'PUT /hub/v1/features/banking/setup': { body: setupChecked },
      'PUT /hub/v1/features/banking': () => {
        on = true;
        return { body: { feature: { ...banking, on: true, switchable: true, missing: null, restart_needed: true } } };
      },
      'POST /hub/v1/restart': () => {
        running = true;
        return { status: 202, body: { restarting: true } };
      },
    });
    await check();
    expect(await screen.findByText('L’application répond et elle est active.')).toBeInTheDocument();
    await userEvent.click(await screen.findByRole('button', { name: 'Allumer' }));
    await waitFor(() => expect(calls.some((c) => c.method === 'PUT' && c.path.startsWith('/hub/v1/features/banking?'))).toBe(true));
    expect(calls.find((c) => c.method === 'PUT' && c.path.startsWith('/hub/v1/features/banking?'))?.body).toEqual({ on: true });

    const restart = await screen.findByTestId('banking-setup-restart');
    await userEvent.click(within(restart).getByRole('button', { name: 'Redémarrer' }));
    await userEvent.click(within(await screen.findByRole('alertdialog')).getByRole('button', { name: 'Redémarrer' }));
    await waitFor(() => expect(calls.some((c) => c.method === 'POST' && c.path.startsWith('/hub/v1/restart'))).toBe(true));
    const link = await screen.findByRole('link', { name: 'Ouvrir Comptes bancaires' }, { timeout: 6000 });
    expect(link).toHaveAttribute('href', '/lineup/settings/banking');

    // The last step says the console only activated the application, and connects a bank here.
    const last = await screen.findByTestId('banking-setup-connect');
    expect(within(last).getByText(/a seulement activé l’application/)).toBeInTheDocument();
    await userEvent.click(within(last).getByRole('button', { name: 'Connecter ma banque' }));
    expect(await screen.findByRole('dialog')).toBeInTheDocument();
  }, 10_000);
});
