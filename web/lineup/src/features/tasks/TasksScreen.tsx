/**
 * The assistant's tasks (DESIGN §7.11): Aujourd’hui, À venir, Faites (folded). Read-mostly: a task
 * is written by asking the assistant; here it is passed for today, cancelled or moved to the other
 * space. A row unfolds to what the task does, when it started, and its buttons.
 */

import { useMemo, useState } from 'react';
import { isHubError } from '../../api/errors';
import { Banner, EmptyState, ListSection, SkeletonRow, SpaceMarker, StatusGlyph } from '../../design/components';
import { Icon } from '../../design/Icon';
import { commonCopy, errorMessage } from '../../shared/copy';
import { agoAge, parseInstant } from '../../shared/format';
import { level } from '../../shared/freshness';
import { useNow } from '../../shared/hooks';
import { focusedRowId, useScreenKeys } from '../../shared/keys';
import { inScope, useScope } from '../../shared/scope';
import { tasksCopy as copy } from './copy';
import { taskOffer, TaskText, type TaskLine, type TaskSection } from './tasksModel';
import { useTasks } from './useTasks';
import './tasks.css';

export function TasksScreen() {
  const { scope } = useScope();
  const now = useNow(30_000);
  const { query, data, tasks, readOnly, actions, staged, canceled } = useTasks();
  const [unfolded, setUnfolded] = useState<ReadonlySet<string>>(new Set());
  const [showsPast, setShowsPast] = useState(false);

  const text = useMemo(() => new TaskText(now), [now]);
  const shown = useMemo(() => inScope(tasks, scope), [tasks, scope]);
  const showsSpace = new Set(shown.map((task) => task.space)).size > 1;
  const lines: Record<TaskSection, TaskLine[]> = {
    today: text.lines(shown, 'today'),
    later: text.lines(shown, 'later'),
    past: text.lines(shown, 'past'),
  };
  const title = scope === 'all' ? copy.title : copy.titleIn(scope === 'pro' ? commonCopy.space.pro : commonCopy.space.perso);

  const toggle = (id: string) =>
    setUnfolded((current) => {
      const next = new Set(current);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  useScreenKeys(({ key, mod, shift }) => {
    if (mod && !shift && key === 'z') return actions.undoLast();
    const id = focusedRowId('tasks');
    const task = id ? tasks.find((candidate) => candidate.id === id) : undefined;
    if (!task) return false;
    const offer = taskOffer(task, text, readOnly);
    if (!mod && (key === 's' || key === 'e') && offer.skip) {
      actions.skip(task);
      return true;
    }
    if (((!mod && key === 'Delete') || (mod && key === 'Backspace')) && offer.cancel) {
      actions.cancel(task);
      return true;
    }
    return false;
  });

  const notes = data?.sources.notes;
  const freshness = notes ? { source: 'notes' as const, value: notes } : null;
  const refreshedAt = parseInstant(notes?.refreshed_at);
  const stale = freshness && refreshedAt && level(freshness, now) === 'stale' ? copy.bannerStale(agoAge(refreshedAt, now)) : null;
  const aging = freshness ? level(freshness, now) !== 'fresh' : false;

  const rows = (section: TaskLine[]) =>
    section.map((line) => (
      <TaskRow
        key={line.task.id}
        line={line}
        text={text}
        digestTitle={line.task.folded_into ? (tasks.find((task) => task.id === line.task.folded_into)?.title ?? null) : null}
        showsSpace={showsSpace}
        pending={staged.has(line.task.id)}
        canceledHere={canceled.has(line.task.id)}
        unfolded={unfolded.has(line.task.id)}
        onToggle={() => toggle(line.task.id)}
        readOnly={readOnly}
        onSkip={() => actions.skip(line.task)}
        onCancel={() => actions.cancel(line.task)}
        onMove={() => actions.move(line.task, line.task.space === 'pro' ? 'perso' : 'pro')}
      />
    ));

  let body;
  if (!data) {
    if (query.error && isHubError(query.error)) {
      body = (
        <EmptyState action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
          {query.error.code === 'offline' ? commonCopy.state.offlineEmpty : errorMessage(query.error)}
        </EmptyState>
      );
    } else {
      body = (
        <div aria-busy="true">
          {(['today', 'later'] as const).map((section, group) => (
            <ListSection key={section} title={copy.section[section]}>
              {Array.from({ length: 3 }, (_, index) => (
                <SkeletonRow key={index} seed={group * 10 + index} />
              ))}
            </ListSection>
          ))}
        </div>
      );
    }
  } else {
    body = (
      <>
        {lines.today.length === 0 && lines.later.length === 0 ? (
          <div className="tasks__empty">
            <EmptyState>{copy.empty}</EmptyState>
            <p className="t-subheadline t-secondary tasks__empty-detail">{copy.emptyDetail}</p>
          </div>
        ) : null}
        {(['today', 'later'] as const).map((section) =>
          lines[section].length > 0 ? (
            <section key={section} className="tasks-section" aria-labelledby={`tasks-${section}`}>
              <h2 className="tasks-section__title t-section-header" id={`tasks-${section}`}>
                <span>{copy.section[section]}</span>
                <span className="tasks-section__count" aria-label={copy.count(lines[section].length)}>
                  {lines[section].length}
                </span>
              </h2>
              <ul className="list-section__rows">{rows(lines[section])}</ul>
            </section>
          ) : null,
        )}
        {lines.past.length > 0 ? (
          <section className="tasks-section" aria-labelledby="tasks-past">
            <h2 className="tasks-section__title t-section-header" id="tasks-past">
              <button
                type="button"
                className="tasks-fold"
                aria-expanded={showsPast}
                aria-controls="tasks-past-rows"
                onClick={() => setShowsPast((open) => !open)}
              >
                <span>{copy.section.past}</span>
                <span className="tasks-section__count" aria-label={copy.count(lines.past.length)}>
                  {lines.past.length}
                </span>
                <Icon name={showsPast ? 'chevronDown' : 'chevronRight'} size={11} />
              </button>
            </h2>
            {showsPast ? (
              <ul className="list-section__rows" id="tasks-past-rows">
                {rows(lines.past)}
              </ul>
            ) : null}
          </section>
        ) : null}
        <footer className="tasks-footer">
          <p className="tasks-footer__line t-footnote t-secondary">
            <Icon name="sparkles" size={13} />
            {copy.footer.askAssistant}
          </p>
          {refreshedAt ? (
            <p className={`tasks-footer__line t-caption${aging ? ' tasks-footer__line--aging' : ' t-secondary'}`}>
              {aging ? <Icon name="warning" size={12} /> : null}
              {copy.footer.synced(agoAge(refreshedAt, now))}
            </p>
          ) : null}
        </footer>
      </>
    );
  }

  return (
    <div className="tasks" data-list>
      <header className="tasks__header">
        <h1 className="t-title2 screen-title">{title}</h1>
      </header>
      {stale ? (
        <div className="tasks__banners">
          <Banner tone="amber" icon="warning" action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
            {stale}
          </Banner>
        </div>
      ) : null}
      {body}
    </div>
  );
}

function TaskRow({
  line,
  text,
  digestTitle,
  showsSpace,
  pending,
  canceledHere,
  unfolded,
  onToggle,
  readOnly,
  onSkip,
  onCancel,
  onMove,
}: {
  line: TaskLine;
  text: TaskText;
  digestTitle: string | null;
  showsSpace: boolean;
  pending: boolean;
  canceledHere: boolean;
  unfolded: boolean;
  onToggle: () => void;
  readOnly: boolean;
  onSkip: () => void;
  onCancel: () => void;
  onMove: () => void;
}) {
  const { task, nested } = line;
  const words = text.context(task, canceledHere);
  const context = nested ? words.slice(0, 1) : words;
  const time = task.state !== 'past' ? text.timeText(task) : null;
  const offer = taskOffer(task, text, readOnly);
  const dimmed = task.state === 'past' || text.skippedToday(task);
  const details: string[] = [];
  if (digestTitle) details.push(copy.row.folded(digestTitle));
  if (pending) details.push(copy.row.pending);
  const schedule = text.schedule(task);
  const hasUnfold = Boolean(task.details) || offer.skip || offer.cancel || offer.move || Boolean(schedule);
  const bodyId = `task-${task.id}-detail`;

  return (
    <li className={`row task-row${nested ? ' task-row--nested' : ''}${dimmed ? ' task-row--dimmed' : ''}`} data-row-id={task.id}>
      <div className="task-row__box">
        <button
          type="button"
          className="row__link task-row__head"
          data-list-row
          aria-expanded={hasUnfold ? unfolded : undefined}
          aria-controls={hasUnfold && unfolded ? bodyId : undefined}
          onClick={hasUnfold ? onToggle : undefined}
        >
          <span className="row__lead">
            {task.state === 'past' ? (
              <StatusGlyph status="ready" />
            ) : (
              <span className="row__symbol task-row__symbol">
                <Icon name={nested ? 'tasks' : 'sparkles'} size={16} />
              </span>
            )}
          </span>
          <span className="row__main">
            <span className="row__title-line">
              <span className="row__title">{task.title}</span>
            </span>
            {context.length > 0 || task.digest ? (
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
                {task.digest ? <span className="capsule">{copy.row.digest(task.digest_of ?? 0)}</span> : null}
              </span>
            ) : null}
            {details.length > 0 ? <span className="task-row__detail t-footnote">{details.join(' · ')}</span> : null}
          </span>
          <span className="row__meta">
            {time ? <span className="row__trailing t-caption">{time}</span> : null}
            {showsSpace ? <SpaceMarker space={task.space} /> : null}
          </span>
        </button>
        {hasUnfold && unfolded ? (
          <div className="task-row__unfold" id={bodyId}>
            {task.details ? <p className="task-row__text">{task.details}</p> : null}
            {schedule ? <p className="t-footnote t-secondary">{schedule}</p> : null}
            {offer.skip || offer.cancel || offer.move ? (
              <div className="task-row__actions">
                {offer.skip ? (
                  <button type="button" className="button button--primary" onClick={onSkip}>
                    {copy.action.skip}
                  </button>
                ) : null}
                {offer.cancel ? (
                  <button type="button" className="button" onClick={onCancel}>
                    {copy.action.cancel}
                  </button>
                ) : null}
                {offer.move ? (
                  <button type="button" className="button" onClick={onMove}>
                    {task.space === 'pro' ? copy.action.movePerso : copy.action.movePro}
                  </button>
                ) : null}
              </div>
            ) : null}
          </div>
        ) : null}
      </div>
    </li>
  );
}
