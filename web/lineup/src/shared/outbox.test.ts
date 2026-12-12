import { QueryClient } from '@tanstack/react-query';
import { describe, expect, it } from 'vitest';
import type { HubResponse, RequestOptions } from '../api/client';
import { HubError } from '../api/errors';
import { mutateOptimistic } from './optimistic';
import { MAX_AGE_MS, memoryOutbox, Outbox, queuesWrite, sameItem, type OutboxRequest } from './outbox';

interface Row {
  id: string;
  title: string;
}
type List = { rows: Row[] };
const KEY = ['rows'];

const offline = () => new HubError({ code: 'offline', status: 0, detail: 'no network' });
const refused = (code: 'changed_elsewhere' | 'invalid', status: number) =>
  new HubError({ code, status, detail: code, body: { code, detail: code } });

/** A hub that answers from `answer`, recording every call. */
function fakeHub(answer: (path: string, options: RequestOptions) => unknown) {
  const calls: { path: string; options: RequestOptions }[] = [];
  async function send<T>(path: string, options: RequestOptions = {}): Promise<HubResponse<T>> {
    calls.push({ path, options });
    const data = answer(path, options);
    if (data instanceof Error) throw data;
    return { data: data as T, status: 200, fromCache: false, offline: false };
  }
  const client = { send };
  return { client, calls };
}

function setup(answer: (path: string, options: RequestOptions) => unknown, now = () => 1_000) {
  const hub = fakeHub(answer);
  const outbox = new Outbox({ client: hub.client, storage: memoryOutbox(), now, newId: (() => { let n = 0; return () => `e${++n}`; })() });
  const queryClient = new QueryClient();
  queryClient.setQueryData<List>(KEY, { rows: [{ id: 'a', title: 'Pain' }] });
  const read = () => queryClient.getQueryData<List>(KEY)!.rows;
  return { ...hub, outbox, queryClient, read };
}

const create = (title: string, key = `key-${title}`): OutboxRequest => ({
  method: 'POST',
  path: '/rows',
  body: { title },
  idempotencyKey: key,
});

const rename = (id: string, title: string): OutboxRequest => ({ method: 'PUT', path: `/rows/${id}`, body: { title }, ifMatch: 'r1' });

describe('the web outbox', () => {
  it('queues an offline write that is safe to replay and keeps it shown', async () => {
    const { outbox, queryClient, read } = setup(() => offline());
    const result = await mutateOptimistic<List, Row>(
      queryClient,
      {
        key: KEY,
        apply: (data) => ({ rows: [...data.rows, { id: 'tmp', title: 'Lait' }] }),
        queue: { request: create('Lait') },
      },
      { label: 'Rappel « Lait »', outbox },
    );
    expect(result.ok && result.queued?.label).toBe('Rappel « Lait »');
    expect(read().map((row) => row.title)).toEqual(['Pain', 'Lait']);
    expect(outbox.all()).toHaveLength(1);
    expect(outbox.all()[0]).toMatchObject({ method: 'POST', path: '/rows', idempotencyKey: 'key-Lait', refresh: [KEY] });
  });

  it('rolls back an offline write that is not safe to replay', async () => {
    const { outbox, queryClient, read } = setup(() => offline());
    const result = await mutateOptimistic<List, Row>(
      queryClient,
      {
        key: KEY,
        apply: (data) => ({ rows: [...data.rows, { id: 'tmp', title: 'Lait' }] }),
        queue: { request: { method: 'POST', path: '/rows', body: { title: 'Lait' } } },
      },
      { outbox },
    );
    expect(result.ok).toBe(false);
    expect(read().map((row) => row.title)).toEqual(['Pain']);
    expect(outbox.size).toBe(0);
  });

  it('rolls back at once when the hub itself refuses, even with a queue', async () => {
    const { outbox, queryClient, read } = setup(() => refused('invalid', 422));
    const result = await mutateOptimistic<List, Row>(
      queryClient,
      { key: KEY, apply: (data) => ({ rows: [{ ...data.rows[0]!, title: '' }] }), queue: { request: rename('a', '') } },
      { outbox },
    );
    expect(result.ok).toBe(false);
    expect(read()[0]?.title).toBe('Pain');
    expect(outbox.size).toBe(0);
  });

  it('replays in order with the same key once the network is back', async () => {
    let online = false;
    const { outbox, calls } = setup((path) => (online ? { id: 'x', path } : offline()));
    outbox.enqueue(create('Lait'), 'Lait');
    outbox.enqueue(rename('a', 'Pain complet'), 'Pain');
    expect((await outbox.flush()).stoppedBy).toBeInstanceOf(HubError);
    expect(outbox.size).toBe(2);

    online = true;
    calls.length = 0;
    const result = await outbox.flush();
    expect(result.sent.map((entry) => entry.label)).toEqual(['Lait', 'Pain']);
    expect(calls.map((call) => call.path)).toEqual(['/rows', '/rows/a']);
    expect(calls[0]?.options.idempotencyKey).toBe('key-Lait');
    expect(calls[1]?.options.ifMatch).toBe('r1');
    expect(outbox.size).toBe(0);
  });

  it('drops a write that waited more than a day without sending it', async () => {
    let now = 1_000;
    const { outbox, calls } = setup(() => ({}), () => now);
    outbox.enqueue(create('Lait'), 'Lait');
    now += MAX_AGE_MS + 1;
    outbox.enqueue(rename('a', 'Pain complet'), 'Pain');
    const result = await outbox.flush();
    expect(result.expired.map((entry) => entry.label)).toEqual(['Lait']);
    expect(result.sent.map((entry) => entry.label)).toEqual(['Pain']);
    expect(calls.map((call) => call.path)).toEqual(['/rows/a']);
  });

  it('drops a replay the hub refuses as changed elsewhere and goes on with the rest', async () => {
    const { outbox } = setup((path) => (path === '/rows/a' ? refused('changed_elsewhere', 412) : {}));
    outbox.enqueue(rename('a', 'Pain complet'), 'Pain');
    outbox.enqueue(create('Lait'), 'Lait');
    const result = await outbox.flush();
    expect(result.refused.map((refusal) => [refusal.entry.label, refusal.error.code])).toEqual([['Pain', 'changed_elsewhere']]);
    expect(result.sent.map((entry) => entry.label)).toEqual(['Lait']);
    expect(outbox.size).toBe(0);
  });

  it('keeps everything when the replay meets a revoked pairing', async () => {
    const { outbox } = setup(() => new HubError({ code: 'unauthorized', status: 401, detail: '', body: { code: 'unauthorized' } }));
    outbox.enqueue(create('Lait'), 'Lait');
    const result = await outbox.flush();
    expect(result.stoppedBy).toBeInstanceOf(HubError);
    expect(outbox.size).toBe(1);
  });

  it('sends a new write on an item after the one queued for it', async () => {
    let online = false;
    const { outbox, queryClient, calls } = setup(() => (online ? { id: 'a', title: 'x' } : offline()));
    outbox.enqueue(rename('a', 'Pain complet'), 'Pain');

    // Still offline: the second write waits behind the first, without trying first.
    calls.length = 0;
    const queued = await mutateOptimistic<List, Row>(
      queryClient,
      { key: KEY, apply: (data) => data, queue: { request: rename('a', 'Pain de mie') } },
      { outbox },
    );
    expect(queued.ok && queued.queued).toBeTruthy();
    expect(calls.map((call) => call.path)).toEqual(['/rows/a']);
    expect(outbox.size).toBe(2);

    online = true;
    calls.length = 0;
    const sent = await mutateOptimistic<List, Row>(
      queryClient,
      { key: KEY, apply: (data) => data, queue: { request: rename('a', 'Baguette') } },
      { outbox },
    );
    expect(sent.ok && sent.answer).toBeTruthy();
    expect(calls.map((call) => (call.options.body as { title: string }).title)).toEqual(['Pain complet', 'Pain de mie', 'Baguette']);
  });

  it('queues only what never got the hub’s own answer', () => {
    expect(queuesWrite(offline())).toBe(true);
    expect(queuesWrite(new HubError({ code: 'timeout', status: 0, detail: '' }))).toBe(true);
    // The proxy while the agent restarts: no envelope.
    expect(queuesWrite(new HubError({ code: 'upstream', status: 502, detail: '' }))).toBe(true);
    expect(queuesWrite(new HubError({ code: 'not_found', status: 404, detail: '' }))).toBe(true);
    expect(queuesWrite(new HubError({ code: 'not_found', status: 404, detail: '', body: { code: 'not_found' } }))).toBe(false);
    expect(queuesWrite(refused('changed_elsewhere', 412))).toBe(false);
    expect(queuesWrite(new Error('boom'))).toBe(false);
  });

  it('knows which paths touch one item', () => {
    expect(sameItem('/reminders/a/done', '/reminders/a')).toBe(true);
    expect(sameItem('/reminders/a', '/reminders/b')).toBe(false);
    expect(sameItem('/sessions/remote/commands/1/cancel', '/sessions/remote/send')).toBe(false);
  });
});
