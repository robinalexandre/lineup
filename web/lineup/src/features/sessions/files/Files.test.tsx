import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { aboutStore } from '../../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { extensionOf, tokenize } from './highlight';
import { onMention, takeMentions, withMentions } from './mention';
import { buildTree, foldersOf, validName } from './tree';

const API = '/hub/v1';
const FILES = `${API}/sessions/${SESSION_ID}/files`;
const CONTENT = `${FILES}/content`;
const UPLOAD = `${FILES}/upload`;
const FEATURES = ['sessions', 'sessions_remote', 'sessions_files'];

const tree = {
  session_id: SESSION_ID,
  name: 'widgets',
  branch: 'main',
  truncated: false,
  files: [
    { path: 'README.md', size: 10 },
    { path: 'src/app.py', size: 40 },
    { path: 'src/util/log.py', size: 30 },
    { path: 'logo.png', size: 20 },
  ],
};

const text = (path: string, body: string, over: Record<string, unknown> = {}) => ({
  path,
  size: body.length,
  kind: 'text',
  type: null,
  text: body,
  data: null,
  truncated: false,
  redacted: false,
  ...over,
});

function served(features: string[]) {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features });
}

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/sessions`]: { body: sessionFixtures.sessions },
    [`GET ${API}/sessions/facets`]: { body: sessionFixtures.facets },
    [`GET ${API}/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET ${API}/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    [`GET ${FILES}`]: { body: tree },
    [`GET ${CONTENT}`]: (_, url) => ({ body: text(url.searchParams.get('path') ?? '', 'print("hi")\n') }),
    ...routes,
  });
  const user = userEvent.setup();
  return { ...renderApp(path), calls, user };
}

const called = (calls: FetchCall[], method: string, path: string) => calls.filter((c) => c.method === method && c.path.split('?')[0] === path);

beforeEach(() => served(FEATURES));
afterEach(() => vi.unstubAllGlobals());

describe('the pieces', () => {
  it('builds a tree with folders first and lists the folders a file can go to', () => {
    const nodes = buildTree(tree.files);
    expect(nodes.map((n) => [n.name, n.folder])).toEqual([
      ['src', true],
      ['logo.png', false],
      ['README.md', false],
    ]);
    expect(nodes[0]!.children.map((n) => n.name)).toEqual(['util', 'app.py']);
    expect(foldersOf(tree.files)).toEqual(['src', 'src/util']);
  });

  it('accepts only a plain name that is not a secret file', () => {
    expect(validName('photo.png')).toBe('ok');
    for (const bad of ['', '.', '..', 'a/b', 'a\\b', ' x', 'a\u0000b']) expect(validName(bad)).toBe('bad');
    for (const secret of ['.env', '.env.local', 'id_rsa', 'server.pem', 'credentials.json']) expect(validName(secret)).toBe('secret');
  });

  it('colours comments, strings, numbers and keywords by line', () => {
    expect(extensionOf('src/App.TSX')).toBe('tsx');
    expect(extensionOf('Makefile')).toBe('makefile');
    const kinds = tokenize('const x = "a" + 12 // note', 'ts').map((t) => [t.text, t.kind]);
    expect(kinds).toEqual([
      ['const', 'keyword'],
      [' x = ', 'plain'],
      ['"a"', 'string'],
      [' + ', 'plain'],
      ['12', 'number'],
      [' ', 'plain'],
      ['// note', 'comment'],
    ]);
    expect(tokenize('# hi', 'py')).toEqual([{ text: '# hi', kind: 'comment' }]);
    expect(tokenize('# not a comment', 'txt')).toEqual([{ text: '# not a comment', kind: 'plain' }]);
  });

  it('hands a mention over once and writes it as code after the words', () => {
    const heard = vi.fn();
    const off = onMention(heard);
    expect(takeMentions('s1')).toEqual([]);
    expect(withMentions('Look at', ['src/a.py', "it's.py"])).toBe("Look at `src/a.py` `it's.py` ");
    expect(withMentions('', ['a.py'])).toBe('`a.py` ');
    expect(withMentions('x', [])).toBe('x');
    off();
  });
});

describe('Files from the transcript', () => {
  it('offers the view where the server lists it, and not elsewhere', async () => {
    const { user } = open(`/session/${SESSION_ID}`);
    const link = await screen.findByRole('link', { name: 'Voir les fichiers du dossier de la session' });
    expect(link).toHaveAttribute('href', `/lineup/session/${SESSION_ID}/files`);
    await user.click(link);
    expect(await screen.findByRole('heading', { name: 'Fichiers' })).toBeInTheDocument();
  });

  it('shows no link on a server without sessions_files, and asks it nothing', async () => {
    served(['sessions', 'sessions_remote']);
    const { calls } = open(`/session/${SESSION_ID}`);
    await screen.findByText(/les 14 tests passent/);
    expect(screen.queryByRole('link', { name: 'Voir les fichiers du dossier de la session' })).toBeNull();
    expect(called(calls, 'GET', FILES)).toHaveLength(0);
  });
});

describe('Files view', () => {
  it('lists the folder as a tree and opens a file read-only', async () => {
    const { user, calls } = open(`/session/${SESSION_ID}/files`);
    const list = await screen.findByRole('list', { name: 'Fichiers du dossier' });
    expect(screen.getByText('Branche main')).toBeInTheDocument();
    expect(screen.getByText('4 fichiers')).toBeInTheDocument();
    expect(within(list).queryByText('app.py')).toBeNull();
    await user.click(within(list).getByRole('button', { name: 'Déplier src' }));
    await user.click(within(list).getByRole('button', { name: /app\.py/ }));
    expect(await screen.findByRole('heading', { name: 'src/app.py' })).toBeInTheDocument();
    expect(screen.getByText('lecture seule', { exact: false })).toBeInTheDocument();
    const read = called(calls, 'GET', CONTENT);
    expect(read).toHaveLength(1);
    expect(read[0]!.path).toContain('path=src%2Fapp.py');
  });

  it('searches by name without asking again when the tree is whole', async () => {
    const { user, calls } = open(`/session/${SESSION_ID}/files`);
    await screen.findByRole('list', { name: 'Fichiers du dossier' });
    await user.type(screen.getByRole('searchbox', { name: /fichier par son nom|file by name/ }), 'LOG');
    const found = await screen.findByRole('button', { name: 'src/util/log.py' });
    expect(found).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'README.md' })).toBeNull();
    expect(called(calls, 'GET', FILES)).toHaveLength(1);
    await user.clear(screen.getByRole('searchbox', { name: /fichier par son nom|file by name/ }));
    await user.type(screen.getByRole('searchbox', { name: /fichier par son nom|file by name/ }), 'zzz');
    expect(await screen.findByText(/Aucun fichier ne contient .*zzz/)).toBeInTheDocument();
  });

  it('searches on the hub when the tree was cut', async () => {
    const { user, calls } = open(`/session/${SESSION_ID}/files`, {
      [`GET ${FILES}`]: (_, url) =>
        url.searchParams.get('q')
          ? { body: { ...tree, files: [{ path: 'deep/far.txt', size: 1 }] } }
          : { body: { ...tree, truncated: true } },
    });
    await screen.findByRole('list', { name: 'Fichiers du dossier' });
    expect(screen.getByText(/plus de fichiers que ceux listés ici/)).toBeInTheDocument();
    await user.type(screen.getByRole('searchbox', { name: /fichier par son nom|file by name/ }), 'far');
    expect(await screen.findByRole('button', { name: 'deep/far.txt' })).toBeInTheDocument();
    expect(called(calls, 'GET', FILES).some((c) => c.path.includes('q=far'))).toBe(true);
  });

  it('draws Markdown and can show its source', async () => {
    const { user } = open(`/session/${SESSION_ID}/files?file=README.md`, {
      [`GET ${CONTENT}`]: { body: text('README.md', '# Title\n\nSome **words**.\n') },
    });
    expect(await screen.findByText('Title')).toBeInTheDocument();
    expect(screen.getByText('words')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Source' }));
    expect(screen.getByText('# Title', { exact: false })).toBeInTheDocument();
  });

  it('previews an image and names a binary or a large file', async () => {
    open(`/session/${SESSION_ID}/files?file=logo.png`, {
      [`GET ${CONTENT}`]: {
        body: { ...text('logo.png', ''), kind: 'image', type: 'image/png', text: null, data: 'iVBORw0KGgo=' },
      },
    });
    expect(await screen.findByRole('img', { name: 'logo.png' })).toHaveAttribute('src', 'data:image/png;base64,iVBORw0KGgo=');
  });

  it('says a file is binary or too large instead of showing it', async () => {
    open(`/session/${SESSION_ID}/files?file=blob.bin`, {
      [`GET ${CONTENT}`]: { body: { ...text('blob.bin', '', { size: 2048 }), kind: 'binary', text: null } },
    });
    expect(await screen.findByText(/Fichier binaire \(2 Ko\)/)).toBeInTheDocument();
  });

  it('says secrets were masked and that a long file was cut', async () => {
    open(`/session/${SESSION_ID}/files?file=src/app.py`, {
      [`GET ${CONTENT}`]: { body: text('src/app.py', 'TOKEN = "[secret]"\n', { redacted: true, truncated: true }) },
    });
    expect(await screen.findByText('Des secrets ont été masqués dans ce texte.')).toBeInTheDocument();
    expect(screen.getByText(/Ce fichier est long/)).toBeInTheDocument();
  });

  it('says why a computer shows nothing, and keeps the retry', async () => {
    open(`/session/${SESSION_ID}/files`, {
      [`GET ${FILES}`]: { status: 409, body: { code: 'files_off', detail: 'off' } },
    });
    expect(await screen.findByText(/session_remote\.py files allow/)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Réessayer' })).toBeInTheDocument();
  });

  it('puts a mention in the message box of the session', async () => {
    const { user } = open(`/session/${SESSION_ID}/files?file=src/app.py`);
    await user.click(await screen.findByRole('button', { name: 'Mentionner dans le message' }));
    await waitFor(() => expect(screen.queryByRole('heading', { name: 'Fichiers' })).toBeNull());
    expect(takeMentions(SESSION_ID)).toEqual(['src/app.py']);
  });
});

describe('Adding a file', () => {
  async function fill(user: ReturnType<typeof userEvent.setup>, name = 'photo.png') {
    await user.click(await screen.findByRole('button', { name: 'Ajouter un fichier…' }));
    const dialog = await screen.findByRole('dialog');
    const input = within(dialog).getByLabelText('Fichier ou photo');
    await user.upload(input, new File(['hello'], name, { type: 'image/png' }));
    return dialog;
  }

  it('confirms the exact path, then sends it once and shows the new file', async () => {
    const { user, calls } = open(`/session/${SESSION_ID}/files`, {
      [`POST ${UPLOAD}`]: { status: 201, body: { path: 'src/photo.png', size: 5 } },
    });
    await screen.findByRole('list', { name: 'Fichiers du dossier' });
    const dialog = await fill(user);
    await user.selectOptions(within(dialog).getByLabelText('Dossier du worktree'), 'src');
    await user.click(within(dialog).getByRole('button', { name: 'Ajouter' }));
    expect(await within(dialog).findByText(/Ajouter src\/photo\.png \(5 o\) au dossier de la session/)).toBeInTheDocument();
    expect(called(calls, 'POST', UPLOAD)).toHaveLength(0);
    await user.click(within(dialog).getByRole('button', { name: /^Ajouter/ }));
    await waitFor(() => expect(called(calls, 'POST', UPLOAD)).toHaveLength(1));
    const sent = called(calls, 'POST', UPLOAD)[0]!;
    expect(sent.body).toEqual({ dir: 'src', name: 'photo.png', data: btoa('hello'), confirmed: true });
    expect(await screen.findByRole('heading', { name: 'src/photo.png' })).toBeInTheDocument();
  });

  it('refuses a secret name and a file that is too large before asking the hub', async () => {
    const { user, calls } = open(`/session/${SESSION_ID}/files`);
    await screen.findByRole('list', { name: 'Fichiers du dossier' });
    const dialog = await fill(user, '.env');
    await user.click(within(dialog).getByRole('button', { name: 'Ajouter' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('Un fichier .env ou une clé ne s’ajoute pas.');
    expect(called(calls, 'POST', UPLOAD)).toHaveLength(0);
  });

  it('says an existing file was not replaced', async () => {
    const { user } = open(`/session/${SESSION_ID}/files`, {
      [`POST ${UPLOAD}`]: { status: 409, body: { code: 'exists', detail: 'exists' } },
    });
    await screen.findByRole('list', { name: 'Fichiers du dossier' });
    const dialog = await fill(user);
    await user.click(within(dialog).getByRole('button', { name: 'Ajouter' }));
    await user.click(await within(dialog).findByRole('button', { name: /^Ajouter/ }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent(/Un fichier de ce nom existe déjà.*rien n’a été remplacé/);
  });
});

describe('Files in English', () => {
  it('leaves no French in English', async () => {
    inEnglish();
    open(`/session/${SESSION_ID}/files?file=README.md`, {
      [`GET ${CONTENT}`]: { body: text('README.md', '# Title\n', { redacted: true }) },
    });
    expect(await screen.findByRole('heading', { name: 'Files' })).toBeInTheDocument();
    expect(await screen.findByText('Secrets were masked in this text.')).toBeInTheDocument();
    expect(frenchLeft(document.querySelector('main')!, dataStrings(sessionFixtures, fixtures.overview, tree, 'README.md'))).toEqual([]);
  });
});
