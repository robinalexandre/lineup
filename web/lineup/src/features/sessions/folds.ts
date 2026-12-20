/**
 * Which groups of the sessions tree are folded (DESIGN §6.7), kept on this device. Every group
 * is open until the user folds it.
 */

import { localValue } from '../../shared/localValue';

export type FoldLevel = 'computer' | 'repo' | 'branch' | 'workers';

const folded = localValue<readonly string[]>('lineup.sessions.folded', [], (raw) =>
  Array.isArray(raw) ? raw.filter((key): key is string => typeof key === 'string') : null,
);

export function useFolds(): { isFolded: (level: FoldLevel, key: string) => boolean; toggle: (level: FoldLevel, key: string) => void } {
  const keys = new Set(folded.use());
  return {
    isFolded: (level, key) => keys.has(`${level}:${key}`),
    toggle: (level, key) =>
      folded.set((current) => {
        const id = `${level}:${key}`;
        return current.includes(id) ? current.filter((other) => other !== id) : [...current, id].sort();
      }),
  };
}
