/**
 * Guide images and meal photos (docs/hub-api.md §9.4), the pictures and videos of fiches
 * (§14.7). All need the bearer token, so they load through the client into object URLs; an `<img src>` pointed at the hub would be refused.
 */

import { useQuery } from '@tanstack/react-query';
import { useEffect, useMemo } from 'react';
import type { HubClient } from './client';
import { hub } from './hub';

/** A guide step's or an exercise's `image` (`images/<sha256>.<ext>`) as an API path. */
export function guideImagePath(image: string): string | null {
  const name = image.trim().replace(/^\/+/, '');
  if (!name) return null;
  return name.startsWith('images/') ? `/${name}` : `/images/${name}`;
}

/** A meal's `photo` (`<sha256>.jpg`) as an API path. */
export function mealPhotoPath(photo: string): string | null {
  const name = photo.trim();
  return name ? `/meal-photos/${name}` : null;
}

export function fetchImage(client: HubClient, path: string, timeoutMs?: number): Promise<Blob> {
  return client.blob(path, timeoutMs === undefined ? {} : { timeoutMs });
}

/**
 * The object URL of an image of the hub, or null while it loads (and when `path` is null).
 * Images never change for a name (they are named by their hash), so they are kept for the
 * session.
 */
export function useHubImage(path: string | null, timeoutMs?: number): { url: string | null; failed: boolean } {
  const query = useQuery({
    queryKey: ['image', path],
    queryFn: () => fetchImage(hub, path!, timeoutMs),
    enabled: path !== null,
    staleTime: Infinity,
    gcTime: 30 * 60_000,
    retry: 1,
  });
  // jsdom has no object URLs.
  const canLink = typeof URL.createObjectURL === 'function';
  const url = useMemo(() => (query.data && canLink ? URL.createObjectURL(query.data) : null), [query.data, canLink]);
  useEffect(() => () => (url ? URL.revokeObjectURL(url) : undefined), [url]);
  return { url, failed: query.isError };
}
