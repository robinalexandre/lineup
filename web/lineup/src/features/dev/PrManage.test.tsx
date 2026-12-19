import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Conversation } from '../../api/dev';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../test/renderApp';
import { orderThreads, threadsOf } from './PrConversation';
import { devFixtures } from './testFixtures';
import { devWriteTiming } from './useDev';

const PR = 'widgets-412-117f2240';
const API = '/hub/v1';
const HEAD = 'c'.repeat(40);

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


function served(features: string[]) {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features });
}

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/dev`]: { body: devFixtures.dev },
    [`GET ${API}/dev/prs/${PR}/conversation`]: {
      body: talk({ title: 'feat: dials', description: 'Adds dials.', reviewers: ['sam'] }),
    },
    ...routes,
  });
  const user = userEvent.setup();
  return { ...renderApp(path), calls, user };
}

// The PR is marked read a moment after it shows: not what these tests are about.
const writes = (calls: FetchCall[]) => calls.filter((c) => c.method !== 'GET' && !c.path.endsWith('/read'));

beforeEach(() => {
  devWriteTiming.undoMs = 0;
  vi.stubGlobal('open', vi.fn());
  served(['dev', 'dev_pr_actions', 'dev_pr_manage']);
});

afterEach(() => {
  devWriteTiming.undoMs = 5000;
  vi.unstubAllGlobals();
});

describe('Relecteurs, titre et description', () => {
  it('says who is asked to review', async () => {
    open(`/pr/${PR}`);
    const section = await screen.findByRole('region', { name: /^Conversation/ });
    await within(section).findByText('Relecteurs demandés : sam');
  });

  it('asks a reviewer and stops asking another, at the head shown', async () => {
    const { calls, user } = open(`/pr/${PR}`, {
      [`POST ${API}/dev/prs/${PR}/reviewers`]: {
        body: { pr: devFixtures.dev.prs.find((p) => p.id === PR), reviewers: ['jo'] },
      },
    });
    await within(await screen.findByRole('region', { name: /^Conversation/ })).findByText('Text of review/2');
    await user.click(within(screen.getByRole('toolbar')).getByRole('button', { name: 'Plus' }));
    await user.click(await screen.findByRole('menuitem', { name: 'Demander ou retirer des relecteurs' }));
    const sheet = await screen.findByRole('dialog', { name: 'Relecteurs sur GitHub' });
    await user.click(within(sheet).getByRole('checkbox', { name: 'Ne plus demander à sam' }));
    await user.type(within(sheet).getByLabelText(/^Demander une revue à/), '@jo, Kit');
    expect(writes(calls)).toHaveLength(0);
    await user.click(within(sheet).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.body).toEqual({ head: HEAD, add: ['jo', 'Kit'], remove: ['sam'] });
  });

  it('refuses a login that cannot exist before asking the server', async () => {
    const { calls, user } = open(`/pr/${PR}`);
    await within(await screen.findByRole('region', { name: /^Conversation/ })).findByText('Text of review/2');
    await user.click(within(screen.getByRole('toolbar')).getByRole('button', { name: 'Plus' }));
    await user.click(await screen.findByRole('menuitem', { name: 'Demander ou retirer des relecteurs' }));
    const sheet = await screen.findByRole('dialog', { name: 'Relecteurs sur GitHub' });
    await user.type(within(sheet).getByLabelText(/^Demander une revue à/), 'no/slash');
    expect(within(sheet).getByRole('button', { name: 'Enregistrer' })).toBeDisabled();
    expect(writes(calls)).toHaveLength(0);
  });

  it('edits the title and sends only what changed', async () => {
    const { calls, user } = open(`/pr/${PR}`, {
      [`POST ${API}/dev/prs/${PR}/edit`]: {
        body: { pr: devFixtures.dev.prs.find((p) => p.id === PR), title: 'feat: knobs', description: 'Adds dials.' },
      },
    });
    await within(await screen.findByRole('region', { name: /^Conversation/ })).findByText('Text of review/2');
    await user.click(within(screen.getByRole('toolbar')).getByRole('button', { name: 'Plus' }));
    await user.click(await screen.findByRole('menuitem', { name: 'Modifier le titre et la description' }));
    const sheet = await screen.findByRole('dialog', { name: 'Modifier sur GitHub' });
    expect(within(sheet).getByRole('button', { name: 'Enregistrer' })).toBeDisabled();
    const title = within(sheet).getByLabelText('Titre');
    expect(title).toHaveValue('feat: dials');
    expect(within(sheet).getByLabelText('Description')).toHaveValue('Adds dials.');
    await user.clear(title);
    await user.type(title, 'feat: knobs');
    await user.click(within(sheet).getByRole('button', { name: 'Enregistrer' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.body).toEqual({ head: HEAD, title: 'feat: knobs' });
  });

  it('leaves a description the server did not hand over alone', async () => {
    const { user } = open(`/pr/${PR}`, {
      [`GET ${API}/dev/prs/${PR}/conversation`]: { body: talk({ title: 'feat: dials', description: null }) },
    });
    await within(await screen.findByRole('region', { name: /^Conversation/ })).findByText('Text of review/2');
    await user.click(within(screen.getByRole('toolbar')).getByRole('button', { name: 'Plus' }));
    await user.click(await screen.findByRole('menuitem', { name: 'Modifier le titre et la description' }));
    const sheet = await screen.findByRole('dialog', { name: 'Modifier sur GitHub' });
    expect(within(sheet).getByLabelText('Description')).toBeDisabled();
    expect(within(sheet).getByText(/trop longue ou contient une clé/)).toBeInTheDocument();
  });

  it('offers none of it on a server without dev_pr_manage', async () => {
    served(['dev', 'dev_pr_actions']);
    const { user } = open(`/pr/${PR}`);
    await within(await screen.findByRole('region', { name: /^Conversation/ })).findByText('Text of review/2');
    await user.click(within(screen.getByRole('toolbar')).getByRole('button', { name: 'Plus' }));
    await screen.findByRole('menuitem', { name: 'Fermer la PR' });
    expect(screen.queryByRole('menuitem', { name: 'Modifier le titre et la description' })).toBeNull();
    expect(screen.queryByRole('menuitem', { name: 'Demander ou retirer des relecteurs' })).toBeNull();
  });
});

describe('Relancer les jobs en échec', () => {
  const RUN = 'b_4e54e345';
  const routes = (): MockRoutes => ({
    [`GET ${API}/dev/builds/${RUN}`]: { body: { ...devFixtures.buildNoSteps, build: devFixtures.dev.builds[3] } },
    [`POST ${API}/dev/builds/${RUN}/rerun`]: {
      status: 202,
      body: { build: { ...devFixtures.dev.builds[3], status: 'queued' } },
    },
  });

  it('re-runs only the failed jobs of a failed run, after asking', async () => {
    const { calls, user } = open(`/run/${RUN}`, routes());
    const bar = await screen.findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(await screen.findByRole('menuitem', { name: 'Relancer les jobs en échec' }));
    const dialog = screen.getByRole('alertdialog', { name: /Relancer seulement les jobs en échec de/ });
    expect(writes(calls)).toHaveLength(0);
    await user.click(within(dialog).getByRole('button', { name: 'Relancer les jobs en échec' }));
    await waitFor(() => expect(writes(calls)).toHaveLength(1));
    expect(writes(calls)[0]!.path).toBe(`${API}/dev/builds/${RUN}/rerun`);
    expect(writes(calls)[0]!.body).toEqual({ failed_only: true });
  });

  it('is not offered on a server without dev_pr_manage', async () => {
    served(['dev', 'dev_pr_actions']);
    const { user } = open(`/run/${RUN}`, routes());
    const bar = await screen.findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await screen.findByRole('menuitem', { name: /^Diagnostiquer/ });
    expect(screen.queryByRole('menuitem', { name: 'Relancer les jobs en échec' })).toBeNull();
  });
});
