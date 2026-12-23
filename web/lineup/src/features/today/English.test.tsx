import { render, screen, waitFor, within } from '@testing-library/react';
import { MemoryRouter } from 'react-router';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Overview } from '../../api/overview';
import type { Scope } from '../../api/types';
import { dataStrings, frenchLeft, inEnglish } from '../../test/english';
import { clone, fixtures } from '../../test/fixtures';
import { mockFetch, renderApp, signIn, type MockRoutes } from '../../test/renderApp';
import { todaySentence } from './todayModel';
import { TodayContent } from './TodayScreen';

const AFTERNOON = new Date('2026-11-26T14:35:00Z');
const LUNCH = new Date('2026-11-26T11:00:00Z');
const STALE_NOW = new Date('2026-11-29T14:35:00Z');

beforeEach(() => inEnglish());

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function show(overview: Overview, scope: Scope, now = AFTERNOON) {
  render(
    <MemoryRouter basename="/lineup" initialEntries={['/lineup/today']}>
      <TodayContent overview={overview} scope={scope} now={now} retry={() => undefined} />
    </MemoryRouter>,
  );
  return document.querySelector('.today')!;
}

function openApp(scope: Scope, routes: MockRoutes = {}) {
  window.localStorage.setItem('lineup.scope', scope);
  signIn();
  mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/guides': { body: fixtures.guides },
    'GET /hub/v1/guides/programme-haut-du-corps': { body: fixtures.guideWorkout },
    'GET /hub/v1/meals': { body: fixtures.meals },
    ...routes,
  });
  return renderApp('/today');
}

const overviewData = dataStrings(fixtures.overview);

describe('Today in English', () => {
  it('shows Pro with its rows', () => {
    const root = show(fixtures.overview, 'pro');
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('10 things are waiting for you.');
    expect(screen.getByRole('region', { name: 'To handle' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: /PRs? ready to merge/ })).toBeInTheDocument();
    expect(frenchLeft(root, overviewData)).toEqual([]);
  });

  it('shows Perso with its rows, meals and last workout', () => {
    const root = show(fixtures.overview, 'perso');
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('3 things are waiting for you.');
    const today = screen.getByRole('region', { name: 'Today' });
    expect(within(today).getByRole('link', { name: 'Meal photo' })).toBeInTheDocument();
    expect(today).toHaveTextContent('Last session: Tuesday');
    expect(frenchLeft(root, overviewData)).toEqual([]);
  });

  it('shows every section in Tout, in the morning', () => {
    const root = show(fixtures.overview, 'all', new Date('2026-11-26T08:30:00Z'));
    expect(screen.getByRole('region', { name: 'Since yesterday' })).toBeInTheDocument();
    expect(screen.getByRole('region', { name: 'Resume' })).toBeInTheDocument();
    expect(frenchLeft(root, overviewData)).toEqual([]);
  });

  it('shows an empty day', () => {
    const root = show(fixtures.overviewEmpty, 'all');
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('Nothing is waiting for you.');
    expect(screen.getByText('Nothing logged today')).toBeInTheDocument();
    expect(frenchLeft(root, dataStrings(fixtures.overviewEmpty))).toEqual([]);
  });

  it('says when nothing waits, with the last check and the next reminder', () => {
    const overview = clone(fixtures.overviewEmpty);
    overview.today.reminders_later = [clone(fixtures.overview.today.reminders_later[0]!)];
    const sentence = todaySentence(overview, 'all', new Date('2026-11-26T14:32:00Z'), AFTERNOON);
    expect(sentence.headline).toBe('Nothing is waiting for you.');
    expect(sentence.detail).toMatch(/^Last checked at .+\. Next reminder today at .+\.$/);
  });

  it('warns when the sources are stale', () => {
    const root = show(fixtures.overviewStale, 'all', STALE_NOW);
    expect(screen.getByRole('status')).toHaveTextContent('Data behind:');
    expect(frenchLeft(root, dataStrings(fixtures.overviewStale))).toEqual([]);
  });

  it('says which source could not be read', () => {
    const root = show(fixtures.overviewDevDown, 'all');
    expect(screen.getByRole('region', { name: 'To handle' })).toHaveTextContent('Pull requests unavailable');
    expect(frenchLeft(root, dataStrings(fixtures.overviewDevDown))).toEqual([]);
  });
});

describe('the Perso hero in English', () => {
  const data = dataStrings(fixtures.overview, fixtures.guides, fixtures.guideWorkout, fixtures.meals, fixtures.mealsEmpty);

  function at(date: Date) {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(date);
  }

  it('offers the next session', async () => {
    at(AFTERNOON);
    openApp('perso');
    const card = await screen.findByRole('region', { name: 'Featured in Personal' });
    await waitFor(() => expect(card).toHaveTextContent('Next session'));
    expect(within(card).getByRole('link', { name: /Start/ })).toBeInTheDocument();
    expect(frenchLeft(document.querySelector('.today')!, data)).toEqual([]);
  });

  it('asks for the meal of the window', async () => {
    at(LUNCH);
    openApp('perso', { 'GET /hub/v1/meals': { body: { ...fixtures.mealsEmpty, date: '2026-11-26' } } });
    const card = await screen.findByRole('region', { name: 'Featured in Personal' });
    await waitFor(() => expect(card).toHaveTextContent('Lunch?'));
    expect(within(card).getByRole('link', { name: 'Log a meal' })).toBeInTheDocument();
    expect(frenchLeft(document.querySelector('.today')!, data)).toEqual([]);
  });
});
