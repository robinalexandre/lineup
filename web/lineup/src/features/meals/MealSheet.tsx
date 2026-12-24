/**
 * "Nouveau repas", "Repas · <jour>" or "Modifier le repas" (DESIGN §7.10): the time, a photo
 * or a dashed well, the five moments, a few words. On a computer the photo comes from a file,
 * a paste or a drop; it is made 1600 px JPEG before it is sent.
 */

import { useEffect, useId, useRef, useState, type DragEvent, type FormEvent } from 'react';
import { newIdempotencyKey } from '../../api/client';
import { isHubError } from '../../api/errors';
import { mealPhotoPath } from '../../api/images';
import type { Meal, MealForm, MealMoment } from '../../api/meals';
import type { LocalDay } from '../../api/types';
import { Banner } from '../../design/components';
import { ConfirmDialog, Dialog, FieldProblem } from '../../design/Dialog';
import { HubImage } from '../../design/HubImage';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { mealsCopy as copy } from './copy';
import { likelyMoment, localTime, MOMENTS, momentIcon, momentLabel, sheetTitle } from './mealsModel';
import { imageOf, mealPhoto } from './photo';
import { mealsErrorMessage } from './useMealsDay';

export const TEXT_LIMIT = 1000;

type Photo = { kind: 'none' } | { kind: 'existing'; name: string } | { kind: 'picked'; url: string };

export function browserZone(): string | undefined {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || undefined;
  } catch {
    return undefined;
  }
}

interface Draft {
  time: string;
  moment: MealMoment;
  /** Until a chip is picked, the moment follows the time. */
  momentPicked: boolean;
  text: string;
  photo: Photo;
}

function draftOf(meal: Meal | undefined, now: Date): Draft {
  if (meal) {
    return {
      time: meal.time,
      moment: meal.moment,
      momentPicked: true,
      text: meal.text,
      photo: meal.photo ? { kind: 'existing', name: meal.photo } : { kind: 'none' },
    };
  }
  const time = localTime(now);
  return { time, moment: likelyMoment(time), momentPicked: false, text: '', photo: { kind: 'none' } };
}

export function MealSheet({
  day,
  today,
  meal,
  capture,
  initialPhoto,
  onClose,
  onCreate,
  onUpdate,
}: {
  day: LocalDay;
  today: LocalDay;
  /** Editing this meal; a new one otherwise. */
  meal?: Meal;
  /** `?new=photo`: the file picker opens with the sheet. */
  capture?: 'photo' | 'text';
  /** An image pasted or dropped on the day. */
  initialPhoto?: File | null;
  onClose: () => void;
  onCreate: (form: MealForm, key: string) => Promise<unknown>;
  onUpdate: (meal: Meal, form: MealForm) => Promise<unknown>;
}) {
  const ids = { time: useId(), text: useId(), file: useId() };
  const [initial] = useState(() => draftOf(meal, new Date()));
  const [draft, setDraft] = useState<Draft>(initial);
  const [preparing, setPreparing] = useState(false);
  const [saving, setSaving] = useState(false);
  const [showsValidation, setShowsValidation] = useState(false);
  const [problems, setProblems] = useState<{ photo?: string; text?: string; time?: string; general?: string }>({});
  const [asksDiscard, setAsksDiscard] = useState(false);
  const [dragging, setDragging] = useState(false);
  const fileInput = useRef<HTMLInputElement>(null);
  const key = useRef(newIdempotencyKey());

  const update = (change: Partial<Draft>) => setDraft((current) => ({ ...current, ...change }));
  const valid = draft.photo.kind !== 'none' || draft.text.trim() !== '';
  const dirty =
    draft.time !== initial.time ||
    draft.moment !== initial.moment ||
    draft.text !== initial.text ||
    JSON.stringify(draft.photo) !== JSON.stringify(initial.photo);

  const takePhoto = async (file: Blob | null | undefined) => {
    if (!file) return;
    setPreparing(true);
    setProblems((current) => ({ ...current, photo: undefined }));
    try {
      const url = await mealPhoto.prepare(file);
      update({ photo: { kind: 'picked', url } });
    } catch {
      setProblems((current) => ({ ...current, photo: copy.sheet.photoUnreadable }));
    } finally {
      setPreparing(false);
    }
  };

  useEffect(() => {
    if (initialPhoto) void takePhoto(initialPhoto);
    // A deep link's "Photo du repas": browsers open a file dialog only after a gesture, so
    // the well stays there when this one is refused.
    else if (capture === 'photo' && !meal) fileInput.current?.click();
  }, []);

  const close = () => (dirty ? setAsksDiscard(true) : onClose());

  const save = async (event?: FormEvent) => {
    event?.preventDefault();
    if (!valid) {
      setShowsValidation(true);
      return;
    }
    if (saving || preparing) return;
    setSaving(true);
    setProblems({});
    const base = { date: meal?.date ?? day, time: draft.time, moment: draft.moment, text: draft.text.trim() };
    try {
      if (meal) {
        const form: MealForm = { ...base, tz: meal.tz ?? browserZone() };
        if (draft.photo.kind === 'picked') form.photo = draft.photo.url;
        else if (draft.photo.kind === 'none' && initial.photo.kind !== 'none') form.photo = null;
        await onUpdate(meal, form);
      } else {
        const form: MealForm = { ...base, photo: draft.photo.kind === 'picked' ? draft.photo.url : '', tz: browserZone() };
        await onCreate(form, key.current);
      }
      onClose();
    } catch (error) {
      if (isHubError(error, 'invalid') && (error.field === 'photo' || error.field === 'text' || error.field === 'time')) {
        setProblems({ [error.field]: error.detail });
      } else {
        setProblems({ general: mealsErrorMessage(error) });
      }
    } finally {
      setSaving(false);
    }
  };

  const onDrop = (event: DragEvent<HTMLElement>) => {
    const file = imageOf(event.dataTransfer);
    setDragging(false);
    if (!file) return;
    event.preventDefault();
    void takePhoto(file);
  };

  return (
    <>
      <Dialog
        title={sheetTitle(meal?.date ?? day, today, Boolean(meal))}
        onClose={close}
        footer={
          <>
            <button type="button" className="button" onClick={close}>
              {copy.sheet.cancel}
            </button>
            <PendingButton type="submit" form="meal-form" className="button--primary" pending={saving} disabled={preparing}>
              {copy.sheet.save}
            </PendingButton>
          </>
        }
      >
        <form
          id="meal-form"
          className="dialog-form meal-sheet"
          onSubmit={(event) => void save(event)}
          noValidate
          onPaste={(event) => {
            const file = imageOf(event.clipboardData);
            if (file) {
              event.preventDefault();
              void takePhoto(file);
            }
          }}
        >
          {problems.general ? (
            <Banner tone="red" icon="warning">
              {problems.general}
            </Banner>
          ) : null}

          <input
            ref={fileInput}
            id={ids.file}
            type="file"
            accept="image/*"
            className="visually-hidden"
            tabIndex={-1}
            aria-hidden="true"
            onChange={(event) => {
              void takePhoto(event.target.files?.[0]);
              event.target.value = '';
            }}
          />
          <div
            className={`meal-photo-well${draft.photo.kind === 'none' ? ' is-empty' : ''}${dragging ? ' is-dragging' : ''}`}
            onDragOver={(event) => {
              event.preventDefault();
              setDragging(true);
            }}
            onDragLeave={() => setDragging(false)}
            onDrop={onDrop}
          >
            {draft.photo.kind === 'none' ? (
              <>
                <Icon name="camera" size={22} className="meal-photo-well__icon" />
                <span className="t-headline">{copy.sheet.photoAdd}</span>
                <button type="button" className="button button--primary" onClick={() => fileInput.current?.click()}>
                  <Icon name="photo" size={14} />
                  {copy.sheet.photoChoose}
                </button>
                <span className="t-footnote t-secondary">{copy.sheet.photoHint}</span>
              </>
            ) : (
              <>
                {draft.photo.kind === 'picked' ? (
                  <img className="meal-photo-well__image" src={draft.photo.url} alt={copy.card.photo} />
                ) : (
                  <HubImage className="meal-photo-well__image" path={mealPhotoPath(draft.photo.name)} alt={copy.card.photo} />
                )}
                <span className="meal-photo-well__actions">
                  <button type="button" className="button" onClick={() => fileInput.current?.click()}>
                    {copy.sheet.photoReplace}
                  </button>
                  <button type="button" className="button" onClick={() => update({ photo: { kind: 'none' } })}>
                    <Icon name="trash" size={14} />
                    {copy.sheet.photoRemove}
                  </button>
                </span>
              </>
            )}
            {preparing ? (
              <span className="meal-photo-well__preparing" role="status">
                <span className="meal-spinner" aria-hidden="true" />
                {copy.sheet.photoPreparing}
              </span>
            ) : null}
          </div>
          <FieldProblem text={problems.photo} />

          <div className="form-card">
            <div className="form-row">
              <label htmlFor={ids.time}>
                <Icon name="timer" size={14} />
                {copy.sheet.time}
              </label>
              <input
                id={ids.time}
                type="time"
                className="field__input"
                value={draft.time}
                required
                onChange={(event) => {
                  const time = event.target.value;
                  if (!time) return;
                  update(draft.momentPicked ? { time } : { time, moment: likelyMoment(time) });
                }}
              />
            </div>
            <FieldProblem text={problems.time} />
            <div className="form-field">
              <span className="t-subheadline t-secondary" id={`${ids.time}-moment`}>
                {copy.sheet.moment}
              </span>
              <div className="meal-moments" role="radiogroup" aria-labelledby={`${ids.time}-moment`}>
                {MOMENTS.map((moment) => (
                  <button
                    key={moment}
                    type="button"
                    role="radio"
                    aria-checked={draft.moment === moment}
                    className={`meal-moment-chip${draft.moment === moment ? ' is-on' : ''}`}
                    onClick={() => update({ moment, momentPicked: true })}
                  >
                    <Icon name={momentIcon(moment)} size={13} />
                    {momentLabel(moment)}
                  </button>
                ))}
              </div>
            </div>
          </div>

          <section className="form-section">
            <div className="form-card">
              <label className="visually-hidden" htmlFor={ids.text}>
                {copy.sheet.text}
              </label>
              <textarea
                id={ids.text}
                className="form-input form-textarea"
                rows={4}
                placeholder={copy.sheet.placeholder}
                maxLength={TEXT_LIMIT}
                value={draft.text}
                data-autofocus={capture === 'photo' ? undefined : true}
                onChange={(event) => update({ text: event.target.value })}
              />
              {draft.text.length > TEXT_LIMIT - 100 ? (
                <span className={`form-counter meal-counter${draft.text.length >= TEXT_LIMIT ? ' form-counter--full' : ''}`}>
                  {copy.sheet.count(draft.text.length)}
                </span>
              ) : null}
              <FieldProblem text={problems.text} />
            </div>
            {showsValidation && !valid ? <FieldProblem text={copy.sheet.validation} /> : null}
            <p className="t-subheadline t-secondary form-footnote">{copy.sheet.footnote}</p>
          </section>
        </form>
      </Dialog>
      {asksDiscard ? (
        <ConfirmDialog
          title={copy.sheet.discardTitle}
          confirm={copy.sheet.discardConfirm}
          cancel={copy.sheet.discardKeep}
          onCancel={() => setAsksDiscard(false)}
          onConfirm={onClose}
        />
      ) : null}
    </>
  );
}
