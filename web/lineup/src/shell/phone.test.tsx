import { screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { aboutStore } from '../shared/assistant';
import { fixtures } from '../test/fixtures';
import { mockFetch, renderApp, signIn } from '../test/renderApp';
import { shellCopy } from './copy';
import { ALL_PLACES } from './places';

function setWidth(phone: boolean) {
  vi.spyOn(window, 'matchMedia').mockImplementation(
    (query: string) =>
      ({
        matches: phone && query === '(max-width: 760px)',
        media: query,
        addEventListener: () => undefined,
        removeEventListener: () => undefined,
      }) as unknown as MediaQueryList,
  );
}

function open(path: string) {
  signIn();
  mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
    'GET /hub/v1/reminders': { body: fixtures.reminders },
  });
  return renderApp(path);
}

const tabs = () => screen.getByRole('navigation', { name: 'Navigation' });

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('the phone', () => {
  beforeEach(() => setWidth(true));

  it('has its tabs in sight instead of a sidebar', async () => {
    open('/today');
    await screen.findByRole('heading', { level: 1, name: '13 choses t’attendent.' });
    expect(screen.queryByRole('complementary')).toBeNull();
    const today = within(tabs()).getByRole('link', { name: /Aujourd’hui/ });
    expect(today).toHaveAttribute('aria-current', 'page');
    expect(today).toHaveTextContent('13');
    expect(within(tabs()).getAllByRole('link')).toHaveLength(5);
  });

  it('lists the places of a space with what each is for, and leads back to it', async () => {
    const { router } = open('/space/perso');
    const list = await screen.findByRole('region', { name: 'Perso' });
    const row = await within(list).findByRole('link', { name: /Rappels/ });
    expect(row).toHaveTextContent(shellCopy.about.persoReminders);
    expect(within(list).getByRole('link', { name: /Portrait/ })).toBeInTheDocument();
    await userEvent.click(row);
    expect(within(tabs()).getByRole('link', { name: 'Perso' })).toHaveAttribute('aria-current', 'page');
    await userEvent.click(screen.getByRole('link', { name: 'Retour à Perso' }));
    expect(router.state.location.pathname).toBe('/lineup/space/perso');
  });

  it('leads Settings back where it was opened from, and Help back to Settings, without the gear', async () => {
    const { router } = open('/today');
    await userEvent.click(await screen.findByRole('link', { name: shellCopy.settings }));
    expect(screen.queryByRole('link', { name: shellCopy.settings })).toBeNull();
    await userEvent.click(screen.getByRole('link', { name: /^Aide/ }));
    await userEvent.click(screen.getByRole('link', { name: 'Retour à Réglages' }));
    expect(router.state.location.pathname).toBe('/lineup/settings');
    await userEvent.click(screen.getByRole('link', { name: 'Retour' }));
    expect(router.state.location.pathname).toBe('/lineup/today');
  });

  it('creates a reminder from the floating button of its list', async () => {
    open('/reminder?space=perso');
    const add = await screen.findByRole('button', { name: 'Nouveau rappel' });
    expect(add).toHaveClass('fab');
    await waitFor(() => expect(add).toBeEnabled());
    await userEvent.click(add);
    expect(await screen.findByRole('dialog')).toBeInTheDocument();
  });

  it('adds through a round button over Today, not through the top bar', async () => {
    open('/today');
    const add = await screen.findByRole('button', { name: 'Nouveau' });
    expect(add.closest('.compose-float')).not.toBeNull();
  });

  it('leaves out the tab of a space the hub serves nothing of', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr'], features: ['guides', 'meals'] });
    open('/today');
    await screen.findByRole('heading', { level: 1 });
    expect(within(tabs()).queryByRole('link', { name: 'Pro' })).toBeNull();
    expect(within(tabs()).getByRole('link', { name: 'Perso' })).toBeInTheDocument();
  });
});

describe('Nouveau', () => {
  beforeEach(() => setWidth(false));

  it('opens the form of what it names once, from any screen', async () => {
    const { router } = open('/today');
    await screen.findByRole('heading', { level: 1, name: '13 choses t’attendent.' });
    await userEvent.click(screen.getByRole('button', { name: 'Nouveau' }));
    await userEvent.click(screen.getByRole('menuitem', { name: 'Rappel' }));
    expect(await screen.findByRole('dialog')).toBeInTheDocument();
    await waitFor(() => expect(router.state.location.search).toBe('?space=perso'));
  });
});

describe('the New menu', () => {
  beforeEach(() => setWidth(false));

  it('puts what the current place creates first, and is the only way to add there', async () => {
    open('/handoff');
    await userEvent.click(await screen.findByRole('button', { name: 'Nouveau' }));
    expect(screen.getAllByRole('menuitem')[0]).toHaveTextContent('Handoff vers un ordinateur');
    expect(screen.queryByRole('button', { name: 'Nouveau handoff' })).toBeNull();
  });
});

describe('the New menu in a space', () => {
  beforeEach(() => setWidth(false));

  it('offers only the entries of that space', async () => {
    open('/handoff');
    await userEvent.click(await screen.findByRole('button', { name: 'Nouveau' }));
    expect(screen.getByRole('menuitem', { name: 'Rappel' })).toBeInTheDocument();
    expect(screen.queryByRole('menuitem', { name: /Repas|Minuteur/ })).toBeNull();
  });
});

describe('the sidebar', () => {
  beforeEach(() => setWidth(false));

  it('tells its two Reminders entries apart to a screen reader', async () => {
    open('/today');
    const sidebar = await screen.findByRole('complementary');
    expect(within(sidebar).getByRole('link', { name: /^Rappels, Pro/ })).toHaveTextContent(/^Rappels/);
    expect(within(sidebar).getByRole('link', { name: /^Rappels, Perso/ })).toBeInTheDocument();
  });

  it('names the assistant once and offers the keyboard shortcuts', async () => {
    open('/today');
    const sidebar = await screen.findByRole('complementary');
    expect(within(sidebar).getAllByRole('link', { name: 'Sam' })).toHaveLength(1);
    await userEvent.click(within(sidebar).getByRole('button', { name: 'Raccourcis clavier' }));
    expect(screen.getByRole('dialog', { name: 'Raccourcis clavier' })).toBeInTheDocument();
  });
});

describe('a detail pane with nothing open', () => {
  it('says what the place is for and how to fill it', async () => {
    setWidth(false);
    open('/reminder?space=pro');
    expect(await screen.findByText('Choisis un élément dans la liste pour l’ouvrir ici.')).toBeInTheDocument();
    expect(screen.getAllByText(shellCopy.about.proReminders).length).toBeGreaterThan(0);
    expect(screen.getByText(`${shellCopy.introKeys} ${shellCopy.introNew}`)).toBeInTheDocument();
  });
});

it('gives every place a purpose', () => {
  for (const place of ALL_PLACES) expect(place.about, place.id).not.toBe('');
});
