/**
 * Réglages › Notifications des sessions (docs/hub-api.md §11.3): for each device that gets
 * pushes, a switch per kind (needs you, done, failed or stopped), "only when I'm away from the
 * computer" and "not for the session I'm looking at". Kept by the hub per device; shown while it
 * lists `sessions_alerts`.
 */

import { useQuery } from '@tanstack/react-query';
import { hub } from '../../api/hub';
import {
  SESSION_ALERTS_KEY,
  putSessionAlerts,
  sessionAlertsQuery,
  type SessionAlertDevice,
  type SessionAlertRules,
} from '../../api/sessionAlerts';
import { offers } from '../../shared/assistant';
import { useOptimistic } from '../../shared/optimistic';
import { assistantErrorText, FormSection, SwitchRow } from './AssistantParts';
import { sessionAlertsCopy as copy } from './copy';

type Devices = { devices: SessionAlertDevice[] };

export function SessionAlertsSection() {
  const offered = offers('sessions_alerts');
  const optimistic = useOptimistic();
  const state = useQuery({ ...sessionAlertsQuery(hub), enabled: offered, retry: false });

  if (!offered || !state.data) return null;

  const save = (device: SessionAlertDevice, change: Partial<SessionAlertRules>) =>
    optimistic(
      copy.label,
      {
        key: SESSION_ALERTS_KEY,
        apply: (data: Devices) => ({
          devices: data.devices.map((other) => (other.id === device.id ? { ...other, ...change } : other)),
        }),
        send: () => putSessionAlerts(hub, device.id, change),
        settle: (data: Devices, answer: { device: SessionAlertDevice }) => ({
          devices: data.devices.map((other) => (other.id === device.id ? answer.device : other)),
        }),
      },
      { reason: (error) => assistantErrorText(error, copy.off) },
    );

  const { devices } = state.data;
  return (
    <FormSection title={copy.title} footer={copy.footer}>
      {devices.length === 0 ? <p className="t-subheadline t-secondary">{copy.none}</p> : null}
      {devices.map((device) => (
        <div key={device.id} className="confidential">
          <span className="t-headline">{device.name}</span>
          <SwitchRow label={copy.needsYou} checked={device.needs_you} onChange={(on) => void save(device, { needs_you: on })} />
          <SwitchRow label={copy.done} checked={device.done} onChange={(on) => void save(device, { done: on })} />
          <SwitchRow label={copy.failed} checked={device.failed} onChange={(on) => void save(device, { failed: on })} />
          <SwitchRow label={copy.onlyAway} checked={device.only_away} onChange={(on) => void save(device, { only_away: on })} />
          <SwitchRow label={copy.skipViewed} checked={device.skip_viewed} onChange={(on) => void save(device, { skip_viewed: on })} />
        </div>
      ))}
    </FormSection>
  );
}
