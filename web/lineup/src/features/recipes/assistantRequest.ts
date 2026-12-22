/**
 * The latest request to the assistant from « Demander à <assistant> »: kept on this device, asked again every
 * few seconds while Recettes is open and it is not finished, dropped when the server no longer
 * knows it (`404` after a restart: the app stops asking).
 */

import { useQueryClient } from '@tanstack/react-query';
import { useEffect } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { getAssistantRequest, type AssistantRequest } from '../../api/assistant';
import { localValue } from '../../shared/localValue';

/** How often a running request is asked again; tests shorten it. */
export const assistantPoll = { ms: 3000 };

function readRequest(raw: unknown): KeptRequest | null {
  if (!raw || typeof raw !== 'object') return null;
  const request = raw as Partial<AssistantRequest>;
  return typeof request.id === 'string' && typeof request.status === 'string' ? (request as KeptRequest) : null;
}

/** The request, and whether it asked for a guide: the server does not say. */
export type KeptRequest = AssistantRequest & { asked?: 'recipe' | 'guide' };

export const assistantRequestStore = localValue<KeptRequest | null>('lineup.assistant-request.v1', null, readRequest);

export function isFinished(request: AssistantRequest): boolean {
  return request.status === 'done' || request.status === 'failed';
}

/** Asks the server about the kept request until it is done; reloads the guides when it is. */
export function useAssistantRequestPolling(): KeptRequest | null {
  const request = assistantRequestStore.use();
  const queryClient = useQueryClient();
  const id = request && !isFinished(request) ? request.id : null;
  const asked = request?.asked;

  useEffect(() => {
    if (!id) return;
    let stopped = false;
    let timer = 0;
    const ask = async () => {
      try {
        const { request: next } = await getAssistantRequest(hub, id);
        if (stopped) return;
        assistantRequestStore.set({ ...next, asked });
        if (isFinished(next)) {
          void queryClient.invalidateQueries({ queryKey: ['guides'] });
          return;
        }
      } catch (error) {
        if (stopped) return;
        if (isHubError(error, 'not_found')) {
          assistantRequestStore.clear();
          return;
        }
      }
      timer = window.setTimeout(() => void ask(), assistantPoll.ms);
    };
    timer = window.setTimeout(() => void ask(), assistantPoll.ms);
    return () => {
      stopped = true;
      window.clearTimeout(timer);
    };
  }, [id, asked, queryClient]);

  return request;
}
