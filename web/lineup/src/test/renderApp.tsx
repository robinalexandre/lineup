/**
 * The whole app (routes, session, scope, toasts) in memory, at a path, with `fetch`
 * answered by `routes`: what an integration test of a screen needs.
 */

import { render } from '@testing-library/react';
import { createMemoryRouter, RouterProvider } from 'react-router';
import { vi } from 'vitest';
import { AppProviders, createQueryClient } from '../app/App';
import { BASE_PATH } from '../app/links';
import { appRoutes } from '../app/routes';
import { tokenStore } from '../auth/tokenStore';
import { fixtures } from './fixtures';

export type MockAnswer = { status?: number; body?: unknown; headers?: Record<string, string> };
export type MockRoutes = Record<string, MockAnswer | ((init: RequestInit, url: URL) => MockAnswer)>;

export interface FetchCall {
  method: string;
  path: string;
  headers: Headers;
  body: unknown;
}

/** Answers `fetch` from `"METHOD /path"` keys (the path without the query). */
export function mockFetch(routes: MockRoutes): FetchCall[] {
  const calls: FetchCall[] = [];
  vi.stubGlobal(
    'fetch',
    vi.fn(async (input: string | URL | Request, init: RequestInit = {}) => {
      const url = new URL(String(input), 'http://localhost');
      const method = init.method ?? 'GET';
      calls.push({
        method,
        path: url.pathname + url.search,
        headers: new Headers(init.headers),
        body: typeof init.body === 'string' ? JSON.parse(init.body) : undefined,
      });
      const entry = routes[`${method} ${url.pathname}`];
      if (!entry) return new Response(JSON.stringify({ detail: 'Not found.', code: 'not_found' }), { status: 404 });
      const answer = typeof entry === 'function' ? entry(init, url) : entry;
      return new Response(answer.body === undefined ? null : JSON.stringify(answer.body), {
        status: answer.status ?? 200,
        headers: { 'Content-Type': 'application/json', ...answer.headers },
      });
    }),
  );
  return calls;
}

/**
 * Over `mockFetch`: the requests `match` picks fail as a lost network would, until `back()`.
 * Call it after `mockFetch`.
 */
export function unreachable(match: (method: string, path: string) => boolean) {
  const answered = globalThis.fetch;
  let down = true;
  vi.stubGlobal('fetch', (input: string | URL | Request, init: RequestInit = {}) => {
    const url = new URL(String(input), 'http://localhost');
    if (down && match(init.method ?? 'GET', url.pathname)) return Promise.reject(new TypeError('Failed to fetch'));
    return answered(input, init);
  });
  return {
    back: () => {
      down = false;
    },
  };
}

export function signIn(): void {
  tokenStore.set({ token: fixtures.devicePair.token, device: { ...fixtures.devicePair.device, name: 'PC' } });
}

export function renderApp(path: string) {
  const router = createMemoryRouter(appRoutes, { basename: BASE_PATH, initialEntries: [`${BASE_PATH}${path}`] });
  const queryClient = createQueryClient();
  queryClient.setDefaultOptions({ queries: { retry: false, refetchInterval: false } });
  const view = render(
    <AppProviders queryClient={queryClient}>
      <RouterProvider router={router} />
    </AppProviders>,
  );
  return { ...view, router, queryClient };
}
