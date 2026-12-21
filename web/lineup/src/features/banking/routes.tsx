import type { RouteObject } from 'react-router';
import { PAGES } from '../../app/links';
import { BankingScreen } from './BankingScreen';

export const bankingRoutes: RouteObject[] = [{ path: PAGES.banking, element: <BankingScreen /> }];
