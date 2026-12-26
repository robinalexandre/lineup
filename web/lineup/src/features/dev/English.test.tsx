import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { devFixtures } from './testFixtures';
import { devWriteTiming } from './useDev';

const PR = 'widgets-412-117f2240';
const API = '/hub/v1';

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/dev`]: { body: devFixtures.dev },
    ...routes,
  });
  const user = userEvent.setup();
  const view = renderApp(path);
  return { ...view, user };
}

const main = () => document.querySelector('main')!;
const detail = () => document.querySelector<HTMLElement>('.list-detail__detail')!;
const list = () => document.querySelector<HTMLElement>('.list-detail__list')!;
const data = (...bodies: unknown[]) => dataStrings(devFixtures.dev, ...bodies);

beforeEach(() => {
  devWriteTiming.undoMs = 0;
  vi.stubGlobal('open', vi.fn());
  inEnglish();
});

afterEach(() => {
  devWriteTiming.undoMs = 5000;
  vi.unstubAllGlobals();
});

describe('Dev screens in English', () => {
  it('shows the pull request list, every section unfolded', async () => {
    const { user } = open('/pr');
    const attention = await screen.findByRole('region', { name: 'Needs you' });
    expect(within(attention).getByRole('link', { name: /Paginate the order history/ })).toHaveTextContent('CI to rerun');
    expect(screen.getByRole('region', { name: 'Approved, waiting to merge' })).toHaveTextContent('2 ready to merge');
    await user.click(screen.getByRole('button', { name: /Set aside/ }));
    await user.click(screen.getByRole('button', { name: /Recently merged or closed/ }));
    expect(frenchLeft(main(), data())).toEqual([]);

    await user.click(screen.getByRole('button', { name: 'Filter' }));
    expect(screen.getByRole('menuitemcheckbox', { name: 'Unread only' })).toBeInTheDocument();
    expect(frenchLeft(main(), data())).toEqual([]);
  });

  it('says when no PR is tracked', async () => {
    open('/pr', { [`GET ${API}/dev`]: { body: devFixtures.devEmpty } });
    expect(await screen.findByText('No tracked PRs.')).toBeInTheDocument();
    expect(frenchLeft(main(), dataStrings(devFixtures.devEmpty))).toEqual([]);
  });

  it('shows a PR detail, its menu and its sheets', async () => {
    const { user } = open(`/pr/${PR}`, { [`POST ${API}/handoffs/draft`]: { body: devFixtures.handoffDraft } });
    const pane = detail();
    const news = await within(pane).findByRole('region', { name: 'What’s new (7)' });
    expect(within(news).getByText('build passed → failed')).toBeInTheDocument();
    expect(pane.querySelector('.dev-state')).toHaveTextContent('CI to fix.');
    expect(within(pane).getByRole('region', { name: 'Votes (1)' })).toHaveTextContent(/bob\s*approved/);
    expect(frenchLeft(main(), data())).toEqual([]);

    const bar = within(pane).getByRole('toolbar');
    await user.click(within(bar).getByRole('button', { name: 'More' }));
    expect(frenchLeft(main(), data())).toEqual([]);
    await user.click(screen.getByRole('menuitem', { name: /Hide with a date/ }));
    const ack = screen.getByRole('dialog', { name: 'Hide for now' });
    expect(frenchLeft(ack, data())).toEqual([]);
    await user.click(within(ack).getByRole('button', { name: 'Cancel' }));

    await user.click(within(bar).getByRole('button', { name: 'More' }));
    await user.click(screen.getByRole('menuitem', { name: /Hand to an agent…/ }));
    const sheet = screen.getByRole('dialog', { name: 'Hand to an agent' });
    await within(sheet).findByDisplayValue(devFixtures.handoffDraft.title);
    expect(within(sheet).getByRole('button', { name: 'Create the handoff' })).toBeInTheDocument();
    expect(frenchLeft(sheet, data(devFixtures.handoffDraft))).toEqual([]);
  });

  it('shows a check with its steps and log', async () => {
    open(`/pr/${PR}?check=build`, { [`GET ${API}/dev/prs/${PR}/checks/build`]: { body: devFixtures.checkJob } });
    await waitFor(() => expect(detail().querySelector('.dev-state')?.textContent).toContain('Failed at the step “Run pytest -q”.'));
    expect(within(detail()).getByRole('region', { name: 'Log' })).toBeInTheDocument();
    expect(frenchLeft(main(), data(devFixtures.checkJob))).toEqual([]);
  });

  it('shows a review request', async () => {
    open('/review/acme-gadgets-78');
    await within(detail()).findByRole('toolbar');
    expect(detail()).toHaveTextContent('Your review is requested.');
    expect(frenchLeft(main(), data())).toEqual([]);
  });

  it('shows the pipelines and a run with its steps', async () => {
    open('/run/b_29e80fbb', { [`GET ${API}/dev/builds/b_29e80fbb`]: { body: devFixtures.build } });
    const row = await within(list()).findByRole('link', { name: /Deploy shop-api/, current: true });
    expect(row).toHaveTextContent('hidden');
    expect(await within(detail()).findByText('3 tests failed')).toBeInTheDocument();
    expect(detail()).toHaveTextContent('Rerun: from Azure DevOps only.');
    expect(frenchLeft(main(), data(devFixtures.build))).toEqual([]);
  });

  it('shows the issues and an issue', async () => {
    open('/issue/acme-widgets-10', {
      [`POST ${API}/dev/issues/acme-widgets-10/read`]: { body: { issue: { ...devFixtures.dev.issues[1], unread: 0, changes: [] } } },
    });
    const crash = await within(list()).findByRole('link', { name: /Crash on start/ });
    expect(crash).toHaveTextContent('closed (not planned)');
    expect(detail()).toHaveTextContent('Opened by jo');
    expect(frenchLeft(main(), data())).toEqual([]);
  });

  it('says when nothing is in the other lists', async () => {
    open('/review', { [`GET ${API}/dev`]: { body: devFixtures.devEmpty } });
    expect(await screen.findByText('No review requests.')).toBeInTheDocument();
    expect(frenchLeft(main(), dataStrings(devFixtures.devEmpty))).toEqual([]);
  });
});
