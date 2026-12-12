import { render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { AppProviders, createQueryClient } from '../app/App';
import { mockFetch, signIn } from '../test/renderApp';
import { outbox } from './appOutbox';
import { MAX_AGE_MS, STORAGE_KEY, type OutboxEntry } from './outbox';

afterEach(() => {
  vi.unstubAllGlobals();
});

const entry = (extra: Partial<OutboxEntry>): OutboxEntry => ({
  id: 'e1',
  label: 'Rappel « Pain »',
  method: 'PUT',
  path: '/reminders/pain',
  body: { title: 'Pain' },
  ifMatch: 'r1',
  createdAt: Date.now(),
  attempts: 1,
  refresh: [['reminders']],
  ...extra,
});

function start(entries: OutboxEntry[]) {
  window.localStorage.setItem(STORAGE_KEY, JSON.stringify(entries));
  signIn();
}

describe('the outbox relay', () => {
  it('sends what waits as soon as the app starts', async () => {
    start([entry({})]);
    const calls = mockFetch({ 'PUT /hub/v1/reminders/pain': { body: { reminder: { id: 'pain' } } } });
    render(<AppProviders queryClient={createQueryClient()}>{null}</AppProviders>);
    await waitFor(() => expect(calls.filter((call) => call.method === 'PUT')).toHaveLength(1));
    expect(calls[0]?.headers.get('If-Match')).toBe('"r1"');
    await waitFor(() => expect(outbox.size).toBe(0));
  });

  it('says a replay the hub refused was not saved, and drops it', async () => {
    start([entry({})]);
    mockFetch({ 'PUT /hub/v1/reminders/pain': { status: 412, body: { code: 'changed_elsewhere', detail: 'Changed.' } } });
    render(<AppProviders queryClient={createQueryClient()}>{null}</AppProviders>);
    expect(await screen.findByText(/Rappel « Pain »\s*: pas enregistré/)).toBeInTheDocument();
    expect(outbox.size).toBe(0);
  });

  it('drops unsent a write that waited more than a day, and says so', async () => {
    start([entry({ createdAt: Date.now() - MAX_AGE_MS - 1000 })]);
    const calls = mockFetch({});
    render(<AppProviders queryClient={createQueryClient()}>{null}</AppProviders>);
    expect(await screen.findByText(/Rappel « Pain »\s*: pas envoyé/)).toBeInTheDocument();
    expect(calls.filter((call) => call.method !== 'GET')).toEqual([]);
    expect(outbox.size).toBe(0);
  });
});
