/**
 * The Claude plan above the Sessions list (docs/hub-api.md §8.6): the tightest window first
 * with its reset, the « Limite proche » chip from 80 %, and each computer below on demand.
 * Nothing when the hub lacks the feature or no computer ever reported; « Usage indisponible »
 * when no window is running, never 0.
 */

import { useState } from 'react';
import type { MachineUsage, PlanUsage, UsageWindow } from '../../../api/sessions';
import { agoAge, parseInstant } from '../../../shared/format';
import { useNow } from '../../../shared/hooks';
import { usageCopy } from './copy';
import { gaugeLabel, machineWindows, percentText, planState, resetText, WARN_AT, windowName } from './model';
import { usePlanUsage } from './queries';
import './usage.css';

export function PlanUsageStrip() {
  const usage = usePlanUsage();
  const now = useNow(60_000);
  if (usage.isPending && usage.fetchStatus !== 'idle') {
    return (
      <div className="usage-strip" aria-busy="true" aria-label={usageCopy.title}>
        <span className="skeleton usage-strip__skeleton" />
      </div>
    );
  }
  if (usage.isError) {
    return (
      <div className="usage-strip usage-strip--quiet" role="status">
        <span className="usage-strip__text">{usageCopy.failed}</span>
        <button type="button" className="button button--plain usage-strip__retry" onClick={() => void usage.refetch()}>
          {usageCopy.retry}
        </button>
      </div>
    );
  }
  return (
    <>
      <PlanSection plan={usage.data} title={usageCopy.title} now={now} />
      {usage.data?.codex ? <PlanSection plan={usage.data.codex} title={usageCopy.codexTitle} now={now} /> : null}
    </>
  );
}

/** One plan's strip: Claude's, or Codex's when a computer reported it (same shape, §8.6). */
function PlanSection({ plan, title, now }: { plan: PlanUsage | null | undefined; title: string; now: Date }) {
  const [open, setOpen] = useState(false);
  const state = planState(plan, now);
  if (state.kind === 'off') return null;
  if (state.kind === 'unavailable') {
    return (
      <div className="usage-strip usage-strip--quiet" role="status" title={usageCopy.unavailableHint}>
        <span className="usage-strip__label">{title}</span>
        <span className="usage-strip__text">{usageCopy.unavailable}</span>
      </div>
    );
  }
  const machines = plan?.machines ?? [];
  return (
    <section className="usage-strip" aria-label={title}>
      <button
        type="button"
        className="usage-strip__summary"
        aria-expanded={open}
        title={usageCopy.showComputers}
        onClick={() => setOpen((value) => !value)}
      >
        <span className="usage-strip__label">{title}</span>
        {state.warning ? (
          <span className="chip chip--amber usage-strip__chip" title={usageCopy.nearLimitHint(plan?.warn_at ?? WARN_AT)}>
            {usageCopy.nearLimit}
          </span>
        ) : null}
        <span className="usage-strip__windows">
          {state.windows.map((window) => (
            <WindowGauge key={window.kind} window={window} now={now} />
          ))}
        </span>
      </button>
      {open ? (
        <ul className="usage-strip__machines" aria-label={usageCopy.computers}>
          {machines.map((machine) => (
            <MachineRow key={machine.machine} machine={machine} now={now} />
          ))}
        </ul>
      ) : null}
    </section>
  );
}

function WindowGauge({ window, now }: { window: UsageWindow; now: Date }) {
  const value = Math.min(Math.max(window.used_percentage, 0), 100);
  const high = window.used_percentage >= WARN_AT;
  return (
    <span className="usage-gauge" title={gaugeLabel(window, now)}>
      <span className="usage-gauge__name">{windowName(window.kind)}</span>
      <span
        className="usage-gauge__track"
        role="meter"
        aria-valuemin={0}
        aria-valuemax={100}
        aria-valuenow={Math.round(value)}
        aria-label={gaugeLabel(window, now)}
      >
        <span className={`usage-gauge__fill${high ? ' usage-gauge__fill--high' : ''}`} style={{ width: `${value}%` }} />
      </span>
      <span className="usage-gauge__value">{percentText(window.used_percentage)}</span>
      <span className="usage-gauge__reset">{resetText(window.resets_at, now)}</span>
    </span>
  );
}

function MachineRow({ machine, now }: { machine: MachineUsage; now: Date }) {
  const windows = machineWindows(machine, now);
  const seen = parseInstant(machine.observed_at);
  return (
    <li className="usage-machine">
      <span className="usage-machine__name t-mono">{machine.account ? `${machine.machine} · ${machine.account}` : machine.machine}</span>
      {windows.length > 0 ? (
        <span className="usage-machine__windows">
          {windows.map((window) => (
            <WindowGauge key={window.kind} window={window} now={now} />
          ))}
        </span>
      ) : (
        <span className="usage-machine__none">{usageCopy.unavailable}</span>
      )}
      {seen ? (
        <span className="usage-machine__seen t-caption">
          {usageCopy.seen(agoAge(seen, now))}
          {machine.source === 'stream' ? ` · ${usageCopy.fromStream}` : ''}
        </span>
      ) : null}
    </li>
  );
}
