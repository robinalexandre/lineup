/**
 * Claude's plan on a session (docs/sessions.md, "Claude's plan"), as pure functions: the
 * shared status glyph of each step, the strip's progress and the step Claude is on.
 */

import type { PlanStep, PlanStepStatus, SessionPlan } from '../../api/sessions';
import type { WorkStatus } from '../../shared/workStatus';
import { sessionsCopy } from './copy';

/** The shared vocabulary (apple/DESIGN.md §4.2): done, working on the step in progress, idle to come. */
export function stepWorkStatus(status: PlanStepStatus): WorkStatus {
  if (status === 'completed') return 'done';
  if (status === 'in_progress') return 'working';
  return 'idle';
}

/** The step Claude is on: the first in progress, else none. */
export function currentStep(plan: SessionPlan): PlanStep | null {
  return plan.steps.find((step) => step.status === 'in_progress') ?? null;
}

/** "2 of 5 done · Running the tests": the strip's one line. */
export function planLine(plan: SessionPlan): string {
  const progress = sessionsCopy.plan.progress(plan.done, plan.total);
  const step = currentStep(plan);
  const doing = step ? (step.active ?? step.text) : null;
  return doing ? `${progress} · ${doing}` : progress;
}

/** The plan the strip shows: one with steps, only on a hub that serves plans. */
export function shownPlan(plan: SessionPlan | null, offered: boolean): SessionPlan | null {
  return offered && plan && plan.steps.length > 0 ? plan : null;
}
