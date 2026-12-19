import { describe, expect, it } from 'vitest';
import {
  HISTORY_ENTRY_MAX,
  HISTORY_PER_SESSION,
  QUOTE_MAX,
  quoteOf,
  remembered,
  speechLanguage,
  stepRecall,
  withQuote,
  withSpoken,
} from './composerAids';

const at = (start: number, end = start) => ({ start, end });

describe('the prompts kept', () => {
  it('puts the newest first, without a duplicate, a blank or an oversize prompt', () => {
    expect(remembered(['b', 'a'], 'c')).toEqual(['c', 'b', 'a']);
    expect(remembered(['b', 'a'], ' a ')).toEqual(['a', 'b']);
    expect(remembered(['a'], '   ')).toEqual(['a']);
    expect(remembered(['a'], 'x'.repeat(HISTORY_ENTRY_MAX + 1))).toEqual(['a']);
  });

  it('keeps a bounded list', () => {
    const many = Array.from({ length: HISTORY_PER_SESSION }, (_, i) => `p${i}`);
    const next = remembered(many, 'new');
    expect(next).toHaveLength(HISTORY_PER_SESSION);
    expect(next[0]).toBe('new');
  });
});

describe('recalling with the arrow keys', () => {
  const history = ['newest', 'middle', 'oldest'];

  it('walks back from the start of the box and forward to the draft', () => {
    const first = stepRecall(history, null, 'ArrowUp', 'draft', at(0))!;
    expect(first).toEqual({ text: 'newest', recall: { index: 0, draft: 'draft' } });
    const second = stepRecall(history, first.recall, 'ArrowUp', first.text, at(0))!;
    expect(second.text).toBe('middle');
    const last = stepRecall(history, { index: 2, draft: 'draft' }, 'ArrowUp', 'oldest', at(0))!;
    expect(last.text).toBe('oldest');
    const back = stepRecall(history, second.recall, 'ArrowDown', second.text, at(second.text.length))!;
    expect(back.text).toBe('newest');
    const done = stepRecall(history, back.recall, 'ArrowDown', back.text, at(back.text.length))!;
    expect(done).toEqual({ text: 'draft', recall: null });
  });

  it('leaves the keys alone inside a message, with a selection, or with nothing to recall', () => {
    expect(stepRecall(history, null, 'ArrowUp', 'two\nlines', at(5))).toBeNull();
    expect(stepRecall(history, null, 'ArrowUp', 'text', at(0, 2))).toBeNull();
    expect(stepRecall([], null, 'ArrowUp', '', at(0))).toBeNull();
    expect(stepRecall(history, null, 'ArrowDown', 'text', at(4))).toBeNull();
    expect(stepRecall(history, { index: 0, draft: '' }, 'ArrowDown', 'newest', at(2))).toBeNull();
  });
});

describe('a quote', () => {
  it('prefixes every line and keeps blank ones as a bare marker', () => {
    expect(quoteOf('one\r\n\r\ntwo')).toBe('> one\n>\n> two');
    expect(quoteOf('  \n ')).toBe('');
  });

  it('is cut at its limit', () => {
    const quote = quoteOf('x'.repeat(QUOTE_MAX + 50));
    expect(quote).toBe(`> ${'x'.repeat(QUOTE_MAX)}…`);
  });

  it('goes after what is typed and leaves room to answer', () => {
    expect(withQuote('', 'hi')).toBe('> hi\n\n');
    expect(withQuote('Why?  ', 'hi')).toBe('Why?\n\n> hi\n\n');
    expect(withQuote('keep', '   ')).toBe('keep');
  });
});

describe('dictation', () => {
  it('joins phrases with one space', () => {
    expect(withSpoken('', ' hello ')).toBe('hello');
    expect(withSpoken('hello', 'world')).toBe('hello world');
    expect(withSpoken('hello ', 'world')).toBe('hello world');
    expect(withSpoken('hello', '  ')).toBe('hello');
  });

  it('speaks the app’s language', () => {
    expect(speechLanguage('fr')).toBe('fr-FR');
    expect(speechLanguage('zh')).toBe('zh-CN');
  });
});

describe('leaving a recalled prompt', () => {
  it('goes down from the start too, where an Up leaves the caret', () => {
    const step = stepRecall(['a', 'b'], { index: 1, draft: 'd' }, 'ArrowDown', 'b', { start: 0, end: 0 });
    expect(step).toEqual({ text: 'a', recall: { index: 0, draft: 'd' } });
  });
});
