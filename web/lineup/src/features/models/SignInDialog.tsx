/**
 * ChatGPT's device code for a model on a ChatGPT plan (docs/hub-api.md §36): the hub starts
 * Codex's sign-in and answers a page and a code; the user types the code there. One login per
 * server: every ChatGPT model uses it.
 */

import { useEffect, useState } from 'react';
import { hub } from '../../api/hub';
import { safeUrl, signInModel, type Model, type SignIn } from '../../api/models';
import { Dialog, FieldProblem } from '../../design/Dialog';
import { useToast } from '../../shared/toast';
import { modelsCopy as copy } from './copy';
import { modelsErrorText } from './errors';

export function SignInDialog({ model, onClose }: { model: Model; onClose: () => void }) {
  const toast = useToast();
  const [found, setFound] = useState<SignIn | null>(null);
  const [problem, setProblem] = useState<string | null>(null);

  useEffect(() => {
    let stopped = false;
    signInModel(hub, model.id).then(
      (answer) => {
        if (!stopped) setFound(answer);
      },
      (error) => {
        if (!stopped) setProblem(modelsErrorText(error));
      },
    );
    return () => {
      stopped = true;
    };
  }, [model.id]);

  const page = safeUrl(found?.url);

  return (
    <Dialog
      title={copy.signInTitle}
      onClose={onClose}
      footer={
        <button type="button" className="button" onClick={onClose}>
          {copy.close}
        </button>
      }
    >
      <div className="dialog-form models__sign-in">
        {problem ? <FieldProblem text={problem} /> : null}
        {!problem && !found ? (
          <p className="t-secondary" role="status">
            {copy.loading}
          </p>
        ) : null}
        {found?.signed_in ? <p role="status">{copy.signInDone}</p> : null}
        {found && !found.signed_in && found.code ? (
          <>
            <p>{copy.signInStep}</p>
            <p className="models__code" data-testid="model-code">
              {found.code}
            </p>
            <div className="models__code-actions">
              <button
                type="button"
                className="button"
                onClick={() => {
                  void navigator.clipboard?.writeText(found.code ?? '').then(
                    () => toast.show({ text: copy.copied }),
                    () => undefined,
                  );
                }}
              >
                {copy.copyCode}
              </button>
              {page ? (
                <a className="button button--primary" href={page} target="_blank" rel="noreferrer noopener">
                  {copy.signInOpen}
                </a>
              ) : null}
            </div>
            <p className="t-footnote t-secondary">{copy.signInAfter}</p>
          </>
        ) : null}
      </div>
    </Dialog>
  );
}
