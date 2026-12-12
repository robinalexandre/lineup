import { QueryClient } from '@tanstack/react-query';
import { describe, expect, it } from 'vitest';
import type { HubResponse } from '../api/client';
import { HubError } from '../api/errors';
import { inResponse, mutateOptimistic, rollbackLine } from './optimistic';

interface Row {
  id: string;
  done: boolean;
}
type List = { rows: Row[] };

const KEY = ['rows'];

function setup(rows: Row[] = [{ id: 'a', done: false }, { id: 'b', done: false }]) {
  const queryClient = new QueryClient();
  queryClient.setQueryData<List>(KEY, { rows });
  const read = () => queryClient.getQueryData<List>(KEY)!.rows;
  return { queryClient, read };
}

const markDone = (rows: Row[], id: string, done = true) => rows.map((row) => (row.id === id ? { ...row, done } : row));

describe('mutateOptimistic', () => {
  it('shows the change before the server answers and keeps the server’s copy', async () => {
    const { queryClient, read } = setup();
    let seenWhileSending: Row[] = [];
    const result = await mutateOptimistic<List, Row>(queryClient, {
      key: KEY,
      apply: (data) => ({ rows: markDone(data.rows, 'a') }),
      send: async () => {
        seenWhileSending = read();
        return { id: 'a', done: true };
      },
      settle: (data, answer) => ({ rows: data.rows.map((row) => (row.id === answer.id ? answer : row)) }),
    });
    expect(seenWhileSending.find((row) => row.id === 'a')?.done).toBe(true);
    expect(result).toEqual({ ok: true, answer: { id: 'a', done: true } });
    expect(read().find((row) => row.id === 'a')?.done).toBe(true);
  });

  it('puts the list back when the server refuses', async () => {
    const { queryClient, read } = setup();
    const refusal = new HubError({ code: 'changed_elsewhere', status: 412, detail: 'changed' });
    const result = await mutateOptimistic<List, void>(queryClient, {
      key: KEY,
      apply: (data) => ({ rows: markDone(data.rows, 'a') }),
      send: () => Promise.reject(refusal),
    });
    expect(result).toEqual({ ok: false, error: refusal });
    expect(read().every((row) => !row.done)).toBe(true);
  });

  it('puts the list back when the network fails', async () => {
    const { queryClient, read } = setup();
    const offline = new HubError({ code: 'offline', status: 0, detail: 'no network' });
    const result = await mutateOptimistic<List, void>(queryClient, {
      key: KEY,
      apply: (data) => ({ rows: data.rows.filter((row) => row.id !== 'a') }),
      send: () => Promise.reject(offline),
    });
    expect(result.ok).toBe(false);
    expect(read().map((row) => row.id)).toEqual(['a', 'b']);
  });

  it('takes back only its own change when another write landed meanwhile', async () => {
    const { queryClient, read } = setup();
    await mutateOptimistic<List, void>(queryClient, {
      key: KEY,
      apply: (data) => ({ rows: markDone(data.rows, 'a') }),
      send: async () => {
        queryClient.setQueryData<List>(KEY, (old) => old && { rows: markDone(old.rows, 'b') });
        throw new HubError({ code: 'internal', status: 500, detail: 'boom' });
      },
      rollback: (data, before) => ({
        rows: data.rows.map((row) => (row.id === 'a' ? before.rows.find((old) => old.id === 'a')! : row)),
      }),
    });
    expect(read()).toEqual([
      { id: 'a', done: false },
      { id: 'b', done: true },
    ]);
  });

  it('changes the data inside a cached HubResponse', async () => {
    const queryClient = new QueryClient();
    queryClient.setQueryData<HubResponse<List>>(KEY, { data: { rows: [{ id: 'a', done: false }] }, status: 200, fromCache: false, offline: false });
    await mutateOptimistic<HubResponse<List>, void>(queryClient, {
      key: KEY,
      apply: inResponse((data: List) => ({ rows: markDone(data.rows, 'a') })),
      send: () => Promise.reject(new HubError({ code: 'offline', status: 0, detail: '' })),
    });
    expect(queryClient.getQueryData<HubResponse<List>>(KEY)?.data.rows[0]?.done).toBe(false);
  });

  it('says what was taken back and why in one line', () => {
    const line = rollbackLine('Rappel « Pain »', new HubError({ code: 'offline', status: 0, detail: '' }));
    expect(line).toContain('Rappel « Pain »');
    expect(line).not.toContain('\n');
  });
});
