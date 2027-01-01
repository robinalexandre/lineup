/** What the chat folds behind « Voir le détail »: an action's exact line, a job's report. */

import { useId, useState, type ReactNode } from 'react';
import { Icon } from '../../design/Icon';
import { chatCopy } from './copy';

/** `about` names what it details, for a screen reader: several can follow each other. */
export function Unfold({ about, startsOpen = false, children }: { about: string; startsOpen?: boolean; children: ReactNode }) {
  const [open, setOpen] = useState(startsOpen);
  const id = useId();
  const word = open ? chatCopy.card.hideDetail : chatCopy.card.detail;
  return (
    <div className="chat-unfold">
      <button
        type="button"
        className="chat-unfold__toggle t-footnote"
        aria-expanded={open}
        aria-controls={id}
        aria-label={`${word}, ${about}`}
        onClick={() => setOpen((v) => !v)}
      >
        <Icon name={open ? 'chevronDown' : 'chevronRight'} size={11} />
        {word}
      </button>
      <div id={id} hidden={!open}>
        {children}
      </div>
    </div>
  );
}
