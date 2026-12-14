/**
 * Réglages › Appareils › Ajouter un ordinateur (feature `computers_setup`, docs/hub-api.md §8.11): a
 * name, then the one command the hub writes, with its code working once for 10 minutes, and the wait
 * until the computer checks in. A browser never sets up driving the sessions (`403
 * untrusted_pairing`): the page says where that is done.
 */

import { useEffect, useId, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router';
import { useQueryClient } from '@tanstack/react-query';
import { setupComputer, type ComputerSetup } from '../../../api/devices';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { paths } from '../../../app/links';
import { Icon } from '../../../design/Icon';
import { PendingButton } from '../../../design/PendingButton';
import { useNow } from '../../../shared/hooks';
import { useToast } from '../../../shared/toast';
import { copyText } from '../../sessions/queries';
import { COMPUTERS_KEY } from '../../sessions/computers/queries';
import { AssistantPage, AssistantProblem, FormSection, assistantErrorText } from '../AssistantParts';
import { devicesCopy as copy } from './copy';
import { arrivedUploader, remaining, snapshot, validMachine, type Snapshot } from './model';
import { DEVICES_KEY, readDevices, useDevices } from './queries';
import './devices.css';

const POLL_MS = 3_000;

/** The way back to the list, for the pages opened from it. */
export function backToDevices() {
  return { back: { to: paths.devices(), label: copy.title } };
}

/** A failure to prepare the command, in words. */
export function setupErrorText(error: unknown): string {
  if (isHubError(error) && error.body?.code === 'needs_https') return copy.wizard.needsHttps;
  return assistantErrorText(error, copy.wizard.failed);
}

interface Shown {
  setup: ComputerSetup;
  /** When the command was shown, and the devices as they were then. */
  since: Date;
  before: Snapshot;
}

export function AddComputerScreen() {
  const [params] = useSearchParams();
  const [name, setName] = useState(() => (params.get('machine') ?? '').toLowerCase());
  const [shown, setShown] = useState<Shown | null>(null);
  const [minting, setMinting] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const queryClient = useQueryClient();
  const nameId = useId();
  const ruleId = useId();
  const valid = validMachine(name);

  const mint = async (machine: string) => {
    setMinting(true);
    setProblem(null);
    try {
      const devices = await queryClient.fetchQuery({ queryKey: DEVICES_KEY, queryFn: readDevices, staleTime: 0 });
      const setup = await setupComputer(hub, { machine });
      setShown({ setup, since: new Date(), before: snapshot(devices) });
    } catch (error) {
      setProblem(setupErrorText(error));
    } finally {
      setMinting(false);
    }
  };

  return (
    <AssistantPage title={copy.add}>
      {shown ? (
        <CommandStep shown={shown} minting={minting} problem={problem} onRenew={() => void mint(shown.setup.machine)} />
      ) : (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            if (valid && !minting) void mint(name);
          }}
        >
          <FormSection footer={copy.wizard.driveNote}>
            <div className="form-field">
              <label htmlFor={nameId}>{copy.wizard.name}</label>
              <input
                id={nameId}
                className="form-input t-mono"
                value={name}
                placeholder={copy.wizard.placeholder}
                autoComplete="off"
                autoCapitalize="none"
                spellCheck={false}
                maxLength={40}
                autoFocus
                aria-invalid={name !== '' && !valid}
                aria-describedby={ruleId}
                onChange={(event) => setName(event.target.value.toLowerCase())}
              />
              <span id={ruleId} className={`t-footnote ${name !== '' && !valid ? 'field__error' : 't-secondary'}`}>
                {copy.wizard.nameRule}
              </span>
            </div>
          </FormSection>
          {problem ? <AssistantProblem text={problem} /> : null}
          <PendingButton type="submit" className="button--primary" pending={minting} disabled={!valid}>
            {copy.wizard.create}
          </PendingButton>
        </form>
      )}
    </AssistantPage>
  );
}

function CommandStep({ shown, minting, problem, onRenew }: { shown: Shown; minting: boolean; problem: string | null; onRenew: () => void }) {
  const { setup, since, before } = shown;
  const now = useNow(1_000);
  const devices = useDevices(POLL_MS);
  const queryClient = useQueryClient();
  const arrived = devices.data ? arrivedUploader(devices.data, setup.machine, before, since) : null;
  const announced = useRef(false);

  useEffect(() => {
    if (!arrived || announced.current) return;
    announced.current = true;
    void queryClient.invalidateQueries({ queryKey: COMPUTERS_KEY });
  }, [arrived, queryClient]);

  if (arrived) {
    return (
      <FormSection>
        <div className="assistant-row devices__connected" role="status">
          <Icon name="check" size={18} />
          <span className="assistant-row__text">
            <span className="t-headline">{copy.wizard.connected(setup.machine)}</span>
            <span className="t-subheadline t-secondary">{copy.wizard.connectedText}</span>
          </span>
        </div>
        <div className="assistant-row">
          <Link className="button button--primary" to={paths.computer(setup.machine)} state={backToDevices()}>
            {copy.wizard.done}
          </Link>
        </div>
      </FormSection>
    );
  }

  const left = remaining(new Date(setup.expires_at), now);
  return (
    <FormSection title={copy.wizard.command} footer={copy.wizard.needs}>
      <p className="assistant-row">{copy.wizard.steps(setup.machine)}</p>
      {left ? (
        <>
          <CopyLine line={setup.command} />
          <p className="assistant-row t-footnote t-secondary" aria-live="off">
            {copy.wizard.validFor(left)}
          </p>
        </>
      ) : (
        <div className="assistant-row">
          <span className="t-secondary">{copy.wizard.expired}</span>
          <PendingButton pending={minting} onClick={onRenew}>
            {copy.wizard.renew}
          </PendingButton>
        </div>
      )}
      {problem ? <AssistantProblem text={problem} onRetry={onRenew} /> : null}
      {left ? (
        <p className="assistant-row devices__waiting" role="status">
          <span className="pending-button__spinner" aria-hidden="true" />
          {copy.wizard.waiting(setup.machine)}
        </p>
      ) : null}
    </FormSection>
  );
}

/** A command in a mono block anyone can select, with its Copy. */
export function CopyLine({ line }: { line: string }) {
  const toast = useToast();
  return (
    <div className="assistant-row devices__line">
      <code className="t-mono devices__command" aria-label={copy.wizard.command}>
        {line}
      </code>
      <button
        type="button"
        className="button"
        onClick={async () => {
          const ok = await copyText(line);
          toast.show({ text: ok ? copy.wizard.copied : copy.wizard.copyFailed });
        }}
      >
        <Icon name="copy" size={14} />
        {copy.wizard.copy}
      </button>
    </div>
  );
}
