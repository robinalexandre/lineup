/**
 * Réglages › Appareils › a computer › Accounts (`computers_accounts`, docs/hub-api.md §8.27): the
 * accounts each agent has on that computer (each its own config home, declared on the computer),
 * the one the next runs use, whether each is signed in, and a switch from a trusted device. The
 * app sees an id, a label and a yes or no: never a path, an email or a token.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import {
  getAgentAccounts,
  refreshAgentAccounts,
  switchAgentAccount,
  type AccountEvent,
  type AccountRequest,
  type AgentAccount,
  type AgentAccounts,
  type AgentAccountsOfAgent,
} from '../../../api/agentAccounts';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { PendingButton } from '../../../design/PendingButton';
import { offers } from '../../../shared/assistant';
import { agoAge, parseInstant } from '../../../shared/format';
import { remoteErrorText } from '../../sessions/remote/model';
import { resetText } from '../../sessions/usage/model';
import { trusted } from '../../sessions/remote/queries';
import { AssistantProblem, FormSection } from '../AssistantParts';
import { agentAccountsCopy as copy } from './agentAccountsCopy';

const KEY = ['sessions', 'computers', 'agent-accounts'] as const;

export function agentAccountsOffered(): boolean {
  return offers('sessions') && offers('computers_accounts');
}

const waiting = (request: AccountRequest | undefined): boolean => request?.state === 'queued' || request?.state === 'sent';
const lastOf = (data: AgentAccounts, kind: string, target?: string): AccountRequest | undefined =>
  data.requests.find((request) => request.kind === kind && (target === undefined || request.target === target));

function useAgentAccounts(machine: string) {
  return useQuery<AgentAccounts>({
    queryKey: [...KEY, machine],
    enabled: agentAccountsOffered(),
    staleTime: 10_000,
    refetchInterval: (query) => (query.state.data?.requests.some((request) => waiting(request)) ? 3_000 : false),
    queryFn: ({ signal }) => getAgentAccounts(hub, machine, signal),
  });
}

function failureText(request: AccountRequest | undefined): string | null {
  if (!request || request.state === 'queued' || request.state === 'sent' || request.state === 'done') return null;
  const code = request.state === 'expired' ? 'expired' : (request.code ?? '');
  return copy.failures[code] ?? copy.failedFallback;
}

/** What an account is called: the label the user gave it, else the computer's own account's name, else its id. */
export function accountName(accounts: AgentAccount[], id: string | null): string {
  const found = accounts.find((account) => account.id === id);
  if (found) return found.label ?? copy.own;
  return id ?? '';
}

/** One line for an event of the automatic switch, named with the labels the user gave. */
export function eventText(event: AccountEvent, agents: AgentAccountsOfAgent[], now: Date): string | null {
  const at = parseInstant(event.at);
  const accounts = agents.find((a) => a.agent === event.agent)?.accounts ?? [];
  const agent = copy.names[event.agent ?? ''] ?? event.agent ?? '';
  const when = at ? agoAge(at, now) : '';
  if (event.kind === 'auto_switch') return copy.autoSwitch(when, agent, accountName(accounts, event.from), accountName(accounts, event.to));
  if (event.kind === 'no_account') return copy.noAccount(when, agent, accountName(accounts, event.from));
  return null;
}

export function AgentAccountsPanel({ machine, now }: { machine: string; now: Date }) {
  const queryClient = useQueryClient();
  const query = useAgentAccounts(machine);
  const [problem, setProblem] = useState<string | null>(null);
  if (!agentAccountsOffered()) return null;

  const reload = () => queryClient.invalidateQueries({ queryKey: [...KEY, machine] });
  const run = async (work: () => Promise<unknown>) => {
    setProblem(null);
    try {
      await work();
    } catch (error) {
      const code = isHubError(error) ? (error.body?.code as string | undefined) : undefined;
      setProblem((code && copy.failures[code]) || remoteErrorText(error));
    }
    await reload();
  };

  if (query.isPending) {
    return (
      <FormSection title={copy.title}>
        <p className="assistant-row t-secondary">{copy.loading}</p>
      </FormSection>
    );
  }
  if (query.isError) {
    return (
      <FormSection title={copy.title}>
        <AssistantProblem text={remoteErrorText(query.error)} />
      </FormSection>
    );
  }
  const data = query.data;
  const reported = parseInstant(data.reported_at);
  const canAsk = data.runner === 'ready';
  const several = data.agents.some((agent) => agent.accounts.length > 1);
  const notices = [data.runner === 'needs_update' ? copy.needsUpdate : null, data.runner === 'offline' ? copy.offline : null].filter(
    (line): line is string => line !== null,
  );
  const events = data.events.map((event) => eventText(event, data.agents, now)).filter((line): line is string => line !== null);

  return (
    <>
      <FormSection title={copy.title} footer={copy.footer}>
        {notices.map((line) => (
          <p key={line} className="assistant-row t-footnote t-secondary">
            {line}
          </p>
        ))}
        <p className="assistant-row t-footnote t-secondary">{reported ? copy.reported(agoAge(reported, now)) : copy.neverRead}</p>
        {reported && !several ? <p className="assistant-row t-secondary">{copy.single}</p> : null}
        {reported && data.auto !== null ? <p className="assistant-row t-footnote t-secondary">{data.auto ? copy.autoOn : copy.autoOff}</p> : null}
        {problem ? <AssistantProblem text={problem} /> : null}
        <div className="assistant-row devices__actions">
          <PendingButton pending={waiting(lastOf(data, 'scan'))} stage={copy.refreshing} disabled={!canAsk} onClick={() => void run(() => refreshAgentAccounts(hub, machine))}>
            {copy.refresh}
          </PendingButton>
        </div>
      </FormSection>
      {several
        ? data.agents.map((agent) => (
            <FormSection key={agent.agent} title={copy.agentTitle(copy.names[agent.agent] ?? agent.agent)}>
              {agent.accounts.map((account) => (
                <AccountRow
                  key={account.id}
                  account={account}
                  asked={lastOf(data, 'switch', `${agent.agent}:${account.id}`)}
                  canSwitch={canAsk}
                  now={now}
                  onUse={() => void run(() => trusted(() => switchAgentAccount(hub, machine, agent.agent, account.id)))}
                />
              ))}
            </FormSection>
          ))
        : null}
      {events.length > 0 ? (
        <FormSection title={copy.eventsTitle}>
          {events.map((line, index) => (
            <p key={index} className="assistant-row t-footnote">
              {line}
            </p>
          ))}
        </FormSection>
      ) : null}
    </>
  );
}

function AccountRow({
  account,
  asked,
  canSwitch,
  now,
  onUse,
}: {
  account: AgentAccount;
  asked: AccountRequest | undefined;
  canSwitch: boolean;
  now: Date;
  onUse: () => void;
}) {
  const until = parseInstant(account.limited_until);
  const signed = account.signed_in === true ? copy.signedIn : account.signed_in === false ? copy.signedOut : copy.signUnknown;
  const failed = failureText(asked);
  return (
    <div className="assistant-row">
      <span className="assistant-row__text">
        <span className="t-headline" data-hub-content>
          {account.label ?? copy.own}
        </span>
        <span className="t-subheadline t-secondary">
          {[signed, until && account.limited_until ? copy.limited(resetText(account.limited_until, now)) : null].filter(Boolean).join(' · ')}
        </span>
        {account.active ? <span className="t-footnote">{copy.active}</span> : null}
        {failed ? (
          <span className="t-footnote t-secondary" role="alert">
            {failed}
          </span>
        ) : null}
      </span>
      {account.active ? null : (
        <PendingButton pending={waiting(asked)} stage={copy.switching} disabled={!canSwitch} onClick={onUse}>
          {copy.use}
        </PendingButton>
      )}
    </div>
  );
}
