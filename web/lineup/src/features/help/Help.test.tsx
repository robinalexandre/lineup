import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { aboutStore } from '../../shared/assistant';
import { languageChoice, type Language } from '../../shared/i18n';
import { frenchLeft } from '../../test/english';
import { mockFetch, renderApp, signIn } from '../../test/renderApp';

afterEach(() => {
  languageChoice.set(null);
});

async function open(language: Language) {
  languageChoice.set(language);
  signIn();
  mockFetch({});
  renderApp('/help');
  await screen.findByRole('heading', { level: 1 });
  return document.getElementById('content')!;
}

describe('Help', () => {
  it.each([
    ['fr', 'Aide', 'Connecter un ordinateur', 'Documentation complète'],
    ['en', 'Help', 'Connect a computer', 'Full documentation'],
    ['es', 'Ayuda', 'Conectar un ordenador', 'Documentación completa'],
    ['zh', '帮助', '连接电脑', '完整文档'],
  ] as const)('explains Lineup in %s', async (language, title, connect, docs) => {
    const main = await open(language);
    expect(within(main).getByRole('heading', { level: 1, name: title })).toBeInTheDocument();
    const terms = within(main).getAllByRole('term');
    expect(terms).toHaveLength(9);
    for (const term of terms) expect(within(term).getByRole('link')).toHaveAttribute('href', expect.stringContaining('/lineup/'));
    expect(within(main).getByRole('link', { name: connect })).toHaveAttribute('href', expect.stringContaining('/settings/devices'));
    const link = within(main).getByRole('link', { name: docs });
    expect(link).toHaveAttribute('href', 'https://lineup-agent.tech/docs/');
    expect(link).toHaveAttribute('target', '_blank');
    expect(link).toHaveAttribute('rel', expect.stringContaining('noopener'));
    if (language === 'en') expect(frenchLeft(main)).toEqual([]);
  });

  it('keeps the five words when the hub serves none of the other screens', async () => {
    aboutStore.set({ assistant_name: 'Sam', languages: ['en'], features: [] });
    const main = await open('en');
    expect(within(main).getAllByRole('term')).toHaveLength(5);
  });

  it('opens the shortcuts, and leaves them out on a phone', async () => {
    await userEvent.click(within(await open('en')).getByRole('button', { name: 'Keyboard shortcuts' }));
    expect(screen.getByRole('dialog', { name: 'Keyboard shortcuts' })).toBeInTheDocument();
  });

  it('has no shortcuts button on a phone', async () => {
    vi.spyOn(window, 'matchMedia').mockImplementation(
      (query: string) => ({ matches: true, media: query, addEventListener() {}, removeEventListener() {} }) as unknown as MediaQueryList,
    );
    const main = await open('en');
    expect(within(main).queryByRole('button', { name: 'Keyboard shortcuts' })).toBeNull();
    vi.mocked(window.matchMedia).mockRestore();
  });
});
