/**
 * Réglages › Sessions, the workers part (docs/hub-api.md §8.24): which computers let a session
 * start others, and the limits. A browser turns a computer off and lowers a limit; turning on
 * and raising stay with a trusted Apple app, so neither is offered here.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useId } from 'react';
import { hub } from '../../../api/hub';
import {
  getWorkersSettings,
  setWorkersSettings,
  type WorkerLimit,
  type WorkerMachine,
  type WorkersSettings as Settings,
} from '../../../api/sessionWorkers';
import { useToast } from '../../../shared/toast';
import { FormSection } from '../../settings/AssistantParts';
import { remoteErrorText } from '../remote/model';
import { workersCopy } from './copy';
import './workers.css';

const KEY = ['sessions', 'workers-settings'] as const;
const LIMITS: readonly WorkerLimit[] = ['max_parallel', 'max_depth', 'max_total'];

export function WorkersSettings() {
  const copy = workersCopy.settings;
  const queryClient = useQueryClient();
  const toast = useToast();
  const query = useQuery({ queryKey: KEY, queryFn: ({ signal }) => getWorkersSettings(hub, signal), retry: false });
  const save = useMutation({
    mutationFn: (change: Parameters<typeof setWorkersSettings>[1]) => setWorkersSettings(hub, change),
    onSuccess: (settings: Settings, change) => {
      queryClient.setQueryData(KEY, settings);
      toast.show({ text: 'machine' in change ? copy.turnedOff(change.machine) : copy.lowered });
    },
    onError: (error) => toast.show({ text: remoteErrorText(error) }),
  });
  const settings = query.data;
  if (!settings || settings.machines.length === 0) return null;
  return (
    <FormSection title={copy.section} footer={copy.footer}>
      {settings.machines.map((machine) => (
        <Machine key={machine.machine} machine={machine} busy={save.isPending} onOff={() => save.mutate({ machine: machine.machine, enabled: false })} />
      ))}
      {LIMITS.map((limit) => (
        <label key={limit} className="form-row worker-limit">
          <span>{copy[limit]}</span>
          <select value={settings[limit]} disabled={save.isPending} onChange={(event) => save.mutate({ [limit]: Number(event.target.value) })}>
            {upTo(settings.ranges[limit].min, settings[limit]).map((value) => (
              <option key={value} value={value}>
                {value}
              </option>
            ))}
          </select>
        </label>
      ))}
    </FormSection>
  );
}

function upTo(min: number, max: number): number[] {
  return Array.from({ length: Math.max(0, max - min) + 1 }, (_, index) => min + index);
}

function Machine({ machine, busy, onOff }: { machine: WorkerMachine; busy: boolean; onOff: () => void }) {
  const id = useId();
  const detailId = useId();
  const copy = workersCopy.settings;
  const why =
    machine.runner === 'none'
      ? copy.none
      : machine.runner === 'needs_update'
        ? copy.needsUpdate
        : machine.allowed === false
          ? copy.denied
          : machine.runner === 'offline'
            ? copy.offline
            : null;
  return (
    <div className="remote-machine">
      <div className="form-row form-toggle">
        <label htmlFor={id}>{machine.machine}</label>
        <input
          id={id}
          type="checkbox"
          role="switch"
          checked={machine.enabled}
          disabled={!machine.enabled || busy}
          aria-describedby={why ? detailId : undefined}
          onChange={onOff}
        />
      </div>
      {why ? (
        <p className="t-footnote t-secondary" id={detailId}>
          {why}
        </p>
      ) : null}
    </div>
  );
}
