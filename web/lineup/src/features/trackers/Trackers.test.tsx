import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import about from '../../test/responses/about.json';
import { inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { aboutStore } from '../../shared/assistant';

const API = '/hub/v1';
const LINEAR = 'linear-linear.app';

const providers = [
  { kind: 'linear', label: 'Linear', default_host: 'linear.app', scope_word: 'team', needs_site: false, needs_email: false, token_url: 'https://linear.app/settings/account/security' },
  { kind: 'jira', label: 'Jira', default_host: '', scope_word: 'project', needs_site: true, needs_email: true, token_url: 'https://id.atlassian.com/manage-profile/security/api-tokens' },
];
const account = {
  id: LINEAR,
  provider: 'linear',
  host: 'linear.app',
  email: null,
  label: 'Linear',
  login: 'Sam',
  has_token: true,
  paused: false,
  write: true,
  scopes: [{ id: 'team-1', key: 'ENG', name: 'Engineering' }],
  error: null,
  added: '2026-12-01T10:00:00Z',
};
const issue = {
  id: `${LINEAR}/abc`,
  account: LINEAR,
  ref: 'abc',
  key: 'ENG-12',
  title: 'Crash on start',
  url: 'https://linear.app/acme/issue/ENG-12/crash',
  status: 'In Progress',
  category: 'doing',
  assignee: 'sam',
  priority: 'high',
  priority_label: 'High',
  updated: '2026-12-01T10:00:00Z',
  scope: 'team-1',
  write: true,
};

function open(routes: MockRoutes = {}) {
  signIn();
  aboutStore.set(about as never);
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/about`]: { body: about },
    [`GET ${API}/dev/trackers`]: { body: { providers, accounts: [account] } },
    [`GET ${API}/dev/trackers/issues`]: { body: { issues: [issue], errors: [], accounts: [account] } },
    ...routes,
  });
  return { ...renderApp('/settings/trackers'), calls, user: userEvent.setup() };
}

beforeEach(() => inEnglish());
afterEach(() => vi.unstubAllGlobals());

describe('Issue trackers', () => {
  it('shows the accounts and the open issues with status, assignee and priority', async () => {
    open();
    expect(await screen.findByRole('heading', { level: 1, name: 'Issue trackers' })).toBeInTheDocument();
    const card = await screen.findByTestId(`tracker-${LINEAR}`);
    expect(card).toHaveTextContent('Signed in as Sam · 1 followed');
    const row = await screen.findByTestId(`issue-${LINEAR}/abc`);
    expect(row).toHaveTextContent('ENG-12 Crash on start');
    expect(row).toHaveTextContent('In Progress · sam · High');
    expect(within(row).getByRole('link', { name: 'Open ENG-12' })).toHaveAttribute('href', issue.url);
  });

  it('changes an issue’s status to one the tracker offers', async () => {
    const { calls, user } = open({
      [`GET ${API}/dev/trackers/${LINEAR}/issues/abc/states`]: {
        body: { states: [{ id: 'st-3', name: 'Done', category: 'done' }] },
      },
      [`PUT ${API}/dev/trackers/${LINEAR}/issues/abc/status`]: {
        body: { issue: { ...issue, status: 'Done', category: 'done' } },
      },
    });
    const row = await screen.findByTestId(`issue-${LINEAR}/abc`);
    await user.click(within(row).getByRole('button', { name: 'Change the status of ENG-12' }));
    const menu = await within(row).findByRole('combobox', { name: 'Change the status of ENG-12' });
    await waitFor(() => expect(menu).toBeEnabled());
    await user.selectOptions(menu, 'st-3');
    await waitFor(() =>
      expect(calls.find((c) => c.method === 'PUT' && c.path.endsWith('/status'))?.body).toEqual({ state: 'st-3' }),
    );
  });

  it('adds a Jira account with a site, an email and a token that is not kept', async () => {
    const { calls, user } = open({
      [`POST ${API}/dev/trackers`]: { status: 201, body: { account: { ...account, id: 'jira-acme.atlassian.net', provider: 'jira' } } },
    });
    const form = await screen.findByRole('form', { name: 'Add an account' });
    await user.selectOptions(within(form).getByLabelText('Tracker'), 'jira');
    await user.type(within(form).getByLabelText('Jira site'), 'acme');
    await user.type(within(form).getByLabelText('Atlassian email'), 'sam@acme.test');
    const token = within(form).getByLabelText('Token');
    await user.type(token, 'jira-secret-0001');
    await user.click(within(form).getByRole('button', { name: 'Add' }));
    await waitFor(() => expect(calls.some((c) => c.method === 'POST' && c.path === `${API}/dev/trackers`)).toBe(true));
    expect(calls.find((c) => c.method === 'POST')?.body).toMatchObject({
      provider: 'jira',
      site: 'acme',
      email: 'sam@acme.test',
      token: 'jira-secret-0001',
    });
    await waitFor(() => expect(token).toHaveValue(''));
  });

  it('says so when the server does not have trackers', async () => {
    open({ [`GET ${API}/dev/trackers`]: { status: 404, body: { detail: 'Not found.', code: 'not_found' } } });
    expect(await screen.findByText('Issue trackers are not available on this server.')).toBeInTheDocument();
  });
});
