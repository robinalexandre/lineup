import type { RouteObject } from 'react-router';
import { PAGES } from '../../app/links';
import { ApprovalsScreen } from './ApprovalsScreen';
import { ConnectorCallbackScreen } from './ConnectorCallbackScreen';
import { AddComputerScreen } from './devices/AddComputerScreen';
import { ComputerScreen, DevicesScreen } from './devices/DevicesScreen';
import { Offered } from './FeatureGate';
import { FeaturesScreen } from './FeaturesScreen';
import { FollowUpsScreen } from './FollowUpsScreen';
import { MailSendScreen } from './MailSendScreen';
import { PaymentsScreen } from './PaymentsScreen';
import { PaymentsSetupScreen } from './PaymentsSetupScreen';
import { SentinelScreen } from './SentinelScreen';
import { SettingsScreen } from './SettingsScreen';
import { UsageScreen } from '../usage/UsageScreen';
import { BankingSetupScreen } from '../banking/BankingSetupScreen';

export const settingsRoutes: RouteObject[] = [
  { path: PAGES.settings, element: <SettingsScreen /> },
  { path: PAGES.features, element: <FeaturesScreen /> },
  { path: PAGES.devices, element: <DevicesScreen /> },
  { path: PAGES.computer, element: <ComputerScreen /> },
  {
    path: PAGES.addComputer,
    element: (
      <Offered feature="computers_setup">
        <AddComputerScreen />
      </Offered>
    ),
  },
  { path: PAGES.connectorsCallback, element: <ConnectorCallbackScreen /> },
  // Not gated on `banking`: it is how the feature gets set up before it is turned on.
  { path: PAGES.bankingSetup, element: <BankingSetupScreen /> },
  // Nor this one on `payments`.
  { path: PAGES.paymentsSetup, element: <PaymentsSetupScreen /> },
  {
    path: PAGES.followUps,
    element: (
      <Offered feature="followups">
        <FollowUpsScreen />
      </Offered>
    ),
  },
  {
    path: PAGES.sentinel,
    element: (
      <Offered feature="sentinel">
        <SentinelScreen />
      </Offered>
    ),
  },
  {
    path: PAGES.approvals,
    element: (
      <Offered feature="autonomy">
        <ApprovalsScreen />
      </Offered>
    ),
  },
  {
    path: PAGES.usage,
    element: (
      <Offered feature="usage_analytics">
        <UsageScreen />
      </Offered>
    ),
  },
  {
    path: PAGES.mailSend,
    element: (
      <Offered feature="mail_send">
        <MailSendScreen />
      </Offered>
    ),
  },
  {
    path: PAGES.payments,
    element: (
      <Offered feature="payments">
        <PaymentsScreen />
      </Offered>
    ),
  },
];
