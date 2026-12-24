/**
 * "Corriger l’estimation…" (DESIGN §7.10): protein and energy, fat and carbs if known, in the
 * ranges `PUT /meals/{id}/estimate` takes. The person's figures replace the assistant's.
 */

import { useId, useState, type FormEvent } from 'react';
import { isHubError } from '../../api/errors';
import { mealPhotoPath } from '../../api/images';
import type { EstimateForm, Meal } from '../../api/meals';
import { Banner } from '../../design/components';
import { Dialog, FieldProblem } from '../../design/Dialog';
import { HubImage } from '../../design/HubImage';
import { PendingButton } from '../../design/PendingButton';
import { number } from '../../shared/format';
import { mealsCopy as copy } from './copy';
import { figureText, momentLabel, parseFigure } from './mealsModel';
import { mealsErrorMessage } from './useMealsDay';

type Field = 'protein_g' | 'kcal' | 'fat_g' | 'carbs_g';

const MAX: Record<Field, number> = { protein_g: 300, kcal: 5000, fat_g: 300, carbs_g: 600 };
const COMMENT_LIMIT = 300;

export function CorrectionDialog({
  meal,
  onClose,
  onSave,
}: {
  meal: Meal;
  onClose: () => void;
  onSave: (meal: Meal, form: EstimateForm) => Promise<unknown>;
}) {
  const id = useId();
  const [values, setValues] = useState<Record<Field, string>>({
    protein_g: figureText(meal.estimate?.protein_g),
    kcal: figureText(meal.estimate?.kcal),
    fat_g: figureText(meal.estimate?.fat_g),
    carbs_g: figureText(meal.estimate?.carbs_g),
  });
  const [comment, setComment] = useState(meal.estimate?.comment ?? '');
  const [showsValidation, setShowsValidation] = useState(false);
  const [serverProblem, setServerProblem] = useState<{ field?: string; text: string } | null>(null);
  const [saving, setSaving] = useState(false);

  const parsed = Object.fromEntries(Object.entries(values).map(([key, text]) => [key, parseFigure(text)])) as Record<
    Field,
    number | null
  >;
  const outOfRange = (field: Field) => {
    const value = parsed[field];
    return value !== null && (Number.isNaN(value) || value < 0 || value > MAX[field]);
  };
  const missing = parsed.protein_g === null || parsed.kcal === null;
  const valid = !missing && !(['protein_g', 'kcal', 'fat_g', 'carbs_g'] as Field[]).some(outOfRange);

  const save = async (event: FormEvent) => {
    event.preventDefault();
    if (!valid) {
      setShowsValidation(true);
      return;
    }
    if (saving) return;
    setSaving(true);
    setServerProblem(null);
    const form: EstimateForm = { protein_g: parsed.protein_g!, kcal: parsed.kcal! };
    if (parsed.fat_g !== null) form.fat_g = parsed.fat_g;
    if (parsed.carbs_g !== null) form.carbs_g = parsed.carbs_g;
    form.comment = comment.trim();
    try {
      await onSave(meal, form);
      onClose();
    } catch (error) {
      setServerProblem({
        field: isHubError(error, 'invalid') ? error.field : undefined,
        text: isHubError(error, 'invalid') ? error.detail : mealsErrorMessage(error),
      });
    } finally {
      setSaving(false);
    }
  };

  const field = (name: Field, label: string, unit: string) => (
    <div key={name}>
      <div className="form-row">
        <label htmlFor={`${id}-${name}`}>{label}</label>
        <span className="form-row__end">
          <input
            id={`${id}-${name}`}
            className="form-input form-input--number form-input--end"
            inputMode="decimal"
            autoComplete="off"
            value={values[name]}
            aria-invalid={outOfRange(name) || (showsValidation && missing && (name === 'protein_g' || name === 'kcal')) ? true : undefined}
            data-autofocus={name === 'protein_g' ? true : undefined}
            onChange={(event) => setValues((current) => ({ ...current, [name]: event.target.value }))}
          />
          <span className="t-secondary">{unit}</span>
        </span>
      </div>
      {outOfRange(name) ? <FieldProblem text={copy.correct.range(number(MAX[name]))} /> : null}
      {serverProblem?.field === name ? <FieldProblem text={serverProblem.text} /> : null}
    </div>
  );

  return (
    <Dialog
      title={copy.correct.title}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {copy.correct.cancel}
          </button>
          <PendingButton type="submit" form="meal-correct-form" className="button--primary" pending={saving}>
            {copy.correct.save}
          </PendingButton>
        </>
      }
    >
      <form id="meal-correct-form" className="dialog-form" onSubmit={(event) => void save(event)} noValidate>
        {serverProblem && !['protein_g', 'kcal', 'fat_g', 'carbs_g', 'comment'].includes(serverProblem.field ?? '') ? (
          <Banner tone="red" icon="warning">
            {serverProblem.text}
          </Banner>
        ) : null}
        <div className="meal-correct__meal">
          {meal.photo ? <HubImage className="meal-correct__thumb" path={mealPhotoPath(meal.photo)} alt="" /> : null}
          <span>
            <span className="t-subheadline t-secondary">{`${momentLabel(meal.moment)} · ${meal.time}`}</span>
            {meal.text ? <span className="meal-correct__text">{meal.text}</span> : null}
          </span>
        </div>
        <section className="form-section" aria-label={copy.correct.title}>
          <div className="form-card">
            {field('protein_g', copy.correct.protein, copy.unit.gShort)}
            {field('kcal', copy.correct.kcal, copy.unit.kcalShort)}
          </div>
          {showsValidation && missing ? <FieldProblem text={copy.correct.required} /> : null}
        </section>
        <section className="form-section" aria-label={copy.correct.optional}>
          <h3 className="t-section-header form-section-title">{copy.correct.optional}</h3>
          <div className="form-card">
            {field('fat_g', copy.correct.fat, copy.unit.gShort)}
            {field('carbs_g', copy.correct.carbs, copy.unit.gShort)}
            <div className="form-field">
              <label className="t-subheadline t-secondary" htmlFor={`${id}-comment`}>
                {copy.correct.comment}
              </label>
              <input
                id={`${id}-comment`}
                className="form-input"
                maxLength={COMMENT_LIMIT}
                value={comment}
                onChange={(event) => setComment(event.target.value)}
              />
            </div>
            {serverProblem?.field === 'comment' ? <FieldProblem text={serverProblem.text} /> : null}
          </div>
          <p className="t-subheadline t-secondary form-footnote">{copy.correct.footer}</p>
        </section>
      </form>
    </Dialog>
  );
}
