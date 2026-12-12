import { describe, expect, it } from 'vitest';
import { feedbackPhase, nextPhaseChange } from './feedbackTiming';

describe('feedbackPhase', () => {
  it('shows nothing, then a disabled look, a spinner after 1 s and stages after 3 s', () => {
    expect(feedbackPhase(0)).toBe('idle');
    expect(feedbackPhase(99)).toBe('idle');
    expect(feedbackPhase(100)).toBe('disabled');
    expect(feedbackPhase(999)).toBe('disabled');
    expect(feedbackPhase(1000)).toBe('spinner');
    expect(feedbackPhase(3000)).toBe('stages');
  });

  it('shows the spinner after ~200 ms for an action known to take seconds', () => {
    expect(feedbackPhase(150, 'seconds')).toBe('disabled');
    expect(feedbackPhase(200, 'seconds')).toBe('spinner');
    expect(feedbackPhase(200, 'long')).toBe('stages');
  });

  it('gives the next mark, and none past the last', () => {
    expect(nextPhaseChange(0)).toBe(100);
    expect(nextPhaseChange(100)).toBe(1000);
    expect(nextPhaseChange(1000)).toBe(3000);
    expect(nextPhaseChange(3000)).toBeNull();
    expect(nextPhaseChange(200, 'long')).toBeNull();
  });
});
