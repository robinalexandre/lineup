import { act, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { devFixtures } from '../features/dev/testFixtures';
import { aboutStore } from '../shared/assistant';
import { fixtures } from '../test/fixtures';
import { mockFetch, renderApp, signIn } from '../test/renderApp';

afterEach(() => {
  vi.unstubAllGlobals();
});

async function openToday() {
  signIn();
  const calls = mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'POST /hub/v1/refresh': {
      status: 202,
      body: { refreshing: ['notes', 'github'], skipped: { ado: 'pc_only' }, pending: [], sources: {} },
    },
  });
  const view = renderApp('/today');
  await screen.findByRole('heading', { level: 1, name: '13 choses t’attendent.' });
  return { ...view, calls };
}

describe('Shell', () => {
  it('lists the places with their "needs you" counts', async () => {
    await openToday();
    const sidebar = screen.getByRole('complementary', { name: 'Barre latérale' });
    const today = within(sidebar).getByRole('link', { name: /Aujourd’hui/ });
    expect(today).toHaveAttribute('aria-current', 'page');
    expect(today).toHaveTextContent('13');
    expect(within(sidebar).getByRole('link', { name: /Pull requests/ })).toHaveTextContent('4');
    expect(within(sidebar).getByRole('link', { name: /Handoffs/ })).toHaveTextContent('3');
    expect(within(sidebar).getAllByRole('link', { name: /Rappels/ })[1]).toHaveTextContent('3');
    expect(within(sidebar).getByText(/À jour/)).toBeInTheDocument();
    expect(within(sidebar).getByText('PC')).toBeInTheDocument();
  });

  it('groups the health entries under Santé, in order, with Pas à pas outside', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['guides', 'meals', 'goals', 'health_profile', 'tasks'] });
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview } });
    renderApp('/today');
    const title = await screen.findByRole('button', { name: 'Santé' });
    const health = within(title.parentElement!);
    expect(title).toHaveAttribute('aria-expanded', 'false');
    await userEvent.click(title);
    expect(health.getAllByRole('link').map((link) => link.textContent)).toEqual([
      'Journal alimentaire',
      'Recettes',
      'Sport',
      'Activité et objectifs',
      'Mon profil',
    ]);
    expect(health.getByRole('link', { name: 'Mon profil' })).toHaveAttribute('href', '/lineup/health/profile');
    const sidebar = screen.getByRole('complementary', { name: 'Barre latérale' });
    expect(within(sidebar).getByRole('link', { name: 'Pas à pas' })).toBeInTheDocument();
    expect(health.queryByRole('link', { name: 'Pas à pas' })).toBeNull();
    await userEvent.click(title);
    expect(health.queryByRole('link', { name: 'Sport' })).toBeNull();
  });

  it('remembers a group the person opened, and opens the one of the place on screen', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['goals', 'meals', 'tasks', 'dreams'] });
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview } });
    const first = renderApp('/today');
    await userEvent.click(await screen.findByRole('button', { name: 'Santé' }));
    first.unmount();
    const second = renderApp('/today');
    expect(await screen.findByRole('button', { name: 'Santé' })).toHaveAttribute('aria-expanded', 'true');
    expect(screen.getByRole('button', { name: 'Sam' })).toHaveAttribute('aria-expanded', 'false');
    second.unmount();
    renderApp('/dreams');
    expect(await screen.findByRole('button', { name: 'Sam' })).toHaveAttribute('aria-expanded', 'true');
    expect(window.localStorage.getItem('lineup.sidebar.assistant')).toBeNull();
  });

  it('keeps the served health entries only, and drops the group without any', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['goals', 'tasks'] });
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview } });
    renderApp('/today');
    const title = await screen.findByRole('button', { name: 'Santé' });
    await userEvent.click(title);
    expect(within(title.parentElement!).getAllByRole('link').map((link) => link.textContent)).toEqual(['Activité et objectifs']);
    act(() => aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['tasks'] }));
    expect(screen.queryByRole('button', { name: 'Santé' })).toBeNull();
    expect(screen.getByRole('button', { name: 'Sam' })).toBeInTheDocument();
  });

  it('switches the scope with the picker and with Ctrl+1 2 3', async () => {
    await openToday();
    await userEvent.click(screen.getByRole('radio', { name: 'Pro' }));
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('10 choses t’attendent.');
    // The hidden space keeps a dot for what waits there.
    expect(screen.getByRole('radio', { name: 'Perso, 3 éléments à traiter' })).toBeInTheDocument();
    await userEvent.keyboard('{Control>}3{/Control}');
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('3 choses t’attendent.');
    await userEvent.keyboard('{Control>}1{/Control}');
    expect(screen.getByRole('heading', { level: 1 })).toHaveTextContent('13 choses t’attendent.');
  });

  it('leaves a space the hub serves nothing of out of the picker, as out of the sidebar', async () => {
    window.localStorage.setItem('lineup.scope', 'pro');
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['chat', 'guides', 'meals'] });
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview } });
    renderApp('/today');
    const picker = await screen.findByRole('radiogroup', { name: /./ });
    expect(within(picker).getAllByRole('radio').map((radio) => radio.textContent)).toEqual(['Tout', 'Perso']);
    // "Pro", remembered from before, falls back on Tout: no choice is left unchecked.
    await waitFor(() => expect(within(picker).getByRole('radio', { name: 'Tout' })).toHaveAttribute('aria-checked', 'true'));
    expect(window.localStorage.getItem('lineup.scope')).toBe('all');
    const sidebar = screen.getByRole('complementary', { name: 'Barre latérale' });
    expect(within(sidebar).queryByRole('button', { name: 'Pro' })).toBeNull();
    expect(within(sidebar).getByRole('button', { name: 'Perso' })).toBeInTheDocument();
    within(picker).getByRole('radio', { name: 'Tout' }).focus();
    await userEvent.keyboard('{ArrowRight}');
    expect(within(picker).getByRole('radio', { name: 'Perso' })).toHaveAttribute('aria-checked', 'true');
    await userEvent.keyboard('{ArrowRight}');
    expect(within(picker).getByRole('radio', { name: 'Tout' })).toHaveAttribute('aria-checked', 'true');
  });

  it('moves between rows with J and K', async () => {
    await openToday();
    await userEvent.keyboard('j');
    expect(document.activeElement).toHaveAttribute('href', '/lineup/handoff/2026-11-26-flaky-e2e');
    await userEvent.keyboard('j');
    expect(document.activeElement).toHaveAttribute('href', '/lineup/handoff/2026-11-26-fix-the-importer');
    await userEvent.keyboard('k');
    expect(document.activeElement).toHaveAttribute('href', '/lineup/handoff/2026-11-26-flaky-e2e');
  });

  it('opens the palette with Ctrl+K and goes to a place', async () => {
    const { router } = await openToday();
    await userEvent.keyboard('{Control>}k{/Control}');
    const palette = screen.getByRole('dialog', { name: 'Palette de commandes' });
    await userEvent.type(within(palette).getByRole('textbox'), 'tache');
    await userEvent.keyboard('{Enter}');
    expect(await screen.findByRole('heading', { level: 1, name: 'Tâches de Sam' })).toBeInTheDocument();
    expect(router.state.location.pathname).toBe('/lineup/tasks');
  });

  it('refreshes the sources and says Azure DevOps follows from a computer', async () => {
    const { calls } = await openToday();
    await userEvent.click(screen.getByRole('button', { name: 'Actualiser' }));
    expect(await screen.findByText('Actualisé. Azure DevOps se met à jour depuis l’ordinateur qui y a accès.')).toBeInTheDocument();
    const refresh = calls.find((call) => call.path === '/hub/v1/refresh')!;
    expect(refresh.method).toBe('POST');
    await waitFor(() => expect(calls.filter((call) => call.path.startsWith('/hub/v1/overview')).length).toBe(2));
  });

  it('opens a deep link on its feature page', async () => {
    signIn();
    mockFetch({ 'GET /hub/v1/overview': { body: fixtures.overview }, 'GET /hub/v1/dev': { body: devFixtures.dev } });
    renderApp('/pr/widgets-412-117f2240');
    expect(await screen.findByRole('heading', { level: 1, name: 'Pull requests' })).toBeInTheDocument();
    expect(
      await screen.findByRole('heading', { level: 1, name: 'fix(importer): read the statement dates in Europe/Paris' }),
    ).toBeInTheDocument();
  });
});
