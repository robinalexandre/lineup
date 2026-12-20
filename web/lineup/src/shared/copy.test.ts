/**
 * Every copy module (`**\/copy.ts`) in every language: the same keys in French, English,
 * Spanish and Chinese, French typography in French (a typographic apostrophe, a narrow
 * no-break space before ? ! : ;), and no space before those signs in the other languages.
 * Functions are called with sample arguments so their sentences are checked too.
 */

import { describe, expect, it } from 'vitest';
import { LANGUAGES, tablesOf, type Language } from './i18n';

const modules = import.meta.glob(['../**/copy.ts', '../**/*Copy.ts'], { eager: true }) as Record<string, Record<string, unknown>>;

function strings(value: unknown, path: string, out: [string, string][]): void {
  if (typeof value === 'string') {
    out.push([path, value]);
  } else if (typeof value === 'function') {
    const fn = value as (...args: unknown[]) => unknown;
    for (const sample of [2, 'mot']) {
      let result: unknown;
      try {
        result = fn(...Array.from({ length: Math.max(fn.length, 1) }, () => sample));
      } catch {
        result = undefined;
      }
      if (typeof result === 'string') out.push([`${path}(${String(sample)})`, result]);
    }
  } else if (value && typeof value === 'object') {
    for (const key of Object.keys(value)) strings((value as Record<string, unknown>)[key], `${path}.${key}`, out);
  }
}

/** Every key path of a table, with what it holds: "a.b: string", "a.c: function/2". */
function shape(value: unknown, path: string, out: string[]): void {
  if (typeof value === 'function') {
    out.push(`${path}: function/${(value as (...args: unknown[]) => unknown).length}`);
  } else if (value && typeof value === 'object' && !Array.isArray(value)) {
    for (const key of Object.keys(value)) shape((value as Record<string, unknown>)[key], `${path}.${key}`, out);
  } else {
    out.push(`${path}: ${Array.isArray(value) ? `array/${value.length}` : typeof value}`);
  }
}

interface Table {
  name: string;
  tables: Record<Language, object>;
}

const localizedTables: Table[] = [];
const plain: string[] = [];
const all: Record<Language, [string, string][]> = { fr: [], en: [], es: [], zh: [] };

for (const [file, exports] of Object.entries(modules)) {
  for (const [name, value] of Object.entries(exports)) {
    const tables = tablesOf(value);
    if (tables) {
      localizedTables.push({ name: `${file}:${name}`, tables });
      for (const language of LANGUAGES) strings(tables[language], `${file}:${name}`, all[language]);
    } else if (value && typeof value === 'object') {
      plain.push(`${file}:${name}`);
    }
  }
}

describe('copy modules', () => {
  it('are found', () => {
    expect(Object.keys(modules).length).toBeGreaterThan(10);
    expect(all.fr.length).toBeGreaterThan(100);
  });

  it('are all localized', () => {
    expect(plain).toEqual([]);
  });

  it('have the same keys in every language', () => {
    const mismatches = localizedTables.flatMap(({ name, tables }) => {
      const fr: string[] = [];
      shape(tables.fr, name, fr);
      return LANGUAGES.filter((language) => language !== 'fr').flatMap((language) => {
        const other: string[] = [];
        shape(tables[language], name, other);
        return [
          ...fr.filter((key) => !other.includes(key)).map((key) => `missing in ${language}: ${key}`),
          ...other.filter((key) => !fr.includes(key)).map((key) => `${language} only: ${key}`),
        ];
      });
    });
    expect(mismatches).toEqual([]);
  });

  it('use the typographic apostrophe', () => {
    const wrong = LANGUAGES.flatMap((language) => all[language]).filter(([, text]) => /[A-Za-zÀ-ÿ]'[A-Za-zÀ-ÿ]/.test(text));
    expect(wrong).toEqual([]);
  });

  it('put no space before ? ! : ; in Spanish and Chinese', () => {
    const wrong = [...all.es, ...all.zh].filter(([, text]) => /[   ][?!:;？！：；]/.test(text));
    expect(wrong).toEqual([]);
  });

  it('leave no French in Spanish or Chinese', () => {
    const french = /[àâçèêëîïôûùœ]|’(?:une?|est|il|elle)\b/i;
    const wrong = [...all.es, ...all.zh].filter(([, text]) => french.test(text));
    expect(wrong).toEqual([]);
  });

  it('put a narrow no-break space before ? ! : ; in French', () => {
    // A URL or a time ("hub://pair?host", "14:32") has no space before its sign at all.
    const wrong = all.fr.filter(([, text]) => /[  ][?!:;]/.test(text));
    expect(wrong).toEqual([]);
  });

  it('put no space before ? ! : ; in English', () => {
    const wrong = all.en.filter(([, text]) => /[   ][?!:;]/.test(text));
    expect(wrong).toEqual([]);
  });

  it('leave no French in English', () => {
    const wrong = all.en.filter(([, text]) => /[àâçéèêëîïôûùœ«»]/i.test(text));
    expect(wrong).toEqual([]);
  });
});
