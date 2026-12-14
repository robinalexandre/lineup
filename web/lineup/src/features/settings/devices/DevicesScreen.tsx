/**
 * Réglages › Appareils (docs/hub-api.md §8.9): the computers the Sessions screen shows, read from the
 * same query, each opening its page with its state, gauges, system and versions, and, on a hub with
 * `computers_power`, Wake (set up in WAKE_DEVICES) and Sleep (allowed on the computer itself).
 */

import { useState } from 'react';
import { Link, useParams } from 'react-router';
import { hub } from '../../../api/hub';
import { isHubError } from '../../../api/errors';
import { sleepComputer, wakeComputer, type ComputerStatus } from '../../../api/sessions';
import { paths } from '../../../app/links';
import { ConfirmDialog } from '../../../design/Dialog';
import { Icon } from '../../../design/Icon';
import { PendingButton } from '../../../design/PendingButton';
import { offers } from '../../../shared/assistant';
import { agoAge, parseInstant } from '../../../shared/format';
import { useNow } from '../../../shared/hooks';
import { figures, versionTexts } from '../../sessions/computers/model';
import { useComputers } from '../../sessions/computers/queries';
import { AssistantPage, AssistantProblem, FormSection, assistantErrorText } from '../AssistantParts';
import { devicesCopy as copy } from './copy';
import '../../sessions/usage/usage.css';
import '../../sessions/computers/computers.css';
import './devices.css';

const STATES = ['running', 'asleep', 'online', 'offline'] as const;

/** The computer's state in words; an older hub sends none (null), an unknown one reads as offline. */
export function stateText(computer: ComputerStatus): string | null {
  if (computer.state === undefined) return computer.running ? copy.states.running! : null;
  const known = (STATES as readonly string[]).includes(computer.state) ? computer.state : 'offline';
  return copy.states[known]!;
}

export function systemText(os: string): string {
  return copy.systems[os] ?? copy.otherSystem;
}

/** A refusal or a failure in words: the hub's code when this app knows it, else the common sentence. */
export function powerErrorText(error: unknown): string {
  const code = isHubError(error) ? error.body?.code : undefined;
  if (typeof code === 'string' && Object.hasOwn(copy.refusals, code)) return copy.refusals[code]!;
  return assistantErrorText(error, copy.refusals.no_wake!);
}

function Seen({ computer, now }: { computer: ComputerStatus; now: Date }) {
  const seen = parseInstant(computer.last_seen_at ?? computer.observed_at);
  return seen ? <span className="t-subheadline t-secondary">{copy.seen(agoAge(seen, now))}</span> : null;
}

export function DevicesScreen() {
  const computers = useComputers();
  const now = useNow(60_000);
  const found = computers.data ?? [];
  return (
    <AssistantPage title={copy.title}>
      <FormSection title={copy.computers} footer={copy.computersFooter}>
        {computers.isError ? (
          <AssistantProblem text={assistantErrorText(computers.error, copy.none)} onRetry={() => void computers.refetch()} />
        ) : null}
        {!computers.isError && !computers.isPending && found.length === 0 ? (
          <p className="assistant-row t-secondary">{copy.none}</p>
        ) : null}
        <nav className="settings__links" aria-label={copy.computers}>
          {found.map((computer) => (
            <Link key={computer.machine} to={paths.computer(computer.machine)} className="settings__link">
              <span className="t-headline t-mono">{computer.machine}</span>
              <span className="t-subheadline t-secondary">
                {[stateText(computer), systemText(computer.os)].filter(Boolean).join(' · ')}
              </span>
              <Seen computer={computer} now={now} />
              <Icon name="chevronRight" size={14} />
            </Link>
          ))}
        </nav>
      </FormSection>
    </AssistantPage>
  );
}

export function ComputerScreen() {
  const { machine = '' } = useParams();
  const computers = useComputers();
  const now = useNow(60_000);
  const computer = computers.data?.find((entry) => entry.machine === machine);
  return (
    <AssistantPage title={machine}>
      {computers.isError ? (
        <AssistantProblem text={assistantErrorText(computers.error, copy.notFound)} onRetry={() => void computers.refetch()} />
      ) : null}
      {computers.isSuccess && !computer ? <p className="t-secondary">{copy.notFound}</p> : null}
      {computer ? <ComputerDetail computer={computer} now={now} onChanged={() => void computers.refetch()} /> : null}
    </AssistantPage>
  );
}

function ComputerDetail({ computer, now, onChanged }: { computer: ComputerStatus; now: Date; onChanged: () => void }) {
  const state = stateText(computer);
  const versions = versionTexts(computer);
  return (
    <>
      <FormSection title={copy.details}>
        <div className="assistant-row">
          {state ? <span className="t-headline">{state}</span> : null}
          <Seen computer={computer} now={now} />
        </div>
        <div className="assistant-row">
          <span>{copy.system}</span>
          <span className="t-secondary">{systemText(computer.os)}</span>
        </div>
        <dl className="computer__figures">
          {figures(computer).map((figure) => (
            <div key={figure.key} className="computer__figure">
              <dt>{figure.label}</dt>
              <dd>
                {figure.gauge !== null ? (
                  <span className="usage-gauge__track" aria-hidden="true">
                    <span
                      className={`usage-gauge__fill${figure.high ? ' usage-gauge__fill--high' : ''}`}
                      style={{ width: `${figure.gauge}%` }}
                    />
                  </span>
                ) : null}
                <span>{figure.value}</span>
              </dd>
            </div>
          ))}
        </dl>
        {versions.length > 0 ? (
          <div className="assistant-row">
            <span>{copy.versions}</span>
            <span className="t-secondary t-mono">{versions.join(' · ')}</span>
          </div>
        ) : null}
      </FormSection>
      {offers('computers_power') ? <PowerActions computer={computer} onChanged={onChanged} /> : null}
    </>
  );
}

function PowerActions({ computer, onChanged }: { computer: ComputerStatus; onChanged: () => void }) {
  const [waking, setWaking] = useState(false);
  const [sleeping, setSleeping] = useState(false);
  const [asking, setAsking] = useState(false);
  const [said, setSaid] = useState<{ text: string; problem: boolean } | null>(null);
  const canWake = computer.wake === true;
  const canSleep = computer.sleep === 'on';
  if (!canWake && !canSleep) return null;
  const running = computer.state === 'running' || computer.running;

  const wake = async () => {
    setWaking(true);
    setSaid(null);
    try {
      const answer = await wakeComputer(hub, computer.machine);
      setSaid({ text: copy.woke[answer.outcome] ?? copy.woke.sent!, problem: answer.outcome === 'silent' });
      onChanged();
    } catch (error) {
      setSaid({ text: powerErrorText(error), problem: true });
    } finally {
      setWaking(false);
    }
  };

  const sleep = async () => {
    setAsking(false);
    setSleeping(true);
    setSaid(null);
    try {
      const answer = await sleepComputer(hub, computer.machine, running);
      const text = answer.state === 'refused' && answer.detail ? answer.detail : copy.slept[answer.state] ?? copy.slept.queued!;
      setSaid({ text, problem: answer.state !== 'sleeping' && answer.state !== 'queued' });
      onChanged();
    } catch (error) {
      setSaid({ text: powerErrorText(error), problem: true });
    } finally {
      setSleeping(false);
    }
  };

  const footer = [canWake ? copy.wakeFooter : null, canSleep ? copy.sleepFooter : null].filter(Boolean).join(' ');
  return (
    <FormSection title={copy.actions} footer={footer}>
      <div className="assistant-row devices__actions">
        {canWake ? (
          <PendingButton pending={waking} expecting="long" stage={copy.waking} onClick={() => void wake()}>
            {copy.wake}
          </PendingButton>
        ) : null}
        {canSleep ? (
          <PendingButton
            pending={sleeping}
            expecting="long"
            stage={copy.sleeping}
           
            disabled={computer.runner_online === false}
            onClick={() => setAsking(true)}
          >
            {copy.sleep}
          </PendingButton>
        ) : null}
      </div>
      {canSleep && computer.runner_online === false ? <p className="assistant-row t-secondary">{copy.sleepOffline}</p> : null}
      {said ? (
        said.problem ? (
          <AssistantProblem text={said.text} />
        ) : (
          <p className="assistant-row" role="status">
            {said.text}
          </p>
        )
      ) : null}
      {asking ? (
        <ConfirmDialog
          title={copy.sleepAsk(computer.machine)}
          message={running ? copy.sleepRunning : copy.sleepAskText}
          confirm={copy.sleep}
          cancel={copy.cancel}
          onConfirm={() => void sleep()}
          onCancel={() => setAsking(false)}
        />
      ) : null}
    </FormSection>
  );
}
