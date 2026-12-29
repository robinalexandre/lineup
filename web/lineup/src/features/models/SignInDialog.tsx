/**
 * The device code of a model on a ChatGPT or GitHub Copilot plan (docs/hub-api.md §36): the hub
 * starts the sign-in and answers a page and a code; the user types the code there. One login per
 * server and plan: every model on that plan uses it.
 */

import { useEffect, useState } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { safeUrl, signInAccount, signInModel, type Model, type SignIn } from '../../api/models';
import { Dialog, FieldProblem } from '../../design/Dialog';
import { useToast } from '../../shared/toast';
import { modelsCopy as copy } from './copy';
import { isInstalling, modelsErrorText } from './errors';

export function SignInDialog({ model, onClose }: { model: Model; onClose: () => void }) {
  return (
    <DeviceCodeDialog
      id={model.id}
      account={signInAccount(model.engine) ?? model.provider_name}
      start={() => signInModel(hub, model.id)}
      onClose={onClose}
    />
  );
}

/** The same dialog for any device code the hub starts (a feature's plan, §2.8): `id` names the sign-in. */
export function DeviceCodeDialog({
  id,
  account,
  start,
  after = copy.signInAfter,
  onClose,
}: {
  id: string;
  account: string;
  start: () => Promise<SignIn>;
  /** What to do once the code is typed. */
  after?: string;
  onClose: () => void;
}) {
  const toast = useToast();
  const [found, setFound] = useState<SignIn | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [installing, setInstalling] = useState(false);

  useEffect(() => {
    let stopped = false;
    start().then(
      (answer) => {
        if (!stopped) setFound(answer);
      },
      (error) => {
        if (stopped) return;
        // Usual the first time a plan is added: a wait, not a failure.
        if (isHubError(error) && isInstalling(error.code)) setInstalling(true);
        else setProblem(modelsErrorText(error));
      },
    );
    return () => {
      stopped = true;
    };
    // The sign-in named by `id` is started once.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [id]);

  const page = safeUrl(found?.url);

  return (
    <Dialog
      title={copy.signInTitle(account)}
      onClose={onClose}
      footer={
        <button type="button" className="button" onClick={onClose}>
          {copy.close}
        </button>
      }
    >
      <div className="dialog-form models__sign-in">
        {problem ? <FieldProblem text={problem} /> : null}
        {installing ? (
          <p className="t-secondary" role="status">
            {copy.error.installing}
          </p>
        ) : null}
        {!problem && !installing && !found ? (
          <p className="t-secondary" role="status">
            {copy.loading}
          </p>
        ) : null}
        {found?.signed_in ? <p role="status">{copy.signInDone(account)}</p> : null}
        {found && !found.signed_in && found.code ? (
          <>
            <p>{copy.signInStep(account)}</p>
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
            <p className="t-footnote t-secondary">{after}</p>
          </>
        ) : null}
      </div>
    </Dialog>
  );
}
