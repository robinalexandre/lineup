import { useQuery } from '@tanstack/react-query';
import { hub } from '../api/hub';
import { overviewQuery } from '../api/overview';
import { useSession } from '../auth/session';
import { offers } from './assistant';

/** The overview query as the app asks it: "Needs you" and the terminal rows where the hub has them. */
export function appOverviewQuery() {
  return overviewQuery(hub, offers('needs_you'), offers('sessions_live_state'));
}

/** The overview of every space (Aujourd'hui, the sidebar counts, the scope dots). */
export function useOverview() {
  const { session } = useSession();
  return useQuery({ ...appOverviewQuery(), enabled: session !== null });
}
