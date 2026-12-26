/**
 * Réglages › Connected tools (docs/hub-api.md §39): what a tool asks to send, with its exact text,
 * to allow or refuse; the tools connected, their rights and history; and a new one. Its token is
 * held by this screen only until the user says they copied it.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState, type FormEvent } from 'react';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import {
  answerToolRequest,
  createTool,
  revokeTool,
  toolCallsQuery,
  toolRequestsKey,
  toolRequestsQuery,
  toolsKey,
  toolsQuery,
  type ConnectedTool,
  type ConnectedTools,
  type ToolRequest,
  type ToolScope,
} from '../../api/mcp';
import { ConfirmDialog, FieldProblem } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { agoAge, clock, parseInstant, shortDate } from '../../shared/format';
import { useToast } from '../../shared/toast';
import { trusted } from '../sessions/remote/queries';
import { AssistantPage, AssistantProblem, FormSection, SwitchRow, assistantErrorText } from '../settings/AssistantParts';
import { agentName } from '../sessions/remote/model';
import { connectCommands } from './connectCommands';
import { toolsCopy as copy } from './copy';
import './tools.css';

const DAYS = [7, 30, 90, 180, 365];

function problemText(error: unknown): string {
  const code = isHubError(error) ? error.body?.code : undefined;
  if (typeof code === 'string' && copy.trust[code]) return copy.trust[code];
  if (code === 'too_many') return copy.add.tooMany;
  if (code === 'answered' || code === 'expired') return copy.requests.over;
  if (code === 'canceled' || code === 'not_available') return copy.requests.gone;
  return assistantErrorText(error, copy.off);
}

export function ToolsScreen() {
  const queryClient = useQueryClient();
  const tools = useQuery(toolsQuery(hub));
  const requests = useQuery(toolRequestsQuery(hub));
  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: toolsKey });
    void queryClient.invalidateQueries({ queryKey: toolRequestsKey });
    void queryClient.invalidateQueries({ queryKey: ['overview'] });
  };
  const waiting = requests.data?.requests.filter((request) => request.state === 'pending') ?? [];
  return (
    <AssistantPage title={copy.title}>
      <p className="t-secondary">{copy.subtitle}</p>
      {tools.isPending ? <p className="t-secondary">{copy.loading}</p> : null}
      {tools.isError ? <AssistantProblem text={problemText(tools.error)} onRetry={() => void tools.refetch()} /> : null}
      {requests.isError && !tools.isError ? (
        <AssistantProblem text={problemText(requests.error)} onRetry={() => void requests.refetch()} />
      ) : null}
      {waiting.length > 0 ? (
        <div className="settings__group">
          <h2 className="t-section-header">{copy.requests.title}</h2>
          {waiting.map((request) => (
            <RequestCard key={request.id} request={request} onAnswered={refresh} />
          ))}
        </div>
      ) : null}
      {tools.data ? (
        <>
          <div className="settings__group">
            <h2 className="t-section-header">{copy.tools.title}</h2>
            {tools.data.tokens.length === 0 ? <p className="t-secondary">{copy.tools.empty}</p> : null}
            {tools.data.tokens.map((tool) => (
              <ToolCard key={tool.id} tool={tool} onChange={refresh} />
            ))}
          </div>
          <AddTool tools={tools.data} onAdded={refresh} />
        </>
      ) : null}
    </AssistantPage>
  );
}

function RequestCard({ request, onAnswered }: { request: ToolRequest; onAnswered: () => void }) {
  const toast = useToast();
  const [problem, setProblem] = useState('');
  const answer = useMutation({
    mutationFn: (decision: 'allow' | 'deny') =>
      decision === 'allow'
        ? trusted(() => answerToolRequest(hub, request, 'allow'))
        : answerToolRequest(hub, request, 'deny'),
    onSuccess: ({ request: after }) => {
      if (after.state === 'sent') toast.show({ text: copy.requests.sent });
      else if (after.state === 'denied') toast.show({ text: copy.requests.denied });
      else toast.show({ text: copy.requests.failed(after.detail ?? '') });
      onAnswered();
    },
    onError: (error) => setProblem(problemText(error)),
  });
  const until = parseInstant(request.expires_at);
  const { session } = request;
  return (
    <section className="settings__card" data-testid={`tool-request-${request.id}`}>
      <h3 className="t-headline">{copy.requests.asks(request.name)}</h3>
      <p className="t-subheadline t-secondary">
        {session.title && session.machine ? copy.requests.to(session.title, session.machine) : copy.requests.toUnknown}
        {until ? ` · ${copy.requests.until(clock(until))}` : ''}
      </p>
      {/* As plain text, line breaks kept and scrolling when long: what the user reads is what leaves. */}
      <blockquote className="tool-request__text" tabIndex={0}>
        {request.text}
      </blockquote>
      <p className="t-footnote t-secondary">{copy.requests.note}</p>
      {problem ? <AssistantProblem text={problem} /> : null}
      <div className="assistant-row__actions">
        <PendingButton pending={answer.isPending && answer.variables === 'deny'} expecting="seconds" disabled={answer.isPending && answer.variables !== 'deny'} onClick={() => answer.mutate('deny')}>
          {copy.requests.deny}
        </PendingButton>
        <PendingButton
          className="button--primary"
          pending={answer.isPending && answer.variables === 'allow'}
          expecting="seconds"
          disabled={!session.title || (answer.isPending && answer.variables !== 'allow')}
          onClick={() => answer.mutate('allow')}
        >
          {copy.requests.allow}
        </PendingButton>
      </div>
    </section>
  );
}

function ToolCard({ tool, onChange }: { tool: ConnectedTool; onChange: () => void }) {
  const toast = useToast();
  const [open, setOpen] = useState(false);
  const [asking, setAsking] = useState(false);
  const [problem, setProblem] = useState('');
  const calls = useQuery(toolCallsQuery(hub, tool.id, open));
  const revoke = useMutation({
    mutationFn: () => revokeTool(hub, tool.id),
    onSuccess: () => {
      toast.show({ text: copy.tools.revoked });
      onChange();
    },
    onError: (error) => setProblem(problemText(error)),
  });
  const expires = parseInstant(tool.expires_at);
  const used = parseInstant(tool.last_used_at);
  const state =
    tool.state === 'expired'
      ? copy.tools.expired
      : tool.state === 'device_unpaired'
        ? copy.tools.unpaired
        : expires
          ? copy.tools.expires(shortDate(expires))
          : '';
  return (
    <section className="settings__card" data-testid={`tool-${tool.id}`}>
      <h3 className="t-headline">{tool.name}</h3>
      <p className="t-subheadline">{tool.scopes.map((scope) => copy.scope[scope] ?? scope).join(' · ')}</p>
      <p className="t-subheadline t-secondary">
        {[state, used ? copy.tools.used(agoAge(used)) : copy.tools.unused].filter(Boolean).join(' · ')}
      </p>
      {problem ? <AssistantProblem text={problem} /> : null}
      <div className="assistant-row__actions">
        <button type="button" className="button" aria-expanded={open} onClick={() => setOpen((on) => !on)}>
          {copy.tools.history}
        </button>
        <PendingButton className="button--plain assistant-row__destructive" pending={revoke.isPending} onClick={() => setAsking(true)}>
          {copy.tools.revoke}
        </PendingButton>
      </div>
      {open && calls.isPending ? <p className="t-secondary">{copy.loading}</p> : null}
      {open && calls.isError ? <AssistantProblem text={problemText(calls.error)} onRetry={() => void calls.refetch()} /> : null}
      {open && calls.data?.calls.length === 0 ? <p className="t-secondary">{copy.tools.noCalls}</p> : null}
      {open && calls.data && calls.data.calls.length > 0 ? (
        <ul className="tool-calls t-footnote" aria-label={copy.tools.history}>
          {calls.data.calls.map((call, index) => {
            const at = parseInstant(call.at);
            return (
              <li key={`${call.at}-${index}`}>
                <code>{call.tool}</code> · {copy.outcome[call.outcome] ?? call.outcome}
                {at ? ` · ${shortDate(at)} ${clock(at)}` : ''}
              </li>
            );
          })}
        </ul>
      ) : null}
      {asking ? (
        <ConfirmDialog
          title={copy.tools.revokeTitle(tool.name)}
          message={copy.tools.revokeMessage}
          confirm={copy.tools.revoke}
          cancel={commonCopy.cancel}
          onConfirm={() => {
            setAsking(false);
            revoke.mutate();
          }}
          onCancel={() => setAsking(false)}
        />
      ) : null}
    </section>
  );
}

function AddTool({ tools, onAdded }: { tools: ConnectedTools; onAdded: () => void }) {
  const id = useId();
  const [name, setName] = useState('');
  const [scopes, setScopes] = useState<Set<ToolScope>>(new Set());
  const [days, setDays] = useState(tools.days.default);
  const [problem, setProblem] = useState('');
  const [made, setMade] = useState<{ name: string; secret: string } | null>(null);
  const create = useMutation({
    mutationFn: () => trusted(() => createTool(hub, { name: name.trim(), scopes: [...scopes], expires_in_days: days })),
    // The secret lives in this component's state alone, never in the query or mutation cache.
    gcTime: 0,
    onSuccess: ({ token, secret }) => {
      setMade({ name: token.name, secret });
      setName('');
      setScopes(new Set());
      setProblem('');
      onAdded();
    },
    onError: (error) => setProblem(problemText(error)),
  });
  if (made) {
    return (
      <Secret
        name={made.name}
        endpoint={tools.endpoint}
        secret={made.secret}
        onDone={() => {
          setMade(null);
          create.reset();
        }}
      />
    );
  }
  const toggle = (scope: ToolScope, on: boolean) => {
    const next = new Set(scopes);
    if (on) next.add(scope);
    else next.delete(scope);
    setScopes(next);
  };
  const rows = (writes: boolean) =>
    tools.scopes
      .filter((scope) => scope.writes === writes)
      .map((scope) =>
        scope.available ? (
          <SwitchRow
            key={scope.name}
            label={copy.scope[scope.name] ?? scope.name}
            checked={scopes.has(scope.name)}
            onChange={(on) => toggle(scope.name, on)}
          />
        ) : (
          <div key={scope.name} className="form-row t-secondary">
            <span>{copy.scope[scope.name] ?? scope.name}</span>
            <span>{copy.add.unavailable}</span>
          </div>
        ),
      );
  const submit = (event: FormEvent) => {
    event.preventDefault();
    if (create.isPending) return;
    if (!name.trim() || scopes.size === 0) {
      setProblem(copy.add.missing);
      return;
    }
    create.mutate();
  };
  return (
    <form className="settings__group tool-form" onSubmit={submit} aria-label={copy.add.title}>
      <h2 className="t-section-header">{copy.add.title}</h2>
      <FormSection>
        <div className="form-row">
          <label htmlFor={`${id}-name`}>{copy.add.name}</label>
          <input
            id={`${id}-name`}
            value={name}
            maxLength={60}
            placeholder={copy.add.namePlaceholder}
            autoComplete="off"
            onChange={(event) => setName(event.target.value)}
          />
        </div>
      </FormSection>
      <FormSection title={copy.add.reads} footer={copy.add.privacy}>
        {rows(false)}
      </FormSection>
      <FormSection title={copy.add.writes} footer={copy.add.writesHelp}>
        {rows(true)}
      </FormSection>
      <FormSection>
        <div className="form-row">
          <label htmlFor={`${id}-days`}>{copy.add.expiry}</label>
          <select id={`${id}-days`} className="assistant__select" value={days} onChange={(event) => setDays(Number(event.target.value))}>
            {[...new Set([...DAYS, tools.days.default])]
              .filter((n) => n <= tools.days.max)
              .sort((a, b) => a - b)
              .map((n) => (
                <option key={n} value={n}>
                  {copy.add.days(n)}
                </option>
              ))}
          </select>
        </div>
      </FormSection>
      <FieldProblem text={problem} />
      <PendingButton type="submit" className="button--primary" pending={create.isPending} expecting="seconds">
        {create.isPending ? copy.add.creating : copy.add.submit}
      </PendingButton>
    </form>
  );
}

function Secret({ name, endpoint, secret, onDone }: { name: string; endpoint: string; secret: string; onDone: () => void }) {
  const toast = useToast();
  const copyText = async (text: string) => {
    try {
      await navigator.clipboard.writeText(text);
      toast.show({ text: copy.secret.copied });
    } catch {
      toast.show({ text: copy.secret.copyFailed });
    }
  };
  const commands = connectCommands(endpoint, secret);
  const [agent, setAgent] = useState('claude');
  const chosen = commands.find((item) => item.agent === agent) ?? commands[0]!;
  const agentId = useId();
  return (
    <section className="settings__group" aria-label={copy.secret.title(name)} data-testid="tool-secret">
      <h2 className="t-section-header">{copy.secret.title(name)}</h2>
      <p role="status">{copy.secret.once}</p>
      <label className="field" htmlFor={agentId}>
        <span className="field__label">{copy.secret.agent}</span>
        <select id={agentId} className="assistant__select" value={agent} onChange={(event) => setAgent(event.target.value)}>
          {commands.map((item) => (
            <option key={item.agent} value={item.agent}>
              {agentName(item.agent)}
            </option>
          ))}
        </select>
        <span className="field__help">{copy.secret.other}</span>
      </label>
      {[
        { label: copy.secret.endpoint, text: endpoint },
        { label: copy.secret.token, text: secret },
        ...(chosen.variable ? [{ label: copy.secret.variable, text: chosen.variable, help: copy.secret.variableHelp }] : []),
        { label: copy.secret.command(agentName(chosen.agent)), text: chosen.command },
      ].map(({ label, text, help }: { label: string; text: string; help?: string }) => (
        <div key={label} className="settings__card">
          <p className="t-subheadline t-secondary">{label}</p>
          <code className="tool-secret__text">{text}</code>
          {help ? <p className="field__help">{help}</p> : null}
          <div className="assistant-row__actions">
            <button type="button" className="button" aria-label={copy.secret.copy(label)} onClick={() => void copyText(text)}>
              {copy.secret.copyShort}
            </button>
          </div>
        </div>
      ))}
      <button type="button" className="button button--primary" onClick={onDone}>
        {copy.secret.done}
      </button>
    </section>
  );
}
