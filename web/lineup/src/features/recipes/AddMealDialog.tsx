/**
 * « Ajouter comme repas » (DESIGN §7.7, native `RecipeMealSheet`): the portions eaten (one by
 * default, by halves), when, and the moment, which follows the time until one is picked. The
 * meal is named after the recipe and keeps a copy of it; the toast leads to the meal's day.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useRef, useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router';
import { isHubError } from '../../api/errors';
import type { StepsGuide } from '../../api/guides';
import { hub } from '../../api/hub';
import { newIdempotencyKey } from '../../api/client';
import { createMeal, type MealMoment } from '../../api/meals';
import { paths } from '../../app/links';
import { Dialog } from '../../design/Dialog';
import { Icon, type IconName } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy, errorMessage } from '../../shared/copy';
import { number } from '../../shared/format';
import { useToast } from '../../shared/toast';
import { recipesCopy as copy } from './copy';
import { likelyMoment, localDay, localTime, MOMENTS, timeZone } from './model';

const PORTIONS = { min: 0.5, max: 20, step: 0.5 };

export const MOMENT_ICONS: Record<MealMoment, IconName> = {
  breakfast: 'cup',
  lunch: 'meals',
  snack: 'carrot',
  aperitif: 'wine',
  dinner: 'moon',
};

export function AddMealDialog({ guide, onClose }: { guide: StepsGuide; onClose: () => void }) {
  const ids = useId();
  const toast = useToast();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const [now] = useState(() => new Date());
  const [day, setDay] = useState(() => localDay(now));
  const [time, setTime] = useState(() => localTime(now));
  const [moment, setMoment] = useState<MealMoment>(() => likelyMoment(localTime(now)));
  const [chosen, setChosen] = useState(false);
  const [portions, setPortions] = useState(1);
  const [saving, setSaving] = useState(false);
  const key = useRef(newIdempotencyKey());

  const changeTime = (value: string) => {
    setTime(value);
    if (!chosen && value) setMoment(likelyMoment(value));
  };

  const save = async (event?: FormEvent) => {
    event?.preventDefault();
    if (saving || !day || !time) return;
    setSaving(true);
    try {
      await createMeal(
        hub,
        {
          date: day,
          time,
          moment,
          text: guide.title,
          photo: '',
          tz: timeZone(),
          recipe: { id: guide.id, portions },
        },
        key.current,
      );
      void queryClient.invalidateQueries({ queryKey: ['meals'] });
      void queryClient.invalidateQueries({ queryKey: ['overview'] });
      toast.show({
        text: copy.toast.mealAdded(guide.title),
        action: { label: copy.action.see, onClick: () => void navigate(paths.meals(day)) },
        durationMs: 6000,
      });
      onClose();
    } catch (error) {
      if (!isHubError(error)) throw error;
      toast.show({
        text: `${commonCopy.state.sendFailed} · ${errorMessage(error)}`,
        action: { label: commonCopy.retry, onClick: () => void save() },
      });
    } finally {
      setSaving(false);
    }
  };

  const portionText = copy.meal.portion(number(portions, 2), portions);

  return (
    <Dialog
      title={copy.meal.title}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <PendingButton type="submit" form={`${ids}-form`} className="button--primary" pending={saving}>
            {copy.meal.save}
          </PendingButton>
        </>
      }
    >
      <form id={`${ids}-form`} className="dialog-form" onSubmit={(event) => void save(event)} noValidate>
        <section className="form-section" aria-label={guide.title}>
          <div className="form-section-title">
            <p className="t-headline">{guide.title}</p>
            {guide.servings ? <p className="t-subheadline t-secondary">{copy.meal.makes(guide.servings)}</p> : null}
          </div>
          <div className="form-card">
            <div className="form-row">
              <span id={`${ids}-portions`}>{copy.meal.portions}</span>
              <span className="form-row__end" role="group" aria-labelledby={`${ids}-portions`}>
                <button
                  type="button"
                  className="button button--icon"
                  aria-label={copy.meal.less}
                  disabled={portions <= PORTIONS.min}
                  onClick={() => setPortions((value) => Math.max(PORTIONS.min, value - PORTIONS.step))}
                >
                  <Icon name="minus" size={14} />
                </button>
                <output className="recipe-stepper__value" aria-live="polite">
                  {portionText}
                </output>
                <button
                  type="button"
                  className="button button--icon"
                  aria-label={copy.meal.more}
                  disabled={portions >= PORTIONS.max}
                  onClick={() => setPortions((value) => Math.min(PORTIONS.max, value + PORTIONS.step))}
                >
                  <Icon name="plus" size={14} />
                </button>
              </span>
            </div>
          </div>
        </section>

        <section className="form-section" aria-label={copy.meal.when}>
          <h3 className="t-section-header form-section-title">{copy.meal.when}</h3>
          <div className="form-card">
            <div className="form-row">
              <label htmlFor={`${ids}-day`}>
                <Icon name="calendar" size={14} />
                {copy.meal.date}
              </label>
              <input id={`${ids}-day`} type="date" className="field__input" value={day} onChange={(event) => setDay(event.target.value)} />
            </div>
            <div className="form-row">
              <label htmlFor={`${ids}-time`}>
                <Icon name="timer" size={14} />
                {copy.meal.time}
              </label>
              <input id={`${ids}-time`} type="time" className="field__input" value={time} onChange={(event) => changeTime(event.target.value)} />
            </div>
            <div className="form-row form-chips" role="radiogroup" aria-label={copy.meal.moment}>
              {MOMENTS.map((value) => (
                <button
                  key={value}
                  type="button"
                  role="radio"
                  aria-checked={moment === value}
                  className={`moment-chip${moment === value ? ' is-on' : ''}`}
                  onClick={() => {
                    setMoment(value);
                    setChosen(true);
                  }}
                >
                  <Icon name={MOMENT_ICONS[value]} size={13} />
                  {copy.moments[value]}
                </button>
              ))}
            </div>
          </div>
          <p className="t-subheadline t-secondary form-footnote">{copy.meal.footnote}</p>
        </section>
      </form>
    </Dialog>
  );
}
