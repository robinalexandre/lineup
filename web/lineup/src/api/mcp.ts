/**
 * Connected tools (docs/hub-api.md §39, `hub_mcp.py`): the tokens other tools reach Lineup with
 * over MCP, what each one did, and what one asks to send, which waits for the user. Served while
 * `/about` lists `mcp_server`. A token's secret is in the answer that made it and nowhere else.
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';
import type { Instant } from './types';

export type ToolScope = 'agenda' | 'reminders' | 'sessions' | 'pull_requests' | 'notes_read' | 'sessions_send' | 'notes_save' | (string & {});

export interface ConnectedTool {
  id: string;
  name: string;
  scopes: ToolScope[];
  state: 'live' | 'expired' | 'device_unpaired' | (string & {});
  created_at: Instant;
  expires_at: Instant;
  last_used_at: Instant | null;
}

export interface ConnectedTools {
  /** The address to give the tool. */
  endpoint: string;
  tokens: ConnectedTool[];
  scopes: { name: ToolScope; writes: boolean; available: boolean }[];
  days: { default: number; max: number };
}

export interface ToolCall {
  tool: string;
  outcome: 'ok' | 'asked' | 'saved' | 'refused' | 'failed' | (string & {});
  at: Instant;
}

export interface ToolRequest {
  id: string;
  token_id: string;
  /** The tool's name, as the user gave it. */
  name: string;
  tool: string;
  session: { id: string; title: string | null; machine: string | null };
  /** What would be sent, whole. */
  text: string;
  digest: string;
  state: 'pending' | 'sending' | 'sent' | 'denied' | 'expired' | 'canceled' | 'failed' | (string & {});
  detail: string | null;
  created_at: Instant;
  expires_at: Instant;
  answered_at: Instant | null;
}

export interface NewTool {
  name: string;
  scopes: ToolScope[];
  expires_in_days: number;
}

export const toolsKey = ['mcp-tokens'] as const;
export const toolRequestsKey = ['mcp-requests'] as const;

export function toolsQuery(client: HubClient) {
  return queryOptions({
    queryKey: toolsKey,
    queryFn: () => client.request<ConnectedTools>('/mcp/tokens'),
    retry: false,
  });
}

/** What waits first, then what was answered lately; read again often, as it expires. */
export function toolRequestsQuery(client: HubClient) {
  return queryOptions({
    queryKey: toolRequestsKey,
    queryFn: () => client.request<{ requests: ToolRequest[] }>('/mcp/requests'),
    refetchInterval: 10_000,
    retry: false,
  });
}

export function toolCallsQuery(client: HubClient, id: string, enabled: boolean) {
  return queryOptions({
    queryKey: ['mcp-calls', id] as const,
    queryFn: () => client.request<{ calls: ToolCall[] }>(`/mcp/tokens/${encodeURIComponent(id)}/calls`),
    enabled,
    retry: false,
  });
}

export function createTool(client: HubClient, body: NewTool) {
  return client.request<{ token: ConnectedTool; secret: string }>('/mcp/tokens', { method: 'POST', body });
}

export function revokeTool(client: HubClient, id: string) {
  return client.request<void>(`/mcp/tokens/${encodeURIComponent(id)}`, { method: 'DELETE' });
}

/** The digest says which text was on screen: the hub allows that one and no other. */
export function answerToolRequest(client: HubClient, request: ToolRequest, decision: 'allow' | 'deny') {
  return client.request<{ request: ToolRequest }>(`/mcp/requests/${encodeURIComponent(request.id)}/answer`, {
    method: 'POST',
    body: { decision, digest: request.digest },
  });
}

/** A sign-in through a browser page (§39.3), while `/about` lists `mcp_sign_in`. */
export interface SignInState {
  /** The address to give the tool. */
  endpoint: string;
  open_until: Instant | null;
}

/** Who shows a code. */
export interface SignInAsk {
  /** The name the tool gives itself; empty when it gave none. */
  client: string;
  /** Where the access goes once allowed. */
  redirect_host: string;
  /** A program on the computer where the page is open. */
  local: boolean;
  expires_at: Instant;
}

export type SignInAnswer = { code: string; decision: 'deny' } | ({ code: string; decision: 'allow' } & NewTool);

/** A note a tool saved (§39.4), while `/about` lists `mcp_notes`. */
export interface ToolNote {
  id: string;
  token_id: string;
  tool: string;
  name: string;
  title: string;
  at: Instant;
}

export const toolNotesKey = ['mcp-notes'] as const;

export function openSignIn(client: HubClient) {
  return client.request<SignInState>('/mcp/sign-in', { method: 'POST' });
}

export function closeSignIn(client: HubClient) {
  return client.request<void>('/mcp/sign-in', { method: 'DELETE' });
}

export function readSignInCode(client: HubClient, code: string) {
  return client.request<SignInAsk>('/mcp/sign-in/code', { method: 'POST', body: { code } });
}

export function answerSignIn(client: HubClient, body: SignInAnswer) {
  return client.request<{ state: string }>('/mcp/sign-in/answer', { method: 'POST', body });
}

export function toolNotesQuery(client: HubClient) {
  return queryOptions({
    queryKey: toolNotesKey,
    queryFn: () => client.request<{ notes: ToolNote[] }>('/mcp/notes'),
    retry: false,
  });
}

export function deleteToolNote(client: HubClient, id: string) {
  return client.request<void>(`/mcp/notes/${encodeURIComponent(id)}`, { method: 'DELETE' });
}
