/**
 * Connected tools (docs/hub-api.md §39, `hub_mcp.py`): the tokens other tools reach Lineup with
 * over MCP, what each one did, and what one asks to send, which waits for the user. Served while
 * `/about` lists `mcp_server`. A token's secret is in the answer that made it and nowhere else.
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';
import type { Instant } from './types';

export type ToolScope = 'agenda' | 'reminders' | 'sessions' | 'pull_requests' | 'sessions_send' | (string & {});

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
  outcome: 'ok' | 'asked' | 'refused' | 'failed' | (string & {});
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
