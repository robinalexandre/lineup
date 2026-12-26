import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { readModels } from '../../api/models';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const KEY = 'sk-test-0123456789';

const PROVIDERS = [
  { id: 'anthropic', name: 'Anthropic (Claude)', engines: ['api'], needs_key: true, local: false, default_url: null, model_required: false, default_model: 'claude-sonnet-5-6' },
  { id: 'openai', name: 'OpenAI', engines: ['api', 'chatgpt-subscription'], needs_key: true, local: false, default_url: null, model_required: true, default_model: null },
  { id: 'ollama', name: 'Ollama', engines: ['api'], needs_key: false, local: true, default_url: 'http://localhost:11434/v1', model_required: true, default_model: null },
];

const SERVER = {
  id: 'server', label: 'Anthropic (Claude) claude-sonnet-5-6', provider: 'anthropic', provider_name: 'Anthropic (Claude)',
  engine: 'api', model: 'claude-sonnet-5-6', base_url: null, source: 'server', active: true, has_api_key: true, signed_in: null, removable: false,
};
const LOCAL = {
  id: 'mdl_1a2b3c4d', label: 'Maison', provider: 'ollama', provider_name: 'Ollama', engine: 'api', model: 'llama3.1:8b',
  base_url: 'http://192.168.1.50:11434/v1', source: 'app', active: false, has_api_key: false, signed_in: null, removable: true,
};

const list = (active = 'server', models: object[] = [SERVER, LOCAL]) => ({
  active,
  providers: PROVIDERS,
  models: models.map((m) => ({ ...m, active: (m as { id: string }).id === active })),
});

afterEach(() => {
  vi.unstubAllGlobals();
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
});

function open(routes: MockRoutes = {}, path = '/settings/models') {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/models': { body: list() },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';

describe('Models', () => {
  it('lists the server’s model first, marks the one answering, and picks another', async () => {
    const { calls } = open({ 'PUT /hub/v1/models/active': { body: list(LOCAL.id) } });
    expect(await screen.findByRole('heading', { level: 1, name: 'Modèles' })).toBeInTheDocument();
    const server = await screen.findByTestId('model-server');
    expect(server.textContent).toContain('Répond');
    expect(server.textContent).toContain('Réglages gardés dans ceux du serveur');
    expect(server.textContent).not.toContain('Serveur');
    expect(within(server).queryByRole('button', { name: 'Retirer' })).toBeNull();
    expect(within(server).getByRole('button', { name: 'Désactiver' })).toBeInTheDocument();
    const local = screen.getByTestId(`model-${LOCAL.id}`);
    expect(local.textContent).toContain('Ollama · API · llama3.1:8b');

    await userEvent.click(within(local).getByRole('button', { name: 'Utiliser' }));
    await waitFor(() => expect(toastText()).toContain('Maison répond dès le prochain message'));
    expect(calls.find((c) => c.method === 'PUT')?.body).toEqual({ id: LOCAL.id });
    expect(screen.getByTestId(`model-${LOCAL.id}`).textContent).toContain('Répond');
  });

  it('tests a model before adding it, then adds it; the key goes once and never comes back', async () => {
    const added = { ...LOCAL, id: 'mdl_00000009', provider: 'openai', provider_name: 'OpenAI', model: 'gpt-test', label: 'OpenAI gpt-test', base_url: null, has_api_key: true };
    const { calls } = open({
      'POST /hub/v1/models/test': { body: { test: { ok: true } } },
      'POST /hub/v1/models': { status: 201, body: { model: added } },
    });
    await screen.findByTestId('model-server');
    await userEvent.click(screen.getByRole('button', { name: 'Ajouter un modèle' }));
    const dialog = screen.getByRole('dialog', { name: 'Ajouter un modèle' });
    await userEvent.selectOptions(within(dialog).getByLabelText('Fournisseur'), 'openai');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Ajouter' }));
    expect(dialog.textContent).toContain('Indique le nom du modèle.');
    expect(dialog.textContent).toContain('Indique la clé d’API.');

    await userEvent.type(within(dialog).getByLabelText('Nom du modèle'), 'gpt-test');
    await userEvent.type(within(dialog).getByLabelText('Clé d’API'), KEY);
    await userEvent.click(within(dialog).getByRole('button', { name: 'Tester' }));
    expect(await within(dialog).findByText('Le modèle a répondu.')).toBeInTheDocument();
    await userEvent.click(within(dialog).getByRole('button', { name: 'Ajouter' }));
    await waitFor(() => expect(toastText()).toContain('Modèle ajouté'));

    const post = calls.find((c) => c.method === 'POST' && c.path === '/hub/v1/models');
    expect(post?.body).toEqual({ provider: 'openai', engine: 'api', model: 'gpt-test', api_key: KEY });
    expect(post?.headers.get('Idempotency-Key')).toBeTruthy();
    expect(document.body.textContent).not.toContain(KEY);
  });

  it('asks a local server’s address and shows what the hub refused on its field', async () => {
    open({
      'POST /hub/v1/models/test': {
        status: 422,
        body: { code: 'invalid', field: 'base_url', detail: 'own.example.com est le serveur lui-même : indique le nom du conteneur' },
      },
    });
    await screen.findByTestId('model-server');
    await userEvent.click(screen.getByRole('button', { name: 'Ajouter un modèle' }));
    const dialog = screen.getByRole('dialog', { name: 'Ajouter un modèle' });
    await userEvent.selectOptions(within(dialog).getByLabelText('Fournisseur'), 'ollama');
    expect(within(dialog).getByLabelText('Clé d’API (facultative)')).toHaveAttribute('type', 'password');
    await userEvent.type(within(dialog).getByLabelText('Nom du modèle'), 'llama3.1:8b');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Tester' }));
    expect(dialog.textContent).toContain('Indique l’adresse du serveur.');
    await userEvent.type(within(dialog).getByLabelText('Adresse du serveur'), 'http://own.example.com/v1');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Tester' }));
    expect(await within(dialog).findByText(/own\.example\.com est le serveur lui-même/)).toBeInTheDocument();
  });

  it('turns the server’s model off and on again, never removes it', async () => {
    const off = { ...SERVER, off: true };
    const { calls } = open({
      'GET /hub/v1/models': { body: list(LOCAL.id) },
      'PUT /hub/v1/models/server': { body: list(LOCAL.id, [off, LOCAL]) },
    });
    const server = await screen.findByTestId('model-server');
    await userEvent.click(within(server).getByRole('button', { name: 'Désactiver' }));
    await waitFor(() => expect(toastText()).toContain('est désactivé'));
    expect(calls.find((c) => c.method === 'PUT')?.body).toEqual({ on: false });
    const turnedOff = screen.getByTestId('model-server');
    expect(turnedOff.textContent).toContain('Désactivé');
    expect(within(turnedOff).queryByRole('button', { name: 'Utiliser' })).toBeNull();
    expect(within(turnedOff).getByRole('button', { name: 'Activer' })).toBeInTheDocument();
  });

  it('says to pick another model first when the server’s model is the one answering', async () => {
    open({ 'PUT /hub/v1/models/server': { status: 409, body: { code: 'answering', detail: 'x' } } });
    const server = await screen.findByTestId('model-server');
    await userEvent.click(within(server).getByRole('button', { name: 'Désactiver' }));
    await waitFor(() => expect(toastText()).toContain('choisis d’abord un autre modèle'));
  });

  it('signs in a ChatGPT plan with the code the hub gives', async () => {
    const plan = { ...LOCAL, id: 'mdl_0000000c', provider: 'openai', provider_name: 'OpenAI', engine: 'chatgpt-subscription', model: null, label: 'ChatGPT', base_url: null, signed_in: false };
    open({
      'GET /hub/v1/models': { body: list('server', [SERVER, plan]) },
      'POST /hub/v1/models/mdl_0000000c/sign-in': {
        body: { sign_in: { signed_in: false, url: 'https://auth.openai.com/codex/device', code: 'ABCD-1234' } },
      },
    });
    const card = await screen.findByTestId('model-mdl_0000000c');
    expect(card.textContent).toContain('OpenAI · Abonnement ChatGPT · modèle par défaut de l’abonnement');
    expect(card.textContent).toContain('À connecter');
    await userEvent.click(within(card).getByRole('button', { name: 'Se connecter à ChatGPT' }));
    expect((await screen.findByTestId('model-code')).textContent).toBe('ABCD-1234');
    expect(screen.getByRole('link', { name: 'Ouvrir la page' })).toHaveAttribute('href', 'https://auth.openai.com/codex/device');
  });

  it('adds GitHub Copilot with no key asked, then signs in to GitHub', async () => {
    const copilot = { id: 'github-copilot', name: 'GitHub Copilot', engines: ['copilot-subscription'], needs_key: false, local: false, default_url: null, model_required: false, default_model: null };
    const plan = { ...LOCAL, id: 'mdl_0000000e', provider: 'github-copilot', provider_name: 'GitHub Copilot', engine: 'copilot-subscription', model: null, label: 'GitHub Copilot', base_url: null, signed_in: false };
    const { calls } = open({
      'GET /hub/v1/models': { body: { ...list(), providers: [...PROVIDERS, copilot] } },
      'POST /hub/v1/models': { status: 201, body: { model: plan } },
      'POST /hub/v1/models/mdl_0000000e/sign-in': {
        body: { sign_in: { signed_in: false, url: 'https://github.com/login/device', code: 'WXYZ-9876' } },
      },
    });
    await screen.findByTestId('model-server');
    await userEvent.click(screen.getByRole('button', { name: 'Ajouter un modèle' }));
    const dialog = screen.getByRole('dialog', { name: 'Ajouter un modèle' });
    expect(dialog.textContent).toContain('La connexion de Gemini CLI n’est pas utilisable');
    expect(dialog.textContent).toContain('Celle de Cursor non plus');
    // A key typed for another provider first is never sent for Copilot.
    await userEvent.type(within(dialog).getByLabelText('Clé d’API'), 'sk-another-provider');
    await userEvent.selectOptions(within(dialog).getByLabelText('Fournisseur'), 'github-copilot');
    expect(within(dialog).queryByLabelText(/Clé d’API/)).toBeNull();
    expect(dialog.textContent).toContain('GitHub peut entraîner ses modèles');
    expect(within(dialog).getByRole('link', { name: 'Réglages de Copilot' })).toHaveAttribute('href', 'https://github.com/settings/copilot');
    await userEvent.click(within(dialog).getByRole('button', { name: 'Ajouter' }));
    expect(await screen.findByRole('dialog', { name: 'Connexion à GitHub' })).toBeInTheDocument();
    expect((await screen.findByTestId('model-code')).textContent).toBe('WXYZ-9876');
    expect(calls.find((c) => c.method === 'POST' && c.path.endsWith('/models'))?.body).toEqual({
      provider: 'github-copilot',
      engine: 'copilot-subscription',
    });
  });

  it('says a plan still being installed or not signed in as a wait or a step, never as an error', async () => {
    const plan = { ...LOCAL, id: 'mdl_0000000e', provider: 'github-copilot', provider_name: 'GitHub Copilot', engine: 'copilot-subscription', model: null, label: 'GitHub Copilot', base_url: null, signed_in: false };
    const answers = [
      { ok: false, error: 'sign_in', detail: 'x' },
      { ok: false, error: 'installing', detail: 'x' },
    ];
    open({
      'GET /hub/v1/models': { body: list('server', [SERVER, plan]) },
      'POST /hub/v1/models/mdl_0000000e/test': () => ({ body: { test: answers.shift() } }),
      'POST /hub/v1/models/mdl_0000000e/sign-in': { status: 409, body: { code: 'installing', detail: 'x' } },
    });
    const card = await screen.findByTestId('model-mdl_0000000e');
    const test = () => userEvent.click(within(card).getByRole('button', { name: 'Tester' }));
    await test();
    expect((await within(card).findByRole('status')).textContent).toBe('Connecte-toi d’abord à ce compte.');
    await test();
    await waitFor(() => expect(within(card).getByRole('status').textContent).toContain('s’installe sur le serveur'));
    expect(within(card).getByRole('status').className).not.toContain('failed');

    await userEvent.click(within(card).getByRole('button', { name: 'Se connecter à GitHub' }));
    const dialog = await screen.findByRole('dialog', { name: 'Connexion à GitHub' });
    await waitFor(() => expect(within(dialog).getByRole('status').textContent).toContain('s’installe sur le serveur'));
    expect(within(dialog).queryByRole('alert')).toBeNull();
  });

  it('offers the plan’s default model only where leaving the name empty works', async () => {
    const provider = (id: string, name: string, engine: string, required: boolean) => ({
      id, name, engines: [engine], needs_key: engine === 'api', local: false, default_url: null, model_required: required, default_model: null,
    });
    const providers = [...PROVIDERS, provider('github-copilot', 'GitHub Copilot', 'copilot-subscription', false), provider('opencode', 'OpenCode', 'api', true)];
    open({ 'GET /hub/v1/models': { body: { ...list(), providers } } });
    await screen.findByTestId('model-server');
    await userEvent.click(screen.getByRole('button', { name: 'Ajouter un modèle' }));
    const dialog = screen.getByRole('dialog', { name: 'Ajouter un modèle' });
    const choose = (id: string) => userEvent.selectOptions(within(dialog).getByLabelText('Fournisseur'), id);
    const hint = 'Laisse vide pour le modèle par défaut de l’abonnement';
    await choose('github-copilot');
    expect(dialog.textContent).toContain(hint);
    await choose('opencode');
    expect(dialog.textContent).not.toContain(hint);
    // A ChatGPT plan backed by a key needs the API's model name.
    await choose('openai');
    await userEvent.selectOptions(within(dialog).getAllByRole('combobox')[1]!, 'chatgpt-subscription');
    expect(dialog.textContent).toContain(hint);
    await userEvent.type(within(dialog).getByLabelText(/Clé d’API/), KEY);
    expect(dialog.textContent).not.toContain(hint);
  });

  it('removes a model after a confirmation', async () => {
    const { calls } = open({ 'DELETE /hub/v1/models/mdl_1a2b3c4d': { status: 204 } });
    const local = await screen.findByTestId(`model-${LOCAL.id}`);
    await userEvent.click(within(local).getByRole('button', { name: 'Retirer' }));
    await userEvent.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Retirer' }));
    await waitFor(() => expect(calls.some((c) => c.method === 'DELETE')).toBe(true));
  });

  it('gives the background work its own model, then sets it back to the chat’s', async () => {
    const withRoles = (background: string | null) => ({ ...list(), roles: { chat: 'server', background } });
    const { calls } = open({
      'GET /hub/v1/models': { body: withRoles(null) },
      'PUT /hub/v1/models/roles': { body: withRoles(LOCAL.id) },
    });
    const section = await screen.findByTestId('models-background');
    const picker = within(section).getByRole('combobox', { name: 'Modèle du travail de fond' });
    expect(picker).toHaveValue('');
    expect(within(picker).getAllByRole('option').map((o) => o.textContent)).toEqual([
      'Comme le chat',
      SERVER.label,
      'Maison',
    ]);
    await userEvent.selectOptions(picker, LOCAL.id);
    await waitFor(() => expect(toastText()).toContain('Maison fait le travail de fond dès le prochain appel'));
    expect(calls.find((c) => c.method === 'PUT')?.body).toEqual({ background: LOCAL.id });
    expect(picker).toHaveValue(LOCAL.id);
  });

  it('shows no background picker on a server without roles', async () => {
    open();
    await screen.findByTestId('model-server');
    expect(screen.queryByTestId('models-background')).toBeNull();
  });

  it('is hidden from Réglages on a hub that does not offer it', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['chat', 'accounts'] });
    open({}, '/settings');
    expect(await screen.findByRole('heading', { level: 1, name: 'Réglages' })).toBeInTheDocument();
    expect(screen.queryByRole('link', { name: /Modèles/ })).toBeNull();
  });
});

describe('The switch by the chat’s composer', () => {
  const thread = { id: 'lineup', label: 'Lineup', working: false, turn: null, since: null, progress: null, pending: 0 };
  const chat = (routes: MockRoutes) => {
    signIn();
    const calls = mockFetch({
      'GET /hub/v1/overview': { body: fixtures.overview },
      'GET /hub/v1/chat': { body: { thread, threads: [thread] } },
      'GET /hub/v1/chat/messages': { body: { messages: [], before: null } },
      'GET /hub/v1/chat/proposals': { body: { proposals: [] } },
      ...routes,
    });
    renderApp('/chat');
    return calls;
  };

  it('picks the model that answers the next message', async () => {
    const calls = chat({ 'GET /hub/v1/models': { body: list() }, 'PUT /hub/v1/models/active': { body: list(LOCAL.id) } });
    const select = await screen.findByLabelText('Modèle qui répond');
    expect(select).toHaveValue('server');
    await userEvent.selectOptions(select, LOCAL.id);
    await waitFor(() => expect(toastText()).toContain('Maison répond dès le prochain message'));
    expect(calls.find((c) => c.method === 'PUT')?.body).toEqual({ id: LOCAL.id });
    expect(select).toHaveValue(LOCAL.id);
  });

  it('leaves out the server’s model once turned off', async () => {
    const third = { ...LOCAL, id: 'mdl_0000000d', label: 'Bureau' };
    chat({ 'GET /hub/v1/models': { body: list(LOCAL.id, [{ ...SERVER, off: true }, LOCAL, third]) } });
    const select = await screen.findByLabelText('Modèle qui répond');
    expect(within(select).queryByRole('option', { name: SERVER.label })).toBeNull();
    expect(within(select).getAllByRole('option')).toHaveLength(2);
  });

  it('shows nothing with a single model or on a hub without the route', async () => {
    chat({ 'GET /hub/v1/models': { body: list('server', [SERVER]) } });
    expect(await screen.findByLabelText('Message')).toBeInTheDocument();
    expect(screen.queryByLabelText('Modèle qui répond')).toBeNull();
  });
});

describe('Reading the models', () => {
  it('skips an odd model and falls back on unknown values', () => {
    const read = readModels({ active: 'x', providers: [{ id: 'later', engines: ['quantum'] }, { id: 'new', engines: ['quantum', 'api'] }, { id: 'old' }], models: [SERVER, { nope: 1 }, { ...LOCAL, engine: 'later' }] });
    expect(read.models.map((m) => m.id)).toEqual(['server', LOCAL.id]);
    // One that answers only in ways this version doesn't know has nothing to offer.
    expect(read.providers.map((p) => p.id)).toEqual(['new', 'old']);
    expect(read.providers[0]).toMatchObject({ id: 'new', name: 'new', engines: ['api'] });
    expect(read.providers[1]!.engines).toEqual(['api']);
    expect(read.models.every((m) => !m.active)).toBe(true);
    expect(read.models[1]!.engine).toBe('later');
  });
});
