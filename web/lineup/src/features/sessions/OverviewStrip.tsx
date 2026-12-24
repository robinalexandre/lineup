/**
 * "Usage et ordinateurs": the plans' gauges, the agents' activity and the computers behind one
 * row above the list (DESIGN §6.7). Folded, it keeps saying what warns; the fold is remembered.
 */

import { useState } from 'react';
import { Icon } from '../../design/Icon';
import { useNow } from '../../shared/hooks';
import { ComputersStrip } from './computers/ComputersStrip';
import { summary } from './computers/model';
import { useComputers } from './computers/queries';
import { sessionsCopy } from './copy';
import { usageCopy } from './usage/copy';
import { planState } from './usage/model';
import { PlanUsageStrip } from './usage/PlanUsageStrip';
import { usePlanUsage } from './usage/queries';
import { StatsCard, statsOffered } from './usage/StatsCard';

const KEY = 'lineup.sessions.overview';

function readOpen(): boolean {
  try {
    return window.localStorage.getItem(KEY) === 'open';
  } catch {
    return false;
  }
}

export function OverviewStrip() {
  const now = useNow(60_000);
  const planQuery = usePlanUsage();
  const computersQuery = useComputers();
  const usage = planQuery.data;
  const computers = computersQuery.data ?? [];
  const [open, setOpen] = useState(readOpen);

  const plans = [
    { plan: usage, title: usageCopy.title },
    { plan: usage?.codex, title: usageCopy.codexTitle },
  ].map(({ plan, title }) => ({ title, state: planState(plan, now) }));
  const hasPlan = plans.some(({ state }) => state.kind !== 'off');
  // A source that failed keeps the row: it says so, and tries again, once open.
  const failed = planQuery.isError || computersQuery.isError;
  if (!hasPlan && !failed && !statsOffered() && computers.length === 0) return null;

  const warnings = [
    ...plans.flatMap(({ title, state }) => (state.kind === 'windows' && state.warning ? [`${title} · ${usageCopy.nearLimit}`] : [])),
    ...(computers.length > 0 ? summary(computers).warnings : []),
  ];

  function toggle() {
    try {
      window.localStorage.setItem(KEY, open ? 'folded' : 'open');
    } catch {
      // Private browsing: it still folds, for this visit.
    }
    setOpen(!open);
  }

  return (
    <div className="sessions-overview">
      <button type="button" className="sessions-overview__toggle" aria-expanded={open} onClick={toggle}>
        <span className="sessions-overview__title">{sessionsCopy.overview}</span>
        <Icon name={open ? 'chevronDown' : 'chevronRight'} size={11} />
        {open
          ? null
          : warnings.map((text) => (
              <span key={text} className="chip chip--amber">
                {text}
              </span>
            ))}
      </button>
      {open ? (
        <>
          <PlanUsageStrip />
          <StatsCard />
          <ComputersStrip />
        </>
      ) : null}
    </div>
  );
}
