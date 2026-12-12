import { act, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { PendingButton } from './PendingButton';

beforeEach(() => vi.useFakeTimers());
afterEach(() => vi.useRealTimers());

const button = () => screen.getByRole('button');

describe('PendingButton', () => {
  it('looks the same under 100 ms, then disabled, then spins after 1 s, keeping its title in the layout', () => {
    const clicked = vi.fn();
    render(
      <PendingButton pending onClick={clicked}>
        Fusionner
      </PendingButton>,
    );
    expect(button()).not.toBeDisabled();
    act(() => button().click());
    expect(clicked).not.toHaveBeenCalled();

    act(() => vi.advanceTimersByTime(150));
    expect(button()).toBeDisabled();
    expect(button().querySelector('.pending-button__spinner')).toBeNull();

    act(() => vi.advanceTimersByTime(900));
    expect(button().getAttribute('data-phase')).toBe('spinner');
    expect(button().querySelector('.pending-button__spinner')).not.toBeNull();
    expect(button().textContent).toContain('Fusionner');
  });

  it('names its stage past 3 s, and reserves the width of every stage from the start', () => {
    render(
      <PendingButton pending expecting="seconds" stage="Fusion sur GitHub…" stages={['Fusion sur GitHub…']}>
        Fusionner
      </PendingButton>,
    );
    expect(button().querySelectorAll('.pending-button__hidden.pending-button__stage')).toHaveLength(1);
    act(() => vi.advanceTimersByTime(250));
    expect(button().getAttribute('data-phase')).toBe('spinner');
    act(() => vi.advanceTimersByTime(3000));
    expect(button().getAttribute('data-phase')).toBe('stages');
    expect(screen.getAllByText('Fusion sur GitHub…').length).toBeGreaterThan(1);
  });

  it('is a plain button when nothing is pending', () => {
    const clicked = vi.fn();
    render(
      <PendingButton pending={false} onClick={clicked}>
        Approuver
      </PendingButton>,
    );
    act(() => button().click());
    expect(clicked).toHaveBeenCalledOnce();
    expect(button().getAttribute('data-phase')).toBeNull();
  });
});
