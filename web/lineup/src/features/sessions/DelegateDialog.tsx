/**
 * « Confier à Claude » for a session (DESIGN §6.3, the native `DelegateSheet`): the computer
 * and the scope, the server's proposed text (`POST /handoffs/draft`, mode `continue`),
 * editable, then « Créer le handoff » (`POST /handoffs`) or « Copier le prompt ». The note is
 * unsigned and never runs by itself.
 */

import { useMutation, useQuery } from '@tanstack/react-query';
import { useEffect, useRef, useState, type KeyboardEvent } from 'react';
import { useNavigate } from 'react-router';
import { createHandoff, draftHandoff, type HandoffScope } from '../../api/handoffDraft';
import { newIdempotencyKey } from '../../api/client';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import type { SessionSummary } from '../../api/overview';
import { paths } from '../../app/links';
import { SkeletonRow } from '../../design/components';
import { lists } from '../../shared/assistant';
import { commonCopy, errorMessage } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { startCopy } from '../handoffs/startCopy';
import { computerName, useHandoffComputers } from '../handoffs/useHandoffComputers';
import { sessionsCopy } from './copy';
import { Glyph } from './Glyph';
import { copyText } from './queries';

interface Form {
  title: string;
  goal: string;
  where: string;
  next: string;
}

export function DelegateDialog({
  sessionId,
  session,
  onClose,
}: {
  sessionId: string;
  session: SessionSummary | undefined;
  onClose: () => void;
}) {
  const copy = sessionsCopy.delegate;
  const toast = useToast();
  const navigate = useNavigate();
  const { computers } = useHandoffComputers();
  const [picked, setComputer] = useState('');
  const computer = [picked, session?.machine].find((machine) => machine && computers.includes(machine)) ?? computers[computers.length - 1]!;
  const [scope, setScope] = useState<HandoffScope>('read');
  const [form, setForm] = useState<Form | null>(null);
  /** Text the person changed stays when the computer or the scope changes. */
  const [edited, setEdited] = useState(false);
  const edit = (name: keyof Form, value: string) => {
    setEdited(true);
    setForm((current) => (current ? { ...current, [name]: value } : current));
  };
  const rechoose = () => {
    if (!edited) setForm(null);
  };
  const [key] = useState(newIdempotencyKey);
  const dialog = useRef<HTMLDivElement>(null);

  const draft = useQuery({
    queryKey: ['handoffs', 'draft', 'session', sessionId, computer, scope],
    queryFn: () => draftHandoff(hub, { about: { kind: 'session', id: sessionId }, mode: 'continue', for: computer, scope }),
    staleTime: 60_000,
    retry: false,
  });

  useEffect(() => {
    if (draft.data && form === null) {
      setForm({ title: draft.data.title, goal: draft.data.goal, where: draft.data.where_it_stands, next: draft.data.next_steps });
    }
  }, [draft.data, form]);

  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null;
    dialog.current?.querySelector<HTMLElement>('button, input, textarea')?.focus();
    return () => previous?.focus?.();
  }, []);

  const create = useMutation({
    mutationFn: (values: Form) =>
      createHandoff(
        hub,
        {
          title: values.title.trim(),
          repo: draft.data?.repo ?? null,
          branch: draft.data?.branch ?? null,
          goal: values.goal.trim(),
          where_it_stands: values.where.trim(),
          next_steps: values.next.trim(),
          for: computer,
          scope,
        },
        key,
      ),
    onSuccess: ({ handoff }) => {
      toast.show({
        text: copy.created,
        ...(lists('handoff_sessions') ? { action: { label: startCopy.action, onClick: () => void navigate(paths.handoff(handoff.id)) } } : {}),
      });
      onClose();
    },
  });

  const canCreate = form !== null && form.title.trim() !== '' && form.goal.trim() !== '' && form.next.trim() !== '' && !create.isPending;
  const field = create.error && isHubError(create.error, 'invalid') ? create.error.field : undefined;

  const onKey = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key === 'Escape') {
      event.preventDefault();
      onClose();
    } else if (event.key === 'Tab') {
      const focusable = dialog.current?.querySelectorAll<HTMLElement>('button:not(:disabled), input, textarea, select');
      if (!focusable || focusable.length === 0) return;
      const first = focusable[0]!;
      const last = focusable[focusable.length - 1]!;
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    }
  };

  const textField = (name: keyof Form, label: string, apiField: string, rows: number) => (
    <label className="field">
      <span className="field__label">{label}</span>
      {rows === 1 ? (
        <input
          className="field__input"
          value={form?.[name] ?? ''}
          onChange={(event) => edit(name, event.target.value)}
          aria-invalid={field === apiField || undefined}
        />
      ) : (
        <textarea
          className="field__input field__input--area"
          rows={rows}
          value={form?.[name] ?? ''}
          onChange={(event) => edit(name, event.target.value)}
          aria-invalid={field === apiField || undefined}
        />
      )}
      {field === apiField && create.error && isHubError(create.error) ? <span className="field__error">{create.error.detail}</span> : null}
    </label>
  );

  const choice = <T extends string>(label: string, value: T, options: [T, string][], onChange: (value: T) => void) => (
    <div className="field">
      <span className="field__label">{label}</span>
      <div className="segmented" role="radiogroup" aria-label={label}>
        {options.map(([option, name]) => (
          <button
            key={option}
            type="button"
            role="radio"
            aria-checked={option === value}
            className={`segmented__item${option === value ? ' is-checked' : ''}`}
            onClick={() => onChange(option)}
          >
            {name}
          </button>
        ))}
      </div>
    </div>
  );

  return (
    <div className="dialog-backdrop delegate-backdrop" onMouseDown={onClose}>
      <div
        className="dialog delegate-dialog"
        role="dialog"
        aria-modal="true"
        aria-labelledby="delegate-title"
        ref={dialog}
        onKeyDown={onKey}
        onMouseDown={(event) => event.stopPropagation()}
      >
        <div className="dialog__head">
          <h2 className="t-title3" id="delegate-title">
            <Glyph name="sparkle" size={16} />
            {copy.title}
          </h2>
          <button type="button" className="button button--icon" onClick={onClose} aria-label={commonCopy.cancel}>
            <Glyph name="close" size={14} />
          </button>
        </div>
        <div className="dialog__body">
          <div className="dialog__choices">
            <div className="field">
              <span className="field__label">{copy.mode}</span>
              <span className="t-body">{copy.modeContinue}</span>
            </div>
            {choice(copy.computer, computer, computers.map((machine) => [machine, computerName(machine)]), (value) => {
              setComputer(value);
              rechoose();
            })}
            {choice(copy.scope, scope, [
              ['read', copy.scopeRead],
              ['edit', copy.scopeEdit],
              ['push', copy.scopePush],
            ], (value) => {
              setScope(value);
              rechoose();
            })}
          </div>
          {draft.isError ? (
            <div className="empty-state">
              <p>{copy.failed}</p>
              <p className="t-subheadline">{isHubError(draft.error) ? errorMessage(draft.error) : commonCopy.error.unknown}</p>
              <button type="button" className="button button--plain" onClick={() => void draft.refetch()}>
                {commonCopy.retry}
              </button>
            </div>
          ) : !form ? (
            <div aria-busy="true">
              <p className="t-subheadline">{copy.preparing}</p>
              <ul>
                {Array.from({ length: 4 }, (_, index) => (
                  <SkeletonRow key={index} seed={index + 2} />
                ))}
              </ul>
            </div>
          ) : (
            <div className="dialog__fields">
              {textField('title', copy.fieldTitle, 'title', 1)}
              {textField('goal', copy.fieldGoal, 'goal', 3)}
              {textField('where', copy.fieldWhere, 'where_it_stands', 6)}
              {textField('next', copy.fieldNext, 'next_steps', 5)}
            </div>
          )}
          <p className="t-footnote t-secondary">{copy.footnote}</p>
          {create.error && !field ? (
            <p className="field__error" role="alert">
              {isHubError(create.error) ? errorMessage(create.error) : commonCopy.error.unknown}
            </p>
          ) : null}
        </div>
        <div className="dialog__foot">
          <button
            type="button"
            className="button"
            disabled={!draft.data}
            onClick={async () => {
              if (!draft.data) return;
              const ok = await copyText(draft.data.prompt);
              toast.show({ text: ok ? copy.promptCopied : sessionsCopy.action.copyFailed });
            }}
          >
            <Glyph name="copy" size={14} />
            {copy.copyPrompt}
          </button>
          <span className="dialog__spacer" />
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <button type="button" className="button button--primary" disabled={!canCreate} onClick={() => form && create.mutate(form)}>
            {create.isPending ? copy.creating : copy.create}
          </button>
        </div>
      </div>
    </div>
  );
}
