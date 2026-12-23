import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { MemoryRouter } from 'react-router';
import { describe, expect, it } from 'vitest';
import type { Overview } from '../../api/overview';
import type { Scope } from '../../api/types';
import { clone, fixtures } from '../../test/fixtures';
import { TodayContent } from './TodayScreen';
import { todaySentence } from './todayModel';

const AFTERNOON = new Date('2026-11-26T14:35:00Z'); // 15:35 in Paris
const MORNING = new Date('2026-11-26T08:30:00Z'); // 09:30 in Paris
const NBSP = ' ';
const NNBSP = ' ';
/** Text with its no-break spaces kept (jest-dom folds them into plain ones). */
function expectText(element: Element | undefined, text: string) {
  expect(element?.textContent ?? '').toContain(text);
}

function show(overview: Overview, scope: Scope = 'all', now = AFTERNOON) {
  return render(
    <MemoryRouter basename="/lineup" initialEntries={['/lineup/today']}>
      <TodayContent overview={overview} scope={scope} now={now} retry={() => undefined} />
    </MemoryRouter>,
  );
}

function sectionTitles(): string[] {
  return screen.getAllByRole('heading', { level: 2 }).map((heading) => heading.textContent ?? '');
}

function section(name: string): HTMLElement {
  return screen.getByRole('region', { name });
}

describe('Aujourd’hui', () => {
  it('opens on the date and the sentence', () => {
    show(fixtures.overview);
    expect(screen.getByText('jeudi 26 novembre')).toBeInTheDocument();
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('13 choses t’attendent.');
  });

  it('shows the sections in the design’s order, each only when it has something', () => {
    show(fixtures.overview);
    // "Depuis hier" is for mornings only.
    expect(sectionTitles()).toEqual(['À traiter', 'En cours', 'Nouveautés', 'Aujourd’hui', 'Reprendre', 'Prêt']);
  });

  it('adds "Depuis hier" before 11:00', () => {
    show(fixtures.overview, 'all', MORNING);
    expect(sectionTitles()).toEqual([
      'À traiter',
      'En cours',
      'Nouveautés',
      'Depuis hier',
      'Aujourd’hui',
      'Reprendre',
      'Prêt',
    ]);
  });

  it('lists five rows to handle, then "Tout voir", which unfolds the rest in place', async () => {
    show(fixtures.overview);
    const attention = section('À traiter');
    expect(within(attention).getAllByRole('link')).toHaveLength(5);
    const seeAll = within(attention).getByRole('button', { name: 'Tout voir (13)' });
    await userEvent.click(seeAll);
    expect(within(attention).getAllByRole('link')).toHaveLength(13);
    expect(within(attention).getByRole('button', { name: 'Afficher moins' })).toBeInTheDocument();
  });

  it('gives each row its reason and leads to the item’s deep link path', () => {
    show(fixtures.overview);
    const attention = section('À traiter');
    const handoff = within(attention).getByRole('link', { name: /Stabiliser le test e2e du paiement/ });
    expect(handoff).toHaveAttribute('href', '/lineup/handoff/2026-11-26-flaky-e2e');
    expect(handoff).toHaveTextContent('En échec');
    const pr = within(attention).getByRole('link', { name: /Paginate the order history/ });
    expect(pr).toHaveAttribute('href', '/lineup/pr/shop-api-77-4dfef293');
    expect(pr).toHaveTextContent('shop-api #77');
    expect(pr).toHaveTextContent('CI à relancer');
    expect(pr).toHaveTextContent('Azure DevOps');
    const unread = within(attention).getByRole('link', { name: /Search the products by reference/ });
    expect(within(unread).getByRole('img', { name: 'non lue' })).toBeInTheDocument();
  });

  it('marks the space of each row in Tout only', () => {
    const { unmount } = show(fixtures.overview);
    expect(within(section('À traiter')).getAllByText('Pro').length).toBeGreaterThan(0);
    unmount();
    show(fixtures.overview, 'pro');
    expect(within(section('À traiter')).queryAllByText('Pro')).toHaveLength(0);
  });

  it('shows running items with the time since they started', () => {
    show(fixtures.overview);
    const running = section('En cours');
    const release = within(running).getByRole('link', { name: /Release/ });
    expect(release).toHaveAttribute('href', '/lineup/run/b_96f8c7ec');
    expect(within(running).getByRole('link', { name: /Mettre à jour les dépendances de test/ })).toHaveAttribute(
      'href',
      '/lineup/handoff/2026-11-26-upgrade-deps',
    );
  });

  it('lists today’s reminders, meals, last workout and Sam’s tasks', () => {
    show(fixtures.overview);
    const today = section('Aujourd’hui');
    const reminder = within(today).getByRole('link', { name: /Sortir les poubelles/ });
    expect(reminder).toHaveAttribute('href', '/lineup/reminder/2026-11-24-sortir-les-poubelles');
    expectText(reminder, `19${NBSP}h${NBSP}30`);
    expect(within(today).getByRole('link', { name: new RegExp(`3 repas · 68${NBSP}g prot`) })).toHaveAttribute(
      'href',
      '/lineup/meals',
    );
    expect(within(today).getByRole('link', { name: 'Photo du repas' })).toHaveAttribute('href', '/lineup/meals?new=photo');
    expect(within(today).getByRole('img', { name: 'Protéines, 68 g, sous la cible de 100 à 125.' })).toBeInTheDocument();
    expect(
      within(today).getByRole('img', { name: `Énergie, 1${NNBSP}200 kcal, sous la cible de 2${NNBSP}300 à 2${NNBSP}500.` }),
    ).toBeInTheDocument();
    expect(within(today).getByRole('link', { name: new RegExp(`Dernière séance${NNBSP}: mardi · Séance A`) })).toHaveAttribute(
      'href',
      '/lineup/sport?day=2026-11-24',
    );
    const cake = within(today).getByRole('link', { name: /Commander le gâteau/ });
    expect(cake).toHaveTextContent('Par Sam');
    expectText(cake, `18${NBSP}h${NBSP}00`);
  });

  it('offers the three latest sessions to resume', () => {
    show(fixtures.overview);
    const links = within(section('Reprendre')).getAllByRole('link');
    expect(links).toHaveLength(3);
    // A session with no title nor prompt reads its repo.
    expect(links[0]).toHaveTextContent('shop-api');
    expect(links[0]).toHaveAttribute('href', '/lineup/session/b7c8d9e0-f1a2-4b3c-8d4e-5f6a7b8c9d0e');
    expect(links[1]).toHaveTextContent('Fix the statement importer dates');
    expectText(links[1], `il y a 1${NBSP}h · mac`);
  });

  it('folds "Prêt" into its summary until opened', async () => {
    show(fixtures.overview);
    const ready = section('Prêt');
    expect(within(ready).queryAllByRole('link')).toHaveLength(0);
    const toggle = within(ready).getByRole('button', { name: /2 PR prêtes à fusionner/ });
    await userEvent.click(toggle);
    expect(within(ready).getAllByRole('link')).toHaveLength(2);
  });

  it('ends on one freshness chip per source', () => {
    show(fixtures.overview);
    const footer = screen.getByRole('contentinfo');
    expectText(footer, `GitHub${NBSP}· il y a 6${NBSP}min`);
    expectText(footer, `Azure DevOps${NBSP}· windows, il y a 2${NBSP}h`);
    expectText(footer, `Rappels et handoffs${NBSP}· il y a 5${NBSP}min`);
  });

  it('keeps Pro to its own rows', () => {
    show(fixtures.overview, 'pro');
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('10 choses t’attendent.');
    const today = screen.queryByRole('region', { name: 'Aujourd’hui' });
    expect(today).toBeNull();
    expect(screen.queryByText(/repas/)).toBeNull();
  });

  it('keeps Perso to its own rows, with no sessions nor Azure DevOps', () => {
    show(fixtures.overview, 'perso');
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('3 choses t’attendent.');
    expect(sectionTitles()).toEqual(['À traiter', 'Aujourd’hui']);
    const footer = screen.getByRole('contentinfo');
    expect(footer).not.toHaveTextContent('GitHub');
  });

  it('says when nothing waits, with the last check and the next reminder', () => {
    const overview = clone(fixtures.overviewEmpty);
    overview.today.reminders_later = [clone(fixtures.overview.today.reminders_later[0]!)];
    const sentence = todaySentence(overview, 'all', new Date('2026-11-26T14:32:00Z'), AFTERNOON);
    expect(sentence.headline).toBe('Rien ne t’attend.');
    expect(sentence.detail).toBe(`Dernière vérification à 15:32. Prochain rappel aujourd’hui à 19${NBSP}h${NBSP}30.`);
  });

  it('renders an empty day as the sentence and the meal line only', () => {
    show(fixtures.overviewEmpty);
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('Rien ne t’attend.');
    expect(sectionTitles()).toEqual(['Aujourd’hui']);
    expect(screen.getByText('Rien de noté aujourd’hui')).toBeInTheDocument();
  });

  it('shows one quiet row for a source that could not be read', () => {
    show(fixtures.overviewDevDown);
    const attention = section('À traiter');
    expect(attention).toHaveTextContent('Pull requests indisponibles');
    expect(attention).toHaveTextContent('PR Azure DevOps indisponibles');
    // Azure DevOps is read by a computer only: no retry for it.
    expect(within(attention).getAllByRole('button', { name: 'Réessayer' })).toHaveLength(1);
  });

  it('warns when a source is stale', () => {
    const overview = clone(fixtures.overview);
    overview.sources.github!.refreshed_at = '2026-11-26T11:00:00Z';
    show(overview);
    expectText(screen.getByRole('status'), `GitHub n’a pas été actualisé depuis 3${NBSP}h.`);
  });
});
