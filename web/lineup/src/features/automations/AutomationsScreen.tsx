/**
 * Automations (docs/hub-api.md §34), reached from Sessions: the list with each one's target,
 * trigger, next run, last run and switch, beside the one opened (`/automations/<id>`) with its
 * runs. Pausing, resuming and deleting are any paired app's; creating, changing, turning on,
 * running by hand and a new webhook secret need a trusted device (a browser's passkey check, run
 * once when the hub asks). A refusal no retry fixes on this browser stays on screen.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useCallback, useId, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router';
import {
  deleteAutomation,
  newWebhookSecret,
  runAutomation,
  setAutomationEnabled,
  type Automation,
  type AutomationDetail,
  type AutomationList,
  type Run,
  type SavedAutomation,
} from '../../api/automations';
import { newIdempotencyKey } from '../../api/client';
import { isHubError } from '../../api/errors';
import { hub } from '../../api/hub';
import { paths } from '../../app/links';
import { EmptyState, ListDetail, SkeletonRow, StatusGlyph } from '../../design/components';
import { ConfirmDialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { agoAge, parseInstant } from '../../shared/format';
import { useNow } from '../../shared/hooks';
import { useOptimistic } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { PlaceIntro } from '../../shell/PlaceIntro';
import { AssistantProblem, FormSection } from '../settings/AssistantParts';
import { modeLabel } from '../sessions/remote/model';
import { trusted } from '../sessions/remote/queries';
import { AutomationForm } from './AutomationForm';
import { automationsCopy as copy } from './copy';
import {
  automationErrorText,
  causeText,
  eventFacts,
  momentText,
  runCodeText,
  runStateText,
  runWorkStatus,
  targetSummary,
  triggerSummary,
  graceSummary,
  usageText,
  trustRefusal,
} from './model';
import { automationQuery, automationsQuery, detailKey, LIST_KEY } from './queries';
import { SecretDialog, type ShownSecret } from './SecretDialog';
import './automations.css';

/** Shown off at once, taken back with the toast's reason when the hub refuses (DESIGN §4.5). */
function useSwitch(onRefusal: (text: string) => void) {
  const optimistic = useOptimistic();
  const queryClient = useQueryClient();
  const toast = useToast();
  return useCallback(
    async (automation: Automation, enabled: boolean) => {
      const shown = (a: Automation): Automation =>
        a.id !== automation.id
          ? a
          : { ...a, enabled, trigger: a.trigger.kind === 'schedule' && !enabled ? { ...a.trigger, next_at: null } : a.trigger };
      const detail = detailKey(automation.id);
      const detailBefore = queryClient.getQueryData<AutomationDetail>(detail);
      if (detailBefore) queryClient.setQueryData<AutomationDetail>(detail, { ...detailBefore, automation: shown(detailBefore.automation) });
      const result = await optimistic(
        automation.name,
        {
          key: LIST_KEY,
          apply: (data: AutomationList) => ({ ...data, automations: data.automations.map(shown) }),
          send: () =>
            enabled ? trusted(() => setAutomationEnabled(hub, automation.id, true)) : setAutomationEnabled(hub, automation.id, false),
          settle: (data: AutomationList, answer: Automation) => ({
            ...data,
            automations: data.automations.map((a) => (a.id === answer.id ? answer : a)),
          }),
        },
        { reason: (error) => automationErrorText(error) },
      );
      if (result.ok) {
        queryClient.setQueryData<AutomationDetail>(detail, (old) => (old ? { ...old, automation: result.answer } : old));
        toast.show({ text: enabled ? copy.detail.resumedToast : copy.detail.pausedToast });
      } else {
        if (detailBefore) queryClient.setQueryData<AutomationDetail>(detail, detailBefore);
        if (trustRefusal(result.error)) onRefusal(automationErrorText(result.error));
      }
    },
    [optimistic, queryClient, toast, onRefusal],
  );
}

export function AutomationsScreen() {
  const { id } = useParams();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const toast = useToast();
  const now = useNow(30_000);
  const titleId = useId();
  const list = useQuery(automationsQuery(hub));
  const [creating, setCreating] = useState(false);
  const [secret, setSecret] = useState<ShownSecret | null>(null);
  const [refusal, setRefusal] = useState<string | null>(null);
  const toggle = useSwitch(setRefusal);

  const data = list.data;
  const full = data ? data.automations.length >= data.limits.automations : false;

  const created = (saved: SavedAutomation) => {
    setCreating(false);
    queryClient.setQueryData<AutomationList>(LIST_KEY, (old) =>
      old ? { ...old, automations: [...old.automations.filter((a) => a.id !== saved.automation.id), saved.automation] } : old,
    );
    void queryClient.invalidateQueries({ queryKey: LIST_KEY });
    toast.show({ text: copy.form.created });
    if (saved.webhook_secret) {
      setSecret({ secret: saved.webhook_secret, url: saved.automation.trigger.kind === 'webhook' ? saved.automation.trigger.url : null });
    }
    navigate(paths.automation(saved.automation.id));
  };

  const listPane = (
    <section className="automations" aria-labelledby={titleId}>
      <header className="automations__header">
        <h1 className="t-large-title" id={titleId}>
          {copy.title}
        </h1>
        <p className="t-subheadline t-secondary">{copy.subtitle}</p>
        {data && data.automations.length > 0 ? (
          <button type="button" className="button button--primary" disabled={full} onClick={() => setCreating(true)}>
            <Icon name="plus" size={14} />
            {copy.new}
          </button>
        ) : null}
        {full && data ? <p className="t-footnote t-secondary">{copy.error.tooMany(data.limits.automations)}</p> : null}
      </header>
      {refusal ? (
        <div className="assistant__problem" role="alert">
          <Icon name="attention" size={14} />
          <span>{refusal}</span>
          <button type="button" className="button button--plain" onClick={() => setRefusal(null)}>
            {commonCopy.close}
          </button>
        </div>
      ) : null}
      {list.isPending ? (
        <div aria-label={copy.loading} role="status">
          <SkeletonRow seed={0} />
          <SkeletonRow seed={1} />
          <SkeletonRow seed={2} />
        </div>
      ) : null}
      {list.error ? (
        isHubError(list.error, 'not_found') ? (
          <p className="t-secondary">{copy.off}</p>
        ) : (
          <AssistantProblem text={automationErrorText(list.error)} onRetry={() => void list.refetch()} />
        )
      ) : null}
      {data && data.automations.length === 0 ? (
        <EmptyState action={{ label: copy.new, onClick: () => setCreating(true) }}>
          <span className="automations__empty-title">{copy.empty.title}</span> {copy.empty.detail}
        </EmptyState>
      ) : null}
      {data && data.automations.length > 0 ? (
        <>
          <ul className="automations__list" aria-label={copy.list.label}>
            {data.automations.map((automation) => (
              <AutomationRow
                key={automation.id}
                automation={automation}
                selected={automation.id === id}
                now={now}
                onToggle={(enabled) => void toggle(automation, enabled)}
              />
            ))}
          </ul>
          <p className="t-footnote t-secondary automations__footer">{copy.list.footer}</p>
        </>
      ) : null}
    </section>
  );

  const detail =
    id && data ? (
      <AutomationPane
        key={id}
        id={id}
        list={data}
        now={now}
        onToggle={(automation, enabled) => void toggle(automation, enabled)}
        onRefusal={setRefusal}
        onSecret={setSecret}
      />
    ) : (
      <div className="sessions-nothing">
        <PlaceIntro />
      </div>
    );

  return (
    <>
      <ListDetail list={listPane} detail={detail} hasSelection={Boolean(id)} backTo={paths.automations()} backLabel={copy.title} />
      {creating && data ? <AutomationForm list={data} onClose={() => setCreating(false)} onSaved={created} /> : null}
      {secret ? <SecretDialog shown={secret} onClose={() => setSecret(null)} /> : null}
    </>
  );
}

function Switch({ automation, onToggle }: { automation: Automation; onToggle: (enabled: boolean) => void }) {
  return (
    <label className="feature-row__switch">
      <span className="t-subheadline">{automation.enabled ? copy.list.enabled : copy.list.paused}</span>
      <input
        type="checkbox"
        role="switch"
        checked={automation.enabled}
        aria-label={automation.name}
        onChange={(event) => onToggle(event.target.checked)}
      />
    </label>
  );
}

function AutomationRow({
  automation,
  selected,
  now,
  onToggle,
}: {
  automation: Automation;
  selected: boolean;
  now: Date;
  onToggle: (enabled: boolean) => void;
}) {
  const next = automation.trigger.kind === 'schedule' ? parseInstant(automation.trigger.next_at) : null;
  const last = automation.last_run;
  const lastAt = parseInstant(last?.at);
  return (
    <li className={`automation-row${automation.enabled ? '' : ' automation-row--paused'}`} data-testid={`automation-${automation.id}`}>
      <Link className="automation-row__main" to={paths.automation(automation.id)} aria-current={selected ? 'page' : undefined}>
        <span className="t-headline automation-row__name">{automation.name}</span>
        <span className="t-footnote t-secondary">{targetSummary(automation.target)}</span>
        <span className="t-footnote">{triggerSummary(automation.trigger)}</span>
        {next ? <span className="t-footnote t-secondary">{copy.list.next(momentText(next, now))}</span> : null}
        <span className="t-footnote t-secondary automation-row__last">
          {last ? (
            <>
              <StatusGlyph work={runWorkStatus(last)} decorative />
              {copy.list.last(runStateText(last), lastAt ? agoAge(lastAt, now) : '')}
            </>
          ) : (
            copy.list.never
          )}
        </span>
      </Link>
      <Switch automation={automation} onToggle={onToggle} />
    </li>
  );
}

function AutomationPane({
  id,
  list,
  now,
  onToggle,
  onRefusal,
  onSecret,
}: {
  id: string;
  list: AutomationList;
  now: Date;
  onToggle: (automation: Automation, enabled: boolean) => void;
  onRefusal: (text: string) => void;
  onSecret: (shown: ShownSecret) => void;
}) {
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const toast = useToast();
  const query = useQuery(automationQuery(hub, id));
  const [editing, setEditing] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [rotating, setRotating] = useState(false);
  const [running, setRunning] = useState(false);

  const failed = (error: unknown) => {
    if (trustRefusal(error)) onRefusal(automationErrorText(error));
    else toast.show({ text: automationErrorText(error, list.limits.automations) });
  };

  if (query.isPending) {
    return (
      <div className="automation-detail" role="status" aria-label={copy.loading}>
        <SkeletonRow seed={3} />
        <SkeletonRow seed={4} />
      </div>
    );
  }
  if (query.error) {
    return (
      <div className="automation-detail">
        {isHubError(query.error, 'not_found') ? (
          <>
            <p className="t-secondary">{copy.detail.gone}</p>
            <Link className="button button--plain" to={paths.automations()}>
              {copy.detail.back}
            </Link>
          </>
        ) : (
          <AssistantProblem text={automationErrorText(query.error)} onRetry={() => void query.refetch()} />
        )}
      </div>
    );
  }
  const { automation, runs } = query.data;
  const { target, trigger } = automation;
  const next = trigger.kind === 'schedule' ? parseInstant(trigger.next_at) : null;

  const refresh = () =>
    Promise.all([queryClient.invalidateQueries({ queryKey: detailKey(id) }), queryClient.invalidateQueries({ queryKey: LIST_KEY })]);

  const runNow = async () => {
    setRunning(true);
    const key = newIdempotencyKey();
    try {
      const run = await trusted(() => runAutomation(hub, id, key));
      const why = runCodeText(run);
      toast.show({
        text: run.status === 'refused' ? copy.detail.runRefused(why) : run.status === 'skipped' ? copy.detail.runSkipped(why) : copy.detail.runStarted,
      });
      await refresh();
    } catch (error) {
      failed(error);
    } finally {
      setRunning(false);
    }
  };

  const remove = async () => {
    setDeleting(false);
    try {
      await deleteAutomation(hub, id);
      queryClient.setQueryData<AutomationList>(LIST_KEY, (old) => (old ? { ...old, automations: old.automations.filter((a) => a.id !== id) } : old));
      queryClient.removeQueries({ queryKey: detailKey(id) });
      toast.show({ text: copy.detail.deleted });
      navigate(paths.automations());
    } catch (error) {
      failed(error);
    }
  };

  const rotate = async () => {
    setRotating(false);
    try {
      const secret = await trusted(() => newWebhookSecret(hub, id));
      onSecret({ secret, url: trigger.kind === 'webhook' ? trigger.url : null });
    } catch (error) {
      failed(error);
    }
  };

  const saved = (answer: SavedAutomation) => {
    setEditing(false);
    queryClient.setQueryData<AutomationDetail>(detailKey(id), (old) => (old ? { ...old, automation: answer.automation } : old));
    void refresh();
    toast.show({ text: copy.form.saved });
    if (answer.webhook_secret) {
      onSecret({ secret: answer.webhook_secret, url: answer.automation.trigger.kind === 'webhook' ? answer.automation.trigger.url : null });
    }
  };

  return (
    <article className="automation-detail" aria-label={automation.name}>
      <header className="automation-detail__header">
        <h2 className="t-title2">{automation.name}</h2>
        <div className="automation-detail__actions">
          <PendingButton className="button--primary" pending={running} expecting="seconds" stage={copy.detail.runStarting} stages={[copy.detail.runStarting]} onClick={() => void runNow()}>
            <Icon name="play" size={14} />
            {copy.detail.runNow}
          </PendingButton>
          <button type="button" className="button" onClick={() => onToggle(automation, !automation.enabled)}>
            {automation.enabled ? copy.detail.pause : copy.detail.resume}
          </button>
          <button type="button" className="button" onClick={() => setEditing(true)}>
            <Icon name="pencil" size={14} />
            {copy.detail.edit}
          </button>
          {trigger.kind === 'webhook' ? (
            <button type="button" className="button" onClick={() => setRotating(true)}>
              {copy.detail.newSecret}
            </button>
          ) : null}
          <button type="button" className="button button--plain assistant-row__destructive" onClick={() => setDeleting(true)}>
            <Icon name="trash" size={14} />
            {copy.detail.delete}
          </button>
        </div>
        {automation.enabled ? null : <p className="t-footnote t-secondary">{copy.detail.pausedNote}</p>}
      </header>

      <dl className="automation-detail__facts">
        <dt>{copy.detail.target}</dt>
        <dd>
          {targetSummary(target)}
          {target.kind === 'session' ? <span className="t-secondary"> · {modeLabel(target.mode)}</span> : null}
        </dd>
        <dt>{copy.detail.trigger}</dt>
        <dd>
          {triggerSummary(trigger)}
          {graceSummary(trigger) ? <span className="t-footnote t-secondary automation-detail__zone">{graceSummary(trigger)}</span> : null}
        </dd>
        {target.kind === 'session' && target.precheck ? (
          <>
            <dt>{copy.more.precheck}</dt>
            <dd>
              <code className="t-mono automation-detail__url" data-hub-content>
                {target.precheck}
              </code>
              {target.precheck_digest ? (
                <span className="t-footnote t-secondary automation-detail__zone">{copy.more.precheckAccept(target.repo, target.precheck_digest)}</span>
              ) : null}
            </dd>
          </>
        ) : null}
        {trigger.kind === 'schedule' ? (
          <>
            <dt>{copy.detail.next}</dt>
            <dd>
              {next ? momentText(next, now) : copy.detail.nextNone}
              {list.timezone ? <span className="t-footnote t-secondary automation-detail__zone">{copy.detail.timezone(list.timezone)}</span> : null}
            </dd>
          </>
        ) : null}
        {trigger.kind === 'webhook' && trigger.url ? (
          <>
            <dt>{copy.detail.webhookUrl}</dt>
            <dd>
              <code className="t-mono automation-detail__url">{trigger.url}</code>
            </dd>
          </>
        ) : null}
        <dt>{copy.detail.prompt}</dt>
        <dd>
          <p className="automation-detail__prompt" data-hub-content>
            {automation.prompt}
          </p>
        </dd>
      </dl>

      <FormSection title={copy.run.title} footer={runs.length > 0 ? copy.run.footer : undefined}>
        {runs.length === 0 ? <p className="assistant-row t-secondary">{copy.run.empty}</p> : null}
        {runs.map((run) => (
          <RunRow key={run.id} run={run} now={now} />
        ))}
      </FormSection>

      {editing ? <AutomationForm list={list} automation={automation} onClose={() => setEditing(false)} onSaved={saved} /> : null}
      {deleting ? (
        <ConfirmDialog
          title={copy.detail.deleteTitle(automation.name)}
          message={copy.detail.deleteMessage}
          confirm={copy.detail.delete}
          cancel={commonCopy.cancel}
          onCancel={() => setDeleting(false)}
          onConfirm={() => void remove()}
        />
      ) : null}
      {rotating ? (
        <ConfirmDialog
          title={copy.detail.newSecretTitle}
          message={copy.detail.newSecretMessage}
          confirm={copy.detail.newSecretConfirm}
          cancel={commonCopy.cancel}
          onCancel={() => setRotating(false)}
          onConfirm={() => void rotate()}
        />
      ) : null}
    </article>
  );
}

function RunRow({ run, now }: { run: Run; now: Date }) {
  const at = parseInstant(run.at);
  const facts = eventFacts(run.event);
  const { session_id: session, pull_request: pr, job } = run.result;
  return (
    <div className="assistant-row automation-run" data-testid={`run-${run.id}`}>
      <StatusGlyph work={runWorkStatus(run)} decorative />
      <div className="assistant-row__text">
        <p className="t-headline">
          {runStateText(run)}
          {run.tainted ? (
            <span className="capsule automation-run__event">
              {copy.run.eventBadge}
            </span>
          ) : null}
        </p>
        <p className="t-footnote t-secondary">
          {[causeText(run.cause), at ? agoAge(at, now) : null].filter(Boolean).join(' · ')}
        </p>
        {facts.length > 0 ? <p className="t-footnote t-secondary">{facts.join(' · ')}</p> : null}
        {run.tainted ? <p className="t-footnote t-secondary">{copy.run.eventHelp}</p> : null}
        {run.note ? <p className="t-footnote t-secondary">{run.note}</p> : null}
        {run.result.state === 'skipped_precheck' && run.result.detail ? (
          <p className="t-footnote t-secondary">{run.result.detail}</p>
        ) : null}
        {run.result.usage ? (
          <p className="t-footnote t-secondary" title={copy.more.run.tokensHelp}>
            {usageText(run.result.usage)}
          </p>
        ) : null}
        {run.result.last_reply ? (
          <details className="automation-run__reply">
            <summary className="t-footnote">{copy.more.run.lastReply}</summary>
            <p className="t-footnote automation-detail__prompt" data-hub-content>
              {run.result.last_reply}
            </p>
          </details>
        ) : null}
      </div>
      <div className="assistant-row__actions">
        {session ? (
          <Link className="button button--plain" to={paths.session(session)}>
            {copy.run.openSession}
          </Link>
        ) : null}
        {pr ? (
          <a className="button button--plain" href={pr} target="_blank" rel="noreferrer">
            {copy.run.openPullRequest}
          </a>
        ) : null}
        {job && !pr ? <span className="t-footnote t-secondary">{copy.run.job(job)}</span> : null}
      </div>
    </div>
  );
}
