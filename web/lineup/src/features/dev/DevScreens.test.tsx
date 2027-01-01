import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type FetchCall, type MockRoutes } from '../../test/renderApp';
import { devFixtures } from './testFixtures';
import { devWriteTiming } from './useDev';

const NBSP = ' ';
const NNBSP = ' ';
const PR = 'widgets-412-117f2240';
const API = '/hub/v1';

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/dev`]: { body: devFixtures.dev },
    ...routes,
  });
  const user = userEvent.setup();
  const view = renderApp(path);
  return { ...view, calls, user };
}

const writes = (calls: FetchCall[]) => calls.filter((call) => call.method !== 'GET');
/** Text with its no-break spaces kept (testing-library folds them into plain ones). */
const hasText = (element: Element, text: string) => expect(element.textContent ?? '').toContain(text);
const showsText = (element: () => Element, text: string) => waitFor(() => hasText(element(), text));
const detail = () => document.querySelector<HTMLElement>('.list-detail__detail')!;
const list = () => document.querySelector<HTMLElement>('.list-detail__list')!;

/** The day the fixtures were taken: what the screens show must not move with today's date. */
const NOW = new Date('2026-11-26T14:35:00Z');

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  devWriteTiming.undoMs = 0;
  vi.stubGlobal('open', vi.fn());
});

afterEach(() => {
  vi.useRealTimers();
  devWriteTiming.undoMs = 5000;
  vi.unstubAllGlobals();
});

describe('Pull requests', () => {
  it('shows the sections of the native app, in order, grouped by repo', async () => {
    open('/pr');
    const attention = await screen.findByRole('region', { name: 'À toi' });
    expect(within(attention).getByText('shop-api')).toBeInTheDocument();
    expect(within(attention).getByText('widgets')).toBeInTheDocument();
    const titles = screen.getAllByRole('region').map((region) => region.getAttribute('aria-labelledby'));
    expect(titles).toEqual([
      'dev-section-attention',
      'dev-section-review',
      'dev-section-others',
      'dev-section-ready',
      'dev-section-parked',
      'dev-section-recent',
    ]);
    expect(screen.getByRole('region', { name: 'Approuvées, en attente de fusion' })).toHaveTextContent('2 prêtes à fusionner');
    // De côté and the recent ones start folded.
    expect(within(screen.getByRole('region', { name: /De côté/ })).queryAllByRole('link')).toHaveLength(0);
    expect(within(screen.getByRole('region', { name: /Fusionnées ou fermées/ })).queryAllByRole('link')).toHaveLength(0);
  });

  it('folds a repo group, keeps its name and count, and remembers it on the device', async () => {
    window.localStorage.removeItem('lineup.dev.groups.collapsed');
    const { user } = open('/pr');
    const attention = await screen.findByRole('region', { name: /À toi/ });
    const group = within(attention).getByRole('button', { name: /Dépôt shop-api/ });
    expect(group).toHaveAttribute('aria-expanded', 'true');
    const rows = within(attention).getAllByRole('link').length;
    await user.click(group);
    expect(group).toHaveAttribute('aria-expanded', 'false');
    expect(group).toHaveTextContent('shop-api');
    expect(within(attention).getAllByRole('link').length).toBeLessThan(rows);
    expect(window.localStorage.getItem('lineup.dev.groups.collapsed')).toContain('prs|attention|shop-api');
    await user.click(group);
    expect(within(attention).getAllByRole('link')).toHaveLength(rows);
    window.localStorage.removeItem('lineup.dev.groups.collapsed');
  });

  it('marks Azure DevOps rows, unread ones, the CI state, conflicts and votes', async () => {
    const { user } = open('/pr');
    const attention = await screen.findByRole('region', { name: /À toi/ });
    const ado = within(attention).getByRole('link', { name: /Paginate the order history/ });
    expect(ado).toHaveTextContent('Azure DevOps');
    expect(ado).toHaveTextContent('CI à relancer');
    expect(ado).toHaveTextContent('1 approbation');
    const unread = within(attention).getByRole('link', { name: /Search the products by reference/ });
    expect(within(unread).getByRole('img', { name: 'non lue' })).toBeInTheDocument();
    expect(unread).toHaveTextContent('Commentaire de Jane Doe');
    const importer = within(attention).getByRole('link', { name: /read the statement dates/ });
    expect(importer).toHaveTextContent('CI à réparer');
    expect(importer).toHaveAttribute('href', `/lineup/pr/${PR}`);
    await user.click(screen.getByRole('button', { name: /De côté/ }));
    const parked = within(screen.getByRole('region', { name: /De côté/ })).getByRole('link');
    expect(parked).toHaveTextContent('Conflit à résoudre');
    expect(parked).toHaveTextContent('en attente de la décision produit');
    // Review requests are rows of À relire, leading to their own detail.
    const review = within(screen.getByRole('region', { name: /À relire/ })).getByRole('link', { name: /haptic feedback/ });
    expect(review).toHaveAttribute('href', '/lineup/review/acme-gadgets-78');
  });

  it('filters to unread PRs, and says so when nothing is left', async () => {
    const { user } = open('/pr');
    await screen.findByRole('region', { name: /À toi/ });
    await user.click(screen.getByRole('button', { name: 'Filtrer' }));
    await user.click(screen.getByRole('menuitemcheckbox', { name: 'Non lues seulement' }));
    expect(screen.getByRole('button', { name: 'Filtrer, filtres actifs' })).toBeInTheDocument();
    expect(screen.queryByRole('region', { name: /En attente des autres/ })).toBeNull();
    await user.click(screen.getByRole('button', { name: 'Filtrer, filtres actifs' }));
    await user.click(screen.getByRole('menuitemcheckbox', { name: 'shop-api' }));
    await user.click(screen.getByRole('button', { name: 'Filtrer, filtres actifs' }));
    await user.click(screen.getByRole('menuitemcheckbox', { name: 'Azure DevOps' }));
    expect(screen.getAllByRole('region').map((r) => r.getAttribute('aria-labelledby'))).toEqual(['dev-section-attention', 'dev-section-review']);
  });

  it('says when no PR is followed', async () => {
    open('/pr', { [`GET ${API}/dev`]: { body: devFixtures.devEmpty } });
    expect(await screen.findByText('Aucune PR suivie.')).toBeInTheDocument();
    expect(screen.getByText('Les PR ouvertes avec un agent de code apparaissent ici.')).toBeInTheDocument();
  });

  it('shows the failure with Réessayer, then the list once it answers', async () => {
    let fail = true;
    const { user } = open('/pr', {
      [`GET ${API}/dev`]: () => (fail ? { status: 500, body: { detail: 'boom', code: 'internal' } } : { body: devFixtures.dev }),
    });
    expect(await screen.findByText('Le serveur ne répond pas.')).toBeInTheDocument();
    fail = false;
    await user.click(within(list()).getByRole('button', { name: 'Réessayer' }));
    expect(await screen.findByRole('region', { name: /À toi/ })).toBeInTheDocument();
  });

  it('ends on one freshness chip per host', async () => {
    open('/pr');
    await screen.findByRole('region', { name: /À toi/ });
    const foot = list().querySelector('.dev-list__foot')!;
    expect(foot.textContent).toContain('GitHub');
    expect(foot.textContent).toContain('Azure DevOps');
  });
});

describe('PR detail', () => {
  it('lands on the deep link with header, state, news, CI, votes, description and infos', async () => {
    open(`/pr/${PR}`);
    const pane = detail();
    expect(await within(pane).findByRole('heading', { level: 1, name: 'fix(importer): read the statement dates in Europe/Paris' })).toBeInTheDocument();
    expect(pane).toHaveTextContent('fix/importer/paris-dates → main');
    expect(within(pane).getByText('GitHub')).toBeInTheDocument();
    expect(pane.querySelector('.dev-chips')).toHaveTextContent('ouverte par toi');
    expect(pane.querySelector('.dev-state')).toHaveTextContent('CI à réparer.');
    const news = within(pane).getByRole('region', { name: 'Nouveautés (7)' });
    expect(within(news).getByText('Could you rename parse_day to parse_local_day?')).toBeInTheDocument();
    expect(within(news).getByText('build réussi → échoué')).toBeInTheDocument();
    expect(within(news).getByText('(bot)')).toBeInTheDocument();
    const ci = within(pane).getByRole('region', { name: 'CI' });
    expect(ci).toHaveTextContent('CI échouée');
    expect(within(ci).getByRole('link', { name: /^build, échoué, requise/ })).toHaveAttribute('href', `/lineup/pr/${PR}?check=build`);
    expect(within(ci).getByRole('link', { name: /^lint, réussi, requise/ })).toHaveAttribute('href', `/lineup/pr/${PR}?check=lint`);
    expect(within(pane).getByRole('region', { name: 'Votes (1)' })).toHaveTextContent('bob');
    expect(within(pane).getByRole('region', { name: 'Votes (1)' })).toHaveTextContent('a approuvé');
    expect(within(pane).getByRole('region', { name: 'Description' })).toHaveTextContent('They are now read in Europe/Paris');
    expect(within(pane).getByRole('region', { name: 'Infos' })).toHaveTextContent('Vérifiée');
    // The row in the list is the selected one.
    expect(within(list()).getByRole('link', { name: /read the statement dates/ })).toHaveAttribute('aria-current', 'true');
  });

  it('names the sessions working on the PR, on its row and in its header', async () => {
    const dev = clone(devFixtures.dev);
    const session = (id: string) => ({
      id,
      machine: 'mac',
      title: 'Fix the importer',
      branch: 'fix/importer/paris-dates',
      kind: 'interactive',
      last_at: '2026-11-26T14:00:00Z',
      open: false,
      state: null,
    });
    dev.prs.find((pr) => pr.id === PR)!.sessions = [session('3f2a9c1e-0000-4000-8000-000000000002'), session('3f2a9c1e-0000-4000-8000-000000000001')];
    open(`/pr/${PR}`, { [`GET ${API}/dev`]: { body: dev } });
    const chip = await within(detail()).findByRole('link', { name: '2 sessions' });
    expect(chip).toHaveAttribute('href', '/lineup/session/3f2a9c1e-0000-4000-8000-000000000002');
    expect(within(list()).getByRole('link', { name: /read the statement dates/ })).toHaveTextContent('2 sessions');
  });

  it('marks the PR read 1.5 s after it shows, and keeps the news on screen', async () => {
    const { calls } = open(`/pr/${PR}`, { [`POST ${API}/dev/prs/${PR}/read`]: { body: { pr: { ...devFixtures.dev.prs[4], unread: 0, changes: [] } } } });
    await within(detail()).findByRole('region', { name: 'Nouveautés (7)' });
    await waitFor(() => expect(writes(calls).map((c) => `${c.method} ${c.path}`)).toEqual([`POST ${API}/dev/prs/${PR}/read`]));
    expect(writes(calls)[0]!.headers.get('Idempotency-Key')).toMatch(/\S+/);
    expect(within(detail()).getByRole('region', { name: 'Nouveautés (7)' })).toBeInTheDocument();
  });

  it('acknowledges from the bar behind an undo toast, with an Idempotency-Key', async () => {
    const { calls, user } = open(`/pr/${PR}`, { [`PUT ${API}/dev/prs/${PR}/ack`]: { body: devFixtures.prAcked } });
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Masquer pour l’instant' }));
    expect(await screen.findByText('widgets #412 masquée')).toBeInTheDocument();
    await waitFor(() => expect(writes(calls).some((c) => c.method === 'PUT')).toBe(true));
    const ack = writes(calls).find((c) => c.method === 'PUT')!;
    expect(ack.path).toBe(`${API}/dev/prs/${PR}/ack`);
    expect(ack.body).toEqual({});
    expect(ack.headers.get('Idempotency-Key')).toMatch(/\S+/);
  });

  it('drops the write when "Annuler" is pressed', async () => {
    devWriteTiming.undoMs = 60_000;
    const { calls, user } = open(`/pr/${PR}`);
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Masquer pour l’instant' }));
    await user.click(await screen.findByRole('button', { name: 'Annuler' }));
    expect(writes(calls).filter((c) => c.method === 'PUT')).toHaveLength(0);
    expect(detail().querySelector('.dev-state')).toHaveTextContent('CI à réparer.');
  });

  it('acknowledges until a date with a note and a reminder', async () => {
    const { calls, user } = open(`/pr/${PR}`, { [`PUT ${API}/dev/prs/${PR}/ack`]: { body: devFixtures.prAcked } });
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(screen.getByRole('menuitem', { name: /Masquer avec une date/ }));
    const sheet = screen.getByRole('dialog', { name: 'Masquer pour l’instant' });
    await user.click(within(sheet).getByLabelText('Jusqu’à une date'));
    const day = within(sheet).getByLabelText('Jusqu’au');
    await user.clear(day);
    await user.type(day, '2026-12-02');
    await user.type(within(sheet).getByLabelText('Note'), 'après la démo');
    await user.click(within(sheet).getByLabelText('Créer aussi un rappel'));
    const at = within(sheet).getByLabelText('Le');
    await user.clear(at);
    await user.type(at, '2026-12-01T09:30');
    await user.click(within(sheet).getByRole('button', { name: 'Masquer pour l’instant' }));
    await waitFor(() => expect(writes(calls).some((c) => c.method === 'PUT')).toBe(true));
    expect(writes(calls).find((c) => c.method === 'PUT')!.body).toEqual({
      until: '2026-12-02',
      note: 'après la démo',
      remind: { on: '2026-12-01 09:30' },
    });
  });

  it('merges after a confirmation that names the PR and its target', async () => {
    const id = 'widgets-433-f14854f9';
    const { calls, user } = open(`/pr/${id}`, {
      [`POST ${API}/dev/prs/${id}/merge`]: { body: { pr: { ...devFixtures.dev.prs[11], status: 'merged' } } },
    });
    const bar = await within(detail()).findByRole('toolbar');
    // The next step shows once, in the state card under what the PR waits for.
    expect(within(bar).queryByRole('button', { name: 'Fusionner' })).toBeNull();
    const merge = within(detail()).getByRole('button', { name: 'Fusionner' });
    expect(merge.closest('.dev-state')).not.toBeNull();
    await user.click(merge);
    const dialog = screen.getByRole('alertdialog', { name: `Fusionner widgets #433 dans main${NNBSP}?` });
    expect(writes(calls)).toHaveLength(0);
    await user.click(within(dialog).getByRole('button', { name: 'Fusionner' }));
    await waitFor(() => expect(writes(calls).map((c) => c.path)).toEqual([`${API}/dev/prs/${id}/merge`]));
    expect(writes(calls)[0]!.headers.get('Idempotency-Key')).toMatch(/\S+/);
    expect(await screen.findByText('widgets #433 fusionnée')).toBeInTheDocument();
  });

  it('offers to diagnose a failed CI from the state card', async () => {
    const { user } = open(`/pr/${PR}`);
    const next = await within(detail()).findByRole('button', { name: 'Diagnostiquer avec un agent…' });
    expect(next.closest('.dev-state')).not.toBeNull();
    await user.click(next);
    expect(await screen.findByRole('dialog')).toBeInTheDocument();
  });

  it('reruns one check from its CI row, after asking', async () => {
    const { calls, user } = open(`/pr/${PR}`, { [`POST ${API}/dev/prs/${PR}/checks/rerun`]: { status: 202, body: { pr: devFixtures.dev.prs[4] } } });
    const ci = await within(detail()).findByRole('region', { name: 'CI' });
    await user.click(within(ci).getByRole('button', { name: 'Relancer build' }));
    await user.click(within(screen.getByRole('alertdialog', { name: `Relancer build sur widgets #412${NNBSP}?` })).getByRole('button', { name: 'Relancer' }));
    await waitFor(() => expect(writes(calls).find((c) => c.path.endsWith('/checks/rerun'))?.body).toEqual({ name: 'build' }));
  });

  it('shows GitHub’s refusal as its answer', async () => {
    const id = 'widgets-433-f14854f9';
    const { user } = open(`/pr/${id}`, { [`POST ${API}/dev/prs/${id}/merge`]: { status: 409, body: devFixtures.errorHostRefused } });
    await user.click(await within(detail()).findByRole('button', { name: 'Fusionner' }));
    await user.click(within(screen.getByRole('alertdialog')).getByRole('button', { name: 'Fusionner' }));
    await showsText(
      () => document.querySelector('.toast-region')!,
      `GitHub a refusé${NNBSP}: Not ready to merge: GitHub shows it waiting for changes from us.`,
    );
  });

  it('stops watching and leaves the detail', async () => {
    const { calls, user, router } = open(`/pr/${PR}`, { [`DELETE ${API}/dev/prs/${PR}`]: { status: 204 } });
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(screen.getByRole('menuitem', { name: /Ne plus suivre/ }));
    await waitFor(() => expect(writes(calls).map((c) => `${c.method} ${c.path}`)).toContain(`DELETE ${API}/dev/prs/${PR}`));
    expect(router.state.location.pathname).toBe('/lineup/pr');
  });

  it('opens the PR on its host in a new tab', async () => {
    const { user } = open('/pr/widgets-431-5f4f267c');
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Ouvrir' }));
    expect(window.open).toHaveBeenCalledWith('https://github.com/acme/widgets/pull/431', '_blank', 'noopener,noreferrer');
  });
});

describe('PR detail on a phone', () => {
  it('shows the next step once, as the button of the bar at the bottom', async () => {
    vi.spyOn(window, 'matchMedia').mockImplementation(
      (query: string) =>
        ({
          matches: query === '(max-width: 760px)',
          media: query,
          addEventListener: () => undefined,
          removeEventListener: () => undefined,
        }) as unknown as MediaQueryList,
    );
    open('/pr/widgets-433-f14854f9');
    const merge = await screen.findByRole('button', { name: 'Fusionner' });
    expect(merge.closest('.bottom-bar')).not.toBeNull();
    expect(screen.getAllByRole('button', { name: 'Fusionner' })).toHaveLength(1);
    vi.mocked(window.matchMedia).mockRestore();
  });
});

describe('Azure DevOps PRs', () => {
  it('keeps approve, merge and rerun on the host', async () => {
    const id = 'shop-api-77-4dfef293';
    const dev = clone(devFixtures.dev);
    // Even a Azure DevOps PR the server marked as mergeable offers nothing the server cannot do.
    Object.assign(dev.prs[0]!, { can_merge: true, host_actions: true, waiting_code: 'merge' });
    dev.prs[0]!.checks[0]!.can_rerun = true;
    dev.prs[0]!.checks[0]!.state = 'failed';
    const { user } = open(`/pr/${id}`, { [`GET ${API}/dev`]: { body: dev } });
    const bar = await within(detail()).findByRole('toolbar');
    expect(within(bar).queryByRole('button', { name: 'Fusionner' })).toBeNull();
    hasText(detail(), `Approuver, fusionner et relancer${NNBSP}: depuis Azure DevOps uniquement.`);
    expect(within(detail()).queryByRole('button', { name: /^Relancer/ })).toBeNull();
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    const menu = screen.getByRole('menu');
    expect(within(menu).getByRole('menuitem', { name: /Ouvrir dans Azure DevOps/ })).toBeInTheDocument();
    expect(within(menu).queryByRole('menuitem', { name: /Approuver/ })).toBeNull();
    expect(within(menu).queryByRole('menuitem', { name: /Relancer/ })).toBeNull();
    // What only writes to the sync repo still works.
    expect(within(menu).getByRole('menuitem', { name: /Masquer avec une date/ })).toBeInTheDocument();
    expect(within(menu).getByRole('menuitem', { name: /Mettre de côté…/ })).toBeInTheDocument();
    expect(within(menu).getByRole('menuitem', { name: /Ne plus suivre/ })).toBeInTheDocument();
  });

  it('says a Azure DevOps check’s detail is read in Azure DevOps, without asking GitHub', async () => {
    const id = 'shop-api-77-4dfef293';
    const { calls } = open(`/pr/${id}?check=build-validation`);
    await showsText(detail, `Azure DevOps n’est relevé que par un ordinateur${NNBSP}: le détail de ce contrôle se lit dans Azure DevOps.`);
    expect(calls.some((c) => c.path.includes('/checks/'))).toBe(false);
    expect(within(detail()).getByRole('button', { name: 'Ouvrir dans Azure DevOps' })).toBeInTheDocument();
  });
});

describe('Check screen', () => {
  it('shows the steps with their marks and durations, the failed one first in mind, and its log', async () => {
    const { user } = open(`/pr/${PR}?check=build`, { [`GET ${API}/dev/prs/${PR}/checks/build`]: { body: devFixtures.checkJob } });
    const pane = detail();
    await showsText(() => pane.querySelector('.dev-state')!, `Échoué à l’étape «${NNBSP}Run pytest -q${NNBSP}».`);
    const steps = within(pane).getByRole('region', { name: 'Étapes (7)' });
    const items = within(steps).getAllByRole('listitem');
    expect(items).toHaveLength(7);
    const failed = items.find((item) => item.getAttribute('aria-current') === 'step')!;
    expect(failed).toHaveTextContent('Run pytest -q');
    expect(failed).toHaveTextContent('échouée');
    expect(failed.textContent).toContain(`5${NBSP}s`);
    expect(items[4]).toHaveTextContent('ignorée');
    const log = within(pane).getByRole('region', { name: 'Journal' });
    hasText(log, `Lignes de l’étape «${NNBSP}Run pytest -q${NNBSP}»`);
    const pre = log.querySelector('pre')!;
    expect(pre.textContent).toContain('AssertionError: assert datetime.date(2026, 26, 11)');
    await user.click(within(log).getByRole('button', { name: 'Copier' }));
    expect(await navigator.clipboard.readText()).toBe(devFixtures.checkJob.log!.text);
    expect(await screen.findByText('Journal copié')).toBeInTheDocument();
    expect(within(pane).getByRole('button', { name: 'Ouvrir sur GitHub' })).toBeInTheDocument();
    expect(within(pane).getByRole('link', { name: 'Revenir à widgets #412' })).toHaveAttribute('href', `/lineup/pr/${PR}`);
  });

  it('opens from the PR’s CI row', async () => {
    const { user } = open(`/pr/${PR}`, { [`GET ${API}/dev/prs/${PR}/checks/lint`]: { body: devFixtures.checkJobPassed } });
    const ci = await within(detail()).findByRole('region', { name: 'CI' });
    await user.click(within(ci).getByRole('link', { name: /^lint/ }));
    await showsText(() => detail().querySelector('.dev-state')!, `Réussi en 2${NBSP}min${NBSP}41.`);
    expect(within(detail()).queryByRole('region', { name: 'Journal' })).toBeNull();
  });

  it('offers to retry when the job cannot be read', async () => {
    open(`/pr/${PR}?check=build`, { [`GET ${API}/dev/prs/${PR}/checks/build`]: { status: 502, body: { detail: 'x', code: 'upstream' } } });
    expect(await within(detail()).findByText('GitHub ne répond pas.')).toBeInTheDocument();
    expect(within(detail()).getByRole('button', { name: 'Réessayer' })).toBeInTheDocument();
  });
});

describe('Revues, pipelines, issues', () => {
  it('approves a review request after asking, then shows the PR', async () => {
    const { calls, user, router } = open('/review/acme-gadgets-78', {
      [`POST ${API}/dev/prs/acme-gadgets-78/approve`]: { body: devFixtures.reviewTracked },
    });
    const bar = await within(detail()).findByRole('toolbar');
    expect(detail()).toHaveTextContent('Ta revue est demandée.');
    await user.click(within(bar).getByRole('button', { name: 'Approuver' }));
    await user.click(within(screen.getByRole('alertdialog', { name: `Approuver gadgets #78${NNBSP}?` })).getByRole('button', { name: 'Approuver' }));
    await waitFor(() => expect(router.state.location.pathname).toBe('/lineup/pr/gadgets-78-f8329462'));
    expect(writes(calls).map((c) => c.path)).toEqual([`${API}/dev/prs/acme-gadgets-78/approve`]);
  });

  it('shows a Azure DevOps review request with "Ouvrir dans Azure DevOps" and no Approuver', async () => {
    open('/review/Shop-shop-api-81');
    const bar = await within(detail()).findByRole('toolbar');
    expect(within(bar).getByRole('button', { name: 'Ouvrir dans Azure DevOps' })).toBeInTheDocument();
    expect(within(bar).queryByRole('button', { name: 'Approuver' })).toBeNull();
  });

  it('lists the runs and opens one with its steps; a failed step shows its error lines', async () => {
    open('/run/b_29e80fbb', { [`GET ${API}/dev/builds/b_29e80fbb`]: { body: devFixtures.build } });
    const row = await within(list()).findByRole('link', { name: /Deploy shop-api/, current: true });
    expect(row).toHaveTextContent('masqué');
    const pane = detail();
    expect(within(pane).getByRole('heading', { level: 1, name: 'Deploy shop-api' })).toBeInTheDocument();
    expect(pane).toHaveTextContent(/Masqué jusqu’au 2 déc\.(?: 2026)? · connu, ticket ouvert/);
    expect(await within(pane).findByText('3 tests failed')).toBeInTheDocument();
    hasText(pane, `Relancer${NNBSP}: depuis Azure DevOps uniquement.`);
    expect(within(within(pane).getByRole('toolbar')).queryByRole('button', { name: 'Relancer' })).toBeNull();
  });

  it('reruns a GitHub run after asking', async () => {
    const { calls, user } = open('/run/b_4e54e345', {
      [`GET ${API}/dev/builds/b_4e54e345`]: { body: { ...devFixtures.buildNoSteps, build: devFixtures.dev.builds[3] } },
      [`POST ${API}/dev/builds/b_4e54e345/rerun`]: { status: 202, body: { build: { ...devFixtures.dev.builds[3], status: 'queued' } } },
    });
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Relancer' }));
    await user.click(within(screen.getByRole('alertdialog', { name: `Relancer Tests 500${NNBSP}?` })).getByRole('button', { name: 'Relancer' }));
    await waitFor(() => expect(writes(calls).map((c) => c.path)).toEqual([`${API}/dev/builds/b_4e54e345/rerun`]));
  });

  it('lists the issues with their labels and stops following one', async () => {
    const { calls, user } = open('/issue/acme-widgets-10', {
      [`POST ${API}/dev/issues/acme-widgets-10/read`]: { body: { issue: { ...devFixtures.dev.issues[1], unread: 0, changes: [] } } },
      [`DELETE ${API}/dev/issues/acme-widgets-10`]: { status: 204 },
    });
    const crash = await within(list()).findByRole('link', { name: /Crash on start/ });
    expect(crash).toHaveTextContent('wontfix');
    expect(crash).toHaveTextContent('fermée (non planifiée)');
    expect(detail()).toHaveTextContent('Ouverte par jo');
    const bar = within(detail()).getByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(screen.getByRole('menuitem', { name: /Ne plus suivre/ }));
    await waitFor(() => expect(writes(calls).map((c) => `${c.method} ${c.path}`)).toContain(`DELETE ${API}/dev/issues/acme-widgets-10`));
  });
});

describe('Keyboard', () => {
  it('moves with J, opens with Enter and acknowledges the focused PR with A', async () => {
    const { calls, user, router } = open('/pr', {
      [`PUT ${API}/dev/prs/shop-api-77-4dfef293/ack`]: { body: devFixtures.prAcked },
    });
    await screen.findByRole('region', { name: /À toi/ });
    await user.keyboard('j');
    expect(document.activeElement).toHaveAttribute('href', '/lineup/pr/shop-api-77-4dfef293');
    await user.keyboard('j');
    expect(document.activeElement).toHaveAttribute('href', '/lineup/pr/shop-api-79-4c67ba3c');
    await user.keyboard('k');
    await user.keyboard('{Enter}');
    expect(router.state.location.pathname).toBe('/lineup/pr/shop-api-77-4dfef293');
    await within(detail()).findByRole('toolbar');
    (document.querySelector('a[href="/lineup/pr/shop-api-77-4dfef293"]') as HTMLElement).focus();
    await user.keyboard('a');
    await waitFor(() =>
      expect(writes(calls).map((c) => `${c.method} ${c.path}`)).toEqual([`PUT ${API}/dev/prs/shop-api-77-4dfef293/ack`]),
    );
  });

  it('opens the focused PR in the browser with Ctrl+Enter, and never acts while a sheet is open', async () => {
    const { calls, user } = open(`/pr/${PR}`);
    await within(detail()).findByRole('toolbar');
    await user.keyboard('{Control>}{Enter}{/Control}');
    expect(window.open).toHaveBeenCalledWith('https://github.com/acme/widgets/pull/412', '_blank', 'noopener,noreferrer');
    await user.keyboard('p');
    const sheet = screen.getByRole('dialog', { name: 'Mettre de côté' });
    // The letter goes to the sheet's field, not to the "Acquitter" key.
    await user.keyboard('a');
    expect(writes(calls).filter((c) => c.method === 'PUT')).toHaveLength(0);
    expect(within(sheet).getByLabelText(/^Pourquoi/)).toHaveValue('a');
    await user.keyboard('{Escape}');
    await user.click(await screen.findByRole('button', { name: 'Abandonner' }));
    expect(screen.queryByRole('dialog')).toBeNull();
  });
});

describe('Confier à un agent', () => {
  it('drafts the note, then creates it and sends it to Sam', async () => {
    const draft = { ...devFixtures.handoffDraft, repo: 'acme/widgets', branch: 'fix/importer/paris-dates' };
    const { calls, user } = open(`/pr/${PR}`, {
      [`POST ${API}/handoffs/draft`]: { body: draft },
      [`POST ${API}/handoffs`]: { status: 201, body: devFixtures.handoffCreated },
      [`POST ${API}/handoffs/${devFixtures.handoffCreated.handoff.id}/assistant`]: { body: devFixtures.sentToAssistant },
    });
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(screen.getByRole('menuitem', { name: 'Confier à un agent…' }));
    const sheet = screen.getByRole('dialog', { name: 'Confier à un agent' });
    expect(await within(sheet).findByDisplayValue('Corriger shop-api #77')).toBeInTheDocument();
    expect(calls.find((c) => c.path === `${API}/handoffs/draft`)!.body).toEqual({
      about: { kind: 'pr', id: PR },
      mode: 'fix',
      for: 'mac',
      scope: 'read',
    });
    await user.click(within(sheet).getByRole('radio', { name: 'PC' }));
    await waitFor(() => expect(calls.filter((c) => c.path === `${API}/handoffs/draft`)).toHaveLength(2));
    await within(sheet).findByDisplayValue('Corriger shop-api #77');
    await user.click(within(sheet).getByRole('button', { name: 'Créer et envoyer à Sam' }));
    expect(await screen.findByText('Sam lance le job 3f2a')).toBeInTheDocument();
    const created = calls.find((c) => c.method === 'POST' && c.path === `${API}/handoffs`)!;
    expect(created.body).toMatchObject({ title: 'Corriger shop-api #77', repo: 'acme/widgets', for: 'windows', scope: 'read', space: 'pro' });
    expect(created.headers.get('Idempotency-Key')).toMatch(/\S+/);
    const assistant = calls.find((c) => c.path.endsWith('/assistant'))!;
    expect(assistant.headers.get('If-Match')).toBe(`"${devFixtures.handoffCreated.handoff.rev}"`);
    expect(assistant.headers.get('Idempotency-Key')).toMatch(/\S+/);
  });

  it('offers a posted review in the review mode only, and drops it with that mode', async () => {
    const { calls, user } = open(`/pr/${PR}`, {
      [`POST ${API}/handoffs/draft`]: { body: devFixtures.handoffDraft },
    });
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(screen.getByRole('menuitem', { name: 'Confier à un agent…' }));
    const sheet = screen.getByRole('dialog', { name: 'Confier à un agent' });
    await within(sheet).findByDisplayValue('Corriger shop-api #77');
    expect(within(sheet).queryByRole('radio', { name: 'Revue' })).toBeNull();
    await user.click(within(sheet).getByRole('radio', { name: 'Relire' }));
    await user.click(await within(sheet).findByRole('radio', { name: 'Revue' }));
    expect(within(sheet).getByText(/seulement les problèmes bloquants et majeurs/)).toBeInTheDocument();
    await waitFor(() => expect(calls.filter((c) => c.path === `${API}/handoffs/draft`).at(-1)!.body).toMatchObject({ mode: 'review', scope: 'review' }));
    await user.click(within(sheet).getByRole('radio', { name: 'Corriger' }));
    await waitFor(() => expect(calls.filter((c) => c.path === `${API}/handoffs/draft`).at(-1)!.body).toMatchObject({ mode: 'fix', scope: 'read' }));
    expect(within(sheet).queryByRole('radio', { name: 'Revue' })).toBeNull();
  });

  it('offers no Sam for a draft without a GitHub repo, and creates the plain note', async () => {
    const { calls, user } = open(`/pr/${PR}`, {
      [`POST ${API}/handoffs/draft`]: { body: devFixtures.handoffDraft },
      [`POST ${API}/handoffs`]: { status: 201, body: devFixtures.handoffCreated },
    });
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(screen.getByRole('menuitem', { name: 'Confier à un agent…' }));
    const sheet = screen.getByRole('dialog', { name: 'Confier à un agent' });
    await within(sheet).findByDisplayValue('Corriger shop-api #77');
    expect(within(sheet).queryByRole('button', { name: 'Créer et envoyer à Sam' })).toBeNull();
    await user.click(within(sheet).getByRole('button', { name: 'Créer le handoff' }));
    expect(await screen.findByText('Handoff créé · tu le reprends sur l’ordinateur')).toBeInTheDocument();
    expect(calls.some((c) => c.path.endsWith('/assistant'))).toBe(false);
    // Signed by the hub, it runs by itself on its computer.
    expect(calls.find((c) => c.method === 'POST' && c.path === `${API}/handoffs`)!.body).toMatchObject({ run: 'now' });
  });

  it('leaves the note to a session when it does not run by itself, and never runs one sent to Sam', async () => {
    const draft = { ...devFixtures.handoffDraft, repo: 'acme/widgets', pr: 'https://github.com/acme/widgets/pull/412' };
    const { calls, user } = open(`/pr/${PR}`, {
      [`POST ${API}/handoffs/draft`]: { body: draft },
      [`POST ${API}/handoffs`]: { status: 201, body: devFixtures.handoffCreated },
      [`POST ${API}/handoffs/${devFixtures.handoffCreated.handoff.id}/assistant`]: { body: devFixtures.sentToAssistant },
    });
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(screen.getByRole('menuitem', { name: 'Confier à un agent…' }));
    const sheet = screen.getByRole('dialog', { name: 'Confier à un agent' });
    await within(sheet).findByDisplayValue('Corriger shop-api #77');
    await user.click(within(sheet).getByRole('button', { name: 'Créer et envoyer à Sam' }));
    await screen.findByText('Sam lance le job 3f2a');
    const sent = calls.find((c) => c.method === 'POST' && c.path === `${API}/handoffs`)!.body as Record<string, unknown>;
    expect(sent).toMatchObject({ pr: 'https://github.com/acme/widgets/pull/412' });
    expect(sent).not.toHaveProperty('run');
  });

  it('creates a note left to a session when "Lancer tout seul" is off', async () => {
    const { calls, user } = open(`/pr/${PR}`, {
      [`POST ${API}/handoffs/draft`]: { body: devFixtures.handoffDraft },
      [`POST ${API}/handoffs`]: { status: 201, body: devFixtures.handoffCreated },
    });
    const bar = await within(detail()).findByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'Plus' }));
    await user.click(screen.getByRole('menuitem', { name: 'Confier à un agent…' }));
    const sheet = screen.getByRole('dialog', { name: 'Confier à un agent' });
    await within(sheet).findByDisplayValue('Corriger shop-api #77');
    await user.click(within(sheet).getByRole('checkbox', { name: 'Lancer tout seul' }));
    await user.click(within(sheet).getByRole('button', { name: 'Créer le handoff' }));
    await screen.findByText('Handoff créé · tu le reprends sur l’ordinateur');
    expect(calls.find((c) => c.method === 'POST' && c.path === `${API}/handoffs`)!.body).not.toHaveProperty('run');
  });
});
