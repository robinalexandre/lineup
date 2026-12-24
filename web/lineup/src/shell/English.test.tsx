import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { aboutStore } from '../shared/assistant';
import { browserLanguage, language, languageChoice, locale } from '../shared/i18n';
import { dataStrings, frenchLeft, inEnglish } from '../test/english';
import { fixtures } from '../test/fixtures';
import { mockFetch, renderApp, signIn } from '../test/renderApp';

afterEach(() => {
  vi.unstubAllGlobals();
});

function openToday() {
  signIn();
  mockFetch({
    'GET /hub/v1/overview': { body: fixtures.overview },
  });
  return renderApp('/today');
}

beforeEach(() => {
  window.localStorage.setItem('lineup.sidebar.assistant', 'open');
  window.localStorage.setItem('lineup.sidebar.health', 'open');
});

describe('Shell in English', () => {
  it('names the places, the toolbar and the palette in English', async () => {
    inEnglish();
    openToday();
    const sidebar = await screen.findByRole('complementary', { name: 'Sidebar' });
    expect(within(sidebar).getByRole('link', { name: /Today/ })).toBeInTheDocument();
    expect(within(sidebar).getByRole('link', { name: /Sam’s tasks/ })).toBeInTheDocument();
    expect(within(sidebar).getByRole('link', { name: /Food journal/ })).toBeInTheDocument();
    expect(frenchLeft(sidebar, dataStrings(fixtures.overview))).toEqual([]);
    const toolbar = document.querySelector('.toolbar')!;
    expect(frenchLeft(toolbar, dataStrings(fixtures.overview))).toEqual([]);

    await userEvent.keyboard('{Control>}k{/Control}');
    const palette = await screen.findByRole('dialog', { name: 'Command palette' });
    expect(frenchLeft(palette, dataStrings(fixtures.overview))).toEqual([]);
    expect(document.documentElement.lang).toBe('en');
  });

  it('follows the hub, then the device’s choice', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['en', 'fr'] });
    expect(language()).toBe('en');
    aboutStore.set({ assistant_name: 'Sam', languages: ['fr', 'en'] });
    expect(language()).toBe('fr');
    languageChoice.set('en');
    expect(language()).toBe('en');
    expect(locale().startsWith('en')).toBe(true);
    languageChoice.set(null);
    aboutStore.set({ assistant_name: 'Sam', languages: [] });
    expect(language()).toBe(browserLanguage());
  });

  it('draws the app again when the language changes', async () => {
    openToday();
    const sidebar = await screen.findByRole('complementary', { name: 'Barre latérale' });
    expect(within(sidebar).getByRole('link', { name: /Tâches de Sam/ })).toBeInTheDocument();
    languageChoice.set('en');
    expect(await screen.findByRole('complementary', { name: 'Sidebar' })).toBeInTheDocument();
    expect(document.documentElement.lang).toBe('en');
  });
});
