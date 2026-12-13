import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Conversation } from '../../api/dev';
import type { SessionDraft } from '../../api/sessionFeedback';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../test/renderApp';
import { orderThreads, threadsOf } from './PrConversation';
import { devFixtures } from './testFixtures';
import { devWriteTiming } from './useDev';

const PR = 'widgets-412-117f2240';
const API = '/hub/v1';
const HEAD = 'c'.repeat(40);
const JANE = 'new comment by jane on src/importer/statements.py: Could you rename parse_day to parse_local_day?';

const comment = (id: string, at: string, over: Partial<Conversation['comments'][number]> = {}) => ({
  id,
  kind: 'review' as const,
  author: 'jane',
  bot: false,
  text: `Text of ${id}`,
  at,
  url: null,
  file: 'src/a.py',
  line: 3,
  start_line: null,
  side: 'RIGHT' as const,
  reply_to: null,
  outdated: false,
  reactions: {},
  ...over,
});

const talk = (over: Partial<Conversation> = {}): Conversation => ({
  head: HEAD,
  state: 'open',
  draft: false,
  auto_merge: false,
  author: 'ana',
  me: 'ana',
  can_act: true,
  truncated: false,
  fetched: '2026-12-12T10:00:00Z',
  comments: [
    comment('review/1', '2026-12-12T08:00:00Z'),
    comment('review/2', '2026-12-12T09:00:00Z'),
    comment('review/3', '2026-12-12T09:30:00Z', { reply_to: 'review/2' }),
  ],
  ...over,
});

const draft = {
  topic: 'batch',
  text: 'Several things to deal with on widgets #412.',
  repo: 'widgets',
  branch: 'fix/importer/paris-dates',
  session: null,
  start: { machine: 'mac', repo: 'widgets', branch: 'fix/importer/paris-dates' },
  reason: null,
  can_send: true,
  refusal: null,
} as SessionDraft;

function served(features: string[]) {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features });
}

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/dev`]: { body: devFixtures.dev },
    [`GET ${API}/dev/prs/${PR}/conversation`]: { body: talk() },
    ...routes,
  });
  const user = userEvent.setup();
  return { ...renderApp(path), calls, user };
}

const drafts = (calls: FetchCall[]) => calls.filter((c) => c.path === `${API}/sessions/remote/draft`);
const queued = (calls: FetchCall[]) => calls.filter((c) => c.path.startsWith(`${API}/sessions/remote/s`));

beforeEach(() => {
  devWriteTiming.undoMs = 0;
  vi.stubGlobal('open', vi.fn());
  served(['dev', 'sessions', 'sessions_remote', 'dev_to_session', 'dev_batch_send', 'dev_pr_actions', 'dev_auto_merge']);
});

afterEach(() => {
  devWriteTiming.undoMs = 5000;
  vi.unstubAllGlobals();
});

describe('Plusieurs points à la session', () => {
  it('is hidden on a server without dev_batch_send', async () => {
    served(['dev', 'sessions', 'sessions_remote', 'dev_to_session']);
    open(`/pr/${PR}`);
    await screen.findByRole('heading', { level: 1 });
    expect(screen.queryByRole('region', { name: /^Plusieurs points à envoyer/ })).toBeNull();
  });

  it('drafts the ticked items as one message and sends nothing before the tap', async () => {
    const { calls, user } = open(`/pr/${PR}`, { [`POST ${API}/sessions/remote/draft`]: { body: draft } });
    const section = await screen.findByRole('region', { name: /^Plusieurs points à envoyer/ });
    const send = within(section).getByRole('button', { name: /^Envoyer 0 à la session/ });
    expect(send).toBeDisabled();

    await user.click(within(section).getByRole('checkbox', { name: 'Choisir : Échec de CI : build' }));
    expect(within(section).getByRole('button', { name: /^Envoyer 1 à la session/ })).toBeDisabled();
    await user.click(within(section).getByRole('checkbox', { name: 'Choisir : Commentaire de jane' }));
    await user.click(within(section).getByRole('button', { name: 'Envoyer 2 à la session…' }));

    const sheet = await screen.findByRole('dialog', { name: 'Envoyer à la session' });
    await within(sheet).findByDisplayValue('Several things to deal with on widgets #412.');
    expect(drafts(calls)[0]!.body).toEqual({
      about: { kind: 'pr', id: PR },
      topic: 'batch',
      items: [
        { topic: 'ci', check: 'build' },
        { topic: 'comment', comment: JANE },
      ],
    });
    expect(within(sheet).getByText('2 points d’une même PR')).toBeInTheDocument();
    expect(queued(calls)).toHaveLength(0);
  });
});

describe('Auto-merge et ordre des fils', () => {
  it('turns auto-merge on at the head shown, after a confirmation naming the commit', async () => {
    const { calls, user } = open(`/pr/${PR}`, {
      [`POST ${API}/dev/prs/${PR}/auto-merge`]: {
        body: { pr: devFixtures.dev.prs.find((p) => p.id === PR), auto_merge: true },
      },
    });
    const section = await screen.findByRole('region', { name: /^Conversation/ });
    await within(section).findByText('Text of review/2');
    const bar = screen.getByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(await screen.findByRole('menuitem', { name: 'Activer l’auto-merge' }));
    const dialog = screen.getByRole('alertdialog', { name: /Activer l’auto-merge de widgets #412, au commit ccccccc/ });
    expect(calls.filter((c) => c.path.endsWith('/auto-merge'))).toHaveLength(0);
    await user.click(within(dialog).getByRole('button', { name: 'Activer l’auto-merge' }));
    await waitFor(() => expect(calls.filter((c) => c.path.endsWith('/auto-merge'))).toHaveLength(1));
    expect(calls.find((c) => c.path.endsWith('/auto-merge'))!.body).toEqual({ head: HEAD, enabled: true });
  });

  it('offers to turn it off when it is on, and says so', async () => {
    const { user } = open(`/pr/${PR}`, { [`GET ${API}/dev/prs/${PR}/conversation`]: { body: talk({ auto_merge: true }) } });
    const section = await screen.findByRole('region', { name: /^Conversation/ });
    await within(section).findByText(/L’auto-merge est actif/);
    await user.click(within(screen.getByRole('toolbar')).getByRole('button', { name: 'Plus' }));
    expect(await screen.findByRole('menuitem', { name: 'Couper l’auto-merge' })).toBeInTheDocument();
  });

  it('offers no auto-merge on a server without dev_auto_merge', async () => {
    served(['dev', 'dev_pr_actions']);
    const { user } = open(`/pr/${PR}`);
    const section = await screen.findByRole('region', { name: /^Conversation/ });
    await within(section).findByText('Text of review/2');
    await user.click(within(screen.getByRole('toolbar')).getByRole('button', { name: 'Plus' }));
    await screen.findByRole('menuitem', { name: 'Fermer la PR' });
    expect(screen.queryByRole('menuitem', { name: 'Activer l’auto-merge' })).toBeNull();
  });

  it('lists the threads by their latest comment, newest first, and can flip the order', async () => {
    const comments = talk().comments;
    const threads = threadsOf(comments);
    expect(orderThreads(threads, comments, true).map((t) => t.map((c) => c.id))).toEqual([['review/2', 'review/3'], ['review/1']]);
    expect(orderThreads(threads, comments, false).map((t) => t.map((c) => c.id))).toEqual([['review/1'], ['review/2', 'review/3']]);

    const { user } = open(`/pr/${PR}`);
    const section = await screen.findByRole('region', { name: /^Conversation/ });
    await within(section).findByText('Text of review/2');
    const order = () => within(section).getAllByRole('listitem').map((li) => li.textContent ?? '');
    const before = (a: string, b: string) => {
      const texts = order();
      return texts.findIndex((t) => t.includes(a)) < texts.findIndex((t) => t.includes(b));
    };
    expect(before('Text of review/2', 'Text of review/1')).toBe(true);
    await user.click(within(section).getByRole('button', { name: 'Ordre des fils' }));
    expect(before('Text of review/1', 'Text of review/2')).toBe(true);
    expect(within(section).getByRole('button', { name: 'Ordre des fils' })).toHaveTextContent('Plus anciens d’abord');
  });
});
