/**
 * Réglages › Appareils (docs/hub-api.md §2.3, §8.9, §8.11): two blocks. The phones and apps paired
 * (`GET /devices`, kind `app`), each revoked from here but this one. The computers, each once, from
 * the status the Sessions screen reads and the devices that send its sessions or let Lineup drive
 * them, with what each does; a computer opens its page with its state, gauges, system and versions,
 * Wake and Sleep on a hub with `computers_power`, and what runs there with Remove and "Set up again"
 * on a hub with `computers_setup`, which also offers "Add a computer" under the list.
 */

import { useState } from 'react';
import { Link, useParams } from 'react-router';
import { revokeDevice, type Device } from '../../../api/devices';
import { hub } from '../../../api/hub';
import { isHubError } from '../../../api/errors';
import { sleepComputer, wakeComputer, type ComputerStatus } from '../../../api/sessions';
import { paths } from '../../../app/links';
import { SkeletonRow } from '../../../design/components';
import { ConfirmDialog } from '../../../design/Dialog';
import { Icon } from '../../../design/Icon';
import { PendingButton } from '../../../design/PendingButton';
import { offers } from '../../../shared/assistant';
import { agoAge, parseInstant } from '../../../shared/format';
import { useNow } from '../../../shared/hooks';
import { figures, versionTexts } from '../../sessions/computers/model';
import { computersOffered, useComputers } from '../../sessions/computers/queries';
import { AssistantPage, AssistantProblem, FormSection, assistantErrorText } from '../AssistantParts';
import { backToDevices } from './AddComputerScreen';
import { devicesCopy as copy } from './copy';
import { appDevices, computerEntries, lastSeen, type ComputerEntry } from './model';
import { useDevices } from './queries';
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

function SeenLine({ seen, now }: { seen: Date | null; now: Date }) {
  return seen ? <span className="t-subheadline t-secondary">{copy.seen(agoAge(seen, now))}</span> : null;
}

function statusSeen(computer: ComputerStatus): Date | null {
  return parseInstant(computer.last_seen_at ?? computer.observed_at);
}

/** The computers, from the status and the paired devices together; `ready` once both have answered. */
function useComputerEntries() {
  const computers = useComputers();
  const devices = useDevices();
  const statusLoading = computersOffered() && computers.isPending;
  return {
    computers,
    devices,
    entries: computerEntries(computers.data ?? [], devices.data ?? null),
    ready: !statusLoading && !devices.isPending,
  };
}

export function DevicesScreen() {
  const now = useNow(60_000);
  return (
    <AssistantPage title={copy.title}>
      <AppsSection now={now} />
      <ComputersSection now={now} />
    </AssistantPage>
  );
}

/** The phones, tablets, Mac apps and browsers paired: revoked from here, except this one. */
function AppsSection({ now }: { now: Date }) {
  const devices = useDevices();
  const [asking, setAsking] = useState<Device | null>(null);
  const [revoking, setRevoking] = useState<string | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const apps = devices.data ? appDevices(devices.data) : [];

  const revoke = async (device: Device) => {
    setAsking(null);
    setRevoking(device.id);
    setProblem(null);
    try {
      await revokeDevice(hub, device.id);
    } catch (error) {
      setProblem(assistantErrorText(error, copy.apps.revokeFailed));
    } finally {
      setRevoking(null);
      void devices.refetch();
    }
  };

  return (
    <FormSection title={copy.apps.title} footer={copy.apps.footer}>
      {devices.isPending ? (
        <ul className="devices__list" aria-busy="true">
          <SkeletonRow seed={1} />
          <SkeletonRow seed={2} />
        </ul>
      ) : null}
      {devices.data === null ? <AssistantProblem text={copy.apps.loadFailed} onRetry={() => void devices.refetch()} /> : null}
      {devices.data && apps.length === 0 ? <p className="assistant-row t-secondary">{copy.apps.none}</p> : null}
      {apps.length > 0 ? (
        <ul className="devices__list" aria-label={copy.apps.title}>
          {apps.map((device) => (
            <li key={device.id} className="assistant-row">
              <span className="assistant-row__text">
                <span className="devices__title">
                  <span className="t-headline">{device.name}</span>
                  {device.is_me ? <span className="chip">{copy.apps.this}</span> : null}
                </span>
                <span className="t-subheadline t-secondary">
                  {[device.client === 'web' ? copy.apps.browser : null, systemText(device.platform)].filter(Boolean).join(' · ')}
                </span>
                <SeenLine seen={lastSeen([device])} now={now} />
              </span>
              {device.is_me ? null : (
                <PendingButton pending={revoking === device.id} onClick={() => setAsking(device)}>
                  {copy.apps.revoke}
                </PendingButton>
              )}
            </li>
          ))}
        </ul>
      ) : null}
      {problem ? <AssistantProblem text={problem} /> : null}
      {asking ? (
        <ConfirmDialog
          title={copy.apps.revokeAsk(asking.name)}
          message={copy.apps.revokeText}
          confirm={copy.apps.revoke}
          cancel={copy.cancel}
          onConfirm={() => void revoke(asking)}
          onCancel={() => setAsking(null)}
        />
      ) : null}
    </FormSection>
  );
}

/** Each computer once, with what it does, then "Add a computer"; the footer says how to set one up. */
function ComputersSection({ now }: { now: Date }) {
  const { computers, entries, ready } = useComputerEntries();
  const canAdd = offers('computers_setup');
  return (
    <FormSection title={copy.computers} footer={canAdd ? copy.howTo : undefined}>
      {computers.isError ? (
        <AssistantProblem text={assistantErrorText(computers.error, copy.none)} onRetry={() => void computers.refetch()} />
      ) : null}
      {!computers.isError && ready && entries.length === 0 ? <p className="assistant-row t-secondary">{copy.none}</p> : null}
      {entries.length > 0 || canAdd ? (
        <nav className="settings__links" aria-label={copy.computers}>
          {entries.map((entry) => (
            <Link key={entry.machine} to={paths.computer(entry.machine)} state={backToDevices()} className="settings__link">
              <span className="devices__title">
                <span className="t-headline t-mono">{entry.machine}</span>
                {entry.sends ? <span className="chip">{copy.does.sends}</span> : null}
                {entry.drivable ? <span className="chip">{copy.does.drives}</span> : null}
              </span>
              <EntryLines entry={entry} now={now} />
              <Icon name="chevronRight" size={14} />
            </Link>
          ))}
          {canAdd ? (
            <Link to={paths.addComputer()} state={backToDevices()} className="settings__link devices__add">
              <span className="t-headline">
                <Icon name="plus" size={14} />
                {copy.add}
              </span>
              <Icon name="chevronRight" size={14} />
            </Link>
          ) : null}
        </nav>
      ) : null}
    </FormSection>
  );
}

function EntryLines({ entry, now }: { entry: ComputerEntry; now: Date }) {
  const { status } = entry;
  if (status) {
    return (
      <>
        <span className="t-subheadline t-secondary">{[stateText(status), systemText(status.os)].filter(Boolean).join(' · ')}</span>
        <SeenLine seen={statusSeen(status)} now={now} />
      </>
    );
  }
  const scripts = [...entry.uploaders, ...entry.runners];
  const platform = scripts[0]?.platform;
  return (
    <>
      {platform ? <span className="t-subheadline t-secondary">{systemText(platform)}</span> : null}
      <SeenLine seen={lastSeen(scripts)} now={now} />
    </>
  );
}

export function ComputerScreen() {
  const { machine = '' } = useParams();
  const { computers, devices, entries, ready } = useComputerEntries();
  const now = useNow(60_000);
  const entry = entries.find((found) => found.machine === machine);
  return (
    <AssistantPage title={machine}>
      {computers.isError ? (
        <AssistantProblem text={assistantErrorText(computers.error, copy.notFound)} onRetry={() => void computers.refetch()} />
      ) : null}
      {ready && !computers.isError && !entry ? <p className="t-secondary">{copy.notFound}</p> : null}
      {entry?.status ? <ComputerDetail computer={entry.status} now={now} onChanged={() => void computers.refetch()} /> : null}
      {entry ? <OnThisComputer entry={entry} now={now} listed={devices.data != null} onChanged={() => void devices.refetch()} /> : null}
    </AssistantPage>
  );
}

type Part = 'sends' | 'drives';

/** What the computer does, each part with its Remove, and "Set up again" on a hub that offers it. */
function OnThisComputer({ entry, now, listed, onChanged }: { entry: ComputerEntry; now: Date; listed: boolean; onChanged: () => void }) {
  const [asking, setAsking] = useState<Part | null>(null);
  const [removing, setRemoving] = useState<Part | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const here = copy.here;
  const { machine, status } = entry;
  const canSetUp = offers('computers_setup');

  const remove = async (part: Part) => {
    setAsking(null);
    setRemoving(part);
    setProblem(null);
    try {
      for (const device of part === 'sends' ? entry.uploaders : entry.runners) await revokeDevice(hub, device.id);
    } catch (error) {
      setProblem(assistantErrorText(error, here.removeFailed));
    } finally {
      setRemoving(null);
      onChanged();
    }
  };

  const sendsSeen = lastSeen(entry.uploaders);
  const runnerState = status?.runner_online === undefined ? null : status.runner_online ? here.online : here.offline;
  const rows: { part: Part; label: string; on: boolean; detail: (string | null)[]; devices: Device[] }[] = [
    { part: 'sends', label: here.sends, on: entry.sends, detail: [sendsSeen ? here.seen(agoAge(sendsSeen, now)) : null], devices: entry.uploaders },
    { part: 'drives', label: here.drives, on: entry.drivable, detail: [runnerState], devices: entry.runners },
  ];
  return (
    <>
      <FormSection title={here.title}>
        {rows.map((row) => (
          <div key={row.part} className="assistant-row">
            <span className="assistant-row__text">
              <span>{row.label}</span>
              <span className="t-subheadline t-secondary">{[row.on ? here.yes : here.no, ...(row.on ? row.detail : [])].filter(Boolean).join(' · ')}</span>
            </span>
            {row.on && listed && row.devices.length > 0 ? (
              <PendingButton pending={removing === row.part} onClick={() => setAsking(row.part)}>
                {here.remove}
              </PendingButton>
            ) : null}
          </div>
        ))}
        {problem ? <AssistantProblem text={problem} /> : null}
      </FormSection>
      {canSetUp ? (
        <FormSection footer={here.againFooter}>
          <nav className="settings__links" aria-label={here.again}>
            <Link to={paths.addComputer(machine)} state={{ back: { to: paths.computer(machine), label: machine } }} className="settings__link">
              <span className="t-headline">{here.again}</span>
              <Icon name="chevronRight" size={14} />
            </Link>
          </nav>
        </FormSection>
      ) : null}
      {asking ? (
        <ConfirmDialog
          title={asking === 'sends' ? here.removeSends : here.removeDrives}
          message={asking === 'sends' ? here.removeSendsText(machine) : here.removeDrivesText(machine)}
          confirm={here.remove}
          cancel={copy.cancel}
          onConfirm={() => void remove(asking)}
          onCancel={() => setAsking(null)}
        />
      ) : null}
    </>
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
          <SeenLine seen={statusSeen(computer)} now={now} />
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
        {computer.awake === 'on' || computer.awake === 'off' ? (
          <div className="assistant-row">
            <span>{copy.awake}</span>
            <span className="t-secondary">{computer.awake === 'on' ? copy.awakeOn : copy.awakeOff}</span>
          </div>
        ) : null}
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
