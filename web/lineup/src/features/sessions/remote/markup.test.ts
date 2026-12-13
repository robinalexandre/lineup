import { describe, expect, it } from 'vitest';
import {
  cleanNote,
  encodeAttempts,
  fitsHub,
  flattenSize,
  markFromDrag,
  MAX_NOTE_CHARS,
  notesText,
  strokeWidth,
  withNotes,
  type Mark,
} from './markup';

const pin = (note: string): Mark => ({ kind: 'pin', from: { x: 0.1, y: 0.1 }, to: { x: 0.1, y: 0.1 }, note });

describe('notesText', () => {
  it('numbers the notes like the pins and quotes them as the user’s own words', () => {
    expect(notesText([[pin('Button is cut off'), pin('')]])).toBe(
      'Notes on the marked-up image (in my own words):\n1. "Button is cut off"\n2. (no note)',
    );
  });

  it('says nothing when no image has a mark', () => {
    expect(notesText([[], []])).toBe('');
    expect(notesText([])).toBe('');
  });

  it('names the image when there are several, skipping the unmarked ones', () => {
    expect(notesText([[], [pin('here')]])).toBe('Notes on marked-up image 2 (in my own words):\n1. "here"');
  });

  it('keeps a note on one line and its quotes from ending the quotation', () => {
    expect(notesText([[pin('say "hi"\n  now')]])).toContain('1. "say ”hi” now"');
  });

  it('cuts a long note', () => {
    expect(cleanNote('x'.repeat(MAX_NOTE_CHARS + 50))).toHaveLength(MAX_NOTE_CHARS);
  });

  it('goes under the typed text', () => {
    expect(withNotes('Fix this', 'Notes')).toBe('Fix this\n\nNotes');
    expect(withNotes('Fix this', '')).toBe('Fix this');
  });
});

describe('markFromDrag', () => {
  it('makes a pin from a tap', () => {
    expect(markFromDrag('pin', { x: 0.5, y: 0.5 }, { x: 0.9, y: 0.9 })).toEqual({
      kind: 'pin',
      from: { x: 0.5, y: 0.5 },
      to: { x: 0.5, y: 0.5 },
      note: '',
    });
  });

  it('drops a box or an arrow that is only a tap', () => {
    expect(markFromDrag('box', { x: 0.5, y: 0.5 }, { x: 0.505, y: 0.505 })).toBeNull();
    expect(markFromDrag('arrow', { x: 0.2, y: 0.2 }, { x: 0.6, y: 0.4 })?.to).toEqual({ x: 0.6, y: 0.4 });
  });

  it('keeps the points inside the image', () => {
    expect(markFromDrag('box', { x: -1, y: 0.2 }, { x: 2, y: 0.8 })).toMatchObject({ from: { x: 0, y: 0.2 }, to: { x: 1, y: 0.8 } });
  });
});

describe('sizes', () => {
  it('scales the long side down and never up', () => {
    expect(flattenSize(4000, 2000, 2048)).toEqual({ width: 2048, height: 1024 });
    expect(flattenSize(1000, 3000, 1500)).toEqual({ width: 500, height: 1500 });
    expect(flattenSize(800, 600, 2048)).toEqual({ width: 800, height: 600 });
  });

  it('keeps marks readable at any size', () => {
    expect(strokeWidth({ width: 300, height: 200 })).toBe(3);
    expect(strokeWidth({ width: 1800, height: 900 })).toBe(10);
  });

  it('tries PNG then JPEG, large then small, without repeating itself', () => {
    const big = encodeAttempts(4000, 3000);
    expect(big.map((a) => `${a.type}:${a.width}`)).toEqual([
      'image/png:2048',
      'image/jpeg:2048',
      'image/png:1600',
      'image/jpeg:1600',
      'image/png:1200',
      'image/jpeg:1200',
    ]);
    expect(encodeAttempts(900, 600).map((a) => a.type)).toEqual(['image/png', 'image/jpeg']);
  });

  it('takes what the hub takes', () => {
    expect(fitsHub(3_750_000)).toBe(true);
    expect(fitsHub(3_750_001)).toBe(false);
    expect(fitsHub(0)).toBe(false);
  });
});
