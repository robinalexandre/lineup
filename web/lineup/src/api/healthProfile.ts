/** What the user fills in about themselves and the day's targets (docs/hub-api.md §43). */

import { queryOptions } from '@tanstack/react-query';
import type { HubClient, HubResponse } from './client';

export type Band = [number, number];

export interface Profile {
  weight_kg: number | null;
  height_cm: number | null;
  birth_year: number | null;
  sex: string | null;
  activity: string | null;
  goal: string | null;
  goal_words: string | null;
  kcal: Band | null;
  protein_g: Band | null;
  weight_unasked: boolean | null;
  updated_at: string | null;
}

export interface Target {
  band: Band;
  /** `profile` or `server`. */
  source: string;
}

export interface HealthProfile {
  profile: Profile;
  weight: { value: number | null; source: 'measured' | 'typed' | null };
  targets: { kcal?: Target; protein_g?: Target };
  suggested: { kcal: Band | null; protein_g: Band | null; missing: string[]; held: string | null };
  weight_unasked: boolean;
  choices: { sex: string[]; activity: string[]; goal: string[] };
}

export type ProfileChange = Partial<Omit<Profile, 'updated_at'>>;

export function getHealthProfile(client: HubClient): Promise<HubResponse<HealthProfile>> {
  return client.send<HealthProfile>('/health-profile');
}

export function healthProfileQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['health-profile'] as const,
    queryFn: () => getHealthProfile(client),
    staleTime: 30_000,
  });
}

export function saveHealthProfile(client: HubClient, change: ProfileChange) {
  return client.request<HealthProfile>('/health-profile', { method: 'PUT', body: change });
}
