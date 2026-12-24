/**
 * The sheet that connects a bank (docs/hub-api.md §41): a country, a bank found by its name,
 * personal or business when the bank asks, then the bank's own consent page in this tab. The
 * hub sends the browser back here with `?flow=<id>`: `BankFlowDialog` reads the flow until it
 * ends. A renewal skips the search: the bank and the country come from the connection.
 */

import { useQuery } from '@tanstack/react-query';
import { useEffect, useId, useRef, useState } from 'react';
import {
  FLOW_POLL_MS,
  banksQuery,
  browser,
  cancelBankFlow,
  connectBank,
  getBankFlow,
  lastCountry,
  suggestedCountry,
  type Bank,
  type BankFlow,
  type Connection,
  type PsuType,
} from '../../api/banking';
import { hub } from '../../api/hub';
import { Dialog, FieldProblem } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { locale } from '../../shared/i18n';
import { FormSection } from '../settings/AssistantParts';
import { bankingCopy as copy } from './copy';
import { bankingErrorText } from './errors';

/** The countries whose banks a PSD2 aggregator serves (the EEA and the United Kingdom). */
const COUNTRIES = [
  'AT', 'BE', 'BG', 'HR', 'CY', 'CZ', 'DK', 'EE', 'FI', 'FR', 'DE', 'GR', 'HU', 'IS', 'IE', 'IT',
  'LV', 'LI', 'LT', 'LU', 'MT', 'NL', 'NO', 'PL', 'PT', 'RO', 'SK', 'SI', 'ES', 'SE', 'GB',
];

function countryNames(): { code: string; name: string }[] {
  let names: Intl.DisplayNames | null = null;
  try {
    names = new Intl.DisplayNames([locale()], { type: 'region' });
  } catch {
    names = null;
  }
  return COUNTRIES.map((code) => ({ code, name: names?.of(code) ?? code })).sort((a, b) => a.name.localeCompare(b.name, locale()));
}

function useDebounced(value: string, ms: number): string {
  const [debounced, setDebounced] = useState(value);
  useEffect(() => {
    const timer = setTimeout(() => setDebounced(value), ms);
    return () => clearTimeout(timer);
  }, [value, ms]);
  return debounced;
}

export function ConnectBankDialog({
  renewing,
  consentDays,
  onClose,
}: {
  /** The connection to renew; none connects a new bank. */
  renewing?: Connection | null;
  consentDays: number | null;
  onClose: () => void;
}) {
  const countryId = useId();
  const searchId = useId();
  const suggested = suggestedCountry();
  const [country, setCountry] = useState(renewing?.country || (COUNTRIES.includes(suggested) ? suggested : 'FR'));
  const [words, setWords] = useState('');
  const q = useDebounced(words.trim(), 250);
  const [bank, setBank] = useState<Bank | null>(null);
  const [psuType, setPsuType] = useState<PsuType>('personal');
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const banks = useQuery({ ...banksQuery(hub, country, q), enabled: !renewing, retry: false });

  const chosenBank = renewing ? renewing.bank : bank?.name;
  const asksType = !renewing && (bank?.psu_types.length ?? 0) > 1;

  const start = async () => {
    if (!chosenBank) return;
    setProblem(null);
    setBusy(true);
    try {
      const flow = await connectBank(hub, {
        bank: chosenBank,
        country,
        ...(asksType ? { psu_type: psuType } : {}),
        ...(renewing ? { renews: renewing.id } : {}),
      });
      if (!flow.authorize_url) throw new Error('No consent page.');
      if (!renewing) lastCountry.set(country);
      browser.go(flow.authorize_url);
      // The tab is leaving: the button stays disabled until the bank's page replaces it.
    } catch (error) {
      setProblem(bankingErrorText(error));
      setBusy(false);
    }
  };

  const footer = (
    <>
      <button type="button" className="button" onClick={onClose} disabled={busy}>
        {commonCopy.cancel}
      </button>
      <PendingButton className="button--primary banking__go" onClick={() => void start()} pending={busy} expecting="seconds" disabled={!chosenBank && !busy}>
        {busy ? copy.sheet.connecting : copy.sheet.connect}
      </PendingButton>
    </>
  );

  if (renewing) {
    return (
      <Dialog title={copy.sheet.renewTitle(renewing.bank)} onClose={onClose} footer={footer}>
        <div className="dialog-form">
          <p className="t-secondary">{copy.sheet.renewFooter(consentDays ?? 90)}</p>
          <FieldProblem text={problem} />
        </div>
      </Dialog>
    );
  }

  return (
    <Dialog title={copy.sheet.title} onClose={onClose} footer={footer}>
      <div className="dialog-form">
        <FormSection>
          <div className="form-row">
            <label htmlFor={countryId}>{copy.sheet.country}</label>
            <select
              id={countryId}
              className="assistant__select"
              value={country}
              onChange={(event) => {
                setCountry(event.target.value);
                setBank(null);
              }}
            >
              {countryNames().map((entry) => (
                <option key={entry.code} value={entry.code}>
                  {entry.name}
                </option>
              ))}
            </select>
          </div>
          <div className="form-field">
            <label className="t-footnote t-secondary" htmlFor={searchId}>
              {copy.sheet.bank}
            </label>
            <input
              id={searchId}
              className="form-input"
              type="search"
              value={words}
              placeholder={copy.sheet.search}
              autoComplete="off"
              spellCheck={false}
              data-autofocus
              onChange={(event) => {
                setWords(event.target.value);
                setBank(null);
              }}
            />
          </div>
        </FormSection>
        {banks.error ? <FieldProblem text={bankingErrorText(banks.error)} /> : null}
        {!banks.error && banks.isPending ? (
          <p className="t-footnote t-secondary" role="status">
            {copy.sheet.searching}
          </p>
        ) : null}
        {banks.data && !bank ? (
          <FormSection footer={banks.data.length === 0 ? (q ? copy.sheet.noBank : copy.sheet.noBankInCountry) : undefined}>
            <div className="banking__banks">
              {banks.data.map((entry) => (
                <button
                  key={entry.name}
                  type="button"
                  className="form-row banking__bank"
                  onClick={() => {
                    setBank(entry);
                    setPsuType(entry.psu_types[0] ?? 'personal');
                  }}
                >
                  <BankName bank={entry} />
                </button>
              ))}
            </div>
          </FormSection>
        ) : null}
        {bank ? (
          <FormSection title={copy.sheet.bank} footer={copy.sheet.footer}>
            <div className="form-row banking__bank banking__bank--chosen">
              <BankName bank={bank} />
              <button type="button" className="button button--plain" onClick={() => setBank(null)}>
                {copy.sheet.back}
              </button>
            </div>
            {asksType ? (
              <div className="form-row" role="radiogroup" aria-label={copy.sheet.psuType}>
                <span>{copy.sheet.psuType}</span>
                <span className="form-row__end banking__types">
                  {bank.psu_types.map((type) => (
                    <label key={type}>
                      <input type="radio" name="banking-psu-type" checked={psuType === type} onChange={() => setPsuType(type)} />
                      {copy.sheet[type]}
                    </label>
                  ))}
                </span>
              </div>
            ) : null}
          </FormSection>
        ) : null}
        <FieldProblem text={problem} />
      </div>
    </Dialog>
  );
}

function BankName({ bank }: { bank: Bank }) {
  const notes = [bank.beta ? copy.sheet.beta : null, bank.max_consent_days ? copy.sheet.consentDays(bank.max_consent_days) : null].filter(
    (note): note is string => note !== null,
  );
  return (
    <span className="banking__bank-name">
      {bank.logo ? <img className="banking__logo" src={bank.logo} alt="" loading="lazy" /> : <span className="banking__logo banking__logo--none" aria-hidden />}
      <span className="assistant-row__text">
        <span className="t-headline" data-hub-content>
          {bank.name}
        </span>
        {notes.length ? <span className="t-footnote t-secondary">{notes.join(' · ')}</span> : null}
      </span>
    </span>
  );
}

/** A flow read again every 3 s while the bank has not answered. */
function useBankFlow(id: string) {
  const [flow, setFlow] = useState<BankFlow | null>(null);
  const [lost, setLost] = useState<unknown>(null);
  useEffect(() => {
    let stopped = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const read = async () => {
      try {
        const next = await getBankFlow(hub, id);
        if (stopped) return;
        setLost(null);
        setFlow(next);
        if (next.status === 'waiting') timer = setTimeout(() => void read(), FLOW_POLL_MS);
      } catch (error) {
        if (!stopped) setLost(error);
      }
    };
    void read();
    return () => {
      stopped = true;
      if (timer) clearTimeout(timer);
    };
  }, [id]);
  return { flow, lost };
}

/** Back from the bank's page with `?flow=`: the hub finishes the consent, read here until it ends. */
export function BankFlowDialog({ flowId, onClose, onDone }: { flowId: string; onClose: () => void; onDone: (connection: Connection) => void }) {
  const { flow, lost } = useBankFlow(flowId);
  const told = useRef(false);
  const [givingUp, setGivingUp] = useState(false);

  useEffect(() => {
    if (flow?.status === 'done' && flow.connection && !told.current) {
      told.current = true;
      onDone(flow.connection);
    }
  }, [flow, onDone]);

  const giveUp = async () => {
    setGivingUp(true);
    await cancelBankFlow(hub, flowId).catch(() => undefined);
    onClose();
  };

  const waiting = !lost && (!flow || flow.status === 'waiting');
  let body: React.ReactNode;
  if (lost) body = <FieldProblem text={copy.flow.lost} />;
  else if (!flow || flow.status === 'waiting') {
    body = (
      <p className="t-secondary" role="status">
        {copy.flow.waiting}
      </p>
    );
  } else if (flow.status === 'done') {
    body = (
      <p role="status">
        {copy.flow.done(flow.connection?.bank || flow.bank)} {flow.connection ? copy.flow.doneAccounts(flow.connection.accounts.length) : ''}
      </p>
    );
  } else if (flow.status === 'failed') body = <FieldProblem text={flow.error ?? copy.flow.failed} />;
  else body = <FieldProblem text={copy.flow[flow.status]} />;

  return (
    <Dialog
      title={copy.flow.title}
      onClose={onClose}
      footer={
        waiting ? (
          <PendingButton className="button--destructive" onClick={() => void giveUp()} pending={givingUp} expecting="seconds">
            {copy.flow.giveUp}
          </PendingButton>
        ) : (
          <button type="button" className="button" onClick={onClose}>
            {copy.flow.close}
          </button>
        )
      }
    >
      <div className="dialog-form">{body}</div>
    </Dialog>
  );
}
