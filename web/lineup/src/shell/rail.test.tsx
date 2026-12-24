import { screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { mockFetch, renderApp, signIn } from '../test/renderApp';

/** A window between 761 and 1000 px, or a phone. */
function width(px: number) {
  vi.spyOn(window, 'matchMedia').mockImplementation(
    (query: string) =>
      ({
        matches: px <= Number(/max-width: (\d+)px/.exec(query)?.[1] ?? 0),
        media: query,
        addEventListener() {},
        removeEventListener() {},
      }) as unknown as MediaQueryList,
  );
}

beforeEach(() => {
  signIn();
  mockFetch({});
});
afterEach(() => vi.restoreAllMocks());

const sidebar = () => screen.getByRole('complementary', { name: 'Barre latérale' });
const expand = () => within(sidebar()).getByRole('button', { name: 'Déplier la barre latérale' });

describe('Icon rail', () => {
  it('opens the whole sidebar, and closes it with Escape, a click outside or a place', async () => {
    width(900);
    renderApp('/help');
    await screen.findByRole('heading', { level: 1 });
    expect(expand()).toHaveAttribute('aria-expanded', 'false');

    await userEvent.click(expand());
    expect(expand()).toHaveAttribute('aria-expanded', 'true');
    await userEvent.keyboard('{Escape}');
    expect(expand()).toHaveAttribute('aria-expanded', 'false');
    expect(expand()).toHaveFocus();

    await userEvent.click(expand());
    await userEvent.click(screen.getByTestId('sidebar-scrim'));
    expect(expand()).toHaveAttribute('aria-expanded', 'false');

    await userEvent.click(expand());
    await userEvent.click(within(sidebar()).getByRole('link', { name: 'Aide' }));
    expect(expand()).toHaveAttribute('aria-expanded', 'false');
  });

  it('has no expand button on a wide window', async () => {
    width(1280);
    renderApp('/help');
    await screen.findByRole('heading', { level: 1 });
    expect(within(sidebar()).queryByRole('button', { name: 'Déplier la barre latérale' })).toBeNull();
  });
});

describe('Skip link', () => {
  it('comes first and moves the focus to the content', async () => {
    width(1280);
    renderApp('/help');
    await screen.findByRole('heading', { level: 1 });
    await userEvent.tab();
    const skip = screen.getByRole('link', { name: 'Aller au contenu' });
    expect(skip).toHaveFocus();
    await userEvent.keyboard('{Enter}');
    expect(document.getElementById('content')).toHaveFocus();
  });
});

describe('A phone’s open item', () => {
  it('has one title bar with Back', async () => {
    width(390);
    renderApp('/handoff/unknown');
    const back = await screen.findByRole('link', { name: 'Handoffs' }, { timeout: 3000 });
    expect(back.closest('.detail-bar')).not.toBeNull();
    expect(document.querySelectorAll('.list-detail__back')).toHaveLength(0);
  });
});
