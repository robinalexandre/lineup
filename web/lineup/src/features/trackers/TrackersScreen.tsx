/**
 * Réglages › Issue trackers (docs/hub-api.md §37): the Linear and Jira accounts, each paused or
 * allowed to act, the teams or projects it follows, then the open issues of everything
 * followed with their status, assignee and priority, and a status changed from a menu. A token
 * is typed once and lives in its field only until it is sent.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useState, type FormEvent } from 'react';
import { hub } from '../../api/hub';
import {
  addTracker,
  followScopes,
  issueStart,
  removeTracker,
  scopesQuery,
  setIssueStatus,
  statesQuery,
  trackerIssuesKey,
  trackerIssuesQuery,
  trackersKey,
  trackersQuery,
  updateTracker,
  type TrackerAccount,
  type TrackerIssue,
  type TrackerProvider,
} from '../../api/trackers';
import type { StartSourceInput } from '../../api/sessionsRemote';
import { ConfirmDialog, FieldProblem } from '../../design/Dialog';
import { PendingButton } from '../../design/PendingButton';
import { StartFromSourceSheet, startFromSourceOffered } from '../sessions/remote/entry';
import { commonCopy } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { AssistantPage, AssistantProblem, SwitchRow } from '../settings/AssistantParts';
import { trackersCopy as copy } from './copy';
import { httpsUrl, trackerErrorText } from './model';

export function TrackersScreen() {
  const queryClient = useQueryClient();
  const accounts = useQuery(trackersQuery(hub));
  const issues = useQuery({ ...trackerIssuesQuery(hub), enabled: accounts.isSuccess });
  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: trackersKey });
    void queryClient.invalidateQueries({ queryKey: trackerIssuesKey });
  };

  return (
    <AssistantPage title={copy.title}>
      <p className="t-secondary">{copy.subtitle}</p>
      {accounts.isPending ? <p className="t-secondary">{copy.loading}</p> : null}
      {accounts.isError ? <AssistantProblem text={trackerErrorText(accounts.error)} onRetry={() => void accounts.refetch()} /> : null}
      {accounts.data ? (
        <>
          <div className="settings__group">
            <h2 className="t-section-header">{copy.accounts.title}</h2>
            {accounts.data.accounts.length === 0 ? <p className="t-secondary">{copy.accounts.empty}</p> : null}
            {accounts.data.accounts.map((account) => (
              <AccountCard
                key={account.id}
                account={account}
                scopeWord={accounts.data.providers.find((p) => p.kind === account.provider)?.scope_word ?? 'team'}
                onChange={refresh}
              />
            ))}
          </div>
          <AddAccount providers={accounts.data.providers} onAdded={refresh} />
          <div className="settings__group">
            <h2 className="t-section-header">{copy.issues.title}</h2>
            {issues.isError ? <AssistantProblem text={trackerErrorText(issues.error)} onRetry={() => void issues.refetch()} /> : null}
            {issues.data?.errors.map((failed) => (
              <AssistantProblem
                key={failed.account}
                text={copy.issues.accountFailed(accounts.data.accounts.find((a) => a.id === failed.account)?.label ?? failed.account)}
              />
            ))}
            {issues.data && issues.data.issues.length === 0 ? <p className="t-secondary">{copy.issues.empty}</p> : null}
            <ul className="settings__links" data-testid="tracker-issues">
              {issues.data?.issues.map((issue) => (
                <IssueRow key={issue.id} issue={issue} onChange={refresh} />
              ))}
            </ul>
          </div>
        </>
      ) : null}
    </AssistantPage>
  );
}

function AccountCard({ account, scopeWord, onChange }: { account: TrackerAccount; scopeWord: string; onChange: () => void }) {
  const toast = useToast();
  const [choosing, setChoosing] = useState(false);
  const [removing, setRemoving] = useState(false);
  const [problem, setProblem] = useState('');
  const change = useMutation({
    mutationFn: (body: { paused?: boolean; write?: boolean }) => updateTracker(hub, account.id, body),
    onSuccess: onChange,
    onError: (error) => setProblem(trackerErrorText(error)),
  });
  const remove = useMutation({
    mutationFn: () => removeTracker(hub, account.id),
    onSuccess: onChange,
    onError: (error) => setProblem(trackerErrorText(error)),
  });
  return (
    <section className="settings__card" data-testid={`tracker-${account.id}`}>
      <h3 className="t-headline">{account.label}</h3>
      <p className="t-subheadline t-secondary">
        {account.login ? `${copy.accounts.signedInAs(account.login)} · ` : ''}
        {copy.accounts.followed(account.scopes.length)}
      </p>
      {account.error === 'token_refused' ? <AssistantProblem text={copy.accounts.tokenRefused} /> : null}
      {problem ? <AssistantProblem text={problem} /> : null}
      <SwitchRow label={copy.accounts.pause} checked={account.paused} onChange={(paused) => change.mutate({ paused })} />
      <SwitchRow label={copy.accounts.write} checked={account.write} onChange={(write) => change.mutate({ write })} />
      <p className="t-footnote t-secondary">{copy.accounts.writeHelp}</p>
      <div className="assistant-row__actions">
        <button type="button" className="button" onClick={() => setChoosing((on) => !on)} aria-expanded={choosing}>
          {copy.accounts.choose(copy.accounts.pick[scopeWord] ?? scopeWord)}
        </button>
        <PendingButton className="button--plain" pending={remove.isPending} onClick={() => setRemoving(true)}>
          {copy.accounts.remove}
        </PendingButton>
      </div>
      {choosing ? (
        <ScopePicker
          account={account}
          onSaved={() => {
            setChoosing(false);
            toast.show({ text: copy.accounts.saved });
            onChange();
          }}
        />
      ) : null}
      {removing ? (
        <ConfirmDialog
          title={`${copy.accounts.remove} ${account.label}`}
          confirm={copy.accounts.remove}
          cancel={commonCopy.cancel}
          onConfirm={() => {
            setRemoving(false);
            remove.mutate();
          }}
          onCancel={() => setRemoving(false)}
        />
      ) : null}
    </section>
  );
}

function ScopePicker({ account, onSaved }: { account: TrackerAccount; onSaved: () => void }) {
  const found = useQuery(scopesQuery(hub, account.id, true));
  const [picked, setPicked] = useState<Set<string> | null>(null);
  const [problem, setProblem] = useState('');
  useEffect(() => {
    if (found.data && picked === null) setPicked(new Set(found.data.scopes.filter((s) => s.followed).map((s) => s.id)));
  }, [found.data, picked]);
  const save = useMutation({
    mutationFn: () => followScopes(hub, account.id, [...(picked ?? [])]),
    onSuccess: onSaved,
    onError: (error) => setProblem(trackerErrorText(error)),
  });
  if (found.isError) return <AssistantProblem text={trackerErrorText(found.error)} onRetry={() => void found.refetch()} />;
  if (!found.data || picked === null) return <p className="t-secondary">{copy.loading}</p>;
  if (found.data.scopes.length === 0) return <p className="t-secondary">{copy.accounts.noScopes}</p>;
  const toggle = (id: string, on: boolean) => {
    const next = new Set(picked);
    if (on) next.add(id);
    else next.delete(id);
    setPicked(next);
  };
  return (
    <div>
      {found.data.scopes.map((scope) => (
        <SwitchRow
          key={scope.id}
          label={scope.key && scope.key !== scope.name ? `${scope.name} (${scope.key})` : scope.name}
          checked={picked.has(scope.id)}
          onChange={(on) => toggle(scope.id, on)}
        />
      ))}
      {problem ? <AssistantProblem text={problem} /> : null}
      <PendingButton className="button--primary" pending={save.isPending} onClick={() => save.mutate()}>
        {copy.accounts.save}
      </PendingButton>
    </div>
  );
}

function AddAccount({ providers, onAdded }: { providers: TrackerProvider[]; onAdded: () => void }) {
  const [kind, setKind] = useState(providers[0]?.kind ?? '');
  const [site, setSite] = useState('');
  const [email, setEmail] = useState('');
  const [token, setToken] = useState('');
  const [problem, setProblem] = useState<{ text: string; field?: string } | null>(null);
  const id = useId();
  const provider = providers.find((p) => p.kind === kind);
  const add = useMutation({
    mutationFn: () =>
      addTracker(hub, {
        provider: kind,
        token: token.trim(),
        ...(provider?.needs_site ? { site: site.trim() } : {}),
        ...(provider?.needs_email ? { email: email.trim() } : {}),
      }),
    onSuccess: () => {
      // The token leaves the field the moment it was sent.
      setToken('');
      setProblem(null);
      onAdded();
    },
    onError: (error) => {
      setToken('');
      setProblem({ text: trackerErrorText(error) });
    },
  });
  const link = httpsUrl(provider?.token_url);
  const submit = (event: FormEvent) => {
    event.preventDefault();
    if (add.isPending) return;
    if (!token.trim() || (provider?.needs_site && !site.trim()) || (provider?.needs_email && !email.trim())) {
      setProblem({ text: copy.add.missing });
      return;
    }
    add.mutate();
  };
  return (
    <form className="settings__group" onSubmit={submit} aria-label={copy.add.title}>
      <h2 className="t-section-header">{copy.add.title}</h2>
      <div className="form-row">
        <label htmlFor={`${id}-kind`}>{copy.add.provider}</label>
        <select id={`${id}-kind`} value={kind} onChange={(event) => setKind(event.target.value)}>
          {providers.map((p) => (
            <option key={p.kind} value={p.kind}>
              {p.label}
            </option>
          ))}
        </select>
      </div>
      {provider?.needs_site ? (
        <div className="form-row">
          <label htmlFor={`${id}-site`}>{copy.add.site}</label>
          <input
            id={`${id}-site`}
            value={site}
            placeholder={copy.add.sitePlaceholder}
            autoCapitalize="none"
            autoCorrect="off"
            onChange={(event) => setSite(event.target.value)}
          />
        </div>
      ) : null}
      {provider?.needs_email ? (
        <div className="form-row">
          <label htmlFor={`${id}-email`}>{copy.add.email}</label>
          <input id={`${id}-email`} type="email" value={email} autoComplete="off" onChange={(event) => setEmail(event.target.value)} />
        </div>
      ) : null}
      <div className="form-row">
        <label htmlFor={`${id}-token`}>{copy.add.token}</label>
        <input
          id={`${id}-token`}
          type="password"
          value={token}
          autoComplete="off"
          autoCapitalize="none"
          autoCorrect="off"
          spellCheck={false}
          onChange={(event) => setToken(event.target.value)}
        />
      </div>
      <p className="t-footnote t-secondary">
        {copy.add.tokenNote}{' '}
        {link ? (
          <a href={link} target="_blank" rel="noreferrer noopener">
            {copy.add.tokenCreate}
          </a>
        ) : null}
      </p>
      <FieldProblem text={problem?.text} />
      <PendingButton type="submit" className="button--primary" pending={add.isPending} expecting="seconds">
        {add.isPending ? copy.add.adding : copy.add.submit}
      </PendingButton>
    </form>
  );
}

function IssueRow({ issue, onChange }: { issue: TrackerIssue; onChange: () => void }) {
  const toast = useToast();
  const [moving, setMoving] = useState(false);
  const states = useQuery(statesQuery(hub, issue, moving));
  const move = useMutation({
    mutationFn: (state: string) => setIssueStatus(hub, issue, state),
    onSuccess: (done) => {
      setMoving(false);
      toast.show({ text: copy.issues.moved(done.issue?.status ?? '') });
      onChange();
    },
    onError: (error) => toast.show({ text: trackerErrorText(error) }),
  });
  const [source, setSource] = useState<StartSourceInput | null>(null);
  const start = useMutation({
    mutationFn: () => issueStart(hub, issue),
    onSuccess: (found) => setSource(found.source),
    onError: (error) => toast.show({ text: trackerErrorText(error) }),
  });
  const url = httpsUrl(issue.url);
  const priority = copy.issues.priority[issue.priority] ?? issue.priority_label ?? '';
  return (
    <li className="settings__link" data-testid={`issue-${issue.id}`} data-category={issue.category}>
      <span className="t-headline">
        {url ? (
          <a href={url} target="_blank" rel="noreferrer noopener" aria-label={`${copy.issues.open} ${issue.key}`}>
            {issue.key}
          </a>
        ) : (
          issue.key
        )}{' '}
        {issue.title}
      </span>
      <span className="t-subheadline t-secondary">
        {issue.status} · {issue.assignee ?? copy.issues.unassigned} · {priority}
      </span>
      {issue.write ? (
        moving ? (
          <select
            aria-label={copy.issues.move(issue.key)}
            value=""
            disabled={!states.data || move.isPending}
            onChange={(event) => event.target.value && move.mutate(event.target.value)}
            onBlur={() => setMoving(false)}
          >
            <option value="">{copy.issues.status}</option>
            {states.data?.states.map((state) => (
              <option key={state.id} value={state.id}>
                {state.name}
              </option>
            ))}
          </select>
        ) : (
          <button type="button" className="button button--plain" onClick={() => setMoving(true)} aria-label={copy.issues.move(issue.key)}>
            {copy.issues.status}
          </button>
        )
      ) : null}
      {startFromSourceOffered() ? (
        <PendingButton
          className="button--plain"
          pending={start.isPending}
          expecting="seconds"
          onClick={() => start.mutate()}
          aria-label={copy.issues.startFor(issue.key)}
        >
          {copy.issues.start}
        </PendingButton>
      ) : null}
      {source ? <StartFromSourceSheet source={source} onClose={() => setSource(null)} /> : null}
    </li>
  );
}
