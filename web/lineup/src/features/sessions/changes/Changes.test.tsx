import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { ChangeNote } from '../../../api/sessionChanges';
import { aboutStore } from '../../../shared/assistant';
import { dataStrings, frenchLeft, inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { turnFiles, matchFile } from './turnFiles';

const API = '/hub/v1';
const CHANGES = `${API}/sessions/${SESSION_ID}/changes`;
const NOTES = `${CHANGES}/notes`;
const FEATURES = ['sessions', 'sessions_remote', 'sessions_changes'];

const changes = {
  id: 'c1',
  base: 'b'.repeat(40),
  base_ref: 'start',
  head: 'a'.repeat(40),
  branch: 'fix/importer/paris-dates',
  reported_at: '2026-12-12T10:00:00Z',
  uncommitted: {
    additions: 2,
    deletions: 1,
    changed_files: 1,
    truncated: false,
    files: [
      {
        path: 'src/importer/statements.py',
        previous_path: null,
        status: 'modified',
        additions: 2,
        deletions: 1,
        no_patch: false,
        truncated: false,
        hunks: [{ index: 0, old_start: 10, old_lines: 3, new_start: 10, new_lines: 4, section: '', lines: [' import os', '-x = 1', '+x = 2', '+y = 3', ' print(x)'] }],
      },
    ],
  },
  committed: {
    additions: 1,
    deletions: 0,
    changed_files: 2,
    truncated: true,
    files: [
      {
        path: 'tests/test_statements.py',
        previous_path: null,
        status: 'added',
        additions: 1,
        deletions: 0,
        no_patch: false,
        truncated: false,
        hunks: [{ index: 0, old_start: 0, old_lines: 0, new_start: 1, new_lines: 1, section: '', lines: ['+def test(): pass'] }],
      },
      {
        path: 'docs/logo.png',
        previous_path: null,
        status: 'added',
        additions: 0,
        deletions: 0,
        no_patch: true,
        truncated: false,
        hunks: [],
        image: { type: 'image/png', before: null, after: 'iVBORw0KGgo=' },
      },
    ],
  },
};

function note(id: string, over: Partial<ChangeNote> = {}): ChangeNote {
  return {
    id,
    list: 'uncommitted',
    path: 'src/importer/statements.py',
    side: 'RIGHT',
    start_line: 11,
    end_line: 12,
    text: `Note ${id}`,
    code: ['+x = 2', '+y = 3'],
    head: 'c1',
    outdated: false,
    resolved: false,
    resolved_at: null,
    sent_at: null,
    sent_count: 0,
    created_at: '2026-12-12T09:00:00Z',
    updated_at: '2026-12-12T09:00:00Z',
    ...over,
  };
}

const answer = (over: Record<string, unknown> = {}) => ({
  changes,
  request: { id: 'ch_1', state: 'done', detail: null, created_at: '2026-12-12T10:00:00Z' },
  runner: 'ready',
  notes: [],
  unresolved: 0,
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
    [`GET ${CHANGES}`]: { body: answer() },
    [`POST ${CHANGES}/refresh`]: { body: answer() },
    ...routes,
  });
  const user = userEvent.setup();
  return { ...renderApp(path), calls, user };
}

const called = (calls: FetchCall[], method: string, path: string) => calls.filter((c) => c.method === method && c.path === path);
/** French copy has narrow no-break spaces before a colon. */
const loose = (text: string) => new RegExp(text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/ /g, '\\s'));

beforeEach(() => served(FEATURES));
afterEach(() => vi.unstubAllGlobals());

describe('turn files', () => {
  it('lists each turn’s edited files once, and matches a tool’s absolute path to a listed one', () => {
    const files = turnFiles(sessionFixtures.messages.messages);
    expect([...files.entries()]).toEqual([[5, ['src/importer/statements.py', 'tests/test_statements.py']]]);
    expect(matchFile(['a/b.py', 'b.py'], '/Users/me/repo/a/b.py')).toBe('a/b.py');
    expect(matchFile(['a/b.py'], '/elsewhere/ab.py')).toBeNull();
  });
});

describe('Changes from the transcript', () => {
  it('offers the view and a files card at the end of a turn', async () => {
    const { user } = open(`/session/${SESSION_ID}`);
    const button = await screen.findByRole('link', { name: 'Voir les changements de la session' });
    expect(button).toHaveAttribute('href', `/lineup/session/${SESSION_ID}/changes`);
    const card = await screen.findByRole('group', { name: '2 fichiers modifiés' });
    expect(within(card).getByRole('link', { name: 'Voir les changements de src/importer/statements.py' })).toHaveTextContent('statements.py');
    await user.click(within(card).getByRole('link', { name: 'Voir les changements de tests/test_statements.py' }));
    expect(await screen.findByRole('heading', { name: 'Changements' })).toBeInTheDocument();
  });

  it('shows neither on a server without sessions_changes', async () => {
    served(['sessions', 'sessions_remote']);
    const { calls } = open(`/session/${SESSION_ID}`);
    await screen.findByText(/les 14 tests passent/);
    expect(screen.queryByRole('link', { name: 'Voir les changements de la session' })).toBeNull();
    expect(screen.queryByRole('group', { name: '2 fichiers modifiés' })).toBeNull();
    expect(called(calls, 'GET', CHANGES)).toHaveLength(0);
  });
});

describe('Changes view', () => {
  it('reads the folder once on opening, then shows both lists like a PR’s files', async () => {
    const { calls } = open(`/session/${SESSION_ID}/changes`);
    const uncommitted = await screen.findByRole('region', { name: 'Non commité' });
    await waitFor(() => expect(called(calls, 'POST', `${CHANGES}/refresh`)).toHaveLength(1));
    expect(called(calls, 'POST', `${CHANGES}/refresh`)[0]!.body).toEqual({ wait: 20 });
    expect(screen.getByText('Branche fix/importer/paris-dates')).toBeInTheDocument();
    expect(screen.getByText('depuis la création du worktree')).toBeInTheDocument();
    expect(screen.getByText('HEAD aaaaaaa')).toBeInTheDocument();
    expect(within(uncommitted).getByText('1 fichier, +2 −1')).toBeInTheDocument();
    expect(within(uncommitted).getByText('x = 2')).toBeInTheDocument();

    const committed = screen.getByRole('region', { name: 'Commité' });
    expect(within(committed).getByText('Plus de fichiers ou de lignes ont changé que ceux affichés ici.')).toBeInTheDocument();
    // An image: before and after side by side, the missing side said.
    expect(within(committed).getByText('Image ajoutée')).toBeInTheDocument();
    expect(within(committed).getByRole('img', { name: 'docs/logo.png, après' })).toHaveAttribute('src', 'data:image/png;base64,iVBORw0KGgo=');

    // A file folds and unfolds.
    const head = within(uncommitted).getByRole('button', { name: 'Masquer src/importer/statements.py' });
    await userEvent.setup().click(head);
    expect(within(uncommitted).queryByText('x = 2')).toBeNull();
    expect(within(uncommitted).getByRole('button', { name: 'Afficher src/importer/statements.py' })).toHaveAttribute('aria-expanded', 'false');
  });

  it('says when the runner needs an update, and asks it nothing', async () => {
    const { calls } = open(`/session/${SESSION_ID}/changes`, {
      [`GET ${CHANGES}`]: { body: answer({ changes: null, request: null, runner: 'needs_update' }) },
    });
    expect(await screen.findByText('L’exécuteur de cet ordinateur doit être mis à jour pour montrer les changements.')).toBeInTheDocument();
    const head = screen.getByRole('heading', { name: 'Changements' }).parentElement!;
    expect(within(head).queryByRole('button', { name: 'Actualiser' })).toBeNull();
    expect(called(calls, 'POST', `${CHANGES}/refresh`)).toHaveLength(0);
  });

  it('keeps the last changes when the computer is not answering', async () => {
    open(`/session/${SESSION_ID}/changes`, { [`GET ${CHANGES}`]: { body: answer({ runner: 'offline' }) } });
    expect(await screen.findByText(loose('L’ordinateur ne répond pas : voici les derniers changements reçus.'))).toBeInTheDocument();
    expect(screen.getByRole('region', { name: 'Non commité' })).toBeInTheDocument();
  });

  it('shows a failed read inline with its detail', async () => {
    const failed = answer({ request: { id: 'ch_2', state: 'failed', detail: 'The session’s folder is not a git repository.', created_at: null } });
    open(`/session/${SESSION_ID}/changes`, { [`GET ${CHANGES}`]: { body: failed }, [`POST ${CHANGES}/refresh`]: { body: failed } });
    expect(await screen.findByRole('alert')).toHaveTextContent('The session’s folder is not a git repository.');
  });

  it('has an empty state before the first changes', async () => {
    const empty = answer({ changes: null, request: null });
    open(`/session/${SESSION_ID}/changes`, { [`GET ${CHANGES}`]: { body: empty }, [`POST ${CHANGES}/refresh`]: { body: empty } });
    expect(await screen.findByText('Aucun changement reçu pour cette session.')).toBeInTheDocument();
  });

  it('says a server without the routes does not show them', async () => {
    open(`/session/${SESSION_ID}/changes`, { [`GET ${CHANGES}`]: { status: 404, body: { detail: 'Not found.', code: 'not_found' } } });
    expect(await screen.findByText('Ton hub ne montre pas encore les changements d’une session.')).toBeInTheDocument();
  });
});

describe('Notes on changes', () => {
  it('pins a note on a line, written on the changes read', async () => {
    const { calls, user } = open(`/session/${SESSION_ID}/changes`, {
      [`POST ${NOTES}`]: { status: 201, body: { note: note('cn_1', { start_line: 11, end_line: 11, text: 'Rename x' }) } },
    });
    await user.click(await screen.findByRole('button', { name: 'Sélectionner la ligne 11 de src/importer/statements.py' }));
    await user.click(within(screen.getByRole('group', { name: 'Ajouter une note' })).getByRole('button', { name: 'Ajouter une note' }));
    const sheet = screen.getByRole('dialog', { name: 'Nouvelle note' });
    await user.type(within(sheet).getByRole('textbox', { name: 'Ta note' }), 'Rename x');
    await user.click(within(sheet).getByRole('button', { name: 'Enregistrer' }));
    expect(await screen.findByRole('article', { name: 'Note sur src/importer/statements.py, Ligne 11' })).toHaveTextContent('Rename x');
    await waitFor(() => expect(called(calls, 'POST', NOTES)).toHaveLength(1));
    expect(called(calls, 'POST', NOTES)[0]!.body).toEqual({
      list: 'uncommitted',
      path: 'src/importer/statements.py',
      side: 'RIGHT',
      start_line: 11,
      end_line: 11,
      changes: 'c1',
      text: 'Rename x',
    });
  });

  it('reads the changes again when they moved under a new note, and says so', async () => {
    const { calls, user } = open(`/session/${SESSION_ID}/changes`, {
      [`POST ${NOTES}`]: { status: 409, body: { detail: 'Moved.', code: 'changes_moved' } },
    });
    await user.click(await screen.findByRole('button', { name: 'Sélectionner la ligne 11 de src/importer/statements.py' }));
    await user.click(within(screen.getByRole('group', { name: 'Ajouter une note' })).getByRole('button', { name: 'Ajouter une note' }));
    await user.type(within(screen.getByRole('dialog', { name: 'Nouvelle note' })).getByRole('textbox', { name: 'Ta note' }), 'Hm');
    const before = called(calls, 'GET', CHANGES).length;
    await user.click(screen.getByRole('button', { name: 'Enregistrer' }));
    expect(await screen.findByText(loose('Les changements ont bougé depuis ta lecture : ils sont relus. Réessaie ta note.'))).toBeInTheDocument();
    await waitFor(() => expect(called(calls, 'GET', CHANGES).length).toBeGreaterThan(before));
    const card = screen.getByRole('article', { name: 'Note sur src/importer/statements.py, Ligne 11' });
    expect(within(card).getByRole('button', { name: 'Réessayer' })).toBeInTheDocument();
  });

  it('shows an outdated note off the diff with its code, and resolves one', async () => {
    const { calls, user } = open(`/session/${SESSION_ID}/changes`, {
      [`GET ${CHANGES}`]: { body: answer({ notes: [note('cn_o', { outdated: true, code: ['+z = 9'], start_line: 40, end_line: 40 }), note('cn_r')] }) },
      [`POST ${CHANGES}/refresh`]: { body: answer({ notes: [note('cn_o', { outdated: true, code: ['+z = 9'], start_line: 40, end_line: 40 }), note('cn_r')] }) },
      [`PUT ${NOTES}/cn_r`]: { body: { note: note('cn_r', { resolved: true, resolved_at: '2026-12-12T10:05:00Z' }) } },
    });
    const outdated = await screen.findByRole('article', { name: 'Note sur src/importer/statements.py, Ligne 40' });
    expect(within(outdated).getByText(/Obsolète/)).toBeInTheDocument();
    expect(within(outdated).getByText('+z = 9')).toBeInTheDocument();
    const pinned = screen.getByRole('article', { name: 'Note sur src/importer/statements.py, Lignes 11 à 12' });
    await user.click(within(pinned).getByRole('button', { name: 'Résoudre' }));
    await waitFor(() => expect(called(calls, 'PUT', `${NOTES}/cn_r`)).toHaveLength(1));
    expect(called(calls, 'PUT', `${NOTES}/cn_r`)[0]!.body).toEqual({ resolved: true });
  });

  it('sends the unresolved notes as one message after the confirmation, then marks them sent', async () => {
    const notes = [note('cn_a'), note('cn_b', { list: 'committed', path: 'tests/test_statements.py', start_line: 1, end_line: 1 })];
    const draft = { session_id: SESSION_ID, text: 'Notes on your changes.\n1. Note cn_a', notes: ['cn_a', 'cn_b'], can_send: true, refusal: null };
    const { calls, user } = open(`/session/${SESSION_ID}/changes`, {
      [`GET ${CHANGES}`]: { body: answer({ notes }) },
      [`POST ${CHANGES}/refresh`]: { body: answer({ notes }) },
      [`POST ${NOTES}/draft`]: { body: draft },
      [`POST ${API}/sessions/remote/send`]: {
        status: 201,
        body: { command: { id: 'rc_1', machine: 'mac', kind: 'send', session_id: SESSION_ID, state: 'queued' } },
      },
      [`POST ${NOTES}/sent`]: { body: { notes, unresolved: 2 } },
    });
    expect(await screen.findByText('2 notes à envoyer')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Envoyer les notes…' }));
    const sheet = await screen.findByRole('dialog', { name: 'Envoyer à la session' });
    expect(within(sheet).getByText('2 notes sur 2 fichiers')).toBeInTheDocument();
    await within(sheet).findByText('Session « Fix the statement importer dates » sur mac');
    expect(within(sheet).getByRole('textbox', { name: 'Message' })).toHaveValue(draft.text);
    expect(called(calls, 'POST', `${API}/sessions/remote/send`)).toHaveLength(0);
    await user.click(within(sheet).getByRole('button', { name: 'Envoyer' }));
    await within(sheet).findByRole('status');
    expect(called(calls, 'POST', `${API}/sessions/remote/send`)[0]!.body).toEqual({ session_id: SESSION_ID, text: draft.text });
    await waitFor(() => expect(called(calls, 'POST', `${NOTES}/sent`)).toHaveLength(1));
    expect(called(calls, 'POST', `${NOTES}/sent`)[0]!.body).toEqual({ ids: ['cn_a', 'cn_b'] });
  });

  it('leaves no French in English', async () => {
    inEnglish();
    const notes = [note('cn_o', { outdated: true, start_line: 40, end_line: 40 }), note('cn_a')];
    open(`/session/${SESSION_ID}/changes`, {
      [`GET ${CHANGES}`]: { body: answer({ notes, runner: 'offline' }) },
    });
    expect(await screen.findByRole('region', { name: 'Uncommitted' })).toBeInTheDocument();
    expect(screen.getByText('The computer is not answering: here are the last changes received.')).toBeInTheDocument();
    expect(frenchLeft(document.querySelector('main')!, dataStrings(sessionFixtures, fixtures.overview, changes, notes))).toEqual([]);
  });

  it('keeps the send off where the draft says this browser may not send', async () => {
    const notes = [note('cn_a')];
    open(`/session/${SESSION_ID}/changes`, {
      [`GET ${CHANGES}`]: { body: answer({ notes }) },
      [`POST ${CHANGES}/refresh`]: { body: answer({ notes }) },
      [`POST ${NOTES}/draft`]: {
        body: { session_id: SESSION_ID, text: 'Notes.', notes: ['cn_a'], can_send: false, refusal: 'untrusted_pairing' },
      },
    });
    await userEvent.setup().click(await screen.findByRole('button', { name: 'Envoyer les notes…' }));
    const sheet = await screen.findByRole('dialog', { name: 'Envoyer à la session' });
    expect(await within(sheet).findByRole('alert')).toHaveTextContent(loose('Cet appareil a été appairé avec le code d’un navigateur'));
    expect(within(sheet).getByRole('button', { name: 'Envoyer' })).toBeDisabled();
  });
});
