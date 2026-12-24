/**
 * The log form (DESIGN §7.6), add or edit, as a sheet: programme and session chips (new logs,
 * when there is a choice), date, time, minutes, rounds per circuit, each exercise's "Fait",
 * reps, load and efforts, the overall feeling and the notes. A 422 shows under its field. The
 * form waits for the hub's answer; one that cannot reach the hub goes to the outbox and the form
 * closes.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useMemo, useRef, useState } from 'react';
import { newIdempotencyKey } from '../../api/client';
import {
  guideQuery,
  isWorkout,
  logQuery,
  logRequests,
  type Log,
  type LogCircuit,
  type LogSource,
  type WorkoutGuide,
} from '../../api/guides';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { Dialog, FieldProblem } from '../../design/Dialog';
import { EmptyState } from '../../design/components';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy, errorMessage } from '../../shared/copy';
import { sendOrQueue } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { sportCopy as copy } from './copy';
import {
  circuitName,
  effortOf,
  estimatedSeconds,
  localDay,
  localTime,
  logInFromForm,
  logMinutes,
  logSeconds,
  nextSessionIndex,
  plannedCircuits,
  settingEffort,
  sortLogs,
  tapRound,
  type LogFormValue,
} from './model';
import { EffortPill, EffortSheet, FeelingPicker, RoundPicker, SportSkeleton } from './parts';
import { LOG_QUERIES, refreshLogs, useRecentLogs, useWorkouts } from './useSport';

export type LogFormMode = { kind: 'new'; guideId?: string | null } | { kind: 'edit'; logId: string; log?: Log };

type Anchor = 'what' | 'day' | 'time' | 'duration' | 'feeling' | 'notes' | `circuit-${number}`;

/** Where a 422 shows: `notes`, `local_time`, `duration_seconds`, `circuits[1].exercises[0].reps`… */
export function anchorOf(field: string, circuits: number): Anchor {
  const name = field.toLowerCase();
  if (name.startsWith('notes')) return 'notes';
  if (name.startsWith('feeling')) return 'feeling';
  if (name.includes('duration')) return 'duration';
  if (name.includes('time') || name.startsWith('started_at') || name.startsWith('finished_at')) return 'time';
  if (name.includes('day') || name === 'tz') return 'day';
  const circuit = /^circuits\[(\d+)\]/.exec(name);
  if (circuit) return circuits === 0 ? 'what' : `circuit-${Math.min(Number(circuit[1]), circuits - 1)}`;
  return 'what';
}

function formOfLog(log: Log): LogFormValue {
  return {
    session: log.session,
    circuits: log.circuits.map((circuit) => ({
      ...circuit,
      rounds_done: circuit.rounds_done ?? 0,
      rounds_planned: Math.max(circuit.rounds_planned, circuit.rounds_done ?? 0, 1),
    })),
    day: log.day,
    time: (log.local_time ?? log.time ?? '').slice(0, 5) || localTime(new Date()),
    minutes: logMinutes(logSeconds(log)),
    feeling: log.feeling && log.feeling >= 1 ? log.feeling : null,
    notes: log.notes ?? '',
  };
}

function plannedForm(guide: WorkoutGuide, index: number, base: LogFormValue | null): LogFormValue {
  const session = guide.sessions[index]!;
  const now = new Date();
  return {
    session: session.name,
    circuits: plannedCircuits(session),
    day: base?.day ?? localDay(now),
    time: base?.time ?? localTime(now),
    minutes: Math.max(1, Math.round(estimatedSeconds(session) / 60)),
    feeling: base?.feeling ?? null,
    notes: base?.notes ?? '',
  };
}

export function LogFormDialog({
  mode,
  onClose,
  onSaved,
  onDelete,
}: {
  mode: LogFormMode;
  onClose: () => void;
  onSaved: (log: Log, created: boolean) => void;
  onDelete?: (log: Log) => void;
}) {
  const isNew = mode.kind === 'new';
  const queryClient = useQueryClient();
  const toast = useToast();
  const { workouts, query: workoutsQuery } = useWorkouts();
  const recent = useRecentLogs();
  const stored = useQuery({
    ...logQuery(hub, mode.kind === 'edit' ? mode.logId : ''),
    enabled: mode.kind === 'edit' && !mode.log,
    retry: false,
  });
  const editing: Log | null = mode.kind === 'edit' ? (mode.log ?? stored.data?.log ?? null) : null;

  const latestLogs = useMemo(() => sortLogs(recent.data?.data.logs ?? []), [recent.data]);
  const preferred = mode.kind === 'new' ? mode.guideId : null;
  const [guideId, setGuideId] = useState<string | null>(preferred ?? null);
  useEffect(() => {
    if (!isNew || guideId || !workouts || workouts.length === 0) return;
    if (!recent.isFetched && !recent.isError) return;
    const latest = latestLogs.find((log) => workouts.some((w) => w.id === log.guide_id));
    setGuideId(latest?.guide_id ?? workouts[0]!.id);
  }, [isNew, guideId, workouts, latestLogs, recent.isFetched, recent.isError]);

  const guideIdShown = editing?.guide_id ?? guideId;
  const guideAnswer = useQuery({ ...guideQuery(hub, guideIdShown ?? ''), enabled: Boolean(guideIdShown) });
  const guide = guideAnswer.data && isWorkout(guideAnswer.data.guide) ? guideAnswer.data.guide : null;

  const [form, setForm] = useState<LogFormValue | null>(null);
  const [sessionIndex, setSessionIndex] = useState(0);
  const [errors, setErrors] = useState<Partial<Record<Anchor, string>>>({});
  const [saving, setSaving] = useState(false);
  const [effort, setEffort] = useState<{ c: number; e: number; round: number } | null>(null);
  const key = useRef(newIdempotencyKey());

  // A new log starts from the session after the latest one done, every round done.
  useEffect(() => {
    if (!isNew || !guide || guide.id !== guideId) return;
    if (form && form.session && guide.sessions[sessionIndex]?.name === form.session) return;
    const latest = latestLogs.find((log) => log.guide_id === guide.id) ?? guideAnswer.data?.logs[0];
    const index = nextSessionIndex(guide, latest?.session);
    setSessionIndex(index);
    if (guide.sessions[index]) setForm((current) => plannedForm(guide, index, current));
    // Only when the programme changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isNew, guide?.id, guideId]);

  useEffect(() => {
    if (editing && !form) setForm(formOfLog(editing));
  }, [editing, form]);

  const update = (change: (form: LogFormValue) => LogFormValue) => setForm((current) => (current ? change(current) : current));
  const updateCircuit = (c: number, change: (circuit: LogCircuit) => LogCircuit) =>
    update((f) => ({ ...f, circuits: f.circuits.map((circuit, i) => (i === c ? change(circuit) : circuit)) }));

  const save = async () => {
    if (!form || saving) return;
    const id = editing?.guide_id ?? guideId;
    if (!id) return;
    setErrors({});
    setSaving(true);
    const source: LogSource = editing?.source ?? 'later';
    const body = logInFromForm(form, source);
    try {
      const request = editing ? logRequests.update(editing.id, body) : logRequests.create(id, body, key.current);
      const label = guide?.title ?? copy.form.titleNew;
      const sent = await sendOrQueue<{ log: Log }>(request, label, LOG_QUERIES.map((name) => [name]));
      if ('queued' in sent) {
        // Offline: the form closes, the session shows once the outbox has sent it.
        toast.show({ text: commonCopy.state.queued(label) });
        onClose();
        return;
      }
      refreshLogs(queryClient);
      toast.show({ text: editing ? copy.toast.updated : copy.toast.added });
      onSaved(sent.answer.log, !editing);
    } catch (error) {
      if (isHubError(error, 'invalid')) {
        setErrors({ [anchorOf(error.field ?? '', form.circuits.length)]: error.detail });
      } else {
        toast.show({
          text: `${commonCopy.state.sendFailed} · ${isHubError(error) ? errorMessage(error) : commonCopy.error.unknown}`,
          action: { label: commonCopy.retry, onClick: () => void save() },
        });
      }
    } finally {
      setSaving(false);
    }
  };

  const title = isNew ? copy.form.titleNew : copy.form.titleEdit;
  const today = localDay(new Date());

  let body;
  if (mode.kind === 'edit' && !editing) {
    body = stored.error ? (
      <EmptyState>
        {isHubError(stored.error, 'not_found')
          ? copy.form.missing
          : isHubError(stored.error)
            ? errorMessage(stored.error)
            : commonCopy.error.unknown}
      </EmptyState>
    ) : (
      <SportSkeleton rows={4} />
    );
  } else if (isNew && workouts && workouts.length === 0) {
    body = <EmptyState>{copy.home.empty}</EmptyState>;
  } else if (isNew && !workouts && workoutsQuery.error) {
    body = <EmptyState>{copy.form.offline}</EmptyState>;
  } else if (!form) {
    body = <SportSkeleton rows={4} />;
  } else {
    const kicker = copy.source[editing?.source ?? 'later'];
    body = (
      <form
        className="dialog-form log-form"
        onSubmit={(event) => {
          event.preventDefault();
          void save();
        }}
      >
        <p className="t-kicker">{kicker}</p>
        {isNew && workouts && workouts.length > 1 ? (
          <div className="form-section">
            <h3 className="form-section-title t-section-header">{copy.form.programme}</h3>
            <div className="sport-choice" role="radiogroup" aria-label={copy.form.programme}>
              {workouts.map((workout) => (
                <button
                  key={workout.id}
                  type="button"
                  role="radio"
                  aria-checked={workout.id === guideId}
                  className={`chip chip--button sport-toggle${workout.id === guideId ? ' is-on' : ''}`}
                  onClick={() => {
                    if (workout.id === guideId) return;
                    setGuideId(workout.id);
                    setForm(null);
                  }}
                >
                  {workout.title}
                </button>
              ))}
            </div>
          </div>
        ) : null}
        {isNew && guide && guide.sessions.length > 1 ? (
          <div className="form-section">
            <h3 className="form-section-title t-section-header">{copy.form.session}</h3>
            <div className="sport-choice" role="radiogroup" aria-label={copy.form.session}>
              {guide.sessions.map((session, index) => (
                <button
                  key={session.name + index}
                  type="button"
                  role="radio"
                  aria-checked={index === sessionIndex}
                  className={`chip chip--button sport-toggle${index === sessionIndex ? ' is-on' : ''}`}
                  onClick={() => {
                    setSessionIndex(index);
                    setForm((current) => plannedForm(guide, index, current));
                  }}
                >
                  {session.name}
                </button>
              ))}
            </div>
          </div>
        ) : null}
        <FieldProblem text={errors.what} />

        <div className="form-card">
          <label className="form-row">
            <span>{copy.form.date}</span>
            <input
              type="date"
              className="form-input form-input--end log-form__date"
              max={today}
              required
              value={form.day}
              onChange={(event) => event.target.value && update((f) => ({ ...f, day: event.target.value }))}
            />
          </label>
          <FieldProblem text={errors.day} />
          <label className="form-row">
            <span>{copy.form.time}</span>
            <input
              type="time"
              className="form-input form-input--end log-form__time"
              required
              value={form.time}
              onChange={(event) => event.target.value && update((f) => ({ ...f, time: event.target.value }))}
            />
          </label>
          <FieldProblem text={errors.time} />
          <label className="form-row">
            <span>{copy.form.duration}</span>
            <span className="form-row__end">
              <input
                type="number"
                className="form-input form-input--number form-input--end"
                min={1}
                max={600}
                inputMode="numeric"
                value={form.minutes ?? ''}
                onChange={(event) => {
                  const value = event.target.value === '' ? null : Math.round(Number(event.target.value));
                  update((f) => ({ ...f, minutes: value === null || Number.isNaN(value) ? null : Math.min(Math.max(value, 1), 600) }));
                }}
              />
              <span className="t-secondary">{copy.form.durationUnit}</span>
            </span>
          </label>
          <FieldProblem text={errors.duration} />
        </div>

        {form.circuits.map((circuit, c) => (
          <div key={c} className="form-section" aria-labelledby={`log-circuit-${c}`}>
            <h3 className="form-section-title t-section-header" id={`log-circuit-${c}`}>
              {circuitName(circuit)}
            </h3>
            <div className="form-card">
              <div className="form-field">
                <span className="t-subheadline t-secondary">{copy.form.roundsLabel(circuit.rounds_done ?? 0, circuit.rounds_planned)}</span>
                <RoundPicker
                  done={circuit.rounds_done ?? 0}
                  planned={circuit.rounds_planned}
                  onTap={(round) =>
                    updateCircuit(c, (current) => ({ ...current, rounds_done: tapRound(current.rounds_done ?? 0, round, current.rounds_planned) }))
                  }
                />
              </div>
              {circuit.exercises.map((exercise, e) => (
                <div key={e} className="log-form__exercise">
                  <label className="log-form__done form-toggle">
                    <input
                      type="checkbox"
                      checked={exercise.done}
                      aria-label={copy.form.doneNamed(exercise.name)}
                      onChange={(event) =>
                        updateCircuit(c, (current) => ({
                          ...current,
                          exercises: current.exercises.map((x, i) => (i === e ? { ...x, done: event.target.checked } : x)),
                        }))
                      }
                    />
                    <span className={exercise.done ? '' : 't-secondary'}>{exercise.name}</span>
                  </label>
                  <span className="log-form__fields">
                    <input
                      className="field__input log-form__small"
                      aria-label={`${copy.form.reps}, ${exercise.name}`}
                      placeholder={copy.form.reps}
                      maxLength={40}
                      value={exercise.reps}
                      onChange={(event) =>
                        updateCircuit(c, (current) => ({
                          ...current,
                          exercises: current.exercises.map((x, i) => (i === e ? { ...x, reps: event.target.value } : x)),
                        }))
                      }
                    />
                    <input
                      className="field__input log-form__small"
                      aria-label={`${copy.form.load}, ${exercise.name}`}
                      placeholder={copy.form.load}
                      maxLength={60}
                      value={exercise.load}
                      onChange={(event) =>
                        updateCircuit(c, (current) => ({
                          ...current,
                          exercises: current.exercises.map((x, i) => (i === e ? { ...x, load: event.target.value } : x)),
                        }))
                      }
                    />
                  </span>
                  {exercise.done && (circuit.rounds_done ?? 0) > 0 ? (
                    <span className="effort-pills">
                      {Array.from({ length: circuit.rounds_done ?? 0 }, (_, r) => {
                        const value = effortOf(exercise.efforts, r + 1);
                        return (
                          <EffortPill
                            key={r}
                            round={r + 1}
                            rpe={value?.rpe ?? null}
                            note={value?.note ?? ''}
                            onClick={() => setEffort({ c, e, round: r + 1 })}
                          />
                        );
                      })}
                    </span>
                  ) : null}
                </div>
              ))}
            </div>
            <FieldProblem text={errors[`circuit-${c}`]} />
          </div>
        ))}

        <div className="form-section">
          <h3 className="form-section-title t-section-header">{copy.feeling.label}</h3>
          <FeelingPicker value={form.feeling} onChange={(feeling) => update((f) => ({ ...f, feeling }))} />
          <FieldProblem text={errors.feeling} />
        </div>
        <div className="form-section">
          <label className="form-section-title t-section-header" htmlFor="log-notes">
            {copy.form.notes}
          </label>
          <div className="form-card">
            <textarea
              id="log-notes"
              className="form-input form-textarea"
              rows={3}
              maxLength={2000}
              value={form.notes}
              onChange={(event) => update((f) => ({ ...f, notes: event.target.value.slice(0, 2000) }))}
            />
          </div>
          <FieldProblem text={errors.notes} />
        </div>
        {editing && onDelete ? (
          <button
            type="button"
            className="button button--plain log-form__delete"
            onClick={() => {
              onDelete(editing);
              onClose();
            }}
          >
            {copy.form.delete}
          </button>
        ) : null}
      </form>
    );
  }

  const shownEffort =
    effort && form ? effortOf(form.circuits[effort.c]?.exercises[effort.e]?.efforts ?? [], effort.round) : null;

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
            <PendingButton className="button--primary" pending={saving} disabled={!form} onClick={() => void save()}>
              {copy.form.save}
            </PendingButton>
          </>
        }
      >
        {body}
      </Dialog>
      {effort && form ? (
        <EffortSheet
          title={copy.effort.title(form.circuits[effort.c]?.exercises[effort.e]?.name ?? '', effort.round)}
          initial={shownEffort ? { rpe: shownEffort.rpe, note: shownEffort.note } : null}
          clearable
          onClose={() => setEffort(null)}
          onSave={(rpe, note) =>
            updateCircuit(effort.c, (circuit) => ({
              ...circuit,
              exercises: circuit.exercises.map((x, i) => (i === effort.e ? { ...x, efforts: settingEffort(x.efforts, effort.round, rpe, note) } : x)),
            }))
          }
        />
      ) : null}
    </>
  );
}
