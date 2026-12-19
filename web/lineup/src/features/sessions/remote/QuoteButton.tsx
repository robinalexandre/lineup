/**
 * "Quote in message": a button next to the text selected in the transcript, which puts it in the
 * composer as a quote. The composer is the one that decides what to do with the selection.
 */

import { useEffect, useState } from 'react';
import { Icon } from '../../../design/Icon';
import { remoteCopy } from './copy';

/** Where the transcript's text is; a selection anywhere else is not offered. */
const SCOPE = '.transcript__stage';

interface Picked {
  text: string;
  top: number;
  left: number;
}

function picked(): Picked | null {
  const selection = window.getSelection();
  if (!selection || selection.isCollapsed || selection.rangeCount === 0) return null;
  const range = selection.getRangeAt(0);
  const node = range.commonAncestorContainer;
  const element = node instanceof Element ? node : node.parentElement;
  if (!element?.closest(SCOPE)) return null;
  const text = selection.toString();
  if (!text.trim()) return null;
  const box = typeof range.getBoundingClientRect === 'function' ? range.getBoundingClientRect() : new DOMRect();
  return { text, top: Math.max(8, box.top - 40), left: Math.max(8, box.left + box.width / 2) };
}

export function QuoteButton({ onQuote }: { onQuote: (text: string) => void }) {
  const copy = remoteCopy.composer;
  const [found, setFound] = useState<Picked | null>(null);

  useEffect(() => {
    const read = () => setFound(picked());
    document.addEventListener('selectionchange', read);
    return () => document.removeEventListener('selectionchange', read);
  }, []);

  if (!found) return null;
  return (
    <button
      type="button"
      className="button remote-quote"
      style={{ top: found.top, left: found.left }}
      // A press must not clear the selection before the click reads it.
      onMouseDown={(event) => event.preventDefault()}
      onClick={() => {
        onQuote(found.text);
        window.getSelection()?.removeAllRanges();
        setFound(null);
      }}
    >
      <Icon name="reply" size={14} />
      {copy.quote}
    </button>
  );
}
