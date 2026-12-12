/** The Sessions screens' reads, through TanStack Query and the shared client. */

import { useInfiniteQuery, useQuery } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import { hub } from '../../api/hub';
import {
  getFacets,
  getSession,
  listSessions,
  searchSessions,
  type SearchScope,
  type SessionsFilter,
} from '../../api/sessions';
import { offers } from '../../shared/assistant';

/**
 * How often the list and a session are read again while shown, so a terminal session's live
 * state (`sessions_live_state`) changes on screen within seconds; never with an older hub, nor
 * while the tab is hidden (TanStack Query pauses intervals in the background).
 */
export const LIVE_POLL_MS = 15_000;

export function livePoll(): number | false {
  return offers('sessions_live_state') ? LIVE_POLL_MS : false;
}

export function useSessionsList(filter: SessionsFilter, enabled = true) {
  return useInfiniteQuery({
    queryKey: ['sessions', 'list', filter],
    queryFn: ({ pageParam, signal }) => listSessions(hub, filter, { cursor: pageParam, signal }),
    initialPageParam: null as string | null,
    getNextPageParam: (last) => last.data.next_cursor,
    staleTime: 30_000,
    refetchInterval: livePoll(),
    enabled,
  });
}

export function useFacets() {
  return useQuery({ queryKey: ['sessions', 'facets'], queryFn: () => getFacets(hub), staleTime: 5 * 60_000 });
}

export function sessionDetailQuery(id: string) {
  return {
    queryKey: ['sessions', 'detail', id] as const,
    queryFn: ({ signal }: { signal: AbortSignal }) => getSession(hub, id, signal),
    staleTime: 30_000,
  };
}

export function useSessionDetail(id: string) {
  return useQuery({ ...sessionDetailQuery(id), refetchInterval: livePoll() });
}

export function useSessionSearch(q: string, scope: SearchScope, filter: SessionsFilter, enabled: boolean) {
  return useInfiniteQuery({
    queryKey: ['sessions', 'search', q, scope, filter],
    queryFn: ({ pageParam, signal }) => searchSessions(hub, q, { scope, filter, cursor: pageParam, signal }),
    initialPageParam: null as string | null,
    getNextPageParam: (last) => last.next_cursor,
    enabled,
    staleTime: 15_000,
  });
}

/** `value`, once it has stopped changing for `ms` (the search field's 250 ms). */
export function useDebounced<T>(value: T, ms = 250): T {
  const [settled, setSettled] = useState(value);
  useEffect(() => {
    const timer = window.setTimeout(() => setSettled(value), ms);
    return () => window.clearTimeout(timer);
  }, [value, ms]);
  return settled;
}

/**
 * Calls `onVisible` each time the element scrolls into view, and once at mount where the
 * browser has no IntersectionObserver.
 */
export function useOnVisible<T extends Element>(onVisible: () => void, deps: unknown[]) {
  const ref = useRef<T>(null);
  const callback = useRef(onVisible);
  callback.current = onVisible;
  useEffect(() => {
    const element = ref.current;
    if (!element) return;
    if (typeof IntersectionObserver === 'undefined') {
      callback.current();
      return;
    }
    const observer = new IntersectionObserver((entries) => {
      if (entries.some((entry) => entry.isIntersecting)) callback.current();
    });
    observer.observe(element);
    return () => observer.disconnect();
  }, deps);
  return ref;
}

/** Copies text; false when the browser keeps the clipboard closed. */
export async function copyText(text: string): Promise<boolean> {
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text);
      return true;
    }
  } catch {
    // Falls through to the selection copy.
  }
  try {
    const area = document.createElement('textarea');
    area.value = text;
    area.setAttribute('readonly', '');
    area.style.position = 'fixed';
    area.style.opacity = '0';
    document.body.appendChild(area);
    area.select();
    const ok = document.execCommand('copy');
    area.remove();
    return ok;
  } catch {
    return false;
  }
}
