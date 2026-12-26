/**
 * « Notes de tes sessions de code » (docs/hub-api.md §14.8): where the server's own notes from
 * the coding sessions stand, who writes them for each computer, and what to do when the
 * sessions do not reach the server. Nothing on a server older than the route.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useRef } from 'react';
import { Link } from 'react-router';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import {
  chooseSessionNotes,
  runSessionNotes,
  sessionNotesKey,
  sessionNotesQuery,
  type NotesChange,
  type NotesChoice,
  type NotesComputer,
  type SessionNotes,
} from '../../api/kb';
import { paths } from '../../app/links';
import { offers } from '../../shared/assistant';
import { useToast } from '../../shared/toast';
import { AssistantProblem, NumberRow, SwitchRow } from '../settings/AssistantParts';
import { DOCS } from '../settings/featureList';
import { longDay } from './model';
import { sessionNotesCopy as copy } from './sessionNotesCopy';

const KIT = 'https://github.com/robinalexandre/claude-code-kit/tree/main/skills/kb#readme';
const REACH = `${DOCS}knowledge/#when-the-sessions-stay-on-the-computer`;

export function SessionNotesPanel() {
  const query = useQuery({ ...sessionNotesQuery(hub), enabled: offers('session_notes') });
  const client = useQueryClient();
  const toast = useToast();
  const title = useId();
  const choose = useMutation({
    mutationFn: (change: NotesChange) => chooseSessionNotes(hub, change),
    onSuccess: (after) => client.setQueryData(sessionNotesKey, after),
    onError: () => toast.show({ text: copy.saveFailed }),
  });
  const notes = query.data;
  const running = notes?.running === true;
  const wasRunning = useRef(false);
  const failed = Boolean(notes?.error);
  useEffect(() => {
    if (wasRunning.current && !running && !failed) toast.show({ text: copy.finished });
    wasRunning.current = running;
  }, [running, failed, toast]);
  if (!notes) return null;
  return (
    <section className="kpanel__section" aria-labelledby={title}>
      <h2 className="kpanel__title t-section-header" id={title}>
        {copy.title}
      </h2>
      <State notes={notes} />
      {notes.state === 'on' ? (
        <>
          {notes.computers.length > 0 ? <h3 className="kfilters__legend">{copy.computers}</h3> : null}
          {notes.computers.map((computer) => (
            <ComputerRow key={computer.machine} computer={computer} onChoose={(choice) => choose.mutate({ computers: { [computer.machine]: choice } })} />
          ))}
          <SwitchRow label={copy.professional} checked={notes.professional.include} onChange={(professional) => choose.mutate({ professional })} />
          <p className="kpanel__note t-caption">
            {notes.professional.include ? copy.professionalOn : copy.professionalHint(notes.professional.left_out)}
          </p>
          {notes.limits ? <Limits limits={notes.limits} onChange={(limits) => choose.mutate({ limits })} /> : null}
          {notes.running === undefined ? null : <RunNow running={running} />}
        </>
      ) : null}
    </section>
  );
}

function Limits({
  limits,
  onChange,
}: {
  limits: NonNullable<SessionNotes['limits']>;
  onChange: (limits: NonNullable<NotesChange['limits']>) => void;
}) {
  const time = useId();
  const { at, calls, days_back: days } = limits;
  const changed = [at, calls, days].some((limit) => limit !== undefined && limit.value !== limit.default);
  return (
    <>
      <h3 className="kfilters__legend">{copy.limits}</h3>
      {at ? (
        <div className="form-row">
          <label htmlFor={time}>{copy.hour}</label>
          {/* Saved once left: each key typed changes the value. */}
          <input
            key={at.value}
            id={time}
            type="time"
            className="assistant__select"
            defaultValue={at.value}
            onBlur={(event) => {
              const chosen = event.target.value;
              if (!chosen) event.target.value = at.value;
              else if (chosen !== at.value) onChange({ at: chosen });
            }}
          />
        </div>
      ) : null}
      {days ? (
        <NumberRow label={copy.daysBack} value={days.value} min={days.min} max={days.max} format={copy.days} onChange={(n) => onChange({ days_back: n })} />
      ) : null}
      {calls ? (
        <>
          <NumberRow label={copy.calls} value={calls.value} min={calls.min} max={calls.max} format={String} onChange={(n) => onChange({ calls: n })} />
          <p className="kpanel__note t-caption">{copy.callsHint}</p>
        </>
      ) : null}
      {changed ? (
        <button type="button" className="button button--plain" onClick={() => onChange({ at: null, calls: null, days_back: null })}>
          {copy.reset}
        </button>
      ) : null}
    </>
  );
}

function RunNow({ running }: { running: boolean }) {
  const client = useQueryClient();
  const toast = useToast();
  const run = useMutation({
    mutationFn: () => runSessionNotes(hub),
    onSuccess: (after) => client.setQueryData(sessionNotesKey, after),
    onError: (error) => {
      if (!isHubError(error) || error.body?.code !== 'already_running') toast.show({ text: copy.runFailed });
      void client.invalidateQueries({ queryKey: sessionNotesKey });
    },
  });
  return (
    <>
      <button type="button" className="button" disabled={running || run.isPending} onClick={() => run.mutate()}>
        {running ? copy.running : copy.runNow}
      </button>
      <p className="kpanel__note t-caption" role="status">
        {running ? copy.runningHint : copy.runHint}
      </p>
    </>
  );
}

function State({ notes }: { notes: SessionNotes }) {
  if (notes.state === 'off') {
    return (
      <p className="kpanel__note">
        {copy.off} <Link to={paths.features()}>{copy.turnOn}</Link>
      </p>
    );
  }
  if (notes.state !== 'on') {
    return (
      <>
        <p className="kpanel__note">{notes.state === 'no_sessions' ? copy.noSessions : copy.notReady}</p>
        <p className="kpanel__note">
          <a href={KIT} target="_blank" rel="noreferrer">
            {copy.howLocal}
          </a>
          {' · '}
          <a href={REACH} target="_blank" rel="noreferrer">
            {copy.howReach}
          </a>
        </p>
      </>
    );
  }
  const day = longDay(notes.last_day);
  const sum = (key: 'created' | 'completed') => notes.days.reduce((total, one) => total + one[key], 0);
  return (
    <>
      <p className="kpanel__note">{copy.on(notes.at)}</p>
      <p className="kpanel__note t-caption">
        {day ? copy.lastDay(day) : copy.notYet}
        {notes.days.length > 0 ? ` · ${copy.written(sum('created'), sum('completed'))}` : ''}
      </p>
      {notes.error ? <AssistantProblem text={copy.failed(notes.error)} /> : null}
    </>
  );
}

function ComputerRow({ computer, onChoose }: { computer: NotesComputer; onChoose: (choice: NotesChoice) => void }) {
  const id = useId();
  return (
    <div className="form-row">
      <label htmlFor={id}>{computer.machine}</label>
      <select id={id} value={computer.choice} onChange={(event) => onChoose(event.target.value as NotesChoice)}>
        <option value="auto">{computer.choice === 'auto' ? copy.auto(copy.writer[computer.writer]) : copy.auto('…')}</option>
        <option value="server">{copy.server}</option>
        <option value="computer">{copy.computer}</option>
      </select>
    </div>
  );
}
