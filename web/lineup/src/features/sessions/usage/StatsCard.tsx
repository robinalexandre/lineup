/**
 * The agents' stats card under the plan strip (docs/hub-api.md §8.27, `sessions_stats`): the agent's
 * time, the sessions started from the app and the pull requests opened by sessions, per week, per
 * computer and per repository. It says what is counted; nothing is shown until the user opens it.
 */

import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { hub } from '../../../api/hub';
import { getSessionStats, type StatFigures } from '../../../api/sessionStats';
import { offers } from '../../../shared/assistant';
import { locale } from '../../../shared/i18n';
import { useScope } from '../../../shared/scope';
import { statsCopy as copy } from './statsCopy';
import './stats.css';

const PERIODS = [4, 8, 12, 26] as const;

export function statsOffered(): boolean {
  return offers('sessions') && offers('sessions_stats');
}

/** "2 h 05", "45 min": whole minutes, never idle time. */
export function durationText(seconds: number): string {
  const minutes = Math.round(Math.max(seconds, 0) / 60);
  return minutes >= 60 ? copy.hours(Math.floor(minutes / 60), String(minutes % 60).padStart(2, '0')) : copy.minutes(minutes);
}

/** "23 nov.": the Monday a week starts on (a UTC date). */
export function weekText(start: string): string {
  const date = new Date(`${start}T00:00:00Z`);
  if (Number.isNaN(date.getTime())) return start;
  return copy.weekOf(new Intl.DateTimeFormat(locale(), { day: 'numeric', month: 'short', timeZone: 'UTC' }).format(date));
}

function Figures({ value }: { value: StatFigures }) {
  return (
    <span className="stats-card__figures" title={[copy.agentTime, copy.sessions, copy.prs].join(' · ')}>
      {[durationText(value.agent_seconds), `${value.sessions}`, `${value.prs}`].join(' · ')}
    </span>
  );
}

function Rows({ rows, max }: { rows: { key: string; label: string; value: StatFigures; secondary?: string }[]; max: number }) {
  return (
    <ul className="stats-card__rows">
      {rows.map((row) => (
        <li key={row.key} className="stats-card__row">
          <span data-hub-content>
            {row.label}
            {row.secondary ? <span className="t-caption"> · {row.secondary}</span> : null}
          </span>
          <span className="stats-card__bar" aria-hidden="true">
            <span className="stats-card__fill" style={{ width: `${max > 0 ? Math.round((row.value.agent_seconds / max) * 100) : 0}%` }} />
          </span>
          <Figures value={row.value} />
        </li>
      ))}
    </ul>
  );
}

export function StatsCard() {
  return statsOffered() ? <StatsCardBody /> : null;
}

function StatsCardBody() {
  const { scope } = useScope();
  const [open, setOpen] = useState(false);
  const [weeks, setWeeks] = useState<number>(8);
  const stats = useQuery({
    queryKey: ['sessions', 'stats', weeks, scope],
    enabled: open,
    staleTime: 60_000,
    retry: 1,
    queryFn: ({ signal }) => getSessionStats(hub, weeks, scope, signal),
  });
  const data = stats.data;
  const empty = data && data.totals.agent_seconds === 0 && data.totals.sessions === 0 && data.totals.prs === 0;
  return (
    <section className="stats-card" aria-label={copy.title}>
      <button type="button" className="stats-card__toggle" aria-expanded={open} onClick={() => setOpen((value) => !value)}>
        {copy.title}
      </button>
      {open && stats.isPending ? <p className="stats-card__note">{copy.loading}</p> : null}
      {open && stats.isError ? (
        <p className="stats-card__note" role="status">
          {copy.failed}{' '}
          <button type="button" className="button button--plain" onClick={() => void stats.refetch()}>
            {copy.retry}
          </button>
        </p>
      ) : null}
      {open && data ? (
        <>
          <label className="stats-card__note">
            {copy.weeksLabel}{' '}
            <select aria-label={copy.weeksLabel} value={weeks} onChange={(event) => setWeeks(Number(event.target.value))}>
              {PERIODS.map((n) => (
                <option key={n} value={n}>
                  {copy.weeks(n)}
                </option>
              ))}
            </select>
          </label>
          <dl className="stats-card__totals">
            <div className="stats-card__total">
              <dt>{copy.agentTime}</dt>
              <dd>{durationText(data.totals.agent_seconds)}</dd>
            </div>
            <div className="stats-card__total">
              <dt>{copy.sessions}</dt>
              <dd>{data.totals.sessions}</dd>
            </div>
            <div className="stats-card__total">
              <dt>{copy.prs}</dt>
              <dd>{data.totals.prs}</dd>
            </div>
          </dl>
          {empty ? <p className="stats-card__note">{copy.empty}</p> : null}
          {!empty ? (
            <>
              <h3 className="t-subheadline">{copy.perWeek}</h3>
              <Rows
                max={Math.max(...data.weeks.map((w) => w.agent_seconds), 0)}
                rows={[...data.weeks].reverse().map((w) => ({ key: w.start, label: weekText(w.start), value: w }))}
              />
              {data.machines.length > 0 ? (
                <>
                  <h3 className="t-subheadline">{copy.perComputer}</h3>
                  <Rows max={Math.max(...data.machines.map((m) => m.agent_seconds), 0)} rows={data.machines.map((m) => ({ key: m.machine, label: m.machine, value: m }))} />
                </>
              ) : null}
              {data.repos.length > 0 ? (
                <>
                  <h3 className="t-subheadline">{copy.perRepo}</h3>
                  <Rows
                    max={Math.max(...data.repos.map((r) => r.agent_seconds), 0)}
                    rows={data.repos.map((r) => ({
                      key: r.repo ?? '',
                      label: r.repo ?? copy.noRepo,
                      value: r,
                      secondary: r.space === 'pro' && scope === 'all' ? copy.confidential : undefined,
                    }))}
                  />
                  {data.repos_left > 0 ? <p className="stats-card__note">{copy.more(data.repos_left)}</p> : null}
                </>
              ) : null}
            </>
          ) : null}
          <p className="stats-card__note">{copy.whatIsCounted(Math.round(data.idle_gap_seconds / 60))}</p>
          {scope === 'perso' ? <p className="stats-card__note">{copy.scopeNote}</p> : null}
        </>
      ) : null}
    </section>
  );
}
