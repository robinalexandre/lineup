import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { readPlan, type SessionPlan } from '../../api/sessions';
import { fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';
import { currentStep, planLine, shownPlan, stepWorkStatus } from './plan';
import { SESSION_ID, sessionFixtures } from './testFixtures';

const PLAN = {
  source: 'todo',
  steps: [
    { id: null, text: 'Read the reports page', active: 'Reading the reports page', status: 'completed' },
    { id: null, text: 'Run the tests', active: 'Running the tests', status: 'in_progress' },
    { id: null, text: 'Open the PR', active: null, status: 'pending' },
  ],
  done: 1,
  in_progress: 1,
  total: 3,
  live: false,
};

afterEach(() => vi.unstubAllGlobals());

describe('Claude’s plan, as data', () => {
  it('reads a plan leniently and counts its steps', () => {
    const plan = readPlan({
      source: 'tasks',
      steps: [{ text: 'A', status: 'blocked' }, { text: '' }, 'x', { id: '3', text: 'B', status: 'completed' }],
      live: true,
    }) as SessionPlan;
    expect(plan.steps.map((s) => [s.id, s.text, s.status])).toEqual([
      [null, 'A', 'pending'],
      ['3', 'B', 'completed'],
    ]);
    expect([plan.done, plan.in_progress, plan.total, plan.live]).toEqual([1, 0, 2, true]);
    expect(readPlan(null)).toBeNull();
    expect(readPlan({ source: 'todo' })).toBeNull();
    expect(readPlan(undefined)).toBeNull();
  });

  it('maps each step to the shared status glyphs', () => {
    expect(stepWorkStatus('completed')).toBe('done');
    expect(stepWorkStatus('in_progress')).toBe('working');
    expect(stepWorkStatus('pending')).toBe('idle');
  });

  it('says the progress and the step Claude is on', () => {
    const plan = readPlan(PLAN)!;
    expect(currentStep(plan)?.text).toBe('Run the tests');
    expect(planLine(plan)).toBe('1 sur 3 terminées · Running the tests');
    expect(planLine(readPlan({ ...PLAN, steps: [PLAN.steps[0]] })!)).toBe('1 sur 1 terminée');
  });

  it('shows a plan only with steps and on a hub that serves plans', () => {
    const plan = readPlan(PLAN)!;
    expect(shownPlan(plan, true)).toBe(plan);
    expect(shownPlan(plan, false)).toBeNull();
    expect(shownPlan(readPlan({ source: 'todo', steps: [] }), true)).toBeNull();
  });
});

function open(detail: unknown) {
  signIn();
  mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/sessions': { body: sessionFixtures.sessions },
    'GET /hub/v1/sessions/facets': { body: sessionFixtures.facets },
    [`GET /hub/v1/sessions/${SESSION_ID}`]: { body: detail },
    [`GET /hub/v1/sessions/${SESSION_ID}/messages`]: { body: sessionFixtures.messages },
  });
  return renderApp(`/session/${SESSION_ID}`);
}

describe('Claude’s plan on a session', () => {
  it('shows the progress, then the steps with their state', async () => {
    open({ ...sessionFixtures.session, plan: PLAN });
    const strip = await screen.findByRole('region', { name: 'Plan de l’agent' });
    const head = within(strip).getByRole('button', { name: /Plan/ });
    expect(head).toHaveTextContent('1 sur 3 terminées · Running the tests');
    expect(head).toHaveAttribute('aria-expanded', 'false');
    await userEvent.click(head);
    const steps = within(strip).getByRole('list', { name: 'Étapes du plan' });
    const items = within(steps).getAllByRole('listitem');
    expect(items.map((item) => item.textContent)).toEqual([
      'Read the reports pageTerminée',
      'Running the testsEn cours',
      'Open the PRÀ faire',
    ]);
    expect(head).toHaveAttribute('aria-expanded', 'true');
  });

  it('shows nothing for a session without a plan or from an older hub', async () => {
    open(sessionFixtures.session);
    await screen.findByText('Ouverte sur mac');
    expect(screen.queryByRole('region', { name: 'Plan de l’agent' })).toBeNull();
  });
});
