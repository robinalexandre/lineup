import type { ReactNode } from 'react';
import { useParams, type RouteObject } from 'react-router';
import { PAGES } from '../../app/links';
import { offers } from '../../shared/assistant';
import { Offered } from '../settings/FeatureGate';
import { BankAccountScreen, BankAccountsScreen } from './BankAccountsScreen';
import { BankingScreen } from './BankingScreen';

export const bankingRoutes: RouteObject[] = [{ path: PAGES.banking, element: <BankingScreen /> }];

/** Pro's Bank accounts stand on Qonto alone too; anything else needs the bank connector. */
function BankHubGate({ children }: { children: ReactNode }) {
  const { space, id } = useParams();
  if (space === 'pro' && id === undefined && offers('qonto')) return children;
  return <Offered feature="banking">{children}</Offered>;
}

export const bankHubRoutes: RouteObject[] = [
  { path: PAGES.bankAccounts, element: <BankHubGate><BankAccountsScreen /></BankHubGate> },
  { path: PAGES.bankAccount, element: <BankHubGate><BankAccountScreen /></BankHubGate> },
];
