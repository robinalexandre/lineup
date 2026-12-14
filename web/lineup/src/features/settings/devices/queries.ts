/** The paired devices (`GET /devices`, §2.3): the phones and apps, and what runs on each computer. */

import { useQuery } from '@tanstack/react-query';
import { listDevices, type Device } from '../../../api/devices';
import { hub } from '../../../api/hub';

export const DEVICES_KEY = ['devices'] as const;

/** `null` when the hub would not list them: the phones say so, the computers read from their status alone. */
export async function readDevices(): Promise<Device[] | null> {
  try {
    return await listDevices(hub);
  } catch {
    return null;
  }
}

/** Read at once and again every `pollMs` while given (Add a computer waits for its computer). */
export function useDevices(pollMs?: number) {
  return useQuery({
    queryKey: DEVICES_KEY,
    queryFn: readDevices,
    staleTime: pollMs ? 0 : 30_000,
    refetchInterval: pollMs ?? 60_000,
  });
}
