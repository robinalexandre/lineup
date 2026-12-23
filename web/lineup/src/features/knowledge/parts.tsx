/**
 * Small pieces of Savoir: the type glyph (colour is never the only carrier, DESIGN §7.12.5),
 * a fiche row in the grammar of `ItemRow`, the snippet with its marks, a segmented control.
 */

import type { KeyboardEvent, ReactNode } from 'react';
import { Link } from 'react-router';
import type { KBMediaKind } from '../../api/kb';
import type { Space } from '../../api/types';
import { SpaceMarker } from '../../design/components';
import { Icon } from '../../design/Icon';
import { categoryOf, mediaWord, typeWord, type KBCategory } from './model';

const GLYPHS: Record<KBCategory, ReactNode> = {
  project: <path d="M3 7.5a1.5 1.5 0 0 1 1.5-1.5h4l2 2h9A1.5 1.5 0 0 1 21 9.5v8a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 17.5z" />,
  feedback: <path d="M4 5.5h16a1 1 0 0 1 1 1v9a1 1 0 0 1-1 1h-9l-5 4v-4H4a1 1 0 0 1-1-1v-9a1 1 0 0 1 1-1z" />,
  fact: (
    <>
      <path d="M12 3a6 6 0 0 0-3.5 10.9V16h7v-2.1A6 6 0 0 0 12 3z" />
      <path d="M9.5 19h5M10.5 21.5h3" fill="none" />
    </>
  ),
  reference: <path d="M5 4.5A1.5 1.5 0 0 1 6.5 3H19v15H6.5A1.5 1.5 0 0 0 5 19.5zM5 19.5A1.5 1.5 0 0 0 6.5 21H19" />,
  decision: (
    <>
      <path d="m12 2.5 2.4 1.8 3-.2.9 2.9 2.4 1.8-1 2.8 1 2.8-2.4 1.8-.9 2.9-3-.2L12 21.5l-2.4-1.8-3 .2-.9-2.9-2.4-1.8 1-2.8-1-2.8 2.4-1.8.9-2.9 3 .2z" />
      <path d="m8.5 12 2.5 2.5 4.5-5" fill="none" stroke="var(--kb-glyph-mark, #fff)" strokeWidth="2" />
    </>
  ),
  other: (
    <>
      <rect x="4" y="4" width="7" height="7" rx="1.5" />
      <rect x="13" y="4" width="7" height="7" rx="1.5" />
      <rect x="4" y="13" width="7" height="7" rx="1.5" />
      <rect x="13" y="13" width="7" height="7" rx="1.5" />
    </>
  ),
};

export function TypeGlyph({ type, expired = false, size = 16 }: { type: string; expired?: boolean; size?: number }) {
  const category = categoryOf(type);
  return (
    <span className={`ktype ktype--${category}${expired ? ' ktype--expired' : ''}`}>
      <svg
        viewBox="0 0 24 24"
        width={size}
        height={size}
        fill={expired ? 'none' : 'currentColor'}
        stroke="currentColor"
        strokeWidth={expired ? 1.8 : 1}
        strokeLinejoin="round"
        strokeLinecap="round"
        aria-hidden="true"
        focusable="false"
      >
        {GLYPHS[category]}
      </svg>
    </span>
  );
}

export interface NoteRowProps {
  id: string;
  title: string;
  type: string;
  to: string;
  context: string[];
  trailing?: string | null;
  space?: Space | null;
  expired?: boolean;
  selected?: boolean;
  /** The kinds of media the fiche holds: a small mark says so. */
  media?: KBMediaKind[];
  label?: string;
  /** Replace the history entry (walking from fiche to fiche) instead of pushing one. */
  replace?: boolean;
  onOpen?: () => void;
  children?: ReactNode;
}

/** A fiche in the row grammar of DESIGN §4.1: type glyph, title, "dossier · 3 liens", age, space. */
export function NoteRow(props: NoteRowProps) {
  const { title, type, to, context, trailing, space, expired, selected, media, label, replace, onOpen, children } = props;
  return (
    <li className="row">
      <Link
        to={to}
        replace={replace}
        className={`row__link${selected ? ' is-selected' : ''}`}
        data-list-row
        aria-current={selected ? 'true' : undefined}
        aria-label={label}
        onClick={(event) => {
          // A plain click stays in the app (and flies the map); a modified one opens a tab.
          if (!onOpen || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
          event.preventDefault();
          onOpen();
        }}
        title={typeWord(type)}
      >
        <span className="row__lead">
          <TypeGlyph type={type} expired={expired ?? false} />
        </span>
        <span className="row__main">
          <span className="row__title-line">
            <span className="row__title">{title}</span>
          </span>
          {context.length > 0 ? (
            <span className="row__context">
              {context.map((part, index) => (
                <span key={index} className="row__part">
                  {index > 0 ? (
                    <span className="row__sep" aria-hidden="true">
                      ·
                    </span>
                  ) : null}
                  {part}
                </span>
              ))}
            </span>
          ) : null}
          {children}
        </span>
        <span className="row__meta">
          {media?.length ? (
            <span className="krow__media" title={mediaWord(media)}>
              <Icon name={media.includes('image') ? 'photo' : 'play'} size={14} />
              <span className="visually-hidden">{mediaWord(media)}</span>
            </span>
          ) : null}
          {trailing ? <span className="row__trailing t-caption">{trailing}</span> : null}
          {space ? <SpaceMarker space={space} /> : null}
        </span>
      </Link>
    </li>
  );
}

/** "«Deploys» go out on «Tuesdays»." with the marked spans highlighted. */
export function Snippet({ text }: { text: string }) {
  const parts: ReactNode[] = [];
  const pattern = /«([^«»]*)»/g;
  let last = 0;
  let n = 0;
  for (const match of text.matchAll(pattern)) {
    const index = match.index ?? 0;
    if (index > last) parts.push(text.slice(last, index));
    parts.push(<mark key={n++}>{match[1]}</mark>);
    last = index + match[0].length;
  }
  if (last < text.length) parts.push(text.slice(last));
  return (
    <span className="ksnippet" data-hub-content>
      {parts}
    </span>
  );
}

export interface SegmentedOption<T extends string> {
  value: T;
  label: string;
}

/** A segmented choice with the scope picker's look; arrow keys move the choice. */
export function Segmented<T extends string>({
  label,
  value,
  options,
  onChange,
}: {
  label: string;
  value: T;
  options: SegmentedOption<T>[];
  onChange: (value: T) => void;
}) {
  const onKey = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
    event.preventDefault();
    event.stopPropagation();
    const index = options.findIndex((option) => option.value === value);
    const next = options[(index + (event.key === 'ArrowRight' ? 1 : options.length - 1)) % options.length]!;
    onChange(next.value);
    event.currentTarget.querySelector<HTMLButtonElement>(`[data-value="${next.value}"]`)?.focus();
  };
  return (
    <div className="segmented" role="radiogroup" aria-label={label} onKeyDown={onKey}>
      {options.map((option) => {
        const checked = option.value === value;
        return (
          <button
            key={option.value}
            type="button"
            role="radio"
            aria-checked={checked}
            tabIndex={checked ? 0 : -1}
            data-value={option.value}
            className={`segmented__item${checked ? ' is-checked' : ''}`}
            onClick={() => onChange(option.value)}
          >
            {option.label}
          </button>
        );
      })}
    </div>
  );
}
