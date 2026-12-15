/**
 * The queue under the user's hand (docs/hub-api.md §8.15): edit, move and merge a waiting message,
 * Retry or Discard the failed one that paused the queue, Continue after a cut-off reply, and a hub
 * that does not list the feature.
 */

import { screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { FEATURES } from '../../../api/about';
import { forgetStepUp } from '../../../auth/passkey';
import { aboutStore } from '../../../shared/assistant';
import { inEnglish } from '../../../test/english';
import { fixtures } from '../../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../../test/renderApp';
import { SESSION_ID, sessionFixtures } from '../testFixtures';
import { commands, shellStatus } from './testFixtures';

const base = commands[0]!;
const waiting = (id: string, text: string, position: number) => ({
  ...base,
  id,
  text,
  state: 'queued',
  held: null,
  editable: true,
  position,
});
const queue = [waiting('rc_00000000000000a1', 'First message', 1), waiting('rc_00000000000000a2', 'Second message', 2)];
const failed = {
  ...base,
  id: 'rc_00000000000000b1',
  text: 'Broken message',
  state: 'failed',
  held: null,
  finished_at: '2026-11-26T14:20:00Z',
  paused: true,
  retryable: true,
};
const cutOff = { ...base, id: 'rc_00000000000000c1', text: null, state: 'done', held: null, finished_at: '2026-11-26T14:20:00Z', cut_off: 'max_tokens' };

beforeEach(() => {
  inEnglish();
});

afterEach(() => {
  vi.unstubAllGlobals();
  forgetStepUp();
});

function open(list: unknown[], extra: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: sessionFixtures.session },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
    'GET /hub/v1/sessions/remote': { body: shellStatus },
    'GET /hub/v1/sessions/remote/commands': { body: { commands: list } },
    'GET /hub/v1/sessions/remote/prompts': { body: { prompts: [] } },
    ...extra,
  });
  return { ...renderApp(`/session/${SESSION_ID}`), calls };
}

const posted = (calls: FetchCall[], path: string) => calls.filter((call) => call.method === 'POST' && call.path === path);

describe('a waiting message', () => {
  it('is edited in place and sent as an edit', async () => {
    const user = userEvent.setup();
    const { calls } = open(queue, { 'POST /hub/v1/sessions/remote/commands/rc_00000000000000a1/edit': { body: { command: queue[0] } } });
    await screen.findByText('First message');
    await user.click((await screen.findAllByRole('button', { name: 'Edit' }))[0]!);
    const box = screen.getByRole('textbox', { name: 'Message text' });
    await user.clear(box);
    await user.type(box, 'First, changed');
    await user.click(screen.getByRole('button', { name: 'Save' }));
    const [call] = posted(calls, '/hub/v1/sessions/remote/commands/rc_00000000000000a1/edit');
    expect(call?.body).toEqual({ text: 'First, changed' });
  });

  it('is moved down by sending the whole new order', async () => {
    const user = userEvent.setup();
    const { calls } = open(queue, { 'POST /hub/v1/sessions/remote/reorder': { body: { commands: queue } } });
    await screen.findByText('First message');
    await user.click((await screen.findAllByRole('button', { name: 'Move down' }))[0]!);
    const [call] = posted(calls, '/hub/v1/sessions/remote/reorder');
    expect(call?.body).toEqual({ session_id: SESSION_ID, ids: ['rc_00000000000000a2', 'rc_00000000000000a1'] });
  });

  it('is merged with the next one', async () => {
    const user = userEvent.setup();
    const { calls } = open(queue, { 'POST /hub/v1/sessions/remote/merge': { body: { command: queue[0] } } });
    await screen.findByText('First message');
    await user.click(await screen.findByRole('button', { name: 'Merge with the next one' }));
    const [call] = posted(calls, '/hub/v1/sessions/remote/merge');
    expect(call?.body).toEqual({ ids: ['rc_00000000000000a1', 'rc_00000000000000a2'] });
  });
});

describe('a failed message', () => {
  it('says the queue is paused and is retried or discarded', async () => {
    const user = userEvent.setup();
    const { calls } = open([failed], {
      'POST /hub/v1/sessions/remote/commands/rc_00000000000000b1/retry': { body: { command: failed } },
      'POST /hub/v1/sessions/remote/commands/rc_00000000000000b1/discard': { body: { command: failed } },
    });
    expect(await screen.findAllByText('The queue is paused: this message failed.')).not.toHaveLength(0);
    await user.click(screen.getByRole('button', { name: 'Retry' }));
    await user.click(screen.getByRole('button', { name: 'Discard' }));
    expect(posted(calls, '/hub/v1/sessions/remote/commands/rc_00000000000000b1/retry')).toHaveLength(1);
    expect(posted(calls, '/hub/v1/sessions/remote/commands/rc_00000000000000b1/discard')).toHaveLength(1);
  });
});

describe('a reply cut off', () => {
  it('offers Continue, an ordinary message', async () => {
    const user = userEvent.setup();
    const { calls } = open([cutOff], { 'POST /hub/v1/sessions/remote/send': { status: 201, body: { command: queue[0] } } });
    await user.click(await screen.findByRole('button', { name: 'Continue' }));
    const [call] = posted(calls, '/hub/v1/sessions/remote/send');
    expect(call?.body).toMatchObject({ session_id: SESSION_ID, text: 'Continue', pausable: true });
  });

  it('is not offered while something waits', async () => {
    open([queue[0], cutOff]);
    await screen.findByText('First message');
    expect(screen.queryByRole('button', { name: 'Continue' })).toBeNull();
  });
});

describe('a hub without sessions_queue', () => {
  it('shows none of it', async () => {
    aboutStore.set({ ...aboutStore.get(), features: FEATURES.filter((name) => name !== 'sessions_queue') });
    open([failed, cutOff, ...queue]);
    await screen.findByText('First message');
    for (const name of ['Edit', 'Retry', 'Discard', 'Continue', 'Move down']) {
      expect(screen.queryByRole('button', { name })).toBeNull();
    }
  });
});
