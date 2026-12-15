import { afterEach, describe, expect, it } from 'vitest';
import { normalize, score, tokens } from '../features/search/engine';
import { keyLabel, matchShortcut, RESERVED, runSessionShortcut, sameKey, SHORTCUTS, stepSession } from './sessionKeys';

const press = (code: string, mods: Partial<Record<'metaKey' | 'ctrlKey' | 'altKey' | 'shiftKey', boolean>> = {}) => ({
  code,
  metaKey: false,
  ctrlKey: false,
  altKey: false,
  shiftKey: false,
  ...mods,
});

describe('Shortcut map', () => {
  it('gives every shortcut its own key', () => {
    for (const [i, a] of SHORTCUTS.entries()) {
      for (const b of SHORTCUTS.slice(i + 1)) expect(sameKey(a, b), `${a.id} / ${b.id}`).toBe(false);
    }
  });

  it('keeps off the keys the app already uses', () => {
    for (const shortcut of SHORTCUTS) {
      for (const taken of RESERVED) expect(sameKey(shortcut, taken), shortcut.id).toBe(false);
    }
  });

  it('matches by key code with Ctrl or ⌘, and only with the exact modifiers', () => {
    expect(matchShortcut(press('KeyK', { ctrlKey: true }))?.id).toBe('palette');
    expect(matchShortcut(press('KeyK', { metaKey: true }))?.id).toBe('palette');
    expect(matchShortcut(press('KeyY', { metaKey: true, altKey: true }))?.id).toBe('approve');
    expect(matchShortcut(press('KeyN', { ctrlKey: true, altKey: true }))?.id).toBe('deny');
    expect(matchShortcut(press('Enter', { ctrlKey: true, shiftKey: true }))?.id).toBe('sendNow');
    expect(matchShortcut(press('Enter', { ctrlKey: true }))).toBeNull();
    expect(matchShortcut(press('KeyY'))).toBeNull();
  });

  it('labels the keys for each keyboard', () => {
    const next = SHORTCUTS.find((s) => s.id === 'next')!;
    expect(keyLabel(next, true)).toBe('⌥⌘↓');
    expect(keyLabel(next, false)).toBe('Ctrl Alt ↓');
  });
});

describe('stepSession', () => {
  const ids = ['a', 'b', 'c'];
  it('moves one session and stops at the ends', () => {
    expect(stepSession(ids, 'a', 1)).toBe('b');
    expect(stepSession(ids, 'c', 1)).toBe('c');
    expect(stepSession(ids, 'a', -1)).toBe('a');
    expect(stepSession(ids, 'c', -1)).toBe('b');
  });
  it('starts at the first, or the last, when none is open', () => {
    expect(stepSession(ids, null, 1)).toBe('a');
    expect(stepSession(ids, 'zzz', -1)).toBe('c');
    expect(stepSession([], null, 1)).toBeNull();
  });
});

describe('runSessionShortcut', () => {
  afterEach(() => {
    document.body.innerHTML = '';
  });

  it('opens the next session row and answers the prompt in view', () => {
    document.body.innerHTML = `
      <a data-session-row href="#a" aria-current="true"></a>
      <a data-session-row href="#b"></a>
      <button data-shortcut="approve">Allow</button>
      <button data-shortcut="deny" disabled>Deny</button>`;
    const clicked: string[] = [];
    document.querySelectorAll('a, button').forEach((el) =>
      el.addEventListener('click', (e) => {
        e.preventDefault();
        clicked.push(el.getAttribute('href') ?? el.getAttribute('data-shortcut') ?? '');
      }),
    );
    expect(runSessionShortcut('next')).toBe(true);
    expect(runSessionShortcut('approve')).toBe(true);
    expect(runSessionShortcut('deny')).toBe(false);
    expect(clicked).toEqual(['#b', 'approve']);
  });

  it('focuses the composer', () => {
    document.body.innerHTML = '<textarea data-shortcut="composer"></textarea>';
    expect(runSessionShortcut('composer')).toBe(true);
    expect(document.activeElement?.tagName).toBe('TEXTAREA');
  });
});

describe('Fuzzy matcher', () => {
  it('ignores case and accents', () => {
    expect(normalize('Séance DU Soir')).toBe(normalize('seance du soir'));
  });
  it('finds words by their start, in any order, and rejects a miss', () => {
    const fields = [{ text: normalize('Fix the palette shortcuts'), weight: 1 }];
    expect(score(tokens('pal sho'), fields)).not.toBeNull();
    expect(score(tokens('sho pal'), fields)).not.toBeNull();
    expect(score(tokens('zebra'), fields)).toBeNull();
  });
});
