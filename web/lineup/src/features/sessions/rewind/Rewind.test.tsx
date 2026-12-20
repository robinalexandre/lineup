/**
 * "Rewind to here" and "Fork from here" in the transcript (docs/hub-api.md §8.25,
 * `sessions_rewind`): offered only where the hub and the computer's agent can, the message back
 * in the box, files put back only after a confirmed list, and a fork that opens the new session.
 */

import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { FEATURES } from '../../../api/about';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { NEW_SESSION_ID, remoteStatus, rewindStatus } from '../remote/testFixtures';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { onDraft, putDraft, takeDraft, withDraft } from './draft';

const API = '/hub/v1';
const REWIND = `${API}/sessions/${SESSION_ID}/rewind`;
const FORK = `${API}/sessions/${SESSION_ID}/fork`;
const UUID = 'aaaaaaaa-0000-4000-8000-000000000001';
const DIGEST = 'd'.repeat(64);

const messages = {
  ...sessionFixtures.messages,
  messages: sessionFixtures.messages.messages.map((m) => (m.role === 'user' && m.kind === 'prompt' ? { ...m, uuid: UUID } : m)),
};
const firstPrompt = messages.messages.find((m) => m.uuid)!.text!;

const preview = {
  session_id: SESSION_ID,
  message_uuid: UUID,
  busy: null,
  files: 'ok',
  checkpoint: { n: 2, at: 1_766_000_000 },
  changes: [
    { path: 'a.txt', action: 'restore' },
    { path: 'made.txt', action: 'delete' },
  ],
  total: 2,
  digest: DIGEST,
};

function open(routes: MockRoutes = {}, status: unknown = rewindStatus) {
  signIn();
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/sessions`]: { body: sessionFixtures.sessions },
    [`GET ${API}/sessions/facets`]: { body: sessionFixtures.facets },
    [`GET ${API}/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET ${API}/sessions/${SESSION_ID}/messages`]: { body: messages },
    [`GET ${API}/sessions/remote`]: { body: status },
    [`GET ${API}/sessions/remote/commands`]: { body: { commands: [] } },
    [`GET ${API}/sessions/remote/prompts`]: { body: { prompts: [] } },
    [`POST ${REWIND}/preview`]: { body: preview },
    ...routes,
  });
  return {
    ...renderApp(`/session/${SESSION_ID}`),
    calls,
    user: userEvent.setup(),
  };
}

const posted = (calls: FetchCall[], path: string) => calls.filter((c) => c.method === 'POST' && c.path.split('?')[0] === path);

beforeEach(() => {
  inEnglish();
  aboutStore.set({ ...aboutStore.get(), features: [...FEATURES] });
});
afterEach(() => vi.unstubAllGlobals());

describe('the pieces', () => {
  it('hands a draft over once and puts it before what was typed', () => {
    const heard = vi.fn();
    const off = onDraft(heard);
    expect(takeDraft('s1')).toBeNull();
    putDraft('s1', 'Fix it');
    expect(heard).toHaveBeenCalled();
    expect(takeDraft('s1')).toBe('Fix it');
    expect(takeDraft('s1')).toBeNull();
    expect(withDraft('', 'Fix it')).toBe('Fix it');
    expect(withDraft('and more', 'Fix it')).toBe('Fix it\n\nand more');
    off();
  });
});

describe('the actions on a message', () => {
  it('are offered on the user’s messages where the hub and the agent can', async () => {
    open();
    expect((await screen.findAllByRole('button', { name: /Rewind to this message/ }))[0]!).toBeEnabled();
    expect(
      screen.getAllByRole('button', {
        name: /Start a new session from here/,
      })[0],
    ).toBeEnabled();
  });

  it('are not shown on a hub without sessions_rewind', async () => {
    aboutStore.set({
      ...aboutStore.get(),
      features: FEATURES.filter((name) => name !== 'sessions_rewind'),
    });
    open();
    await screen
      .findByText(/les 14 tests passent|14 tests/i, undefined, {
        timeout: 4000,
      })
      .catch(() => null);
    expect(screen.queryByRole('button', { name: /Rewind to this message/ })).toBeNull();
  });

  it('are shown off, with the reason, for a runner that cannot', async () => {
    open({}, remoteStatus);
    const button = (await screen.findAllByRole('button', { name: /Rewind to this message/ }))[0]!;
    expect(button).toBeDisabled();
    expect(button.closest('[role=group]')).toHaveAttribute('title', expect.stringContaining('too old'));
  });
});

describe('Rewind to here', () => {
  it('reads the state first and rewinds the conversation without touching files', async () => {
    const { user, calls } = open({
      [`POST ${REWIND}`]: {
        body: {
          session_id: SESSION_ID,
          message_uuid: UUID,
          restored: 0,
          undo: null,
        },
      },
    });
    await user.click((await screen.findAllByRole('button', { name: /Rewind to this message/ }))[0]!);
    const dialog = await screen.findByRole('alertdialog');
    expect(await within(dialog).findByLabelText(/Also put the files back/)).not.toBeChecked();
    expect(posted(calls, `${REWIND}/preview`)).toHaveLength(1);
    await user.click(within(dialog).getByRole('button', { name: /^Rewind/ }));
    await waitFor(() => expect(posted(calls, REWIND)).toHaveLength(1));
    expect(posted(calls, REWIND)[0]!.body).toEqual({ message_uuid: UUID });
    await waitFor(() => expect(screen.queryByRole('alertdialog')).toBeNull());
    expect(await screen.findByRole('textbox', { name: /message/i })).toHaveValue(firstPrompt);
  });

  it('lists what changes, then sends the confirmation with its digest and offers the undo', async () => {
    const undo = {
      n: 7,
      total: 1,
      digest: 'e'.repeat(64),
      changes: [{ path: 'a.txt', action: 'restore' }],
    };
    const { user, calls } = open({
      [`POST ${REWIND}`]: {
        body: { session_id: SESSION_ID, restored: 2, undo },
      },
      [`POST ${REWIND}/undo`]: {
        body: { session_id: SESSION_ID, restored: 1, undo: null },
      },
    });
    await user.click((await screen.findAllByRole('button', { name: /Rewind to this message/ }))[0]!);
    const dialog = await screen.findByRole('alertdialog');
    await user.click(await within(dialog).findByLabelText(/Also put the files back/));
    const list = within(dialog).getByRole('list', {
      name: 'Files that change',
    });
    expect(within(list).getByText(/a\.txt/)).toBeInTheDocument();
    expect(within(list).getByText(/made\.txt/)).toBeInTheDocument();
    expect(within(dialog).getByText(/copy of the current files is kept/)).toBeInTheDocument();
    await user.click(
      within(dialog).getByRole('button', {
        name: /^Rewind and put the files back/,
      }),
    );
    await waitFor(() => expect(posted(calls, REWIND)).toHaveLength(1));
    expect(posted(calls, REWIND)[0]!.body).toEqual({
      message_uuid: UUID,
      restore_files: true,
      digest: DIGEST,
      confirmed: true,
    });
    const done = await screen.findByRole('dialog', { name: 'Done' });
    expect(within(done).getByText(/2 files put back/)).toBeInTheDocument();
    await user.click(within(done).getByRole('button', { name: /^Undo putting the files back/ }));
    await waitFor(() => expect(posted(calls, `${REWIND}/undo`)).toHaveLength(1));
    expect(posted(calls, `${REWIND}/undo`)[0]!.body).toEqual({
      checkpoint: 7,
      digest: 'e'.repeat(64),
      confirmed: true,
    });
    expect(await within(done).findByText('The files are back as they were before.')).toBeInTheDocument();
  });

  it('says why files cannot come back and does not offer them', async () => {
    const { user } = open({
      [`POST ${REWIND}/preview`]: {
        body: { ...preview, files: 'off', changes: [], total: 0, digest: null },
      },
    });
    await user.click((await screen.findAllByRole('button', { name: /Rewind to this message/ }))[0]!);
    const dialog = await screen.findByRole('alertdialog');
    expect(await within(dialog).findByText(/does not put files back/)).toBeInTheDocument();
    expect(within(dialog).queryByLabelText(/Also put the files back/)).toBeNull();
  });

  it('cannot be confirmed while the session works', async () => {
    const { user } = open({
      [`POST ${REWIND}/preview`]: { body: { ...preview, busy: 'running' } },
    });
    await user.click((await screen.findAllByRole('button', { name: /Rewind to this message/ }))[0]!);
    const dialog = await screen.findByRole('alertdialog');
    expect(await within(dialog).findByText('The session is working: stop it first.')).toBeInTheDocument();
    expect(within(dialog).getByRole('button', { name: /^Rewind/ })).toBeDisabled();
  });

  it('says in words what the hub refused', async () => {
    const { user } = open({
      [`POST ${REWIND}`]: {
        status: 409,
        body: { code: 'changed', detail: 'changed' },
      },
    });
    await user.click((await screen.findAllByRole('button', { name: /Rewind to this message/ }))[0]!);
    const dialog = await screen.findByRole('alertdialog');
    await user.click(await within(dialog).findByRole('button', { name: /^Rewind/ }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('The files changed since the list was shown: look at it again.');
  });
});

describe('Fork from here', () => {
  it('starts a new session in the same folder and opens it', async () => {
    const { user, calls } = open({
      [`POST ${FORK}`]: {
        status: 201,
        body: {
          forked_from: SESSION_ID,
          command: { session_id: NEW_SESSION_ID },
        },
      },
      [`GET ${API}/sessions/${NEW_SESSION_ID}`]: {
        body: sessionFixtures.session,
      },
      [`GET ${API}/sessions/${NEW_SESSION_ID}/messages`]: {
        body: sessionFixtures.messages,
      },
    });
    await user.click(
      (
        await screen.findAllByRole('button', {
          name: /Start a new session from here/,
        })
      )[0]!,
    );
    const dialog = await screen.findByRole('dialog', {
      name: 'Fork from here',
    });
    expect(within(dialog).getByLabelText('The new session’s first message')).toHaveValue(firstPrompt);
    await user.click(within(dialog).getByRole('button', { name: /^Fork/ }));
    await waitFor(() => expect(posted(calls, FORK)).toHaveLength(1));
    expect(posted(calls, FORK)[0]!.body).toEqual({
      message_uuid: UUID,
      where: 'same',
      text: firstPrompt,
    });
    await waitFor(() => expect(calls.some((c) => c.path.startsWith(`${API}/sessions/${NEW_SESSION_ID}`))).toBe(true));
  });

  it('asks a branch for a new worktree and checks its name', async () => {
    const { user, calls } = open({
      [`POST ${FORK}`]: {
        status: 201,
        body: {
          forked_from: SESSION_ID,
          command: { session_id: NEW_SESSION_ID },
        },
      },
    });
    await user.click(
      (
        await screen.findAllByRole('button', {
          name: /Start a new session from here/,
        })
      )[0]!,
    );
    const dialog = await screen.findByRole('dialog', {
      name: 'Fork from here',
    });
    await user.click(within(dialog).getByLabelText('In a new worktree'));
    const submit = within(dialog).getByRole('button', { name: /^Fork/ });
    expect(submit).toBeDisabled();
    await user.type(within(dialog).getByLabelText('The new worktree’s branch'), '-b');
    expect(submit).toBeDisabled();
    await user.clear(within(dialog).getByLabelText('The new worktree’s branch'));
    await user.type(within(dialog).getByLabelText('The new worktree’s branch'), 'feat/other-way');
    await user.click(submit);
    await waitFor(() => expect(posted(calls, FORK)).toHaveLength(1));
    expect(posted(calls, FORK)[0]!.body).toMatchObject({
      where: 'worktree',
      branch: 'feat/other-way',
    });
  });

  it('keeps its key when the answer was lost, and takes a new one after a refusal or a change', async () => {
    const answers = ['lost', 'refused', 'refused'];
    const { user, calls } = open({
      [`POST ${FORK}`]: () => {
        if (answers.shift() === 'lost') throw new TypeError('Failed to fetch');
        return { status: 409, body: { code: 'session_busy', detail: 'x' } };
      },
    });
    await user.click((await screen.findAllByRole('button', { name: /Start a new session from here/ }))[0]!);
    const dialog = await screen.findByRole('dialog', { name: 'Fork from here' });
    const submit = within(dialog).getByRole('button', { name: /^Fork/ });
    for (const sent of [1, 2, 3]) {
      await waitFor(() => expect(submit).toBeEnabled());
      await user.click(submit);
      await waitFor(() => expect(posted(calls, FORK)).toHaveLength(sent));
      await within(dialog).findByRole('alert');
    }
    await user.type(within(dialog).getByLabelText('The new session’s first message'), ' now');
    await user.click(submit);
    await waitFor(() => expect(posted(calls, FORK)).toHaveLength(4));
    const keys = posted(calls, FORK).map((c) => c.headers.get('Idempotency-Key'));
    expect(keys[0]).toBeTruthy();
    expect(keys[1]).toBe(keys[0]);
    expect(new Set(keys).size).toBe(3);
  });

  it('says a session on code from a fork cannot be forked', async () => {
    const { user } = open({
      [`POST ${FORK}`]: {
        status: 409,
        body: { code: 'fork_untrusted', detail: 'x' },
      },
    });
    await user.click(
      (
        await screen.findAllByRole('button', {
          name: /Start a new session from here/,
        })
      )[0]!,
    );
    const dialog = await screen.findByRole('dialog', {
      name: 'Fork from here',
    });
    await user.click(within(dialog).getByRole('button', { name: /^Fork/ }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('it cannot be forked. Start a new session instead.');
  });
});
