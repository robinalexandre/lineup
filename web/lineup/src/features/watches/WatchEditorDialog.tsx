/** A watch's form: what to look for, its criteria, where, how often and when to tell. */

import { useId, useState, type ChangeEvent } from 'react';
import {
  CONDITIONS,
  WATCH_EVERY,
  WATCH_KINDS,
  type CatalogSite,
  type WatchDetail,
  type WatchInput,
  type WatchPlace,
} from '../../api/watches';
import { Dialog } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { AssistantProblem, SwitchRow } from '../settings/AssistantParts';
import { watchesCopy as copy } from './copy';
import { draftOf, emptyDraft, inputOf, radiusSteps, radiusText, type WatchDraft } from './watchesModel';

export function WatchEditorDialog({
  watch,
  catalog,
  places = null,
  metres = false,
  onClose,
  onSave,
}: {
  watch: WatchDetail | null;
  catalog: CatalogSite[];
  /** The user's places, the place's shortcuts; null on an older hub that keeps the place as words. */
  places?: WatchPlace[] | null;
  /** The hub keeps the radius in metres (`watches_radius_m`): steps under a kilometre too. */
  metres?: boolean;
  onClose: () => void;
  /** The failure in words, or null once saved. */
  onSave: (input: WatchInput) => Promise<string | null>;
}) {
  const ids = useId();
  const [draft, setDraft] = useState<WatchDraft>(() => (watch ? draftOf(watch, catalog, places ?? []) : emptyDraft()));
  // A watch kept as words keeps that choice on offer, so the user can go back to it.
  const [keptWords] = useState(() => draft.placeChoice === 'words');
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const named = catalog.filter((site) => site.key !== 'any');
  const update = (change: Partial<WatchDraft>) => setDraft((current) => ({ ...current, ...change }));
  const daily = draft.every === 'day' || draft.every === '3 days' || draft.every === 'week';

  const choosePlace = (choice: string) => {
    const shortcut = places?.find((place) => `place:${place.id}` === draft.placeChoice) ?? places?.[0];
    const startPoint = choice === 'point' && !draft.latitude && shortcut;
    update({
      placeChoice: choice,
      area: '',
      radius: choice && !draft.radius ? '5000' : draft.radius,
      ...(startPoint ? { latitude: String(shortcut.latitude), longitude: String(shortcut.longitude) } : {}),
    });
  };

  const submit = async () => {
    if (busy) return;
    const checked = inputOf(draft, catalog, places, metres);
    if ('error' in checked) {
      setProblem(checked.error);
      return;
    }
    setBusy(true);
    const failed = await onSave(checked.input);
    setBusy(false);
    if (failed) setProblem(failed);
    else onClose();
  };

  const row = (label: string, field: keyof WatchDraft, props: Record<string, unknown> = {}) => (
    <div className="form-row">
      <label htmlFor={`${ids}-${field}`}>{label}</label>
      <input
        id={`${ids}-${field}`}
        className="field__input form-input--end watch-form__input"
        value={String(draft[field])}
        onChange={(event) => update({ [field]: event.target.value } as Partial<WatchDraft>)}
        {...props}
      />
    </div>
  );

  const radiusRow = () => {
    const current = Number(draft.radius);
    return (
      <div className="form-row">
        <label htmlFor={`${ids}-radius`}>{copy.form.radius}</label>
        <select id={`${ids}-radius`} className="assistant__select" value={draft.radius} onChange={(event) => update({ radius: event.target.value })}>
          <option value="">—</option>
          {radiusSteps(metres, Number.isFinite(current) && current > 0 ? current : null).map((step) => (
            <option key={step} value={String(step)}>
              {radiusText(step)}
            </option>
          ))}
        </select>
      </div>
    );
  };

  return (
    <Dialog
      title={watch ? copy.form.editTitle : copy.form.newTitle}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <PendingButton type="submit" form={`${ids}-form`} className="button--primary" pending={busy} disabled={!draft.query.trim() && !busy}>
            {watch ? copy.form.save : copy.form.create}
          </PendingButton>
        </>
      }
    >
      <form
        id={`${ids}-form`}
        className="dialog-form watch-form"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          void submit();
        }}
      >
        {problem ? <AssistantProblem text={problem} /> : null}
        <div className="form-card">
          <div className="form-field">
            <label className="visually-hidden" htmlFor={`${ids}-query`}>
              {copy.form.query}
            </label>
            <input
              id={`${ids}-query`}
              className="form-input form-input--title"
              placeholder={copy.form.query}
              value={draft.query}
              maxLength={200}
              onChange={(event) => update({ query: event.target.value.replace(/[\r\n]/g, '') })}
              data-autofocus
            />
          </div>
          <div className="form-field">
            <label className="visually-hidden" htmlFor={`${ids}-name`}>
              {copy.form.name}
            </label>
            <input
              id={`${ids}-name`}
              className="form-input"
              placeholder={copy.form.name}
              value={draft.name}
              maxLength={80}
              onChange={(event) => update({ name: event.target.value.replace(/[\r\n]/g, '') })}
            />
          </div>
          <div className="form-row">
            <label htmlFor={`${ids}-kind`}>{copy.form.kind}</label>
            <select id={`${ids}-kind`} className="assistant__select" value={draft.kind} onChange={(event) => update({ kind: event.target.value as WatchDraft['kind'] })}>
              {WATCH_KINDS.map((kind) => (
                <option key={kind} value={kind}>
                  {copy.kind[kind]}
                </option>
              ))}
            </select>
          </div>
        </div>

        <section className="form-section" aria-labelledby={`${ids}-criteria`}>
          <h3 className="form-section-title t-section-header" id={`${ids}-criteria`}>
            {copy.form.criteria}
          </h3>
          <div className="form-card">
            {row(copy.form.maxPrice, 'maxPrice', { inputMode: 'decimal' })}
            {row(copy.form.currency, 'currency', { maxLength: 3 })}
            {places === null ? (
              <>
                {row(copy.form.place, 'place', { maxLength: 80 })}
                {radiusRow()}
              </>
            ) : (
              <>
                <div className="form-row">
                  <label htmlFor={`${ids}-placeChoice`}>{copy.form.place}</label>
                  <select
                    id={`${ids}-placeChoice`}
                    className="assistant__select"
                    value={draft.placeChoice}
                    onChange={(event) => choosePlace(event.target.value)}
                  >
                    <option value="">{copy.form.placeNone}</option>
                    {places.map((place) => (
                      <option key={place.id} value={`place:${place.id}`}>
                        {place.name}
                      </option>
                    ))}
                    {keptWords ? <option value="words">{copy.form.placeWords(draft.place)}</option> : null}
                    <option value="point">{copy.form.placePoint}</option>
                  </select>
                </div>
                {draft.placeChoice === 'point' ? (
                  <>
                    {row(copy.form.placeLabel, 'place', { maxLength: 80 })}
                    {row(copy.form.latitude, 'latitude', {
                      type: 'number',
                      inputMode: 'decimal',
                      step: 'any',
                      min: -90,
                      max: 90,
                      onChange: (event: ChangeEvent<HTMLInputElement>) => update({ latitude: event.target.value, area: '' }),
                    })}
                    {row(copy.form.longitude, 'longitude', {
                      type: 'number',
                      inputMode: 'decimal',
                      step: 'any',
                      min: -180,
                      max: 180,
                      onChange: (event: ChangeEvent<HTMLInputElement>) => update({ longitude: event.target.value, area: '' }),
                    })}
                  </>
                ) : null}
                {draft.placeChoice ? radiusRow() : null}
              </>
            )}
            {row(copy.form.from, 'from', { type: 'date' })}
            {row(copy.form.to, 'to', { type: 'date' })}
            <div className="form-row">
              <label htmlFor={`${ids}-condition`}>{copy.form.condition}</label>
              <select
                id={`${ids}-condition`}
                className="assistant__select"
                value={draft.condition}
                onChange={(event) => update({ condition: event.target.value as WatchDraft['condition'] })}
              >
                {CONDITIONS.map((condition) => (
                  <option key={condition} value={condition}>
                    {copy.conditions[condition]}
                  </option>
                ))}
              </select>
            </div>
          </div>
          {places !== null && draft.placeChoice ? <p className="form-footnote t-footnote t-secondary">{copy.form.placeFooter}</p> : null}
        </section>

        <section className="form-section" aria-labelledby={`${ids}-sites`}>
          <h3 className="form-section-title t-section-header" id={`${ids}-sites`}>
            {copy.form.sites}
          </h3>
          <div className="form-card">
            <SwitchRow label={copy.form.anySite} checked={draft.any} onChange={(any) => update({ any })} />
            {named.map((site) => {
              const note = site.status === 'needs_computer' ? copy.form.needsComputer : site.status === 'needs_setup' ? copy.form.needsSetup : '';
              return (
                <div key={site.key} className="form-row form-toggle">
                  <label htmlFor={`${ids}-site-${site.key}`}>
                    {site.label}
                    {note ? <span className="t-footnote t-secondary">{note}</span> : null}
                  </label>
                  <input
                    id={`${ids}-site-${site.key}`}
                    type="checkbox"
                    checked={draft.catalog.includes(site.key)}
                    onChange={(event) =>
                      update({
                        catalog: event.target.checked ? [...draft.catalog, site.key] : draft.catalog.filter((key) => key !== site.key),
                      })
                    }
                  />
                </div>
              );
            })}
            <div className="form-field">
              <label className="t-subheadline" htmlFor={`${ids}-other`}>
                {copy.form.otherSites}
              </label>
              <textarea
                id={`${ids}-other`}
                className="form-input form-textarea watch-form__other"
                rows={3}
                placeholder={copy.form.otherSitesPlaceholder}
                value={draft.other}
                onChange={(event) => update({ other: event.target.value })}
              />
            </div>
          </div>
          <p className="form-footnote t-footnote t-secondary">{copy.form.sitesFooter}</p>
        </section>

        <section className="form-section" aria-labelledby={`${ids}-when`}>
          <h3 className="form-section-title t-section-header" id={`${ids}-when`}>
            {copy.form.when}
          </h3>
          <div className="form-card">
            <div className="form-row">
              <label htmlFor={`${ids}-every`}>{copy.form.every}</label>
              <select
                id={`${ids}-every`}
                className="assistant__select"
                value={draft.every}
                onChange={(event) => update({ every: event.target.value as WatchDraft['every'] })}
              >
                {WATCH_EVERY.map((every) => (
                  <option key={every} value={every}>
                    {copy.every[every]}
                  </option>
                ))}
              </select>
            </div>
            {daily ? row(copy.form.at, 'at', { type: 'time' }) : null}
          </div>
        </section>

        <section className="form-section" aria-labelledby={`${ids}-alerts`}>
          <h3 className="form-section-title t-section-header" id={`${ids}-alerts`}>
            {copy.form.alerts}
          </h3>
          <div className="form-card">
            <SwitchRow label={copy.form.alertNew} checked={draft.alertNew} onChange={(alertNew) => update({ alertNew })} />
            {row(copy.form.alertDrop, 'drop', { inputMode: 'decimal' })}
            {row(copy.form.alertBelow, 'below', { inputMode: 'decimal' })}
            <SwitchRow label={copy.form.alertStock} checked={draft.stock} onChange={(stock) => update({ stock })} />
          </div>
          <p className="form-footnote t-footnote t-secondary">
            {copy.form.alertsFooter} {copy.detail.readOnly}
          </p>
        </section>
      </form>
    </Dialog>
  );
}
