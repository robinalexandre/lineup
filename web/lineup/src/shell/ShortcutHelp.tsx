/** The sheet that lists every shortcut (Ctrl/⌘ /, or ? outside a field). */

import { Dialog } from '../design/Dialog';
import { isAppleKeyboard, keyLabel, SHORTCUTS, type Shortcut } from './sessionKeys';
import { shortcutsCopy } from './shortcutsCopy';

const GROUPS: Shortcut['group'][] = ['general', 'sessions', 'prompt'];

export function ShortcutHelp({ onClose }: { onClose: () => void }) {
  const apple = isAppleKeyboard();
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
            {SHORTCUTS.filter((shortcut) => shortcut.group === group).map((shortcut) => (
              <div key={shortcut.id} className="shortcut-list__row">
                <dt>{shortcutsCopy.keys[shortcut.id]}</dt>
                <dd>
                  <kbd>{keyLabel(shortcut, apple)}</kbd>
                </dd>
              </div>
            ))}
          </dl>
        </section>
      ))}
    </Dialog>
  );
}
