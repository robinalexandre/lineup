/**
 * A tool that signs in through its browser page (docs/hub-api.md §39.3): the user opens the
 * sign-in, gives the tool this server's address, then types the code its page shows and picks the
 * rights. Below, the notes tools saved (§39.4), each one deletable.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState, type FormEvent } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import {
  answerSignIn,
  closeSignIn,
  deleteToolNote,
  openSignIn,
  readSignInCode,
  toolNotesKey,
  toolNotesQuery,
  type ConnectedTools,
  type SignInAsk,
  type ToolNote,
  type ToolScope,
} from '../../api/mcp';
import { ConfirmDialog, FieldProblem } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { clock, parseInstant, shortDate } from '../../shared/format';
import { useToast } from '../../shared/toast';
import { trusted } from '../sessions/remote/queries';
import { AssistantProblem, FormSection } from '../settings/AssistantParts';
import { toolsCopy } from './copy';
import { Rights, problemText } from './Rights';
import { signInCopy as copy } from './signInCopy';

function signInProblem(error: unknown): string {
  if (isHubError(error) && error.body?.field === 'code') return copy.wrongCode;
  return problemText(error);
}

export function SignInTool({ tools, onAdded }: { tools: ConnectedTools; onAdded: () => void }) {
  const toast = useToast();
  const [ask, setAsk] = useState<{ code: string; from: SignInAsk } | null>(null);
  const [problem, setProblem] = useState('');
  const open = useMutation({
    mutationFn: () => trusted(() => openSignIn(hub)),
    onError: (error) => setProblem(problemText(error)),
  });
  const over = (text: string) => {
    toast.show({ text });
    setAsk(null);
    open.reset();
    onAdded();
  };
  const wrongCode = () => {
    toast.show({ text: copy.wrongCode });
    setAsk(null);
  };
  return (
    <section className="settings__group" aria-label={copy.title}>
      <h2 className="t-section-header">{copy.title}</h2>
      <p className="t-secondary">{copy.intro}</p>
      {problem && !open.data ? <AssistantProblem text={problem} /> : null}
      {!open.data ? (
        <PendingButton
          pending={open.isPending}
          expecting="seconds"
          onClick={() => {
            setProblem('');
            open.mutate();
          }}
        >
          {open.isPending ? copy.opening : copy.open}
        </PendingButton>
      ) : ask ? (
        <AnswerForm tools={tools} code={ask.code} from={ask.from} onOver={over} onWrong={wrongCode} />
      ) : (
        <CodeForm
          endpoint={open.data.endpoint}
          openUntil={open.data.open_until}
          onRead={(code, from) => setAsk({ code, from })}
          onCancel={() => {
            open.reset();
            closeSignIn(hub).catch(() => undefined);
          }}
        />
      )}
    </section>
  );
}

function CodeForm({
  endpoint,
  openUntil,
  onRead,
  onCancel,
}: {
  endpoint: string;
  openUntil: string | null;
  onRead: (code: string, from: SignInAsk) => void;
  onCancel: () => void;
}) {
  const id = useId();
  const toast = useToast();
  const [code, setCode] = useState('');
  const [problem, setProblem] = useState('');
  const look = useMutation({
    mutationFn: () => trusted(() => readSignInCode(hub, code)),
    onSuccess: (from) => onRead(code, from),
    onError: (error) => setProblem(signInProblem(error)),
  });
  const until = parseInstant(openUntil);
  const copyAddress = async () => {
    try {
      await navigator.clipboard.writeText(endpoint);
      toast.show({ text: copy.copied });
    } catch {
      toast.show({ text: copy.copyFailed });
    }
  };
  const submit = (event: FormEvent) => {
    event.preventDefault();
    if (look.isPending || !code.trim()) return;
    setProblem('');
    look.mutate();
  };
  return (
    <form className="tool-form" onSubmit={submit}>
      <div className="settings__card">
        <p className="t-subheadline t-secondary">{copy.address}</p>
        <code className="tool-secret__text">{endpoint}</code>
        <p className="field__help">{copy.addressHelp}</p>
        <div className="assistant-row__actions">
          <button type="button" className="button" onClick={() => void copyAddress()}>
            {copy.copy}
          </button>
        </div>
      </div>
      <FormSection footer={copy.codeHelp}>
        <div className="form-row">
          <label htmlFor={`${id}-code`}>{copy.code}</label>
          <input
            id={`${id}-code`}
            value={code}
            maxLength={20}
            autoComplete="off"
            autoCapitalize="characters"
            spellCheck={false}
            onChange={(event) => setCode(event.target.value)}
          />
        </div>
      </FormSection>
      {until ? <p className="t-footnote t-secondary">{copy.until(clock(until))}</p> : null}
      <FieldProblem text={problem} />
      <div className="assistant-row__actions">
        <button type="button" className="button" onClick={onCancel}>
          {copy.cancel}
        </button>
        <PendingButton type="submit" className="button--primary" pending={look.isPending} expecting="seconds" disabled={!code.trim()}>
          {look.isPending ? copy.checking : copy.next}
        </PendingButton>
      </div>
    </form>
  );
}

function AnswerForm({
  tools,
  code,
  from,
  onOver,
  onWrong,
}: {
  tools: ConnectedTools;
  code: string;
  from: SignInAsk;
  onOver: (text: string) => void;
  onWrong: () => void;
}) {
  const client = from.client || copy.unnamed;
  const [name, setName] = useState(from.client || from.redirect_host);
  const [scopes, setScopes] = useState<Set<ToolScope>>(new Set());
  const [days, setDays] = useState(tools.days.default);
  const [problem, setProblem] = useState('');
  const answer = useMutation({
    mutationFn: (decision: 'allow' | 'deny') =>
      trusted(() =>
        answerSignIn(
          hub,
          decision === 'allow'
            ? { code, decision, name: name.trim(), scopes: [...scopes], expires_in_days: days }
            : { code, decision },
        ),
      ),
    onSuccess: ({ state }) => onOver(state === 'denied' ? copy.denied : copy.allowed),
    onError: (error) => {
      setProblem(signInProblem(error));
      // Too late for this code: back to the field, with a new one.
      if (isHubError(error) && error.body?.field === 'code') onWrong();
    },
  });
  const submit = (event: FormEvent) => {
    event.preventDefault();
    if (answer.isPending) return;
    if (!name.trim() || scopes.size === 0) {
      setProblem(toolsCopy.add.missing);
      return;
    }
    setProblem('');
    answer.mutate('allow');
  };
  return (
    <form className="tool-form" onSubmit={submit} aria-label={copy.asks(client)}>
      <div className="settings__card">
        <h3 className="t-headline">{copy.asks(client)}</h3>
        <p className="t-subheadline t-secondary">{from.local ? copy.local : copy.back(from.redirect_host)}</p>
      </div>
      <Rights tools={tools} name={name} onName={setName} scopes={scopes} onScopes={setScopes} days={days} onDays={setDays} />
      <FieldProblem text={problem} />
      <div className="assistant-row__actions">
        <PendingButton
          pending={answer.isPending && answer.variables === 'deny'}
          expecting="seconds"
          disabled={answer.isPending && answer.variables !== 'deny'}
          onClick={() => answer.mutate('deny')}
        >
          {copy.deny}
        </PendingButton>
        <PendingButton
          type="submit"
          className="button--primary"
          pending={answer.isPending && answer.variables === 'allow'}
          expecting="seconds"
          disabled={answer.isPending && answer.variables !== 'allow'}
        >
          {answer.isPending && answer.variables === 'allow' ? copy.allowing : copy.allow}
        </PendingButton>
      </div>
    </form>
  );
}

/** Nothing while no tool saved a note. */
export function ToolNotes() {
  const notes = useQuery(toolNotesQuery(hub));
  if (notes.isError) return <AssistantProblem text={problemText(notes.error)} onRetry={() => void notes.refetch()} />;
  if (!notes.data?.notes.length) return null;
  return (
    <section className="settings__group" aria-label={copy.notes.title}>
      <h2 className="t-section-header">{copy.notes.title}</h2>
      <p className="t-secondary">{copy.notes.help}</p>
      {notes.data.notes.map((note) => (
        <NoteRow key={note.id} note={note} />
      ))}
    </section>
  );
}

function NoteRow({ note }: { note: ToolNote }) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const [asking, setAsking] = useState(false);
  const [problem, setProblem] = useState('');
  const remove = useMutation({
    mutationFn: () => deleteToolNote(hub, note.id),
    onSuccess: () => {
      toast.show({ text: copy.notes.deleted });
      void queryClient.invalidateQueries({ queryKey: toolNotesKey });
    },
    onError: (error) => setProblem(problemText(error)),
  });
  const at = parseInstant(note.at);
  return (
    <div className="settings__card" data-testid={`tool-note-${note.id}`}>
      <h3 className="t-headline">{note.title}</h3>
      <p className="t-subheadline t-secondary">{at ? copy.notes.by(note.tool, shortDate(at)) : note.tool}</p>
      {problem ? <AssistantProblem text={problem} /> : null}
      <div className="assistant-row__actions">
        <PendingButton
          className="button--plain assistant-row__destructive"
          aria-label={copy.notes.deleteNamed(note.title)}
          pending={remove.isPending}
          onClick={() => setAsking(true)}
        >
          {copy.notes.delete}
        </PendingButton>
      </div>
      {asking ? (
        <ConfirmDialog
          title={copy.notes.deleteTitle(note.title)}
          message={copy.notes.deleteMessage}
          confirm={copy.notes.delete}
          cancel={copy.cancel}
          onConfirm={() => {
            setAsking(false);
            remove.mutate();
          }}
          onCancel={() => setAsking(false)}
        />
      ) : null}
    </div>
  );
}
