/**
 * "Confier à Claude" (DESIGN §6.3, the native `DelegateSheet`): the mode, the computer and the
 * scope; the server's proposed text (`POST /handoffs/draft`), editable; "Créer le handoff"
 * (`POST /handoffs`), "Créer et envoyer à <assistant>" for a GitHub repo (the note, then
 * `POST /handoffs/{id}/assistant`) and "Copier le prompt". The note is unsigned and never runs by
 * itself.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useRef, useState } from 'react';
import { useNavigate } from 'react-router';
import { newIdempotencyKey } from '../../api/client';
import {
  createHandoff,
  draftHandoff,
  sendHandoffToAssistant,
  type DraftKind,
  type DraftMode,
  type DraftRequest,
  type HandoffDraft,
  type HandoffScope,
} from '../../api/delegate';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import type { Space } from '../../api/types';
import { paths } from '../../app/links';
import { EmptyState, SkeletonRow } from '../../design/components';
import { PendingButton } from '../../design/PendingButton';
import { lists } from '../../shared/assistant';
import { commonCopy, errorMessage } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { startCopy } from '../handoffs/startCopy';
import { computerName, useHandoffComputers } from '../handoffs/useHandoffComputers';
import { ConfirmDialog, Modal } from './components';
import { devCopy } from './copy';
import { copyText, failureMessage } from './useDev';

interface Choices {
  mode: DraftMode;
  computer: string;
  scope: HandoffScope;
}

interface Form {
  title: string;
  goal: string;
  where: string;
  next: string;
}

const MODES: Record<DraftKind, DraftMode[]> = {
  pr: ['fix', 'review', 'diagnose'],
  build: ['diagnose', 'fix'],
  review: ['review'],
  reminder: ['continue'],
  session: ['continue'],
};

/** A posted review goes with the review mode only; leaving it goes back to `read`. */
export function scopesFor(mode: DraftMode): HandoffScope[] {
  return mode === 'review' ? ['read', 'review', 'edit', 'push'] : ['read', 'edit', 'push'];
}

type Phase = { kind: 'loading' } | { kind: 'ready'; draft: HandoffDraft } | { kind: 'failed'; error: unknown };

function Segmented<T extends string>({
  label,
  value,
  options,
  onChange,
}: {
  label: string;
  value: T;
  options: { value: T; label: string }[];
  onChange: (value: T) => void;
}) {
  const id = useId();
  return (
    <div className="dev-choice">
      <span className="dev-choice__label" id={id}>
        {label}
      </span>
      <div className="segmented" role="radiogroup" aria-labelledby={id}>
        {options.map((option) => (
          <button
            key={option.value}
            type="button"
            role="radio"
            aria-checked={option.value === value}
            className={`segmented__item${option.value === value ? ' is-checked' : ''}`}
            onClick={() => onChange(option.value)}
          >
            {option.label}
          </button>
        ))}
      </div>
    </div>
  );
}

function assistantFailure(error: unknown): string | null {
  if (!isHubError(error)) return null;
  switch (error.code) {
    case 'needs_repo':
      return devCopy.assistant.needsRepo;
    case 'jobs_off':
      return devCopy.assistant.jobsOff;
    case 'too_long':
      return devCopy.assistant.tooLong;
    default:
      return null;
  }
}

export function DelegateSheet({
  about,
  initialMode,
  space,
  onClose,
}: {
  about: { kind: DraftKind; id: string };
  initialMode: DraftMode;
  space?: Space | undefined;
  onClose: () => void;
}) {
  const toast = useToast();
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const offered = useHandoffComputers();
  const modes = MODES[about.kind];
  const [choices, setChoices] = useState<Choices>({
    mode: modes.includes(initialMode) ? initialMode : modes[0]!,
    computer: 'mac',
    scope: 'read',
  });
  const computer = offered.computers.includes(choices.computer) ? choices.computer : offered.computers[0]!;
  const [wantsRun, setWantsRun] = useState(true);
  const canRun = offered.runsByItself(computer);
  const runsByItself = wantsRun && canRun;
  const [phase, setPhase] = useState<Phase>({ kind: 'loading' });
  const [form, setForm] = useState<Form>({ title: '', goal: '', where: '', next: '' });
  const [edited, setEdited] = useState(false);
  const [pressed, setPressed] = useState<'create' | 'send' | null>(null);
  const creating = pressed !== null;
  const [fieldError, setFieldError] = useState<{ field: keyof Form; detail: string } | null>(null);
  const [askDiscard, setAskDiscard] = useState(false);
  const [pendingChoices, setPendingChoices] = useState<Choices | null>(null);
  const createKey = useRef(newIdempotencyKey());
  const [attempt, setAttempt] = useState(0);
  const ids = { title: useId(), goal: useId(), where: useId(), next: useId() };

  useEffect(() => {
    let live = true;
    setPhase({ kind: 'loading' });
    const request: DraftRequest = {
      about: { kind: about.kind, id: about.id },
      mode: choices.mode,
      for: computer,
      scope: choices.scope,
    };
    draftHandoff(hub, request).then(
      (draft) => {
        if (!live) return;
        setForm({ title: draft.title, goal: draft.goal, where: draft.where_it_stands, next: draft.next_steps });
        setEdited(false);
        setFieldError(null);
        setPhase({ kind: 'ready', draft });
      },
      (error: unknown) => {
        if (live) setPhase({ kind: 'failed', error });
      },
    );
    createKey.current = newIdempotencyKey();
    return () => {
      live = false;
    };
  }, [about.kind, about.id, choices.mode, choices.scope, computer, attempt]);

  const choose = (next: Partial<Choices>) => {
    const merged = { ...choices, ...next };
    if (edited) setPendingChoices(merged);
    else setChoices(merged);
  };

  const field = (key: keyof Form) => ({
    value: form[key],
    onChange: (event: { target: { value: string } }) => {
      setForm((old) => ({ ...old, [key]: event.target.value }));
      createKey.current = newIdempotencyKey();
      setEdited(true);
      setFieldError(null);
    },
    'aria-invalid': fieldError?.field === key ? true : undefined,
  });

  const canCreate =
    phase.kind === 'ready' && !creating && form.title.trim() !== '' && form.goal.trim() !== '' && form.next.trim() !== '';

  const prompt = (draft: HandoffDraft) =>
    edited ? [form.goal, form.where, form.next].filter((part) => part.trim() !== '').join('\n\n') : draft.prompt;

  const create = async (sendingToAssistant: boolean) => {
    if (phase.kind !== 'ready' || !canCreate) return;
    const draft = phase.draft;
    setPressed(sendingToAssistant ? 'send' : 'create');
    try {
      const { handoff } = await createHandoff(
        hub,
        {
          title: form.title.trim(),
          repo: draft.repo,
          branch: draft.branch,
          goal: form.goal,
          ...(form.where.trim() ? { where_it_stands: form.where } : {}),
          next_steps: form.next,
          for: computer,
          ...(space ? { space } : {}),
          scope: choices.scope,
          ...(draft.pr ? { pr: draft.pr } : {}),
          // A note sent to the assistant is its to run, never a computer's too.
          ...(runsByItself && !sendingToAssistant ? { run: 'now' as const } : {}),
        },
        createKey.current,
      );
      void queryClient.invalidateQueries({ queryKey: ['handoffs'] });
      void queryClient.invalidateQueries({ queryKey: ['overview'] });
      onClose();
      if (!sendingToAssistant) {
        const startable = !runsByItself && lists('handoff_sessions');
        toast.show({
          text: devCopy.toast.handoffCreated,
          ...(startable ? { action: { label: startCopy.action, onClick: () => void navigate(paths.handoff(handoff.id)) } } : {}),
        });
        return;
      }
      try {
        const sent = await sendHandoffToAssistant(hub, handoff.id, handoff.rev);
        toast.show({ text: sent.started ? devCopy.assistant.sent(sent.job) : devCopy.assistant.alreadySent(sent.job) });
      } catch (error) {
        const reason = assistantFailure(error) ?? failureMessage(error);
        toast.show({ text: devCopy.assistant.createdNotSent(reason) });
      }
    } catch (error) {
      if (isHubError(error, 'invalid')) {
        const known: Record<string, keyof Form> = { title: 'title', goal: 'goal', where_it_stands: 'where', next_steps: 'next' };
        setFieldError({ field: known[error.field ?? ''] ?? 'title', detail: errorMessage(error) });
      } else {
        toast.show({ text: failureMessage(error) });
      }
    } finally {
      setPressed(null);
    }
  };

  const cancel = () => (edited ? setAskDiscard(true) : onClose());
  const errorFor = (key: keyof Form) =>
    fieldError?.field === key ? (
      <p className="field__error" role="alert">
        {fieldError.detail}
      </p>
    ) : null;

  return (
    <>
      <Modal
        title={devCopy.delegate.title}
        onCancel={cancel}
        wide
        footer={
          <>
            <button type="button" className="button" onClick={cancel} data-dismiss>
              {commonCopy.cancel}
            </button>
            <PendingButton className="button--primary" pending={pressed === 'create'} onClick={() => void create(false)} disabled={!canCreate && pressed !== 'create'}>
              {devCopy.delegate.create}
            </PendingButton>
          </>
        }
      >
        <div className="dev-sheet__group">
          {modes.length > 1 ? (
            <Segmented
              label={devCopy.delegate.mode}
              value={choices.mode}
              options={modes.map((mode) => ({ value: mode, label: devCopy.delegate.modes[mode] }))}
              onChange={(mode) => choose({ mode, ...(scopesFor(mode).includes(choices.scope) ? {} : { scope: 'read' }) })}
            />
          ) : null}
          <Segmented
            label={devCopy.delegate.computer}
            value={computer}
            options={offered.computers.map((c) => ({ value: c, label: computerName(c) }))}
            onChange={(picked) => choose({ computer: picked })}
          />
          <Segmented
            label={devCopy.delegate.scope}
            value={choices.scope}
            options={scopesFor(choices.mode).map((s) => ({ value: s, label: devCopy.delegate.scopes[s] }))}
            onChange={(scope) => choose({ scope })}
          />
          {canRun ? (
            <label className="dev-choice">
              <span className="dev-choice__label">{devCopy.delegate.run}</span>
              <input type="checkbox" checked={runsByItself} onChange={(event) => setWantsRun(event.target.checked)} />
            </label>
          ) : null}
          {choices.scope === 'review' ? <p className="field__help">{devCopy.delegate.reviewFootnote}</p> : null}
          {runsByItself ? <p className="field__help">{devCopy.delegate.runFootnote}</p> : null}
          <p className="field__help">{devCopy.delegate.sanitised}</p>
        </div>

        {phase.kind === 'loading' ? (
          <div aria-busy="true" aria-label={devCopy.delegate.preparing}>
            <p className="t-section-header">{devCopy.delegate.preparing}</p>
            <ul className="list-section__rows">
              {[2, 3, 4, 5].map((seed) => (
                <SkeletonRow key={seed} seed={seed} />
              ))}
            </ul>
          </div>
        ) : phase.kind === 'failed' ? (
          <EmptyState action={{ label: commonCopy.retry, onClick: () => setAttempt((n) => n + 1) }}>
            {devCopy.delegate.failed} {failureMessage(phase.error)}
          </EmptyState>
        ) : (
          <>
            <div className="field">
              <label className="field__label" htmlFor={ids.title}>
                {devCopy.delegate.fieldTitle}
              </label>
              <input id={ids.title} className="field__input dev-input--strong" {...field('title')} />
              {errorFor('title')}
              {phase.draft.repo || phase.draft.branch ? (
                <p className="field__help">
                  {devCopy.delegate.where} · <span className="t-mono">{[phase.draft.repo, phase.draft.branch].filter(Boolean).join(' · ')}</span>
                </p>
              ) : null}
            </div>
            <div className="field">
              <label className="field__label" htmlFor={ids.goal}>
                {devCopy.delegate.fieldGoal}
              </label>
              <textarea id={ids.goal} className="field__input dev-textarea" rows={3} {...field('goal')} />
              {errorFor('goal')}
            </div>
            <div className="field">
              <label className="field__label" htmlFor={ids.where}>
                {devCopy.delegate.fieldWhere}
              </label>
              <textarea id={ids.where} className="field__input dev-textarea" rows={6} {...field('where')} />
              {errorFor('where')}
            </div>
            <div className="field">
              <label className="field__label" htmlFor={ids.next}>
                {devCopy.delegate.fieldNext}
              </label>
              <textarea id={ids.next} className="field__input dev-textarea" rows={4} {...field('next')} />
              {errorFor('next')}
            </div>
            {phase.draft.repo?.includes('/') ? (
              <div className="dev-sheet__group">
                <PendingButton pending={pressed === 'send'} expecting="seconds" onClick={() => void create(true)} disabled={!canCreate && pressed !== 'send'}>
                  {devCopy.delegate.createAndSend}
                </PendingButton>
                <p className="field__help">{devCopy.delegate.assistantFootnote}</p>
              </div>
            ) : null}
            <div className="dev-sheet__group">
              <button
                type="button"
                className="button"
                onClick={() => {
                  void copyText(prompt(phase.draft)).then((done) =>
                    toast.show({ text: done ? devCopy.toast.promptCopied : devCopy.toast.copyFailed }),
                  );
                }}
              >
                {devCopy.action.copyPrompt}
              </button>
              <p className="field__help">{devCopy.delegate.footnote}</p>
            </div>
          </>
        )}
      </Modal>
      {askDiscard ? (
        <ConfirmDialog
          title={devCopy.discard.title}
          button={devCopy.discard.confirm}
          cancelLabel={devCopy.discard.keep}
          destructive
          onConfirm={onClose}
          onCancel={() => setAskDiscard(false)}
        />
      ) : null}
      {pendingChoices ? (
        <ConfirmDialog
          title={devCopy.delegate.replaceTitle}
          message={devCopy.delegate.replaceMessage}
          button={devCopy.delegate.replaceConfirm}
          cancelLabel={devCopy.delegate.replaceKeep}
          destructive
          onConfirm={() => {
            setChoices(pendingChoices);
            setPendingChoices(null);
          }}
          onCancel={() => setPendingChoices(null)}
        />
      ) : null}
    </>
  );
}
