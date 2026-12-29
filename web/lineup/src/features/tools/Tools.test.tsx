import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { AttentionItem } from '../../api/overview';
import about from '../../test/responses/about.json';
import { inEnglish } from '../../test/english';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { aboutStore } from '../../shared/assistant';
import { itemLink, itemReasonPhrase } from '../today/todayModel';

const API = '/hub/v1';
const SECRET = `hub_mcp_${'x'.repeat(43)}`;
const ENDPOINT = 'https://lineup.example.com/hub/v1/mcp';

const token = {
  id: 'm_0000000a',
  kind: 'mcp',
  name: 'Sam’s editor',
  scopes: ['reminders', 'sessions_send'],
  state: 'live',
  created_at: '2026-12-01T10:00:00Z',
  expires_at: '2027-03-01T10:00:00Z',
  last_used_at: null,
};
const tools = {
  endpoint: ENDPOINT,
  tokens: [token],
  scopes: [
    { name: 'agenda', writes: false, available: false },
    { name: 'reminders', writes: false, available: true },
    { name: 'sessions', writes: false, available: true },
    { name: 'pull_requests', writes: false, available: true },
    { name: 'sessions_send', writes: true, available: true },
  ],
  days: { default: 90, max: 365 },
};
const request = {
  id: 'mr_0000000000000001',
  token_id: token.id,
  name: token.name,
  tool: 'send_session_message',
  session: { id: 's1', title: 'Fix the importer', machine: 'mac' },
  text: 'Run the tests again.\n<b>Now</b>',
  digest: 'd'.repeat(64),
  state: 'pending',
  detail: null,
  created_at: '2026-12-01T10:00:00Z',
  expires_at: '2026-12-01T10:30:00Z',
  answered_at: null,
};
const ANSWER = `POST ${API}/mcp/requests/${request.id}/answer`;

function open(routes: MockRoutes = {}, features = [...about.features, 'mcp_server']) {
  signIn();
  const answer = { ...about, features };
  aboutStore.set(answer as never);
  const calls = mockFetch({
    [`GET ${API}/overview`]: { body: fixtures.overview },
    [`GET ${API}/about`]: { body: answer },
    [`GET ${API}/mcp/tokens`]: { body: tools },
    [`GET ${API}/mcp/requests`]: { body: { requests: [] } },
    ...routes,
  });
  return { ...renderApp('/settings/tools'), calls, user: userEvent.setup() };
}

beforeEach(() => inEnglish());
afterEach(() => vi.unstubAllGlobals());

describe('Connected tools', () => {
  it('shows what a tool asks to send, whole and as plain text, and allows that text', async () => {
    const { calls, user } = open({
      [`GET ${API}/mcp/requests`]: { body: { requests: [request, { ...request, id: 'mr_2', state: 'denied' }] } },
      [ANSWER]: { body: { request: { ...request, state: 'sent' } } },
    });
    const card = await screen.findByTestId(`tool-request-${request.id}`);
    expect(card).toHaveTextContent('Sam’s editor asks to send this message');
    expect(card).toHaveTextContent('To the session “Fix the importer” on mac');
    expect(card.querySelector('blockquote')?.textContent).toBe(request.text);
    expect(screen.queryByTestId('tool-request-mr_2')).toBeNull();
    await user.click(within(card).getByRole('button', { name: 'Send this message' }));
    expect(await screen.findByText('Message sent')).toBeInTheDocument();
    const sent = calls.find((call) => call.path.endsWith('/answer'));
    expect(sent?.body).toEqual({ decision: 'allow', digest: request.digest });
  });

  it('says when a request is over, and refuses one', async () => {
    const { calls, user } = open({
      [`GET ${API}/mcp/requests`]: { body: { requests: [request] } },
      [ANSWER]: { status: 409, body: { detail: 'x', code: 'expired' } },
    });
    const card = await screen.findByTestId(`tool-request-${request.id}`);
    await user.click(within(card).getByRole('button', { name: 'Refuse' }));
    expect(await within(card).findByRole('alert')).toHaveTextContent('already answered, or it expired');
    expect(calls.find((call) => call.path.endsWith('/answer'))?.body).toMatchObject({ decision: 'deny' });
  });

  it('makes a token with the ticked rights only, and shows it once', async () => {
    const { calls, user } = open({
      [`POST ${API}/mcp/tokens`]: { status: 201, body: { token: { ...token, id: 'm_2', name: 'CLI' }, secret: SECRET } },
    });
    const form = await screen.findByRole('form', { name: 'Connect a tool' });
    for (const box of within(form).getAllByRole('switch')) expect(box).not.toBeChecked();
    expect(within(form).queryByRole('switch', { name: 'Read the agenda' })).toBeNull();
    await user.click(within(form).getByRole('button', { name: 'Create the token' }));
    expect(within(form).getByText('Give a name and tick at least one right.')).toBeInTheDocument();
    await user.type(within(form).getByRole('textbox', { name: 'Name' }), 'CLI');
    await user.click(within(form).getByRole('switch', { name: 'Read the reminders' }));
    await user.selectOptions(within(form).getByRole('combobox', { name: 'Expires after' }), '30');
    await user.click(within(form).getByRole('button', { name: 'Create the token' }));
    const shown = await screen.findByTestId('tool-secret');
    expect(shown).toHaveTextContent(`claude mcp add --transport http lineup ${ENDPOINT} --header "Authorization: Bearer ${SECRET}"`);
    await user.selectOptions(within(shown).getByRole('combobox', { name: /Your coding agent/ }), 'codex');
    expect(shown).toHaveTextContent(`codex mcp add lineup --url ${ENDPOINT} --bearer-token-env-var LINEUP_TOKEN`);
    expect(shown).toHaveTextContent(`LINEUP_TOKEN=${SECRET}`);
    expect(shown).not.toHaveTextContent('claude mcp add');
    const made = calls.find((call) => call.method === 'POST' && call.path.endsWith('/mcp/tokens'));
    expect(made?.body).toEqual({ name: 'CLI', scopes: ['reminders'], expires_in_days: 30 });
    await user.click(within(shown).getByRole('button', { name: 'I copied the token' }));
    await screen.findByRole('form', { name: 'Connect a tool' });
    expect(document.body.textContent).not.toContain(SECRET);
  });

  it('shows a tool’s history and disconnects it', async () => {
    const { calls, user } = open({
      [`GET ${API}/mcp/tokens/${token.id}/calls`]: {
        body: { calls: [{ tool: 'list_reminders', outcome: 'ok', at: '2026-12-01T10:05:00Z' }] },
      },
      [`DELETE ${API}/mcp/tokens/${token.id}`]: { status: 204 },
    });
    const card = await screen.findByTestId(`tool-${token.id}`);
    expect(card).toHaveTextContent('Read the reminders · Ask to send a message to a session');
    expect(card).toHaveTextContent('Never used');
    await user.click(within(card).getByRole('button', { name: 'History' }));
    expect(await within(card).findByRole('list', { name: 'History' })).toHaveTextContent('list_reminders · read');
    await user.click(within(card).getByRole('button', { name: 'Disconnect' }));
    const dialog = await screen.findByRole('alertdialog');
    await user.click(within(dialog).getByRole('button', { name: 'Disconnect' }));
    await waitFor(() => expect(calls.some((call) => call.method === 'DELETE')).toBe(true));
  });

  const SIGN_IN = [...about.features, 'mcp_server', 'mcp_sign_in', 'mcp_notes'];
  const waits = { client: 'Claude', redirect_host: 'claude.example', local: false, expires_at: '2026-12-01T10:10:00Z' };
  const signIns: MockRoutes = {
    [`GET ${API}/mcp/notes`]: { body: { notes: [] } },
    [`POST ${API}/mcp/sign-in`]: { body: { endpoint: ENDPOINT, open_until: '2026-12-01T10:15:00Z' } },
    [`POST ${API}/mcp/sign-in/code`]: { body: waits },
    [`POST ${API}/mcp/sign-in/answer`]: { body: { state: 'allowed' } },
  };

  it('lets a tool sign in with the code of its page and the ticked rights only', async () => {
    const { calls, user } = open(signIns, SIGN_IN);
    await user.click(await screen.findByRole('button', { name: 'Connect with a code' }));
    const part = screen.getByRole('region', { name: 'Connect claude.ai' });
    expect(await within(part).findByText(ENDPOINT)).toBeInTheDocument();
    await user.type(within(part).getByRole('textbox', { name: 'Code shown by the page' }), 'abcd 2345');
    await user.click(within(part).getByRole('button', { name: 'Continue' }));
    const form = await screen.findByRole('form', { name: 'Claude asks to connect' });
    expect(form).toHaveTextContent('Access will be given to claude.example');
    for (const box of within(form).getAllByRole('switch')) expect(box).not.toBeChecked();
    await user.click(within(form).getByRole('button', { name: 'Allow' }));
    expect(within(form).getByText('Give a name and tick at least one right.')).toBeInTheDocument();
    await user.click(within(form).getByRole('switch', { name: 'Read the reminders' }));
    await user.click(within(form).getByRole('button', { name: 'Allow' }));
    await screen.findByText('Allowed: the browser’s page goes on by itself');
    const answered = calls.find((call) => call.path.endsWith('/mcp/sign-in/answer'));
    expect(answered?.body).toEqual({ code: 'abcd 2345', decision: 'allow', name: 'Claude', scopes: ['reminders'], expires_in_days: 90 });
  });

  it('refuses a sign-in, and says when a code is not known', async () => {
    const { calls, user } = open(
      { ...signIns, [`POST ${API}/mcp/sign-in/code`]: { status: 422, body: { detail: 'x', code: 'invalid', field: 'code' } } },
      SIGN_IN,
    );
    await user.click(await screen.findByRole('button', { name: 'Connect with a code' }));
    await user.type(await screen.findByRole('textbox', { name: 'Code shown by the page' }), 'ABCD2345');
    await user.click(screen.getByRole('button', { name: 'Continue' }));
    await screen.findByText(/No connection waits with this code/);
    expect(calls.some((call) => call.path.endsWith('/answer'))).toBe(false);
  });

  it('lists the notes tools saved and deletes one', async () => {
    const note = { id: 'mn_1', token_id: token.id, tool: 'claude.ai', name: 'boiler', title: 'Boiler', at: '2026-12-01T10:00:00Z' };
    const { calls, user } = open(
      { ...signIns, [`GET ${API}/mcp/notes`]: { body: { notes: [note] } }, [`DELETE ${API}/mcp/notes/mn_1`]: { status: 204 } },
      SIGN_IN,
    );
    await user.click(await screen.findByRole('button', { name: 'Delete: Boiler' }));
    await user.click(within(await screen.findByRole('alertdialog')).getByRole('button', { name: 'Delete' }));
    await waitFor(() => expect(calls.some((call) => call.method === 'DELETE' && call.path.endsWith('/mcp/notes/mn_1'))).toBe(true));
  });

  it('says why a note brought together with others is not deleted', async () => {
    const note = { id: 'mn_1', token_id: token.id, tool: 'claude.ai', name: 'boiler', title: 'Boiler', at: '2026-12-01T10:00:00Z' };
    const { user } = open(
      {
        ...signIns,
        [`GET ${API}/mcp/notes`]: { body: { notes: [note] } },
        [`DELETE ${API}/mcp/notes/mn_1`]: { status: 409, body: { detail: 'x', code: 'merged' } },
      },
      SIGN_IN,
    );
    await user.click(await screen.findByRole('button', { name: 'Delete: Boiler' }));
    await user.click(within(await screen.findByRole('alertdialog')).getByRole('button', { name: 'Delete' }));
    expect(await screen.findByText(/put them apart first in Knowledge/)).toBeInTheDocument();
  });

  it('offers no sign-in on a server that has none', async () => {
    open();
    await screen.findByRole('form', { name: 'Connect a tool' });
    expect(screen.queryByRole('button', { name: 'Connect with a code' })).toBeNull();
  });

  it('is not there when the server does not offer it', async () => {
    open({}, ['dev', 'reminders']);
    await waitFor(() => expect(screen.queryByRole('heading', { name: 'Connected tools' })).toBeNull());
    expect(screen.queryByRole('form', { name: 'Connect a tool' })).toBeNull();
  });

  it('has its row in Today', () => {
    const item = { kind: 'tool', id: request.id, reason: 'tool_request' } as AttentionItem;
    expect(itemLink(item)).toEqual({ to: '/settings/tools' });
    expect(itemReasonPhrase(item)).toBe('A tool asks to send a message');
  });
});
