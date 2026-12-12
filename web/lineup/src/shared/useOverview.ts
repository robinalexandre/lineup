import { useQuery } from '@tanstack/react-query';
import { hub } from '../api/hub';
import { overviewQuery } from '../api/overview';
import { useSession } from '../auth/session';
import { offers } from './assistant';

/** The overview of every space (Aujourd'hui, the sidebar counts, the scope dots). */
export function useOverview() {
  const { session } = useSession();
  return useQuery({ ...overviewQuery(hub, offers('needs_you')), enabled: session !== null });
}
