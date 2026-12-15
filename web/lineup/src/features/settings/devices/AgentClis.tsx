/**
 * Réglages › Appareils › a computer › Agents (`computers_clis`, docs/hub-api.md §8.18): the agent
 * programs its runner found with their version, the latest one, whether each is signed in (yes or
 * no) and what each can do from the app; "Update" runs the agent's own update command (a trusted
 * app, a computer that allows it); "Run checks" and the runner's redacted connection log.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { getAgentClis, readConnectionLog, refreshAgentClis, runDoctor, updateAgentCli, type AgentCli, type AgentClis, type CliRequest, type DoctorCheck } from '../../../api/agentClis';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { ConfirmDialog } from '../../../design/Dialog';
import { PendingButton } from '../../../design/PendingButton';
import { offers } from '../../../shared/assistant';
import { agoAge, parseInstant } from '../../../shared/format';
import { remoteErrorText } from '../../sessions/remote/model';
import { trusted } from '../../sessions/remote/queries';
import { AssistantProblem, FormSection } from '../AssistantParts';
import { agentClisCopy as copy } from './agentClisCopy';

const KEY = ['sessions', 'computers', 'agent-clis'] as const;

export function agentClisOffered(): boolean {
  return offers('sessions') && offers('computers_clis');
}

const waiting = (request: CliRequest | undefined): boolean => request?.state === 'queued' || request?.state === 'sent';
const lastOf = (data: AgentClis, kind: string, target?: string): CliRequest | undefined =>
  data.requests.find((request) => request.kind === kind && (target === undefined || request.target === target));

function useAgentClis(machine: string) {
  return useQuery<AgentClis>({
    queryKey: [...KEY, machine],
    enabled: agentClisOffered(),
    staleTime: 10_000,
    refetchInterval: (query) => (query.state.data?.requests.some((request) => waiting(request)) ? 3_000 : false),
    queryFn: ({ signal }) => getAgentClis(hub, machine, signal),
  });
}

function failureText(request: CliRequest | undefined): string | null {
  if (!request || request.state === 'queued' || request.state === 'sent' || request.state === 'done') return null;
  const code = request.state === 'expired' ? 'expired' : (request.code ?? '');
  return copy.failures[code] ?? copy.failedFallback;
}

export function checkLine(check: DoctorCheck): string {
  const subject = check.subject ?? '';
  const [repo = '', tool = ''] = subject.split(':');
  switch (check.id) {
    case 'git':
      return copy.labels.git();
    case 'disk':
      return copy.labels.disk(check.value);
    case 'agent_signed_in':
      return copy.labels.agent_signed_in(copy.names[subject] ?? subject);
    case 'tool':
      return copy.labels.tool(repo, tool);
    default:
      return copy.labels.setup_script(subject);
  }
}

export function fixLine(check: DoctorCheck): string | null {
  if (check.status === 'ok') return null;
  const subject = check.subject ?? '';
  switch (check.id) {
    case 'git':
      return copy.fixes.git;
    case 'disk':
      return copy.fixes.disk;
    case 'agent_signed_in':
      return copy.fixes.agent_signed_in(subject);
    case 'tool':
      return copy.fixes.tool(subject.split(':')[1] ?? subject);
    case 'setup_script':
      return copy.fixes.setup_script;
    default:
      return null;
  }
}

export function AgentCliPanel({ machine, now }: { machine: string; now: Date }) {
  const queryClient = useQueryClient();
  const query = useAgentClis(machine);
  const [asking, setAsking] = useState<AgentCli | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [logOpen, setLogOpen] = useState(false);
  if (!agentClisOffered()) return null;

  const reload = () => queryClient.invalidateQueries({ queryKey: [...KEY, machine] });
  const run = async (work: () => Promise<unknown>) => {
    setProblem(null);
    try {
      await work();
    } catch (error) {
      setProblem((isHubError(error) && error.body?.code === 'cli_update_off') ? copy.failures.update_off! : remoteErrorText(error));
    }
    await reload();
  };

  if (query.isPending) return <FormSection title={copy.title}><p className="assistant-row t-secondary">{copy.loading}</p></FormSection>;
  if (query.isError) return <FormSection title={copy.title}><AssistantProblem text={remoteErrorText(query.error)} /></FormSection>;
  const data = query.data;
  const reported = parseInstant(data.reported_at);
  const checked = parseInstant(data.checked_at);
  const canAsk = data.runner === 'ready';
  const scanning = waiting(lastOf(data, 'scan'));
  const checking = waiting(lastOf(data, 'doctor'));
  const reading = waiting(lastOf(data, 'log'));
  const notices = [
    data.runner === 'needs_update' ? copy.needsUpdate : null,
    data.runner === 'offline' ? copy.offline : null,
    data.update === 'off' ? copy.updatesOff : null,
    data.auto === 'on' ? copy.auto : null,
  ].filter((line): line is string => line !== null);

  return (
    <>
      <FormSection title={copy.title} footer={copy.footer}>
        {notices.map((line) => (
          <p key={line} className="assistant-row t-footnote t-secondary">
            {line}
          </p>
        ))}
        <p className="assistant-row t-footnote t-secondary">{reported ? copy.reported(agoAge(reported, now)) : copy.neverRead}</p>
        {data.clis.map((cli) => (
          <CliRow key={cli.id} cli={cli} data={data} canUpdate={canAsk && data.update !== 'off'} onUpdate={() => setAsking(cli)} />
        ))}
        {problem ? <AssistantProblem text={problem} /> : null}
        <div className="assistant-row devices__actions">
          <PendingButton pending={scanning} stage={copy.refreshing} disabled={!canAsk} onClick={() => void run(() => refreshAgentClis(hub, machine))}>
            {copy.refresh}
          </PendingButton>
          <PendingButton pending={checking} expecting="long" stage={copy.doctoring} disabled={!canAsk} onClick={() => void run(() => runDoctor(hub, machine))}>
            {copy.doctor}
          </PendingButton>
        </div>
      </FormSection>
      {data.checks.length > 0 ? (
        <FormSection title={copy.checksTitle} footer={checked ? copy.checkedAt(agoAge(checked, now)) : undefined}>
          <ul className="devices__list">
            {data.checks.map((check) => (
              <li key={`${check.id}:${check.subject ?? ''}`} className="assistant-row">
                <span className="assistant-row__text">
                  <span>
                    <span aria-hidden="true">{check.status === 'ok' ? '✓' : check.status === 'warn' ? '!' : '✕'} </span>
                    {checkLine(check)}
                  </span>
                  {fixLine(check) ? <span className="t-subheadline t-secondary">{fixLine(check)}</span> : null}
                </span>
              </li>
            ))}
          </ul>
          {data.checks.every((check) => check.status === 'ok') ? <p className="assistant-row t-secondary">{copy.allGood}</p> : null}
        </FormSection>
      ) : null}
      <FormSection footer={logOpen ? copy.logHint : undefined}>
        <div className="assistant-row devices__actions">
          <PendingButton
            pending={reading}
            disabled={!canAsk && !logOpen}
            onClick={() => {
              const next = !logOpen;
              setLogOpen(next);
              if (next) void run(() => readConnectionLog(hub, machine));
            }}
          >
            {logOpen ? copy.hideLog : copy.showLog}
          </PendingButton>
        </div>
        {logOpen ? (
          <pre className="t-footnote t-mono" aria-label={copy.logTitle}>
            {data.log.length > 0 ? data.log.join('\n') : copy.logEmpty}
          </pre>
        ) : null}
      </FormSection>
      {asking ? (
        <ConfirmDialog
          title={copy.updateAsk(copy.names[asking.id] ?? asking.id)}
          message={copy.updateText}
          confirm={copy.update}
          cancel={copy.cancel}
          onConfirm={() => {
            const agent = asking.id;
            setAsking(null);
            void run(() => trusted(() => updateAgentCli(hub, machine, agent)));
          }}
          onCancel={() => setAsking(null)}
        />
      ) : null}
    </>
  );
}

function CliRow({ cli, data, canUpdate, onUpdate }: { cli: AgentCli; data: AgentClis; canUpdate: boolean; onUpdate: () => void }) {
  const name = copy.names[cli.id] ?? cli.id;
  const updating = waiting(lastOf(data, 'update', cli.id));
  const failed = failureText(lastOf(data, 'update', cli.id));
  const state = cli.installed
    ? [
        cli.version ? copy.version(cli.version) : copy.versionUnknown,
        cli.outdated === true && cli.latest ? copy.latest(cli.latest) : null,
        cli.outdated === true ? copy.behind : cli.outdated === false ? copy.upToDate : null,
        cli.signed_in === true ? copy.signedIn : cli.signed_in === false ? copy.signedOut : copy.signInUnknown,
      ]
    : [copy.notInstalled];
  const abilities = cli.supports.map((key) => copy.abilities[key]).filter((label): label is string => Boolean(label));
  return (
    <div className="assistant-row">
      <span className="assistant-row__text">
        <span className="t-headline">{name}</span>
        <span className="t-subheadline t-secondary">{state.filter(Boolean).join(' · ')}</span>
        {abilities.length > 0 ? <span className="t-footnote t-secondary">{copy.can(abilities.join(', '))}</span> : null}
        {cli.installed && !cli.can_update ? <span className="t-footnote t-secondary">{copy.noUpdateCommand}</span> : null}
        {failed ? <span className="t-footnote t-secondary" role="alert">{failed}</span> : null}
        {lastOf(data, 'update', cli.id)?.state === 'done' ? <span className="t-footnote" role="status">{copy.updated}</span> : null}
      </span>
      {cli.installed && cli.can_update ? (
        <PendingButton pending={updating} expecting="long" stage={copy.updating} disabled={!canUpdate} onClick={onUpdate}>
          {copy.update}
        </PendingButton>
      ) : null}
    </div>
  );
}
