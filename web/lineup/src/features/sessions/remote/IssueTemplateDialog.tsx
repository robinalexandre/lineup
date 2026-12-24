/** A repo's prompt template for the sessions started from one of its issues (`PUT /sessions/remote/issue-templates`). */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { hub } from '../../../api/hub';
import { putIssueTemplate } from '../../../api/sessionsRemote';
import { Dialog, FieldProblem } from '../../../design/Dialog';
import { PendingButton } from '../../../design/PendingButton';
import { commonCopy } from '../../../shared/copy';
import { useToast } from '../../../shared/toast';
import { fromIssueCopy } from './fromIssueCopy';
import { remoteErrorText } from './model';
import { TEMPLATES_KEY, trusted, useIssueTemplates } from './queries';

export function IssueTemplateDialog({ repo, onClose }: { repo: string; onClose: () => void }) {
  const copy = fromIssueCopy;
  const id = useId();
  const toast = useToast();
  const queryClient = useQueryClient();
  const templates = useIssueTemplates();
  const saved = templates.data?.repos.find((item) => item.repo === repo)?.template ?? '';
  const [text, setText] = useState<string | null>(null);
  const [saving, setSaving] = useState<'reset' | 'save' | null>(null);
  const working = saving !== null;
  const [problem, setProblem] = useState<string | null>(null);
  const shown = text ?? saved;
  const limit = templates.data?.limit ?? 2000;

  const save = async (template: string, source: 'reset' | 'save') => {
    setSaving(source);
    setProblem(null);
    try {
      await trusted(() => putIssueTemplate(hub, repo, template));
      await queryClient.invalidateQueries({ queryKey: TEMPLATES_KEY });
      toast.show({ text: copy.templateSaved });
      onClose();
    } catch (error) {
      setProblem(remoteErrorText(error));
    } finally {
      setSaving(null);
    }
  };

  return (
    <Dialog
      title={copy.templateTitle(repo)}
      onClose={onClose}
      footer={
        <>
          <button type="button" className="button" onClick={onClose}>
            {commonCopy.cancel}
          </button>
          <PendingButton pending={saving === 'reset'} disabled={saving === 'save' || (!working && saved === '')} onClick={() => void save('', 'reset')}>
            {copy.templateReset}
          </PendingButton>
          <PendingButton className="button--primary" pending={saving === 'save'} disabled={saving === 'reset'} onClick={() => void save(shown.trim(), 'save')}>
            {copy.templateSave}
          </PendingButton>
        </>
      }
    >
      <div className="dialog__fields">
        <label className="field" htmlFor={id}>
          <span className="field__label">{copy.template}</span>
          <textarea
            id={id}
            className="field__input field__input--area t-mono"
            rows={6}
            value={shown}
            maxLength={limit}
            placeholder={templates.data?.default ?? ''}
            onChange={(event) => setText(event.target.value)}
            data-autofocus
          />
          <span className="field__help">{copy.templateHelp}</span>
        </label>
        <FieldProblem text={problem} />
      </div>
    </Dialog>
  );
}
