/**
 * The assistant's main chats (`GET /main-channels`, `PUT /main-channels`, docs/hub-api.md):
 * where it writes by itself and asks its questions. Several may be on at once; the first
 * answer counts. Only configured channels can be chosen, and at least one stays on.
 */

import { queryOptions } from '@tanstack/react-query';
import { language } from '../shared/i18n';
import type { HubClient } from './client';

export interface MainChannel {
  /** `lineup`, `whatsapp`, `telegram`, or one a later hub adds. */
  id: string;
  label: string;
  configured: boolean;
  main: boolean;
  /** What to set up on the server while it is not configured. */
  missing: string | null;
  /** While the chat needs the user (WhatsApp's session stuck or unlinked); absent on an older hub. */
  problem?: ChannelProblem | null;
}

export interface ChannelProblem {
  /** `stuck` after the server's restarts, `relink` for a QR code, `failed`; or one a later hub adds. */
  state: 'stuck' | 'relink' | 'failed' | (string & {});
  since: string;
  status?: string;
  restarts?: number;
}

export interface MainChannels {
  /** In the order to show them. */
  channels: MainChannel[];
  main: string[];
  /** What the server's settings say, before any choice made in the app. */
  default: string[];
  chosen_in_app: boolean;
  updated_at: string | null;
  updated_by: string | null;
}

export function mainChannelsQuery(client: HubClient) {
  const lang = language();
  return queryOptions({
    queryKey: ['main-channels', lang] as const,
    queryFn: () => client.request<MainChannels>('/main-channels', { query: { lang } }),
  });
}

export function setMainChannels(client: HubClient, main: string[]): Promise<MainChannels> {
  return client.request<MainChannels>('/main-channels', { method: 'PUT', query: { lang: language() }, body: { main } });
}

/** The channels with `id` turned on or off, in the hub's order. */
export function withChannel(state: MainChannels, id: string, on: boolean): MainChannels {
  const channels = state.channels.map((channel) => (channel.id === id ? { ...channel, main: on } : channel));
  return { ...state, channels, main: channels.filter((channel) => channel.main).map((channel) => channel.id) };
}
