/**
 * Starting an open handoff as a coding session (docs/hub-api.md §6.2): the computer, the agent it
 * has, the folder and what the session may do. For a computer without the handoff runner, or an
 * agent that cannot pick the note up by itself. Read only unless the user picks more.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { Link } from 'react-router';
import { newIdempotencyKey } from '../../api/client';
import { isHubError } from '../../api/errors';
import { startHandoffSession, type Handoff, type HandoffScope } from '../../api/handoffs';
import { hub } from '../../api/hub';
import { paths } from '../../app/links';
import { Dialog, FieldProblem } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import {
  actsUnasked,
  agentName,
  canReadOnly,
  defaultRepo,
  machineName,
  remoteErrorText,
  serverCode,
  startAgents,
} from '../sessions/remote/model';
import { trusted, useRemoteStatus } from '../sessions/remote/queries';
import { handoffsCopy } from './copy';
import { startCopy as copy } from './startCopy';
import { putHandoff } from './useHandoffs';

const SCOPES: readonly HandoffScope[] = ['read', 'edit', 'push'];

function folderFor(repos: { id: string }[], repo: string | null): string | undefined {
  const name = repo?.split('/').pop()?.toLowerCase();
  return repos.find((item) => name && item.id.toLowerCase() === name)?.id;
}

function problemText(error: unknown): string {
  if (isHubError(error, 'changed_elsewhere')) return copy.changed;
  const code = serverCode(error);
  if (code === 'runs_by_itself') return copy.runsAlone;
  if (code === 'folder_needed') return copy.folderNeeded;
  if (code === 'agent_unsupported') return copy.notReadOnly;
  return remoteErrorText(error);
}

export function StartHandoffDialog({
  handoff,
  onClose,
  onStarted,
}: {
  handoff: Handoff;
  onClose: () => void;
  onStarted: (sessionId: string) => void;
}) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const id = useId();
  const machines = (useRemoteStatus().data?.machines ?? []).filter((machine) => machine.ready && machine.repos.length > 0);
  const [pickedMachine, setMachine] = useState('');
  const [pickedAgent, setAgent] = useState('');
  const [pickedFolder, setFolder] = useState('');
  const [scope, setScope] = useState<HandoffScope>('read');
  /** The agent the user accepted to let act without asking: picking another asks again. */
  const [accepted, setAccepted] = useState('');
  const [key] = useState(newIdempotencyKey);
  const [working, setWorking] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);

  const machine =
    machines.find((item) => item.machine === pickedMachine) ?? machines.find((item) => item.machine === handoff.for) ?? machines[0];
  const installed = startAgents(machine, true);
  const agents = installed.map((item) => item.id);
  const agent = agents.includes(pickedAgent) ? pickedAgent : (agents[0] ?? '');
  const noReadOnly = scope === 'read' && installed.some((item) => item.id === agent && !canReadOnly(item));
  const needsYes = scope !== 'read' && actsUnasked(agent);
  const blocked = noReadOnly || (needsYes && accepted !== agent);
  const repos = machine?.repos ?? [];
  const folder = repos.some((item) => item.id === pickedFolder) ? pickedFolder : (folderFor(repos, handoff.repo) ?? defaultRepo(machine));

  const start = async () => {
    if (!machine || !agent || !folder || blocked) return;
    const choice = { for: machine.machine, agent, folder, scope, ...(needsYes ? { confirm_unasked: true as const } : {}) };
    setWorking(true);
    setProblem(null);
    try {
      const answer = await trusted(() => startHandoffSession(hub, handoff.id, choice, handoff.rev, key));
      putHandoff(queryClient, handoff.id, answer.handoff);
      toast.show({ text: answer.started ? copy.started(machine.machine) : copy.already });
      onStarted(answer.session_id);
    } catch (error) {
      setProblem(problemText(error));
    } finally {
      setWorking(false);
    }
  };

  const picker = (name: string, label: string, value: string, choices: [string, string][], pick: (value: string) => void) => (
    <label className="field" htmlFor={`${id}-${name}`}>
      <span className="field__label">{label}</span>
      <select id={`${id}-${name}`} className="assistant__select" value={value} onChange={(event) => pick(event.target.value)}>
        {choices.map(([choice, shown]) => (
          <option key={choice} value={choice}>
            {shown}
          </option>
        ))}
      </select>
    </label>
  );

  return (
    <Dialog
      title={copy.title}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <PendingButton className="button--primary" pending={working} expecting="seconds" disabled={!machine || blocked} onClick={() => void start()}>
            {copy.start}
          </PendingButton>
        </>
      }
    >
      {machine ? (
        <div className="dialog__fields">
          {picker('machine', copy.computer, machine.machine, machines.map((item) => [item.machine, machineName(item)]), setMachine)}
          {picker('agent', copy.agent, agent, agents.map((item) => [item, agentName(item)]), setAgent)}
          {picker('folder', copy.folder, folder, repos.map((item) => [item.id, item.id]), setFolder)}
          {picker('scope', copy.scope, scope, SCOPES.map((item) => [item, handoffsCopy.scope[item]]), (value) => setScope(value as HandoffScope))}
          {actsUnasked(agent) ? <p className="field__help">{copy.actsUnasked(agentName(agent))}</p> : null}
          {noReadOnly ? <p className="field__help">{copy.notReadOnly}</p> : null}
          {needsYes ? (
            <div className="form-row form-toggle">
              <label>
                <input type="checkbox" checked={accepted === agent} onChange={(event) => setAccepted(event.target.checked ? agent : '')} />
                {copy.acceptUnasked}
              </label>
            </div>
          ) : null}
          <FieldProblem text={problem} />
          <p className="field__help">{copy.footnote}</p>
        </div>
      ) : (
        <p className="t-secondary">
          {copy.none}{' '}
          <Link to={paths.sessionsSettings()} onClick={onClose}>
            {copy.settings}
          </Link>
        </p>
      )}
    </Dialog>
  );
}
