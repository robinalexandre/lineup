/**
 * The Bilan (DESIGN §7.4), at the end of a run: "Bravo !" or "Bilan", the rounds still to
 * rate, the rounds and each exercise as done, the overall feeling and notes, then
 * "Enregistrer" (`POST /guides/{id}/logs`, source `timer`) or "Ne pas enregistrer". Offline,
 * the session waits in the outbox; a send the hub refuses keeps the run saved here and offers
 * "Réessayer".
 */

import { useQueryClient } from '@tanstack/react-query';
import { useMemo, useRef, useState } from 'react';
import { newIdempotencyKey } from '../../api/client';
import { logRequests, type LogCircuit, type LogIn, type WorkoutGuide, type WorkoutSession } from '../../api/guides';
import { isHubError } from '../../api/errors';
import { ConfirmDialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy, errorMessage } from '../../shared/copy';
import { sendOrQueue } from '../../shared/optimistic';
import { savedRunStore } from '../../shared/persoState';
import { useToast } from '../../shared/toast';
import { sportCopy as copy } from './copy';
import {
  circuitName,
  draftFromRun,
  effortOf,
  finalized,
  formatDuration,
  instant,
  isCompleted,
  localDay,
  localTime,
  settingEffort,
  timeZone,
} from './model';
import { EffortPill, EffortSheet, EffortTrack, FeelingPicker } from './parts';
import type { RunnerEngine } from './runnerEngine';
import { LOG_QUERIES, refreshLogs } from './useSport';

function initialDraft(session: WorkoutSession, engine: RunnerEngine): LogCircuit[] {
  const done = new Set(engine.state.run.done);
  const circuits = draftFromRun(session, engine.steps, done, engine.state.run.efforts);
  if (engine.state.finished?.outcome !== 'stopped') return circuits;
  // Stopped early: an exercise done in no round starts unticked.
  const doneRefs = new Set(engine.steps.flatMap((step, i) => (step.kind === 'work' && done.has(i) ? [`${step.circuit}:${step.exercise}`] : [])));
  return circuits.map((circuit, c) => ({
    ...circuit,
    exercises: circuit.exercises.map((exercise, e) => (doneRefs.has(`${c}:${e}`) ? exercise : { ...exercise, done: false })),
  }));
}

/** The log sent: rounds no longer done lose their efforts, the browser's day, time and zone. */
export function bilanLogIn(
  session: WorkoutSession,
  circuits: LogCircuit[],
  startedAt: number,
  finishedAt: number,
  feeling: number | null,
  notes: string,
): LogIn {
  const final = finalized(circuits);
  const start = new Date(startedAt);
  return {
    source: 'timer',
    session: session.name,
    started_at: instant(start),
    finished_at: instant(new Date(finishedAt)),
    duration_seconds: Math.max(0, Math.round((finishedAt - startedAt) / 1000)),
    completed: isCompleted(final),
    feeling,
    notes: notes.trim(),
    circuits: final,
    tz: timeZone(),
    local_day: localDay(start),
    local_time: localTime(start),
  };
}

export function Bilan({
  guide,
  session,
  engine,
  onDone,
}: {
  guide: WorkoutGuide;
  session: WorkoutSession;
  engine: RunnerEngine;
  onDone: () => void;
}) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const finished = engine.state.finished!;
  const [circuits, setCircuits] = useState(() => initialDraft(session, engine));
  const [feeling, setFeeling] = useState<number | null>(null);
  const [notes, setNotes] = useState('');
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);
  const [discarding, setDiscarding] = useState(false);
  const [rating, setRating] = useState<{ c: number; e: number; round: number } | null>(null);
  const key = useRef(newIdempotencyKey());
  const completed = finished.outcome === 'completed';
  const duration = Math.max(0, finished.at - engine.state.run.startedAt);

  const pending = useMemo(
    () =>
      circuits.flatMap((circuit, c) =>
        Array.from({ length: circuit.rounds_done ?? 0 }, (_, r) => r + 1).flatMap((round) =>
          circuit.exercises.flatMap((exercise, e) => (exercise.done && !effortOf(exercise.efforts, round) ? [{ c, e, round }] : [])),
        ),
      ),
    [circuits],
  );

  const setExercise = (c: number, e: number, change: (exercise: LogCircuit['exercises'][number]) => LogCircuit['exercises'][number]) =>
    setCircuits((list) =>
      list.map((circuit, i) => (i === c ? { ...circuit, exercises: circuit.exercises.map((x, j) => (j === e ? change(x) : x)) } : circuit)),
    );
  const rate = (c: number, e: number, round: number, rpe: number | null, note: string) =>
    setExercise(c, e, (x) => ({ ...x, efforts: settingEffort(x.efforts, round, rpe, note) }));

  const save = async () => {
    if (saving) return;
    setSaving(true);
    try {
      const log = bilanLogIn(session, circuits, engine.state.run.startedAt, finished.at, feeling, notes);
      // Offline, the session waits in the outbox (its key makes the replay safe): the run ends all the same.
      const sent = await sendOrQueue(logRequests.create(guide.id, log, key.current), guide.title, LOG_QUERIES.map((name) => [name]));
      savedRunStore.clear();
      refreshLogs(queryClient);
      toast.show({ text: 'queued' in sent ? commonCopy.state.queued(guide.title) : copy.toast.saved });
      onDone();
    } catch (error) {
      setFailed(true);
      toast.show({
        text: `${commonCopy.state.sendFailed} · ${isHubError(error) ? errorMessage(error) : commonCopy.error.unknown}`,
        action: { label: commonCopy.retry, onClick: () => void save() },
      });
    } finally {
      setSaving(false);
    }
  };

  const ratingExercise = rating ? circuits[rating.c]?.exercises[rating.e] : null;
  const ratingValue = rating && ratingExercise ? effortOf(ratingExercise.efforts, rating.round) : null;

  return (
    <div className="bilan">
      <header className="bilan__header">
        <p className="t-kicker">{completed ? copy.bilan.kickerCompleted : copy.bilan.kickerStopped}</p>
        <h1 className="bilan__title t-rounded">{completed ? copy.bilan.titleCompleted : copy.bilan.titleStopped}</h1>
        <p className="runner__chips">
          <span className="runner-chip">
            <Icon name="timer" size={12} />
            {formatDuration(Math.round(duration / 1000))}
          </span>
          <span className="runner-chip">{session.name}</span>
        </p>
      </header>

      {pending.length > 0 ? (
        <section className="bilan__section" aria-labelledby="bilan-to-rate">
          <h2 className="t-section-header" id="bilan-to-rate">
            {copy.bilan.toRate}
          </h2>
          <ul className="bilan-card bilan__to-rate">
            {pending.map(({ c, e, round }) => {
              const name = circuits[c]!.exercises[e]!.name;
              return (
                <li key={`${c}:${e}:${round}`} className="bilan__rate-row">
                  <span>{copy.bilan.toRateRow(name, round)}</span>
                  <EffortTrack value={null} onCommit={(rpe) => rate(c, e, round, rpe, '')} label={copy.bilan.toRateRow(name, round)} />
                </li>
              );
            })}
          </ul>
          <p className="t-footnote bilan__muted">{copy.bilan.toRateFooter}</p>
        </section>
      ) : null}

      {circuits.map((circuit, c) => {
        const uncounted = circuit.exercises.some((x) => x.done && x.efforts.some((effort) => effort.round > (circuit.rounds_done ?? 0)));
        return (
          <section key={c} className="bilan__section" aria-labelledby={`bilan-circuit-${c}`}>
            <h2 className="t-section-header" id={`bilan-circuit-${c}`}>
              {circuitName(circuit)}
            </h2>
            <div className="bilan-card">
              <div className="bilan__rounds">
                <span>{copy.bilan.rounds(circuit.rounds_planned)}</span>
                <span className="bilan__stepper">
                  <button
                    type="button"
                    className="runner__icon-button"
                    aria-label={`${copy.bilan.rounds(circuit.rounds_planned)} −`}
                    disabled={(circuit.rounds_done ?? 0) <= 0}
                    onClick={() => setCircuits((list) => list.map((x, i) => (i === c ? { ...x, rounds_done: Math.max(0, (x.rounds_done ?? 0) - 1) } : x)))}
                  >
                    <Icon name="minus" size={14} />
                  </button>
                  <output className="bilan__count" aria-live="polite">
                    {circuit.rounds_done ?? 0}
                  </output>
                  <button
                    type="button"
                    className="runner__icon-button"
                    aria-label={`${copy.bilan.rounds(circuit.rounds_planned)} +`}
                    disabled={(circuit.rounds_done ?? 0) >= circuit.rounds_planned}
                    onClick={() =>
                      setCircuits((list) => list.map((x, i) => (i === c ? { ...x, rounds_done: Math.min(x.rounds_planned, (x.rounds_done ?? 0) + 1) } : x)))
                    }
                  >
                    <Icon name="plus" size={14} />
                  </button>
                </span>
              </div>
              {circuit.exercises.map((exercise, e) => (
                <div key={e} className="bilan__exercise">
                  <label className="bilan__done">
                    <input type="checkbox" checked={exercise.done} onChange={(event) => setExercise(c, e, (x) => ({ ...x, done: event.target.checked }))} />
                    <span>{exercise.name}</span>
                    <span className="visually-hidden">{copy.bilan.done}</span>
                  </label>
                  <span className="bilan__fields">
                    <input
                      className="bilan__input"
                      aria-label={`${copy.bilan.reps}, ${exercise.name}`}
                      placeholder={copy.bilan.reps}
                      maxLength={40}
                      value={exercise.reps}
                      onChange={(event) => setExercise(c, e, (x) => ({ ...x, reps: event.target.value }))}
                    />
                    <input
                      className="bilan__input"
                      aria-label={`${copy.bilan.load}, ${exercise.name}`}
                      placeholder={copy.bilan.load}
                      maxLength={60}
                      value={exercise.load}
                      onChange={(event) => setExercise(c, e, (x) => ({ ...x, load: event.target.value }))}
                    />
                  </span>
                  {exercise.done && (circuit.rounds_done ?? 0) > 0 ? (
                    <span className="effort-pills">
                      {Array.from({ length: circuit.rounds_done ?? 0 }, (_, r) => {
                        const value = effortOf(exercise.efforts, r + 1);
                        return (
                          <EffortPill key={r} round={r + 1} rpe={value?.rpe ?? null} note={value?.note ?? ''} onClick={() => setRating({ c, e, round: r + 1 })} />
                        );
                      })}
                    </span>
                  ) : null}
                </div>
              ))}
            </div>
            {uncounted ? <p className="t-footnote bilan__muted">{copy.bilan.uncounted}</p> : null}
          </section>
        );
      })}

      <section className="bilan__section">
        <h2 className="t-section-header">{copy.feeling.label}</h2>
        <FeelingPicker value={feeling} onChange={setFeeling} />
      </section>
      <section className="bilan__section">
        <label className="t-section-header" htmlFor="bilan-notes">
          {copy.bilan.notes}
        </label>
        <textarea
          id="bilan-notes"
          className="bilan__notes"
          rows={3}
          maxLength={2000}
          placeholder={copy.bilan.notesPlaceholder}
          value={notes}
          onChange={(event) => setNotes(event.target.value.slice(0, 2000))}
        />
      </section>

      <div className="bilan__actions">
        <PendingButton className="button--primary bilan__save" pending={saving} onClick={() => void save()}>
          {copy.bilan.save}
        </PendingButton>
        <button type="button" className="runner__text-button" onClick={() => setDiscarding(true)}>
          {copy.bilan.discard}
        </button>
        {failed ? <p className="t-footnote bilan__muted">{copy.bilan.unsent}</p> : null}
      </div>

      {discarding ? (
        <ConfirmDialog
          title={copy.bilan.discardTitle}
          confirm={copy.bilan.discardConfirm}
          cancel={copy.bilan.discardKeep}
          onCancel={() => setDiscarding(false)}
          onConfirm={() => {
            setDiscarding(false);
            savedRunStore.clear();
            onDone();
          }}
        />
      ) : null}
      {rating && ratingExercise ? (
        <EffortSheet
          title={copy.effort.title(ratingExercise.name, rating.round)}
          initial={ratingValue ? { rpe: ratingValue.rpe, note: ratingValue.note } : null}
          clearable
          onClose={() => setRating(null)}
          onSave={(rpe, note) => rate(rating.c, rating.e, rating.round, rpe, note)}
        />
      ) : null}
    </div>
  );
}
