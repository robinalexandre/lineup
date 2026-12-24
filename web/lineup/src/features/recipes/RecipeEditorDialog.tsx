/**
 * « Modifier » (DESIGN §7.7, native `RecipeEditorSheet`): the title, servings, total time,
 * description, then the ingredients (quantity and name, a group) and the steps (text, a title,
 * a timer), each line added, moved (Monter / Descendre, Alt+↑ ↓) and removed. A `412` keeps the
 * draft and shows the version saved elsewhere beside it; "Reprendre cette version" starts again
 * from that one, and a save from the draft goes on top of it.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useState, type FormEvent, type KeyboardEvent, type ReactNode } from 'react';
import { isHubError } from '../../api/errors';
import { updateGuide, type Ingredient, type Log, type Step, type StepsGuide } from '../../api/guides';
import { hub } from '../../api/hub';
import { Banner } from '../../design/components';
import { ConfirmDialog, Dialog, FieldProblem } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy, errorMessage } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { recipesCopy as copy } from './copy';
import {
  draftFrom,
  draftGuide,
  draftProblems,
  LIMITS,
  line,
  lineOfField,
  moveLine,
  sameEdit,
  type Line,
  type RecipeDraft,
} from './model';

type Served = { field: 'title' | 'general'; text: string } | { field: 'line'; id: string; text: string };

export function RecipeEditorDialog({ guide: opened, onClose }: { guide: StepsGuide; onClose: () => void }) {
  const ids = useId();
  const toast = useToast();
  const queryClient = useQueryClient();
  /** The guide the draft saves on top of: after a `412`, the version saved elsewhere. */
  const [base, setBase] = useState(opened);
  const [draft, setDraft] = useState<RecipeDraft>(() => draftFrom(opened));
  const [showsProblems, setShowsProblems] = useState(false);
  const [served, setServed] = useState<Served | null>(null);
  const [elsewhere, setElsewhere] = useState<StepsGuide | null>(null);
  const [saving, setSaving] = useState(false);
  const [asksDiscard, setAsksDiscard] = useState(false);

  const problems = showsProblems ? draftProblems(draft) : [];
  const has = (kind: string, id?: string) => problems.some((p) => p.kind === kind && (id === undefined || ('id' in p && p.id === id)));
  const lineError = (id: string) => (served?.field === 'line' && served.id === id ? served.text : null);
  const dirty = !sameEdit(base, draft);

  const update = (change: Partial<RecipeDraft>) => setDraft((current) => ({ ...current, ...change }));
  const setIngredient = (id: string, value: Partial<Ingredient>) =>
    setDraft((current) => ({
      ...current,
      ingredients: current.ingredients.map((item) => (item.id === id ? { ...item, value: { ...item.value, ...value } } : item)),
    }));
  const setStep = (id: string, value: Partial<Step>) =>
    setDraft((current) => ({
      ...current,
      steps: current.steps.map((item) => (item.id === id ? { ...item, value: { ...item.value, ...value } } : item)),
    }));

  const close = () => (dirty ? setAsksDiscard(true) : onClose());

  const save = async (event?: FormEvent) => {
    event?.preventDefault();
    if (saving) return;
    if (draftProblems(draft).length > 0) {
      setShowsProblems(true);
      return;
    }
    setSaving(true);
    setServed(null);
    try {
      const { guide } = await updateGuide(hub, draftGuide(base, draft), base.rev ?? '');
      queryClient.setQueryData<{ guide: StepsGuide; logs: Log[] }>(['guide', guide.id], (old) => ({ guide, logs: old?.logs ?? [] }));
      void queryClient.invalidateQueries({ queryKey: ['guides'] });
      toast.show({ text: copy.toast.saved(guide.kind) });
      onClose();
    } catch (error) {
      if (!isHubError(error)) throw error;
      if (error.code === 'changed_elsewhere') {
        const current = error.current<StepsGuide>();
        setServed({ field: 'general', text: errorMessage(error) });
        if (current) {
          setElsewhere(current);
          setBase(current);
          queryClient.setQueryData<{ guide: StepsGuide; logs: Log[] }>(['guide', current.id], (old) => ({ guide: current, logs: old?.logs ?? [] }));
        }
      } else if (error.code === 'invalid') {
        const target = lineOfField(draft, error.field);
        if (error.field === 'title') setServed({ field: 'title', text: error.detail });
        else if (target) setServed({ field: 'line', id: target.id, text: error.detail });
        else setServed({ field: 'general', text: error.detail });
      } else {
        toast.show({
          text: `${commonCopy.state.sendFailed} · ${errorMessage(error)}`,
          action: { label: commonCopy.retry, onClick: () => void save() },
        });
      }
    } finally {
      setSaving(false);
    }
  };

  const takeCurrent = () => {
    if (!elsewhere) return;
    setDraft(draftFrom(elsewhere));
    setBase(elsewhere);
    setElsewhere(null);
    setServed(null);
    setShowsProblems(false);
  };

  const lineKeys = (list: 'ingredients' | 'steps', id: string) => (event: KeyboardEvent<HTMLElement>) => {
    if (!event.altKey || (event.key !== 'ArrowUp' && event.key !== 'ArrowDown')) return;
    event.preventDefault();
    const offset = event.key === 'ArrowUp' ? -1 : 1;
    setDraft((current) => ({ ...current, [list]: moveLine(current[list] as Line<unknown>[], id, offset) }));
    // The focus stays in the field that moved.
    const field = event.target as HTMLElement;
    requestAnimationFrame(() => field.focus());
  };

  const lineActions = (list: 'ingredients' | 'steps', item: Line<unknown>, index: number, count: number) => (
    <span className="editor-line__actions">
      <button
        type="button"
        className="button button--icon"
        aria-label={copy.edit.moveUp}
        title={`${copy.edit.moveUp} (Alt+↑)`}
        disabled={index === 0}
        onClick={() => setDraft((current) => ({ ...current, [list]: moveLine(current[list] as Line<unknown>[], item.id, -1) }))}
      >
        <Icon name="arrowUp" size={14} />
      </button>
      <button
        type="button"
        className="button button--icon"
        aria-label={copy.edit.moveDown}
        title={`${copy.edit.moveDown} (Alt+↓)`}
        disabled={index === count - 1}
        onClick={() => setDraft((current) => ({ ...current, [list]: moveLine(current[list] as Line<unknown>[], item.id, 1) }))}
      >
        <Icon name="arrowDown" size={14} />
      </button>
      <button
        type="button"
        className="button button--icon"
        aria-label={copy.edit.remove}
        title={copy.edit.remove}
        onClick={() => setDraft((current) => ({ ...current, [list]: (current[list] as Line<unknown>[]).filter((other) => other.id !== item.id) }))}
      >
        <Icon name="trash" size={14} />
      </button>
    </span>
  );

  return (
    <>
      <Dialog
        title={copy.edit.title(opened.kind)}
        onClose={close}
        footer={
          <>
            <button type="button" className="button" onClick={close}>
              {copy.edit.cancel}
            </button>
            <PendingButton type="submit" form={`${ids}-form`} className="button--primary" pending={saving}>
              {copy.edit.save}
            </PendingButton>
          </>
        }
      >
        <form id={`${ids}-form`} className="dialog-form recipe-editor" onSubmit={(event) => void save(event)} noValidate>
          {served?.field === 'general' ? (
            <Banner tone={elsewhere ? 'amber' : 'red'} icon="warning">
              {served.text}
            </Banner>
          ) : null}

          {elsewhere ? (
            <section className="form-section" aria-labelledby={`${ids}-current`}>
              <h3 className="t-section-header form-section-title" id={`${ids}-current`}>
                {copy.edit.currentVersion}
              </h3>
              <div className="form-card">
                <div className="form-field editor-current">
                  <p className="t-headline">{elsewhere.title}</p>
                  {elsewhere.servings ? <p className="t-secondary">{elsewhere.servings}</p> : null}
                  <ul className="editor-current__items t-footnote">
                    {elsewhere.ingredients.map((item, index) => (
                      <li key={index}>{[item.quantity, item.name].filter(Boolean).join(' ')}</li>
                    ))}
                  </ul>
                  <p className="t-footnote t-secondary">{copy.steps(elsewhere.steps.length)}</p>
                </div>
                <div className="form-row">
                  <button type="button" className="button button--plain" onClick={takeCurrent}>
                    {copy.edit.useCurrent}
                  </button>
                </div>
              </div>
            </section>
          ) : null}

          <div className="form-card">
            <div className="form-field">
              <label className="visually-hidden" htmlFor={`${ids}-title`}>
                {copy.edit.name}
              </label>
              <input
                id={`${ids}-title`}
                className="form-input form-input--title"
                placeholder={copy.edit.name}
                value={draft.title}
                maxLength={LIMITS.title}
                aria-invalid={has('title') || served?.field === 'title' ? true : undefined}
                onChange={(event) => update({ title: event.target.value.replace(/[\r\n]/g, '') })}
                data-autofocus
              />
              <FieldProblem text={has('title') ? copy.edit.error.title : served?.field === 'title' ? served.text : null} />
            </div>
            <div className="form-row">
              <label htmlFor={`${ids}-servings`}>{copy.edit.servings}</label>
              <input
                id={`${ids}-servings`}
                className="field__input form-input--end"
                placeholder={copy.edit.servingsPlaceholder}
                value={draft.servings}
                maxLength={LIMITS.servings}
                onChange={(event) => update({ servings: event.target.value })}
              />
            </div>
            <div className="form-row">
              <span id={`${ids}-duration`}>{copy.edit.duration}</span>
              <span className="form-row__end" role="group" aria-labelledby={`${ids}-duration`}>
                <button
                  type="button"
                  className="button button--icon"
                  aria-label={copy.edit.durationLess}
                  disabled={draft.durationMinutes <= 0}
                  onClick={() => update({ durationMinutes: Math.max(0, draft.durationMinutes - 5) })}
                >
                  <Icon name="minus" size={14} />
                </button>
                <output className="recipe-stepper__value" aria-live="polite">
                  {draft.durationMinutes > 0 ? copy.duration(draft.durationMinutes) : copy.edit.durationNone}
                </output>
                <button
                  type="button"
                  className="button button--icon"
                  aria-label={copy.edit.durationMore}
                  disabled={draft.durationMinutes >= LIMITS.durationMax}
                  onClick={() => update({ durationMinutes: Math.min(LIMITS.durationMax, draft.durationMinutes + 5) })}
                >
                  <Icon name="plus" size={14} />
                </button>
              </span>
            </div>
            <label className="visually-hidden" htmlFor={`${ids}-description`}>
              {copy.edit.description}
            </label>
            <textarea
              id={`${ids}-description`}
              className="form-input form-textarea"
              rows={3}
              placeholder={copy.edit.description}
              maxLength={LIMITS.description}
              value={draft.description}
              onChange={(event) => update({ description: event.target.value })}
            />
          </div>

          <EditorSection title={copy.checklistTitle(opened.kind)}>
            {draft.ingredients.map((item, index) => (
              <div key={item.id} className="editor-line" role="group" aria-label={copy.edit.ingredient(index + 1)} onKeyDown={lineKeys('ingredients', item.id)}>
                <div className="editor-line__fields">
                  <div className="editor-line__pair">
                    <input
                      className="form-input editor-line__quantity"
                      aria-label={copy.edit.quantity}
                      placeholder={copy.edit.quantity}
                      value={item.value.quantity}
                      maxLength={LIMITS.quantity}
                      onChange={(event) => setIngredient(item.id, { quantity: event.target.value })}
                    />
                    <input
                      className="form-input"
                      aria-label={copy.edit.ingredientName}
                      placeholder={copy.edit.ingredientName}
                      value={item.value.name}
                      maxLength={LIMITS.name}
                      aria-invalid={has('ingredient', item.id) ? true : undefined}
                      onChange={(event) => setIngredient(item.id, { name: event.target.value })}
                    />
                  </div>
                  <input
                    className="form-input editor-line__group t-subheadline"
                    aria-label={copy.edit.group}
                    placeholder={copy.edit.group}
                    value={item.value.group}
                    maxLength={LIMITS.group}
                    onChange={(event) => setIngredient(item.id, { group: event.target.value })}
                  />
                  <FieldProblem text={has('ingredient', item.id) ? copy.edit.error.ingredient : lineError(item.id)} />
                </div>
                {lineActions('ingredients', item as Line<unknown>, index, draft.ingredients.length)}
              </div>
            ))}
            <div className="form-row">
              <button
                type="button"
                className="button button--plain"
                disabled={draft.ingredients.length >= LIMITS.lines}
                onClick={() =>
                  update({
                    ingredients: [...draft.ingredients, line({ name: '', quantity: '', group: draft.ingredients.at(-1)?.value.group ?? '' })],
                  })
                }
              >
                <Icon name="plus" size={14} />
                {copy.edit.addIngredient}
              </button>
            </div>
          </EditorSection>

          <EditorSection title={copy.stepsTitle} footer={has('noStep') ? <FieldProblem text={copy.edit.error.steps} /> : null}>
            {draft.steps.map((item, index) => {
              const step = item.value;
              const timed = step.timer > 0;
              return (
                <div key={item.id} className="editor-line" role="group" aria-label={copy.stepNumber(index + 1)} onKeyDown={lineKeys('steps', item.id)}>
                  <div className="editor-line__fields">
                    <span className="t-caption t-secondary" aria-hidden="true">
                      {copy.stepNumber(index + 1)}
                    </span>
                    <input
                      className="form-input form-input--title"
                      aria-label={copy.edit.stepTitle}
                      placeholder={copy.edit.stepTitle}
                      value={step.title}
                      maxLength={LIMITS.stepTitle}
                      onChange={(event) => setStep(item.id, { title: event.target.value })}
                    />
                    <textarea
                      className="form-input form-textarea editor-line__text"
                      aria-label={copy.edit.stepText}
                      placeholder={copy.edit.stepText}
                      rows={2}
                      value={step.text}
                      maxLength={LIMITS.stepText}
                      aria-invalid={has('step', item.id) ? true : undefined}
                      onChange={(event) => setStep(item.id, { text: event.target.value })}
                    />
                    <FieldProblem text={has('step', item.id) ? copy.edit.error.step : lineError(item.id)} />
                    <label className="form-toggle editor-line__toggle">
                      <input
                        type="checkbox"
                        checked={timed}
                        onChange={(event) => setStep(item.id, { timer: event.target.checked ? Math.max(step.timer, 300) : 0 })}
                      />
                      <Icon name="timer" size={14} />
                      {copy.edit.timer}
                    </label>
                    {timed ? (
                      <div className="editor-line__timer">
                        <label>
                          <span className="t-caption t-secondary">{copy.edit.timerMinutes}</span>
                          <input
                            type="number"
                            className="field__input form-input--number"
                            min={0}
                            max={24 * 60}
                            value={Math.floor(step.timer / 60)}
                            onChange={(event) =>
                              setStep(item.id, { timer: Math.max(5, Math.min(24 * 60, Math.max(0, Math.floor(Number(event.target.value) || 0))) * 60 + (step.timer % 60)) })
                            }
                          />
                        </label>
                        <label>
                          <span className="t-caption t-secondary">{copy.edit.timerSeconds}</span>
                          <input
                            type="number"
                            className="field__input form-input--number"
                            min={0}
                            max={55}
                            step={5}
                            value={step.timer % 60}
                            onChange={(event) =>
                              setStep(item.id, { timer: Math.max(5, Math.floor(step.timer / 60) * 60 + Math.min(59, Math.max(0, Math.floor(Number(event.target.value) || 0)))) })
                            }
                          />
                        </label>
                        <label className="editor-line__timer-label">
                          <span className="t-caption t-secondary">{copy.edit.timerLabel}</span>
                          <input
                            className="field__input"
                            value={step.timer_label}
                            maxLength={LIMITS.timerLabel}
                            onChange={(event) => setStep(item.id, { timer_label: event.target.value })}
                          />
                        </label>
                      </div>
                    ) : null}
                  </div>
                  {lineActions('steps', item as Line<unknown>, index, draft.steps.length)}
                </div>
              );
            })}
            <div className="form-row">
              <button
                type="button"
                className="button button--plain"
                disabled={draft.steps.length >= LIMITS.lines}
                onClick={() => update({ steps: [...draft.steps, line({ title: '', text: '', timer: 0, timer_label: '', image: '' })] })}
              >
                <Icon name="plus" size={14} />
                {copy.edit.addStep}
              </button>
            </div>
          </EditorSection>
        </form>
      </Dialog>
      {asksDiscard ? (
        <ConfirmDialog
          title={copy.edit.discardTitle}
          confirm={copy.edit.discardConfirm}
          cancel={copy.edit.discardKeep}
          onCancel={() => setAsksDiscard(false)}
          onConfirm={onClose}
        />
      ) : null}
    </>
  );
}

function EditorSection({ title, footer, children }: { title: string; footer?: ReactNode; children: ReactNode }) {
  return (
    <section className="form-section" aria-label={title}>
      <h3 className="t-section-header form-section-title">{title}</h3>
      <div className="form-card">{children}</div>
      {footer}
    </section>
  );
}
