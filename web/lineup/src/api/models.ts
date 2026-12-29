/**
 * The models the assistant may answer with (docs/hub-api.md §36, `hub_models.py`): the
 * server's own first, the ones added in the app, and the one that answers.
 *
 * Secrets go one way: an API key or a plan's token goes to the hub in one request body and
 * never comes back; nothing here keeps one. Answers are read leniently: an unknown field is
 * skipped, an unknown provider or engine shown by its name, and one odd model never hides the
 * others.
 */

import { queryOptions } from '@tanstack/react-query';
import { newIdempotencyKey, type HubClient } from './client';

export type Engine = 'api' | 'subscription' | 'chatgpt-subscription' | 'copilot-subscription';
export const ENGINES: readonly Engine[] = ['api', 'subscription', 'chatgpt-subscription', 'copilot-subscription'];

/** The account a plan signs in to with a code, one login per server; null for the other engines. */
export function signInAccount(engine: string): string | null {
  if (engine === 'chatgpt-subscription') return 'ChatGPT';
  if (engine === 'copilot-subscription') return 'GitHub';
  return null;
}

export function needsSignIn(model: Model): boolean {
  return signInAccount(model.engine) !== null && model.signed_in === false;
}

export interface ModelProvider {
  id: string;
  name: string;
  engines: Engine[];
  needs_key: boolean;
  local: boolean;
  default_url: string | null;
  model_required: boolean;
  default_model: string | null;
}

export interface Model {
  id: string;
  label: string;
  provider: string;
  provider_name: string;
  engine: Engine | string;
  model: string | null;
  base_url: string | null;
  source: 'server' | 'app';
  active: boolean;
  has_api_key: boolean;
  signed_in: boolean | null;
  removable: boolean;
  /** The server's model turned off: listed, not offered, not pickable. */
  off: boolean;
}

export interface ModelRoles {
  /** The model of the background work (the server's own model calls); null follows the chat's. */
  background: string | null;
}

export interface Models {
  active: string;
  /** Who does what; null from a server that has no roles (the background follows the chat there). */
  roles: ModelRoles | null;
  providers: ModelProvider[];
  models: Model[];
}

export interface NewModel {
  provider: string;
  engine: Engine;
  model?: string;
  label?: string;
  api_key?: string;
  token?: string;
  base_url?: string;
}

export type TestResult = { ok: true } | { ok: false; error: string; detail: string };

export interface SignIn {
  signed_in: boolean;
  url?: string;
  code?: string;
}

const text = (value: unknown): string => (typeof value === 'string' ? value : '');
const textOrNull = (value: unknown): string | null => (typeof value === 'string' && value ? value : null);

function readProvider(raw: unknown): ModelProvider | null {
  if (!raw || typeof raw !== 'object') return null;
  const p = raw as Record<string, unknown>;
  if (!text(p.id)) return null;
  const listed = Array.isArray(p.engines) ? p.engines : ['api'];
  const engines = listed.filter((e): e is Engine => ENGINES.includes(e as Engine));
  // It answers only in ways a later version of this app knows: nothing to offer here.
  if (listed.length && !engines.length) return null;
  return {
    id: text(p.id),
    name: text(p.name) || text(p.id),
    engines: engines.length ? engines : ['api'],
    needs_key: p.needs_key === true,
    local: p.local === true,
    default_url: textOrNull(p.default_url),
    model_required: p.model_required !== false,
    default_model: textOrNull(p.default_model),
  };
}

export function readModel(raw: unknown): Model | null {
  if (!raw || typeof raw !== 'object') return null;
  const m = raw as Record<string, unknown>;
  if (!text(m.id)) return null;
  return {
    id: text(m.id),
    label: text(m.label) || text(m.model) || text(m.provider),
    provider: text(m.provider),
    provider_name: text(m.provider_name) || text(m.provider),
    engine: text(m.engine) || 'api',
    model: textOrNull(m.model),
    base_url: textOrNull(m.base_url),
    source: m.source === 'server' ? 'server' : 'app',
    active: m.active === true,
    has_api_key: m.has_api_key === true,
    signed_in: typeof m.signed_in === 'boolean' ? m.signed_in : null,
    removable: m.removable === true,
    off: m.off === true,
  };
}

export function readModels(raw: unknown): Models {
  const data = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>;
  const models = (Array.isArray(data.models) ? data.models : []).map(readModel).filter((m): m is Model => m !== null);
  const providers = (Array.isArray(data.providers) ? data.providers : [])
    .map(readProvider)
    .filter((p): p is ModelProvider => p !== null);
  const active = text(data.active) || models.find((m) => m.active)?.id || 'server';
  const roles =
    data.roles && typeof data.roles === 'object'
      ? { background: textOrNull((data.roles as Record<string, unknown>).background) }
      : null;
  return { active, roles, providers, models: models.map((m) => ({ ...m, active: m.id === active })) };
}

export function modelsQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['models'] as const,
    queryFn: async () => readModels(await client.request<unknown>('/models')),
  });
}

function readTest(raw: unknown): TestResult {
  const test = ((raw && typeof raw === 'object' ? (raw as Record<string, unknown>).test : null) ?? {}) as Record<string, unknown>;
  if (test.ok === true) return { ok: true };
  return { ok: false, error: text(test.error) || 'refused', detail: text(test.detail) };
}

/** Saved on the hub; the key and the token are never sent back. */
export async function addModel(client: HubClient, body: NewModel, key = newIdempotencyKey()): Promise<Model> {
  const answer = await client.request<{ model: unknown }>('/models', { method: 'POST', body, idempotencyKey: key });
  const model = readModel(answer?.model);
  if (!model) throw new Error('No model in the answer.');
  return model;
}

/** One short question to a model described here, nothing kept. */
export async function testNewModel(client: HubClient, body: NewModel): Promise<TestResult> {
  return readTest(await client.request<unknown>('/models/test', { method: 'POST', body }));
}

export async function testModel(client: HubClient, id: string): Promise<TestResult> {
  return readTest(await client.request<unknown>(`/models/${encodeURIComponent(id)}/test`, { method: 'POST', body: {} }));
}

/** Applied from the next message on. */
export async function pickModel(client: HubClient, id: string): Promise<Models> {
  return readModels(await client.request<unknown>('/models/active', { method: 'PUT', body: { id } }));
}

export function removeModel(client: HubClient, id: string) {
  return client.request<void>(`/models/${encodeURIComponent(id)}`, { method: 'DELETE' });
}

/** The server's own model turned off or on again: its settings live on the server, so it is never removed. */
export async function turnServerModel(client: HubClient, on: boolean): Promise<Models> {
  return readModels(await client.request<unknown>('/models/server', { method: 'PUT', body: { on } }));
}

/** The background work given to a model of the list, or back to the chat's (null), from the next call. */
export async function setBackgroundModel(client: HubClient, id: string | null): Promise<Models> {
  return readModels(await client.request<unknown>('/models/roles', { method: 'PUT', body: { background: id } }));
}

/** The models the chat's switch offers: the server's own drops out once turned off. */
export function offered(models: Models): Model[] {
  return models.models.filter((model) => !model.off || model.active);
}

/** A ChatGPT or GitHub Copilot plan's device code: the page to open and the code to type there. */
export async function signInModel(client: HubClient, id: string): Promise<SignIn> {
  const answer = await client.request<{ sign_in?: Record<string, unknown> }>(`/models/${encodeURIComponent(id)}/sign-in`, {
    method: 'POST',
    body: {},
  });
  return readSignIn(answer?.sign_in);
}

/** A device code as the hub answers it, for a model's plan or a feature's (§2.8). */
export function readSignIn(raw: unknown): SignIn {
  const found = raw && typeof raw === 'object' ? (raw as Record<string, unknown>) : {};
  return { signed_in: found.signed_in === true, url: textOrNull(found.url) ?? undefined, code: textOrNull(found.code) ?? undefined };
}

/** Only an https page from the hub is opened. */
export function safeUrl(url: string | undefined): string | null {
  if (!url) return null;
  try {
    return new URL(url).protocol === 'https:' ? url : null;
  } catch {
    return null;
  }
}
