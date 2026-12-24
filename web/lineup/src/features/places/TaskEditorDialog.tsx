/**
 * A zone task's form: arriving or leaving, on or off, its places, its title and what the
 * assistant does; for a saved one, « Lancer maintenant » and « Supprimer la tâche ».
 */

import { useId, useState } from 'react';
import { zoneSource, type LocationZone, type ZoneKind, type ZoneTaskForm } from '../../api/location';
import { Dialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { AssistantProblem, SwitchRow } from '../settings/AssistantParts';
import { placesCopy, taskCopy as copy } from './copy';
import { taskForm, zoneIcon, type TaskDraft } from './placesModel';

export function TaskEditorDialog({
  initial,
  zones,
  onClose,
  onSave,
  onRun,
  onDelete,
}: {
  initial: TaskDraft;
  zones: LocationZone[];
  onClose: () => void;
  /** The failure in words, or null once done. */
  onSave: (form: ZoneTaskForm) => Promise<string | null>;
  onRun?: () => Promise<string | null>;
  onDelete?: () => Promise<string | null>;
}) {
  const ids = useId();
  const [draft, setDraft] = useState(initial);
  const [running, setRunning] = useState<'save' | 'run' | 'delete' | null>(null);
  const busy = running !== null;
  const [problem, setProblem] = useState<string | null>(null);
  const [started, setStarted] = useState(false);
  const form = taskForm(draft, zones);
  const spots = zones.filter((zone) => zoneSource(zone) === 'spot').map((zone) => zone.id);
  const update = (change: Partial<TaskDraft>) => setDraft((current) => ({ ...current, ...change }));

  const toggle = (id: string, on: boolean) =>
    setDraft((current) => ({ ...current, zones: on ? [...current.zones, id] : current.zones.filter((zone) => zone !== id) }));

  const perform = async (name: 'save' | 'delete', action: () => Promise<string | null>) => {
    if (busy) return;
    setRunning(name);
    const failed = await action();
    setRunning(null);
    if (failed) setProblem(failed);
    else onClose();
  };

  const run = async () => {
    if (!onRun) return;
    setRunning('run');
    const failed = await onRun();
    setRunning(null);
    setProblem(failed);
    setStarted(failed === null);
  };

  return (
    <Dialog
      title={initial.taskId === null ? copy.new : copy.edit}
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
          <div className="form-row places-kind">
            <span id={`${ids}-kind`}>{copy.kind}</span>
            <div className="segmented" role="radiogroup" aria-labelledby={`${ids}-kind`}>
              {(['enter', 'exit'] as ZoneKind[]).map((kind) => (
                <button
                  key={kind}
                  type="button"
                  role="radio"
                  aria-checked={draft.kind === kind}
                  className={`segmented__item${draft.kind === kind ? ' is-checked' : ''}`}
                  onClick={() => update({ kind })}
                >
                  {kind === 'enter' ? copy.enter : copy.exit}
                </button>
              ))}
            </div>
          </div>
          <SwitchRow label={copy.enabled} checked={draft.enabled} onChange={(enabled) => update({ enabled })} />
        </div>

        <section className="form-section" aria-labelledby={`${ids}-places`}>
          <h3 className="form-section-title t-section-header" id={`${ids}-places`}>
            {copy.places}
          </h3>
          <div className="form-card">
            {zones.map((zone) => (
              <div key={zone.id} className="form-row form-toggle">
                <label htmlFor={`${ids}-zone-${zone.id}`}>
                  <Icon name={zoneIcon(zone)} size={15} />
                  {zone.name}
                </label>
                <input
                  id={`${ids}-zone-${zone.id}`}
                  type="checkbox"
                  checked={draft.zones.includes(zone.id)}
                  onChange={(event) => toggle(zone.id, event.target.checked)}
                />
              </div>
            ))}
            {spots.length > 1 ? (
              <button
                type="button"
                className="places-action"
                disabled={spots.every((id) => draft.zones.includes(id))}
                onClick={() => update({ zones: [...new Set([...draft.zones, ...spots])] })}
              >
                <Icon name="wind" size={15} />
                {copy.allSpots}
              </button>
            ) : null}
          </div>
          <p className="form-footnote t-footnote t-secondary">{copy.placesFooter}</p>
        </section>

        <div className="form-card">
          <div className="form-field">
            <label className="visually-hidden" htmlFor={`${ids}-title`}>
              {copy.title}
            </label>
            <input
              id={`${ids}-title`}
              className="form-input form-input--title"
              placeholder={copy.title}
              value={draft.title}
              maxLength={200}
              onChange={(event) => update({ title: event.target.value.replace(/[\r\n]/g, '') })}
              data-autofocus
            />
          </div>
        </div>

        <section className="form-section">
          <label className="form-section-title t-section-header" htmlFor={`${ids}-request`}>
            {copy.request}
          </label>
          <div className="form-card">
            <textarea
              id={`${ids}-request`}
              className="form-input form-textarea"
              rows={5}
              value={draft.request}
              onChange={(event) => update({ request: event.target.value })}
            />
          </div>
          <p className="form-footnote t-footnote t-secondary">{copy.requestFooter}</p>
        </section>

        {onRun ? (
          <section className="form-section">
            <div className="form-card">
              <button type="button" className="places-action" disabled={busy} aria-busy={running === 'run' || undefined} onClick={() => void run()}>
                {running === 'run' ? <span className="pending-button__spinner" aria-hidden="true" /> : <Icon name="play" size={14} />}
                {copy.run}
              </button>
            </div>
            <p className="form-footnote t-footnote t-secondary" aria-live="polite">
              {started ? copy.runStarted : copy.runFooter}
            </p>
          </section>
        ) : null}

        {onDelete ? (
          <div className="form-card">
            <button
              type="button"
              className="places-action places-action--destructive"
              disabled={busy}
              aria-busy={running === 'delete' || undefined}
              onClick={() => void perform('delete', onDelete)}
            >
              {running === 'delete' ? <span className="pending-button__spinner" aria-hidden="true" /> : null}
              {copy.delete}
            </button>
          </div>
        ) : null}
      </form>
    </Dialog>
  );
}
