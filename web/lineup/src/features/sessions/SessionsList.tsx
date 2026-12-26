/**
 * The list column of Sessions (DESIGN §6.7): the filter chips, the sessions by computer, repo
 * and worktree or branch with their footer, and the search over them (results, or recent searches and tokens while the field
 * is empty). Pages load as the end of the list comes into view.
 */

import { Fragment, useEffect, useMemo, useRef, useState, type KeyboardEvent, type ReactNode } from 'react';
import { Link } from 'react-router';
import { paths } from '../../app/links';
import { isHubError } from '../../api/errors';
import type { SessionSummary } from '../../api/overview';
import { offersSessionManage, type SearchHit, type SearchScope, type SessionKind } from '../../api/sessions';
import { manageCopy } from './manageCopy';
import { Banner, EmptyState, SectionHeader, SkeletonRow, StatusGlyph } from '../../design/components';
import { Icon } from '../../design/Icon';
import { commonCopy, errorMessage } from '../../shared/copy';
import { clock, parseInstant } from '../../shared/format';
import { sessionWorkStatus, type WorkStatus } from '../../shared/workStatus';
import { usePendingPrompts } from './remote/queries';
import { sessionsCopy } from './copy';
import { useFolds } from './folds';
import { Glyph } from './Glyph';
import { sessionsGrouped } from './grouping';
import { transcriptPath } from './links';
import {
  groupByPlace,
  hasTokens,
  highlightRuns,
  indexedSince,
  isDefaultFilter,
  listEndpointFilter,
  mostUrgent,
  parseQuery,
  plainSnippet,
  queryFilter,
  roleLabel,
  splitSecrets,
  splitSessions,
  tokenSuggestions,
  uploadsLine,
  type ListFilter,
  type Period,
} from './model';
import { useDebounced, useFacets, useOnVisible, useSessionSearch, useSessionsList } from './queries';
import { SessionRow } from './SessionRow';
import { workersCopy } from './workers/copy';
import { nestWorkers } from './workers/model';
import './workers/workers.css';

// --- Filters -------------------------------------------------------------------------------

function MenuChip({
  label,
  value,
  options,
  onChange,
  mono = false,
  icon,
}: {
  label: string;
  value: string | null;
  options: { value: string; label: string }[];
  onChange: (value: string | null) => void;
  mono?: boolean;
  icon: 'folder' | 'computer' | 'calendar';
}) {
  const active = value !== null;
  const shown = active ? (options.find((o) => o.value === value)?.label ?? value) : label;
  return (
    <span className={`chip-menu${active ? ' is-active' : ''}`}>
      <Glyph name={icon} size={13} />
      <span className={active && mono ? 't-mono' : undefined}>{active && mono ? value : shown}</span>
      <Glyph name="chevronUp" size={11} className="chip-menu__chevron" />
      <select
        className="chip-menu__select"
        aria-label={label}
        value={value ?? ''}
        onChange={(event) => onChange(event.target.value || null)}
      >
        {options.map((option) => (
          <option key={option.value} value={option.value}>
            {option.label}
          </option>
        ))}
      </select>
    </span>
  );
}

export function FilterBar({ filter, onChange }: { filter: ListFilter; onChange: (filter: ListFilter) => void }) {
  const facets = useFacets().data;
  const copy = sessionsCopy.filter;
  const kindChip = (kind: Exclude<SessionKind, 'all'>, label: string) => {
    const on = filter.kind === kind;
    return (
      <button
        type="button"
        className={`chip-toggle${on ? ' is-active' : ''}`}
        aria-pressed={on}
        onClick={() => onChange({ ...filter, kind: on ? (kind === 'interactive' ? 'all' : 'interactive') : kind })}
      >
        {label}
      </button>
    );
  };
  const machines = facets?.machines ?? [];
  return (
    <div className="sessions-filters" role="group" aria-label={copy.label}>
      {kindChip('interactive', copy.interactive)}
      {kindChip('automation', copy.automation)}
      {offersSessionManage() ? (
        <button
          type="button"
          className={`chip-toggle${filter.archived ? ' is-active' : ''}`}
          aria-pressed={Boolean(filter.archived)}
          onClick={() => onChange({ ...filter, archived: !filter.archived })}
        >
          {manageCopy.archivedFilter}
        </button>
      ) : null}
      <span className="sessions-filters__divider" aria-hidden="true" />
      <MenuChip
        label={copy.repo}
        icon="folder"
        mono
        value={filter.repo}
        onChange={(repo) => onChange({ ...filter, repo })}
        options={[
          { value: '', label: copy.repoAll },
          ...(facets?.repos ?? []).map((repo) => ({ value: repo.repo, label: copy.repoItem(repo.repo, repo.sessions) })),
          ...(filter.repo && !facets?.repos.some((r) => r.repo === filter.repo) ? [{ value: filter.repo, label: filter.repo }] : []),
        ]}
      />
      <MenuChip
        label={copy.machine}
        icon="computer"
        value={filter.machine}
        onChange={(machine) => onChange({ ...filter, machine })}
        options={[
          { value: '', label: copy.machineAll },
          ...machines.map((machine) => ({ value: machine, label: machine })),
          ...(filter.machine && !machines.includes(filter.machine) ? [{ value: filter.machine, label: filter.machine }] : []),
        ]}
      />
      <MenuChip
        label={copy.period}
        icon="calendar"
        value={filter.period === 'all' ? null : filter.period}
        onChange={(period) => onChange({ ...filter, period: (period as Period | null) ?? 'all' })}
        options={[
          { value: '', label: copy.periodAll },
          { value: 'week', label: copy.periodWeek },
          { value: 'month', label: copy.periodMonth },
        ]}
      />
    </div>
  );
}

// --- Shared pieces -------------------------------------------------------------------------

function Skeletons({ count, seed = 0 }: { count: number; seed?: number }) {
  return (
    <ul className="list-section__rows" aria-hidden="true">
      {Array.from({ length: count }, (_, index) => (
        <SkeletonRow key={index} seed={seed + index} />
      ))}
    </ul>
  );
}

/** The skeleton rows at the end of a list that load the next page as they come into view. */
function MoreRows({ failed, onMore, page }: { failed: boolean; onMore: () => void; page: number }) {
  const ref = useOnVisible<HTMLDivElement>(() => {
    if (!failed) onMore();
  }, [page, failed]);
  if (failed) {
    return (
      <div className="sessions-more-failed">
        <span className="t-subheadline">{sessionsCopy.moreFailed}</span>
        <button type="button" className="button button--plain" onClick={onMore}>
          {commonCopy.retry}
        </button>
      </div>
    );
  }
  return (
    <div ref={ref}>
      <Skeletons count={2} seed={7} />
    </div>
  );
}

function failureState(error: unknown, retry: () => void): ReactNode {
  const offline = isHubError(error, 'offline');
  const retryable = !isHubError(error) || ['offline', 'timeout', 'internal', 'upstream', 'unknown'].includes(error.code);
  return (
    <EmptyState action={retryable ? { label: commonCopy.retry, onClick: retry } : undefined}>
      {offline ? commonCopy.state.offlineEmpty : isHubError(error) ? errorMessage(error) : commonCopy.error.unknown}
    </EmptyState>
  );
}

// --- The list ------------------------------------------------------------------------------

/** A header's line as a button that folds its group; folded, it says how many sessions it hides. */
function FoldButton({ folded, onToggle, hidden, children }: { folded: boolean; onToggle: () => void; hidden?: number; children: ReactNode }) {
  return (
    <button type="button" className="place-fold" aria-expanded={!folded} onClick={onToggle}>
      {children}
      {folded && hidden !== undefined ? <span className="place-fold__count">{hidden}</span> : null}
      <Icon name={folded ? 'chevronRight' : 'chevronDown'} size={11} />
    </button>
  );
}

/** What a folded group must still show: a session that needs a hand, failed or works. */
function FoldedStatus({ statuses }: { statuses: readonly WorkStatus[] }) {
  const status = mostUrgent(statuses);
  if (status === 'idle' || status === 'done') return null;
  return (
    <>
      <StatusGlyph work={status} decorative />
      <span className="visually-hidden">{commonCopy.work[status]}</span>
    </>
  );
}

/** The loaded sessions: what waits for the user, the pinned ones, then the tree of the rest. */
function useSessionSections(filter: ListFilter, now: Date) {
  const endpoint = useMemo(() => listEndpointFilter(filter, now), [filter, now.toDateString()]);
  const list = useSessionsList(endpoint);
  const sessions = useMemo(() => list.data?.pages.flatMap((page) => page.data.sessions) ?? [], [list.data]);
  const prompts = usePendingPrompts().data;
  const groups = useMemo(() => {
    const prompted = new Set((prompts ?? []).filter((prompt) => prompt.state === 'pending').map((prompt) => prompt.session_id));
    const own = (session: SessionSummary) => sessionWorkStatus(session, { waitingPrompts: prompted.has(session.id) ? 1 : 0 });
    const { waiting, pinned, rest } = splitSessions(dedupe(sessions), own, Boolean(filter.archived));
    const { roots, under } = nestWorkers(rest);
    const workers = (session: SessionSummary) => under.get(session.id) ?? [];
    // A group says what its workers need too, wherever they are in it.
    const tree = groupByPlace(
      roots,
      (session) => mostUrgent([own(session), ...workers(session).map((row) => own(row.session))]),
      (session) => 1 + workers(session).length,
    );
    const newest = [...rest].sort((a, b) => lastActivity(b) - lastActivity(a));
    const working = newest.filter((session) => own(session) === 'working');
    const recent = newest.filter((session) => own(session) !== 'working');
    return { waiting, pinned, tree, workers, own, working, recent };
  }, [sessions, prompts, filter.archived]);
  return { list, sessions, groups };
}

/** Flat and first, above the filters and the plan (DESIGN §6.7): the sessions that wait for the user. */
export function WaitingSessions({ filter, selectedId, keep, now }: { filter: ListFilter; selectedId: string | null; keep: URLSearchParams; now: Date }) {
  const { waiting } = useSessionSections(filter, now).groups;
  if (waiting.length === 0) return null;
  return (
    <section className="place-computer sessions-waiting" aria-labelledby="sessions-waiting">
      <SectionHeader
        id="sessions-waiting"
        title={commonCopy.statusGroup.needsYou}
        lead={<StatusGlyph work="needsYou" decorative />}
        count={waiting.length}
        countLabel={sessionsCopy.footer.count(waiting.length)}
      />
      <ul className="list-section__rows">
        {waiting.map((session) => (
          <SessionRow key={session.id} session={session} now={now} to={transcriptPath(session.id, {}, keep)} selected={session.id === selectedId} />
        ))}
      </ul>
    </section>
  );
}

export function SessionsListPane({
  filter,
  onFilter,
  selectedId,
  keep,
  now,
}: {
  filter: ListFilter;
  onFilter: (filter: ListFilter) => void;
  selectedId: string | null;
  keep: URLSearchParams;
  now: Date;
}) {
  const facets = useFacets().data;
  const { list, sessions, groups } = useSessionSections(filter, now);
  const { pinned } = groups;
  const sources = list.data?.pages[0]?.data.sources;
  const folds = useFolds();
  const grouped = sessionsGrouped.use() === 1;
  const flat = (label: string, rows: SessionSummary[]) =>
    rows.length > 0 ? (
      <section className="place-computer sessions-flat" aria-label={label}>
        <SectionHeader title={label} count={rows.length} countLabel={sessionsCopy.footer.count(rows.length)} />
        <ul className="list-section__rows">
          {rows.map((session) => (
            <SessionRow key={session.id} session={session} now={now} to={transcriptPath(session.id, {}, keep)} selected={session.id === selectedId} />
          ))}
        </ul>
      </section>
    ) : null;

  let body: ReactNode;
  if (!list.data) {
    body = list.isError ? failureState(list.error, () => void list.refetch()) : <Skeletons count={6} />;
  } else if (sessions.length === 0) {
    body = isDefaultFilter(filter) ? (
      <div className="empty-state">
        <p>{sessionsCopy.empty}</p>
        <p className="t-subheadline">{sessionsCopy.emptyDetail}</p>
        <Link to={paths.devices()} className="button">
          {sessionsCopy.emptyConnect}
        </Link>
      </div>
    ) : (
      <EmptyState action={{ label: sessionsCopy.filter.clear, onClick: () => onFilter({ kind: 'interactive', repo: null, machine: null, period: 'all' }) }}>
        {sessionsCopy.emptyFiltered}
      </EmptyState>
    );
  } else {
    const uploads = uploadsLine(sources?.sessions, now);
    body = (
      <>
        {pinned.length > 0 ? (
          <section className="place-computer" aria-label={manageCopy.pinned}>
            <SectionHeader
              title={manageCopy.pinned}
              lead={<Glyph name="pinned" size={14} />}
              count={pinned.length}
              countLabel={sessionsCopy.footer.count(pinned.length)}
            />
            <ul className="list-section__rows">
              {pinned.map((session) => (
                <SessionRow key={session.id} session={session} now={now} to={transcriptPath(session.id, {}, keep)} selected={session.id === selectedId} />
              ))}
            </ul>
          </section>
        ) : null}
        {grouped ? null : flat(commonCopy.statusGroup.working, groups.working)}
        {grouped ? null : flat(sessionsCopy.recentSection, groups.recent)}
        {(grouped ? groups.tree : []).map((computer, index) => {
          const computerFolded = folds.isFolded('computer', computer.machine);
          return (
            <section key={computer.machine} className="place-computer" aria-labelledby={`sessions-computer-${index}`}>
              <SectionHeader
                id={`sessions-computer-${index}`}
                title={computer.machine}
                lead={<Glyph name="computer" size={14} />}
                note={computerFolded ? <FoldedStatus statuses={computer.repos.flatMap((repo) => repo.branches.map((branch) => branch.status))} /> : null}
                count={computer.count}
                countLabel={sessionsCopy.footer.count(computer.count)}
                expanded={!computerFolded}
                onToggle={() => folds.toggle('computer', computer.machine)}
              />
              {(computerFolded ? [] : computer.repos).map((repo) => {
                const repoFolded = folds.isFolded('repo', repo.key);
                return (
                  <div key={repo.key} className="place-repo">
                    <h3 className={`place-repo__head${repo.repo ? '' : ' t-secondary'}`}>
                      <FoldButton
                        folded={repoFolded}
                        onToggle={() => folds.toggle('repo', repo.key)}
                        hidden={repo.branches.reduce((count, branch) => count + branch.sessions.length, 0)}
                      >
                        <Glyph name="folder" size={13} />
                        <span className="place-repo__name">{repo.repo ?? sessionsCopy.place.noRepo}</span>
                        {repoFolded ? <FoldedStatus statuses={repo.branches.map((branch) => branch.status)} /> : null}
                      </FoldButton>
                    </h3>
                    {(repoFolded ? [] : repo.branches).map((branch) => {
                      const branchFolded = folds.isFolded('branch', branch.key);
                      return (
                        <div key={branch.key} className="place-branch">
                          <h4 className="place-branch__head">
                            <FoldButton folded={branchFolded} onToggle={() => folds.toggle('branch', branch.key)} hidden={branch.sessions.length}>
                              {/* The node carries its most urgent session's state; an idle one keeps the plain branch mark. */}
                              {branch.status === 'idle' ? <Glyph name="branch" size={12} /> : <StatusGlyph work={branch.status} decorative />}
                              <span className={`place-branch__name${branch.branch ? ' t-mono' : ' t-secondary'}`}>
                                {branch.branch ?? sessionsCopy.place.noBranch}
                              </span>
                              {branch.worktree ? (
                                <span className="capsule place-branch__worktree">{sessionsCopy.place.worktree(branch.worktree)}</span>
                              ) : null}
                              {branch.status === 'idle' ? null : <span className="visually-hidden">{commonCopy.work[branch.status]}</span>}
                            </FoldButton>
                          </h4>
                          {branchFolded ? null : (
                            <ul className="list-section__rows">
                              {branch.sessions.map((session) => {
                                const workers = groups.workers(session);
                                const workersFolded = folds.isFolded('workers', session.id);
                                return (
                                  <Fragment key={session.id}>
                                    <SessionRow session={session} now={now} grouped to={transcriptPath(session.id, {}, keep)} selected={session.id === selectedId} />
                                    {workers.length > 0 ? (
                                      <li>
                                        <div className="place-branch__head session-workers__head">
                                          <FoldButton folded={workersFolded} onToggle={() => folds.toggle('workers', session.id)}>
                                            {workersFolded ? <FoldedStatus statuses={workers.map((row) => groups.own(row.session))} /> : null}
                                            <span>{workersCopy.summary(session.workers?.running ?? 0, workers.length)}</span>
                                          </FoldButton>
                                        </div>
                                        {workersFolded ? null : (
                                          <ul className="session-workers" aria-label={workersCopy.title}>
                                            {workers.map((row) => (
                                              <SessionRow
                                                key={row.session.id}
                                                session={row.session}
                                                now={now}
                                                grouped
                                                nested={row.level === 1}
                                                to={transcriptPath(row.session.id, {}, keep)}
                                                selected={row.session.id === selectedId}
                                              />
                                            ))}
                                          </ul>
                                        )}
                                      </li>
                                    ) : null}
                                  </Fragment>
                                );
                              })}
                            </ul>
                          )}
                        </div>
                      );
                    })}
                  </div>
                );
              })}
            </section>
          );
        })}
        {list.hasNextPage ? (
          <MoreRows
            failed={list.isFetchNextPageError}
            onMore={() => void list.fetchNextPage()}
            page={list.data.pages.length}
          />
        ) : null}
        <footer className="sessions-footer t-footnote t-secondary">
          {facets ? (
            <p>
              {[facets.indexed_since ? indexedSince(facets.indexed_since, now) : null, sessionsCopy.footer.count(facets.sessions)]
                .filter(Boolean)
                .join(' · ')}
            </p>
          ) : null}
          {uploads ? <p aria-label={sessionsCopy.footer.uploads(uploads)}>{uploads}</p> : null}
        </footer>
      </>
    );
  }

  return (
    <>
      {list.data && list.isError && !list.isFetchNextPageError ? (
        <div className="sessions-banner">
          <Banner icon="warning" action={{ label: commonCopy.retry, onClick: () => void list.refetch() }}>
            {isHubError(list.error) ? errorMessage(list.error) : commonCopy.error.unknown}
          </Banner>
        </div>
      ) : null}
      <div>{body}</div>
    </>
  );
}

const lastActivity = (session: SessionSummary) => (parseInstant(session.last_at) ?? parseInstant(session.started_at))?.getTime() ?? 0;

/** "Filter", beside the search field: every filter of the list and how it is grouped. */
export function FilterMenu({ filter, onChange }: { filter: ListFilter; onChange: (filter: ListFilter) => void }) {
  const [open, setOpen] = useState(false);
  const root = useRef<HTMLDivElement>(null);
  const button = useRef<HTMLButtonElement>(null);
  const grouped = sessionsGrouped.use() === 1;
  const copy = sessionsCopy.filter;
  useEffect(() => {
    if (!open) return;
    const onDown = (event: MouseEvent) => {
      if (!root.current?.contains(event.target as Node)) setOpen(false);
    };
    document.addEventListener('mousedown', onDown);
    return () => document.removeEventListener('mousedown', onDown);
  }, [open]);
  return (
    <div
      className="sessions-filter-menu"
      ref={root}
      onKeyDown={(event) => {
        if (!open || event.key !== 'Escape') return;
        event.preventDefault();
        event.stopPropagation();
        setOpen(false);
        button.current?.focus();
      }}
    >
      <button
        ref={button}
        type="button"
        className="button"
        aria-haspopup="dialog"
        aria-expanded={open}
        onClick={() => setOpen((value) => !value)}
      >
        <Icon name="filter" size={14} />
        {copy.button}
      </button>
      {open ? (
        <div className="sessions-filter-menu__panel" role="dialog" aria-label={copy.button}>
          <FilterBar filter={filter} onChange={onChange} />
          <label className="sessions-filter-menu__group">
            <input type="checkbox" checked={grouped} onChange={(event) => sessionsGrouped.set(event.target.checked ? 1 : 0)} />
            {copy.grouped}
          </label>
        </div>
      ) : null}
    </div>
  );
}

/** The filters in force, under the search field, each removed on its own. */
export function ActiveFilters({ filter, onChange }: { filter: ListFilter; onChange: (filter: ListFilter) => void }) {
  const copy = sessionsCopy.filter;
  const active: [string, Partial<ListFilter>][] = [];
  if (filter.kind === 'automation') active.push([copy.automation, { kind: 'interactive' }]);
  if (filter.kind === 'all') active.push([copy.everyKind, { kind: 'interactive' }]);
  if (filter.archived) active.push([manageCopy.archivedFilter, { archived: false }]);
  if (filter.repo) active.push([filter.repo, { repo: null }]);
  if (filter.machine) active.push([filter.machine, { machine: null }]);
  if (filter.period !== 'all') active.push([filter.period === 'week' ? copy.periodWeek : copy.periodMonth, { period: 'all' }]);
  if (active.length === 0) return null;
  return (
    <div className="sessions-filters" role="group" aria-label={copy.active}>
      {active.map(([label, reset]) => (
        <button
          key={label}
          type="button"
          className="chip-toggle is-active"
          aria-label={copy.remove(label)}
          onClick={() => onChange({ ...filter, ...reset })}
        >
          {label}
          <Glyph name="close" size={10} />
        </button>
      ))}
    </div>
  );
}

function dedupe(sessions: SessionSummary[]): SessionSummary[] {
  const seen = new Set<string>();
  return sessions.filter((session) => (seen.has(session.id) ? false : (seen.add(session.id), true)));
}

// --- Search --------------------------------------------------------------------------------

export function ScopePickerRow({ scope, onChange }: { scope: SearchScope; onChange: (scope: SearchScope) => void }) {
  const copy = sessionsCopy.search;
  const scopes: [SearchScope, string][] = [
    ['all', copy.scopeAll],
    ['titles', copy.scopeTitles],
    ['messages', copy.scopeMessages],
  ];
  const onKey = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
    event.preventDefault();
    const index = scopes.findIndex(([value]) => value === scope);
    const next = scopes[(index + (event.key === 'ArrowRight' ? 1 : scopes.length - 1)) % scopes.length]![0];
    onChange(next);
    event.currentTarget.querySelector<HTMLButtonElement>(`[data-scope="${next}"]`)?.focus();
  };
  return (
    <div className="segmented sessions-scope" role="radiogroup" aria-label={copy.scope} onKeyDown={onKey}>
      {scopes.map(([value, label]) => (
        <button
          key={value}
          type="button"
          role="radio"
          aria-checked={value === scope}
          tabIndex={value === scope ? 0 : -1}
          data-scope={value}
          className={`segmented__item${value === scope ? ' is-checked' : ''}`}
          onClick={() => onChange(value)}
        >
          {label}
        </button>
      ))}
    </div>
  );
}

/** One snippet under its session: "Toi · 14:02", then the text with the hit highlighted. */
function HitRow({ hit, to, agent }: { hit: SearchHit; to: string; agent?: string | null }) {
  const at = parseInstant(hit.ts);
  const label = `${roleLabel(hit.role, hit.stream !== 'main', agent)}${at ? ` · ${clock(at)}` : ''}`;
  return (
    <li className="hit-row">
      <Link to={to} className="hit-row__link" data-list-row title={sessionsCopy.search.hitHint}>
        <span className="hit-row__label">
          <Glyph name={hit.role === 'user' ? 'person' : 'sparkle'} size={11} />
          {label}
        </span>
        <span className="hit-row__snippet" data-hub-content>
          <Snippet text={hit.snippet} />
        </span>
      </Link>
    </li>
  );
}

export function Snippet({ text }: { text: string }) {
  return (
    <>
      {highlightRuns(plainSnippet(text)).map((run, index) =>
        splitSecrets(run.text).map((part, k) =>
          part.secret ? (
            <span key={`${index}-${k}`} className="secret-mark">
              {part.text}
            </span>
          ) : run.match ? (
            <mark key={`${index}-${k}`} className="hit-mark">
              {part.text}
            </mark>
          ) : (
            <span key={`${index}-${k}`}>{part.text}</span>
          ),
        ),
      )}
    </>
  );
}

export function SearchResultsPane({
  raw,
  scope,
  kind,
  selectedId,
  keep,
  now,
  onPick,
}: {
  raw: string;
  scope: SearchScope;
  kind: SessionKind;
  selectedId: string | null;
  keep: URLSearchParams;
  now: Date;
  onPick: () => void;
}) {
  const settled = useDebounced(raw.trim(), 250);
  const [automationsFor, setAutomationsFor] = useState<string | null>(null);
  const includeAutomations = automationsFor === settled;
  const searchKind: SessionKind = includeAutomations ? 'all' : kind;
  const query = useMemo(() => parseQuery(settled, scope), [settled, scope]);
  const filter = useMemo(() => queryFilter(query, searchKind), [query, searchKind]);
  const words = query.text.length > 0;
  const search = useSessionSearch(query.text, scope, filter, words && settled.length > 0);
  const matching = useSessionsList(filter, !words && hasTokens(query));
  const typing = settled !== raw.trim();

  const noResult = (
    <EmptyState
      action={
        !includeAutomations && kind === 'interactive'
          ? { label: sessionsCopy.search.includeAutomations, onClick: () => setAutomationsFor(settled) }
          : undefined
      }
    >
      {!words
        ? sessionsCopy.emptyFiltered
        : scope === 'titles'
          ? sessionsCopy.search.noResultTitles(query.text)
          : sessionsCopy.search.noResult(query.text)}
    </EmptyState>
  );

  let body: ReactNode;
  if (words) {
    const pages = search.data?.pages ?? [];
    const first = pages[0];
    if (!first) {
      body = search.isError && !typing ? failureState(search.error, () => void search.refetch()) : <Skeletons count={4} />;
    } else {
      const results = pages.flatMap((page) => page.results);
      const header =
        first.total_messages === 0
          ? sessionsCopy.search.titleMatches(first.total_sessions)
          : `${sessionsCopy.search.results(first.total_messages)} ${sessionsCopy.search.inSessions(first.total_sessions)}`;
      body =
        results.length === 0 ? (
          noResult
        ) : (
          <section className="list-section" aria-labelledby="sessions-search-header">
            <h2 className="sessions-results__header t-footnote" id="sessions-search-header" aria-live="polite">
              {header}
            </h2>
            <ul className="list-section__rows" onClick={onPick}>
              {results.map((result) => (
                <SearchResult key={result.session.id} result={result} selectedId={selectedId} keep={keep} now={now} />
              ))}
            </ul>
            {search.hasNextPage ? (
              <MoreRows failed={search.isFetchNextPageError} onMore={() => void search.fetchNextPage()} page={pages.length} />
            ) : null}
          </section>
        );
    }
  } else if (hasTokens(query)) {
    const sessions = matching.data?.pages.flatMap((page) => page.data.sessions) ?? [];
    if (!matching.data) {
      body = matching.isError ? failureState(matching.error, () => void matching.refetch()) : <Skeletons count={4} />;
    } else {
      body =
        sessions.length === 0 ? (
          noResult
        ) : (
          <section className="list-section" aria-labelledby="sessions-search-header">
            <h2 className="sessions-results__header t-footnote" id="sessions-search-header">
              {sessionsCopy.search.matching}
            </h2>
            <ul className="list-section__rows" onClick={onPick}>
              {dedupe(sessions).map((session) => (
                <SessionRow
                  key={session.id}
                  session={session}
                  now={now}
                  to={transcriptPath(session.id, {}, keep)}
                  selected={session.id === selectedId}
                />
              ))}
            </ul>
            {matching.hasNextPage ? (
              <MoreRows
                failed={matching.isFetchNextPageError}
                onMore={() => void matching.fetchNextPage()}
                page={matching.data.pages.length}
              />
            ) : null}
          </section>
        );
    }
  } else {
    body = <Skeletons count={4} />;
  }

  return <div data-list>{body}</div>;
}

function SearchResult({
  result,
  selectedId,
  keep,
  now,
}: {
  result: { session: SessionSummary; hits: SearchHit[] };
  selectedId: string | null;
  keep: URLSearchParams;
  now: Date;
}) {
  return (
    <>
      <SessionRow
        session={result.session}
        now={now}
        showsLastPrompt={false}
        to={transcriptPath(result.session.id, {}, keep)}
        selected={result.session.id === selectedId}
      />
      {result.hits.length > 0 ? (
        <li>
          <ul className="hit-rows">
            {result.hits.map((hit) => (
              <HitRow
                agent={result.session.agent}
                key={`${hit.stream}:${hit.index}`}
                hit={hit}
                to={transcriptPath(result.session.id, { message: hit.index, agent: hit.stream }, keep)}
              />
            ))}
          </ul>
        </li>
      ) : null}
    </>
  );
}

/** An active but empty search: recent searches, the tokens, and the five latest sessions. */
export function SearchHome({
  recents,
  onRecent,
  onClearRecents,
  onToken,
  latest,
  keep,
  now,
}: {
  recents: string[];
  onRecent: (text: string) => void;
  onClearRecents: () => void;
  onToken: (token: string) => void;
  latest: SessionSummary[];
  keep: URLSearchParams;
  now: Date;
}) {
  const facets = useFacets().data;
  const copy = sessionsCopy.search;
  return (
    <div data-list>
      {recents.length > 0 ? (
        <section className="list-section" aria-labelledby="sessions-recents">
          <div className="sessions-home__head">
            <SectionHeader id="sessions-recents" title={copy.recent} />
            <button type="button" className="button button--plain t-footnote" onClick={onClearRecents}>
              {copy.recentClear}
            </button>
          </div>
          <ul className="list-section__rows">
            {recents.map((recent) => (
              <li key={recent} className="row">
                <button type="button" className="row__link sessions-recent" data-list-row onClick={() => onRecent(recent)}>
                  <span className="row__lead t-secondary">
                    <Glyph name="history" size={15} />
                  </span>
                  <span className="row__main">
                    <span className="row__title">{recent}</span>
                  </span>
                  <span />
                </button>
              </li>
            ))}
          </ul>
        </section>
      ) : null}
      <section className="list-section" aria-labelledby="sessions-tokens">
        <SectionHeader id="sessions-tokens" title={copy.tokens} />
        <div className="sessions-tokens">
          {tokenSuggestions(facets, latest, now).map((token) => (
            <button
              key={token}
              type="button"
              className="capsule capsule--tint capsule--button t-mono"
              onClick={() => onToken(token)}
              aria-label={copy.tokenAdd(token)}
            >
              <Glyph name="plus" size={11} />
              {token}
            </button>
          ))}
        </div>
      </section>
      {latest.length > 0 ? (
        <section className="list-section" aria-labelledby="sessions-latest">
          <SectionHeader id="sessions-latest" title={copy.latest} />
          <ul className="list-section__rows">
            {latest.map((session) => (
              <SessionRow key={session.id} session={session} now={now} to={transcriptPath(session.id, {}, keep)} />
            ))}
          </ul>
        </section>
      ) : null}
    </div>
  );
}
