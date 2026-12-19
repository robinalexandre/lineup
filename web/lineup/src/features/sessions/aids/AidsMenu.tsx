/**
 * The list under the message box that `@` and `/` open: an ARIA listbox the box points at with
 * `aria-activedescendant`, so focus never leaves the field. A press on an item keeps the focus
 * in the field too; the keys are handled by the field (`useAidsMenu`).
 */

import { useEffect } from 'react';

export interface MenuOption {
  id: string;
  primary: string;
  /** Plain text written by someone else (a description): shown as it is, cut by the style. */
  secondary: string | null;
  tag: string | null;
  mono: boolean;
}

export function AidsMenu({
  id,
  label,
  options,
  active,
  notice,
  hint,
  announce,
  onActive,
  onPick,
}: {
  id: string;
  label: string;
  options: readonly MenuOption[];
  active: number;
  notice: string | null;
  hint: string;
  announce: string;
  onActive: (index: number) => void;
  onPick: (index: number) => void;
}) {
  useEffect(() => {
    document.getElementById(`${id}-${active}`)?.scrollIntoView?.({ block: 'nearest' });
  }, [id, active]);

  return (
    <div className="aids-menu">
      {options.length > 0 ? (
        <ul id={id} className="aids-menu__list" role="listbox" aria-label={label}>
          {options.map((option, index) => (
            <li
              key={option.id}
              id={`${id}-${index}`}
              role="option"
              aria-selected={index === active}
              className={`aids-menu__item${index === active ? ' is-active' : ''}`}
              // A press must not take the focus out of the message box.
              onMouseDown={(event) => event.preventDefault()}
              onMouseEnter={() => onActive(index)}
              onClick={() => onPick(index)}
            >
              <span className={`aids-menu__primary${option.mono ? ' t-mono' : ''}`} data-hub-content>
                {option.primary}
              </span>
              {option.tag ? <span className="aids-menu__tag t-caption t-secondary">{option.tag}</span> : null}
              {option.secondary ? (
                <span className="aids-menu__secondary t-footnote t-secondary" data-hub-content>
                  {option.secondary}
                </span>
              ) : null}
            </li>
          ))}
        </ul>
      ) : null}
      {notice ? (
        <p className="aids-menu__notice t-footnote t-secondary" role="status">
          {notice}
        </p>
      ) : null}
      <p id={`${id}-hint`} className="visually-hidden">
        {hint}
      </p>
      <div className="visually-hidden" role="status" aria-live="polite">
        {announce}
      </div>
    </div>
  );
}
