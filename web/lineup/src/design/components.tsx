/**
 * The shared components of DESIGN §12.4 that every screen uses: `ItemRow`, `StatusGlyph`,
 * `SpaceMarker`, `ScopePicker`, `FreshnessChip`, `Banner`, `EmptyState`, `SkeletonRow`,
 * `ListSection`, `ListDetail`. Styles in `components.css`.
 */

import { createContext, useContext, useEffect, useRef, useState, type KeyboardEvent, type ReactNode } from 'react';
import { Link } from 'react-router';
import type { Scope, Space } from '../api/types';
import { commonCopy } from '../shared/copy';
import { useNarrow } from '../shared/hooks';
import { chipText, detailText, level, type Freshness } from '../shared/freshness';
import type { WorkStatus } from '../shared/workStatus';
import { Icon, type IconName } from './Icon';

// --- Status -------------------------------------------------------------------------------

/**
 * A row's state on the screens that had one (DESIGN §4.2). Each is drawn as one of the five
 * `WorkStatus` glyphs (`shared/workStatus.ts`); acknowledged and parked are idle with their mark.
 */
export type ItemStatus = 'attention' | 'failed' | 'waiting' | 'running' | 'ready' | 'acknowledged' | 'quiet' | 'parked';

/** The vocabulary's state a row's state is drawn and read as. */
export function workStatusOf(status: ItemStatus): WorkStatus {
  switch (status) {
    case 'attention':
      return 'needsYou';
    case 'failed':
      return 'failed';
    case 'running':
      return 'working';
    case 'ready':
      return 'done';
    default:
      return 'idle';
  }
}

export function itemStatusOf(work: WorkStatus): ItemStatus {
  switch (work) {
    case 'needsYou':
      return 'attention';
    case 'failed':
      return 'failed';
    case 'working':
      return 'running';
    case 'done':
      return 'ready';
    default:
      return 'quiet';
  }
}

export function statusWord(status: ItemStatus): string {
  if (status === 'acknowledged') return commonCopy.status.acknowledged;
  if (status === 'parked') return commonCopy.status.parked;
  return commonCopy.work[workStatusOf(status)];
}

/**
 * The colour of a state's words in a context line: amber for needs you, red for failed, green
 * for done; working and idle stay secondary (`tone-text--*`).
 */
export function statusTone(status: ItemStatus): 'attention' | 'pending' | 'ok' | 'quiet' {
  switch (workStatusOf(status)) {
    case 'needsYou':
      return 'pending';
    case 'failed':
      return 'attention';
    case 'done':
      return 'ok';
    default:
      return 'quiet';
  }
}

const WORK_ICONS: Record<WorkStatus, IconName> = {
  working: 'working',
  needsYou: 'needsYou',
  done: 'ready',
  failed: 'failed',
  idle: 'quiet',
};

/**
 * The status glyph: one of the five states, in its colour, labelled. Working spins (still with
 * reduced motion); acknowledged and parked keep their own mark in the idle grey.
 */
export function StatusGlyph({
  status,
  work,
  asLastSeen = false,
  decorative = false,
}: {
  status?: ItemStatus;
  work?: WorkStatus;
  asLastSeen?: boolean;
  /** The row already says the state in words: the glyph is hidden from screen readers. */
  decorative?: boolean;
}) {
  const shown: ItemStatus = status ?? itemStatusOf(work ?? 'idle');
  const state = workStatusOf(shown);
  const icon: IconName = shown === 'acknowledged' || shown === 'parked' ? shown : WORK_ICONS[state];
  const word = statusWord(shown);
  const label = decorative ? undefined : asLastSeen ? `${word}, ${commonCopy.status.asLastSeen}` : word;
  return (
    <span className={`glyph glyph--${state}${asLastSeen ? ' glyph--last-seen' : ''}`} data-status={state}>
      <Icon name={icon} size={16} outline={asLastSeen} label={label} />
    </span>
  );
}

/** The item's space in a word, shown in the Tout scope (DESIGN §2.2). */
export function SpaceMarker({ space }: { space: Space }) {
  return <span className="space-marker t-caption">{space === 'pro' ? commonCopy.space.pro : commonCopy.space.perso}</span>;
}

// --- ItemRow -------------------------------------------------------------------------------

export interface ContextPart {
  text: string;
  /** A ref (repo, `#412`, branch): monospaced. */
  mono?: boolean;
  /** Coloured as a state's words; quiet parts stay secondary. */
  tone?: 'attention' | 'pending' | 'ok';
}

export interface ItemRowProps {
  title: string;
  /** Where the row leads (a path of `app/links.ts`); a row without one is not a link. */
  to?: string | null;
  /** A page outside the app (a run on GitHub), opened in a new tab, when there is no `to`. */
  href?: string | null;
  /** Called when the row is followed (a row of À traiter is then read, §5.1). */
  onOpen?: () => void;
  /** Router state the link carries (the space of a reminder, for the sidebar). */
  linkState?: unknown;
  status?: ItemStatus;
  asLastSeen?: boolean;
  /** A domain symbol in place of the status glyph. */
  symbol?: { icon: IconName; color: string };
  context?: ContextPart[];
  trailing?: ReactNode;
  space?: Space | null;
  unread?: boolean;
  unreadFeminine?: boolean;
  capsules?: string[];
  /** The language of the title when it is not French (PR titles are English). */
  titleLang?: string;
  selected?: boolean;
  /** Placed after the link, so a click on it never follows the row (a camera button). */
  accessory?: ReactNode;
  /** Shown under the context line (gauges). */
  children?: ReactNode;
}

/**
 * One row of the grammar of DESIGN §4.1: glyph, title (semibold when unread, with the tint
 * dot), "context · what it waits for", age, space marker, capsules. Rows carry
 * `data-list-row`, which the shell's J/K keys move between.
 */
export function ItemRow(props: ItemRowProps) {
  const {
    title,
    to,
    href,
    onOpen,
    linkState,
    status,
    asLastSeen,
    symbol,
    context = [],
    trailing,
    space,
    unread,
    unreadFeminine,
    capsules = [],
    titleLang,
    selected,
    accessory,
    children,
  } = props;
  const element = useRef<HTMLLIElement>(null);
  useEffect(() => {
    if (selected) element.current?.scrollIntoView?.({ block: 'nearest' });
  }, [selected]);

  const body = (
    <>
      <span className="row__lead">
        {symbol ? (
          <span className="row__symbol" style={{ color: symbol.color }}>
            <Icon name={symbol.icon} size={16} />
          </span>
        ) : status ? (
          <StatusGlyph status={status} asLastSeen={asLastSeen ?? false} />
        ) : null}
      </span>
      <span className="row__main">
        <span className="row__title-line">
          {unread ? (
            <span className="row__unread" role="img" aria-label={unreadFeminine ? commonCopy.unreadFeminine : commonCopy.unread} />
          ) : null}
          <span className={`row__title${unread ? ' row__title--unread' : ''}`} lang={titleLang}>
            {title}
          </span>
        </span>
        {context.length > 0 || capsules.length > 0 ? (
          <span className="row__context">
            {context.map((part, index) => (
              <span key={index} className="row__part">
                {index > 0 ? (
                  <span className="row__sep" aria-hidden="true">
                    ·
                  </span>
                ) : null}
                <span
                  className={[part.mono ? 't-mono' : '', part.tone ? `tone-text--${part.tone}` : '']
                    .filter(Boolean)
                    .join(' ')}
                >
                  {part.text}
                </span>
              </span>
            ))}
            {capsules.map((capsule) => (
              <span key={capsule} className="capsule">
                {capsule}
              </span>
            ))}
          </span>
        ) : null}
        {children}
      </span>
      <span className="row__meta">
        {trailing !== undefined && trailing !== null ? <span className="row__trailing t-caption">{trailing}</span> : null}
        {space ? <SpaceMarker space={space} /> : null}
      </span>
    </>
  );

  const className = `row__link${selected ? ' is-selected' : ''}`;
  return (
    <li className="row" ref={element}>
      {to ? (
        <Link
          to={to}
          state={linkState}
          className={className}
          data-list-row
          aria-current={selected ? 'true' : undefined}
          onClick={onOpen}
        >
          {body}
        </Link>
      ) : href ? (
        <a href={href} target="_blank" rel="noopener noreferrer" className={className} data-list-row onClick={onOpen}>
          {body}
        </a>
      ) : (
        <div className={className} data-list-row tabIndex={-1}>
          {body}
        </div>
      )}
      {accessory ? <span className="row__accessory">{accessory}</span> : null}
    </li>
  );
}

/**
 * The header of a list section: its uppercase title, its count at the end and, when it folds,
 * a chevron. `id` names the title, for the section's `aria-labelledby`.
 */
export function SectionHeader({
  id,
  title,
  count,
  countLabel,
  lead,
  note,
  expanded = true,
  onToggle,
  controls,
}: {
  id?: string;
  title: string;
  count?: number;
  countLabel?: string;
  lead?: ReactNode;
  note?: ReactNode;
  expanded?: boolean;
  onToggle?: () => void;
  controls?: string;
}) {
  const content = (
    <>
      {lead}
      <span className="section-header__title t-section-header" id={id}>
        {title}
      </span>
      {note}
      {count === undefined ? null : (
        <span className="section-header__count t-caption" aria-label={countLabel}>
          {count}
        </span>
      )}
    </>
  );
  return (
    <h2 className="section-header">
      {onToggle ? (
        <button type="button" className="section-header__line" aria-expanded={expanded} aria-controls={controls} onClick={onToggle}>
          {content}
          <Icon name={expanded ? 'chevronDown' : 'chevronRight'} size={11} />
        </button>
      ) : (
        <span className="section-header__line">{content}</span>
      )}
    </h2>
  );
}

/** A list section with its uppercase header (DESIGN §12.2), and a button at its end if any. */
export function ListSection({
  title,
  count,
  countLabel,
  children,
  id,
  footer,
  action,
}: {
  title?: string;
  count?: number;
  countLabel?: string;
  children: ReactNode;
  id?: string;
  footer?: ReactNode;
  /** A plain button at the end of the header (« Tout marquer lu »). */
  action?: { label: string; onClick: () => void };
}) {
  const headingId = id ? `${id}-title` : undefined;
  const heading = title ? <SectionHeader id={headingId} title={title} count={count} countLabel={countLabel} /> : null;
  return (
    <section className="list-section" aria-labelledby={headingId} id={id}>
      {heading && action ? (
        <div className="list-section__header">
          {heading}
          <button type="button" className="button button--plain list-section__action" onClick={action.onClick}>
            {action.label}
          </button>
        </div>
      ) : (
        heading
      )}
      <ul className="list-section__rows">{children}</ul>
      {footer}
    </section>
  );
}

export function SkeletonRow({ seed = 0 }: { seed?: number }) {
  const width = 45 + ((seed * 37) % 40);
  return (
    <li className="row row--skeleton" aria-hidden="true">
      <span className="row__link">
        <span className="row__lead">
          <span className="skeleton skeleton--dot" />
        </span>
        <span className="row__main">
          <span className="skeleton skeleton--line" style={{ width: `${width}%` }} />
          <span className="skeleton skeleton--line skeleton--short" style={{ width: `${width / 2}%` }} />
        </span>
      </span>
    </li>
  );
}

// --- Scope ---------------------------------------------------------------------------------

export interface ScopePickerProps {
  value: Scope;
  onChange: (scope: Scope) => void;
  /** The "À traiter" count hidden by the scope, per space: shows the cross-space dot. */
  hidden?: Partial<Record<Space, number>>;
  /** The spaces the hub serves something of; a space left out has no choice. */
  spaces?: readonly Space[];
}

const SPACES: Space[] = ['pro', 'perso'];

/** "Tout | Pro | Perso", a segmented control (DESIGN §2.2). Arrow keys move the choice. */
export function ScopePicker({ value, onChange, hidden = {}, spaces = SPACES }: ScopePickerProps) {
  const scopes: Scope[] = ['all', ...SPACES.filter((space) => spaces.includes(space))];
  const onKey = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
    event.preventDefault();
    const index = Math.max(scopes.indexOf(value), 0);
    const next = scopes[(index + (event.key === 'ArrowRight' ? 1 : scopes.length - 1)) % scopes.length]!;
    onChange(next);
    event.currentTarget.querySelector<HTMLButtonElement>(`[data-scope="${next}"]`)?.focus();
  };
  return (
    <div className="segmented" role="radiogroup" aria-label={commonCopy.scope.label} onKeyDown={onKey}>
      {scopes.map((scope) => {
        const name = commonCopy.scope[scope];
        const count = scope === 'all' ? 0 : (hidden[scope] ?? 0);
        const checked = scope === value;
        return (
          <button
            key={scope}
            type="button"
            role="radio"
            aria-checked={checked}
            tabIndex={checked ? 0 : -1}
            data-scope={scope}
            className={`segmented__item${checked ? ' is-checked' : ''}`}
            onClick={() => onChange(scope)}
            aria-label={count > 0 ? commonCopy.scope.hiddenAttention(count, name) : name}
          >
            {name}
            {count > 0 ? <span className="segmented__dot" aria-hidden="true" /> : null}
          </button>
        );
      })}
    </div>
  );
}

// --- Freshness, banners, empty states ------------------------------------------------------

export function FreshnessChip({ freshness, now }: { freshness: Freshness; now?: Date }) {
  const state = level(freshness, now);
  const amber = state !== 'fresh';
  const adoNote = freshness.source === 'ado' ? `\n${commonCopy.freshness.adoNote}` : '';
  return (
    <span
      className={`chip${amber ? ' chip--amber' : ''}`}
      title={`${detailText(freshness, now)}${adoNote}`}
      data-source={freshness.source}
    >
      {amber ? <Icon name="warning" size={12} /> : null}
      {chipText(freshness, now)}
    </span>
  );
}

/** The yellow "La veille des PR a rencontré une erreur" chip, with every error in its title. */
export function ErrorChip({ errors }: { errors: string[] }) {
  return (
    <span className="chip chip--amber" title={errors.join('\n')}>
      <Icon name="warning" size={12} />
      {commonCopy.freshness.errors}
    </span>
  );
}

export function Banner({
  tone = 'neutral',
  icon,
  children,
  action,
}: {
  tone?: 'neutral' | 'amber' | 'red';
  icon?: IconName;
  children: ReactNode;
  action?: { label: string; onClick: () => void };
}) {
  return (
    <div className={`banner banner--${tone}`} role="status">
      {icon ? <Icon name={icon} size={16} /> : null}
      <span className="banner__text">{children}</span>
      {action ? (
        <button type="button" className="button button--plain" onClick={action.onClick}>
          {action.label}
        </button>
      ) : null}
    </div>
  );
}

/** One sentence, secondary, top-aligned, at most one action (DESIGN §10). */
export function EmptyState({ children, action }: { children: ReactNode; action?: { label: string; onClick: () => void } }) {
  return (
    <div className="empty-state">
      <p>{children}</p>
      {action ? (
        <button type="button" className="button button--plain" onClick={action.onClick}>
          {action.label}
        </button>
      ) : null}
    </div>
  );
}

// --- Layout --------------------------------------------------------------------------------

/**
 * The list and detail panes of the Mac layout (DESIGN §3.3). Side by side in a wide window;
 * in a narrow one, a single pane: the detail when something is selected (with a back link
 * to the list), else the list.
 */
export function ListDetail({
  list,
  detail,
  hasSelection,
  backTo,
  backLabel,
  ownHeader = false,
}: {
  list: ReactNode;
  detail: ReactNode;
  hasSelection: boolean;
  backTo: string;
  backLabel: string;
  /** The detail brings its own title bar, with Back (the transcript). */
  ownHeader?: boolean;
}) {
  const narrow = useNarrow();
  const [title, setTitle] = useState<string | null>(null);
  const phone = narrow && hasSelection && !ownHeader;
  return (
    <div className={`list-detail${hasSelection ? ' has-selection' : ''}`}>
      <div className="list-detail__list" aria-label={backLabel}>
        {list}
      </div>
      <div className="list-detail__detail">
        {phone ? (
          <div className="detail-bar">
            <Link to={backTo} className="button button--icon" aria-label={backLabel}>
              <Icon name="back" size={20} />
            </Link>
            <span className="detail-bar__title t-headline">{title ?? backLabel}</span>
          </div>
        ) : hasSelection ? (
          <Link to={backTo} className="list-detail__back button button--plain">
            <Icon name="back" size={14} />
            {backLabel}
          </Link>
        ) : null}
        <DetailTitle.Provider value={setTitle}>{detail}</DetailTitle.Provider>
      </div>
    </div>
  );
}

const DetailTitle = createContext<(title: string | null) => void>(() => {});

/** What the phone's title bar says for the open item, in place of the list's name. */
export function useDetailTitle(title: string | null) {
  const set = useContext(DetailTitle);
  useEffect(() => {
    set(title);
    return () => set(null);
  }, [set, title]);
}

/** A list's "New": in its header on a wide screen, floating above the tabs on a phone. */
export function CreateButton({
  label,
  title = label,
  disabled,
  onClick,
}: {
  label: string;
  title?: string;
  disabled?: boolean;
  onClick: () => void;
}) {
  const narrow = useNarrow();
  return (
    <button type="button" className={narrow ? 'fab' : 'button button--icon'} aria-label={label} title={title} disabled={disabled} onClick={onClick}>
      <Icon name="plus" size={narrow ? 24 : 18} />
    </button>
  );
}

/** A phone's main actions for the open item, above the tabs. */
export function BottomBar({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="bottom-bar" role="toolbar" aria-label={label}>
      {children}
    </div>
  );
}
