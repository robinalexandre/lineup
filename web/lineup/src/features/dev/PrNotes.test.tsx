import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { PullRequestFiles } from '../../api/dev';
import type { PrNote } from '../../api/prNotes';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../test/renderApp';
import { devFixtures } from './testFixtures';
import { devWriteTiming } from './useDev';

const PR = 'widgets-412-117f2240';
const API = '/hub/v1';
const HEAD = 'a'.repeat(40);
const SESSION = '3f2a6c1e-0b7d-4c2a-9e51-2a7f0c9d1b42';
const NOTES = `${API}/dev/prs/${PR}/notes`;

const files: PullRequestFiles = {
  head: HEAD,
  base: 'main',
  changed_files: 2,
  truncated: false,
  fetched: '2026-12-12T10:00:00Z',
  files: [
    {
      path: 'src/app.py',
      previous_path: null,
      status: 'modified',
      additions: 2,
      deletions: 1,
      no_patch: false,
      truncated: false,
      hunks: [
        {
          index: 0,
          old_start: 10,
          old_lines: 3,
          new_start: 10,
          new_lines: 4,
          section: 'def main():',
          lines: [' import os', '-x = 1', '+x = 2', '+y = 3', ' print(x)'],
        },
      ],
    },
    {
      path: 'src/util.py',
      previous_path: null,
      status: 'modified',
      additions: 1,
      deletions: 0,
      no_patch: false,
      truncated: false,
      hunks: [{ index: 0, old_start: 1, old_lines: 1, new_start: 1, new_lines: 2, section: '', lines: [' a = 1', '+b = 2'] }],
    },
  ],
};

function note(id: string, over: Partial<PrNote> = {}): PrNote {
  return {
    id,
    path: 'src/app.py',
    side: 'RIGHT',
    start_line: 11,
    end_line: 12,
    text: `Note ${id}`,
    code: ['+x = 2', '+y = 3'],
    head: HEAD,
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

const listing = (notes: PrNote[]) => ({ notes, head: HEAD, unresolved: notes.filter((n) => !n.resolved).length });

const session = {
  id: SESSION,
  space: 'perso',
  kind: 'interactive',
  machine: 'mac',
  repo: 'widgets',
  worktree: null,
  branch: 'fix/importer/paris-dates',
  title: 'Fix the importer',
  last_prompt: null,
  entrypoint: 'cli',
  version: '2.1.0',
  started_at: '2026-12-12T08:00:00Z',
  last_at: '2026-12-12T09:00:00Z',
  messages: 12,
  prompts: 2,
  prs: [],
  open: false,
  state: null,
  agents: 0,
};

function served(features: string[]) {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features });
}

function open(routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/dev`]: { body: devFixtures.dev },
    [`GET ${API}/dev/prs/${PR}/files`]: { body: files },
    ...routes,
  });
  const user = userEvent.setup();
  return { ...renderApp(`/pr/${PR}?files=1`), calls, user };
}

const called = (calls: FetchCall[], method: string, path: string) => calls.filter((c) => c.method === method && c.path === path);

beforeEach(() => {
  devWriteTiming.undoMs = 0;
  vi.stubGlobal('open', vi.fn());
  served(['dev', 'dev_pr_files', 'dev_pr_notes', 'sessions', 'sessions_remote', 'dev_to_session']);
});

afterEach(() => {
  devWriteTiming.undoMs = 5000;
  vi.unstubAllGlobals();
});

describe('Notes de revue', () => {
  it('are not offered without dev_pr_notes', async () => {
    served(['dev', 'dev_pr_files', 'sessions', 'sessions_remote', 'dev_to_session']);
    const { calls } = open();
    await screen.findByText('2 fichiers · commit aaaaaaa');
    expect(screen.queryByRole('button', { name: /Sélectionner la ligne/ })).toBeNull();
    expect(called(calls, 'GET', NOTES)).toHaveLength(0);
  });

  it('pins a note on a range of lines, written at the head read', async () => {
    const { calls, user } = open({
      [`GET ${NOTES}`]: { body: listing([]) },
      [`POST ${NOTES}`]: { status: 201, body: { note: note('pn_1', { text: 'Rename y' }) } },
    });
    await user.click(await screen.findByRole('button', { name: 'Sélectionner la ligne 11 de src/app.py' }));
    await user.click(screen.getByRole('button', { name: 'Étendre la sélection jusqu’à la ligne 12 de src/app.py' }));
    const bar = screen.getByRole('group', { name: 'Ajouter une note' });
    expect(within(bar).getByRole('status')).toHaveTextContent('src/app.py, Lignes 11 à 12');
    await user.click(within(bar).getByRole('button', { name: 'Ajouter une note' }));

    const sheet = screen.getByRole('dialog', { name: 'Nouvelle note' });
    await user.type(within(sheet).getByRole('textbox', { name: 'Ta note' }), 'Rename y');
    await user.click(within(sheet).getByRole('button', { name: 'Enregistrer' }));
    // The sheet closes at once; the note shows on its lines.
    expect(screen.queryByRole('dialog', { name: 'Nouvelle note' })).toBeNull();
    expect(await screen.findByRole('article', { name: 'Note sur src/app.py, Lignes 11 à 12' })).toHaveTextContent('Rename y');
    await waitFor(() => expect(called(calls, 'POST', NOTES)).toHaveLength(1));
    expect(called(calls, 'POST', NOTES)[0]!.body).toEqual({
      path: 'src/app.py',
      side: 'RIGHT',
      start_line: 11,
      end_line: 12,
      head: HEAD,
      text: 'Rename y',
    });
    expect(called(calls, 'POST', NOTES)[0]!.headers.get('Idempotency-Key')).toBeTruthy();
  });

  it('selects a removed line by its old number, on the left side', async () => {
    const { calls, user } = open({
      [`GET ${NOTES}`]: { body: listing([]) },
      [`POST ${NOTES}`]: { status: 201, body: { note: note('pn_2', { side: 'LEFT', start_line: 11, end_line: 11 }) } },
    });
    await user.click(await screen.findByRole('button', { name: 'Sélectionner la ligne 11 supprimée de src/app.py' }));
    // A line of the other side starts the selection again: a note stays on one side.
    await user.click(screen.getByRole('button', { name: 'Sélectionner la ligne 12 de src/app.py' }));
    expect(screen.getByRole('group', { name: 'Ajouter une note' })).toHaveTextContent('Ligne 12');
    await user.click(screen.getByRole('button', { name: 'Annuler' }));
    expect(screen.queryByRole('group', { name: 'Ajouter une note' })).toBeNull();

    await user.click(screen.getByRole('button', { name: 'Sélectionner la ligne 11 supprimée de src/app.py' }));
    await user.click(screen.getByRole('button', { name: 'Ajouter une note' }));
    const sheet = screen.getByRole('dialog', { name: 'Nouvelle note' });
    await user.type(within(sheet).getByRole('textbox', { name: 'Ta note' }), 'Keep x');
    await user.click(within(sheet).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(called(calls, 'POST', NOTES)).toHaveLength(1));
    expect(called(calls, 'POST', NOTES)[0]!.body).toMatchObject({ side: 'LEFT', start_line: 11, end_line: 11 });
  });

  it('sends three notes on two files as one message, then marks them sent', async () => {
    const notes = [note('pn_a'), note('pn_b', { start_line: 13, end_line: 13, code: [' print(x)'] }), note('pn_c', { path: 'src/util.py', start_line: 2, end_line: 2, code: ['+b = 2'] })];
    const draft = {
      topic: 'notes',
      text: 'Review notes on widgets #412.',
      repo: 'widgets',
      branch: 'fix/importer/paris-dates',
      session,
      start: null,
      reason: null,
      can_send: true,
      refusal: null,
      notes: ['pn_a', 'pn_b', 'pn_c'],
    };
    const { calls, user } = open({
      [`GET ${NOTES}`]: { body: listing(notes) },
      [`POST ${API}/sessions/remote/draft`]: { body: draft },
      [`POST ${API}/sessions/remote/send`]: {
        status: 201,
        body: { command: { id: 'rc_0123456789abcdef', machine: 'mac', kind: 'send', session_id: SESSION, state: 'queued' } },
      },
      [`POST ${NOTES}/sent`]: { body: listing(notes.map((n) => ({ ...n, sent_at: '2026-12-12T10:00:00Z', sent_count: 1 }))) },
    });
    expect(await screen.findByText('3 notes à envoyer')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Envoyer les notes…' }));
    const sheet = await screen.findByRole('dialog', { name: 'Envoyer à la session' });
    expect(within(sheet).getByText('3 notes sur 2 fichiers')).toBeInTheDocument();
    await within(sheet).findByText('Session « Fix the importer » sur mac');
    expect(called(calls, 'POST', `${API}/sessions/remote/draft`)[0]!.body).toEqual({ about: { kind: 'pr', id: PR }, topic: 'notes' });
    // Nothing leaves before the tap.
    expect(called(calls, 'POST', `${API}/sessions/remote/send`)).toHaveLength(0);
    await user.click(within(sheet).getByRole('button', { name: 'Envoyer' }));
    await within(sheet).findByRole('status');
    expect(called(calls, 'POST', `${API}/sessions/remote/send`)[0]!.body).toEqual({ session_id: SESSION, text: draft.text });
    await waitFor(() => expect(called(calls, 'POST', `${NOTES}/sent`)).toHaveLength(1));
    expect(called(calls, 'POST', `${NOTES}/sent`)[0]!.body).toEqual({ ids: ['pn_a', 'pn_b', 'pn_c'] });
  });

  it('resolves a note at once, and takes it back when the hub fails', async () => {
    const { user } = open({
      [`GET ${NOTES}`]: { body: listing([note('pn_r'), note('pn_s', { resolved: true, resolved_at: '2026-12-12T09:30:00Z', start_line: 13, end_line: 13 })]) },
      [`PUT ${NOTES}/pn_r`]: { status: 503, body: { detail: 'Down.', code: 'unavailable' } },
    });
    const done = await screen.findByRole('article', { name: 'Note sur src/app.py, Ligne 13' });
    expect(within(done).getByText('Résolue')).toBeInTheDocument();
    expect(within(done).getByRole('button', { name: 'Rouvrir' })).toBeInTheDocument();
    expect(screen.getByText('1 note à envoyer · 1 résolue')).toBeInTheDocument();

    const card = screen.getByRole('article', { name: 'Note sur src/app.py, Lignes 11 à 12' });
    await user.click(within(card).getByRole('button', { name: 'Résoudre' }));
    // Rolled back after the failure, with the toast.
    await waitFor(() => expect(within(card).getByRole('button', { name: 'Résoudre' })).toBeInTheDocument());
    expect(await screen.findByText(/pas enregistré/)).toBeInTheDocument();
  });

  it('lists an outdated note off the diff, with the code it was written on', async () => {
    open({
      [`GET ${NOTES}`]: {
        body: listing([note('pn_o', { outdated: true, head: 'b'.repeat(40), code: ['+z = 9'], start_line: 40, end_line: 40 })]),
      },
    });
    const section = await screen.findByRole('heading', { name: /Notes hors du diff/ });
    expect(section).toBeInTheDocument();
    const card = screen.getByRole('article', { name: 'Note sur src/app.py, Ligne 40' });
    expect(within(card).getByText(/Obsolète/)).toBeInTheDocument();
    expect(within(card).getByText('Écrite au commit bbbbbbb')).toBeInTheDocument();
    expect(within(card).getByText('+z = 9')).toBeInTheDocument();
  });
});
