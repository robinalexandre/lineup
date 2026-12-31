/** The assistant's name, persona and face, set from the app (docs/hub-api.md §44). */

import type { HubClient } from './client';
import type { Instant } from './types';

/** `api_level` from which a server has these routes; before, the app keeps the initial. */
export const IDENTITY_LEVEL = 8;

export interface FaceVersion {
  id: string;
  /** `<sha256>.jpg`, read at `/assistant/faces/<image>`. */
  image: string;
  source: 'upload' | 'generated' | 'refined';
  /** The version a refined one started from. */
  from: string | null;
  description: string;
  created_at: Instant | null;
  /** Its portraits by expression, each read as `image` is; absent from an older server. */
  expressions?: Record<string, string>;
}

/** An expression the assistant added to its face: a name of its own and the few words it is drawn from. */
export interface CustomExpression {
  name: string;
  look: string;
  motion: string;
}

export interface Identity {
  name: string;
  name_set_here: boolean;
  name_limit: number;
  persona: string;
  persona_source: 'app' | 'file';
  persona_limit: number;
  /** The chosen version's id; null: the initial. */
  face: string | null;
  /** Oldest first. A new one is never the face before the user chooses it. */
  versions: FaceVersion[];
  generation: { available: boolean; provider?: string; description_limit: number };
  /** The expressions a version can be given, one picture each; absent from an older server. */
  expressions?: {
    names: string[];
    available: boolean;
    /** Those the assistant added, oldest first; absent before API level 10. */
    custom?: CustomExpression[];
    /** Whether the assistant may add one by itself, and how many it may keep. */
    auto?: { enabled: boolean; limit: number };
  };
  /** The server's own reports take a new name at its next start. */
  restart_needed: boolean;
}

interface Answer {
  identity: Identity;
  version?: FaceVersion;
}

export const identityKey = ['assistant', 'identity'] as const;

export const identityQuery = (client: HubClient) => ({
  queryKey: identityKey,
  queryFn: async () => (await client.request<Answer>('/assistant/identity')).identity,
});

/** `null` gives a field back to the server's own settings; one left out stays. */
export function putIdentity(client: HubClient, changes: { name?: string | null; persona?: string | null }) {
  return client.request<Answer>('/assistant/identity', { method: 'PUT', body: changes });
}

/** A picture of the user's own, as a data URL: a new version, not yet the face. */
export function importFace(client: HubClient, image: string) {
  return client.request<Answer>('/assistant/face/versions', { method: 'POST', body: { image } });
}

/** Billed by the image provider: only ever called from the user's own press. */
export function generateFace(client: HubClient, description: string, from: string | null) {
  return client.request<Answer>('/assistant/face/generate', {
    method: 'POST',
    body: from ? { description, from } : { description },
    timeoutMs: 200_000,
  });
}

export function chooseFace(client: HubClient, version: string | null) {
  return client.request<Answer>('/assistant/face', { method: 'PUT', body: { version } });
}

export function dropFaceVersion(client: HubClient, id: string) {
  return client.request<Answer>(`/assistant/face/versions/${encodeURIComponent(id)}`, { method: 'DELETE' });
}

/** One expression of a version. Billed by the image provider: only ever from the user's own press. */
export function makeExpression(client: HubClient, version: string, expression: string) {
  return client.request<Answer>('/assistant/face/expressions', { method: 'POST', body: { version, expression }, timeoutMs: 200_000 });
}

/** Whether the assistant may add an expression by itself; those it made stay either way. */
export function setAutoExpressions(client: HubClient, enabled: boolean) {
  return client.request<Answer>('/assistant/face/expressions/auto', { method: 'PUT', body: { enabled } });
}

/** Forgets an expression the assistant added, with its pictures. */
export function forgetExpression(client: HubClient, name: string) {
  return client.request<Answer>(`/assistant/face/expressions/${encodeURIComponent(name)}`, { method: 'DELETE' });
}

export function dropExpressions(client: HubClient, version: string) {
  return client.request<Answer>(`/assistant/face/versions/${encodeURIComponent(version)}/expressions`, { method: 'DELETE' });
}
