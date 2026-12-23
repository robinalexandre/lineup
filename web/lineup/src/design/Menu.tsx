/**
 * The "Plus" menu of a detail (the native ellipsis menu): a button that opens a short list
 * of actions, moved through with the arrows, closed with Escape or a click elsewhere.
 */

import { useEffect, useId, useRef, useState, type KeyboardEvent } from 'react';
import { Icon, type IconName } from './Icon';
import './dialog.css';

export interface MenuItem {
  label: string;
  icon: IconName;
  onSelect: () => void;
  destructive?: boolean;
  disabled?: boolean;
}

export function Menu({
  label,
  items,
  trigger = { icon: 'more' },
}: {
  label: string;
  items: (MenuItem | 'divider')[];
  /** The button's symbol, and its words when it has room for them. */
  trigger?: { icon: IconName; text?: string };
}) {
  const [open, setOpen] = useState(false);
  const root = useRef<HTMLDivElement>(null);
  const button = useRef<HTMLButtonElement>(null);
  const id = useId();

  useEffect(() => {
    if (!open) return;
    root.current?.querySelector<HTMLElement>('[role="menuitem"]:not([disabled])')?.focus();
    const onDown = (event: MouseEvent) => {
      if (!root.current?.contains(event.target as Node)) setOpen(false);
    };
    document.addEventListener('mousedown', onDown);
    return () => document.removeEventListener('mousedown', onDown);
  }, [open]);

  const onKey = (event: KeyboardEvent<HTMLDivElement>) => {
    if (!open) return;
    const entries = Array.from(root.current?.querySelectorAll<HTMLElement>('[role="menuitem"]:not([disabled])') ?? []);
    const index = entries.indexOf(document.activeElement as HTMLElement);
    if (event.key === 'Escape') {
      event.preventDefault();
      event.stopPropagation();
      setOpen(false);
      button.current?.focus();
    } else if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
      event.preventDefault();
      event.stopPropagation();
      const next = (index + (event.key === 'ArrowDown' ? 1 : entries.length - 1)) % entries.length;
      entries[next]?.focus();
    } else if (event.key === 'Tab') {
      setOpen(false);
    }
  };

  return (
    <div className="menu" ref={root} onKeyDown={onKey}>
      <button
        ref={button}
        type="button"
        className={trigger.text ? 'button' : 'button button--icon'}
        aria-haspopup="menu"
        aria-expanded={open}
        aria-controls={open ? id : undefined}
        aria-label={label}
        title={label}
        onClick={() => setOpen((value) => !value)}
      >
        <Icon name={trigger.icon} size={trigger.text ? 15 : 18} />
        {trigger.text}
      </button>
      {open ? (
        <div className="menu__list" role="menu" id={id} aria-label={label}>
          {items.map((item, index) =>
            item === 'divider' ? (
              <div key={`divider-${index}`} className="menu__divider" role="separator" />
            ) : (
              <button
                key={item.label}
                type="button"
                role="menuitem"
                className={`menu__item${item.destructive ? ' menu__item--destructive' : ''}`}
                disabled={item.disabled}
                onClick={() => {
                  setOpen(false);
                  item.onSelect();
                }}
              >
                <Icon name={item.icon} size={14} />
                {item.label}
              </button>
            ),
          )}
        </div>
      ) : null}
    </div>
  );
}
