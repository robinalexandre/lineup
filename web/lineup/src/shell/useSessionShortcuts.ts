/**
 * The shortcuts of the sessions screen (see `sessionKeys.ts`) and the help sheet's two keys:
 * Ctrl/⌘ / anywhere, and ? outside a text field. The palette's own key stays in `useShortcuts`.
 */

import { useEffect } from 'react';
import { GUARDED, matchShortcut, runSessionShortcut, SHORTCUTS_HELP_EVENT } from './sessionKeys';

function typing(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false;
  return target.isContentEditable || ['INPUT', 'TEXTAREA', 'SELECT'].includes(target.tagName);
}

export function useSessionShortcuts(openHelp: () => void): void {
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.defaultPrevented) return;
      if (event.key === '?' && !event.metaKey && !event.ctrlKey && !event.altKey && !typing(event.target)) {
        event.preventDefault();
        openHelp();
        return;
      }
      const shortcut = matchShortcut(event);
      if (!shortcut || shortcut.id === 'palette') return;
      if (event.repeat && GUARDED.includes(shortcut.id)) {
        event.preventDefault();
        return;
      }
      if (shortcut.id === 'help') {
        event.preventDefault();
        openHelp();
      } else if (runSessionShortcut(shortcut.id)) {
        event.preventDefault();
      }
    };
    const onHelp = () => openHelp();
    window.addEventListener('keydown', onKey);
    window.addEventListener(SHORTCUTS_HELP_EVENT, onHelp);
    return () => {
      window.removeEventListener('keydown', onKey);
      window.removeEventListener(SHORTCUTS_HELP_EVENT, onHelp);
    };
  }, [openHelp]);
}
