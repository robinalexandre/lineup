/**
 * The queue's controls under a message of the remote dock (docs/hub-api.md §8.17): edit, move and
 * merge a message its computer has not taken yet, Retry or Discard the failed one that paused the
 * queue, and Continue after a reply that was cut off. All trusted writes, shown only where the hub
 * lists `sessions_queue`.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { newIdempotencyKey } from '../../../api/client';
import { hub } from '../../../api/hub';
import {
  discardCommand,
  editCommand,
  mergeCommands,
  reorderCommands,
  retryCommand,
  sendCommandNow,
  sendToSession,
  stopTask,
  type RemoteCommand,
} from '../../../api/sessionsRemote';
import type { SessionSummary } from '../../../api/overview';
import type { SessionAgent } from '../../../api/sessions';
import { useToast } from '../../../shared/toast';
import { remoteCopy } from './copy';
import { agentSupports, remoteErrorText, sessionAgent } from './model';
import { agentsOffered, COMMANDS_KEY, queueOffered, takeOverOffered, trusted, useRemoteStatus } from './queries';
import { TakeOverDialog } from './TakeOver';
import { PendingButton } from '../../../design/PendingButton';

/** The session's messages that can still change, in the order its computer takes them. */
export function waitingOf(commands: readonly RemoteCommand[]): RemoteCommand[] {
  return commands
    .filter((command) => command.editable === true)
    .sort((a, b) => (a.position ?? 0) - (b.position ?? 0));
}

function useQueueWrite(sessionId: string) {
  const toast = useToast();
  const queryClient = useQueryClient();
  const [running, setRunning] = useState<string | null>(null);
  const write = async (run: () => Promise<unknown>, done?: string, name: string | null = null) => {
    setRunning(name);
    try {
      await trusted(run);
      if (done) toast.show({ text: done });
    } catch (error) {
      toast.show({ text: remoteErrorText(error) });
    } finally {
      setRunning(null);
      void queryClient.invalidateQueries({ queryKey: [...COMMANDS_KEY, sessionId] });
    }
  };
  return { write, running };
}

const HELD_BY_TERMINAL = ['open_in_terminal', 'terminal_busy', 'terminal_stays'];

export function QueueActions({
  command,
  waiting,
  sessionId,
  takesOver = false,
}: {
  command: RemoteCommand;
  waiting: readonly RemoteCommand[];
  sessionId: string;
  /** The computer's runner can close the session in its terminal. */
  takesOver?: boolean;
}) {
  const copy = remoteCopy.queue;
  const { write, running } = useQueueWrite(sessionId);
  const [editing, setEditing] = useState<string | null>(null);
  const [confirming, setConfirming] = useState(false);
  if (!queueOffered()) return null;

  if (command.retryable) {
    return (
      <span className="remote-queue" role="group" aria-label={copy.paused}>
        <span className="remote-queue__note t-footnote t-secondary">{copy.paused}</span>
        <PendingButton className="button--plain" pending={running === 'retry'} expecting="seconds" disabled={running !== null && running !== 'retry'} onClick={() => void write(() => retryCommand(hub, command.id), copy.retried, 'retry')}>
          {copy.retry}
        </PendingButton>
        <PendingButton className="button--plain" pending={running === 'discard'} expecting="seconds" disabled={running !== null && running !== 'discard'} onClick={() => void write(() => discardCommand(hub, command.id), copy.discarded, 'discard')}>
          {copy.discard}
        </PendingButton>
      </span>
    );
  }
  if (!command.editable) return null;

  const index = waiting.findIndex((item) => item.id === command.id);
  const next = index >= 0 ? waiting[index + 1] : undefined;
  const move = (by: -1 | 1) => {
    const ids = waiting.map((item) => item.id);
    const target = index + by;
    if (index < 0 || target < 0 || target >= ids.length) return;
    [ids[index], ids[target]] = [ids[target]!, ids[index]!];
    void write(() => reorderCommands(hub, sessionId, ids));
  };

  if (editing !== null) {
    return (
      <span className="remote-queue remote-queue--edit">
        <textarea
          className="field__input"
          rows={3}
          value={editing}
          aria-label={copy.field}
          onChange={(event) => setEditing(event.target.value)}
        />
        <PendingButton
          className="button--plain"
          pending={running === 'save'}
          expecting="seconds"
          disabled={editing.trim() === '' && running !== 'save'}
          onClick={() => void write(() => editCommand(hub, command.id, editing.trim()), undefined, 'save').then(() => setEditing(null))}
        >
          {copy.save}
        </PendingButton>
        <button type="button" className="button button--plain" onClick={() => setEditing(null)}>
          {copy.cancelEdit}
        </button>
      </span>
    );
  }
  return (
    <span className="remote-queue" role="group">
      {takesOver && takeOverOffered() && HELD_BY_TERMINAL.includes(command.held ?? '') ? (
        <button type="button" className="button button--plain" onClick={() => setConfirming(true)}>
          {remoteCopy.composer.sendNow}
        </button>
      ) : null}
      {confirming ? (
        <TakeOverDialog
          machine={command.machine}
          now
          onCancel={() => setConfirming(false)}
          onConfirm={() => {
            setConfirming(false);
            void write(() => sendCommandNow(hub, command.id));
          }}
        />
      ) : null}
      <button type="button" className="button button--plain" onClick={() => setEditing(command.text ?? '')}>
        {copy.edit}
      </button>
      <button type="button" className="button button--plain" disabled={index <= 0} onClick={() => move(-1)}>
        {copy.up}
      </button>
      <button type="button" className="button button--plain" disabled={index < 0 || index >= waiting.length - 1} onClick={() => move(1)}>
        {copy.down}
      </button>
      {next ? (
        <PendingButton
          className="button--plain"
          pending={running === 'merge'}
          expecting="seconds"
          onClick={() => void write(() => mergeCommands(hub, [command.id, next.id]), copy.merged, 'merge')}
        >
          {copy.merge}
        </PendingButton>
      ) : null}
    </span>
  );
}

/**
 * Stops one sub-agent of a running session, where the hub, the computer's runner and the agent all
 * say they can; undefined otherwise, so the strip shows no button. The task id is the sub-agent's
 * stream without its `agent-` prefix.
 */
export function useTaskStopper(
  sessionId: string,
  session: SessionSummary | undefined,
): ((agent: SessionAgent) => Promise<void>) | undefined {
  const toast = useToast();
  const status = useRemoteStatus();
  if (!queueOffered() || !session || !status.data) return undefined;
  const machine = status.data.machines.find((m) => m.machine === session.machine);
  if (!machine?.enabled || agentSupports(machine, sessionAgent(session.agent, agentsOffered())).stop_task !== true) return undefined;
  return async (agent) => {
    try {
      const done = await trusted(() => stopTask(hub, sessionId, agent.stream.replace(/^agent-/, '')));
      toast.show({ text: done.state === 'stopped' ? remoteCopy.queue.stopped : done.state === 'sent' || done.state === 'queued' ? remoteCopy.queue.stopping : remoteCopy.queue.notStopped });
    } catch (error) {
      toast.show({ text: remoteErrorText(error) });
    }
  };
}

/** "Continue" under the session's latest message when its reply was cut off and nothing newer waits. */
export function ContinueButton({ commands, sessionId }: { commands: readonly RemoteCommand[]; sessionId: string }) {
  const copy = remoteCopy.queue;
  const { write, running } = useQueueWrite(sessionId);
  if (!queueOffered()) return null;
  const latest = commands.find((command) => command.kind === 'send' || command.kind === 'start');
  if (!latest || !latest.cut_off || commands.some((command) => command.state === 'queued' || command.state === 'running')) return null;
  return (
    <p className="remote-queue remote-queue--cutoff">
      <span className="t-footnote t-secondary">{copy.cutOff}</span>
      <PendingButton
        className="button--plain"
        pending={running === 'continue'}
        expecting="seconds"
        onClick={() =>
          void write(() =>
            sendToSession(
              hub,
              { session_id: sessionId, text: copy.continueText, permission_mode: latest.permission_mode, pausable: true },
              newIdempotencyKey(),
            ),
            undefined,
            'continue',
          )
        }
      >
        {copy.continue}
      </PendingButton>
    </p>
  );
}
