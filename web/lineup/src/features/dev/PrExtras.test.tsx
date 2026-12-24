import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Conversation, ForceMerge, PrStack, PullRequestFiles, StackMember } from '../../api/dev';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../test/renderApp';
import { devFixtures } from './testFixtures';
import { devWriteTiming } from './useDev';

const PR = 'widgets-412-117f2240';
const API = '/hub/v1';
const HEAD = 'c'.repeat(40);

const talk = (over: Partial<Conversation> = {}): Conversation => ({
  head: HEAD,
  state: 'open',
  draft: false,
  author: 'ana',
  me: 'ana',
  can_act: true,
  truncated: false,
  fetched: '2026-12-12T10:00:00Z',
  comments: [
    {
      id: 'review/7',
      kind: 'review',
      author: 'bob',
      bot: false,
      text: 'Rename this.',
      at: '2026-12-12T08:00:00Z',
      url: null,
      file: 'src/a.py',
      line: 3,
      start_line: null,
      side: 'RIGHT',
      reply_to: null,
      outdated: false,
      reactions: {},
    },
  ],
  ...over,
});

const files: PullRequestFiles = {
  head: HEAD,
  base: 'main',
  changed_files: 2,
  truncated: false,
  fetched: '2026-12-12T10:00:00Z',
  files: ['src/app.py', 'src/util.py'].map((path) => ({
    path,
    previous_path: null,
    status: 'modified',
    additions: 1,
    deletions: 0,
    no_patch: false,
    truncated: false,
    hunks: [{ index: 0, old_start: 1, old_lines: 1, new_start: 1, new_lines: 2, section: '', lines: [' a = 1', '+b = 2'] }],
  })),
};

const member = (number: number, over: Partial<StackMember> = {}): StackMember => ({
  number,
  title: `PR ${number}`,
  state: 'open',
  draft: false,
  url: `https://github.com/acme/widgets/pull/${number}`,
  head: `b${number}`,
  base: 'main',
  id: null,
  current: false,
  parent: null,
  depth: 0,
  ...over,
});

const stack = (over: Partial<PrStack> = {}): PrStack => ({
  stack: [
    member(411, { id: 'widgets-411-aaaaaaaa' }),
    member(412, { current: true, parent: 411, depth: 1, id: PR }),
    member(413, { parent: 412, depth: 2 }),
  ],
  forks: false,
  cycle: false,
  truncated: false,
  base_gone: false,
  ...over,
});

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

const writes = (calls: FetchCall[]) => calls.filter((c) => c.method !== 'GET' && !c.path.endsWith('/read'));

beforeEach(() => {
  devWriteTiming.undoMs = 0;
  vi.stubGlobal('open', vi.fn());
  served(['dev', 'dev_pr_actions', 'dev_pr_files', 'dev_pr_viewed', 'dev_merge_queue', 'dev_pr_stacks', 'dev_thread_resolve']);
});

afterEach(() => {
  devWriteTiming.undoMs = 5000;
  vi.unstubAllGlobals();
});

describe('Fichiers vus', () => {
  const routes = (viewed: string[]): MockRoutes => ({
    [`GET ${API}/dev/prs/${PR}/files`]: { body: files },
    [`GET ${API}/dev/prs/${PR}/viewed`]: { body: { head: HEAD, viewed, truncated: false } },
    [`POST ${API}/dev/prs/${PR}/viewed`]: { body: { head: HEAD, viewed: [...viewed, 'src/app.py'], changed: 1 } },
  });

  it('shows what GitHub holds as viewed and marks a file at the head shown', async () => {
    const { calls, user } = open(`/pr/${PR}?files=1`, routes(['src/util.py']));
    const first = await screen.findByRole('checkbox', { name: 'Marquer src/app.py comme vu sur GitHub' });
    expect(first).not.toBeChecked();
    expect(screen.getByRole('checkbox', { name: 'Marquer src/util.py comme vu sur GitHub' })).toBeChecked();
    await user.click(first);
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.body).toEqual({ head: HEAD, paths: ['src/app.py'], viewed: true });
    await waitFor(() => expect(first).toBeChecked());
  });

  it('is not offered on a server without dev_pr_viewed', async () => {
    served(['dev', 'dev_pr_actions', 'dev_pr_files']);
    open(`/pr/${PR}?files=1`, routes([]));
    await screen.findByText('src/app.py');
    expect(screen.queryByRole('checkbox', { name: /comme vu sur GitHub/ })).toBeNull();
  });
});

describe('File de fusion', () => {
  const queue = (over: object = {}) => ({
    head: HEAD,
    base: 'main',
    available: true,
    in_queue: false,
    position: null,
    state: null,
    ...over,
  });

  it('adds the PR to the queue after asking, at the head shown', async () => {
    const { calls, user } = open(`/pr/${PR}`, {
      [`GET ${API}/dev/prs/${PR}/merge-queue`]: { body: queue() },
      [`POST ${API}/dev/prs/${PR}/merge-queue`]: {
        body: { pr: devFixtures.dev.prs.find((p) => p.id === PR), merge_queue: queue({ in_queue: true, position: 1 }) },
      },
    });
    await user.click(await within(await screen.findByRole('toolbar')).findByRole('button', { name: 'Plus' }));
    await user.click(await screen.findByRole('menuitem', { name: 'Ajouter à la file de fusion' }));
    const dialog = await screen.findByRole('alertdialog');
    expect(writes(calls)).toHaveLength(0);
    await user.click(within(dialog).getByRole('button', { name: 'Ajouter à la file de fusion' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.body).toEqual({ head: HEAD, enqueued: true });
  });

  it('offers nothing where the repository has no queue', async () => {
    const { user } = open(`/pr/${PR}`, { [`GET ${API}/dev/prs/${PR}/merge-queue`]: { body: queue({ available: false }) } });
    await user.click(await within(await screen.findByRole('toolbar')).findByRole('button', { name: 'Plus' }));
    await screen.findByRole('menuitem', { name: 'Fermer la PR' });
    expect(screen.queryByRole('menuitem', { name: /file de fusion/ })).toBeNull();
  });
});

describe('Pile de PR', () => {
  it('shows the stack on the PR and opens a PR on top', async () => {
    const { calls, user } = open(`/pr/${PR}`, {
      [`GET ${API}/dev/prs/${PR}/stack`]: { body: stack() },
      [`POST ${API}/dev/prs/${PR}/stack`]: { status: 201, body: { pull: member(500) } },
    });
    const section = await screen.findByRole('region', { name: /^Pile de PR/ });
    const rows = await within(section).findAllByRole('listitem');
    expect(rows.map((row) => row.textContent)).toEqual([
      '#411 PR 411 ouverte',
      '#412 PR 412 cette PR · ouverte',
      '#413 PR 413 ouverte',
    ]);
    expect(within(section).getByRole('link', { name: /#411/ })).toHaveAttribute('href', '/lineup/pr/widgets-411-aaaaaaaa');
    await user.click(within(section).getByRole('button', { name: 'Ouvrir une PR au-dessus' }));
    const sheet = await screen.findByRole('dialog', { name: 'Ouvrir une PR au-dessus' });
    const submit = within(sheet).getByRole('button', { name: 'Ouvrir la PR' });
    expect(submit).toBeDisabled();
    await user.type(within(sheet).getByLabelText(/^Branche de la nouvelle PR/), 'feat/next');
    await user.type(within(sheet).getByLabelText('Titre'), 'feat: next');
    await user.click(submit);
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.body).toEqual({ head: HEAD, branch: 'feat/next', title: 'feat: next', description: '', draft: false });
  });

  it('says a merged base, a fork and a loop', async () => {
    open(`/pr/${PR}`, {
      [`GET ${API}/dev/prs/${PR}/stack`]: { body: stack({ base_gone: true, forks: true, cycle: true }) },
    });
    const section = await screen.findByRole('region', { name: /^Pile de PR/ });
    await within(section).findByText(/déjà fusionnée ou fermée/);
    expect(within(section).getByText(/Plusieurs PR reposent/)).toBeInTheDocument();
    expect(within(section).getByText(/se bouclent/)).toBeInTheDocument();
  });

  it('is not offered on a server without dev_pr_stacks', async () => {
    served(['dev', 'dev_pr_actions']);
    open(`/pr/${PR}`);
    await within(await screen.findByRole('region', { name: /^Conversation/ })).findByText('Rename this.');
    expect(screen.queryByRole('region', { name: /^Pile de PR/ })).toBeNull();
  });
});

describe('Résoudre après le prochain push', () => {
  it('follows a thread at the head shown and lets it go again', async () => {
    let followed = false;
    const { calls, user } = open(`/pr/${PR}`, {
      [`GET ${API}/dev/prs/${PR}/threads`]: () => ({
        body: { head: HEAD, threads: [{ comment: 'review/7', resolved: false, after_push: followed }] },
      }),
      [`POST ${API}/dev/prs/${PR}/threads/resolve-after-push`]: () => {
        followed = !followed;
        return { body: { pending: [] } };
      },
    });
    const box = await screen.findByRole('checkbox', { name: /^Résoudre le fil src\/a\.py/ });
    expect(box).not.toBeChecked();
    await user.click(box);
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.body).toEqual({ head: HEAD, comments: ['review/7'], enabled: true });
    await waitFor(() => expect(box).toBeChecked());
  });

  it('leaves a resolved thread alone', async () => {
    open(`/pr/${PR}`, {
      [`GET ${API}/dev/prs/${PR}/threads`]: { body: { head: HEAD, threads: [{ comment: 'review/7', resolved: true, after_push: false }] } },
    });
    await within(await screen.findByRole('region', { name: /^Conversation/ })).findByText('Rename this.');
    expect(screen.queryByRole('checkbox', { name: /^Résoudre le fil/ })).toBeNull();
  });
});

describe('Fusionner sans attendre', () => {
  const force = (over: Partial<ForceMerge> = {}): ForceMerge => ({
    head: HEAD,
    base: 'main',
    available: true,
    reason: null,
    bypass: true,
    unmet: [
      { code: 'checks_failed', names: ['build', 'lint'], count: 3 },
      { code: 'review_missing', names: [], count: 0 },
    ],
    ...over,
  });
  const path = `${API}/dev/prs/${PR}/force-merge`;
  const waiting = { ...devFixtures.dev, prs: devFixtures.dev.prs.map((p) => (p.id === PR ? { ...p, can_merge: false } : p)) };
  const menu = async (user: ReturnType<typeof userEvent.setup>) => {
    await user.click(await within(await screen.findByRole('toolbar')).findByRole('button', { name: 'Plus' }));
    await screen.findByRole('menuitem', { name: 'Fermer la PR' });
  };

  beforeEach(() => served(['dev', 'dev_pr_actions', 'dev_force_merge']));

  it('names what is missing, then merges at the head shown', async () => {
    const { calls, user } = open(`/pr/${PR}`, {
      [`GET ${API}/dev`]: { body: waiting },
      [`GET ${path}`]: { body: force() },
      [`POST ${path}`]: { body: { pr: { ...waiting.prs.find((p) => p.id === PR)!, status: 'merged' } } },
    });
    await menu(user);
    await user.click(await screen.findByRole('menuitem', { name: 'Fusionner sans attendre…' }));
    const dialog = await screen.findByRole('alertdialog');
    expect(dialog).toHaveTextContent('contrôles en échec (build, lint, et 1 de plus), une revue');
    expect(dialog).toHaveTextContent('en passant outre les règles de la branche');
    expect(writes(calls)).toHaveLength(0);
    await user.click(within(dialog).getByRole('button', { name: 'Fusionner quand même' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.body).toEqual({ head: HEAD, unmet: ['checks_failed', 'review_missing'], confirmed: true });
  });

  it('is not offered to who has no right, nor by an older server', async () => {
    const view = open(`/pr/${PR}`, {
      [`GET ${API}/dev`]: { body: waiting },
      [`GET ${path}`]: { body: force({ available: false, reason: 'no_right' }) },
    });
    await menu(view.user);
    expect(screen.queryByRole('menuitem', { name: 'Fusionner sans attendre…' })).toBeNull();
    view.unmount();
    served(['dev', 'dev_pr_actions']);
    const { calls, user } = open(`/pr/${PR}`, { [`GET ${API}/dev`]: { body: waiting } });
    await menu(user);
    expect(screen.queryByRole('menuitem', { name: 'Fusionner sans attendre…' })).toBeNull();
    expect(calls.some((c) => c.path === path)).toBe(false);
  });

  it('says a trusted device is needed when this browser has no passkey', async () => {
    const { user } = open(`/pr/${PR}`, {
      [`GET ${API}/dev`]: { body: waiting },
      [`GET ${path}`]: { body: force() },
      [`POST ${path}`]: { status: 403, body: { detail: 'No passkey.', code: 'no_passkey' } },
    });
    await menu(user);
    await user.click(await screen.findByRole('menuitem', { name: 'Fusionner sans attendre…' }));
    await user.click(within(await screen.findByRole('alertdialog')).getByRole('button', { name: 'Fusionner quand même' }));
    expect(await screen.findByText(/Il faut un appareil de confiance/)).toBeInTheDocument();
  });
});
