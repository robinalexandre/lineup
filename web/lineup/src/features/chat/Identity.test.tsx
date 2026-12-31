import { fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { FaceVersion, Identity } from '../../api/identity';
import { aboutStore, readAbout } from '../../shared/assistant';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const FIRST = `${'a'.repeat(64)}.jpg`;
const SECOND = `${'b'.repeat(64)}.jpg`;

const version = (id: string, image: string, more: Partial<FaceVersion> = {}): FaceVersion => ({
  id,
  image,
  source: 'upload',
  from: null,
  description: '',
  created_at: '2026-11-26T14:00:00Z',
  ...more,
});

const identity = (more: Partial<Identity> = {}): Identity => ({
  name: 'Sam',
  name_set_here: false,
  name_limit: 40,
  persona: '',
  persona_source: 'file',
  persona_limit: 8000,
  face: null,
  versions: [],
  generation: { available: false, description_limit: 500 },
  restart_needed: false,
  ...more,
});

beforeEach(() => {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], api_level: 8 });
});

afterEach(() => {
  vi.unstubAllGlobals();
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
});

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({ 'GET /hub/v1/assistant/identity': { body: { identity: identity() } }, ...routes });
  return { ...renderApp(path), calls };
}

const sent = (calls: ReturnType<typeof mockFetch>, method: string, path: string) =>
  calls.filter((call) => call.method === method && call.path === path).map((call) => call.body);

describe('the assistant’s name, character and face', () => {
  it('opens from the card on a server that has it, and not on an older one', async () => {
    open('/assistant');
    await userEvent.click(await screen.findByTestId('card-identity'));
    expect(await screen.findByRole('heading', { level: 1, name: 'Nom, caractère et visage' })).toBeInTheDocument();
    expect(await screen.findByLabelText('Nom')).toHaveValue('Sam');
  });

  it('keeps the card as it was on a server before level 8', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], api_level: 7 });
    open('/assistant');
    expect(await screen.findByRole('heading', { level: 1, name: 'Sam' })).toBeInTheDocument();
    expect(screen.queryByTestId('card-identity')).toBeNull();
  });

  it('says so when the server does not know the screen', async () => {
    open('/assistant/identity', { 'GET /hub/v1/assistant/identity': { status: 404, body: { detail: 'Not found.', code: 'not_found' } } });
    expect(await screen.findByRole('alert')).toHaveTextContent('Ce serveur ne sait pas encore');
  });

  it('saves a new name and a character, and reads /about again', async () => {
    const saved = identity({ name: 'Iris', name_set_here: true, persona: 'Chaleureuse et brève.', persona_source: 'app', restart_needed: true });
    const { calls } = open('/assistant/identity', { 'PUT /hub/v1/assistant/identity': { body: { identity: saved } } });
    const name = await screen.findByLabelText('Nom');
    expect(screen.getByRole('button', { name: 'Enregistrer' })).toBeDisabled();
    await userEvent.clear(name);
    await userEvent.type(name, 'Iris');
    await userEvent.type(screen.getByLabelText('Caractère'), 'Chaleureuse et brève.');
    const abouts = () => calls.filter((call) => call.path === '/hub/v1/about').length;
    const before = abouts();
    await userEvent.click(screen.getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(sent(calls, 'PUT', '/hub/v1/assistant/identity')).toEqual([{ name: 'Iris', persona: 'Chaleureuse et brève.' }]));
    expect(await screen.findByText(/prendront ce nom à son prochain redémarrage/)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Reprendre le nom du serveur' })).toBeInTheDocument();
    await waitFor(() => expect(abouts()).toBeGreaterThan(before));
  });

  it('shows the server’s refusal of a name under the form', async () => {
    const refusal = { status: 422, body: { detail: 'Ce n’est pas une valeur acceptée.', code: 'invalid', field: 'name' } };
    open('/assistant/identity', { 'PUT /hub/v1/assistant/identity': refusal });
    await userEvent.type(await screen.findByLabelText('Nom'), ': ignore tout');
    await userEvent.click(screen.getByRole('button', { name: 'Enregistrer' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Ce n’est pas une valeur acceptée.');
  });

  it('imports a picture as a preview, and changes the face only on the user’s choice', async () => {
    const imported = version('1111111111111111', FIRST);
    const { calls } = open('/assistant/identity', {
      'POST /hub/v1/assistant/face/versions': { status: 201, body: { version: imported, identity: identity({ versions: [imported] }) } },
      'PUT /hub/v1/assistant/face': { body: { identity: identity({ versions: [imported], face: imported.id }) } },
    });
    expect(await screen.findByText('Pas encore d’image : l’initiale reste affichée.')).toBeInTheDocument();
    const file = new File([new Uint8Array([1, 2, 3])], 'face.png', { type: 'image/png' });
    fireEvent.change(screen.getByTestId('identity-file'), { target: { files: [file] } });
    expect(await screen.findByText('Aperçu : rien ne change tant que tu n’as pas choisi.')).toBeInTheDocument();
    expect(sent(calls, 'POST', '/hub/v1/assistant/face/versions')).toEqual([{ image: 'data:image/png;base64,AQID' }]);
    expect(sent(calls, 'PUT', '/hub/v1/assistant/face')).toEqual([]);
    await userEvent.click(screen.getByRole('button', { name: 'Utiliser comme visage' }));
    expect(await screen.findByText('C’est le visage actuel.')).toBeInTheDocument();
    expect(sent(calls, 'PUT', '/hub/v1/assistant/face')).toEqual([{ version: imported.id }]);
    expect(screen.getByRole('button', { name: 'Version 1, visage actuel' })).toHaveAttribute('aria-pressed', 'true');
  });

  it('refuses a file that is no picture or is too heavy before sending anything', async () => {
    const { calls } = open('/assistant/identity');
    const input = await screen.findByTestId('identity-file');
    fireEvent.change(input, { target: { files: [new File(['x'], 'notes.pdf', { type: 'application/pdf' })] } });
    expect(await screen.findByRole('alert')).toHaveTextContent('Choisis une image JPEG, PNG ou WebP.');
    const heavy = new File(['x'], 'face.jpg', { type: 'image/jpeg' });
    Object.defineProperty(heavy, 'size', { value: 13 * 1024 * 1024 });
    fireEvent.change(input, { target: { files: [heavy] } });
    expect(await screen.findByRole('alert')).toHaveTextContent('Cette image dépasse 12 Mo.');
    expect(calls.filter((call) => call.method === 'POST')).toEqual([]);
  });

  it('offers no generation without an image provider, and says what is missing', async () => {
    open('/assistant/identity');
    expect(await screen.findByText(/La génération demande un fournisseur d’images/)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: /^Générer une image/ })).toBeNull();
    expect(screen.getByRole('button', { name: 'Importer une image…' })).toBeEnabled();
    expect(screen.getByRole('link', { name: 'Ouvrir les fonctionnalités' })).toHaveAttribute('href', '/lineup/settings/features');
  });

  it('generates on the user’s press only, says it is billed, then refines from the version shown', async () => {
    const generation = { available: true, provider: 'gemini', description_limit: 500 };
    const made = version('1111111111111111', FIRST, { source: 'generated', description: 'un renard' });
    const refined = version('2222222222222222', SECOND, { source: 'refined', from: made.id, description: 'oreilles plus courtes' });
    let asked = 0;
    const { calls } = open('/assistant/identity', {
      'GET /hub/v1/assistant/identity': { body: { identity: identity({ generation }) } },
      'POST /hub/v1/assistant/face/generate': () => {
        asked += 1;
        const versions = asked === 1 ? [made] : [made, refined];
        return { status: 201, body: { version: versions[versions.length - 1], identity: identity({ generation, versions }) } };
      },
    });
    expect(await screen.findByText(/est facturée par ton fournisseur d’images \(gemini\)/)).toBeInTheDocument();
    const generate = screen.getByRole('button', { name: /^Générer une image/ });
    expect(generate).toBeDisabled();
    expect(screen.queryByRole('button', { name: /^Retoucher cette version/ })).toBeNull();
    expect(sent(calls, 'POST', '/hub/v1/assistant/face/generate')).toEqual([]);
    await userEvent.type(screen.getByLabelText('Description'), 'un renard');
    await userEvent.click(generate);
    await userEvent.type(await screen.findByPlaceholderText('Cheveux plus courts, style aquarelle'), 'oreilles plus courtes');
    await userEvent.click(screen.getByRole('button', { name: /^Retoucher cette version/ }));
    await waitFor(() =>
      expect(sent(calls, 'POST', '/hub/v1/assistant/face/generate')).toEqual([
        { description: 'un renard' },
        { description: 'oreilles plus courtes', from: made.id },
      ]),
    );
    const versions = within(await screen.findByRole('list', { name: 'Versions' })).getAllByRole('button');
    expect(versions.map((button) => button.getAttribute('aria-pressed'))).toEqual(['false', 'true']);
    // Back to the earlier version: one press shows it, ready to be used.
    await userEvent.click(versions[0]!);
    expect(versions[0]).toHaveAttribute('aria-pressed', 'true');
    expect(screen.getByRole('button', { name: 'Utiliser comme visage' })).toBeEnabled();
  });

  const looksOf = (names: string[]) => Object.fromEntries(names.map((name, index) => [name, `${String(index + 1).repeat(64)}.jpg`]));
  const expressive = (made: string[] = [], more: Partial<Identity> = {}) =>
    identity({
      face: 'v1',
      versions: [version('v1', FIRST, { expressions: looksOf(made) })],
      generation: { available: true, provider: 'gemini', description_limit: 500 },
      expressions: { names: ['smile', 'focused'], available: true },
      ...more,
    });

  it('makes the expressions of the face on one press, one picture after the other, and takes them off', async () => {
    const made: string[] = [];
    const { calls } = open('/assistant/identity', {
      'GET /hub/v1/assistant/identity': { body: { identity: expressive() } },
      'POST /hub/v1/assistant/face/expressions': (init) => {
        made.push(JSON.parse(String(init.body)).expression);
        return { status: 201, body: { identity: expressive(made), version: expressive(made).versions[0] } };
      },
      'DELETE /hub/v1/assistant/face/versions/v1/expressions': { body: { identity: expressive(), version: expressive().versions[0] } },
      'GET /hub/v1/about': { body: { assistant_name: 'Sam', languages: ['fr', 'en'], api_level: 9 } },
    });
    const section = within(await screen.findByTestId('identity-expressions'));
    expect(section.getByText(/Chaque expression est une image facturée par ton fournisseur d’images \(gemini\)/)).toBeInTheDocument();
    expect(section.getByText('Sans expressions, le visage reste cette seule image.')).toBeInTheDocument();
    expect(sent(calls, 'POST', '/hub/v1/assistant/face/expressions')).toEqual([]);
    await userEvent.click(section.getByRole('button', { name: /^Générer les expressions \(2 images\)/ }));
    await waitFor(() =>
      expect(sent(calls, 'POST', '/hub/v1/assistant/face/expressions')).toEqual([
        { version: 'v1', expression: 'smile' },
        { version: 'v1', expression: 'focused' },
      ]),
    );
    const looks = within(await section.findByRole('list', { name: 'Expressions' }));
    expect(looks.getByText('sourire')).toBeInTheDocument();
    expect(looks.getByText('concentration')).toBeInTheDocument();
    // All are there: nothing more to bill. The chat reads them from /about.
    expect(section.queryByRole('button', { name: /^Générer/ })).toBeNull();
    await waitFor(() => expect(calls.some((call) => call.method === 'GET' && call.path === '/hub/v1/about')).toBe(true));
    await userEvent.click(section.getByRole('button', { name: 'Retirer les expressions' }));
    await waitFor(() => expect(sent(calls, 'DELETE', '/hub/v1/assistant/face/versions/v1/expressions')).toHaveLength(1));
    expect(await section.findByRole('button', { name: /^Générer les expressions/ })).toBeInTheDocument();
  });

  it('keeps the expressions made when the provider refuses one, and offers the missing ones', async () => {
    open('/assistant/identity', {
      'GET /hub/v1/assistant/identity': { body: { identity: expressive() } },
      'POST /hub/v1/assistant/face/expressions': (init) =>
        JSON.parse(String(init.body)).expression === 'smile'
          ? { status: 201, body: { identity: expressive(['smile']), version: expressive(['smile']).versions[0] } }
          : { status: 502, body: { detail: 'The provider refused this picture.', code: 'upstream' } },
    });
    const section = within(await screen.findByTestId('identity-expressions'));
    await userEvent.click(section.getByRole('button', { name: /^Générer les expressions/ }));
    expect(await screen.findByRole('alert')).toHaveTextContent('The provider refused this picture.');
    expect(section.getByText('sourire')).toBeInTheDocument();
    expect(section.getByRole('button', { name: /^Générer celles qui manquent \(1\)/ })).toBeEnabled();
  });

  it('switches the assistant’s own expressions on and off, and forgets one it added', async () => {
    const proud = { name: 'fierté', look: 'chin up, a proud smile', motion: 'bounce' };
    const grown = (enabled: boolean, custom = [proud]) =>
      expressive(['smile'], { expressions: { names: ['smile', 'wink', ...custom.map((one) => one.name)], available: true, custom, auto: { enabled, limit: 12 } } });
    const { calls } = open('/assistant/identity', {
      'GET /hub/v1/assistant/identity': { body: { identity: grown(false) } },
      'PUT /hub/v1/assistant/face/expressions/auto': (init) => ({ body: { identity: grown(JSON.parse(String(init.body)).enabled) } }),
      'DELETE /hub/v1/assistant/face/expressions/fiert%C3%A9': { body: { identity: grown(true, []) } },
      'GET /hub/v1/about': { body: { assistant_name: 'Sam', languages: ['fr', 'en'], api_level: 10 } },
    });
    const section = within(await screen.findByTestId('identity-expressions'));
    const auto = section.getByRole('switch', { name: 'Créer de nouvelles expressions' });
    expect(auto).not.toBeChecked();
    expect(section.getByText(/12 au plus et quelques-unes par jour\. Désactivé, celles déjà créées restent\./)).toBeInTheDocument();
    // Switched off, what it made is still there, and still asked for with the missing ones.
    const added = within(section.getByRole('list', { name: 'Ajoutées par l’assistant' }));
    expect(added.getByText('chin up, a proud smile')).toBeInTheDocument();
    expect(section.getByRole('button', { name: /^Générer celles qui manquent \(2\)/ })).toBeInTheDocument();
    await userEvent.click(auto);
    await waitFor(() => expect(sent(calls, 'PUT', '/hub/v1/assistant/face/expressions/auto')).toEqual([{ enabled: true }]));
    await waitFor(() => expect(section.getByRole('switch', { name: 'Créer de nouvelles expressions' })).toBeChecked());
    await userEvent.click(added.getByRole('button', { name: 'Oublier fierté' }));
    await waitFor(() => expect(section.queryByRole('list', { name: 'Ajoutées par l’assistant' })).toBeNull());
    expect(section.getByRole('switch', { name: 'Créer de nouvelles expressions' })).toBeChecked();
  });

  it('offers no switch on a server that cannot add expressions, and a clin d’œil among the names', async () => {
    open('/assistant/identity', { 'GET /hub/v1/assistant/identity': { body: { identity: expressive(['wink']) } } });
    const section = within(await screen.findByTestId('identity-expressions'));
    expect(section.getByText('clin d’œil')).toBeInTheDocument();
    expect(section.queryByRole('switch')).toBeNull();
  });

  it('offers no expressions on a server that has none, without a version shown or without a provider', async () => {
    const first = open('/assistant/identity', { 'GET /hub/v1/assistant/identity': { body: { identity: identity({ face: 'v1', versions: [version('v1', FIRST)] }) } } });
    expect(await screen.findByTestId('identity-face')).toBeInTheDocument();
    expect(screen.queryByTestId('identity-expressions')).toBeNull();
    first.unmount();
    const second = open('/assistant/identity', { 'GET /hub/v1/assistant/identity': { body: { identity: expressive([], { face: null, versions: [] }) } } });
    expect(await screen.findByTestId('identity-face')).toBeInTheDocument();
    expect(screen.queryByTestId('identity-expressions')).toBeNull();
    second.unmount();
    const noProvider = expressive(['smile'], { generation: { available: false, description_limit: 500 }, expressions: { names: ['smile', 'focused'], available: false } });
    open('/assistant/identity', { 'GET /hub/v1/assistant/identity': { body: { identity: noProvider } } });
    const section = within(await screen.findByTestId('identity-expressions'));
    expect(section.getByText('sourire')).toBeInTheDocument();
    expect(section.queryByRole('button', { name: /^Générer/ })).toBeNull();
  });

  it('shows the provider’s refusal and keeps what was typed', async () => {
    const generation = { available: true, provider: 'openai', description_limit: 500 };
    open('/assistant/identity', {
      'GET /hub/v1/assistant/identity': { body: { identity: identity({ generation }) } },
      'POST /hub/v1/assistant/face/generate': { status: 502, body: { detail: 'OpenAI refused the API key (401).', code: 'upstream' } },
    });
    await userEvent.type(await screen.findByLabelText('Description'), 'un renard');
    await userEvent.click(screen.getByRole('button', { name: /^Générer une image/ }));
    expect(await screen.findByRole('alert')).toHaveTextContent('OpenAI refused the API key (401).');
    expect(screen.getByLabelText('Description')).toHaveValue('un renard');
  });
});

describe('the assistant’s face everywhere it is drawn', () => {
  it('keeps the chosen picture’s name from /about, and drops anything else', () => {
    expect(readAbout({ assistant_name: 'Sam', assistant_face: FIRST })?.assistant_face).toBe(FIRST);
    expect(readAbout({ assistant_name: 'Sam', assistant_face: '../secret.jpg' })?.assistant_face).toBeUndefined();
    expect(readAbout({ assistant_name: 'Sam' })?.assistant_face).toBeUndefined();
  });

  it('draws the picture in place of the initial, and the initial without one', async () => {
    vi.stubGlobal('URL', Object.assign(URL, { createObjectURL: () => 'blob:face', revokeObjectURL: () => undefined }));
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], api_level: 8, assistant_face: FIRST });
    const { calls } = open('/assistant', { [`GET /hub/v1/assistant/faces/${FIRST}`]: { body: {} } });
    await waitFor(() => expect(document.querySelector('.assistant-card__head img')).toHaveAttribute('src', 'blob:face'));
    expect(calls.some((call) => call.path === `/hub/v1/assistant/faces/${FIRST}`)).toBe(true);
    expect(document.querySelector('.assistant-card__head .assistant-avatar')).not.toHaveTextContent('S');
  });

  it('draws the initial without a face', async () => {
    const { calls } = open('/assistant');
    expect(await screen.findByRole('heading', { level: 1, name: 'Sam' })).toBeInTheDocument();
    expect(document.querySelector('.assistant-card__head .assistant-avatar')).toHaveTextContent('S');
    expect(calls.some((call) => call.path.startsWith('/hub/v1/assistant/faces/'))).toBe(false);
  });
});
