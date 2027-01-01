import { fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Thread } from '../api/chat';
import { facePlace } from '../features/chat/FloatingFace';
import { message } from '../features/chat/testing';
import { chatTiming } from '../features/chat/useChat';
import { aboutStore } from '../shared/assistant';
import { fixtures } from '../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../test/renderApp';

const FACE = `${'a'.repeat(64)}.jpg`;
const THREAD: Thread = {
  id: 'lineup',
  label: 'Lineup',
  working: false,
  turn: null,
  since: null,
  progress: null,
  pending: 0,
  voice: { transcription: true, replies: false, max_seconds: 300 },
};

function open(path: string, features = ['chat', 'chat_context'], routes: MockRoutes = {}) {
  const about = { assistant_name: 'Sam', languages: ['fr', 'en'], assistant_face: FACE, features };
  aboutStore.set(about);
  signIn();
  const sent = message(2, { role: 'user', text: 'Et ici ?' });
  const calls = mockFetch({
    'GET /hub/v1/about': { body: about },
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/chat': { body: { thread: THREAD, threads: [THREAD] } },
    'GET /hub/v1/chat/messages': { body: { messages: [message(1, { text: 'Bonjour.' })], before: null } },
    'GET /hub/v1/chat/proposals': { body: { proposals: [] } },
    'POST /hub/v1/chat/messages': { status: 202, body: { message: sent, turn: { id: 't_1', started_at: sent.created_at } } },
    ...routes,
  });
  return { ...renderApp(path), calls };
}

const portrait = () => screen.findByRole('button', { name: /Ouvrir la discussion/ });
const posted = (calls: ReturnType<typeof open>['calls']) => calls.find((call) => call.method === 'POST' && call.path === '/hub/v1/chat/messages');

async function send(calls: ReturnType<typeof open>['calls']) {
  const panel = screen.getByRole('dialog');
  await userEvent.type(within(panel).getByRole('textbox', { name: 'Message' }), 'Et ici ?');
  await userEvent.click(within(panel).getByRole('button', { name: 'Envoyer' }));
  await waitFor(() => expect(posted(calls)).toBeDefined());
  return posted(calls)!.body as Record<string, unknown>;
}

beforeEach(() => {
  chatTiming.retryMs = 1;
  chatTiming.pollMs = 60_000;
});

afterEach(() => {
  vi.unstubAllGlobals();
  chatTiming.retryMs = 1000;
  chatTiming.pollMs = 3000;
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
  facePlace.clear();
});

describe('the assistant’s face over every screen', () => {
  it('floats over the content, hides, and comes back from the toolbar', async () => {
    open('/');
    const face = await screen.findByTestId('floating-face');
    expect(face.parentElement).toHaveClass('shell__face-room');
    expect(face.parentElement!.parentElement).toContainElement(screen.getByRole('main'));
    await userEvent.click(screen.getByRole('button', { name: 'Masquer le portrait' }));
    expect(screen.queryByTestId('floating-face')).toBeNull();
    expect(facePlace.get().hidden).toBe(true);
    const show = screen.getByRole('button', { name: 'Afficher le portrait' });
    expect(show.closest('.toolbar')).not.toBeNull();
    await userEvent.click(show);
    expect(screen.getByTestId('floating-face')).toBeInTheDocument();
  });

  it('is not there without the chat', async () => {
    open('/', []);
    await screen.findByRole('main');
    expect(screen.queryByTestId('floating-face')).toBeNull();
  });

  it('moves on a drag without opening anything, and keeps its place', async () => {
    open('/');
    const button = await portrait();
    fireEvent.pointerDown(button, { button: 0, pointerId: 1, clientX: 100, clientY: 100 });
    fireEvent.pointerMove(button, { pointerId: 1, clientX: 60, clientY: 140 });
    fireEvent.pointerUp(button, { pointerId: 1, clientX: 60, clientY: 140 });
    fireEvent.click(button);
    expect(screen.queryByRole('dialog')).toBeNull();
    // The press after the drag is a press again.
    fireEvent.click(button);
    expect(await screen.findByRole('dialog')).toBeInTheDocument();
  });

  it('opens the chat over the page on a press, with the screen attached to what is sent', async () => {
    const { calls } = open('/');
    const page = await screen.findByRole('main');
    await userEvent.click(await portrait());
    const panel = await screen.findByRole('dialog', { name: 'Discussion avec Sam' });
    expect(panel).toHaveAttribute('aria-modal', 'true');
    // The page stays where it was, under the chat; the thread is the chat's own.
    expect(page).toBeInTheDocument();
    expect(await within(panel).findByText('Bonjour.')).toBeInTheDocument();
    expect(within(panel).getByRole('textbox', { name: 'Message' })).toHaveFocus();
    expect(within(panel).getByTestId('composer-context')).toHaveTextContent('Joint : Aujourd’hui');
    expect(await send(calls)).toMatchObject({ text: 'Et ici ?', context: { screen: 'today' } });
  });

  it('sends the state a screen declares, here the sessions’ filter', async () => {
    const { calls } = open('/sessions?kind=all&period=week', ['chat', 'chat_context', 'sessions']);
    await userEvent.click(await portrait());
    await screen.findByRole('dialog');
    expect(await send(calls)).toMatchObject({ context: { screen: 'sessions', state: { kind: 'all', period: 'week' } } });
  });

  it('sends without the screen once the user took it off', async () => {
    const { calls } = open('/');
    await userEvent.click(await portrait());
    const panel = await screen.findByRole('dialog');
    await userEvent.click(within(panel).getByRole('button', { name: 'Ne pas joindre cet écran' }));
    expect(within(panel).queryByTestId('composer-context')).toBeNull();
    expect(await send(calls)).not.toHaveProperty('context');
  });

  it('attaches nothing on a hub that predates the field', async () => {
    const { calls } = open('/', ['chat']);
    await userEvent.click(await portrait());
    const panel = await screen.findByRole('dialog');
    expect(within(panel).queryByTestId('composer-context')).toBeNull();
    expect(await send(calls)).not.toHaveProperty('context');
  });

  it('closes on Escape and on its button, and gives the focus back to the face', async () => {
    open('/');
    const button = await portrait();
    await userEvent.click(button);
    await screen.findByRole('dialog');
    await userEvent.keyboard('{Escape}');
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(button).toHaveFocus();
    await userEvent.click(button);
    await userEvent.click(within(await screen.findByRole('dialog')).getByRole('button', { name: 'Fermer la discussion' }));
    expect(screen.queryByRole('dialog')).toBeNull();
  });

  it('leaves the page it was opened over once another one is shown', async () => {
    open('/');
    await userEvent.click(await portrait());
    await screen.findByRole('dialog');
    fireEvent.click(screen.getByRole('link', { name: 'Aide' }));
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    expect(screen.getByTestId('floating-face')).toBeInTheDocument();
  });

  it('opens no second chat on the chat’s own screen', async () => {
    open('/chat');
    const face = await screen.findByTestId('floating-face');
    expect(face.parentElement).toHaveClass('chat__stage');
    expect(screen.getAllByTestId('floating-face')).toHaveLength(1);
    await userEvent.click(within(face).getByRole('button', { name: /Déplacer le portrait/ }));
    expect(screen.queryByRole('dialog')).toBeNull();
  });
});
