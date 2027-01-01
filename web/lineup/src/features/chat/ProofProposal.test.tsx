import { act, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { proofOf, type CardItem, type ChatMessage, type Thread } from '../../api/chat';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { aboutStore } from '../../shared/assistant';
import { item, message } from './testing';
import { chatTiming } from './useChat';

const NOW = new Date('2026-11-26T14:35:00Z');
const CODE = '492817';
const TEXT = 'Virement à vérifier (rien n’est encore envoyé)\nVers : Atelier Exemple\nMontant : 120.00 EUR\n<b>Référence</b> : F-42';

const THREAD: Thread = { id: 'lineup', label: 'Lineup', working: false, turn: null, since: null, progress: null, pending: 2 };

const about = (features: string[]) => ({ assistant_name: 'Sam', languages: ['fr'], features });

const later = (seconds: number) => new Date(NOW.getTime() + seconds * 1000).toISOString();

function proofItem(overrides: Partial<CardItem> = {}, proof: Record<string, unknown> = {}): CardItem {
  return {
    ...item(1, 'none'),
    summary: 'Demander un virement',
    proof: { kind: 'transfer', action: 'Demander ce virement', text: TEXT, expires_at: later(600), ...proof },
    ...overrides,
  };
}

const logged: unknown[] = [];

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  chatTiming.retryMs = 1;
  chatTiming.pollMs = 60_000;
  logged.length = 0;
  for (const method of ['log', 'info', 'warn', 'error', 'debug'] as const)
    vi.spyOn(console, method).mockImplementation((...args) => void logged.push(args));
});

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
  aboutStore.clear();
  chatTiming.retryMs = 1000;
  chatTiming.pollMs = 3000;
});

function open(items: CardItem[] = [proofItem()], routes: MockRoutes = {}, features = ['chat', 'proof_cards']) {
  signIn();
  aboutStore.set(about(features));
  const messages: ChatMessage[] = [message(11, { kind: 'proposals', items })];
  const calls = mockFetch({
    'GET /hub/v1/about': { body: about(features) },
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/chat': { body: { thread: THREAD, threads: [THREAD] } },
    'GET /hub/v1/chat/messages': { body: { messages, before: null } },
    'GET /hub/v1/chat/proposals': { body: { proposals: [] } },
    ...routes,
  });
  return { ...renderApp('/chat'), calls };
}

const ASK = 'POST /hub/v1/chat/proposals/proof';
const APPROVE = 'POST /hub/v1/chat/proposals/approve';
const digits = { body: { question: { authenticator: true, letters: [], expires_at: null } } };
const phrase = (authenticator: boolean) => ({ body: { question: { authenticator, letters: [2, 5, 11], expires_at: later(120) } } });
const outcome = (fields: Record<string, unknown>) => ({
  body: { outcome: { thread: 'lineup', done: [], failed: [], declined: [], message: null, ...fields } },
});
const refusal = (status: number, code: string, headers?: Record<string, string>) => ({
  status,
  body: { detail: 'No.', code },
  ...(headers ? { headers } : {}),
});

const proofRegion = (action = 'Demander ce virement') => screen.findByRole('region', { name: `Preuve demandée\u202f: ${action}` });
const field = (region: HTMLElement) =>
  within(region).getByRole('textbox', { name: 'Code pour «\u202fDemander ce virement\u202f»' });
const actionButton = (region: HTMLElement) => within(region).getByRole('button', { name: 'Demander ce virement' });
const sent = (calls: ReturnType<typeof mockFetch>, path: string) => calls.filter((c) => c.method === 'POST' && c.path === path);

async function openField() {
  const region = await proofRegion();
  await userEvent.click(actionButton(region));
  await waitFor(() => expect(field(region)).toHaveFocus());
  return region;
}

async function typeCode(region: HTMLElement, code = CODE) {
  await userEvent.type(field(region), code);
  await userEvent.click(actionButton(region));
}

function expectCodeNowhere(calls: ReturnType<typeof mockFetch>) {
  const elsewhere = calls.filter((c) => c.path !== '/hub/v1/chat/proposals/approve');
  expect(JSON.stringify(elsewhere.map((c) => [c.path, c.body, [...c.headers]]))).not.toContain(CODE);
  expect(JSON.stringify([{ ...window.localStorage }, { ...window.sessionStorage }, window.location.href])).not.toContain(CODE);
  expect(JSON.stringify(logged)).not.toContain(CODE);
  expect(document.body.innerHTML).not.toContain(CODE);
  for (const input of document.querySelectorAll('input, textarea')) expect((input as HTMLInputElement).value).not.toContain(CODE);
}

describe('a card that needs the user’s proof', () => {
  it('shows the text as written, its action, the time left and Decline', async () => {
    open();
    const region = await proofRegion();
    const text = within(region).getByText(/Atelier Exemple/);
    expect(text.textContent).toBe(TEXT);
    expect(text.querySelector('b')).toBeNull();
    expect(within(region).getByRole('timer')).toHaveTextContent('Encore 10 min');
    expect(actionButton(region)).toBeEnabled();
    expect(within(region).getByRole('button', { name: 'Refuser' })).toBeEnabled();
    expect(within(region).queryByRole('textbox')).toBeNull();
    expect(within(region).queryByRole('checkbox')).toBeNull();
  });

  it('stays out of the selection, Accept all and Ctrl Enter', async () => {
    const { calls } = open([proofItem(), item(2, 'none')], { [APPROVE]: outcome({}), [ASK]: digits });
    const region = await openField();
    await userEvent.type(field(region), '{Control>}{Enter}{/Control}');
    expect(sent(calls, '/hub/v1/chat/proposals/approve')).toHaveLength(0);
    await userEvent.click(screen.getByRole('button', { name: 'Tout accepter' }));
    await waitFor(() => expect(sent(calls, '/hub/v1/chat/proposals/approve')).toHaveLength(1));
    expect((sent(calls, '/hub/v1/chat/proposals/approve')[0]!.body as { items: unknown }).items).toEqual([
      { number: 2, rev: item(2, 'none').rev },
    ]);
  });

  it('asks for the question of this card on the tap, then for the digits in its own field', async () => {
    const { calls } = open(undefined, { [ASK]: digits });
    const region = await openField();
    expect(sent(calls, '/hub/v1/chat/proposals/proof')[0]!.body).toEqual({
      thread: 'lineup',
      number: 1,
      rev: item(1, 'none').rev,
      way: 'code',
    });
    expect(field(region)).toHaveAttribute('autocomplete', 'one-time-code');
    expect(field(region)).toHaveAttribute('inputmode', 'numeric');
    expect(field(region)).toHaveAccessibleDescription('Saisis les 6 chiffres de ton app d’authentification.');
    expect(actionButton(region)).toBeDisabled();
  });

  it('asks for the letters without letting a password manager keep them', async () => {
    open(undefined, { [ASK]: phrase(false) });
    const region = await openField();
    expect(field(region)).toHaveAccessibleDescription('Saisis les lettres 2, 5 et 11 de ta phrase secrète.');
    expect(field(region)).toHaveAttribute('autocomplete', 'off');
    expect(field(region)).toHaveAttribute('inputmode', 'text');
    expect(field(region)).toHaveAttribute('type', 'text');
    expect(field(region)).toHaveAttribute('data-1p-ignore');
    expect(field(region)).toHaveAttribute('data-lpignore', 'true');
  });

  it('offers both ways when both are accepted', async () => {
    open(undefined, { [ASK]: phrase(true) });
    const region = await openField();
    expect(field(region)).toHaveAccessibleDescription(
      'Saisis les 6 chiffres de ton app d’authentification ou les lettres 2, 5 et 11 de ta phrase secrète.',
    );
    expect(field(region)).toHaveAttribute('autocomplete', 'one-time-code');
  });

  it('closes the field on Escape and forgets what was typed', async () => {
    open(undefined, { [ASK]: digits });
    const region = await openField();
    await userEvent.type(field(region), '12{Escape}');
    expect(within(region).queryByRole('textbox')).toBeNull();
    await userEvent.click(actionButton(region));
    await waitFor(() => expect(field(region)).toHaveValue(''));
  });

  it('sends the code with this card alone, says it is done, and keeps no trace of it', async () => {
    const { calls } = open(undefined, {
      [ASK]: digits,
      [APPROVE]: outcome({ done: [{ number: 1, summary: 'Virement', note: 'Demandé. Approuve-le dans Qonto.' }] }),
    });
    const region = await openField();
    await typeCode(region);
    expect(await within(region).findByRole('status')).toHaveTextContent('Fait · Demandé. Approuve-le dans Qonto.');
    expect(sent(calls, '/hub/v1/chat/proposals/approve')[0]!.body).toEqual({
      thread: 'lineup',
      items: [{ number: 1, rev: item(1, 'none').rev, proof: { code: CODE } }],
      cards: ['proof'],
    });
    expect(within(region).queryByRole('button')).toBeNull();
    await waitFor(() => expect(within(region).getByRole('status').closest('p')).toHaveFocus());
    expectCodeNowhere(calls);
  });

  it('clears the field as the code leaves, and says it is checking', async () => {
    let answer: (value: Response) => void = () => undefined;
    open(undefined, { [ASK]: digits });
    const mocked = globalThis.fetch;
    vi.stubGlobal('fetch', (input: string, init: RequestInit) =>
      String(input).endsWith('/approve') ? new Promise<Response>((resolve) => (answer = resolve)) : mocked(input, init),
    );
    const region = await openField();
    await typeCode(region);
    expect(field(region)).toHaveValue('');
    expect(field(region)).toHaveAttribute('readonly');
    expect(within(region).getByRole('status')).toHaveTextContent('Vérification…');
    answer(new Response(JSON.stringify(outcome({ failed: [{ number: 1, summary: 'Virement', error: 'Qonto a refusé.' }] }).body)));
    expect(await within(region).findByText(/Qonto a refusé\./)).toBeInTheDocument();
    expect(within(region).getByRole('status')).toHaveTextContent('Échec · Qonto a refusé.');
  });

  it('asks for the question again after a wrong code', async () => {
    const { calls } = open(undefined, { [ASK]: phrase(true), [APPROVE]: refusal(403, 'proof_refused') });
    const region = await openField();
    await typeCode(region);
    expect(await within(region).findByRole('alert')).toHaveTextContent('Ce code n’est pas bon ou n’est plus valable. Réessaie.');
    await waitFor(() => expect(sent(calls, '/hub/v1/chat/proposals/proof')).toHaveLength(2));
    await waitFor(() => expect(field(region)).toHaveFocus());
    expect(field(region)).toHaveValue('');
    expect(field(region)).toHaveAttribute('aria-invalid', 'true');
    expectCodeNowhere(calls);
  });

  it('waits out the block, and says how long', async () => {
    const { calls } = open(undefined, { [ASK]: digits, [APPROVE]: refusal(429, 'proof_blocked', { 'Retry-After': '900' }) });
    const region = await openField();
    await typeCode(region);
    expect(await within(region).findByRole('alert')).toHaveTextContent('Trop de codes faux : réessaie dans 15 min.');
    expect(within(region).queryByRole('textbox')).toBeNull();
    expect(actionButton(region)).toBeDisabled();
    vi.setSystemTime(new Date(NOW.getTime() + 901_000));
    await waitFor(() => expect(within(region).queryByRole('alert')).toBeNull(), { timeout: 2500 });
    expectCodeNowhere(calls);
  });

  it('says the block found when asking the question', async () => {
    open(undefined, { [ASK]: refusal(429, 'proof_blocked', { 'Retry-After': '120' }) });
    const region = await proofRegion();
    await userEvent.click(actionButton(region));
    expect(await within(region).findByRole('alert')).toHaveTextContent('réessaie dans 2 min');
  });

  it.each([ASK, APPROVE])('says the request changed (%s)', async (route) => {
    open(undefined, { [ASK]: digits, [route]: refusal(409, 'proposal_changed') });
    const region = await proofRegion();
    await userEvent.click(actionButton(region));
    if (route === APPROVE) {
      await waitFor(() => expect(field(region)).toBeInTheDocument());
      await typeCode(region);
    }
    expect(await within(region).findByRole('status')).toHaveTextContent(/a changé ou n’attend plus/);
    expect(within(region).queryByRole('button')).toBeNull();
  });

  it('declines without any proof', async () => {
    const { calls } = open(undefined, { 'POST /hub/v1/chat/proposals/decline': outcome({ declined: [1] }) });
    const region = await proofRegion();
    await userEvent.click(within(region).getByRole('button', { name: 'Refuser' }));
    expect(await within(region).findByRole('status')).toHaveTextContent('Refusée');
    expect(sent(calls, '/hub/v1/chat/proposals/decline')[0]!.body).toEqual({
      thread: 'lineup',
      items: [{ number: 1, rev: item(1, 'none').rev }],
    });
    expect(sent(calls, '/hub/v1/chat/proposals/proof')).toHaveLength(0);
  });

  it.each([
    ['running', null, 'En cours'],
    ['done', 'Porte déverrouillée.', 'Fait · Porte déverrouillée.'],
    ['failed', 'La serrure ne répond pas.', 'Échec · La serrure ne répond pas.'],
    ['declined', null, 'Refusée'],
    ['expired', null, 'Expirée · Redemande-la dans la discussion.'],
    ['replaced', null, 'Remplacée'],
    ['later_status', null, 'Terminée'],
  ])('shows a card that is %s, with nothing left to tap', async (status, note, words) => {
    open([proofItem({ status: status as CardItem['status'], note })]);
    const region = await proofRegion();
    expect(within(region).getByRole('status').textContent).toBe(words);
    expect(within(region).queryByRole('button')).toBeNull();
    expect(within(region).queryByRole('timer')).toBeNull();
  });

  it('draws a kind it does not know the same way', async () => {
    open([proofItem({}, { kind: 'safe', action: 'Ouvrir le coffre' })]);
    expect(within(await proofRegion('Ouvrir le coffre')).getByRole('button', { name: 'Ouvrir le coffre' })).toBeEnabled();
  });

  it('expires by itself and drops the code being typed', async () => {
    const { calls } = open([proofItem({}, { expires_at: later(60) })], { [ASK]: digits });
    const region = await openField();
    await userEvent.type(field(region), CODE);
    vi.setSystemTime(new Date(NOW.getTime() + 61_000));
    await waitFor(() => expect(within(region).queryByRole('textbox')).toBeNull(), { timeout: 2500 });
    expect(within(region).getByRole('status')).toHaveTextContent('Expirée');
    expect(within(region).queryByRole('button')).toBeNull();
    expectCodeNowhere(calls);
  });

  it('keeps nothing of a code once the chat is left', async () => {
    const { calls, router } = open(undefined, { [ASK]: digits });
    const region = await openField();
    await userEvent.type(field(region), CODE);
    await act(() => router.navigate('/today'));
    await waitFor(() => expect(region).not.toBeInTheDocument());
    expectCodeNowhere(calls);
    await act(() => router.navigate('/chat'));
    const again = await openField();
    expect(field(again)).toHaveValue('');
  });

  it('only declines a card it cannot show whole', async () => {
    open([proofItem({}, { action: 12 })]);
    expect(await screen.findByText(/ne peut pas être validée d’ici/)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Refuser' })).toBeEnabled();
    expect(screen.queryByRole('checkbox')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Tout accepter' })).toBeNull();
    for (const proof of [undefined, 'x', [], { kind: 'door', action: 'Ouvrir', text: '', expires_at: later(5) }])
      expect(proofOf({ proof })).toBeNull();
  });
});

describe('telling the hub this app draws proof cards', () => {
  const choice = message(12, {
    kind: 'choice',
    choice: { id: 'c_1', question: 'Quel jour ?', options: ['Lundi'], multiple: false, answered: null },
  });
  const sentMessage = message(13, { role: 'user', text: 'Ouvre' });

  async function everyWrite(features: string[]) {
    const { calls } = open(
      undefined,
      {
        'GET /hub/v1/chat/messages': { body: { messages: [choice, message(14, { kind: 'proposals', items: [item(2, 'none')] })], before: null } },
        'POST /hub/v1/chat/messages': { status: 202, body: { message: sentMessage, turn: { id: 't_1' } } },
        'POST /hub/v1/chat/choices/c_1': { status: 202, body: { turn: { id: 't_2' } } },
        [APPROVE]: outcome({}),
      },
      features,
    );
    await userEvent.click(await screen.findByRole('button', { name: 'Lundi' }));
    await userEvent.click(screen.getByRole('button', { name: 'Tout accepter' }));
    await userEvent.type(screen.getByRole('textbox', { name: 'Message' }), 'Ouvre{Enter}');
    const paths = ['/hub/v1/chat/choices/c_1', '/hub/v1/chat/proposals/approve', '/hub/v1/chat/messages'];
    await waitFor(() => expect(paths.map((path) => sent(calls, path).length)).toEqual([1, 1, 1]));
    return paths.map((path) => sent(calls, path)[0]!.body as { cards?: string[] });
  }

  it('says so with messages, choices and approvals when the hub lists proof_cards', async () => {
    for (const body of await everyWrite(['chat', 'proof_cards'])) expect(body.cards).toEqual(['proof']);
  });

  it('sends nothing new to a hub that does not', async () => {
    for (const body of await everyWrite(['chat'])) expect(body).not.toHaveProperty('cards');
  });
});

describe('a purchase to approve', () => {
  const CVC = '8317';
  const purchase = () =>
    proofItem(
      { summary: 'Payer 49,90 EUR' },
      {
        kind: 'payment',
        action: 'Payer',
        text: 'Payer 49.90 EUR chez shop.example',
        amount: '49.90',
        currency: 'EUR',
        shop: 'shop.example',
        card: 'Virtuelle •••• 4242',
        button: 'Pay now',
        destinations: '',
        also_shows: '',
        notice: 'Seul le prix affiché est contrôlé.',
      },
    );
  const payButton = (region: HTMLElement) => within(region).getByRole('button', { name: 'Payer' });

  async function openPurchase(routes: MockRoutes) {
    const opened = open([purchase()], routes, ['chat', 'proof_cards', 'payments']);
    const region = await proofRegion('Payer');
    await userEvent.click(payButton(region));
    const code = await within(region).findByRole('textbox', { name: 'Code pour «\u202fPayer\u202f»' });
    return { ...opened, region, code };
  }

  it('asks for the user’s code like any other card, and sends it with the security code', async () => {
    const { calls, region, code } = await openPurchase({
      [ASK]: digits,
      [APPROVE]: outcome({ done: [{ number: 1, summary: 'Payer', note: null }] }),
    });
    expect(sent(calls, '/hub/v1/chat/proposals/proof')[0]!.body).toMatchObject({ number: 1, way: 'code' });
    await userEvent.type(code, CODE);
    expect(payButton(region)).toBeDisabled();
    await userEvent.type(within(region).getByLabelText('Cryptogramme de la carte'), CVC);
    await userEvent.click(payButton(region));
    await waitFor(() => expect(sent(calls, '/hub/v1/chat/proposals/approve')).toHaveLength(1));
    expect(sent(calls, '/hub/v1/chat/proposals/approve')[0]!.body).toMatchObject({
      items: [{ number: 1, proof: { cvc: CVC, code: CODE } }],
    });
    expectCodeNowhere(calls);
    expect(document.body.innerHTML).not.toContain(CVC);
  });

  it('pays nothing on a wrong code: both fields are emptied and a new question is asked', async () => {
    const { calls, region, code } = await openPurchase({ [ASK]: digits, [APPROVE]: refusal(403, 'proof_refused') });
    await userEvent.type(code, CODE);
    await userEvent.type(within(region).getByLabelText('Cryptogramme de la carte'), CVC);
    await userEvent.click(payButton(region));
    await waitFor(() => expect(sent(calls, '/hub/v1/chat/proposals/proof')).toHaveLength(2));
    for (const input of region.querySelectorAll('input')) expect(input.value).toBe('');
  });

  it('refuses a security code that is not 3 or 4 digits before sending anything', async () => {
    const { calls, region, code } = await openPurchase({ [ASK]: digits });
    await userEvent.type(code, CODE);
    await userEvent.type(within(region).getByLabelText('Cryptogramme de la carte'), '12');
    await userEvent.click(payButton(region));
    expect(await within(region).findByText('Le cryptogramme fait 3 ou 4 chiffres.')).toBeInTheDocument();
    expect(sent(calls, '/hub/v1/chat/proposals/approve')).toHaveLength(0);
  });
});
