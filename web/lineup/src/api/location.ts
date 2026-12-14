/**
 * Where the user is (docs/hub-api.md §15): the places the phone watches, the tasks the
 * assistant runs on arriving or leaving there, and how many days of positions the hub keeps.
 * The position history (`GET /location/history`) and the last position (`GET /location`) are
 * read only with a step-up token from a
 * passkey check (`auth/passkey.ts`, §2.7), the web's lock in place of the native app's Face
 * ID: never cached, neither by react-query, the client's ETag copies nor the service worker.
 * Every route answers `404` while the hub's location is off.
 */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient } from './client';

export type ZoneSource = 'home' | 'spot' | 'config' | 'app';

export interface LocationZone {
  id: string;
  name: string;
  latitude: number;
  longitude: number;
  radius_m: number;
  home: boolean;
  /** Absent from an older hub: home, else the configuration. */
  source?: ZoneSource | string;
  /** The places added in the app, and on a newer hub the spots, are changed or deleted. */
  editable?: boolean;
  /** A spot's sport settings; absent from an older hub, whose spots stay read-only. */
  spot?: SpotSettings;
  /** In the `spots` list only: false while the spot is out of season (no zone then). */
  in_season?: boolean;
}

export type SpotKind = 'wind' | 'surf';

export const COMPASS = ['N', 'NNE', 'NE', 'ENE', 'E', 'ESE', 'SE', 'SSE', 'S', 'SSW', 'SW', 'WSW', 'W', 'WNW', 'NW', 'NNW'] as const;

/** A spot's settings (§15); unknown fields an older or newer hub sends are kept as they are. */
export interface SpotSettings {
  kind: SpotKind | string;
  /** Wind: the compass points the spot works with, none for any. */
  directions?: string[];
  min_knots?: number;
  max_knots?: number | null;
  /** Surf: the compass point the beach faces, towards the sea. */
  facing?: string;
  min_wave_m?: number;
  max_wave_m?: number;
  active_from?: string | null;
  active_until?: string | null;
}

/** `spots` is there only on a hub that edits them. */
export interface LocationZones {
  zones: LocationZone[];
  spots?: LocationZone[];
}

export type ZoneKind = 'enter' | 'exit';

export interface ZoneTask {
  id: string;
  /** Null for the departure check. */
  rev: string | null;
  /** The first place; null when no place has that name any more. */
  zone: string | null;
  zone_name: string;
  /** The places that still exist; absent from a hub that knows one place only. */
  zones?: string[];
  zone_names?: string[];
  kind: ZoneKind;
  title: string;
  request: string;
  until: string | null;
  /** Absent from an older hub: on. */
  enabled?: boolean;
  /** The hub's departure check: only its switch changes it. */
  builtin?: boolean;
}

export interface LocationSettings {
  history_days: number;
  default_days: number;
  max_days: number;
  /** Hours of silence before the lost-phone alert, 0 for never; absent from an older hub. */
  lost_phone_hours?: number;
  default_lost_phone_hours?: number;
  max_lost_phone_hours?: number;
}

export type PositionSource = 'significant' | 'region' | 'manual' | 'continuous' | 'visit';

export interface LastPosition {
  latitude: number;
  longitude: number;
  accuracy_m: number | null;
  recorded_at: string;
  received_at: string;
  source: PositionSource | string;
  device: string;
  /** 0 to 1, when the phone sent it. */
  battery?: number;
  tracking?: 'regular' | 'light' | string;
}

export interface ZoneTransition {
  zone: string;
  name: string;
  home: boolean;
  kind: ZoneKind;
  at: string;
  device: string;
}

export interface LocationNow {
  last: LastPosition | null;
  /** Newest first. */
  transitions: ZoneTransition[];
}

export interface PlaceForm {
  name: string;
  latitude: number;
  longitude: number;
  radius_m: number;
  /** Sent only for a spot, to a hub that lists `spots`. */
  spot?: SpotSettings;
}

export interface ZoneTaskForm {
  zones: string[];
  kind: ZoneKind;
  title: string;
  request: string;
  until: string | null;
  enabled: boolean;
}

export interface StayAddress {
  precision?: string;
  street?: string;
  neighbourhood?: string;
  district?: string;
  town?: string;
  postcode?: string;
  country?: string;
  landmark?: { name: string; kind?: string; distance_m?: number };
}

/** Consecutive positions at one place (§15). */
export interface Stay {
  start: string;
  end: string;
  latitude: number;
  longitude: number;
  accuracy_m: number | null;
  count: number;
  zone: { id: string; name: string } | null;
  address: StayAddress | null;
  /** The phone on its way between two stays: never in a zone, never named. */
  moving?: boolean;
  distance_m?: number;
  /** `[latitude, longitude]`, oldest first. */
  path?: [number, number][];
}

export interface LocationHistory {
  stays: Stay[];
  from: string;
  to: string;
  next_to: string | null;
  retention_days: number;
  pending: number;
}

export const STEP_UP_HEADER = 'X-Hub-Step-Up';

/** One page of stays, newest first; `to` is the previous page's `next_to`. */
export function getLocationHistory(client: HubClient, stepUp: string, query: { from?: string; to?: string; limit?: number } = {}) {
  return client.request<LocationHistory>('/location/history', {
    query,
    headers: { [STEP_UP_HEADER]: stepUp },
    etag: false,
  });
}

/** The last position and the latest crossings, behind the same check; an older hub answers 404 or 405. */
export function getLocationNow(client: HubClient, stepUp: string) {
  return client.request<{ location: LocationNow }>('/location', {
    headers: { [STEP_UP_HEADER]: stepUp },
    etag: false,
  });
}

export const MAX_ZONES = 20;
export const RADIUS = { min: 100, max: 5000, step: 50, initial: 200 } as const;

export const zoneSource = (zone: LocationZone): ZoneSource => {
  const source = zone.source;
  if (source === 'home' || source === 'spot' || source === 'config' || source === 'app') return source;
  return zone.home ? 'home' : 'config';
};

export const spotKind = (zone: LocationZone): SpotKind | null =>
  zone.spot?.kind === 'wind' || zone.spot?.kind === 'surf' ? zone.spot.kind : null;

export const placeIds =(task: ZoneTask): string[] => task.zones ?? (task.zone ? [task.zone] : []);
export const placeNames = (task: ZoneTask): string[] => task.zone_names ?? [task.zone_name];
export const isEnabled = (task: ZoneTask): boolean => task.enabled ?? true;
export const isBuiltin = (task: ZoneTask): boolean => task.builtin ?? false;

const segment = encodeURIComponent;

export function locationZonesQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['location', 'zones'] as const,
    queryFn: () => client.request<LocationZones>('/location/zones'),
  });
}

export function locationTasksQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['location', 'tasks'] as const,
    queryFn: () => client.request<{ tasks: ZoneTask[] }>('/location/tasks'),
  });
}

export function locationSettingsQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['location', 'settings'] as const,
    queryFn: () => client.request<LocationSettings>('/location/settings'),
  });
}

/** Lowered, the hub deletes the positions past the new time at once. */
export function setHistoryDays(client: HubClient, days: number) {
  return client.request<LocationSettings>('/location/settings', { method: 'PUT', body: { history_days: days } });
}

/** 0 turns the lost-phone alert off. */
export function setLostPhoneHours(client: HubClient, hours: number) {
  return client.request<LocationSettings>('/location/settings', { method: 'PUT', body: { lost_phone_hours: hours } });
}

export function addZone(client: HubClient, place: PlaceForm) {
  return client.request<{ zone: LocationZone }>('/location/zones', { method: 'POST', body: place });
}

export function updateZone(client: HubClient, id: string, place: PlaceForm) {
  return client.request<{ zone: LocationZone }>(`/location/zones/${segment(id)}`, { method: 'PUT', body: place });
}

/** The tasks waiting only for this place go with it. */
export function deleteZone(client: HubClient, id: string) {
  return client.request<void>(`/location/zones/${segment(id)}`, { method: 'DELETE' });
}

/** `zone` repeats the first place for a hub that knows one only; `until` is sent only when set. */
function taskBody(task: ZoneTaskForm) {
  const { until, ...rest } = task;
  return { zone: task.zones[0] ?? '', ...rest, ...(until ? { until } : {}) };
}

export function addTask(client: HubClient, task: ZoneTaskForm) {
  return client.request<{ task: ZoneTask }>('/location/tasks', { method: 'POST', body: taskBody(task) });
}

export function updateTask(client: HubClient, id: string, task: ZoneTaskForm, rev: string | null) {
  return client.request<{ task: ZoneTask }>(`/location/tasks/${segment(id)}`, {
    method: 'PUT',
    body: taskBody(task),
    ifMatch: rev ?? undefined,
  });
}

/** The switch alone; the departure check too. */
export function setTaskEnabled(client: HubClient, id: string, enabled: boolean) {
  return client.request<{ task: ZoneTask }>(`/location/tasks/${segment(id)}/enabled`, { method: 'PUT', body: { enabled } });
}

export function deleteTask(client: HubClient, id: string, rev: string | null) {
  return client.request<void>(`/location/tasks/${segment(id)}`, { method: 'DELETE', ifMatch: rev ?? undefined });
}

/** Starts the task now, as its crossing would: to try it. */
export function runTask(client: HubClient, id: string) {
  return client.request<{ task: ZoneTask; started_at: string }>(`/location/tasks/${segment(id)}/run`, { method: 'POST' });
}
