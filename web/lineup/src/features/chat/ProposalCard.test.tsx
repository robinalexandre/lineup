import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it, vi } from 'vitest';
import type { CardItem } from '../../api/chat';
import { ProposalCard } from './ProposalCard';
import { item } from './testing';

const EXACT = `Lancer le job « Cartes » sur sam/shelf : ${'Replier les longues lignes de la carte. '.repeat(20)}Puis supprimer old.pdf.`;
const SHORT = 'Lancer le job « Cartes » sur sam/shelf : Replier les longues lignes… (supprimer, old.pdf)';

const long = (read: CardItem['read'] = 'others', overrides: Partial<CardItem> = {}): CardItem => ({
  ...item(1, read),
  summary: EXACT,
  short: SHORT,
  ...overrides,
});

function show(items: CardItem[]) {
  const onDecide = vi.fn(() => Promise.resolve());
  render(<ProposalCard items={items} onDecide={onDecide} />);
  return onDecide;
}

describe('The lines of the card', () => {
  it('shows the short line, and the exact one only once unfolded, without ticking anything', async () => {
    show([long()]);
    const box = screen.getByRole('checkbox', { name: new RegExp('supprimer, old.pdf') });
    const ticked = (box as HTMLInputElement).checked;
    expect(screen.getByText(SHORT)).toBeVisible();
    expect(screen.getByText(EXACT)).not.toBeVisible();
    const unfold = screen.getByRole('button', { name: /^Voir le détail/ });
    expect(unfold).toHaveAttribute('aria-expanded', 'false');
    await userEvent.click(unfold);
    expect(screen.getByText(EXACT)).toBeVisible();
    expect((box as HTMLInputElement).checked).toBe(ticked);
    await userEvent.click(screen.getByRole('button', { name: /^Masquer le détail/ }));
    expect(screen.getByText(EXACT)).not.toBeVisible();
  });

  it('opens the exact line by itself after a hostile read', () => {
    show([long('hostile')]);
    expect(screen.getByText(EXACT)).toBeVisible();
    expect(screen.getByRole('button', { name: /^Masquer le détail/ })).toHaveAttribute('aria-expanded', 'true');
  });

  it('approves by number and rev, folded or not', async () => {
    const onDecide = show([long()]);
    await userEvent.click(screen.getByRole('button', { name: 'Tout accepter' }));
    expect(onDecide).toHaveBeenCalledWith('approve', [{ number: 1, rev: item(1, 'none').rev }]);
  });

  it('keeps the short line and its detail once done', () => {
    show([long('others', { status: 'done' })]);
    const row = screen.getByRole('listitem');
    expect(within(row).getByText(SHORT)).toBeVisible();
    expect(within(row).getByText('Fait')).toBeVisible();
    expect(within(row).getByRole('button', { name: /^Voir le détail/ })).toBeInTheDocument();
  });

  it('shows the exact line alone from an older hub, or when it is short already', () => {
    const odd = { ...item(3, 'others'), short: 7 } as unknown as CardItem;
    show([{ ...item(1, 'others'), summary: EXACT }, { ...item(2, 'others'), short: 'Action 2' }, odd]);
    expect(screen.getByText(EXACT)).toBeVisible();
    expect(screen.getByText('Action 2')).toBeVisible();
    expect(screen.getByText('Action 3')).toBeVisible();
    expect(screen.queryByRole('button', { name: /détail/ })).toBeNull();
  });
});
