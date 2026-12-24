/**
 * The bank connector set up step by step (docs/hub-api.md §41.1), opened from the `banking`
 * Configure sheet's `guide` field: the server makes its keys (asked once on open, kept when
 * already there), the user registers an application at Enable Banking with the redirect URL and
 * the certificate shown here, pastes its ID, and the server checks it. Then the feature is
 * turned on and the server restarted, until the connector runs.
 *
 * Not gated on `banking`: the feature is still off while it is set up.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { Link } from 'react-router';
import {
  CERTIFICATE_FILE,
  bankingSetupQuery,
  certificateHref,
  checkBankingApplication,
  localizedWords,
  makeBankingKeys,
  setupErrorCode,
  type BankingApplication,
  type BankingSetup,
} from '../../api/bankingSetup';
import { featuresQuery, switchFeature, type FeatureList, type FeatureState } from '../../api/features';
import { hub } from '../../api/hub';
import { paths } from '../../app/links';
import { FieldProblem } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { refreshAbout } from '../../shared/AboutProvider';
import { useToast } from '../../shared/toast';
import { AssistantPage, AssistantProblem, FormSection, assistantErrorText } from '../settings/AssistantParts';
import { featuresCopy } from '../settings/copy';
import { featureErrorText } from '../settings/FeaturesScreen';
import { useServerRestart } from '../settings/ServerRestart';
import { ConnectBankDialog } from './ConnectBankDialog';
import { bankingSetupCopy as copy } from './setupCopy';
import './banking.css';

const FEATURE = 'banking';

/** A refusal of the setup routes in words: the hub's own `words` first, then its code. */
export function setupErrorText(error: unknown): string {
  const words = localizedWords(error);
  if (words) return words;
  switch (setupErrorCode(error)) {
    case 'invalid':
      return copy.error.invalid;
    case 'no_key':
      return copy.error.noKey;
    case 'bad_key':
      return copy.error.badKey;
    case 'not_available':
      return copy.notAvailable;
    case 'upstream':
      return copy.error.upstream;
    default:
      return assistantErrorText(error, copy.error.failed);
  }
}

function Step({ title, children, testId }: { title: string; children: ReactNode; testId: string }) {
  return (
    <FormSection title={title}>
      <div className="banking-setup__step" data-testid={testId}>
        {children}
      </div>
    </FormSection>
  );
}

function useCopy() {
  const toast = useToast();
  return async (text: string) => {
    try {
      await navigator.clipboard.writeText(text);
      toast.show({ text: copy.step2.copied });
    } catch {
      toast.show({ text: copy.step2.copyFailed });
    }
  };
}

export function BankingSetupScreen() {
  const queryClient = useQueryClient();
  const [restarting, setRestarting] = useState(false);
  const setupKey = bankingSetupQuery(hub).queryKey;
  const setup = useQuery(bankingSetupQuery(hub, restarting));
  const features = useQuery(featuresQuery(hub));
  const putSetup = (after: BankingSetup) => queryClient.setQueryData(setupKey, after);

  // The keys, made once when missing; the hub keeps those already set.
  const asked = useRef(false);
  const [making, setMaking] = useState(false);
  const [makeProblem, setMakeProblem] = useState<string | null>(null);
  useEffect(() => {
    const data = setup.data;
    if (!data || asked.current || !data.available || (data.key_set && data.store_key_set)) return;
    asked.current = true;
    setMaking(true);
    makeBankingKeys(hub)
      .then(putSetup)
      .catch((error: unknown) => setMakeProblem(setupErrorText(error)))
      .finally(() => setMaking(false));
  }, [setup.data]);

  // Back after the restart: the connector runs, and the app learns the feature is served.
  useEffect(() => {
    if (!restarting || !setup.data?.running) return;
    setRestarting(false);
    void refreshAbout(queryClient);
    void queryClient.invalidateQueries({ queryKey: featuresQuery(hub).queryKey });
  }, [restarting, setup.data?.running]);

  const data = setup.data;
  const feature = features.data?.features.find((f) => f.name === FEATURE);

  return (
    <AssistantPage title={copy.title}>
      <p className="t-secondary">{copy.intro}</p>
      {setup.error && !restarting ? <AssistantProblem text={setupErrorText(setup.error)} onRetry={() => void setup.refetch()} /> : null}
      {!setup.error && setup.isPending ? <p className="t-secondary">{copy.loading}</p> : null}
      {data && !data.available ? <AssistantProblem text={copy.notAvailable} /> : null}
      {data && data.available ? (
        <>
          {making ? (
            <p className="t-footnote t-secondary" role="status">
              {copy.making}
            </p>
          ) : null}
          {makeProblem ? <AssistantProblem text={makeProblem} /> : null}
          <ConsoleStep setup={data} />
          <RegisterStep setup={data} />
          <CheckStep
            setup={data}
            onChecked={putSetup}
            done={(application) => (
              <TurnOnStep
                setup={data}
                application={application}
                feature={feature}
                restart={features.data?.restart}
                restarting={restarting}
                onRestarting={() => setRestarting(true)}
              />
            )}
          />
          {data.running && !restarting ? <ConnectStep /> : null}
        </>
      ) : null}
    </AssistantPage>
  );
}

/** The console's own linking only activated the application: Lineup's consent is asked here,
 *  once, on the bank's page, which comes back to Bank accounts. */
function ConnectStep() {
  const [connecting, setConnecting] = useState(false);
  return (
    <Step title={copy.step5.title} testId="banking-setup-connect">
      <p className="t-subheadline">{copy.step5.body}</p>
      <button type="button" className="button button--primary banking-setup__action" onClick={() => setConnecting(true)}>
        {copy.step5.connect}
      </button>
      {connecting ? <ConnectBankDialog consentDays={null} onClose={() => setConnecting(false)} /> : null}
    </Step>
  );
}

function ConsoleStep({ setup }: { setup: BankingSetup }) {
  return (
    <Step title={copy.step1.title} testId="banking-setup-console">
      <p className="t-subheadline">{copy.step1.body}</p>
      {setup.console_url ? (
        <a className="button banking-setup__action" href={setup.console_url} target="_blank" rel="noopener noreferrer">
          {copy.step1.open}
        </a>
      ) : null}
    </Step>
  );
}

function RegisterStep({ setup }: { setup: BankingSetup }) {
  const copyText = useCopy();
  return (
    <Step title={copy.step2.title} testId="banking-setup-register">
      <p className="t-subheadline">{copy.step2.environment}</p>
      <p className="t-subheadline">{copy.step2.name}</p>
      {setup.redirect_url ? (
        <div className="banking-setup__value" data-testid="banking-setup-redirect">
          <p className="t-subheadline">{copy.step2.redirect}</p>
          <code className="banking-setup__code">{setup.redirect_url}</code>
          <button type="button" className="button button--plain" aria-label={copy.step2.copyRedirect} onClick={() => void copyText(setup.redirect_url!)}>
            {copy.step2.copy}
          </button>
        </div>
      ) : (
        <AssistantProblem text={copy.step2.noRedirect} />
      )}
      <div className="banking-setup__value" data-testid="banking-setup-certificate">
        <p className="t-subheadline">{copy.step2.certificate}</p>
        {setup.certificate ? (
          <>
            <pre className="banking-setup__code banking-setup__pem t-mono">{setup.certificate}</pre>
            <div className="banking-setup__actions">
              <a className="button" href={certificateHref(setup.certificate)} download={CERTIFICATE_FILE}>
                {copy.step2.download}
              </a>
              <button type="button" className="button button--plain" aria-label={copy.step2.copyCertificate} onClick={() => void copyText(setup.certificate!)}>
                {copy.step2.copy}
              </button>
            </div>
          </>
        ) : (
          <p className="t-footnote t-secondary">{copy.step2.noCertificate}</p>
        )}
      </div>
      <p className="t-footnote t-secondary">{copy.step2.production}</p>
    </Step>
  );
}

function CheckStep({
  setup,
  onChecked,
  done,
}: {
  setup: BankingSetup;
  onChecked: (setup: BankingSetup) => void;
  done: (application: BankingApplication | null) => ReactNode;
}) {
  const id = useId();
  const [appId, setAppId] = useState(setup.app_id ?? '');
  const [checking, setChecking] = useState(false);
  const [application, setApplication] = useState<BankingApplication | null>(null);
  const [problem, setProblem] = useState<string | null>(null);

  const check = async (event: FormEvent) => {
    event.preventDefault();
    const value = appId.trim();
    if (!value || checking) return;
    setChecking(true);
    setProblem(null);
    setApplication(null);
    try {
      const answer = await checkBankingApplication(hub, value);
      onChecked(answer.setup);
      setApplication(answer.application);
    } catch (error) {
      setProblem(setupErrorText(error));
    } finally {
      setChecking(false);
    }
  };

  const environment = application?.environment ? (copy.step3.environments[application.environment] ?? application.environment) : null;
  return (
    <>
      <Step title={copy.step3.title} testId="banking-setup-check">
        <form className="banking-setup__form" onSubmit={(e) => void check(e)} noValidate>
          <div className="field">
            <label className="field__label" htmlFor={id}>
              {copy.step3.label}
            </label>
            <div className="configure-secret">
              <input
                id={id}
                className="field__input"
                value={appId}
                placeholder={copy.step3.placeholder}
                autoCapitalize="off"
                autoComplete="off"
                spellCheck={false}
                aria-invalid={Boolean(problem)}
                onChange={(e) => {
                  setAppId(e.target.value);
                  setProblem(null);
                }}
              />
              <button type="submit" className="button button--primary" disabled={!appId.trim() || checking || !setup.key_set}>
                {checking ? copy.step3.checking : copy.step3.check}
              </button>
            </div>
            <FieldProblem text={problem} />
          </div>
        </form>
        {application ? (
          <div className="banking-setup__result" role="status" data-testid="banking-setup-application">
            <p className="t-headline" data-hub-content>
              {application.name && environment ? copy.step3.found(application.name, environment) : (application.name ?? copy.step3.unnamed)}
            </p>
            {!application.redirect_ok ? <p className="t-footnote banking-setup__warning">{copy.step3.redirectMissing}</p> : null}
            {!application.active ? <p className="t-footnote banking-setup__warning">{copy.step3.notActive}</p> : null}
            {application.active && application.redirect_ok ? <p className="t-footnote banking-setup__ok">{copy.step3.ready}</p> : null}
          </div>
        ) : null}
      </Step>
      {done(application)}
    </>
  );
}

function TurnOnStep({
  setup,
  application,
  feature,
  restart,
  restarting,
  onRestarting,
}: {
  setup: BankingSetup;
  application: BankingApplication | null;
  feature: FeatureState | undefined;
  restart: FeatureList['restart'];
  restarting: boolean;
  onRestarting: () => void;
}) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const [turning, setTurning] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const restartServer = useServerRestart({ onStarted: onRestarting });
  const on = feature?.on ?? false;
  // Shown once an active application answered, or when the feature is already on.
  if (!setup.running && !on && !application?.active) return null;

  const turnOn = async () => {
    setTurning(true);
    setProblem(null);
    try {
      const after = await switchFeature(hub, FEATURE, true);
      queryClient.setQueryData(featuresQuery(hub).queryKey, (old) =>
        old ? { ...old, features: old.features.map((f) => (f.name === after.name ? { ...f, ...after } : f)) } : old,
      );
      toast.show({ text: featuresCopy.turnedOn(after.label) });
      await refreshAbout(queryClient);
      void queryClient.invalidateQueries({ queryKey: featuresQuery(hub).queryKey });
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
        <p className="t-subheadline banking-setup__ok">{copy.step4.running}</p>
        <Link className="button banking-setup__action" to={paths.banking()}>
          {copy.step4.open}
        </Link>
      </>
    );
  } else if (!on) {
    body = (
      <>
        <p className="t-subheadline">{copy.step4.body}</p>
        <PendingButton className="button--primary banking-setup__action" onClick={() => void turnOn()} pending={turning} expecting="seconds">
          {turning ? copy.step4.turningOn : copy.step4.turnOn}
        </PendingButton>
      </>
    );
  } else if (restarting) {
    body = (
      <p className="t-subheadline" role="status">
        {copy.step4.waiting}
      </p>
    );
  } else {
    const canRestart = restart?.available !== false;
    body = (
      <div className="feature-restart" role="status" data-testid="banking-setup-restart">
        <span className="t-footnote">{canRestart ? copy.step4.restart : `${copy.step4.restart} ${featuresCopy.restart.manual}`}</span>
        {canRestart ? (
          <button type="button" className="button button--plain" onClick={restartServer.ask}>
            {featuresCopy.restart.action}
          </button>
        ) : null}
      </div>
    );
  }
  return (
    <Step title={copy.step4.title} testId="banking-setup-turn-on">
      {body}
      {problem ? <AssistantProblem text={problem} /> : null}
      {restartServer.dialog}
    </Step>
  );
}
