/**
 * The one request helper every endpoint goes through (docs/hub-api.md §1, §2):
 *
 * - `Authorization: Bearer <token>` from the session, on every route but pairing;
 * - `Idempotency-Key` on every write, the same key on each retry of one call (§1.3);
 * - `If-None-Match` with the ETag of the last answer to the same GET, a `304` answering
 *   from that copy (§1.2), and `If-Match: "<rev>"` on writes that pass a `rev`;
 * - the error envelope mapped to `HubError`, network failures to `offline` / `timeout`;
 * - a `401` on an authenticated call reports to `onUnauthorized` (the session forgets the
 *   token and the app goes back to pairing).
 *
 * The app is served by the hub itself, so requests are same-origin: no CORS, and the
 * token never leaves this origin nor appears in a URL.
 */

import { slug, trackSlowLoad } from '../shared/usage';
import { HubError, asCode } from './errors';

export const API_PREFIX = '/hub/v1';

/** A slow GET, named after its resource ("/reminders/abc?x=1" is `api.reminders`), never its id. */
function noteSlowLoad(path: string, ms: number): void {
  const resource = path.replace(/^\//, '').split(/[/?]/)[0] ?? '';
  if (resource === 'usage') return;
  const name = slug(resource);
  if (name !== null) trackSlowLoad(`api.${name}`, ms);
}

export type Method = 'GET' | 'POST' | 'PUT' | 'PATCH' | 'DELETE';
export type QueryValue = string | number | boolean | null | undefined;

export interface RequestOptions {
  method?: Method;
  query?: Record<string, QueryValue>;
  /** Sent as JSON. */
  body?: unknown;
  /** Send the device token (default true). Pairing is the only route without it. */
  auth?: boolean;
  /** A write's key; generated when absent, `false` to send none. Ignored on GET. */
  idempotencyKey?: string | false;
  /** The item's `rev`, sent as `If-Match: "<rev>"` (§1.2). */
  ifMatch?: string;
  /** Keep and send the ETag of this GET (default true). */
  etag?: boolean;
  /** More headers, such as a step-up token (§2.7). */
  headers?: Record<string, string>;
  signal?: AbortSignal;
  /** Default 20 s. */
  timeoutMs?: number;
  /** Let the request outlive the page (the usage batch sent as it is hidden). */
  keepalive?: boolean;
}

/** What a call answered, with how: `fromCache` when a 304 or the offline copy served it. */
export interface HubResponse<T> {
  data: T;
  status: number;
  fromCache: boolean;
  /** The service worker answered from its copy because the network failed. */
  offline: boolean;
}

export interface HubClientOptions {
  getToken: () => string | null;
  /** Headers every call carries now: the live step-up token of a passkey check (§2.7). */
  getHeaders?: () => Record<string, string>;
  onUnauthorized?: (error: HubError) => void;
  fetch?: typeof fetch;
  newKey?: () => string;
  /** The API's origin; same-origin by default. */
  origin?: string;
  isOnline?: () => boolean;
}

interface CachedAnswer {
  etag: string;
  data: unknown;
}

/**
 * A fresh `Idempotency-Key`. A write that may be retried takes one before its first try and
 * passes it on every try (`idempotencyKey`), so a retry after a lost answer is replayed by
 * the server instead of creating a duplicate.
 */
export function newIdempotencyKey(): string {
  return randomKey();
}

function randomKey(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') return crypto.randomUUID();
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

export class HubClient {
  private readonly options: HubClientOptions;
  private readonly etags = new Map<string, CachedAnswer>();

  constructor(options: HubClientOptions) {
    this.options = options;
  }

  /** The decoded body of a call; see `send` for the answer's metadata. */
  async request<T>(path: string, options: RequestOptions = {}): Promise<T> {
    return (await this.send<T>(path, options)).data;
  }

  async send<T>(path: string, options: RequestOptions = {}): Promise<HubResponse<T>> {
    const method = options.method ?? 'GET';
    const url = this.url(path, options.query);
    const headers = new Headers({ ...this.options.getHeaders?.(), ...options.headers, Accept: 'application/json' });
    const auth = options.auth ?? true;
    if (auth) {
      const token = this.options.getToken();
      if (!token) {
        throw new HubError({ code: 'unauthorized', status: 401, detail: 'This device is not paired.' });
      }
      headers.set('Authorization', `Bearer ${token}`);
    }
    let body: string | undefined;
    if (options.body !== undefined) {
      headers.set('Content-Type', 'application/json');
      body = JSON.stringify(options.body);
    }
    if (method !== 'GET' && options.idempotencyKey !== false) {
      headers.set('Idempotency-Key', options.idempotencyKey ?? (this.options.newKey ?? randomKey)());
    }
    if (options.ifMatch) headers.set('If-Match', `"${options.ifMatch.replace(/"/g, '')}"`);
    const useEtag = method === 'GET' && (options.etag ?? true);
    const cached = useEtag ? this.etags.get(url) : undefined;
    if (cached) headers.set('If-None-Match', cached.etag);

    const started = performance.now();
    const response = await this.fetchWithTimeout(
      url,
      { method, headers, body, ...(options.keepalive ? { keepalive: true } : {}) },
      options,
    );
    if (method === 'GET' && response.ok) noteSlowLoad(path, performance.now() - started);

    if (response.status === 304 && cached) {
      return { data: cached.data as T, status: 304, fromCache: true, offline: false };
    }
    if (!response.ok) throw await this.error(response, auth);

    const data = (await this.decode(response)) as T;
    const etag = response.headers.get('ETag');
    if (useEtag && etag && response.status === 200) this.etags.set(url, { etag, data });
    const offline = response.headers.get('X-Lineup-Offline') === '1';
    return { data, status: response.status, fromCache: offline, offline };
  }

  /** A binary answer (a guide image, a meal photo: §9.4), with the token like any call. */
  async blob(path: string, options: Pick<RequestOptions, 'signal' | 'timeoutMs'> = {}): Promise<Blob> {
    const url = this.url(path);
    const token = this.options.getToken();
    if (!token) throw new HubError({ code: 'unauthorized', status: 401, detail: 'This device is not paired.' });
    const headers = new Headers({ Authorization: `Bearer ${token}` });
    const response = await this.fetchWithTimeout(url, { method: 'GET', headers }, options);
    if (!response.ok) throw await this.error(response, true);
    return response.blob();
  }

  /** Forget every kept answer: on sign-out, so nothing of the last device is reused. */
  forget(): void {
    this.etags.clear();
  }

  private url(path: string, query?: Record<string, QueryValue>): string {
    const params = new URLSearchParams();
    for (const [key, value] of Object.entries(query ?? {})) {
      if (value !== null && value !== undefined) params.set(key, String(value));
    }
    const text = params.toString();
    const clean = path.startsWith('/') ? path : `/${path}`;
    return `${this.options.origin ?? ''}${API_PREFIX}${clean}${text ? `?${text}` : ''}`;
  }

  private async fetchWithTimeout(url: string, init: RequestInit, options: RequestOptions): Promise<Response> {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort('timeout'), options.timeoutMs ?? 20_000);
    const relay = () => controller.abort(options.signal?.reason);
    options.signal?.addEventListener('abort', relay, { once: true });
    try {
      return await (this.options.fetch ?? fetch)(url, { ...init, signal: controller.signal, credentials: 'omit' });
    } catch (cause) {
      if (options.signal?.aborted) throw cause;
      if (controller.signal.aborted) {
        throw new HubError({ code: 'timeout', status: 0, detail: 'The server did not answer in time.', cause });
      }
      throw new HubError({ code: 'offline', status: 0, detail: 'The request did not reach the server.', cause });
    } finally {
      clearTimeout(timeout);
      options.signal?.removeEventListener('abort', relay);
    }
  }

  private async decode(response: Response): Promise<unknown> {
    if (response.status === 204) return undefined;
    const text = await response.text();
    if (!text) return undefined;
    try {
      return JSON.parse(text);
    } catch (cause) {
      throw new HubError({ code: 'decoding', status: response.status, detail: 'The answer is not JSON.', cause });
    }
  }

  private async error(response: Response, auth: boolean): Promise<HubError> {
    let envelope: Record<string, unknown> | undefined;
    try {
      const parsed: unknown = JSON.parse(await response.text());
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) envelope = parsed as Record<string, unknown>;
    } catch {
      envelope = undefined;
    }
    const retry = Number(response.headers.get('Retry-After'));
    const error = new HubError({
      code: asCode(envelope?.code, response.status),
      status: response.status,
      detail: typeof envelope?.detail === 'string' ? envelope.detail : `HTTP ${response.status}`,
      field: typeof envelope?.field === 'string' ? envelope.field : undefined,
      retryAfter: Number.isFinite(retry) && retry > 0 ? retry : undefined,
      body: envelope,
    });
    if (error.code === 'unauthorized' && auth) this.options.onUnauthorized?.(error);
    return error;
  }
}
