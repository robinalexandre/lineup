import { waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { DevActivity, RelatedItem } from '../../api/dev';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';
import { devFixtures } from './testFixtures';

const API = '/hub/v1';
const PR = 'widgets-412-117f2240';
const RUN = 'b_4e54e345';
const ISSUE = 'acme-widgets-9';

const item = (fields: Partial<RelatedItem>): RelatedItem => ({
  kind: 'pr',
  id: null,
  host: 'github',
  repo: 'widgets',
  number: null,
  title: null,
  state: null,
  url: null,
  relation: null,
  ...fields,
});

function withRelated(): DevActivity {
  const data = clone(devFixtures.dev);
  data.prs.find((pr) => pr.id === PR)!.related = [
    item({ kind: 'issue', id: ISSUE, number: 9, title: 'Crash', state: 'open', url: 'https://github.com/acme/widgets/issues/9', relation: 'closes' }),
    item({ kind: 'issue', number: 3, url: 'https://github.com/acme/api/issues/3', relation: 'mentions', repo: 'api' }),
    item({ kind: 'run', id: RUN, number: 500, title: 'Tests', state: 'failed', url: 'https://github.com/acme/widgets/actions/runs/500' }),
  ];
  data.builds.find((run) => run.id === RUN)!.related = [
    item({ kind: 'branch', title: 'main', url: 'https://github.com/acme/widgets/tree/main' }),
  ];
  data.issues.find((issue) => issue.id === ISSUE)!.related = [
    item({ kind: 'pr', id: PR, number: 412, title: 'fix: the importer', state: 'open', url: 'https://github.com/acme/widgets/pull/412', relation: 'closes' }),
    item({ kind: 'pr', number: 300, title: 'old try', state: 'merged', url: 'https://github.com/acme/widgets/pull/300', relation: 'mentions' }),
  ];
  return data;
}

function open(path: string, dev: DevActivity) {
  signIn();
  mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/dev`]: { body: dev },
    [`GET ${API}/dev/builds/${RUN}`]: { body: { ...devFixtures.buildNoSteps, build: dev.builds.find((run) => run.id === RUN) } },
  });
  return { user: userEvent.setup(), ...renderApp(path) };
}

const detail = () => document.querySelector<HTMLElement>('.list-detail__detail')!;
const section = async () => {
  const heading = await within(detail()).findByRole('heading', { name: /Éléments liés/ });
  return heading.closest('section') as HTMLElement;
};

beforeEach(() => vi.stubGlobal('open', vi.fn()));
afterEach(() => vi.unstubAllGlobals());

describe('Related items', () => {
  it('lists a PR’s issues and runs, opens one here in one tap and on GitHub in another', async () => {
    const { user, router } = open(`/pr/${PR}`, withRelated());
    const related = await section();
    const rows = within(related).getAllByTestId('related-item');
    expect(rows.map((row) => row.textContent)).toEqual([
      expect.stringContaining('Issue #9Crash · ouverte · fermée par cette PR'),
      expect.stringContaining('Issue #3mentionnée'),
      expect.stringContaining('Tests #500échoué'),
    ]);
    const external = within(rows[0]!).getByRole('link', { name: 'Ouvrir Issue #9 sur GitHub' });
    expect(external).toHaveAttribute('href', 'https://github.com/acme/widgets/issues/9');
    expect(external).toHaveAttribute('rel', 'noopener noreferrer');
    // Not listed by the hub: the row itself opens it on GitHub.
    expect(within(rows[1]!).getByRole('link', { name: 'Ouvrir Issue #3 sur GitHub' })).toHaveAttribute(
      'href',
      'https://github.com/acme/api/issues/3',
    );
    await user.click(within(rows[0]!).getByRole('link', { name: /^Issue #9/ }));
    await waitFor(() => expect(router.state.location.pathname).toBe(`/lineup/issue/${ISSUE}`));
    const back = await section();
    expect(within(back).getAllByTestId('related-item').map((row) => row.textContent)).toEqual([
      expect.stringContaining('PR #412fix: the importer · ouverte · la ferme'),
      expect.stringContaining('PR #300old try · fusionnée · la mentionne'),
    ]);
  });

  it('shows a run’s branch when it has no PR', async () => {
    open(`/run/${RUN}`, withRelated());
    const related = await section();
    const link = within(related).getByRole('link', { name: 'Ouvrir Branche main sur GitHub' });
    expect(link).toHaveAttribute('href', 'https://github.com/acme/widgets/tree/main');
  });

  it('shows nothing for an older server that sends no related items', async () => {
    open(`/pr/${PR}`, clone(devFixtures.dev));
    await within(detail()).findByRole('toolbar');
    expect(within(detail()).queryByRole('heading', { name: /Éléments liés/ })).toBeNull();
  });
});
