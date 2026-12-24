/**
 * Prompts saved per repository or for all (docs/hub-api.md §8.26), beside the history button of
 * the message box: a menu that puts one into the box, and a dialog to create, edit, reorder and
 * delete them. Choosing one only fills the box; nothing is sent without a tap on Send.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState, type KeyboardEvent } from 'react';
import { hub } from '../../../api/hub';
import { putSavedPrompts, type SavedPromptLimits, type SavedPrompts } from '../../../api/sessionAids';
import { Dialog } from '../../../design/Dialog';
import { Icon } from '../../../design/Icon';
import { PendingButton } from '../../../design/PendingButton';
import { commonCopy } from '../../../shared/copy';
import { useToast } from '../../../shared/toast';
import { remoteErrorText, serverCode } from '../remote/model';
import { trusted } from '../remote/queries';
import { aidsCopy } from './copy';
import { promptDrafts, promptInputs, promptLabel, promptProblem, promptsFor, type PromptDraft } from './model';
import { SAVED_KEY, savedPromptsOffered, useSavedPrompts } from './queries';

function errorText(error: unknown): string {
  const copy = aidsCopy.saved;
  switch (serverCode(error)) {
    case 'secret':
      return copy.secret;
    case 'too_many':
      return copy.tooMany;
    case 'invalid':
      return copy.invalid;
    default:
      return remoteErrorText(error);
  }
}

export function SavedPromptsMenu({
  repo,
  current,
  disabled,
  onInsert,
}: {
  repo: string | null;
  /** What the box holds now, offered to be saved. */
  current: string;
  disabled: boolean;
  onInsert: (prompt: string) => void;
}) {
  const copy = aidsCopy.saved;
  const saved = useSavedPrompts(true);
  const [open, setOpen] = useState(false);
  const [editing, setEditing] = useState<{ seed: string | null } | null>(null);
  const button = useRef<HTMLButtonElement>(null);
  if (!savedPromptsOffered() || !saved.data) return null;
  const rows = promptsFor(saved.data, repo);
  const own = rows.filter((row) => row.scope === 'repo');
  const everywhere = rows.filter((row) => row.scope === 'all');

  const close = () => {
    setOpen(false);
    button.current?.focus();
  };
  const onKey = (event: KeyboardEvent<HTMLDivElement>) => {
    if (event.key === 'Escape' && open) {
      event.preventDefault();
      event.stopPropagation();
      close();
    }
  };
  const group = (title: string, list: typeof rows) =>
    list.length > 0 ? (
      <li role="presentation" className="saved-menu__group">
        <p className="t-caption t-secondary" aria-hidden="true">
          {title}
        </p>
        <ul aria-label={title} className="saved-menu__items">
          {list.map(({ prompt }) => (
            <li key={prompt.id}>
              <button
                type="button"
                className="button button--plain remote-history__item"
                title={prompt.text}
                onClick={() => {
                  setOpen(false);
                  onInsert(prompt.text);
                }}
                data-hub-content
              >
                {promptLabel(prompt)}
              </button>
            </li>
          ))}
        </ul>
      </li>
    ) : null;

  return (
    <div className="remote-history" onKeyDown={onKey}>
      <button
        ref={button}
        type="button"
        className="button button--plain"
        aria-label={copy.button}
        aria-expanded={open}
        title={copy.help}
        disabled={disabled}
        onClick={() => setOpen((value) => !value)}
      >
        <Icon name="pin" size={16} />
      </button>
      {open ? (
        <ul className="remote-history__list saved-menu" aria-label={copy.menu}>
          {rows.length === 0 ? <li className="t-footnote t-secondary">{copy.empty}</li> : null}
          {group(repo ? copy.forRepo(repo) : '', own)}
          {group(copy.forAll, everywhere)}
          <li className="saved-menu__tools">
            <button
              type="button"
              className="button button--plain"
              title={copy.editTitle}
              onClick={() => {
                setOpen(false);
                setEditing({ seed: null });
              }}
            >
              {copy.edit}
            </button>
            {current.trim() ? (
              <button
                type="button"
                className="button button--plain"
                onClick={() => {
                  setOpen(false);
                  setEditing({ seed: current.trim() });
                }}
              >
                {copy.saveCurrent}
              </button>
            ) : null}
          </li>
        </ul>
      ) : null}
      {editing ? (
        <SavedPromptsDialog
          repo={repo}
          saved={saved.data}
          seed={editing.seed}
          onClose={() => {
            setEditing(null);
            button.current?.focus();
          }}
        />
      ) : null}
    </div>
  );
}

let counter = 0;
const newDraft = (text = ''): PromptDraft => ({ key: `new-${(counter += 1)}`, label: '', text });

type Where = 'repo' | 'all';

function SavedPromptsDialog({
  repo,
  saved,
  seed,
  onClose,
}: {
  repo: string | null;
  saved: SavedPrompts;
  seed: string | null;
  onClose: () => void;
}) {
  const copy = aidsCopy.saved;
  const toast = useToast();
  const queryClient = useQueryClient();
  const initial = {
    repo: promptDrafts(repo ? (saved.repos.find((entry) => entry.repo === repo)?.prompts ?? []) : []),
    all: promptDrafts(saved.all),
  };
  const [where, setWhere] = useState<Where>(repo ? 'repo' : 'all');
  const [drafts, setDrafts] = useState<Record<Where, PromptDraft[]>>(() => {
    const start = { ...initial };
    if (seed) start[repo ? 'repo' : 'all'] = [...start[repo ? 'repo' : 'all'], newDraft(seed)];
    return start;
  });
  const [saving, setSaving] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [checked, setChecked] = useState(false);
  const limits: SavedPromptLimits = saved.limits;
  const rows = drafts[where];
  const found = checked ? promptProblem(rows, limits) : null;
  const full = rows.length >= limits.per_scope;
  const first = useRef<HTMLTextAreaElement>(null);
  useEffect(() => {
    if (seed) first.current?.focus();
  }, [seed]);

  const change = (list: PromptDraft[]) => setDrafts((all) => ({ ...all, [where]: list }));
  const update = (key: string, patch: Partial<PromptDraft>) => {
    setProblem(null);
    change(rows.map((draft) => (draft.key === key ? { ...draft, ...patch } : draft)));
  };
  const move = (index: number, by: -1 | 1) => {
    const next = [...rows];
    const [moved] = next.splice(index, 1);
    next.splice(index + by, 0, moved!);
    change(next);
  };

  const same = (a: PromptDraft[], b: PromptDraft[]) => JSON.stringify(promptInputs(a)) === JSON.stringify(promptInputs(b));

  const save = async () => {
    setChecked(true);
    // A list that breaks a limit is shown, whichever of the two it is.
    for (const scope of ['repo', 'all'] as const) {
      if (promptProblem(drafts[scope], limits)) {
        setWhere(scope);
        return;
      }
    }
    setSaving(true);
    setProblem(null);
    try {
      // Each list that changed is replaced whole; one that did not is not sent.
      if (repo && !same(drafts.repo, initial.repo)) await trusted(() => putSavedPrompts(hub, repo, promptInputs(drafts.repo)));
      if (!same(drafts.all, initial.all)) await trusted(() => putSavedPrompts(hub, null, promptInputs(drafts.all)));
      await queryClient.invalidateQueries({ queryKey: SAVED_KEY });
      toast.show({ text: copy.savedToast });
      onClose();
    } catch (error) {
      setProblem(errorText(error));
      void queryClient.invalidateQueries({ queryKey: SAVED_KEY });
    } finally {
      setSaving(false);
    }
  };

  const message = (code: NonNullable<ReturnType<typeof promptProblem>>['code']) => {
    if (code === 'labelLong') return copy.labelTooLong(limits.label);
    if (code === 'textLong') return copy.textTooLong(limits.text);
    return copy.textEmpty;
  };

  return (
    <Dialog
      title={copy.dialogTitle}
      onClose={onClose}
      size="wide"
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <PendingButton className="button--primary" onClick={() => void save()} pending={saving} expecting="seconds">
            {saving ? copy.saving : copy.save}
          </PendingButton>
        </>
      }
    >
      <div className="quick-edit">
        <p className="t-footnote t-secondary">{copy.intro}</p>
        {repo ? (
          <div className="saved-where" role="radiogroup" aria-label={copy.scope}>
            {(['repo', 'all'] as const).map((value) => (
              <button
                key={value}
                type="button"
                role="radio"
                aria-checked={where === value}
                className={`button${where === value ? ' button--primary' : ''}`}
                onClick={() => {
                  setWhere(value);
                  setChecked(false);
                }}
              >
                {value === 'repo' ? copy.scopeRepo(repo) : copy.scopeAll}
              </button>
            ))}
          </div>
        ) : (
          <p className="t-footnote t-secondary">{copy.noRepo}</p>
        )}
        {rows.length === 0 ? <p className="quick-edit__empty t-secondary">{copy.empty2}</p> : null}
        <ol className="quick-edit__rows">
          {rows.map((draft, index) => {
            const wrong = found?.index === index ? found : null;
            const n = index + 1;
            return (
              <li key={draft.key} className="quick-edit__row">
                <input
                  className="field__input"
                  value={draft.label}
                  onChange={(event) => update(draft.key, { label: event.target.value })}
                  aria-label={copy.name(n)}
                  aria-invalid={wrong?.field === 'label' || undefined}
                  placeholder={copy.name(n)}
                  spellCheck={false}
                />
                <textarea
                  ref={index === rows.length - 1 ? first : undefined}
                  className="field__input"
                  rows={3}
                  value={draft.text}
                  onChange={(event) => update(draft.key, { text: event.target.value })}
                  aria-label={copy.text(n)}
                  aria-invalid={wrong?.field === 'text' || undefined}
                />
                <div className="quick-edit__tools">
                  <button
                    type="button"
                    className="button button--plain"
                    aria-label={copy.moveUp(n)}
                    title={copy.moveUp(n)}
                    disabled={index === 0}
                    onClick={() => move(index, -1)}
                  >
                    <Icon name="arrowUp" size={14} />
                  </button>
                  <button
                    type="button"
                    className="button button--plain"
                    aria-label={copy.moveDown(n)}
                    title={copy.moveDown(n)}
                    disabled={index === rows.length - 1}
                    onClick={() => move(index, 1)}
                  >
                    <Icon name="arrowDown" size={14} />
                  </button>
                  <button
                    type="button"
                    className="button button--plain"
                    aria-label={copy.remove(n)}
                    title={copy.remove(n)}
                    onClick={() => change(rows.filter((item) => item.key !== draft.key))}
                  >
                    <Icon name="trash" size={14} />
                  </button>
                </div>
                {wrong ? (
                  <p className="field__error quick-edit__error" role="alert">
                    {message(wrong.code)}
                  </p>
                ) : null}
              </li>
            );
          })}
        </ol>
        <div className="quick-edit__add">
          <button type="button" className="button" disabled={full} onClick={() => change([...rows, newDraft()])}>
            <Icon name="plus" size={14} />
            {copy.add}
          </button>
          <span className="t-footnote t-secondary">{full ? copy.full(limits.per_scope) : copy.count(rows.length, limits.per_scope)}</span>
        </div>
        {problem ? (
          <p className="field__error" role="alert">
            {problem}
          </p>
        ) : null}
      </div>
    </Dialog>
  );
}
