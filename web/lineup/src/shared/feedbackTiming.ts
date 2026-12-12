/**
 * What a confirmed action's control shows while it waits for the server (DESIGN §4.6), the same
 * rule as HubCore's `FeedbackTiming`: nothing under ~100 ms, a disabled look up to 1 s, a spinner,
 * and the stage it is at past 3 s. An action known to take seconds shows its spinner after ~200 ms.
 * The control ignores clicks from the first instant, whatever it looks like.
 */

import { useEffect, useState } from 'react';

export type FeedbackPhase = 'idle' | 'disabled' | 'spinner' | 'stages';
export type FeedbackExpectation = 'quick' | 'seconds' | 'long';

export const feedbackTiming = { quietMs: 100, spinnerDelayMs: 200, spinnerWhenQuickMs: 1000, stagesAfterMs: 3000 };

const ORDER: readonly FeedbackPhase[] = ['idle', 'disabled', 'spinner', 'stages'];

export function phaseAtLeast(phase: FeedbackPhase, other: FeedbackPhase): boolean {
  return ORDER.indexOf(phase) >= ORDER.indexOf(other);
}

function marks(expectation: FeedbackExpectation): number[] {
  const t = feedbackTiming;
  const spinnerAt = expectation === 'quick' ? t.spinnerWhenQuickMs : t.spinnerDelayMs;
  return expectation === 'long' ? [t.quietMs, spinnerAt] : [t.quietMs, spinnerAt, t.stagesAfterMs];
}

export function feedbackPhase(elapsedMs: number, expectation: FeedbackExpectation = 'quick'): FeedbackPhase {
  const [quiet, spinnerAt, stagesAt] = marks(expectation);
  if (elapsedMs < quiet!) return 'idle';
  if (elapsedMs < spinnerAt!) return 'disabled';
  if (stagesAt === undefined || elapsedMs >= stagesAt) return 'stages';
  return 'spinner';
}

/** When the phase after `elapsedMs` ends; null once the last one is reached. */
export function nextPhaseChange(elapsedMs: number, expectation: FeedbackExpectation = 'quick'): number | null {
  return marks(expectation).find((mark) => mark > elapsedMs) ?? null;
}

/** The phase of a control while `pending`, redrawn only when it changes. */
export function usePendingPhase(pending: boolean, expectation: FeedbackExpectation = 'quick'): FeedbackPhase {
  const [phase, setPhase] = useState<FeedbackPhase>('idle');
  useEffect(() => {
    setPhase('idle');
    if (!pending) return;
    const start = performance.now();
    let timer = 0;
    const tick = () => {
      const elapsed = performance.now() - start;
      setPhase(feedbackPhase(elapsed, expectation));
      const next = nextPhaseChange(elapsed, expectation);
      if (next !== null) timer = window.setTimeout(tick, next - elapsed);
    };
    tick();
    return () => window.clearTimeout(timer);
  }, [pending, expectation]);
  return pending ? phase : 'idle';
}
