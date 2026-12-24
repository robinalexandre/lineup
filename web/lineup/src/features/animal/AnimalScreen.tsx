/**
 * Animal translation, beta (Perso, docs/hub-api.md §40): where the training stands, the
 * form that imports recordings with their context, the interpretation of a new sound as a
 * guess, and the recordings kept. Every sentence says this is a guess about one animal.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState, type FormEvent } from 'react';
import {
  addRecording,
  animalTranslationQuery,
  deleteRecording,
  interpretRecording,
  levelOf,
  nameAnimal,
  recordingAudioPath,
  relabelRecording,
  type AnimalGuess,
  type AnimalRecording,
  type AnimalTraining,
  type AudioPayload,
} from '../../api/animalTranslation';
import { newIdempotencyKey } from '../../api/client';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { Banner, EmptyState, SkeletonRow } from '../../design/components';
import { ConfirmDialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { number, shortDate } from '../../shared/format';
import { useToast } from '../../shared/toast';
import { AssistantProblem, assistantErrorText } from '../settings/AssistantParts';
import { toPayload } from './audioFile';
import { animalCopy as copy } from './copy';
import './animal.css';

function problemText(error: unknown): string {
  if (isHubError(error, 'invalid')) return error.detail;
  return assistantErrorText(error, copy.off);
}

export function AnimalScreen() {
  const queryClient = useQueryClient();
  const query = useQuery(animalTranslationQuery(hub));
  const data = query.data?.data;
  const refresh = () => queryClient.invalidateQueries({ queryKey: animalTranslationQuery(hub).queryKey });

  return (
    <section className="animal" aria-labelledby="animal-title">
      <header className="animal__header">
        <div>
          <h1 className="t-title2 animal__title" id="animal-title">
            {copy.title}
            <span className="animal__beta">{copy.beta}</span>
          </h1>
          <p className="t-footnote t-secondary">{copy.subtitle}</p>
        </div>
      </header>

      {query.error ? <AssistantProblem text={assistantErrorText(query.error, copy.off)} onRetry={() => void query.refetch()} /> : null}
      {query.isPending ? (
        <div aria-busy="true">
          {Array.from({ length: 3 }, (_, index) => (
            <SkeletonRow key={index} seed={index} />
          ))}
        </div>
      ) : null}

      {data ? (
        <>
          <AnimalName animal={data.animal} onSaved={refresh} />
          <TrainingCard training={data.training} />
          <AddRecordings wavOnly={data.decoders.length === 0} onAdded={refresh} />
          <InterpretCard training={data.training} onTaught={refresh} />
          <Recordings recordings={data.recordings} onChanged={refresh} />
        </>
      ) : null}
    </section>
  );
}

function AnimalName({ animal, onSaved }: { animal: string | null; onSaved: () => void }) {
  const toast = useToast();
  const [name, setName] = useState(animal ?? '');
  const [problem, setProblem] = useState<string | null>(null);
  useEffect(() => setName(animal ?? ''), [animal]);
  const [saving, setSaving] = useState(false);
  const save = async (event: FormEvent) => {
    event.preventDefault();
    if (saving) return;
    setSaving(true);
    try {
      await nameAnimal(hub, name.trim() || null);
      setProblem(null);
      toast.show({ text: copy.animal.saved });
      onSaved();
    } catch (error) {
      setProblem(problemText(error));
    } finally {
      setSaving(false);
    }
  };
  return (
    <form className="animal-name" onSubmit={(event) => void save(event)}>
      <label className="t-footnote t-secondary" htmlFor="animal-name">
        {copy.animal.label}
      </label>
      <div className="animal-name__row">
        <input id="animal-name" className="input" value={name} maxLength={40} placeholder={copy.animal.placeholder} onChange={(event) => setName(event.target.value)} />
        <PendingButton type="submit" pending={saving} disabled={!saving && (animal ?? '') === name.trim()}>
          {copy.animal.save}
        </PendingButton>
      </div>
      {problem ? (
        <p className="t-footnote animal-problem" role="alert">
          {problem}
        </p>
      ) : null}
    </form>
  );
}

function TrainingCard({ training }: { training: AnimalTraining }) {
  return (
    <section className="animal-card" aria-labelledby="animal-training-title" data-testid="training">
      <header className="animal-card__head">
        <h2 className="t-section-header" id="animal-training-title">
          {copy.training.title}
        </h2>
        <span className={`animal-state animal-state--${training.trained ? 'trained' : 'untrained'}`}>
          {training.trained ? copy.training.trained : copy.training.untrained}
        </span>
      </header>
      <p className="t-footnote t-secondary">{copy.training.rule(training.min_per_context, training.min_contexts)}</p>
      <p className="t-subheadline" data-testid="training-count">
        {copy.training.have(training.recordings)}
        {training.trained ? null : <span className="t-secondary">, {copy.training.missing(training.missing_recordings)}</span>}
      </p>
      {training.trained ? <p className="t-footnote t-secondary">{copy.training.ready}</p> : null}
      {training.contexts.length === 0 ? (
        <p className="t-footnote t-secondary">{copy.training.noContext}</p>
      ) : (
        <ul className="animal-contexts" aria-label={copy.training.title}>
          {training.contexts.map((item) => (
            <li key={item.context} className={`animal-context${item.missing === 0 ? ' animal-context--ready' : ''}`}>
              <span className="animal-context__name">{item.context}</span>
              <span className="animal-context__count t-footnote">{copy.training.contextCount(item.count, training.min_per_context)}</span>
              <span className="animal-context__state t-caption">{item.missing === 0 ? copy.training.contextReady : copy.training.contextMissing(item.missing)}</span>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function FilePicker({ id, label, multiple, files, onPick }: { id: string; label: string; multiple?: boolean; files: File[]; onPick: (files: File[]) => void }) {
  const input = useRef<HTMLInputElement>(null);
  return (
    <div className="animal-files">
      <input
        ref={input}
        id={id}
        type="file"
        accept="audio/*,video/*,.m4a,.wav,.mp3,.ogg,.caf,.aac"
        multiple={multiple}
        className="visually-hidden"
        aria-label={label}
        onChange={(event) => {
          onPick(Array.from(event.target.files ?? []));
          event.target.value = '';
        }}
      />
      <button type="button" className="button" onClick={() => input.current?.click()}>
        <Icon name="plus" size={14} />
        {label}
      </button>
      {files.length > 0 ? (
        <span className="t-footnote t-secondary" data-testid={`${id}-chosen`}>
          {multiple ? copy.add.chosen(files.length) : files[0]?.name}
        </span>
      ) : null}
    </div>
  );
}

function AddRecordings({ wavOnly, onAdded }: { wavOnly: boolean; onAdded: () => void }) {
  const toast = useToast();
  const [files, setFiles] = useState<File[]>([]);
  const [context, setContext] = useState('');
  const [problems, setProblems] = useState<string[]>([]);
  const [progress, setProgress] = useState<{ done: number; total: number } | null>(null);

  const submit = async (event: FormEvent) => {
    event.preventDefault();
    if (progress) return;
    const words = context.trim();
    if (files.length === 0) return setProblems([copy.add.needFiles]);
    if (!words) return setProblems([copy.add.needContext]);
    setProblems([]);
    const failed: string[] = [];
    let added = 0;
    setProgress({ done: 0, total: files.length });
    for (const file of files) {
      try {
        await addRecording(hub, words, await toPayload(file), newIdempotencyKey());
        added += 1;
      } catch (error) {
        failed.push(copy.add.failed(file.name, problemText(error)));
      }
      setProgress({ done: added + failed.length, total: files.length });
    }
    setProgress(null);
    setProblems(failed);
    if (added > 0) {
      toast.show({ text: copy.add.added(added) });
      setFiles([]);
      onAdded();
    }
  };

  return (
    <form className="animal-card" aria-labelledby="animal-add-title" onSubmit={(event) => void submit(event)}>
      <h2 className="t-section-header" id="animal-add-title">
        {copy.add.title}
      </h2>
      <p className="t-footnote t-secondary">{copy.add.hint}</p>
      {wavOnly ? (
        <Banner tone="amber" icon="warning">
          {copy.add.wavOnly}
        </Banner>
      ) : null}
      <FilePicker id="animal-add-files" label={copy.add.files} multiple files={files} onPick={setFiles} />
      <label className="t-footnote t-secondary" htmlFor="animal-add-context">
        {copy.add.context}
      </label>
      <input
        id="animal-add-context"
        className="input"
        value={context}
        maxLength={40}
        placeholder={copy.add.contextPlaceholder}
        onChange={(event) => setContext(event.target.value)}
      />
      {problems.map((problem) => (
        <p key={problem} className="t-footnote animal-problem" role="alert">
          {problem}
        </p>
      ))}
      <div className="animal-card__actions">
        <PendingButton type="submit" className="button--primary" pending={progress !== null} expecting="long" stage={progress ? copy.add.sending(progress.done, progress.total) : undefined}>
          {progress ? copy.add.sending(progress.done, progress.total) : copy.add.submit}
        </PendingButton>
      </div>
    </form>
  );
}

function InterpretCard({ training, onTaught }: { training: AnimalTraining; onTaught: () => void }) {
  const toast = useToast();
  const [file, setFile] = useState<File | null>(null);
  const [payload, setPayload] = useState<AudioPayload | null>(null);
  const [guess, setGuess] = useState<AnimalGuess | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [working, setWorking] = useState(false);
  const [taught, setTaught] = useState('');

  const submit = async (event: FormEvent) => {
    event.preventDefault();
    if (working) return;
    if (!file) return setProblem(copy.interpret.needFile);
    setProblem(null);
    setGuess(null);
    setWorking(true);
    try {
      const sent = await toPayload(file);
      setPayload(sent);
      const result = await interpretRecording(hub, sent);
      setGuess(result.guess);
      setTaught(result.guess.context);
    } catch (error) {
      setProblem(problemText(error));
    } finally {
      setWorking(false);
    }
  };

  const [teaching, setTeaching] = useState(false);
  const teach = async () => {
    if (!payload || !taught.trim()) return;
    setTeaching(true);
    try {
      await addRecording(hub, taught.trim(), payload);
      toast.show({ text: copy.add.added(1) });
      setGuess(null);
      setFile(null);
      setPayload(null);
      onTaught();
    } catch (error) {
      setProblem(problemText(error));
    } finally {
      setTeaching(false);
    }
  };

  const level = guess ? levelOf(guess.level) : null;
  return (
    <form className="animal-card" aria-labelledby="animal-interpret-title" onSubmit={(event) => void submit(event)}>
      <h2 className="t-section-header" id="animal-interpret-title">
        {copy.interpret.title}
      </h2>
      <p className="t-footnote t-secondary">{copy.interpret.hint}</p>
      {!training.trained ? (
        <p className="t-footnote t-secondary" data-testid="interpret-locked">
          {copy.interpret.locked}
        </p>
      ) : (
        <>
          <FilePicker id="animal-interpret-file" label={copy.interpret.file} files={file ? [file] : []} onPick={(picked) => setFile(picked[0] ?? null)} />
          <div className="animal-card__actions">
            <PendingButton type="submit" className="button--primary" pending={working} expecting="seconds">
              {working ? copy.interpret.working : copy.interpret.submit}
            </PendingButton>
          </div>
        </>
      )}
      {problem ? (
        <p className="t-footnote animal-problem" role="alert">
          {problem}
        </p>
      ) : null}
      {guess && level ? (
        <div className={`animal-guess animal-guess--${level}`} data-testid="guess" role="status">
          <p className="t-headline">{copy.interpret.guess(guess.context)}</p>
          <p className="t-footnote">
            <span className="animal-guess__level">{copy.interpret.level[level]}</span>
            <span className="t-secondary"> · {copy.interpret.confidence(number(Math.round(guess.confidence * 100)))}</span>
          </p>
          {!guess.familiar ? <p className="t-footnote animal-problem">{copy.interpret.unfamiliar}</p> : null}
          {guess.ranking.length > 1 ? (
            <ul className="animal-ranking" aria-label={copy.interpret.ranking}>
              {guess.ranking.slice(1).map((item) => (
                <li key={item.context} className="t-footnote t-secondary">
                  {item.context} · {copy.interpret.probability(number(Math.round(item.probability * 100)))}
                </li>
              ))}
            </ul>
          ) : null}
          <div className="animal-teach">
            <label className="t-footnote t-secondary" htmlFor="animal-teach-context">
              {copy.interpret.teach}
            </label>
            <p className="t-caption t-secondary">{copy.interpret.teachHint}</p>
            <div className="animal-name__row">
              <input id="animal-teach-context" className="input" value={taught} maxLength={40} onChange={(event) => setTaught(event.target.value)} />
              <PendingButton onClick={() => void teach()} pending={teaching} expecting="seconds" disabled={!teaching && !taught.trim()}>
                {copy.interpret.teachSubmit}
              </PendingButton>
            </div>
          </div>
        </div>
      ) : null}
    </form>
  );
}

function Recordings({ recordings, onChanged }: { recordings: AnimalRecording[]; onChanged: () => void }) {
  const toast = useToast();
  const [doomed, setDoomed] = useState<AnimalRecording | null>(null);
  const [playing, setPlaying] = useState<string | null>(null);
  const audio = useRef<HTMLAudioElement | null>(null);

  const stop = () => {
    audio.current?.pause();
    if (audio.current?.src) URL.revokeObjectURL(audio.current.src);
    audio.current = null;
    setPlaying(null);
  };
  useEffect(() => stop, []);

  const play = async (recording: AnimalRecording) => {
    stop();
    try {
      const blob = await hub.blob(recordingAudioPath(recording.id));
      const element = new Audio(URL.createObjectURL(blob));
      element.onended = stop;
      audio.current = element;
      setPlaying(recording.id);
      await element.play();
    } catch {
      stop();
      toast.show({ text: copy.recordings.playFailed });
    }
  };

  const [removingId, setRemovingId] = useState<string | null>(null);
  const remove = async (recording: AnimalRecording) => {
    setRemovingId(recording.id);
    try {
      await deleteRecording(hub, recording.id);
      toast.show({ text: copy.recordings.deleted });
      onChanged();
    } catch (error) {
      toast.show({ text: problemText(error) });
    } finally {
      setRemovingId(null);
    }
  };

  return (
    <section className="animal-recordings" aria-labelledby="animal-recordings-title">
      <h2 className="t-section-header" id="animal-recordings-title">
        {copy.recordings.title}
      </h2>
      {recordings.length === 0 ? (
        <EmptyState>{copy.recordings.empty}</EmptyState>
      ) : (
        <ul className="animal-recordings__list">
          {recordings.map((recording) => (
            <RecordingRow
              key={recording.id}
              recording={recording}
              playing={playing === recording.id}
              removing={removingId === recording.id}
              onPlay={() => void play(recording)}
              onStop={stop}
              onDelete={() => setDoomed(recording)}
              onChanged={onChanged}
            />
          ))}
        </ul>
      )}
      {doomed ? (
        <ConfirmDialog
          title={copy.recordings.deleteTitle}
          message={copy.recordings.deleteMessage}
          confirm={copy.recordings.delete}
          cancel={commonCopy.cancel}
          onCancel={() => setDoomed(null)}
          onConfirm={() => {
            const recording = doomed;
            setDoomed(null);
            void remove(recording);
          }}
        />
      ) : null}
    </section>
  );
}

function RecordingRow({
  recording,
  playing,
  removing,
  onPlay,
  onStop,
  onDelete,
  onChanged,
}: {
  recording: AnimalRecording;
  playing: boolean;
  removing: boolean;
  onPlay: () => void;
  onStop: () => void;
  onDelete: () => void;
  onChanged: () => void;
}) {
  const toast = useToast();
  const [editing, setEditing] = useState(false);
  const [context, setContext] = useState(recording.context);
  const [problem, setProblem] = useState<string | null>(null);

  const [saving, setSaving] = useState(false);
  const save = async (event: FormEvent) => {
    event.preventDefault();
    if (saving) return;
    setSaving(true);
    try {
      await relabelRecording(hub, recording.id, context.trim());
      setEditing(false);
      setProblem(null);
      toast.show({ text: copy.recordings.relabeled });
      onChanged();
    } catch (error) {
      setProblem(problemText(error));
    } finally {
      setSaving(false);
    }
  };

  const name = recording.name ?? copy.recordings.unnamed;
  return (
    <li className="animal-recording" data-testid={`recording-${recording.id}`}>
      <div className="animal-recording__body">
        {editing ? (
          <form className="animal-name__row" onSubmit={(event) => void save(event)}>
            <input className="input" aria-label={copy.recordings.relabel} value={context} maxLength={40} onChange={(event) => setContext(event.target.value)} autoFocus />
            <PendingButton type="submit" pending={saving} disabled={!saving && !context.trim()}>
              {copy.recordings.relabelSave}
            </PendingButton>
            <button type="button" className="button button--plain" onClick={() => setEditing(false)}>
              {commonCopy.cancel}
            </button>
          </form>
        ) : (
          <p className="t-headline animal-recording__context">{recording.context}</p>
        )}
        <p className="t-footnote t-secondary">
          {name} · {copy.recordings.seconds(number(recording.seconds, 1))} · {shortDate(new Date(recording.added_at))}
        </p>
        {problem ? (
          <p className="t-footnote animal-problem" role="alert">
            {problem}
          </p>
        ) : null}
      </div>
      <div className="animal-recording__actions">
        <button type="button" className="button button--icon" aria-label={`${playing ? copy.recordings.stop : copy.recordings.play} ${name}`} title={playing ? copy.recordings.stop : copy.recordings.play} onClick={playing ? onStop : onPlay}>
          <Icon name={playing ? 'pause' : 'play'} size={16} />
        </button>
        <button type="button" className="button button--icon" aria-label={`${copy.recordings.relabel} ${name}`} title={copy.recordings.relabel} onClick={() => setEditing(true)}>
          <Icon name="pencil" size={16} />
        </button>
        <PendingButton className="button--icon" aria-label={`${copy.recordings.delete} ${name}`} title={copy.recordings.delete} pending={removing} onClick={onDelete}>
          <Icon name="trash" size={16} />
        </PendingButton>
      </div>
    </li>
  );
}
