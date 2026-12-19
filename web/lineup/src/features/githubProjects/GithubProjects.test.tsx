import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import about from '../../test/responses/about.json';
import { inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { aboutStore } from '../../shared/assistant';

const API = '/hub/v1';
const PROJECT = 'PVT_kwDOAAAAAA';
const STATUS = 'PVTSSF_status0001';

const project = {
  id: PROJECT,
  number: 1,
  title: 'Roadmap',
  url: 'https://github.com/orgs/acme/projects/1',
  closed: false,
  description: 'What we build',
  owner: 'acme',
};
const board = {
  id: STATUS,
  name: 'Status',
  type: 'single_select',
  options: [
    { id: 'f75ad846', name: 'Todo' },
    { id: '47fc9ee4', name: 'In Progress' },
    { id: '98236657', name: 'Done' },
  ],
};
const cards = [
  { id: 'PVTI_card0001', title: 'Fix the crash', kind: 'issue', number: 7, url: 'https://github.com/acme/api/issues/7', repo: 'acme/api', state: 'open', updated: '2026-12-01T10:00:00Z', status: 'f75ad846', values: { PVTF_note0001: 'urgent' } },
  { id: 'PVTI_card0002', title: 'Write docs', kind: 'draft', number: null, url: null, repo: null, state: null, updated: '2026-12-01T10:00:00Z', status: null, values: {} },
];
const view = {
  project,
  fields: [{ id: 'PVTF_note0001', name: 'Note', type: 'text' }, board],
  board,
  items: cards,
  truncated: false,
  write: true,
};

function open(path: string, routes: MockRoutes = {}) {
  signIn();
  aboutStore.set(about as never);
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/about`]: { body: about },
    [`GET ${API}/dev/github-projects`]: { body: { projects: [project], more: false, write: true } },
    [`GET ${API}/dev/github-projects/${PROJECT}`]: { body: view },
    ...routes,
  });
  return { ...renderApp(path), calls, user: userEvent.setup() };
}

beforeEach(() => inEnglish());
afterEach(() => vi.unstubAllGlobals());

describe('GitHub Projects', () => {
  it('lists the projects and opens one', async () => {
    const { user, router } = open('/settings/github-projects');
    expect(await screen.findByRole('heading', { level: 1, name: 'GitHub Projects' })).toBeInTheDocument();
    const row = await screen.findByTestId(`github-project-${PROJECT}`);
    expect(row).toHaveTextContent('Roadmap');
    expect(row).toHaveTextContent('acme · #1 · What we build');
    await user.click(row);
    await waitFor(() => expect(router.state.location.pathname).toBe(`/lineup/settings/github-projects/${PROJECT}`));
    expect(await screen.findByTestId('github-board')).toBeInTheDocument();
  });

  it('shows the cards in a column per status, those with none first', async () => {
    open(`/settings/github-projects/${PROJECT}`);
    const board = await screen.findByTestId('github-board');
    expect(within(within(board).getByTestId('column-none')).getByText('Write docs')).toBeInTheDocument();
    expect(within(within(board).getByTestId('column-f75ad846')).getByText('Fix the crash')).toBeInTheDocument();
    expect(within(board).getByTestId('column-47fc9ee4')).toHaveTextContent('0');
    expect(within(board).getByRole('link', { name: 'Open Fix the crash on GitHub' })).toHaveAttribute('href', cards[0]!.url);
  });

  it('moves a card to another status, sending what it showed, and says so', async () => {
    const moved = { ...cards[0], status: '47fc9ee4', updated: '2026-12-02T09:00:00Z' };
    const { calls, user } = open(`/settings/github-projects/${PROJECT}`, {
      [`PUT ${API}/dev/github-projects/${PROJECT}/items/PVTI_card0001/status`]: { body: { item: moved } },
    });
    const card = await screen.findByTestId('card-PVTI_card0001');
    await user.selectOptions(within(card).getByRole('combobox', { name: 'Move Fix the crash' }), '47fc9ee4');
    await waitFor(() => expect(calls.some((c) => c.method === 'PUT')).toBe(true));
    expect(calls.find((c) => c.method === 'PUT')?.body).toEqual({
      option: '47fc9ee4',
      from: 'f75ad846',
      seen: '2026-12-01T10:00:00Z',
      field: STATUS,
    });
    expect(await screen.findByText('Moved to In Progress')).toBeInTheDocument();
  });

  it('says a card changed on GitHub, and looks again', async () => {
    let reads = 0;
    const { user, calls } = open(`/settings/github-projects/${PROJECT}`, {
      [`GET ${API}/dev/github-projects/${PROJECT}`]: () => {
        reads += 1;
        return { body: view };
      },
      [`PUT ${API}/dev/github-projects/${PROJECT}/items/PVTI_card0001/status`]: {
        status: 409,
        body: { code: 'card_changed', detail: 'The card changed on GitHub since the app showed it: nothing was moved. Look again.', item: cards[0] },
      },
    });
    const card = await screen.findByTestId('card-PVTI_card0001');
    await user.selectOptions(within(card).getByRole('combobox', { name: 'Move Fix the crash' }), '98236657');
    expect(
      await screen.findByText('The card changed on GitHub since it was shown: nothing was moved. It is up to date now.'),
    ).toBeInTheDocument();
    await waitFor(() => expect(reads).toBeGreaterThan(1));
    expect(calls.filter((c) => c.method === 'PUT')).toHaveLength(1);
  });

  it('is a table of every field, and the only view of a project without a status field', async () => {
    const { user } = open(`/settings/github-projects/${PROJECT}`);
    await user.click(await screen.findByRole('button', { name: 'Table' }));
    const table = await screen.findByTestId('github-table');
    expect(within(table).getAllByRole('columnheader').map((h) => h.textContent)).toEqual(['Title', 'Status', 'Note']);
    expect(within(table).getByTestId('row-PVTI_card0001')).toHaveTextContent('Todo');
    expect(within(table).getByTestId('row-PVTI_card0001')).toHaveTextContent('urgent');
    expect(within(table).getByTestId('row-PVTI_card0002')).toHaveTextContent('No status');
  });

  it('shows a project without a status field as a table with a word about it', async () => {
    open(`/settings/github-projects/${PROJECT}`, {
      [`GET ${API}/dev/github-projects/${PROJECT}`]: { body: { ...view, board: null, fields: [view.fields[0]] } },
    });
    expect(await screen.findByTestId('github-table')).toBeInTheDocument();
    expect(screen.getByText('This project has no single-select Status field: it is shown as a table only.')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Board' })).toBeNull();
  });

  it('offers no move while the server’s host actions are off, and says so', async () => {
    open(`/settings/github-projects/${PROJECT}`, {
      [`GET ${API}/dev/github-projects/${PROJECT}`]: { body: { ...view, write: false } },
    });
    await screen.findByTestId('github-board');
    expect(screen.queryByRole('combobox', { name: 'Move Fix the crash' })).toBeNull();
    expect(screen.getByText('Moving cards is turned off on this server (HUB_GITHUB_ACTIONS).')).toBeInTheDocument();
  });

  it('says in words that the token lacks the project scope', async () => {
    open('/settings/github-projects', {
      [`GET ${API}/dev/github-projects`]: { status: 409, body: { code: 'scope_missing', detail: 'x' } },
    });
    expect(await screen.findByRole('alert')).toHaveTextContent(
      'The GitHub token cannot use Projects. It needs the read:project scope to look at a board and project to move cards.',
    );
  });

  it('keeps a long column usable: 50 cards, then the rest on request', async () => {
    const many = Array.from({ length: 120 }, (_, n) => ({ ...cards[0]!, id: `PVTI_many${String(n).padStart(4, '0')}`, title: `Done ${n}` }));
    const { user } = open(`/settings/github-projects/${PROJECT}`, {
      [`GET ${API}/dev/github-projects/${PROJECT}`]: { body: { ...view, items: many } },
    });
    const column = await screen.findByTestId('column-f75ad846');
    expect(within(column).getAllByRole('listitem')).toHaveLength(50);
    await user.click(within(column).getByRole('button', { name: 'Show 70 more' }));
    expect(within(column).getAllByRole('listitem')).toHaveLength(100);
    await user.click(within(column).getByRole('button', { name: 'Show 20 more' }));
    expect(within(column).getAllByRole('listitem')).toHaveLength(120);
  });

  it('says when a long project was cut', async () => {
    open(`/settings/github-projects/${PROJECT}`, {
      [`GET ${API}/dev/github-projects/${PROJECT}`]: { body: { ...view, truncated: true } },
    });
    expect(await screen.findByText('Only the first 2 cards are shown.')).toBeInTheDocument();
  });
});
