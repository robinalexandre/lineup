/**
 * Payments set up step by step (docs/hub-api.md §45.1), opened from the `payments` Configure
 * sheet's `guide` field: the remote browser, the card's key made by the server, the user's
 * validation code confirmed by a first one, then the switch and the restart.
 *
 * Not gated on `payments`: the feature is still off while it is set up.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useState, type FormEvent, type ReactNode } from 'react';
import { Link } from 'react-router';
import { setupErrorCode } from '../../api/bankingSetup';
import { featuresQuery, switchFeature } from '../../api/features';
import { hub } from '../../api/hub';
import {
  confirmCode,
  makePaymentsKey,
  paymentsSetupQuery,
  startCode,
  type CodeEnrollment,
  type PaymentsSetup,
} from '../../api/paymentsSetup';
import { paths } from '../../app/links';
import { PasskeyCancelled } from '../../auth/passkey';
import { FieldProblem } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { refreshAbout } from '../../shared/AboutProvider';
import { useToast } from '../../shared/toast';
import { trusted } from '../sessions/remote/queries';
import { AssistantPage, AssistantProblem, FormSection, assistantErrorText } from './AssistantParts';
import { featuresCopy } from './copy';
import { featureErrorText } from './FeaturesScreen';
import { paymentsSetupCopy as copy } from './paymentsSetupCopy';
import { useServerRestart } from './ServerRestart';
import './payments-setup.css';

const FEATURE = 'payments';

function errorText(error: unknown): string {
  if (error instanceof PasskeyCancelled) return copy.error.cancelled;
  switch (setupErrorCode(error)) {
    case 'passkey_required':
    case 'no_passkey':
    case 'untrusted_pairing':
      return copy.error.untrusted;
    case 'invalid':
    case 'proof_refused':
      return copy.error.wrong;
    case 'proof_blocked':
      return copy.error.blocked;
    case 'expired':
      return copy.error.expired;
    case 'already_set':
      return copy.error.alreadySet;
    case 'not_available':
      return copy.notAvailable;
    default:
      return assistantErrorText(error, copy.error.failed);
  }
}

function Step({ title, children, testId }: { title: string; children: ReactNode; testId: string }) {
  return (
    <FormSection title={title}>
      <div className="payments-setup__step" data-testid={testId}>
        {children}
      </div>
    </FormSection>
  );
}

const Done = ({ text }: { text: string }) => <p className="t-subheadline payments-setup__ok">{text}</p>;

export function PaymentsSetupScreen() {
  const client = useQueryClient();
  const [restarting, setRestarting] = useState(false);
  const setup = useQuery(paymentsSetupQuery(hub, restarting));
  const data = setup.data;
  const put = (after: PaymentsSetup) => client.setQueryData(paymentsSetupQuery(hub).queryKey, after);

  // Back after the restart: payments run, and the app learns the feature is served.
  useEffect(() => {
    if (!restarting || !data?.running) return;
    setRestarting(false);
    void refreshAbout(client);
    void client.invalidateQueries({ queryKey: featuresQuery(hub).queryKey });
  }, [restarting, data?.running]);

  return (
    <AssistantPage title={copy.title}>
      <p className="t-secondary">{copy.intro}</p>
      {setup.error && !restarting ? <AssistantProblem text={errorText(setup.error)} onRetry={() => void setup.refetch()} /> : null}
      {!setup.error && setup.isPending ? <p className="t-secondary">{copy.loading}</p> : null}
      {data && !data.available ? <AssistantProblem text={copy.notAvailable} /> : null}
      {data?.available ? (
        <>
          <Step title={copy.browser.title} testId="payments-setup-browser">
            {data.browser_set ? (
              <Done text={copy.browser.ready} />
            ) : (
              <>
                <p className="t-subheadline">{copy.browser.missing}</p>
                <Link className="button payments-setup__action" to={paths.features()}>
                  {copy.browser.features}
                </Link>
              </>
            )}
          </Step>
          <KeyStep setup={data} onDone={put} />
          <CodeStep setup={data} onDone={put} />
          <TurnOnStep setup={data} restarting={restarting} onRestarting={() => setRestarting(true)} />
        </>
      ) : null}
    </AssistantPage>
  );
}

function KeyStep({ setup, onDone }: { setup: PaymentsSetup; onDone: (after: PaymentsSetup) => void }) {
  const [making, setMaking] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);

  const make = async () => {
    setMaking(true);
    setProblem(null);
    try {
      onDone(await makePaymentsKey(hub));
    } catch (error) {
      setProblem(errorText(error));
    } finally {
      setMaking(false);
    }
  };

  return (
    <Step title={copy.key.title} testId="payments-setup-key">
      <p className="t-subheadline">{copy.key.body}</p>
      {setup.key_set ? (
        <Done text={copy.key.ready} />
      ) : (
        <PendingButton className="button--primary payments-setup__action" onClick={() => void make()} pending={making} expecting="seconds">
          {copy.key.make}
        </PendingButton>
      )}
      {problem ? <AssistantProblem text={problem} /> : null}
    </Step>
  );
}

/** Black on white whatever the theme, its quiet zone included: what a camera reads best. */
function QrCode({ rows }: { rows: string[] }) {
  const border = 4;
  const size = rows.length + border * 2;
  const path = rows.flatMap((row, y) => [...row].map((cell, x) => (cell === '1' ? `M${x + border},${y + border}h1v1h-1z` : ''))).join('');
  return (
    <svg className="payments-setup__qr" viewBox={`0 0 ${size} ${size}`} shapeRendering="crispEdges" role="img" aria-label={copy.code.qr}>
      <rect width={size} height={size} fill="#fff" />
      <path d={path} fill="#000" />
    </svg>
  );
}

function CodeStep({ setup, onDone }: { setup: PaymentsSetup; onDone: (after: PaymentsSetup) => void }) {
  const toast = useToast();
  const id = useId();
  const [shown, setShown] = useState<CodeEnrollment | null>(null);
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState<'start' | 'confirm' | null>(null);
  const [problem, setProblem] = useState<string | null>(null);

  const start = async () => {
    setBusy('start');
    setProblem(null);
    setCode('');
    try {
      setShown(await trusted(() => startCode(hub)));
    } catch (error) {
      setShown(null);
      setProblem(errorText(error));
    } finally {
      setBusy(null);
    }
  };

  const confirm = async (event: FormEvent) => {
    event.preventDefault();
    if (busy || !code.trim()) return;
    setBusy('confirm');
    setProblem(null);
    try {
      const after = await trusted(() => confirmCode(hub, code.trim()));
      setShown(null);
      onDone(after);
    } catch (error) {
      if (setupErrorCode(error) === 'expired') setShown(null);
      setProblem(errorText(error));
    } finally {
      setCode('');
      setBusy(null);
    }
  };

  const copySecret = async (secret: string) => {
    try {
      await navigator.clipboard.writeText(secret);
      toast.show({ text: copy.code.copied });
    } catch {
      toast.show({ text: copy.code.copyFailed });
    }
  };

  if (setup.code_set) {
    return (
      <Step title={copy.code.title} testId="payments-setup-code">
        <Done text={copy.code.ready} />
      </Step>
    );
  }
  return (
    <Step title={copy.code.title} testId="payments-setup-code">
      <p className="t-subheadline">{copy.code.body}</p>
      <p className="t-footnote t-secondary">{copy.code.door}</p>
      {shown ? (
        <>
          <p className="t-subheadline">{copy.code.scan}</p>
          {shown.qr.length ? <QrCode rows={shown.qr} /> : null}
          <div className="payments-setup__actions">
            {shown.uri ? (
              <a className="button" href={shown.uri}>
                {copy.code.open}
              </a>
            ) : null}
            <button type="button" className="button button--plain" onClick={() => void copySecret(shown.secret)}>
              {copy.code.copy}
            </button>
          </div>
          <form className="field" onSubmit={(event) => void confirm(event)} noValidate>
            <label className="field__label" htmlFor={id}>
              {copy.code.label}
            </label>
            <div className="configure-secret">
              <input
                id={id}
                className="field__input"
                value={code}
                inputMode="numeric"
                autoComplete="one-time-code"
                maxLength={12}
                spellCheck={false}
                aria-invalid={Boolean(problem)}
                onChange={(event) => {
                  setCode(event.target.value);
                  setProblem(null);
                }}
              />
              <PendingButton type="submit" className="button--primary" pending={busy === 'confirm'} expecting="seconds" disabled={!code.trim() || busy === 'start'}>
                {copy.code.confirm}
              </PendingButton>
            </div>
            <FieldProblem text={problem} />
          </form>
          <PendingButton className="button--plain payments-setup__action" onClick={() => void start()} pending={busy === 'start'} expecting="seconds" disabled={busy === 'confirm'}>
            {copy.code.again}
          </PendingButton>
        </>
      ) : (
        <>
          <PendingButton className="button--primary payments-setup__action" onClick={() => void start()} pending={busy === 'start'} expecting="seconds">
            {copy.code.start}
          </PendingButton>
          {problem ? <AssistantProblem text={problem} /> : null}
        </>
      )}
    </Step>
  );
}

function TurnOnStep({ setup, restarting, onRestarting }: { setup: PaymentsSetup; restarting: boolean; onRestarting: () => void }) {
  const client = useQueryClient();
  const features = useQuery(featuresQuery(hub));
  const [turning, setTurning] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const restartServer = useServerRestart({ onStarted: onRestarting });
  const on = features.data?.features.find((f) => f.name === FEATURE)?.on ?? false;

  const turnOn = async () => {
    setTurning(true);
    setProblem(null);
    try {
      const after = await switchFeature(hub, FEATURE, true);
      client.setQueryData(featuresQuery(hub).queryKey, (old) =>
        old ? { ...old, features: old.features.map((f) => (f.name === after.name ? { ...f, ...after } : f)) } : old,
      );
      await client.invalidateQueries({ queryKey: paymentsSetupQuery(hub).queryKey });
      await refreshAbout(client);
    } catch (error) {
      setProblem(featureErrorText(error));
    } finally {
      setTurning(false);
    }
  };

  let body: ReactNode;
  if (setup.running) {
    body = (
      <>
        <Done text={copy.on.running} />
        <Link className="button button--primary payments-setup__action" to={paths.payments()}>
          {copy.on.card}
        </Link>
      </>
    );
  } else if (!(setup.browser_set && setup.key_set && setup.code_set)) {
    body = <p className="t-subheadline t-secondary">{copy.on.wait}</p>;
  } else if (!on) {
    body = (
      <>
        <p className="t-subheadline">{copy.on.body}</p>
        <PendingButton className="button--primary payments-setup__action" onClick={() => void turnOn()} pending={turning} expecting="seconds">
          {turning ? copy.on.turningOn : copy.on.turnOn}
        </PendingButton>
      </>
    );
  } else if (restarting) {
    body = (
      <p className="t-subheadline" role="status">
        {copy.on.waiting}
      </p>
    );
  } else {
    const canRestart = features.data?.restart?.available !== false;
    body = (
      <div className="feature-restart" role="status" data-testid="payments-setup-restart">
        <span className="t-footnote">{canRestart ? copy.on.restart : `${copy.on.restart} ${featuresCopy.restart.manual}`}</span>
        {canRestart ? (
          <button type="button" className="button button--plain" onClick={restartServer.ask}>
            {featuresCopy.restart.action}
          </button>
        ) : null}
      </div>
    );
  }
  return (
    <Step title={copy.on.title} testId="payments-setup-turn-on">
      {body}
      {problem ? <AssistantProblem text={problem} /> : null}
      {restartServer.dialog}
    </Step>
  );
}
