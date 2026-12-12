/**
 * A confirmed action's button (merge, approve, a deployment's review, a send): the feedback
 * timing rule of DESIGN §4.6. The title, the spinner and every stage share one grid cell, so the
 * button keeps the width of the longest and nothing around it moves.
 */

import type { ButtonHTMLAttributes, ReactNode } from 'react';
import { commonCopy } from '../shared/copy';
import { phaseAtLeast, usePendingPhase, type FeedbackExpectation } from '../shared/feedbackTiming';

export interface PendingButtonProps extends Omit<ButtonHTMLAttributes<HTMLButtonElement>, 'children'> {
  pending: boolean;
  children: ReactNode;
  expecting?: FeedbackExpectation;
  /** The stage shown past 3 s ("Fusion sur GitHub…"). */
  stage?: string;
  /** Every stage the action can name, laid out hidden so the longest fits. */
  stages?: readonly string[];
}

export function PendingButton({
  pending,
  children,
  expecting = 'quick',
  stage,
  stages = [],
  disabled,
  onClick,
  className,
  ...rest
}: PendingButtonProps) {
  const phase = usePendingPhase(pending, expecting);
  const spinning = phaseAtLeast(phase, 'spinner');
  const staged = phase === 'stages' && stage !== undefined;
  return (
    <button
      type="button"
      {...rest}
      className={['button', 'pending-button', className].filter(Boolean).join(' ')}
      disabled={disabled === true || phaseAtLeast(phase, 'disabled')}
      aria-busy={pending || undefined}
      data-phase={pending ? phase : undefined}
      onClick={(event) => {
        if (pending) {
          event.preventDefault();
          return;
        }
        onClick?.(event);
      }}
    >
      <span className="pending-button__cell" aria-hidden={spinning}>
        <span className={spinning ? 'pending-button__hidden' : undefined}>{children}</span>
        {stages.map((text) => (
          <span key={text} className="pending-button__hidden pending-button__stage">
            <span className="pending-button__spinner" />
            {text}
          </span>
        ))}
        {spinning ? (
          <span className="pending-button__stage">
            <span className="pending-button__spinner" />
            {staged ? stage : null}
          </span>
        ) : null}
      </span>
      {spinning ? <span className="visually-hidden">{staged ? stage : commonCopy.state.inProgress}</span> : null}
    </button>
  );
}
