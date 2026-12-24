import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Deployment, Deployments, HeldRun } from '../../api/dev';
import { aboutStore } from '../../shared/assistant';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../test/renderApp';
import { devFixtures } from './testFixtures';
import { devWriteTiming } from './useDev';

const API = '/hub/v1';
const HEAD = 'e'.repeat(40);
const ID = 'd_1a2b3c4d';

const deployment = (over: Partial<Deployment> = {}): Deployment => ({
  id: ID,
  space: 'perso',
  url: 'https://github.com/acme/widgets/actions/runs/4242',
  owner: 'acme',
  repo: 'widgets',
  run: 4242,
  workflow: 'deploy',
  number: 31,
  branch: 'main',
  commit: 'feat: ship it',
  head: HEAD,
  actor: 'ana',
  event: 'push',
  created: '2026-12-12T09:00:00Z',
  can_approve: true,
  environments: [{ id: 7, name: 'production', url: null, can_approve: true, wait_timer: 0, reviewers: ['jane', 'team:ops'] }],
  ...over,
});

const heldRun = (over: Partial<HeldRun> = {}): HeldRun => {
  const { environments: _, ...run } = deployment();
  return {
    ...run,
    id: 'd_5e6f7a8b',
    url: 'https://github.com/acme/widgets/actions/runs/5151',
    run: 5151,
    workflow: 'tests',
    number: 8,
    branch: 'fix-typo',
    head: 'f'.repeat(40),
    actor: 'newcomer',
    event: 'pull_request',
    pr: { number: 412, title: 'Fix a typo', author: 'newcomer', url: 'https://github.com/acme/widgets/pull/412' },
    ...over,
  };
};

const listing = (items: Deployment[], canAct = true, runs: HeldRun[] = []): Deployments => ({
  runs,
  deployments: items,
  can_act: canAct,
  repos: 3,
  errors: [],
  fetched: '2026-12-12T10:00:00Z',
});

function served(features: string[]) {
  aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'], features });
}

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/dev`]: { body: devFixtures.dev },
    [`GET ${API}/dev/deployments`]: { body: listing([deployment()]) },
    ...routes,
  });
  const user = userEvent.setup();
  return { ...renderApp(path), calls, user };
}

const reviews = (calls: FetchCall[]) => calls.filter((c) => c.method === 'POST' && c.path === `${API}/dev/deployments/${ID}/review`);

beforeEach(() => {
  devWriteTiming.undoMs = 0;
  vi.stubGlobal('open', vi.fn());
  served(['dev', 'dev_deployments']);
});

afterEach(() => {
  devWriteTiming.undoMs = 5000;
  vi.unstubAllGlobals();
});

describe('Déploiements en attente', () => {
  it('lists a waiting deployment at the top of Pipelines', async () => {
    open('/run');
    const section = await screen.findByRole('region', { name: 'Déploiements en attente' });
    expect(await within(section).findByText('deploy #31')).toBeInTheDocument();
    expect(within(section).getByText('Attend ta revue')).toBeInTheDocument();
  });

  it('shows nothing on a server without dev_deployments', async () => {
    served(['dev']);
    const { calls } = open('/run');
    await screen.findByRole('heading', { level: 1 });
    expect(screen.queryByRole('region', { name: 'Déploiements en attente' })).toBeNull();
    expect(calls.some((c) => c.path === `${API}/dev/deployments`)).toBe(false);
  });

  it('approves with a comment after a sheet that names the commit', async () => {
    const { calls, user } = open(`/deployment/${ID}`, {
      [`POST ${API}/dev/deployments/${ID}/review`]: { body: { state: 'approved', environments: [7] } },
    });
    const bar = await screen.findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Approuver' }));
    const sheet = screen.getByRole('dialog', { name: 'Approuver le déploiement' });
    expect(within(sheet).getByText(/Approuver widgets · deploy vers production, au commit eeeeeee/)).toBeInTheDocument();
    await user.type(within(sheet).getByRole('textbox', { name: 'Commentaire (facultatif)' }), 'Go.');
    expect(reviews(calls)).toHaveLength(0);
    await user.click(within(sheet).getByRole('button', { name: 'Approuver' }));
    await waitFor(() => expect(reviews(calls)).toHaveLength(1));
    expect(reviews(calls)[0]!.body).toEqual({ head: HEAD, state: 'approved', comment: 'Go.', environments: [7] });
  });

  it('says who may review when the user may not, and offers no approval', async () => {
    const other = deployment({
      can_approve: false,
      environments: [{ id: 7, name: 'production', url: null, can_approve: false, wait_timer: 0, reviewers: ['jane'] }],
    });
    open(`/deployment/${ID}`, { [`GET ${API}/dev/deployments`]: { body: listing([other]) } });
    expect((await screen.findAllByText('Attend la revue de jane')).length).toBeGreaterThan(0);
    const bar = screen.getByRole('toolbar');
    expect(within(bar).queryByRole('button', { name: 'Approuver' })).toBeNull();
  });

  it('says plainly when GitHub refused the reviewer', async () => {
    const { user } = open(`/deployment/${ID}`, {
      [`POST ${API}/dev/deployments/${ID}/review`]: {
        status: 409,
        body: { detail: 'Only the reviewers these environments name may review them.', code: 'host_refused' },
      },
    });
    await user.click(within(await screen.findByRole('toolbar')).getByRole('button', { name: 'Approuver' }));
    const sheet = screen.getByRole('dialog', { name: 'Approuver le déploiement' });
    await user.click(within(sheet).getByRole('button', { name: 'Approuver' }));
    expect(await within(sheet).findByRole('alert')).toHaveTextContent('Only the reviewers');
  });
});

describe('Runs à approuver', () => {
  const routes = (runs: HeldRun[], canAct = true): MockRoutes => ({
    [`GET ${API}/dev/deployments`]: { body: listing([], canAct, runs) },
  });
  const approvals = (calls: FetchCall[]) => calls.filter((c) => c.path.endsWith('/approve-run'));

  it('lists a held run in Pipelines', async () => {
    open('/run', routes([heldRun()]));
    const section = await screen.findByRole('region', { name: 'Runs à approuver' });
    expect(within(section).getByText('tests #8')).toBeInTheDocument();
    expect(within(section).getByText('Attend ton accord pour démarrer')).toBeInTheDocument();
  });

  it('approves it after a warning that names the commit', async () => {
    const { calls, user } = open('/deployment/d_5e6f7a8b', {
      ...routes([heldRun()]),
      [`POST ${API}/dev/deployments/d_5e6f7a8b/approve-run`]: { body: { approved: true } },
    });
    await user.click(within(await screen.findByRole('toolbar')).getByRole('button', { name: 'Approuver et lancer' }));
    const dialog = await screen.findByRole('alertdialog', { name: /Lancer tests pour widgets #412, au commit fffffff/ });
    expect(within(dialog).getByText(/s’exécutera dans tes GitHub Actions/)).toBeInTheDocument();
    expect(approvals(calls)).toHaveLength(0);
    await user.click(within(dialog).getByRole('button', { name: 'Approuver et lancer' }));
    await waitFor(() => expect(approvals(calls)).toHaveLength(1));
    expect(approvals(calls)[0]!.body).toEqual({ head: 'f'.repeat(40) });
  });

  it('approves every held run of a PR from the PR', async () => {
    const { calls, user } = open('/pr/widgets-412-117f2240', {
      ...routes([heldRun(), heldRun({ id: 'd_00000001', workflow: 'lint' }), heldRun({ id: 'd_00000002', can_approve: false })]),
      [`POST ${API}/dev/deployments/d_5e6f7a8b/approve-run`]: { body: { approved: true } },
      [`POST ${API}/dev/deployments/d_00000001/approve-run`]: { body: { approved: true } },
    });
    expect(await screen.findByText('2 runs de cette PR attendent ton accord pour démarrer.')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Approuver et lancer' }));
    const dialog = await screen.findByRole('alertdialog', { name: /Lancer 2 runs/ });
    await user.click(within(dialog).getByRole('button', { name: 'Approuver et lancer' }));
    await waitFor(() => expect(approvals(calls)).toHaveLength(2));
  });

  it('offers no approval to who cannot write, or with the actions off', async () => {
    const view = open('/deployment/d_5e6f7a8b', routes([heldRun({ can_approve: false })]));
    expect((await screen.findAllByText(/quelqu’un qui peut écrire/)).length).toBeGreaterThan(0);
    expect(screen.queryByRole('button', { name: 'Approuver et lancer' })).toBeNull();
    view.unmount();
    open('/deployment/d_5e6f7a8b', routes([heldRun()], false));
    await screen.findByText(/actions sur GitHub sont coupées/);
    expect(screen.queryByRole('button', { name: 'Approuver et lancer' })).toBeNull();
  });
});

describe('Un run qui attend, sur sa page', () => {
  const run = devFixtures.dev.builds.find((b) => b.host === 'github')!;

  it('leads to the review of its deployment, or approves it there', async () => {
    const view = open(`/run/${run.id}`, {
      [`GET ${API}/dev/builds/${run.id}`]: { body: { build: run, steps: [], steps_available: false, live: false } },
      [`GET ${API}/dev/deployments`]: { body: listing([deployment({ url: run.url })]) },
    });
    await screen.findByText('Ce run attend la revue d’un déploiement.');
    await view.user.click(screen.getByRole('button', { name: 'Voir' }));
    expect(await screen.findByText('Ce déploiement attend ta revue.')).toBeInTheDocument();
    view.unmount();
    open(`/run/${run.id}`, {
      [`GET ${API}/dev/builds/${run.id}`]: { body: { build: run, steps: [], steps_available: false, live: false } },
      [`GET ${API}/dev/deployments`]: { body: listing([], true, [heldRun({ url: run.url })]) },
    });
    await screen.findByText('Ce run attend ton accord pour démarrer.');
    expect(screen.getByRole('button', { name: 'Approuver et lancer' })).toBeEnabled();
  });
});
