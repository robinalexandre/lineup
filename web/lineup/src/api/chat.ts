/**
 * The chat with the assistant (docs/hub-api.md §20): the `lineup` thread every paired app
 * shares, its turns, its event stream, and the actions that wait for the user's go.
 *
 * The event stream is read with `fetch`, never `EventSource`: the token goes in the
 * `Authorization` header and never in a URL.
 */

import type { ScreenContext } from '../shared/screenContext';
import { API_PREFIX, newIdempotencyKey, type HubClient } from './client';
import { currentStepUp } from '../auth/passkey';
import { lists } from '../shared/assistant';
import { HubError } from './errors';
import { STEP_UP_HEADER } from './location';
import type { Instant } from './types';

export type MessageKind = 'text' | 'voice' | 'progress' | 'report' | 'proposals' | 'choice' | 'result' | 'notice';
export type ItemStatus = 'pending' | 'running' | 'done' | 'failed' | 'declined' | 'expired' | 'replaced';
/** What the request that parked an action had read (§20.5). */
export type ReadKind = 'none' | 'others' | 'hostile';

export interface ChatFile {
  name: string;
  mimetype: string;
  size: number;
  sha256: string;
}

export interface CardItem {
  number: number;
  rev: string;
  /** The exact line of what will run. */
  summary: string;
  /** The same in one short line, its long texts cut (§20.5); absent from an older hub: read with `foldedLine`. */
  short?: string | undefined;
  read: ReadKind;
  status: ItemStatus;
  note: string | null;
  /** Needs the user's proof on its own card (§20.5); read with `proofOf`. */
  proof?: unknown;
  /** A `send_email_draft` write: the email as it will go (feature `mail_send`); read with `emailOf`. */
  email?: unknown;
  /** The send held after the go, cancellable until `undo_until`. */
  hold?: string | null;
  undo_until?: Instant | null;
}

export interface EmailAttachment {
  name: string;
  type: string | null;
  size: number | null;
}

/** The email an approval would send, exactly: who, the subject, the start of the text, its files. */
export interface EmailPreview {
  account: string | null;
  from: string;
  to: string[];
  cc: string[];
  bcc: string[];
  /** How many distinct addresses it goes to; null from a hub that does not say. */
  recipients: number | null;
  subject: string;
  /** The whole text, line breaks kept. */
  preview: string;
  attachments: EmailAttachment[];
  /** What the go names to say this card was shown. */
  digest: string;
}

const DIGEST = /^[0-9a-f]{64}$/;

/**
 * Whether a card item is an email to send, drawable or not: one this app can't draw is still
 * never approved, only declined.
 */
export function isEmailItem(item: Pick<CardItem, 'email'>): boolean {
  return item.email !== undefined && item.email !== null;
}

const strings = (value: unknown): string[] | null =>
  Array.isArray(value) && value.every((entry) => typeof entry === 'string') ? (value as string[]) : null;

const count = (value: unknown): value is number => typeof value === 'number' && Number.isInteger(value) && value >= 0;

/**
 * The email of a card item, or null when there is none or this app can't draw all of it. Every
 * field the digest covers is read strictly: one missing or of another shape (a cc that is not a
 * list, a file without its type or size, no digest) and there is no card, since a field shown
 * empty would be approved unseen. Such an item is never approved here (`isEmailItem`), only
 * declined (docs/hub-api.md §27). Only the count may be missing: the lists shown give it.
 */
export function emailOf(item: Pick<CardItem, 'email'>): EmailPreview | null {
  const raw = item.email;
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const email = raw as Record<string, unknown>;
  const to = strings(email.to);
  const cc = strings(email.cc);
  const bcc = strings(email.bcc);
  if (typeof email.account !== 'string' || typeof email.from !== 'string') return null;
  if (typeof email.subject !== 'string' || typeof email.preview !== 'string') return null;
  if (!to || !cc || !bcc || to.length + cc.length + bcc.length === 0) return null;
  if (typeof email.digest !== 'string' || !DIGEST.test(email.digest)) return null;
  if (email.recipients !== undefined && !(count(email.recipients) && email.recipients > 0)) return null;
  if (!Array.isArray(email.attachments)) return null;
  const attachments: EmailAttachment[] = [];
  for (const entry of email.attachments as unknown[]) {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) return null;
    const { name, type, size } = entry as { name?: unknown; type?: unknown; size?: unknown };
    if (typeof name !== 'string' || typeof type !== 'string' || !count(size)) return null;
    attachments.push({ name, type, size });
  }
  return {
    account: email.account,
    from: email.from,
    to,
    cc,
    bcc,
    recipients: count(email.recipients) ? email.recipients : null,
    subject: email.subject,
    preview: email.preview,
    attachments,
    digest: email.digest,
  };
}

/** What the user checks and proves on an action's card (§20.5). */
export interface Proof {
  /** `door`, `car`, `transfer`, or a later kind drawn the same way. */
  kind: string;
  /** The button, in the user's language. */
  action: string;
  /** Plain text, its line breaks kept. */
  text: string;
  expires_at: Instant;
  /** A purchase to pay (`kind` is `payment`, §45): what the user checks before the code. */
  payment?: PaymentAsked;
}

export interface PaymentAsked {
  amount: string;
  currency: string;
  shop: string;
  card: string;
  destinations: string;
  also_shows: string;
  notice: string;
}

const PAYMENT_FIELDS = ['amount', 'currency', 'shop', 'card', 'destinations', 'also_shows', 'notice'] as const;

/** Null when a field the user must see is missing: such a payment is only ever declined. */
function paymentOf(raw: Record<string, unknown>): PaymentAsked | null {
  const read = Object.fromEntries(PAYMENT_FIELDS.map((field) => [field, typeof raw[field] === 'string' ? (raw[field] as string) : '']));
  const asked = read as unknown as PaymentAsked;
  return asked.amount && asked.currency && asked.shop && asked.card ? asked : null;
}

export function isProofItem(item: Pick<CardItem, 'proof'>): boolean {
  return item.proof !== undefined && item.proof !== null;
}

/** Null when there is none or it can't be shown whole: such an item is only ever declined. */
export function proofOf(item: Pick<CardItem, 'proof'>): Proof | null {
  const raw = item.proof;
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const { kind, action, text, expires_at } = raw as Record<string, unknown>;
  if (typeof kind !== 'string' || typeof action !== 'string' || !action.trim()) return null;
  if (typeof text !== 'string' || !text.trim()) return null;
  if (typeof expires_at !== 'string' || Number.isNaN(Date.parse(expires_at))) return null;
  if (kind === 'payment') {
    const payment = paymentOf(raw as Record<string, unknown>);
    return payment ? { kind, action, text, expires_at, payment } : null;
  }
  return { kind, action, text, expires_at };
}

export interface ProofQuestion {
  authenticator: boolean;
  /** Positions in the secret phrase, from 1; empty when the phrase is not asked. */
  letters: number[];
  expires_at: Instant | null;
}

export interface Choice {
  id: string;
  question: string;
  options: string[];
  multiple: boolean;
  answered: string[] | null;
  /** Asked in another chat (whatsapp, telegram) too: the reply comes there. Absent from older hubs. */
  thread?: string | null;
}

/** What a coding job's report is about (§20.2): shown in short, its `detail` folded. */
export interface JobReport {
  /** Its title and its state, in the server's words. */
  head: string;
  /** The report under it, markdown; empty when there is none. */
  detail: string;
  pullRequest: string | null;
  /** What it leaves for the user: the question it asks, what to do. */
  needs: string | null;
}

export interface ChatMessage {
  id: string;
  seq: number;
  role: 'user' | 'assistant';
  kind: MessageKind;
  text: string;
  files: ChatFile[];
  transcript: string | null;
  created_at: Instant;
  turn: string | null;
  device: string | null;
  reply_to: string | null;
  mark: 'waiting' | 'done' | 'failed' | null;
  items: CardItem[];
  choice: Choice | null;
  /** The other side's emoji on it (§20.9); missing from an older hub. */
  reaction?: string | null;
  /** The expression the assistant gave its face with this reply (§44); a name the app may not know. */
  expression?: string | null;
  /** A coding job's report; missing from any other message and from an older hub. Read with `jobOf`. */
  job?: unknown;
  /** What the request that wrote it had read; missing from an older hub (§20.2). */
  read?: ReadKind;
  /** Said after a location tool: hidden from this browser until a passkey check (§2.7). */
  positions?: boolean;
}

/** A message's read level, an assistant's message from a hub that does not say counting as `others`. */
export function readOf(message: ChatMessage): ReadKind {
  return message.read ?? (message.role === 'user' ? 'none' : 'others');
}

const PULL_REQUEST = /^https:\/\/[^\s()<>[\]"]+$/;

/** The job a report is about, or null when the message is not one or this app can't fold it. */
export function jobOf(message: Pick<ChatMessage, 'job'>): JobReport | null {
  const raw = message.job;
  if (!raw || typeof raw !== 'object') return null;
  const { head, detail, pull_request: pull, needs } = raw as Record<string, unknown>;
  if (typeof head !== 'string' || !head || typeof detail !== 'string') return null;
  return {
    head,
    detail,
    pullRequest: typeof pull === 'string' && PULL_REQUEST.test(pull) ? pull : null,
    needs: typeof needs === 'string' && needs ? needs : null,
  };
}

export type TurnStatus = 'queued' | 'running' | 'done' | 'failed' | 'cancelled';

export interface Turn {
  id: string;
  status: TurnStatus;
  message: string | null;
  reply: string | null;
  created_at: Instant;
  started_at: Instant | null;
  finished_at: Instant | null;
}

export interface ThreadState {
  working: boolean;
  turn: string | null;
  since: Instant | null;
  progress: string | null;
}

export interface Thread extends ThreadState {
  id: string;
  label: string;
  pending: number;
  voice?: { transcription: boolean; replies: boolean; max_seconds: number };
}

export interface Proposal {
  thread: string;
  number: number;
  rev: string;
  summary: string;
  short?: string | undefined;
  tool: string;
  kind: 'write' | 'plan';
  read: ReadKind;
  message: string | null;
  created_at: Instant;
  expires_at: Instant;
  proof?: unknown;
  email?: unknown;
  hold?: string | null;
  undo_until?: Instant | null;
}

export interface Outcome {
  thread: string;
  done: { number: number; summary: string; note: string | null }[];
  failed: { number: number; summary: string; error: string }[];
  declined: number[];
  message: ChatMessage | null;
}

export interface Upload {
  name: string;
  mimetype: string;
  /** Base64, without the `data:` prefix. */
  data: string;
}

export const LINEUP_THREAD = 'lineup';

export function getChat(client: HubClient) {
  return client.request<{ thread: Thread; threads: Thread[] }>('/chat', { etag: false });
}

export function listMessages(client: HubClient, query: { before?: number; after?: number; limit?: number } = {}) {
  return client.request<{ messages: ChatMessage[]; before: number | null }>('/chat/messages', {
    query,
    etag: false,
  });
}

/** The cards this app draws, told only to a hub that knows the field: an older one answers 422. */
const drawnCards = () => {
  const cards = [...(lists('proof_cards') ? ['proof'] : []), ...(lists('payments') ? ['payment'] : [])];
  return cards.length ? { cards } : {};
};

/** Whether the hub takes and keeps emoji reactions (§20.9). */
export const takesReactions = () => lists('chat_reactions');

/** Whether the hub reads the screen a message is written from (§20.10): an older one answers 422. */
export const sendsContext = () => lists('chat_context');

/** The emojis offered on a message of the assistant's; the hub takes any other too. */
export const REACTIONS = ['👍', '👎', '❤️', '🙏', '😂', '🎉'] as const;

/** A card and a question are answered by their own buttons, never by an emoji. */
export function canReact(message: ChatMessage): boolean {
  return message.role === 'assistant' && ['text', 'voice', 'report', 'result'].includes(message.kind);
}

/** Puts an emoji on a message of the assistant's, or takes it back (`null`). */
export function reactTo(client: HubClient, id: string, emoji: string | null) {
  return client.request<{ message: ChatMessage; turn: Turn | null }>(`/chat/messages/${encodeURIComponent(id)}/reaction`, {
    method: 'PUT',
    body: { emoji, ...drawnCards() },
    idempotencyKey: false,
  });
}

export function sendMessage(client: HubClient, body: { text: string; files?: Upload[]; reply_to?: string; context?: ScreenContext }, key = newIdempotencyKey()) {
  return client.request<{ message: ChatMessage; turn: Turn }>('/chat/messages', {
    method: 'POST',
    body: {
      text: body.text,
      ...(body.files?.length ? { files: body.files } : {}),
      ...(body.reply_to ? { reply_to: body.reply_to } : {}),
      ...drawnCards(),
      ...(takesReactions() ? { reactions: true } : {}),
      ...(body.context && sendsContext() ? { context: body.context } : {}),
    },
    idempotencyKey: key,
    timeoutMs: 120_000,
  });
}

export function getTurn(client: HubClient, id: string) {
  return client.request<{ turn: Turn }>(`/chat/turns/${encodeURIComponent(id)}`, { etag: false });
}

export function cancelTurn(client: HubClient, id: string) {
  return client.request<{ turn: Turn }>(`/chat/turns/${encodeURIComponent(id)}/cancel`, {
    method: 'POST',
    idempotencyKey: false,
  });
}

export function listProposals(client: HubClient, thread = LINEUP_THREAD) {
  return client.request<{ proposals: Proposal[] }>('/chat/proposals', { query: { thread }, etag: false });
}

export type Decision = 'approve' | 'decline';

/**
 * One action of a decision. An email also names the digest of the card this app drew, which
 * the hub requires before it sends it (`409 card_unseen` otherwise).
 */
export interface Chosen {
  number: number;
  rev: string;
  email?: string;
  /** An item with `proof`, approved alone. In this request only: never kept. */
  proof?: { code: string } | { cvc: string; code: string };
}

/** What to ask for one card's proof. The web app takes codes only. */
export async function askProof(client: HubClient, item: { number: number; rev: string }): Promise<ProofQuestion> {
  const answer = await client.request<{ question?: Partial<ProofQuestion> }>('/chat/proposals/proof', {
    method: 'POST',
    body: { thread: LINEUP_THREAD, number: item.number, rev: item.rev, way: 'code' },
    idempotencyKey: false,
  });
  const question = answer?.question;
  const letters = Array.isArray(question?.letters) ? question.letters.filter((n) => Number.isInteger(n) && n > 0) : [];
  if (!question || (!question.authenticator && !letters.length)) {
    throw new HubError({ code: 'decoding', status: 200, detail: 'No question in the answer.' });
  }
  return { authenticator: question.authenticator === true, letters, expires_at: question.expires_at ?? null };
}

/** Each action by number and rev, all or nothing (`409 proposal_changed` with `current`). */
export function decide(
  client: HubClient,
  decision: Decision,
  items: Chosen[],
  thread = LINEUP_THREAD,
  key = newIdempotencyKey(),
) {
  return client.request<{ outcome: Outcome }>(`/chat/proposals/${decision}`, {
    method: 'POST',
    body: { thread, items, ...(decision === 'approve' ? drawnCards() : {}) },
    idempotencyKey: key,
    timeoutMs: 90_000,
  });
}

export function answerChoice(client: HubClient, id: string, selected: string[]) {
  return client.request<{ turn: Turn }>(`/chat/choices/${encodeURIComponent(id)}`, {
    method: 'POST',
    body: { selected, ...drawnCards() },
    idempotencyKey: false,
  });
}

export function chatFile(client: HubClient, sha256: string) {
  return client.blob(`/chat/files/${encodeURIComponent(sha256)}`);
}

// --- The event stream ----------------------------------------------------------------------

export type ChatEvent =
  | { event: 'message' | 'message_changed'; id: number | null; data: ChatMessage }
  | { event: 'turn'; id: null; data: Turn }
  | { event: 'state'; id: null; data: ThreadState }
  | { event: 'proposals'; id: null; data: { thread: string; proposals: Proposal[] } };

/**
 * Cuts a text/event-stream into events. Feed it chunks as they come; it keeps the part of
 * an event not received yet. Comments (`: keep-alive`) and unknown events are skipped.
 */
export function sseParser(onEvent: (event: ChatEvent) => void): (chunk: string) => void {
  let buffer = '';
  return (chunk: string) => {
    buffer += chunk.replace(/\r\n?/g, '\n');
    let end = buffer.indexOf('\n\n');
    while (end !== -1) {
      const block = buffer.slice(0, end);
      buffer = buffer.slice(end + 2);
      end = buffer.indexOf('\n\n');
      let name = 'message';
      let id: number | null = null;
      const data: string[] = [];
      for (const line of block.split('\n')) {
        if (line.startsWith(':')) continue;
        const colon = line.indexOf(':');
        const field = colon === -1 ? line : line.slice(0, colon);
        const value = colon === -1 ? '' : line.slice(colon + 1).replace(/^ /, '');
        if (field === 'event') name = value;
        else if (field === 'id') id = Number.isFinite(Number(value)) ? Number(value) : null;
        else if (field === 'data') data.push(value);
      }
      if (!data.length) continue;
      if (!['message', 'message_changed', 'turn', 'state', 'proposals'].includes(name)) continue;
      try {
        onEvent({ event: name, id, data: JSON.parse(data.join('\n')) } as ChatEvent);
      } catch {
        // A malformed event is dropped; the next reconnect replays from the last id.
      }
    }
  };
}

export interface StreamOptions {
  getToken: () => string | null;
  after: number | null;
  signal: AbortSignal;
  onEvent: (event: ChatEvent) => void;
  fetch?: typeof fetch;
}

/** Reads the stream until the server closes it (it does every few minutes) or `signal` aborts. */
export async function readChatStream({ getToken, after, signal, onEvent, fetch: fetcher }: StreamOptions) {
  const token = getToken();
  if (!token) throw new HubError({ code: 'unauthorized', status: 401, detail: 'This device is not paired.' });
  const headers = new Headers({ Accept: 'text/event-stream', Authorization: `Bearer ${token}` });
  if (after !== null) headers.set('Last-Event-ID', String(after));
  const stepUp = currentStepUp();
  if (stepUp) headers.set(STEP_UP_HEADER, stepUp);
  const response = await (fetcher ?? fetch)(`${API_PREFIX}/chat/events`, {
    headers,
    signal,
    credentials: 'omit',
    cache: 'no-store',
  });
  if (!response.ok || !response.body) {
    const retry = Number(response.headers.get('Retry-After'));
    throw new HubError({
      code: response.status === 401 ? 'unauthorized' : response.status === 429 ? 'rate_limited' : 'unknown',
      status: response.status,
      detail: `HTTP ${response.status}`,
      retryAfter: Number.isFinite(retry) && retry > 0 ? retry : undefined,
    });
  }
  const feed = sseParser(onEvent);
  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    feed(decoder.decode(value, { stream: true }));
  }
}
