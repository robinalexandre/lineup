/**
 * "Nouveau handoff" (DESIGN §6.6): a note to pick up on a computer, written unsigned and
 * without `run`, so it never runs by itself. Title, goal and next steps are required; a
 * repo is written `owner/name` or left empty.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { newIdempotencyKey } from '../../api/client';
import { isHubError } from '../../api/errors';
import { createHandoff, type Handoff, type NewHandoff } from '../../api/handoffs';
import { hub } from '../../api/hub';
import type { Space } from '../../api/types';
import { Banner } from '../../design/components';
import { ConfirmDialog, Dialog, FieldProblem as Problem } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy, errorMessage } from '../../shared/copy';
import { number } from '../../shared/format';
import { useToast } from '../../shared/toast';
import { handoffsCopy as copy } from './copy';
import { repoIsValid } from './handoffsModel';
import { putHandoff } from './useHandoffs';

const TITLE_LIMIT = 200;
const SECTION_LIMIT = 6000;

type Field = 'title' | 'repo' | 'branch' | 'goal' | 'where_it_stands' | 'next_steps';

interface Draft {
  title: string;
  repo: string;
  branch: string;
  goal: string;
  where: string;
  next: string;
  space: Space;
}

function localProblems(draft: Draft): Partial<Record<Field, string>> {
  const problems: Partial<Record<Field, string>> = {};
  if (!draft.title.trim()) problems.title = copy.form.errorTitle;
  if (!repoIsValid(draft.repo)) problems.repo = copy.form.errorRepo;
  if (!draft.goal.trim()) problems.goal = copy.form.errorGoal;
  if (!draft.next.trim()) problems.next_steps = copy.form.errorNext;
  return problems;
}

function request(draft: Draft): NewHandoff {
  const clean = (text: string) => text.trim();
  return {
    title: clean(draft.title),
    repo: clean(draft.repo) || null,
    branch: clean(draft.branch) || null,
    goal: clean(draft.goal),
    where_it_stands: clean(draft.where) || null,
    next_steps: clean(draft.next),
    space: draft.space,
  };
}

export function NewHandoffDialog({
  space,
  repos,
  onClose,
  onCreated,
}: {
  space: Space;
  repos: string[];
  onClose: () => void;
  onCreated: (handoff: Handoff) => void;
}) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const [draft, setDraft] = useState<Draft>({ title: '', repo: '', branch: '', goal: '', where: '', next: '', space });
  const [showsProblems, setShowsProblems] = useState(false);
  const [server, setServer] = useState<{ field: string | null; text: string } | null>(null);
  const [saving, setSaving] = useState(false);
  const [asksDiscard, setAsksDiscard] = useState(false);
  const key = useRef(newIdempotencyKey());
  const ids = { title: useId(), repo: useId(), branch: useId(), goal: useId(), where: useId(), next: useId() };

  const problems: Partial<Record<Field, string>> = {
    ...(showsProblems ? localProblems(draft) : {}),
    ...(server?.field ? { [server.field as Field]: server.text } : {}),
  };
  const dirty = [draft.title, draft.repo, draft.branch, draft.goal, draft.where, draft.next].some((value) => value.trim());
  const update = (change: Partial<Draft>) => {
    setDraft((current) => ({ ...current, ...change }));
    key.current = newIdempotencyKey();
  };
  const close = () => (dirty ? setAsksDiscard(true) : onClose());

  const save = async (event?: FormEvent) => {
    event?.preventDefault();
    setShowsProblems(true);
    setServer(null);
    if (Object.keys(localProblems(draft)).length > 0 || saving) return;
    setSaving(true);
    try {
      const { handoff } = await createHandoff(hub, request(draft), key.current);
      putHandoff(queryClient, handoff.id, handoff);
      toast.show({ text: copy.toast.created });
      onCreated(handoff);
    } catch (error) {
      if (!isHubError(error)) throw error;
      const known = ['title', 'repo', 'branch', 'goal', 'where_it_stands', 'next_steps'];
      if (error.code === 'invalid' && error.field && known.includes(error.field)) setServer({ field: error.field, text: error.detail });
      else setServer({ field: null, text: error.code === 'invalid' ? error.detail : errorMessage(error) });
    } finally {
      setSaving(false);
    }
  };

  const longField = (field: 'goal' | 'where_it_stands' | 'next_steps', id: string, label: string, prompt: string, value: string, set: (v: string) => void) => (
    <FormBlock title={label} htmlFor={id}>
      <textarea
        id={id}
        className="form-input form-textarea"
        rows={field === 'where_it_stands' ? 3 : 4}
        placeholder={prompt}
        maxLength={SECTION_LIMIT}
        value={value}
        onChange={(event) => set(event.target.value)}
        aria-invalid={problems[field] ? true : undefined}
      />
      <Problem text={problems[field]} />
      {value.length >= SECTION_LIMIT * 0.9 ? (
        <span className={`form-counter form-counter--end${value.length >= SECTION_LIMIT ? ' form-counter--full' : ''}`}>
          {copy.form.counter(number(value.length), number(SECTION_LIMIT))}
        </span>
      ) : null}
    </FormBlock>
  );

  return (
    <>
      <Dialog
        title={copy.new}
        onClose={close}
        footer={
          <>
            <button type="button" className="button" onClick={close}>
              {commonCopy.cancel}
            </button>
            <PendingButton type="submit" form="new-handoff" className="button--primary" pending={saving}>
              {copy.form.create}
            </PendingButton>
          </>
        }
      >
        <form id="new-handoff" className="dialog-form" onSubmit={save} noValidate>
          {server && !server.field ? (
            <Banner tone="red" icon="warning">
              {server.text}
            </Banner>
          ) : null}
          <div className="form-card">
            <div className="form-field">
              <label className="visually-hidden" htmlFor={ids.title}>
                {copy.form.title}
              </label>
              <input
                id={ids.title}
                className="form-input form-input--title"
                placeholder={copy.form.title}
                maxLength={TITLE_LIMIT}
                value={draft.title}
                onChange={(event) => update({ title: event.target.value.replace(/[\r\n]/g, '') })}
                aria-invalid={problems.title ? true : undefined}
                data-autofocus
              />
              <Problem text={problems.title} />
            </div>
          </div>
          <div className="form-card">
            <div className="form-row">
              <label htmlFor={ids.repo}>
                <Icon name="folder" size={14} />
                {copy.form.repo}
              </label>
              <input
                id={ids.repo}
                className="field__input form-input--end t-mono"
                placeholder={copy.form.repoPrompt}
                value={draft.repo}
                maxLength={200}
                autoComplete="off"
                spellCheck={false}
                onChange={(event) => update({ repo: event.target.value })}
                aria-invalid={problems.repo ? true : undefined}
              />
            </div>
            <Problem text={problems.repo} />
            {repos.length > 0 ? (
              <div className="form-row form-chips" role="group" aria-label={copy.form.repoSuggestions}>
                <button type="button" className="chip chip--button" onClick={() => update({ repo: '' })}>
                  {copy.form.repoNone}
                </button>
                {repos.map((repo) => (
                  <button key={repo} type="button" className="chip chip--button t-mono" onClick={() => update({ repo })}>
                    {repo}
                  </button>
                ))}
              </div>
            ) : null}
            <div className="form-row">
              <label htmlFor={ids.branch}>
                <Icon name="branch" size={14} />
                {copy.form.branch}
              </label>
              <input
                id={ids.branch}
                className="field__input form-input--end t-mono"
                placeholder={copy.form.branchPrompt}
                value={draft.branch}
                maxLength={TITLE_LIMIT}
                autoComplete="off"
                spellCheck={false}
                onChange={(event) => update({ branch: event.target.value })}
              />
            </div>
            <Problem text={problems.branch} />
            <div className="form-row">
              <span id={`${ids.title}-space`}>{copy.form.space}</span>
              <div className="segmented" role="radiogroup" aria-labelledby={`${ids.title}-space`}>
                {(['pro', 'perso'] as const).map((value) => (
                  <button
                    key={value}
                    type="button"
                    role="radio"
                    aria-checked={draft.space === value}
                    className={`segmented__item${draft.space === value ? ' is-checked' : ''}`}
                    onClick={() => update({ space: value })}
                  >
                    {value === 'pro' ? commonCopy.space.pro : commonCopy.space.perso}
                  </button>
                ))}
              </div>
            </div>
          </div>
          {longField('goal', ids.goal, copy.form.goal, copy.form.goalPrompt, draft.goal, (goal) => update({ goal }))}
          {longField('where_it_stands', ids.where, copy.form.where, copy.form.wherePrompt, draft.where, (where) => update({ where }))}
          {longField('next_steps', ids.next, copy.form.next, copy.form.nextPrompt, draft.next, (next) => update({ next }))}
          <p className="t-subheadline form-footnote handoff-footnote">
            <Icon name="lock" size={12} />
            {copy.form.footnote}
          </p>
        </form>
      </Dialog>
      {asksDiscard ? (
        <ConfirmDialog
          title={copy.form.discardTitle}
          confirm={copy.form.discardConfirm}
          cancel={copy.form.discardKeep}
          onCancel={() => setAsksDiscard(false)}
          onConfirm={onClose}
        />
      ) : null}
    </>
  );
}

function FormBlock({ title, htmlFor, children }: { title: string; htmlFor: string; children: ReactNode }) {
  return (
    <div className="form-section">
      <label className="t-section-header form-section-title" htmlFor={htmlFor}>
        {title}
      </label>
      <div className="form-card form-card--plain">{children}</div>
    </div>
  );
}

