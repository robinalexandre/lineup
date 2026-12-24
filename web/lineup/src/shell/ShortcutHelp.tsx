/** The sheet that lists every shortcut (Ctrl/⌘ /, or ? outside a field). */

import { Dialog } from '../design/Dialog';
import { isAppleKeyboard, keyLabel, SHORTCUTS, type Shortcut, type ShortcutKey } from './sessionKeys';
import { shortcutsCopy } from './shortcutsCopy';

type Group = 'everywhere' | 'lists' | 'pr' | 'session';

interface Row {
  label: string;
  keys: string[];
}

function rows(apple: boolean): Record<Group, Row[]> {
  const copy = shortcutsCopy.keys;
  const key = (code: string, mods: Partial<ShortcutKey> = {}) => keyLabel({ code, mod: false, alt: false, shift: false, ...mods }, apple);
  const mod = (code: string, mods: Partial<ShortcutKey> = {}) => key(code, { mod: true, ...mods });
  const shared = (...ids: Shortcut['id'][]): Row[] =>
    ids.map((id) => {
      const shortcut = SHORTCUTS.find((candidate) => candidate.id === id)!;
      return { label: copy[id], keys: [keyLabel(shortcut, apple)] };
    });
  const row = (label: string, ...keys: string[]): Row => ({ label, keys });

  return {
    everywhere: [
      ...shared('palette'),
      row(copy.help, ...shared('help')[0]!.keys, '?'),
      row(copy.scope, mod('Digit1'), mod('Digit2'), mod('Digit3')),
      row(copy.refresh, mod('KeyR')),
      row(copy.undo, mod('KeyZ')),
      row(copy.close, 'Esc'),
    ],
    lists: [
      row(copy.down, 'J', key('ArrowDown')),
      row(copy.up, 'K', key('ArrowUp')),
      row(copy.open, key('Enter')),
      row(copy.create, 'N'),
      row(copy.done, 'E'),
      row(copy.reply, 'R'),
      row(copy.snooze, 'S'),
      row(copy.remove, 'Delete', mod('Backspace')),
    ],
    pr: [
      row(copy.read, 'E'),
      row(copy.hide, 'A'),
      row(copy.hideOptions, 'S'),
      row(copy.park, 'P'),
      row(copy.openHost, 'O', mod('Enter')),
      row(copy.copyPrompt, mod('KeyC', { alt: true })),
      row(copy.stopWatching, mod('Backspace')),
    ],
    session: [
      row(copy.find, mod('KeyF')),
      row(copy.send, mod('Enter')),
      ...shared('next', 'previous', 'composer', 'sendNow', 'changes', 'approve', 'deny'),
    ],
  };
}

const GROUPS: Group[] = ['everywhere', 'lists', 'pr', 'session'];

export function ShortcutHelp({ onClose }: { onClose: () => void }) {
  const listed = rows(isAppleKeyboard());
  return (
    <Dialog
      title={shortcutsCopy.title}
      onClose={onClose}
      footer={
        <button type="button" className="button button--primary" onClick={onClose} data-autofocus>
          {shortcutsCopy.close}
        </button>
      }
    >
      {GROUPS.map((group) => (
        <section key={group} aria-label={shortcutsCopy.groups[group]}>
          <h3 className="t-subheadline">{shortcutsCopy.groups[group]}</h3>
          <dl className="shortcut-list">
            {listed[group].map((entry) => (
              <div key={`${entry.label}:${entry.keys.join()}`} className="shortcut-list__row">
                <dt>{entry.label}</dt>
                <dd>
                  {entry.keys.map((keys) => (
                    <kbd key={keys}>{keys}</kbd>
                  ))}
                </dd>
              </div>
            ))}
          </dl>
        </section>
      ))}
    </Dialog>
  );
}
