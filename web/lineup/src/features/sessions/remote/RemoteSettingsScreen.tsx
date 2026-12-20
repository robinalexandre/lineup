/**
 * Réglages › Sessions: "Piloter les sessions depuis Lineup", one switch per computer (`PUT
 * /sessions/remote/machines/<machine>`), with where its runner and its own switch stand. The
 * computer must also turn it on itself (`session_remote.py on`); the hub never writes that.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { hub } from '../../../api/hub';
import { setMachineEnabled, type RemoteMachine, type RemoteStatus } from '../../../api/sessionsRemote';
import { EmptyState } from '../../../design/components';
import { Icon } from '../../../design/Icon';
import { commonCopy } from '../../../shared/copy';
import { useNow } from '../../../shared/hooks';
import { useOptimistic } from '../../../shared/optimistic';
import { useToast } from '../../../shared/toast';
import { offersWorkers } from '../../../api/sessionWorkers';
import { AssistantPage, FormSection } from '../../settings/AssistantParts';
import { WorkersSettings } from '../workers/WorkersSettings';
import { CleanupPreview } from './CleanupPreview';
import { remoteCopy } from './copy';
import { computerLine, machineName, pollLine, remoteErrorText } from './model';
import { REMOTE_KEY, trusted, useRemoteStatus } from './queries';
import { WorktreesPanel } from './worktrees/Worktrees';
import './remote.css';

export function RemoteSettingsScreen() {
  const copy = remoteCopy.settings;
  const status = useRemoteStatus(true);
  const now = useNow(30_000);
  const queryClient = useQueryClient();
  const toast = useToast();
  const optimistic = useOptimistic();
  const [problem, setProblem] = useState<string | null>(null);
  const [turningOn, setTurningOn] = useState<ReadonlySet<string>>(new Set());

  const key = [...REMOTE_KEY, 'status'];
  const put = (status: RemoteStatus | null, machine: string, change: (m: RemoteMachine) => RemoteMachine): RemoteStatus | null =>
    status && { ...status, machines: status.machines.map((m) => (m.machine === machine ? change(m) : m)) };

  /**
   * Turning a computer off is any paired app's and shows at once (DESIGN §4.5). Turning it on
   * needs a trusted app, here a passkey check: confirmed, the switch waits for the hub.
   */
  const change = async (machine: RemoteMachine, enabled: boolean) => {
    setProblem(null);
    if (!enabled) {
      const result = await optimistic(
        machineName(machine),
        {
          key,
          apply: (status: RemoteStatus | null) => put(status, machine.machine, (m) => ({ ...m, enabled: false })),
          send: () => setMachineEnabled(hub, machine.machine, false),
          settle: (status, answer) => (answer ? put(status, answer.machine, () => answer) : status),
          rollback: (status) => put(status, machine.machine, (m) => ({ ...m, enabled: machine.enabled })),
          invalidate: [REMOTE_KEY],
        },
        { reason: remoteErrorText },
      );
      if (result.ok) toast.show({ text: copy.turnedOff(machine.machine) });
      return;
    }
    setTurningOn((current) => new Set(current).add(machine.machine));
    try {
      const answer = await trusted(() => setMachineEnabled(hub, machine.machine, true));
      toast.show({ text: copy.turnedOn(machine.machine) });
      if (answer) queryClient.setQueryData<RemoteStatus | null>(key, (status) => put(status ?? null, answer.machine, () => answer));
    } catch (error) {
      setProblem(remoteErrorText(error));
    } finally {
      setTurningOn((current) => {
        const next = new Set(current);
        next.delete(machine.machine);
        return next;
      });
      void queryClient.invalidateQueries({ queryKey: REMOTE_KEY });
    }
  };

  let body;
  if (status.isPending) {
    body = <p className="t-secondary">{copy.loading}</p>;
  } else if (status.isError) {
    body = <EmptyState action={{ label: commonCopy.retry, onClick: () => void status.refetch() }}>{remoteErrorText(status.error)}</EmptyState>;
  } else if (!status.data) {
    body = <EmptyState>{commonCopy.error.notFound}</EmptyState>;
  } else if (status.data.machines.length === 0) {
    body = (
      <FormSection title={copy.section} footer={copy.footer}>
        <p className="t-secondary">{copy.empty}</p>
      </FormSection>
    );
  } else {
    body = (
      <FormSection title={copy.section} footer={copy.footer}>
        {status.data.machines.map((machine) => (
          <MachineSwitch
            key={machine.machine}
            machine={machine}
            now={now}
            busy={turningOn.has(machine.machine)}
            onChange={(on) => void change(machine, on)}
          />
        ))}
      </FormSection>
    );
  }

  return (
    <AssistantPage title={copy.title}>
      {problem ? (
        <p className="assistant__problem" role="alert">
          <Icon name="attention" size={14} />
          <span>{problem}</span>
        </p>
      ) : null}
      {body}
      {offersWorkers() ? <WorkersSettings /> : null}
    </AssistantPage>
  );
}

function MachineSwitch({ machine, now, busy, onChange }: { machine: RemoteMachine; now: Date; busy: boolean; onChange: (on: boolean) => void }) {
  const id = useId();
  const detailId = useId();
  const copy = remoteCopy.settings;
  const lines = [
    machine.enabled && machine.ready ? copy.ready : null,
    machine.runner ? pollLine(machine, now) : copy.noRunner,
    computerLine(machine),
    machine.runner_needs_update ? copy.runnerNeedsUpdate : null,
    machine.runner ? (machine.repos.length > 0 ? copy.repos(machine.repos.map((repo) => repo.id).join(', ')) : copy.noRepos) : null,
  ].filter((line): line is string => line !== null);
  return (
    <div className="remote-machine">
      <div className="form-row form-toggle">
        <label htmlFor={id}>
          <span className={`remote-machine__dot${machine.online ? ' is-online' : ''}`} aria-hidden="true" />
          {machineName(machine)}
        </label>
        <input
          id={id}
          type="checkbox"
          role="switch"
          checked={machine.enabled}
          disabled={busy}
          aria-busy={busy}
          aria-describedby={detailId}
          onChange={(event) => onChange(event.target.checked)}
        />
      </div>
      <ul className="remote-machine__lines t-footnote t-secondary" id={detailId}>
        {lines.map((line) => (
          <li key={line}>{line}</li>
        ))}
      </ul>
      {machine.runner && machine.cleanup ? <CleanupPreview cleanup={machine.cleanup} now={now} /> : null}
      <WorktreesPanel machine={machine} now={now} />
    </div>
  );
}
