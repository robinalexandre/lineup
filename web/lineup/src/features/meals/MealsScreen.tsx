/**
 * Journal alimentaire (DESIGN §7.10): a day's totals, the assistant's advice, "Photo du repas", the meal cards, then
 * "Jours précédents" (beside the day in a wide window). `/meals` is today, `/meals/<day>`
 * another day (`hub://meals/<day>`), `?new=photo|text` opens the meal sheet once.
 */

import { useScreenContext } from '../../shared/screenContext';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Link, useNavigate, useParams, useSearchParams } from 'react-router';
import { isHubError } from '../../api/errors';
import { mealPhotoPath } from '../../api/images';
import type { Meal } from '../../api/meals';
import type { LocalDay } from '../../api/types';
import { paths } from '../../app/links';
import { offers } from '../../shared/assistant';
import { Banner, EmptyState } from '../../design/components';
import { Icon } from '../../design/Icon';
import { PhotoViewer } from '../../design/PhotoViewer';
import { commonCopy, errorMessage } from '../../shared/copy';
import { clock } from '../../shared/format';
import { useNow } from '../../shared/hooks';
import { focusedRowId, useScreenKeys } from '../../shared/keys';
import { mealsCopy as copy } from './copy';
import { AdviceCard } from './AdviceCard';
import { CorrectionDialog } from './CorrectionDialog';
import { MealCalendar } from './MealCalendar';
import { MealCard } from './MealCard';
import { MealSheet } from './MealSheet';
import { addDays, adviceView, bandsOf, dayContent,dayTitle, estimateState, fullDate, isLocalDay, localDay } from './mealsModel';
import { imageOf } from './photo';
import { dayPath, PreviousDays } from './PreviousDays';
import { TotalsCard } from './TotalsCard';
import { useMealsDay } from './useMealsDay';
import './meals.css';

type Prompt =
  | { kind: 'new'; capture?: 'photo' | 'text'; photo?: File | null }
  | { kind: 'edit'; meal: Meal }
  | { kind: 'correct'; meal: Meal }
  | { kind: 'photo'; name: string };

export function MealsScreen() {
  const params = useParams();
  const [search] = useSearchParams();
  const navigate = useNavigate();
  const now = useNow(60_000);
  const today = localDay(now);
  const asked = params.day;
  const day: LocalDay = isLocalDay(asked) && asked <= today ? asked : today;
  useScreenContext({ state: { day } });
  const { query, data, hidden, readOnly, actions } = useMealsDay(day);
  const [prompt, setPrompt] = useState<Prompt | null>(null);
  const [showsCalendar, setShowsCalendar] = useState(false);
  const known = useRef(new Set<LocalDay>());

  const content = useMemo(() => (data && data.date === day ? dayContent(data, hidden) : null), [data, day, hidden]);
  if (content) for (const date of content.daysWithMeals) known.current.add(date);
  const daysWithMeals = useMemo(() => {
    const all = new Set(known.current);
    if (content && content.totals.meals === 0) all.delete(content.date);
    return all;
  }, [content]);

  // `?new=photo|text` opens the sheet once, then leaves the address.
  const capture = search.get('new');
  useEffect(() => {
    if (capture !== 'photo' && capture !== 'text') return;
    if (!readOnly) setPrompt({ kind: 'new', capture });
    void navigate(dayPath(day, today), { replace: true });
  }, [capture, day, today, readOnly, navigate]);

  const go = useCallback(
    (target: LocalDay) => {
      const next = target > today ? today : target;
      setShowsCalendar(false);
      if (next !== day) void navigate(dayPath(next, today));
    },
    [day, today, navigate],
  );
  const closeCalendar = useCallback(() => setShowsCalendar(false), []);

  const mealOf = (id: string | null) => (id ? content?.meals.find((meal) => meal.id === id) : undefined);

  useScreenKeys(({ key, mod, shift }) => {
    if (mod && !shift && key === 'z') return actions.undoLast();
    if (!mod && key === 'ArrowLeft') {
      go(addDays(day, -1));
      return true;
    }
    if (!mod && key === 'ArrowRight') {
      if (day < today) go(addDays(day, 1));
      return true;
    }
    if (readOnly) return false;
    if (!mod && key === 'n') {
      setPrompt({ kind: 'new', capture: 'text' });
      return true;
    }
    const meal = mealOf(focusedRowId('meal'));
    if (!meal) return false;
    if (!mod && key === 'e') {
      setPrompt({ kind: 'edit', meal });
      return true;
    }
    if ((mod && key === 'Backspace') || (!mod && key === 'Delete')) {
      actions.delete(meal);
      return true;
    }
    return false;
  });

  // An image pasted or dropped anywhere on the day starts a meal with it.
  useEffect(() => {
    const onPaste = (event: ClipboardEvent) => {
      if (readOnly || prompt || document.querySelector('[aria-modal="true"]')) return;
      const file = imageOf(event.clipboardData);
      if (!file) return;
      event.preventDefault();
      setPrompt({ kind: 'new', photo: file });
    };
    window.addEventListener('paste', onPaste);
    return () => window.removeEventListener('paste', onPaste);
  }, [readOnly, prompt]);

  const close = () => setPrompt(null);
  const title = dayTitle(day, today);
  const isToday = day === today;

  const switcher = (
    <div className="meals-switcher">
      <button
        type="button"
        className="button button--icon"
        aria-label={copy.day.previous}
        title={`${copy.day.previous} (←)`}
        onClick={() => go(addDays(day, -1))}
      >
        <Icon name="back" size={16} />
      </button>
      <div className="meals-switcher__center">
        <span className="t-kicker">{fullDate(day)}</span>
        {day < addDays(today, -1) ? (
          <button type="button" className="chip chip--button" onClick={() => go(today)}>
            {copy.day.backToToday}
          </button>
        ) : null}
      </div>
      <button
        type="button"
        className="button button--icon"
        aria-label={copy.day.next}
        title={`${copy.day.next} (→)`}
        disabled={isToday}
        onClick={() => go(addDays(day, 1))}
      >
        <Icon name="chevronRight" size={16} />
      </button>
    </div>
  );

  const addRow = (
    <div className="meals-add">
      <button
        type="button"
        className="button button--primary meals-add__photo"
        disabled={readOnly || !content}
        title={readOnly ? commonCopy.state.unavailableOffline : undefined}
        onClick={() => setPrompt({ kind: 'new', capture: 'photo' })}
      >
        <Icon name="camera" size={16} />
        {copy.action.photo}
      </button>
      <button
        type="button"
        className="button meals-add__write"
        aria-label={copy.action.write}
        title={`${copy.action.write} (N)`}
        disabled={readOnly || !content}
        onClick={() => setPrompt({ kind: 'new', capture: 'text' })}
      >
        <Icon name="pencil" size={16} />
      </button>
    </div>
  );

  let body;
  if (!content) {
    if (query.error && isHubError(query.error)) {
      body = (
        <EmptyState action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
          {query.error.code === 'offline' ? commonCopy.state.offlineEmpty : errorMessage(query.error)}
        </EmptyState>
      );
    } else {
      body = (
        <div className="meals-skeleton" aria-busy="true" aria-label={copy.loading}>
          <span className="meals-skeleton__totals skeleton" />
          <span className="meals-skeleton__add skeleton" />
          <span className="meals-skeleton__card skeleton" />
        </div>
      );
    }
  } else {
    const bands = bandsOf(data!.targets, data!.targets_set);
    body = (
      <>
        {content.meals.length > 0 ? <TotalsCard totals={content.totals} targets={bands} corrected={content.corrected} /> : null}
        <AdviceCard view={adviceView(data!, content.meals.length)} readOnly={readOnly} onAsk={actions.advise} />
        {(!bands.kcal || !bands.protein_g) && offers('health_profile') ? (
          <Link className="button button--plain meals-target-link" to={paths.healthProfile()}>
            {copy.setTarget}
          </Link>
        ) : null}
        {addRow}
        {content.meals.length === 0 ? (
          <EmptyState>{isToday ? copy.empty.today : copy.empty.other}</EmptyState>
        ) : (
          <div className="meal-cards" data-list>
            {content.meals.map((meal) => (
              <MealCard
                key={meal.id}
                meal={meal}
                estimate={estimateState(meal, data!.estimating)}
                readOnly={readOnly}
                actions={{
                  openPhoto: () => setPrompt({ kind: 'photo', name: meal.photo }),
                  edit: () => setPrompt({ kind: 'edit', meal }),
                  correct: () => setPrompt({ kind: 'correct', meal }),
                  reestimate: () => void actions.reestimate(meal),
                  delete: () => actions.delete(meal),
                }}
              />
            ))}
          </div>
        )}
      </>
    );
  }

  const offlineSince = query.data?.offline ? clock(new Date(query.dataUpdatedAt || Date.now())) : null;
  const failure =
    content && query.error && isHubError(query.error) && query.error.code !== 'offline' ? errorMessage(query.error) : null;

  return (
    <div
      className="meals"
      onDragOver={(event) => {
        if (!readOnly && !prompt && event.dataTransfer.types.includes('Files')) event.preventDefault();
      }}
      onDrop={(event) => {
        if (readOnly || prompt) return;
        const file = imageOf(event.dataTransfer);
        if (!file) return;
        event.preventDefault();
        setPrompt({ kind: 'new', photo: file });
      }}
    >
      <div className="meals__day">
        <header className="meals__header">
          <h1 className="t-large-title t-rounded">{title}</h1>
          <span className="meals__tools">
            <span className="meals__calendar">
              <button
                type="button"
                className="button button--icon"
                aria-label={copy.day.calendar}
                title={copy.day.calendar}
                aria-expanded={showsCalendar}
                onClick={() => setShowsCalendar((open) => !open)}
              >
                <Icon name="calendar" size={18} />
              </button>
              {showsCalendar ? (
                <MealCalendar selected={day} today={today} daysWithMeals={daysWithMeals} onChoose={go} onClose={closeCalendar} />
              ) : null}
            </span>
          </span>
        </header>
        {switcher}
        {offlineSince ? (
          <Banner tone="amber" icon="offline">
            {commonCopy.banner.offline(offlineSince)}
          </Banner>
        ) : null}
        {failure ? (
          <Banner tone="amber" icon="warning" action={{ label: commonCopy.retry, onClick: () => void query.refetch() }}>
            {failure}
          </Banner>
        ) : null}
        {body}
      </div>
      {content && data ? (
        <aside className="meals__previous">
          <PreviousDays content={content} targets={bandsOf(data.targets, data.targets_set)} today={today} />
        </aside>
      ) : null}

      {prompt?.kind === 'new' ? (
        <MealSheet
          day={day}
          today={today}
          capture={prompt.capture}
          initialPhoto={prompt.photo}
          onClose={close}
          onCreate={actions.create}
          onUpdate={actions.update}
        />
      ) : null}
      {prompt?.kind === 'edit' ? (
        <MealSheet day={day} today={today} meal={prompt.meal} onClose={close} onCreate={actions.create} onUpdate={actions.update} />
      ) : null}
      {prompt?.kind === 'correct' ? <CorrectionDialog meal={prompt.meal} onClose={close} onSave={actions.correct} /> : null}
      {prompt?.kind === 'photo' ? <PhotoViewer path={mealPhotoPath(prompt.name)} title={copy.viewer.title} words={copy.viewer} onClose={close} /> : null}
    </div>
  );
}
