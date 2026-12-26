/**
 * The computers a handoff can go to, and whether each runs one by itself: that takes the handoff
 * runner, and a computer that has it published its key (`GET /handoff-trust`, docs/hub-api.md §6.2).
 */

import { useQuery } from '@tanstack/react-query';
import { getHandoffTrust } from '../../api/handoffs';
import { hub } from '../../api/hub';
import { lists } from '../../shared/assistant';
import { useRemoteStatus } from '../sessions/remote/queries';

const USUAL = ['mac', 'windows'];

export function computerName(machine: string): string {
  return machine === 'mac' ? 'Mac' : machine === 'windows' ? 'PC' : machine;
}

export function useHandoffComputers(): { computers: string[]; runsByItself: (machine: string) => boolean } {
  const known = (useRemoteStatus().data?.machines ?? []).map((machine) => machine.machine);
  const trust = useQuery({
    queryKey: ['handoffs', 'trust'],
    queryFn: () => getHandoffTrust(hub),
    enabled: lists('handoff_signing'),
    staleTime: 60_000,
    retry: false,
  }).data?.computers;
  // A computer may have the handoff runner without ever having driven a session from the app.
  const published = (trust ?? []).filter((item) => item.published).map((item) => item.computer);
  const computers = [...new Set([...known, ...published])];
  return {
    computers: computers.length > 0 ? computers : USUAL,
    runsByItself: (machine) => !trust || trust.some((item) => item.computer === machine && item.published),
  };
}
