/** A repo's prompt template for the sessions started from one of its issues (`PUT /sessions/remote/issue-templates`). */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { hub } from '../../../api/hub';
import { putIssueTemplate } from '../../../api/sessionsRemote';
import { Dialog, FieldProblem } from '../../../design/Dialog';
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
  const [working, setWorking] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const shown = text ?? saved;
  const limit = templates.data?.limit ?? 2000;

  const save = async (template: string) => {
    setWorking(true);
    setProblem(null);
    try {
      await trusted(() => putIssueTemplate(hub, repo, template));
      await queryClient.invalidateQueries({ queryKey: TEMPLATES_KEY });
      toast.show({ text: copy.templateSaved });
      onClose();
    } catch (error) {
      setProblem(remoteErrorText(error));
    } finally {
      setWorking(false);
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
          <button type="button" className="button" disabled={working || saved === ''} onClick={() => void save('')}>
            {copy.templateReset}
          </button>
          <button type="button" className="button button--primary" disabled={working} onClick={() => void save(shown.trim())}>
            {copy.templateSave}
          </button>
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
