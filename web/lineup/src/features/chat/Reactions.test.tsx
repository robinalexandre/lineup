/** Emoji reactions in the chat, both ways (docs/hub-api.md §20.9). */

import { act, fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { ChatMessage } from '../../api/chat';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { item, message } from './testing';
import { chatTiming } from './useChat';

const THREAD = { id: 'lineup', label: 'Lineup', working: false, turn: null, since: null, progress: null, pending: 0 };
const REACTION = '/hub/v1/chat/messages/m_2/reaction';
const about = (features: string[]) => ({ assistant_name: 'Sam', languages: ['fr'], features });
const thread: ChatMessage[] = [
  message(1, { role: 'user', text: 'Merci !', reaction: '❤️' }),
  message(2, { text: 'Je l’ajoute à la liste ?' }),
  message(3, { kind: 'proposals', text: '', items: [item(1, 'none')] }),
];

beforeEach(() => {
  chatTiming.retryMs = 1;
  chatTiming.pollMs = 60_000;
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  aboutStore.clear();
  chatTiming.retryMs = 1000;
  chatTiming.pollMs = 3000;
});

function open(routes: MockRoutes = {}, features = ['chat', 'chat_reactions'], messages = thread) {
  signIn();
  aboutStore.set(about(features));
  const calls = mockFetch({
    'GET /hub/v1/about': { body: about(features) },
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/chat': { body: { thread: THREAD, threads: [THREAD] } },
    'GET /hub/v1/chat/messages': { body: { messages, before: null } },
    'GET /hub/v1/chat/proposals': { body: { proposals: [] } },
    ...routes,
  });
  renderApp('/chat');
  return calls;
}

/** A hub that keeps the reaction, in its answer and in the thread read again. */
function keeping(start: string | null = null): MockRoutes {
  let reaction = start;
  const now = () => thread.map((m) => (m.id === 'm_2' ? { ...m, reaction } : m));
  return {
    'GET /hub/v1/chat/messages': () => ({ body: { messages: now(), before: null } }),
    [`PUT ${REACTION}`]: (init: RequestInit) => {
      reaction = (JSON.parse(String(init.body)) as { emoji: string | null }).emoji;
      return { body: { message: now()[1], turn: null } };
    },
  };
}

const puts = (calls: ReturnType<typeof open>) => calls.filter((c) => c.method === 'PUT').map((c) => c.body);
const picker = () => screen.getByRole('group', { name: 'Réagir' });

describe('Reactions', () => {
  it('puts, changes and takes back an emoji under the assistant’s message', async () => {
    const user = userEvent.setup();
    const calls = open(keeping());
    // The user's own message and the card of actions take none.
    const add = await screen.findByRole('button', { name: 'Réagir' });
    await user.click(add);
    await user.click(within(picker()).getByRole('button', { name: 'Pouce levé' }));
    await user.click(await screen.findByRole('button', { name: 'Ta réaction : Pouce levé. Changer ou retirer' }));
    expect(within(picker()).getByRole('button', { name: 'Pouce levé' })).toHaveAttribute('aria-pressed', 'true');
    await user.click(within(picker()).getByRole('button', { name: 'Cœur' }));
    await user.click(await screen.findByRole('button', { name: /^Ta réaction : Cœur/ }));
    await user.click(within(picker()).getByRole('button', { name: 'Cœur' }));
    await waitFor(() => expect(screen.queryByRole('button', { name: /^Ta réaction/ })).not.toBeInTheDocument());
    expect(puts(calls)).toEqual([{ emoji: '👍' }, { emoji: '❤️' }, { emoji: null }]);
  });

  it('shows the assistant’s on the user’s message, by its name', async () => {
    open();
    expect(await screen.findByRole('img', { name: 'Réaction de Sam : Cœur' })).toHaveTextContent('❤️');
  });

  it('opens on a long press, the reply beside the emojis', async () => {
    open();
    const text = await screen.findByText('Je l’ajoute à la liste ?');
    vi.useFakeTimers();
    fireEvent.pointerDown(text, { pointerType: 'touch' });
    act(() => vi.advanceTimersByTime(500));
    vi.useRealTimers();
    await userEvent.click(within(picker()).getByRole('button', { name: 'Répondre' }));
    expect(screen.getByText('Réponse à Sam')).toBeInTheDocument();
    expect(screen.queryByRole('group', { name: 'Réagir' })).not.toBeInTheDocument();
  });

  it('closes with Escape and changes nothing', async () => {
    const user = userEvent.setup();
    const calls = open();
    const add = await screen.findByRole('button', { name: 'Réagir' });
    await user.click(add);
    await user.keyboard('{Escape}');
    expect(screen.queryByRole('group', { name: 'Réagir' })).not.toBeInTheDocument();
    expect(add).toHaveFocus();
    expect(puts(calls)).toEqual([]);
  });

  it('puts back what was there when the hub refuses', async () => {
    const user = userEvent.setup();
    open({ ...keeping('👍'), [`PUT ${REACTION}`]: { status: 429, body: { detail: 'No.', code: 'rate_limited' } } });
    await user.click(await screen.findByRole('button', { name: /^Ta réaction : Pouce levé/ }));
    await user.click(within(picker()).getByRole('button', { name: 'Rire' }));
    expect(await screen.findByText(/^Réaction/)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /^Ta réaction : Pouce levé/ })).toBeInTheDocument();
  });

  it.each([
    [['chat', 'chat_reactions'], true],
    [['chat'], undefined],
  ])('tells the hub it draws them only where %j lists them', async (features, expected) => {
    const sent = message(4, { role: 'user', text: 'Merci' });
    const calls = open({ 'POST /hub/v1/chat/messages': { status: 202, body: { message: sent, turn: { id: 't_1' } } } }, features);
    await userEvent.type(await screen.findByRole('textbox', { name: 'Message' }), 'Merci{Enter}');
    await waitFor(() => expect(calls.some((c) => c.method === 'POST')).toBe(true));
    expect((calls.find((c) => c.method === 'POST')!.body as { reactions?: boolean }).reactions).toBe(expected);
    expect(screen.queryAllByRole('button', { name: 'Réagir' })).toHaveLength(expected ? 1 : 0);
  });
});
