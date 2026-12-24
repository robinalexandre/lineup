/**
 * Aujourd'hui (DESIGN §5): the date, the sentence, then the sections in order, each only
 * when it has something: À traiter (five rows, then "Tout voir"), which the sentence counts,
 * En cours, Nouveautés, Depuis hier (mornings), Aujourd'hui, Reprendre, Prêt (folded). One
 * freshness chip per source at the foot. Every row leads to its item's deep link path. In Tout
 * and Perso, the Perso hero card (§7.1) sits after En cours.
 */

import { useState, type ReactNode } from 'react';
import { Link } from 'react-router';
import { isTerminalRow, type AttentionItem, type Overview } from '../../api/overview';
import type { Scope } from '../../api/types';
import { isHubError } from '../../api/errors';
import { paths } from '../../app/links';
import { BandGauge, gaugeState } from '../../design/BandGauge';
import {
  Banner,
  EmptyState,
  ErrorChip,
  FreshnessChip,
  ItemRow,
  itemStatusOf,
  ListSection,
  SkeletonRow,
  StatusGlyph,
  statusTone,
  type ContextPart,
} from '../../design/components';
import { Icon } from '../../design/Icon';
import { commonCopy, errorMessage } from '../../shared/copy';
import { agoAge, compactAge, dayKicker, elapsed, number, parseInstant } from '../../shared/format';
import { bannerText, level, sourceName } from '../../shared/freshness';
import { useNow } from '../../shared/hooks';
import { hostCapsules } from '../../shared/hosts';
import { useScreenKeys } from '../../shared/keys';
import { inScope, useScope } from '../../shared/scope';
import { useOverview } from '../../shared/useOverview';
import { moveInList } from '../../shell/useShortcuts';
import { sessionWorkStatus } from '../../shared/workStatus';
import { mealsCopy } from '../meals/copy';
import { bandsOf } from '../meals/mealsModel';
import { offers } from '../../shared/assistant';
import { todayCopy, type TodaySectionId } from './copy';
import { PersoHero } from './PersoHero';
import { attentionUnread, useOpenRow } from './useNeedsYou';
import { readsAsNews, rowKey, useNewsReads, type NewsReads } from './useNewsReads';
import {
  ATTENTION_LIMIT,
  checkedAt,
  footerSources,
  isFeminine,
  isRef,
  itemLink,
  itemStatus,
  offeredOverview,
  itemReasonPhrase,
  readyLines,
  reminderTime,
  resumeSessions,
  sessionTitle,
  sourceErrors,
  taskTime,
  todayLayout,
  todaySentence,
  workoutLine,
} from './todayModel';
import './today.css';

/** The sections above the Perso hero card. */
const comesFirst = (id: TodaySectionId) => id === 'attention' || id === 'running';

/** E on the focused row presses the button the row shows, and moves on to the next row. */
function markFocusedRow(): boolean {
  const row = document.activeElement?.closest('[data-list-row]')?.closest('li');
  const button = row?.querySelector<HTMLButtonElement>('button.today-read');
  if (!button) return false;
  moveInList(1);
  button.click();
  return true;
}

export function TodayScreen() {
  const { scope } = useScope();
  const overview = useOverview();
  const now = useNow(30_000);
  const reads = useNewsReads();
  const openRow = useOpenRow();
  const value = overview.data?.data;
  useScreenKeys(({ key, mod, shift }) => {
    if (mod) return !shift && key === 'z' ? reads.undoLast() : false;
    return !shift && key === 'e' ? markFocusedRow() : false;
  });

  if (!value) {
    if (overview.error && isHubError(overview.error)) {
      const offline = overview.error.code === 'offline';
      return (
        <div className="today" data-list>
          <TodayHeader now={now} headline={null} detail={null} rounded={scope === 'perso'} />
          <EmptyState action={{ label: commonCopy.retry, onClick: () => void overview.refetch() }}>
            {offline ? commonCopy.state.offlineEmpty : errorMessage(overview.error)}
          </EmptyState>
        </div>
      );
    }
    return (
      <div className="today" aria-busy="true">
        <TodayHeader now={now} headline={null} detail={commonCopy.preparing} rounded={scope === 'perso'} />
        {[4, 3].map((rows, group) => (
          <ListSection key={group} title={todayCopy.section.attention}>
            {Array.from({ length: rows }, (_, index) => (
              <SkeletonRow key={index} seed={group * 10 + index} />
            ))}
          </ListSection>
        ))}
      </div>
    );
  }

  return (
    <TodayContent
      overview={value}
      scope={scope}
      now={now}
      fetchedAt={overview.dataUpdatedAt}
      retry={() => void overview.refetch()}
      hero={<PersoHero lastWorkout={value.today.last_workout} schedule={value.today.workout_schedule} />}
      reads={reads}
      openRow={openRow}
    />
  );
}

export function TodayContent({
  overview: served,
  scope,
  now,
  fetchedAt = 0,
  retry,
  hero = null,
  reads,
  openRow,
}: {
  overview: Overview;
  scope: Scope;
  now: Date;
  fetchedAt?: number;
  retry: () => void;
  /** The Perso hero card, shown outside Pro. */
  hero?: ReactNode;
  /** « Marquer comme lu » and « Tout marquer lu » in « Nouveautés »; none without it. */
  reads?: NewsReads;
  /** A row of À traiter opened: read on every device (§5.1). */
  openRow?: (item: AttentionItem) => void;
}) {
  const offered = offeredOverview(served);
  const notHidden = (item: AttentionItem) => !reads?.hidden.has(rowKey(item));
  const overview = reads ? { ...offered, news: offered.news.filter(notHidden), attention: offered.attention.filter(notHidden) } : offered;
  const layout = todayLayout(overview, scope, now);
  const sentence = todaySentence(overview, scope, checkedAt(overview, fetchedAt), now);
  const footer = footerSources(overview, scope);
  const errors = sourceErrors(footer);
  const stale = footer.filter((f) => level(f, now) === 'stale' && f.value.refreshed_at !== null);
  const adoStale = stale.some((f) => f.source === 'ado');
  const showsSpace = scope === 'all';

  const row = (item: AttentionItem) => (
    <TodayItemRow key={`${item.kind}:${item.id}`} item={item} showsSpace={showsSpace} asLastSeen={adoStale} now={now} />
  );
  // À traiter is the "Needs you" inbox (§5.1): its dot is "not opened yet, on any device".
  const attentionRow = (item: AttentionItem) => (
    <TodayItemRow
      key={`${item.kind}:${item.id}`}
      item={item}
      showsSpace={showsSpace}
      asLastSeen={adoStale}
      now={now}
      needsYou
      onOpen={openRow ? () => openRow(item) : undefined}
      onHandled={reads?.markHandled && item.version !== undefined ? () => reads.markHandled?.(item) : undefined}
    />
  );

  const section = (id: TodaySectionId) => {
    switch (id) {
      case 'running':
        return (
          <ListSection key={id} id="today-running" title={todayCopy.section.running}>
            {inScope(overview.running, scope).map((item) => (
              <TodayRunningRow key={`${item.kind}:${item.id}`} item={item} showsSpace={showsSpace} />
            ))}
          </ListSection>
        );
      case 'attention':
        return (
          <FoldedSection
            key={id}
            id="today-attention"
            title={todayCopy.section.attention}
            items={layout.attention}
            render={attentionRow}
            before={layout.failures.map((failure) => (
              <li key={failure} className="today-failure">
                <Icon name="warning" size={16} />
                <span className="today-failure__text">
                  {todayCopy.failure[failure]}
                  {failure === 'ado' ? <span className="t-subheadline">{commonCopy.freshness.adoNote}</span> : null}
                </span>
                {failure !== 'ado' ? (
                  <button type="button" className="button button--plain" onClick={retry}>
                    {commonCopy.retry}
                  </button>
                ) : null}
              </li>
            ))}
          />
        );
      case 'news': {
        const news = inScope(overview.news, scope);
        const readable = news.filter(readsAsNews);
        const newsRow = (item: AttentionItem) => (
          <TodayItemRow
            key={`${item.kind}:${item.id}`}
            item={item}
            showsSpace={showsSpace}
            asLastSeen={adoStale}
            now={now}
            onRead={reads && readsAsNews(item) ? () => reads.markRead(item) : undefined}
            readSlot={reads !== undefined && readable.length > 0}
          />
        );
        return (
          <FoldedSection
            key={id}
            id="today-news"
            title={todayCopy.section.news}
            items={news}
            render={newsRow}
            action={
              reads && readable.length > 0 ? { label: todayCopy.read.all, onClick: () => reads.markAllRead(readable) } : undefined
            }
          />
        );
      }
      case 'sinceYesterday':
        return (
          <FoldedSection
            key={id}
            id="today-since-yesterday"
            title={todayCopy.section.sinceYesterday}
            items={inScope(overview.since_yesterday, scope)}
            render={row}
          />
        );
      case 'today':
        return <TodayRows key={id} overview={overview} scope={scope} now={now} />;
      case 'resume':
        return (
          <ListSection key={id} id="today-resume" title={todayCopy.section.resume}>
            {resumeSessions(overview, scope).map((session) => {
              const last = parseInstant(session.last_at);
              const context: ContextPart[] = [];
              if (session.repo) context.push({ text: session.repo, mono: true });
              context.push({
                text: last ? todayCopy.session.when(agoAge(last, now), session.machine) : session.machine,
              });
              return (
                <ItemRow
                  key={session.id}
                  to={paths.session(session.id)}
                  title={sessionTitle(session)}
                  status={itemStatusOf(sessionWorkStatus(session))}
                  context={context}
                />
              );
            })}
          </ListSection>
        );
      case 'ready':
        return <ReadySection key={id} items={inScope(overview.ready, scope)} render={row} />;
    }
  };

  return (
    <div className="today" data-list>
      <TodayHeader now={now} headline={sentence.headline} detail={sentence.detail} rounded={scope === 'perso'} />
      {stale.length > 0 ? (
        <div className="today__banners">
          <Banner
            tone="amber"
            icon="warning"
            action={stale.some((f) => f.source !== 'ado') ? { label: commonCopy.retry, onClick: retry } : undefined}
          >
            {stale.length === 1
              ? bannerText(stale[0]!, now)
              : commonCopy.freshness.staleMany(stale.map((f) => sourceName(f.source)).join(', '))}
          </Banner>
        </div>
      ) : null}
      {layout.sections.filter(comesFirst).map(section)}
      {scope !== 'pro' ? hero : null}
      {layout.sections.filter((id) => !comesFirst(id)).map(section)}
      {footer.length > 0 ? (
        <footer className="today__footer">
          {footer.map((freshness) => (
            <FreshnessChip key={freshness.source} freshness={freshness} now={now} />
          ))}
          {errors.length > 0 ? <ErrorChip errors={errors} /> : null}
        </footer>
      ) : null}
    </div>
  );
}

function TodayHeader({
  now,
  headline,
  detail,
  rounded,
}: {
  now: Date;
  headline: string | null;
  detail: string | null;
  rounded: boolean;
}) {
  return (
    <header className="today__header">
      <p className="t-kicker">{dayKicker(now)}</p>
      {headline ? (
        <h1 className={`today__sentence t-large-title${rounded ? ' t-rounded' : ''}`} aria-live="polite">
          {headline}
        </h1>
      ) : (
        <h1 className="visually-hidden">{todayCopy.title}</h1>
      )}
      {detail ? <p className="today__detail t-secondary">{detail}</p> : null}
    </header>
  );
}

function TodayItemRow({
  item,
  showsSpace,
  asLastSeen,
  now,
  onRead,
  readSlot = false,
  needsYou = false,
  onOpen,
  onHandled,
}: {
  item: AttentionItem;
  showsSpace: boolean;
  asLastSeen: boolean;
  now: Date;
  /** « Marquer comme lu », as a button at the row's end. */
  onRead?: () => void;
  /** Keeps the button's room on a row without it, so the ages of the section line up. */
  readSlot?: boolean;
  /** A row of À traiter: its dot says "not opened yet", and a muted one says so. */
  needsYou?: boolean;
  onOpen?: () => void;
  /** « Marquer comme traité », as a button at the row's end (§5.1, `needs_you_handled`). */
  onHandled?: () => void;
}) {
  const status = itemStatus(item);
  // What it is, then what it waits for, then where. A pull request's short number says what it is.
  const context: ContextPart[] = [];
  const kind = todayCopy.rowKind[item.kind];
  if (kind) context.push({ text: kind });
  if (item.ref && isRef(item)) context.push({ text: item.ref, mono: true });
  const phrase = itemReasonPhrase(item);
  if (phrase) {
    const tone = statusTone(status);
    context.push({ text: phrase, ...(item.tone !== 'quiet' && tone !== 'quiet' ? { tone } : {}) });
  }
  // A terminal session waits there: nothing to answer here, the row says where.
  if (isTerminalRow(item)) context.push({ text: item.machine ? todayCopy.terminal.answerOn(item.machine) : todayCopy.terminal.answerThere });
  else if (item.ref && !isRef(item) && item.ref !== item.title) context.push({ text: item.ref });
  const at = parseInstant(item.at);
  const link = itemLink(item);
  const age = at ? compactAge(at, now) : null;
  const muted = needsYou && item.muted === true;
  return (
    <ItemRow
      to={link?.to ?? null}
      href={link?.href ?? null}
      onOpen={onOpen}
      linkState={link?.state}
      title={item.title}
      titleLang={isRef(item) ? 'en' : undefined}
      status={status}
      asLastSeen={asLastSeen && item.host === 'ado'}
      context={context}
      trailing={
        muted ? (
          <span className="today-muted">
            <span role="img" aria-label={todayCopy.needsYou.muted} title={todayCopy.needsYou.muted}>
              <Icon name="acknowledged" size={12} />
            </span>
            {age}
          </span>
        ) : (
          age
        )
      }
      space={showsSpace ? item.space : null}
      unread={needsYou ? attentionUnread(item) : item.unread}
      unreadFeminine={isFeminine(item)}
      capsules={hostCapsules(item.host)}
      accessory={
        onHandled ? (
          <button
            type="button"
            className="today-read"
            aria-label={todayCopy.handled.action}
            title={todayCopy.handled.action}
            onClick={onHandled}
          >
            <Icon name="archive" size={16} />
          </button>
        ) : onRead ? (
          <button type="button" className="today-read" aria-label={todayCopy.read.action} title={todayCopy.read.action} onClick={onRead}>
            <Icon name="envelopeOpen" size={16} />
          </button>
        ) : readSlot ? (
          <span className="today-read" aria-hidden="true" />
        ) : undefined
      }
    />
  );
}

/** A pipeline or a handoff running on a computer, with the time since it started, live. */
function TodayRunningRow({ item, showsSpace }: { item: AttentionItem; showsSpace: boolean }) {
  const now = useNow(1000);
  const start = parseInstant(item.at);
  const link = itemLink(item);
  return (
    <ItemRow
      to={link?.to ?? null}
      title={item.title}
      titleLang={isRef(item) ? 'en' : undefined}
      status="running"
      context={item.ref ? [{ text: item.ref, mono: isRef(item) }] : []}
      trailing={start ? <time dateTime={item.at ?? undefined}>{elapsed(now.getTime() - start.getTime())}</time> : null}
      space={showsSpace ? item.space : null}
    />
  );
}

/** Five rows, then "Tout voir (n)", which unfolds the section in place ("Afficher moins"). */
function FoldedSection({
  id,
  title,
  items,
  render,
  before,
  action,
}: {
  id: string;
  title: string;
  items: AttentionItem[];
  render: (item: AttentionItem) => ReactNode;
  before?: ReactNode;
  action?: { label: string; onClick: () => void };
}) {
  const [unfolded, setUnfolded] = useState(false);
  const shown = unfolded ? items : items.slice(0, ATTENTION_LIMIT);
  const more = items.length > ATTENTION_LIMIT;
  return (
    <ListSection
      id={id}
      title={title}
      action={action}
      footer={
        more ? (
          <button
            type="button"
            className="button button--plain today__see-all"
            aria-expanded={unfolded}
            aria-controls={id}
            onClick={() => setUnfolded((value) => !value)}
          >
            {unfolded ? commonCopy.seeLess : commonCopy.seeAll(items.length)}
          </button>
        ) : null
      }
    >
      {before}
      {shown.map(render)}
    </ListSection>
  );
}

function ReadySection({ items, render }: { items: AttentionItem[]; render: (item: AttentionItem) => ReactNode }) {
  const [open, setOpen] = useState(false);
  return (
    <ListSection id="today-ready" title={todayCopy.section.ready}>
      <li>
        <button
          type="button"
          className="today-ready__toggle"
          aria-expanded={open}
          aria-controls="today-ready-rows"
          onClick={() => setOpen((value) => !value)}
        >
          <span className="today-ready__lines">
            {readyLines(items).map((line) => (
              <span key={line} className="today-ready__line">
                <StatusGlyph status="ready" />
                {line}
              </span>
            ))}
          </span>
          <Icon name={open ? 'chevronDown' : 'chevronRight'} size={12} />
          <span className="visually-hidden">{open ? todayCopy.ready.hide : todayCopy.ready.show}</span>
        </button>
      </li>
      {open ? (
        <li id="today-ready-rows">
          <ul className="list-section__rows">{items.map(render)}</ul>
        </li>
      ) : null}
    </ListSection>
  );
}

/** "Aujourd'hui": reminders of later today, the meals, the last workout, the assistant's tasks. */
function TodayRows({ overview, scope, now }: { overview: Overview; scope: Scope; now: Date }) {
  const today = overview.today;
  const meals = scope !== 'pro' ? today.meals : null;
  const workout = scope !== 'pro' ? today.last_workout : null;
  const reminders = inScope(today.reminders_later, scope);
  const tasks = inScope(today.tasks, scope);
  const bands = meals ? bandsOf(meals.targets, meals.targets_set) : null;
  const unset = meals && bands && meals.meals > 0 && (!bands.kcal || !bands.protein_g) && offers('health_profile');
  return (
    <ListSection id="today-today" title={todayCopy.section.today}>
      {reminders.map((reminder) => (
        <ItemRow
          key={`reminder:${reminder.id}`}
          to={paths.reminder(reminder.id)}
          linkState={{ space: reminder.space }}
          title={reminder.title}
          symbol={{ icon: 'reminders', color: 'var(--domain-reminders)' }}
          context={reminder.group ? [{ text: reminder.group }] : []}
          trailing={reminderTime(reminder)}
          space={scope === 'all' ? reminder.space : null}
        />
      ))}
      {meals ? (
        <ItemRow
          key="meals"
          to={paths.meals()}
          title={
            meals.meals > 0 ? todayCopy.meals.summary(meals.meals, Math.round(meals.protein_g)) : todayCopy.meals.none
          }
          symbol={{ icon: 'meals', color: 'var(--domain-meals)' }}
          accessory={
            <Link
              className="today-camera"
              to={paths.meals(null, 'photo')}
              aria-label={todayCopy.meals.photo}
              title={todayCopy.meals.photo}
            >
              <Icon name="camera" size={16} />
            </Link>
          }
        >
          {meals.meals > 0 ? (
            <span className="today-gauges">
              <MealGauge label={todayCopy.meals.protein} value={meals.protein_g} band={bands!.protein_g} unit="g" />
              <MealGauge label={todayCopy.meals.energy} value={meals.kcal} band={bands!.kcal} unit="kcal" />
            </span>
          ) : null}
        </ItemRow>
      ) : null}
      {unset ? (
        <ItemRow
          key="meals-target"
          to={paths.healthProfile()}
          title={mealsCopy.setTarget}
          symbol={{ icon: 'profile', color: 'var(--tint)' }}
        />
      ) : null}
      {workout ? (
        <ItemRow
          key="workout"
          to={paths.sport(workout.day)}
          title={workoutLine(workout.day, workout.session, workout.guide_title, now)}
          symbol={{ icon: 'sport', color: 'var(--domain-sport)' }}
          context={workout.guide_title ? [{ text: workout.guide_title }] : []}
        />
      ) : null}
      {tasks.map((task) => (
        <ItemRow
          key={`task:${task.id}`}
          to={paths.tasks()}
          title={task.title}
          symbol={{ icon: 'tasks', color: 'var(--assistant-text)' }}
          context={[{ text: todayCopy.task.by(task.agent.charAt(0).toUpperCase() + task.agent.slice(1)) }]}
          trailing={taskTime(task, now)}
          space={scope === 'all' ? task.space : null}
        />
      ))}
    </ListSection>
  );
}

function MealGauge({ label, value, band, unit }: { label: string; value: number; band: [number, number] | null; unit: string }) {
  if (!band) {
    return (
      <span className="today-gauge">
        <span className="t-caption t-secondary">{label}</span>
        <span className="t-caption">{`${number(value)} ${unit}`}</span>
      </span>
    );
  }
  const [low, high] = band;
  const state = gaugeState(value, low, high);
  const words = { under: todayCopy.meals.under, within: todayCopy.meals.within, over: todayCopy.meals.over }[state];
  return (
    <span className="today-gauge">
      <span className="t-caption t-secondary">{label}</span>
      <BandGauge
        value={value}
        low={low}
        high={high}
        label={todayCopy.meals.gauge(label, number(value), unit, number(low), number(high), words)}
      />
    </span>
  );
}
