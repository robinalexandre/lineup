/**
 * A place's form: its name, its centre as latitude and longitude, the radius. A place of the
 * app's own is deleted here too, after a question.
 */

import { useId, useState } from 'react';
import { COMPASS, RADIUS, type PlaceForm } from '../../api/location';
import { ConfirmDialog, Dialog } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { AssistantProblem } from '../settings/AssistantParts';
import { placeCopy as copy, placesCopy, spotCopy } from './copy';
import { placeForm, spotForm, type PlaceDraft, type SpotDraft } from './placesModel';

export function PlaceEditorDialog({
  initial,
  onClose,
  onSave,
  onDelete,
}: {
  initial: PlaceDraft;
  onClose: () => void;
  /** The failure in words, or null once saved. */
  onSave: (form: PlaceForm) => Promise<string | null>;
  onDelete?: () => Promise<string | null>;
}) {
  const ids = useId();
  const [draft, setDraft] = useState(initial);
  const [running, setRunning] = useState<'save' | 'delete' | null>(null);
  const busy = running !== null;
  const [problem, setProblem] = useState<string | null>(null);
  const [confirming, setConfirming] = useState(false);
  const form = placeForm(draft);
  const coordinatesTyped = draft.latitude.trim() !== '' && draft.longitude.trim() !== '';
  const badSpot = draft.spot !== undefined && spotForm(draft.spot) === null;
  const badCoordinates = coordinatesTyped && draft.name.trim() !== '' && form === null && !badSpot;
  const spot = draft.spot;
  const title =
    spot === undefined
      ? initial.zoneId === null
        ? copy.new
        : copy.edit
      : initial.zoneId !== null
        ? spotCopy.edit
        : spot.kind === 'surf'
          ? spotCopy.newSurf
          : spotCopy.newWind;

  const perform = async (name: 'save' | 'delete', action: () => Promise<string | null>) => {
    if (busy) return;
    setRunning(name);
    const failed = await action();
    setRunning(null);
    if (failed) setProblem(failed);
    else onClose();
  };

  const update = (change: Partial<PlaceDraft>) => setDraft((current) => ({ ...current, ...change }));

  return (
    <>
      <Dialog
        title={title}
        onClose={onClose}
        footer={
          <>
            <button type="button" className="button" onClick={onClose}>
              {commonCopy.cancel}
            </button>
            <PendingButton type="submit" form={`${ids}-form`} className="button--primary" pending={running === 'save'} disabled={running === null ? form === null : running !== 'save'}>
              {placesCopy.save}
            </PendingButton>
          </>
        }
      >
        <form
          id={`${ids}-form`}
          className="dialog-form"
          noValidate
          onSubmit={(event) => {
            event.preventDefault();
            if (form) void perform('save', () => onSave(form));
          }}
        >
          {problem ? <AssistantProblem text={problem} /> : null}
          <div className="form-card">
            <div className="form-field">
              <label className="visually-hidden" htmlFor={`${ids}-name`}>
                {copy.name}
              </label>
              <input
                id={`${ids}-name`}
                className="form-input form-input--title"
                placeholder={copy.name}
                value={draft.name}
                maxLength={80}
                onChange={(event) => update({ name: event.target.value.replace(/[\r\n]/g, '') })}
                data-autofocus
              />
            </div>
          </div>
          <section className="form-section">
            <div className="form-card">
              <div className="form-row">
                <label htmlFor={`${ids}-latitude`}>{copy.latitude}</label>
                <input
                  id={`${ids}-latitude`}
                  className="field__input form-input--end places-coordinate"
                  type="number"
                  inputMode="decimal"
                  step="any"
                  min={-90}
                  max={90}
                  value={draft.latitude}
                  aria-invalid={badCoordinates ? true : undefined}
                  onChange={(event) => update({ latitude: event.target.value })}
                />
              </div>
              <div className="form-row">
                <label htmlFor={`${ids}-longitude`}>{copy.longitude}</label>
                <input
                  id={`${ids}-longitude`}
                  className="field__input form-input--end places-coordinate"
                  type="number"
                  inputMode="decimal"
                  step="any"
                  min={-180}
                  max={180}
                  value={draft.longitude}
                  aria-invalid={badCoordinates ? true : undefined}
                  onChange={(event) => update({ longitude: event.target.value })}
                />
              </div>
              <div className="form-row">
                <label htmlFor={`${ids}-radius`}>{copy.radius}</label>
                <output htmlFor={`${ids}-radius`} className="t-secondary places-radius__value">
                  {copy.radiusValue(draft.radius)}
                </output>
              </div>
              <div className="form-field">
                <input
                  id={`${ids}-radius`}
                  className="places-range"
                  type="range"
                  min={RADIUS.min}
                  max={RADIUS.max}
                  step={RADIUS.step}
                  value={draft.radius}
                  aria-valuetext={copy.radiusValue(draft.radius)}
                  onChange={(event) => update({ radius: Number(event.target.value) })}
                />
              </div>
            </div>
            <p className="form-footnote t-footnote t-secondary">
              {badCoordinates ? placesCopy.error.coordinates : copy.coordinatesFooter}
            </p>
          </section>
          {spot ? (
            <SpotSection
              spot={spot}
              invalid={badSpot}
              onChange={(change) => setDraft((current) => (current.spot ? { ...current, spot: { ...current.spot, ...change } } : current))}
            />
          ) : null}
          {onDelete ? (
            <div className="form-card">
              <button
                type="button"
                className="places-action places-action--destructive"
                disabled={busy}
                aria-busy={running === 'delete' || undefined}
                onClick={() => setConfirming(true)}
              >
                {running === 'delete' ? <span className="pending-button__spinner" aria-hidden="true" /> : null}
                {spot ? spotCopy.delete : copy.delete}
              </button>
            </div>
          ) : null}
        </form>
      </Dialog>
      {confirming && onDelete ? (
        <ConfirmDialog
          title={copy.deleteTitle(draft.name.trim() || initial.name)}
          message={copy.deleteMessage}
          confirm={spot ? spotCopy.delete : copy.delete}
          cancel={commonCopy.cancel}
          onCancel={() => setConfirming(false)}
          onConfirm={() => {
            setConfirming(false);
            void perform('delete', onDelete);
          }}
        />
      ) : null}
    </>
  );
}

/** A spot's settings: the wind's directions and range, or the beach's facing and waves; its season. */
function SpotSection({ spot, invalid, onChange }: { spot: SpotDraft; invalid: boolean; onChange: (change: Partial<SpotDraft>) => void }) {
  const ids = useId();
  const numberField = (key: 'minKnots' | 'maxKnots' | 'minWave' | 'maxWave', label: string, step: number, placeholder?: string) => (
    <div className="form-row">
      <label htmlFor={`${ids}-${key}`}>{label}</label>
      <input
        id={`${ids}-${key}`}
        className="field__input form-input--end places-coordinate"
        type="number"
        inputMode="decimal"
        step={step}
        min={0}
        placeholder={placeholder}
        value={spot[key]}
        aria-invalid={invalid ? true : undefined}
        onChange={(event) => onChange({ [key]: event.target.value })}
      />
    </div>
  );
  const dayField = (key: 'from' | 'until', label: string) => (
    <div className="form-row">
      <label htmlFor={`${ids}-${key}`}>{label}</label>
      <input
        id={`${ids}-${key}`}
        className="field__input form-input--end"
        type="date"
        value={spot[key]}
        aria-invalid={invalid ? true : undefined}
        onChange={(event) => onChange({ [key]: event.target.value })}
      />
    </div>
  );
  return (
    <section className="form-section" aria-labelledby={`${ids}-title`} data-testid="spot-settings">
      <h3 className="form-section-title t-section-header" id={`${ids}-title`}>
        {spotCopy.title}
      </h3>
      {spot.kind === 'wind' ? (
        <>
          <fieldset className="form-card places-compass">
            <legend className="visually-hidden">{spotCopy.directions}</legend>
            <p className="form-row t-body">{spotCopy.directions}</p>
            <div className="places-compass__points">
              {COMPASS.map((point, index) => (
                <label key={point} className="places-compass__point">
                  <input
                    type="checkbox"
                    checked={spot.directions.includes(point)}
                    onChange={(event) =>
                      onChange({
                        directions: event.target.checked ? [...spot.directions, point] : spot.directions.filter((d) => d !== point),
                      })
                    }
                  />
                  {spotCopy.points[index]}
                </label>
              ))}
            </div>
          </fieldset>
          <p className="form-footnote t-footnote t-secondary">{spotCopy.directionsFooter}</p>
          <div className="form-card">
            {numberField('minKnots', spotCopy.minKnots, 1)}
            {numberField('maxKnots', spotCopy.maxKnots, 1, spotCopy.none)}
          </div>
          <p className="form-footnote t-footnote t-secondary">{spotCopy.windFooter}</p>
        </>
      ) : (
        <>
          <div className="form-card">
            <div className="form-row">
              <label htmlFor={`${ids}-facing`}>{spotCopy.facing}</label>
              <select id={`${ids}-facing`} className="assistant__select" value={spot.facing} onChange={(event) => onChange({ facing: event.target.value })}>
                {COMPASS.map((point, index) => (
                  <option key={point} value={point}>
                    {spotCopy.points[index]}
                  </option>
                ))}
              </select>
            </div>
            {numberField('minWave', spotCopy.minWave, 0.1)}
            {numberField('maxWave', spotCopy.maxWave, 0.1)}
          </div>
          <p className="form-footnote t-footnote t-secondary">{spotCopy.surfFooter}</p>
        </>
      )}
      <div className="form-card">
        {dayField('from', spotCopy.from)}
        {dayField('until', spotCopy.until)}
      </div>
      <p className="form-footnote t-footnote t-secondary" role={invalid ? 'alert' : undefined}>
        {invalid ? spotCopy.invalid : spotCopy.seasonFooter}
      </p>
    </section>
  );
}
