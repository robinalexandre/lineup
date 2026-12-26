/**
 * « Notes de tes sessions de code » (docs/hub-api.md §14.8): where the server's own notes from
 * the coding sessions stand, who writes them for each computer, and what to do when the
 * sessions do not reach the server. Nothing on a server older than the route.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useId } from 'react';
import { Link } from 'react-router';
import { hub } from '../../api/hub';
import { chooseSessionNotes, sessionNotesKey, sessionNotesQuery, type NotesChoice, type NotesComputer, type SessionNotes } from '../../api/kb';
import { paths } from '../../app/links';
import { offers } from '../../shared/assistant';
import { useToast } from '../../shared/toast';
import { AssistantProblem, SwitchRow } from '../settings/AssistantParts';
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
    mutationFn: (change: { computers?: Record<string, NotesChoice>; professional?: boolean }) => chooseSessionNotes(hub, change),
    onSuccess: (after) => client.setQueryData(sessionNotesKey, after),
    onError: () => toast.show({ text: copy.saveFailed }),
  });
  const notes = query.data;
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
          {notes.professional.include || notes.professional.left_out > 0 ? (
            <>
              <SwitchRow label={copy.professional} checked={notes.professional.include} onChange={(professional) => choose.mutate({ professional })} />
              <p className="kpanel__note t-caption">{copy.professionalHint(notes.professional.left_out)}</p>
            </>
          ) : null}
        </>
      ) : null}
    </section>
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
