import { act, fireEvent, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { AssistantTask } from '../../api/tasks';
import { undoWindow } from '../../shared/staging';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';

const NOW = new Date('2026-11-26T14:35:00Z'); // 15:35 in Paris, the fixtures' day
const NBSP = ' ';
const NNBSP = ' ';

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(NOW);
  undoWindow.ms = 30;
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
  undoWindow.ms = 5000;
});

const task = (id: string): AssistantTask => clone(fixtures.tasks.tasks.find((t) => t.id === id)!);

function open(routes: MockRoutes = {}, scope?: 'perso' | 'pro') {
  if (scope) window.localStorage.setItem('lineup.scope', scope);
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/tasks': { body: fixtures.tasks },
    ...routes,
  });
  return { ...renderApp('/tasks'), calls };
}

const section = (name: RegExp) => screen.getByRole('region', { name });
const titles = (region: HTMLElement) => [...region.querySelectorAll('.row__title')].map((node) => node.textContent);
const rowOf = (title: string) =>
  [...document.querySelectorAll('.task-row')].find((node) => node.querySelector('.row__title')?.textContent === title) as HTMLElement;
const toastText = () => document.querySelector('.toast-region')?.textContent ?? '';
const writes = (calls: ReturnType<typeof mockFetch>) => calls.filter((call) => call.method !== 'GET');

async function loaded() {
  await screen.findByRole('region', { name: /Aujourd’hui/ });
}

describe('Tâches de Sam', () => {
  it('lists Aujourd’hui and À venir by next run, with a digest and what it folds', async () => {
    open();
    expect(await screen.findByRole('heading', { level: 1, name: 'Tâches de Sam' })).toBeInTheDocument();
    await loaded();
    expect(titles(section(/Aujourd’hui/))).toEqual(["Commander le gâteau d'anniversaire", 'Bilan du soir']);
    expect(titles(section(/À venir/))).toEqual(['Briefing du matin', 'Colis en attente', 'Météo du jour', 'Veille techno']);

    expect(rowOf("Commander le gâteau d'anniversaire").textContent).toContain(`aujourd’hui18${NBSP}h${NBSP}00`);
    expect(rowOf('Bilan du soir').textContent).toContain(`chaque jour21${NBSP}h${NBSP}30`);
    const briefing = rowOf('Briefing du matin');
    expect(briefing.textContent).toContain(`chaque jour·prochaine${NNBSP}: demain`);
    expect(briefing.textContent).toContain('digest de 2');
    expect(briefing.textContent).toContain(`8${NBSP}h${NBSP}00`);
    const colis = rowOf('Colis en attente');
    expect(colis).toHaveClass('task-row--nested');
    expect(colis.textContent).toContain('dans « Briefing du matin »');
    // Tout mixes both spaces: each row has its marker.
    expect(within(rowOf('Veille techno')).getByText('Pro')).toBeInTheDocument();

    const past = section(/Faites/);
    expect(titles(past)).toEqual([]);
    await userEvent.click(within(past).getByRole('button', { name: /Faites/ }));
    expect(rowOf("Vérifier l'avis d'impôt").textContent).toContain(`terminée 15 nov. 9${NBSP}h${NBSP}02`);
    expect(screen.getByText('Les tâches s’écrivent en les demandant à Sam.')).toBeInTheDocument();
  });

  it('keeps to the scope: Perso leaves the Pro task out', async () => {
    open({}, 'perso');
    expect(await screen.findByRole('heading', { level: 1, name: 'Tâches de Sam Perso' })).toBeInTheDocument();
    await loaded();
    expect(titles(section(/À venir/))).not.toContain('Veille techno');
    expect(document.querySelector('.space-marker')).toBeNull();
  });

  it('passes a repeating task for today', async () => {
    const skipped = { ...task('2026-11-01-journal'), done: '2026-11-26' };
    const { calls } = open({ 'POST /hub/v1/tasks/2026-11-01-journal/skip': { body: { task: skipped } } });
    await loaded();
    await userEvent.click(within(rowOf('Bilan du soir')).getByRole('button', { name: /Bilan du soir/ }));
    expect(rowOf('Bilan du soir')).toHaveTextContent('Résumer la journée.');
    await userEvent.click(screen.getByRole('button', { name: 'Passer aujourd’hui' }));
    await waitFor(() => expect(toastText()).toContain('Passée pour aujourd’hui'));
    expect(writes(calls).map((call) => `${call.method} ${call.path}`)).toEqual(['POST /hub/v1/tasks/2026-11-01-journal/skip']);
    expect(rowOf('Bilan du soir').textContent).toContain('passée aujourd’hui');
    expect(screen.queryByRole('button', { name: 'Passer aujourd’hui' })).toBeNull();
  });

  it('offers no skip on a one-off, and cancels it behind its undo', async () => {
    const canceled = { ...task('2026-11-26-gateau'), state: 'past', closed: '2026-11-26 15:35' };
    const { calls } = open({ 'POST /hub/v1/tasks/2026-11-26-gateau/cancel': { body: { task: canceled } } });
    await loaded();
    const title = "Commander le gâteau d'anniversaire";
    await userEvent.click(within(rowOf(title)).getByRole('button', { name: new RegExp('Commander') }));
    expect(screen.queryByRole('button', { name: 'Passer aujourd’hui' })).toBeNull();
    // The undo window runs on the test's clock: on a slow runner a real one could lapse before the
    // checks below and send the cancel.
    vi.useFakeTimers({ toFake: ['Date', 'setTimeout', 'clearTimeout'], now: NOW });
    fireEvent.click(screen.getByRole('button', { name: 'Annuler la tâche' }));
    expect(toastText()).toContain('Tâche annulée');
    expect(titles(section(/Aujourd’hui/))).not.toContain(title);
    // Nothing is sent before the undo window ends.
    expect(writes(calls)).toEqual([]);
    await act(() => vi.advanceTimersByTimeAsync(undoWindow.ms));
    vi.useRealTimers();
    await waitFor(() =>
      expect(writes(calls).map((call) => `${call.method} ${call.path}`)).toEqual(['POST /hub/v1/tasks/2026-11-26-gateau/cancel']),
    );
  });

  it('takes a cancel back with Annuler', async () => {
    undoWindow.ms = 5000;
    const { calls } = open();
    await loaded();
    const title = "Commander le gâteau d'anniversaire";
    await userEvent.click(within(rowOf(title)).getByRole('button', { name: new RegExp('Commander') }));
    await userEvent.click(screen.getByRole('button', { name: 'Annuler la tâche' }));
    await userEvent.click(within(document.querySelector('.toast-region') as HTMLElement).getByRole('button', { name: 'Annuler' }));
    expect(titles(section(/Aujourd’hui/))).toContain(title);
    expect(writes(calls)).toEqual([]);
  });

  it('moves a task to the other space', async () => {
    const moved = { ...task('2026-11-02-veille'), space: 'perso' as const };
    const { calls } = open({ 'PUT /hub/v1/tasks/2026-11-02-veille/space': { body: { task: moved } } });
    await loaded();
    await userEvent.click(within(rowOf('Veille techno')).getByRole('button', { name: /Veille techno/ }));
    await userEvent.click(screen.getByRole('button', { name: 'Déplacer vers Perso' }));
    await waitFor(() => expect(toastText()).toContain('Tâche déplacée vers Perso'));
    expect(writes(calls)).toEqual([expect.objectContaining({ method: 'PUT', path: '/hub/v1/tasks/2026-11-02-veille/space', body: { space: 'perso' } })]);
  });

  it('passes the focused task with S and cancels it with Suppr', async () => {
    const skipped = { ...task('2026-11-01-journal'), done: '2026-11-26' };
    const { calls } = open({
      'POST /hub/v1/tasks/2026-11-01-journal/skip': { body: { task: skipped } },
      'POST /hub/v1/tasks/2026-11-01-briefing/cancel': { body: { task: { ...task('2026-11-01-briefing'), state: 'past' } } },
    });
    await loaded();
    within(rowOf('Bilan du soir')).getByRole('button', { name: /Bilan du soir/ }).focus();
    await userEvent.keyboard('s');
    await waitFor(() => expect(writes(calls).map((call) => call.path)).toEqual(['/hub/v1/tasks/2026-11-01-journal/skip']));
    within(rowOf('Briefing du matin')).getByRole('button', { name: /Briefing du matin/ }).focus();
    await userEvent.keyboard('{Delete}');
    expect(toastText()).toContain('Tâche annulée');
    await waitFor(() => expect(writes(calls).map((call) => call.path)).toContain('/hub/v1/tasks/2026-11-01-briefing/cancel'));
  });

  it('says when nothing is planned', async () => {
    open({ 'GET /hub/v1/tasks': { body: fixtures.tasksEmpty } });
    expect(await screen.findByText('Aucune tâche prévue.')).toBeInTheDocument();
    expect(document.querySelector('.tasks__empty')?.textContent).toContain(`Demande à Sam de s’en charger${NNBSP}: la tâche s’écrit ici.`);
  });

  it('says it is offline when nothing is in memory', async () => {
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview } });
    vi.mocked(fetch).mockImplementation(async (input) => {
      if (String(input).includes('/tasks')) throw new TypeError('Failed to fetch');
      return new Response(JSON.stringify(fixtures.overview), { status: 200, headers: { 'Content-Type': 'application/json' } });
    });
    renderApp('/tasks');
    expect(await screen.findByText('Hors ligne, et rien en mémoire pour l’instant.')).toBeInTheDocument();
  });
});
