/**
 * The computers under the plan's gauges (docs/hub-api.md §8.9): how many reported and which warn,
 * and each one's battery, CPU, memory, free disk, uptime and when it was last seen, on demand.
 * Nothing when the hub lacks the feature or no computer ever reported.
 */

import { useState } from 'react';
import { Link } from 'react-router';
import type { ComputerStatus } from '../../../api/sessions';
import { paths } from '../../../app/links';
import { agoAge, parseInstant } from '../../../shared/format';
import { useNow } from '../../../shared/hooks';
import { computersCopy } from './copy';
import { Icon } from '../../../design/Icon';
import { figures, needsUpdate, summary, versionTexts, warningNames } from './model';
import { useComputers } from './queries';
import '../usage/usage.css';
import './computers.css';

export function ComputersStrip() {
  const computers = useComputers();
  const now = useNow(60_000);
  const [open, setOpen] = useState(false);
  if (computers.isError) {
    return (
      <div className="computers-strip computers-strip--quiet" role="status">
        <span className="computers-strip__text">{computersCopy.failed}</span>
        <button type="button" className="button button--plain" onClick={() => void computers.refetch()}>
          {computersCopy.retry}
        </button>
      </div>
    );
  }
  const found = computers.data ?? [];
  if (found.length === 0) return null;
  const { count, warnings } = summary(found);
  return (
    <section className="computers-strip" aria-label={computersCopy.title}>
      <button
        type="button"
        className="computers-strip__summary"
        aria-expanded={open}
        title={computersCopy.show}
        onClick={() => setOpen((value) => !value)}
      >
        <span className="computers-strip__label">{computersCopy.title}</span>
        <span>{count}</span>
        {warnings.map((text) => (
          <span key={text} className="chip chip--amber" title={computersCopy.warningHint}>
            {text}
          </span>
        ))}
      </button>
      {open ? (
        <ul className="computers-strip__list" aria-label={computersCopy.list}>
          {found.map((computer) => (
            <ComputerRow key={computer.machine} computer={computer} now={now} />
          ))}
        </ul>
      ) : null}
    </section>
  );
}

function ComputerRow({ computer, now }: { computer: ComputerStatus; now: Date }) {
  const seen = parseInstant(computer.observed_at);
  const warnings = warningNames(computer);
  const versions = versionTexts(computer);
  return (
    <li className="computer">
      <Link className="computer__name t-mono" to={paths.computer(computer.machine)} title={computersCopy.open}>
        {computer.machine}
      </Link>
      {warnings.map((text) => (
        <span key={text} className="chip chip--amber" title={computersCopy.warningHint}>
          {text}
        </span>
      ))}
      {needsUpdate(computer) ? (
        <span className="chip chip--amber" title={computersCopy.updateHint}>
          <Icon name="warning" size={12} />
          {computersCopy.needsUpdate}
        </span>
      ) : null}
      {computer.running ? <span className="computer__running t-caption">{computersCopy.running}</span> : null}
      {seen ? <span className="computer__seen t-caption">{computersCopy.seen(agoAge(seen, now))}</span> : null}
      {versions.length > 0 ? <span className="computer__versions t-caption t-mono">{versions.join(' · ')}</span> : null}
      {needsUpdate(computer) ? <p className="computer__update t-footnote">{computersCopy.updateHint}</p> : null}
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
    </li>
  );
}
