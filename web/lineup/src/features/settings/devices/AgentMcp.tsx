/**
 * Réglages › Appareils › a computer › MCP servers and skills (`computers_mcp`, docs/hub-api.md
 * §8.23): what Claude Code and Codex would load on that computer (the user's, each allowed
 * folder's and the plugins'), with where each comes from and a static health, and an off switch
 * for the runs the app starts (a trusted app, a computer that allows it).
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { checkMcpServer, getAgentMcp, refreshAgentMcp, setMcpServerOff, type AgentMcp, type McpRequest, type McpServer, type McpSkill } from '../../../api/agentMcp';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { PendingButton } from '../../../design/PendingButton';
import { offers } from '../../../shared/assistant';
import { agoAge, parseInstant } from '../../../shared/format';
import { remoteErrorText } from '../../sessions/remote/model';
import { trusted } from '../../sessions/remote/queries';
import { AssistantProblem, FormSection } from '../AssistantParts';
import { agentMcpCopy as copy } from './agentMcpCopy';

const KEY = ['sessions', 'computers', 'agent-mcp'] as const;

export function agentMcpOffered(): boolean {
  return offers('sessions') && offers('computers_mcp');
}

const waiting = (request: McpRequest | undefined): boolean => request?.state === 'queued' || request?.state === 'sent';
const lastOf = (data: AgentMcp, kind: string, target?: string): McpRequest | undefined =>
  data.requests.find((request) => request.kind === kind && (target === undefined || request.target === target));
const targetOf = (server: McpServer, off: boolean): string => `${server.agent}:${server.name}:${off ? 'off' : 'on'}`;

function useAgentMcp(machine: string) {
  return useQuery<AgentMcp>({
    queryKey: [...KEY, machine],
    enabled: agentMcpOffered(),
    staleTime: 10_000,
    refetchInterval: (query) => (query.state.data?.requests.some((request) => waiting(request)) ? 3_000 : false),
    queryFn: ({ signal }) => getAgentMcp(hub, machine, signal),
  });
}

function failureText(request: McpRequest | undefined): string | null {
  if (!request || request.state === 'queued' || request.state === 'sent' || request.state === 'done') return null;
  const code = request.state === 'expired' ? 'expired' : (request.code ?? '');
  return copy.failures[code] ?? copy.failedFallback;
}

/** The groups of one agent in the order they read: yours, then each folder, then the plugins. */
export function scopeGroups<T extends { scope: string; folder: string | null }>(items: T[]): { label: string; items: T[] }[] {
  const keys: string[] = [];
  for (const item of items) {
    const key = item.scope === 'project' ? `project:${item.folder ?? ''}` : item.scope;
    if (!keys.includes(key)) keys.push(key);
  }
  const rank = (key: string) => (key === 'user' ? 0 : key === 'plugin' ? 2 : 1);
  keys.sort((a, b) => rank(a) - rank(b) || a.localeCompare(b));
  return keys.map((key) => ({
    label: key === 'user' ? copy.scope.user : key === 'plugin' ? copy.scope.plugin : copy.scope.project(key.slice('project:'.length)),
    items: items.filter((item) => (item.scope === 'project' ? `project:${item.folder ?? ''}` : item.scope) === key),
  }));
}

export function AgentMcpPanel({ machine, now }: { machine: string; now: Date }) {
  const queryClient = useQueryClient();
  const query = useAgentMcp(machine);
  const [problem, setProblem] = useState<string | null>(null);
  if (!agentMcpOffered()) return null;

  const reload = () => queryClient.invalidateQueries({ queryKey: [...KEY, machine] });
  const run = async (work: () => Promise<unknown>) => {
    setProblem(null);
    try {
      await work();
    } catch (error) {
      const code = isHubError(error) ? error.body?.code : undefined;
      setProblem(code === 'mcp_set_off' ? copy.failures.set_off! : code === 'health_off' ? copy.failures.probe_off! : remoteErrorText(error));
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
  const canSet = canAsk && data.allow !== 'off';
  const notices = [
    data.runner === 'needs_update' ? copy.needsUpdate : null,
    data.runner === 'offline' ? copy.offline : null,
    data.allow === 'off' ? copy.switchOff : null,
    data.probe === 'off' ? copy.checkOff : null,
    data.truncated ? copy.truncated : null,
  ].filter((line): line is string => line !== null);
  const agents = [...new Set([...data.servers.map((s) => s.agent), ...data.skills.map((s) => s.agent)])].sort();

  return (
    <>
      <FormSection title={copy.title} footer={copy.footer}>
        {notices.map((line) => (
          <p key={line} className="assistant-row t-footnote t-secondary">
            {line}
          </p>
        ))}
        <p className="assistant-row t-footnote t-secondary">{reported ? copy.reported(agoAge(reported, now)) : copy.neverRead}</p>
        {reported && agents.length === 0 ? <p className="assistant-row t-secondary">{copy.noneFound}</p> : null}
        {problem ? <AssistantProblem text={problem} /> : null}
        <div className="assistant-row devices__actions">
          <PendingButton pending={waiting(lastOf(data, 'scan'))} stage={copy.refreshing} disabled={!canAsk} onClick={() => void run(() => refreshAgentMcp(hub, machine))}>
            {copy.refresh}
          </PendingButton>
        </div>
      </FormSection>
      {agents.map((agent) => (
        <AgentGroup
          key={agent}
          agent={agent}
          servers={data.servers.filter((s) => s.agent === agent)}
          skills={data.skills.filter((s) => s.agent === agent)}
          data={data}
          canSet={canSet}
          canCheck={canAsk && data.probe !== 'off'}
          onSet={(server, off) => void run(() => trusted(() => setMcpServerOff(hub, machine, server.agent, server.name, off)))}
          onCheck={(server) => void run(() => trusted(() => checkMcpServer(hub, machine, server)))}
        />
      ))}
    </>
  );
}

function AgentGroup({
  agent,
  servers,
  skills,
  data,
  canSet,
  canCheck,
  onSet,
  onCheck,
}: {
  agent: string;
  servers: McpServer[];
  skills: McpSkill[];
  data: AgentMcp;
  canSet: boolean;
  canCheck: boolean;
  onSet: (server: McpServer, off: boolean) => void;
  onCheck: (server: McpServer) => void;
}) {
  return (
    <FormSection title={copy.agentTitle(copy.names[agent] ?? agent)}>
      {servers.length > 0 ? (
        <p className="assistant-row t-subheadline t-secondary">{copy.servers}</p>
      ) : null}
      {scopeGroups(servers).map((group) => (
        <div key={group.label}>
          <p className="assistant-row t-footnote t-secondary">{group.label}</p>
          {group.items.map((server) => {
            const asked = lastOf(data, 'set', targetOf(server, !server.off));
            const probed = lastOf(data, 'health', `${server.agent}:${server.folder ?? '-'}:${server.name}`);
            return (
              <div key={`${server.scope}:${server.folder ?? ''}:${server.name}`} className="assistant-row">
                <span className="assistant-row__text">
                  <span className="t-headline" data-hub-content>
                    {server.name}
                  </span>
                  <span className="t-subheadline t-secondary">
                    {[server.transport, copy.health[server.health], server.origin ? copy.origin(server.origin) : null].filter(Boolean).join(' · ')}
                  </span>
                  {server.off ? <span className="t-footnote">{copy.off}</span> : null}
                  {server.checked ? <span className="t-footnote">{copy.checked[server.checked.state]}</span> : null}
                  {failureText(asked) || failureText(probed) ? (
                    <span className="t-footnote t-secondary" role="alert">
                      {failureText(asked) ?? failureText(probed)}
                    </span>
                  ) : null}
                </span>
                <PendingButton pending={waiting(probed)} stage={copy.checking} disabled={!canCheck} onClick={() => onCheck(server)}>
                  {copy.check}
                </PendingButton>
                <PendingButton pending={waiting(asked)} stage={copy.working} disabled={!canSet} onClick={() => onSet(server, !server.off)}>
                  {server.off ? copy.turnOn : copy.turnOff}
                </PendingButton>
              </div>
            );
          })}
        </div>
      ))}
      {skills.length > 0 ? <p className="assistant-row t-subheadline t-secondary">{copy.skills}</p> : null}
      {scopeGroups(skills).map((group) => (
        <p key={group.label} className="assistant-row t-footnote">
          <span className="t-secondary">{group.label}: </span>
          <span data-hub-content>{group.items.map((skill) => skill.name).join(', ')}</span>
        </p>
      ))}
    </FormSection>
  );
}
