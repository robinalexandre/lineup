/**
 * Saved commands for the `!` mode (docs/hub-api.md §8.4, "Quick commands"): a chip per command of
 * the session's repo, and a dialog to edit the list. A chip only hands its command to the
 * composer, which shows the same confirmation as a typed command; saving one never runs it.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { hub } from '../../../api/hub';
import { putQuickCommands, type QuickCommandLimits, type QuickCommands } from '../../../api/sessionsRemote';
import { Dialog } from '../../../design/Dialog';
import { Icon } from '../../../design/Icon';
import { PendingButton } from '../../../design/PendingButton';
import { commonCopy } from '../../../shared/copy';
import { useToast } from '../../../shared/toast';
import { remoteCopy } from './copy';
import { quickDrafts, quickErrorText, quickInputs, quickLabel, quickProblem, type QuickDraft } from './model';
import { QUICK_KEY, trusted, useQuickCommands } from './queries';

export function QuickCommandBar({
  repo,
  current,
  disabled,
  onPick,
}: {
  repo: string;
  /** What the shell box holds now, offered to be saved. */
  current: string;
  disabled: boolean;
  onPick: (command: string) => void;
}) {
  const copy = remoteCopy.quick;
  const quick = useQuickCommands(true);
  const [editing, setEditing] = useState<{ seed: string | null } | null>(null);
  if (!quick.data) return null;
  const commands = quick.data.repos.find((entry) => entry.repo === repo)?.commands ?? [];
  const typed = current.trim();
  return (
    <div className="quick-bar" role="group" aria-label={copy.list}>
      {commands.length > 0 ? (
        <ul className="quick-bar__chips">
          {commands.map((command) => (
            <li key={command.id}>
              <button
                type="button"
                className="button quick-bar__chip"
                title={command.command}
                disabled={disabled}
                onClick={() => onPick(command.command)}
                data-hub-content
              >
                <Icon name="terminal" size={12} />
                {quickLabel(command)}
              </button>
            </li>
          ))}
        </ul>
      ) : (
        <span className="quick-bar__empty t-footnote t-secondary">{copy.emptyHint(repo)}</span>
      )}
      <button
        type="button"
        className="button button--plain"
        title={copy.editTitle}
        onClick={() => setEditing({ seed: null })}
      >
        {copy.edit}
      </button>
      {typed ? (
        <button type="button" className="button button--plain" onClick={() => setEditing({ seed: typed })}>
          {copy.saveCurrent}
        </button>
      ) : null}
      {editing ? (
        <QuickCommandsDialog
          repo={repo}
          initial={quickDrafts(commands)}
          seed={editing.seed}
          limits={quick.data.limits}
          onClose={() => setEditing(null)}
        />
      ) : null}
    </div>
  );
}

let counter = 0;
const newDraft = (command = ''): QuickDraft => ({ key: `new-${(counter += 1)}`, label: '', command });

function QuickCommandsDialog({
  repo,
  initial,
  seed,
  limits,
  onClose,
}: {
  repo: string;
  initial: QuickDraft[];
  seed: string | null;
  limits: QuickCommandLimits;
  onClose: () => void;
}) {
  const copy = remoteCopy.quick;
  const toast = useToast();
  const queryClient = useQueryClient();
  const [drafts, setDrafts] = useState<QuickDraft[]>(() => (seed ? [...initial, newDraft(seed)] : initial));
  const [saving, setSaving] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [checked, setChecked] = useState(false);
  const found = checked ? quickProblem(drafts, limits) : null;
  const full = drafts.length >= limits.per_repo;

  const update = (key: string, change: Partial<QuickDraft>) => {
    setProblem(null);
    setDrafts((list) => list.map((draft) => (draft.key === key ? { ...draft, ...change } : draft)));
  };
  const move = (index: number, by: -1 | 1) =>
    setDrafts((list) => {
      const next = [...list];
      const [moved] = next.splice(index, 1);
      next.splice(index + by, 0, moved!);
      return next;
    });

  const save = async () => {
    if (saving) return;
    setChecked(true);
    if (quickProblem(drafts, limits)) return;
    setSaving(true);
    setProblem(null);
    try {
      const saved = await trusted(() => putQuickCommands(hub, repo, quickInputs(drafts)));
      queryClient.setQueryData<QuickCommands | null>(QUICK_KEY, (data) =>
        data && {
          ...data,
          repos: [...data.repos.filter((entry) => entry.repo !== repo), ...(saved.commands.length > 0 ? [saved] : [])],
        },
      );
      void queryClient.invalidateQueries({ queryKey: QUICK_KEY });
      toast.show({ text: copy.saved(repo) });
      onClose();
    } catch (error) {
      setProblem(quickErrorText(error));
    } finally {
      setSaving(false);
    }
  };

  return (
    <Dialog
      title={copy.dialogTitle(repo)}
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
        {drafts.length === 0 ? <p className="quick-edit__empty t-secondary">{copy.empty}</p> : null}
        <ol className="quick-edit__rows">
          {drafts.map((draft, index) => {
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
                  className="field__input t-mono"
                  rows={2}
                  value={draft.command}
                  onChange={(event) => update(draft.key, { command: event.target.value })}
                  aria-label={copy.command(n)}
                  aria-invalid={wrong?.field === 'command' || undefined}
                  spellCheck={false}
                  autoCapitalize="off"
                  autoCorrect="off"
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
                    disabled={index === drafts.length - 1}
                    onClick={() => move(index, 1)}
                  >
                    <Icon name="arrowDown" size={14} />
                  </button>
                  <button
                    type="button"
                    className="button button--plain"
                    aria-label={copy.remove(n)}
                    title={copy.remove(n)}
                    onClick={() => setDrafts((list) => list.filter((item) => item.key !== draft.key))}
                  >
                    <Icon name="trash" size={14} />
                  </button>
                </div>
                {wrong ? (
                  <p className="field__error quick-edit__error" role="alert">
                    {wrong.text}
                  </p>
                ) : null}
              </li>
            );
          })}
        </ol>
        <div className="quick-edit__add">
          <button type="button" className="button" disabled={full} onClick={() => setDrafts((list) => [...list, newDraft()])}>
            <Icon name="plus" size={14} />
            {copy.add}
          </button>
          <span className="t-footnote t-secondary">{full ? copy.full(limits.per_repo) : copy.count(drafts.length, limits.per_repo)}</span>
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
