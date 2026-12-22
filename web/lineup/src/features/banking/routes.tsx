import type { ReactNode } from 'react';
import { Navigate, useLocation, useParams, type RouteObject } from 'react-router';
import { DEEP_LINKS, PAGES, paths } from '../../app/links';
import { offers } from '../../shared/assistant';
import { Offered } from '../settings/FeatureGate';
import { BankAccountScreen, BankAccountsScreen, QontoAccountScreen } from './BankAccountsScreen';
import { BankingScreen } from './BankingScreen';

/** `hub://banking/consent?flow=` opened on the web: Réglages › Comptes bancaires reads the flow. */
function BankingLink() {
  const { search } = useLocation();
  return <Navigate to={`${paths.banking()}${search}`} replace />;
}

export const bankingRoutes: RouteObject[] = [
  { path: PAGES.banking, element: <BankingScreen /> },
  { path: DEEP_LINKS.banking, element: <BankingLink /> },
];

/** Pro's Bank accounts stand on Qonto alone too; anything else needs the bank connector. */
function BankHubGate({ children }: { children: ReactNode }) {
  const { space, id } = useParams();
  if (space === 'pro' && id === undefined && offers('qonto')) return children;
  return <Offered feature="banking">{children}</Offered>;
}

export const bankHubRoutes: RouteObject[] = [
  { path: PAGES.bankAccounts, element: <BankHubGate><BankAccountsScreen /></BankHubGate> },
  { path: PAGES.bankAccount, element: <BankHubGate><BankAccountScreen /></BankHubGate> },
  { path: PAGES.qontoAccount, element: <Offered feature="qonto"><QontoAccountScreen /></Offered> },
];
