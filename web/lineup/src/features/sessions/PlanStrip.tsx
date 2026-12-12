/**
 * Claude's plan above the transcript (docs/sessions.md, "Claude's plan"): one line with the
 * progress and the step Claude is on, opening the steps with the shared status glyphs.
 */

import { useId, useState } from 'react';
import type { SessionPlan } from '../../api/sessions';
import { StatusGlyph } from '../../design/components';
import { sessionsCopy } from './copy';
import { Glyph } from './Glyph';
import { planLine, stepWorkStatus } from './plan';

export function PlanStrip({ plan }: { plan: SessionPlan }) {
  const copy = sessionsCopy.plan;
  const [open, setOpen] = useState(false);
  const stepsId = useId();
  const working = plan.in_progress > 0;
  return (
    <section className="plan-strip" aria-label={copy.label}>
      <button
        type="button"
        className="plan-strip__head"
        aria-expanded={open}
        aria-controls={stepsId}
        title={open ? copy.hide : copy.show}
        onClick={() => setOpen((value) => !value)}
      >
        <StatusGlyph work={working ? 'working' : plan.done === plan.total ? 'done' : 'idle'} decorative />
        <span className="plan-strip__title t-subheadline">{copy.title}</span>
        <span className="plan-strip__line t-footnote t-secondary" data-hub-content>
          {planLine(plan)}
        </span>
        {plan.live ? <span className="plan-strip__live t-caption">{copy.live}</span> : null}
        <Glyph name="chevronUp" size={13} className={open ? undefined : 'is-flipped'} />
      </button>
      {open ? (
        <ol id={stepsId} className="plan-strip__steps" aria-label={copy.steps}>
          {plan.steps.map((step, index) => (
            <li key={step.id ?? `${index}:${step.text}`} className={`plan-step is-${step.status}`}>
              <StatusGlyph work={stepWorkStatus(step.status)} decorative />
              <span className="plan-step__text t-body" data-hub-content>
                {step.status === 'in_progress' && step.active ? step.active : step.text}
              </span>
              <span className="visually-hidden">{copy.status[step.status]}</span>
            </li>
          ))}
        </ol>
      ) : null}
    </section>
  );
}
