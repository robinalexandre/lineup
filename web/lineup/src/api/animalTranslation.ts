/**
 * Animal translation, beta (docs/hub-api.md §40, `hub_animal_translation.py`): one animal's
 * sounds learned from the user's recordings, and a guess for a new one.
 */

import { queryOptions } from '@tanstack/react-query';
import { newIdempotencyKey, type HubClient, type HubResponse } from './client';
import type { Instant } from './types';

export interface AnimalRecording {
  id: string;
  context: string;
  name: string | null;
  kind: string;
  media_type: string;
  seconds: number;
  added_at: Instant;
}

export interface TrainingContext {
  context: string;
  count: number;
  missing: number;
}

export interface AnimalTraining {
  trained: boolean;
  recordings: number;
  ready_contexts: number;
  contexts: TrainingContext[];
  min_per_context: number;
  min_contexts: number;
  missing_recordings: number;
}

export interface AnimalTranslation {
  beta: boolean;
  animal: string | null;
  training: AnimalTraining;
  recordings: AnimalRecording[];
  /** How the server reads what is not WAV (`pyav`, `ffmpeg`); empty: WAV only. */
  decoders: string[];
}

/** An unknown level from a newer hub is read as `low`. */
export type GuessLevel = 'high' | 'medium' | 'low';

export interface AnimalGuess {
  context: string;
  confidence: number;
  level: GuessLevel;
  familiar: boolean;
  ranking: { context: string; probability: number }[];
}

export interface Interpretation {
  guess: AnimalGuess;
  seconds: number;
}

/** A recording as sent: a base64 data URL and the file's name. */
export interface AudioPayload {
  audio: string;
  name?: string;
}

const enc = encodeURIComponent;
const recordingPath = (id: string) => `/animal-translation/recordings/${enc(id)}`;
export const recordingAudioPath = (id: string) => `${recordingPath(id)}/audio`;

export function getAnimalTranslation(client: HubClient): Promise<HubResponse<AnimalTranslation>> {
  return client.send<AnimalTranslation>('/animal-translation');
}

export function animalTranslationQuery(client: HubClient) {
  return queryOptions({
    queryKey: ['animal-translation'] as const,
    queryFn: () => getAnimalTranslation(client),
    staleTime: 30_000,
  });
}

export function nameAnimal(client: HubClient, animal: string | null) {
  return client.request<AnimalTranslation>('/animal-translation', { method: 'PUT', body: { animal } });
}

export function addRecording(client: HubClient, context: string, payload: AudioPayload, key = newIdempotencyKey()) {
  return client.request<{ recording: AnimalRecording; training: AnimalTraining }>('/animal-translation/recordings', {
    method: 'POST',
    body: { context, ...payload },
    idempotencyKey: key,
    timeoutMs: 120_000,
  });
}

export function relabelRecording(client: HubClient, id: string, context: string) {
  return client.request<{ recording: AnimalRecording; training: AnimalTraining }>(recordingPath(id), {
    method: 'PUT',
    body: { context },
  });
}

export function deleteRecording(client: HubClient, id: string) {
  return client.request<void>(recordingPath(id), { method: 'DELETE' });
}

export function interpretRecording(client: HubClient, payload: AudioPayload) {
  return client.request<Interpretation>('/animal-translation/interpret', {
    method: 'POST',
    body: payload,
    idempotencyKey: false,
    timeoutMs: 120_000,
  });
}

export function levelOf(level: string): GuessLevel {
  return level === 'high' || level === 'medium' ? level : 'low';
}
