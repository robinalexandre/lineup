/**
 * A session's Git dialog (docs/hub-api.md §8.19, `sessions_git`): the files a commit would take, a
 * message (written by hand or drafted from the diff by the server's model, always editable), the
 * commit, the push, a force push as its own separate action, and the pull request. Every write is
 * confirmed on its exact text first and refused by the hub when the folder changed since it was
 * read. A hook's or a push's output is data: shown as plain text and quoted as data when the user
 * asks the session to fix it, after seeing the message.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useId, useRef, useState } from 'react';
import { newIdempotencyKey } from '../../../api/client';
import { hub } from '../../../api/hub';
import {
  commitGit,
  draftGitText,
  getFixText,
  getGit,
  getPullDraft,
  openPullRequest,
  pushGit,
  refreshGit,
  type GitRequest,
  type GitView,
  type PullDraft,
} from '../../../api/sessionGit';
import { sendToSession } from '../../../api/sessionsRemote';
import { Dialog } from '../../../design/Dialog';
import { PendingButton } from '../../../design/PendingButton';
import { serverCode } from '../../../api/sessionFeedback';
import { useToast } from '../../../shared/toast';
import { trusted } from '../remote/queries';
import { gitCopy } from './copy';
import './git.css';

const PROTECTED = ['main', 'master', 'trunk', 'develop'];
const MESSAGE_MAX = 4000;
const waiting = (request: GitRequest | undefined): boolean => request?.state === 'queued' || request?.state === 'sent';
const lastOf = (view: GitView | undefined, kind: GitRequest['kind'], scope?: GitRequest['scope']): GitRequest | undefined =>
  view?.requests.find((request) => request.kind === kind && (scope === undefined || request.scope === scope));

export function gitErrorText(error: unknown): string {
  const code = serverCode(error);
  return (code && gitCopy.errors[code]) || gitCopy.errors.unknown!;
}

function requestFailure(request: GitRequest | undefined): string | null {
  if (!request || request.state === 'queued' || request.state === 'sent' || request.state === 'done') return null;
  const code = request.state === 'expired' ? 'expired' : (request.code ?? 'failed');
  return gitCopy.errors[code] ?? gitCopy.errors.failed!;
}

type Confirm = 'draft' | 'commit' | 'push' | 'force' | null;

export function GitDialog({ sessionId, machine, onClose }: { sessionId: string; machine: string; onClose: () => void }) {
  const copy = gitCopy;
  const queryClient = useQueryClient();
  const toast = useToast();
  const ids = { message: useId(), fix: useId() };
  const key = ['sessions', 'git', sessionId] as const;
  const query = useQuery<GitView>({
    queryKey: key,
    staleTime: 0,
    refetchInterval: (q) => (q.state.data?.requests.some((request) => waiting(request)) ? 1_500 : false),
    queryFn: ({ signal }) => getGit(hub, sessionId, signal),
  });
  const view = query.data;
  const state = view?.state ?? null;
  const [message, setMessage] = useState('');
  const [confirm, setConfirm] = useState<Confirm>(null);
  const [starting, setStarting] = useState<Confirm>(null);
  const [sent, setSent] = useState<Confirm>(null);
  const [askingFix, setAskingFix] = useState(false);
  const [sendingFix, setSendingFix] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [fix, setFix] = useState<{ request: string; text: string } | null>(null);
  const [prOpen, setPrOpen] = useState(false);
  const applied = useRef(new Set<string>());
  const asked = useRef(false);
  const reload = () => queryClient.invalidateQueries({ queryKey: key });

  const run = async (work: () => Promise<unknown>) => {
    setProblem(null);
    try {
      await work();
    } catch (error) {
      setProblem(gitErrorText(error));
    }
    await reload();
  };

  const ready = view?.runner === 'ready' && view.writes === 'on';
  useEffect(() => {
    if (view && ready && !state && !asked.current) {
      asked.current = true;
      void run(() => refreshGit(hub, sessionId));
    }
    // Read once when the dialog opens with nothing known yet.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [view?.runner, view?.writes, state === null]);

  const drafted = lastOf(view, 'draft', 'commit');
  useEffect(() => {
    if (drafted?.state === 'done' && drafted.draft?.message && !applied.current.has(drafted.id)) {
      applied.current.add(drafted.id);
      setMessage(drafted.draft.message.slice(0, MESSAGE_MAX));
    }
  }, [drafted]);

  const commitRequest = lastOf(view, 'commit');
  const pushRequest = lastOf(view, 'push');
  const failedWrite = [commitRequest, pushRequest]
    .filter((r): r is GitRequest => r?.state === 'failed' && (r.code === 'hook_failed' || r.code === 'push_rejected'))
    .at(0);
  const notice = !view
    ? null
    : view.runner === 'needs_update'
      ? copy.needsUpdate
      : view.runner === 'offline' || view.runner === 'none'
        ? copy.offline
        : view.writes === 'off'
          ? copy.offHere
          : null;

  const fileCount = state?.files.length ?? 0;
  const branch = state?.branch ?? '';
  const pushed = Boolean(state?.upstream) && state?.ahead === 0;
  const canPush = Boolean(ready && state && branch && (!state.upstream || (state.ahead ?? 0) > 0));
  const canForce = Boolean(ready && state && branch && state.upstream && !PROTECTED.includes(branch));
  const busy = waiting(commitRequest) || waiting(pushRequest) || starting !== null;
  const forcing = sent === 'force';
  const drafting = starting === 'draft' || waiting(drafted);
  const committing = starting === 'commit' || waiting(commitRequest);
  const pushing = starting === 'push' || (!forcing && waiting(pushRequest));
  const forcePushing = starting === 'force' || (forcing && waiting(pushRequest));

  const confirmAction = async () => {
    const which = confirm;
    setConfirm(null);
    if (!state || !which) return;
    setStarting(which);
    setSent(which);
    if (which === 'draft') {
      await run(() => trusted(() => draftGitText(hub, sessionId, { scope: 'commit', fingerprint: state.fingerprint })));
    } else if (which === 'commit') {
      await run(() => trusted(() => commitGit(hub, sessionId, message, state.fingerprint)));
    } else {
      await run(() => trusted(() => pushGit(hub, sessionId, state.head, which === 'force')));
    }
    setStarting(null);
  };

  const askFix = async (request: GitRequest) => {
    setProblem(null);
    setAskingFix(true);
    try {
      setFix({ request: request.id, text: await getFixText(hub, sessionId, request.id) });
    } catch (error) {
      setProblem(gitErrorText(error));
    } finally {
      setAskingFix(false);
    }
  };

  const sendFix = async () => {
    if (!fix) return;
    setSendingFix(true);
    await run(async () => {
      await trusted(() => sendToSession(hub, { session_id: sessionId, text: fix.text }, newIdempotencyKey()));
      setFix(null);
      toast.show({ text: copy.fixSent });
    });
    setSendingFix(false);
  };

  const confirmBlock = (title: string, body: string, action: string, risky = false) => (
    <section className="git__confirm" role="alertdialog" aria-label={title}>
      <h3 className="t-headline">{title}</h3>
      <p>{body}</p>
      <div className="git__row">
        <button type="button" className="button" data-autofocus onClick={() => setConfirm(null)}>
          {copy.cancel}
        </button>
        <button type="button" className={`button ${risky ? 'button--danger' : 'button--primary'}`} onClick={() => void confirmAction()}>
          {action}
        </button>
      </div>
    </section>
  );

  return (
    <Dialog
      title={copy.title(machine)}
      onClose={onClose}
      size="wide"
      footer={
        <button type="button" className="button button--primary" onClick={onClose}>
          {copy.close}
        </button>
      }
    >
      <div className="git">
        {query.isPending ? <p className="t-secondary">{copy.reading}</p> : null}
        {notice ? <p className="t-footnote">{notice}</p> : null}
        {problem ? (
          <p className="field__error" role="alert">
            {problem}
          </p>
        ) : null}
        {state ? (
          <>
            <p className="git__branch t-headline" data-hub-content>
              {branch ? copy.branch(branch) : copy.detached}
            </p>
            <p className="t-footnote t-secondary">
              {state.upstream ? copy.aheadBehind(state.ahead ?? 0, state.behind ?? 0) : copy.noUpstream}
            </p>
            <h3 className="t-subheadline">{copy.files}</h3>
            {fileCount === 0 ? (
              <p className="t-secondary">{copy.nothingToCommit}</p>
            ) : (
              <ul className="git__files t-mono" aria-label={copy.files}>
                {state.files.map((file) => (
                  <li key={file.path} data-hub-content>
                    <span className="git__status">{file.status}</span> {file.path}
                  </li>
                ))}
              </ul>
            )}
            {state.truncated ? <p className="t-footnote t-secondary">{copy.truncated}</p> : null}
            <div className="git__row">
              <PendingButton pending={waiting(lastOf(view, 'state'))} stage={copy.reading} onClick={() => void run(() => refreshGit(hub, sessionId))}>
                {copy.refresh}
              </PendingButton>
            </div>

            <h3 className="t-subheadline">{copy.commitTitle}</h3>
            <div className="field">
              <label className="field__label" htmlFor={ids.message}>
                {copy.messageLabel}
              </label>
              <textarea
                id={ids.message}
                className="field__input t-mono"
                rows={5}
                value={message}
                maxLength={MESSAGE_MAX}
                disabled={!ready || fileCount === 0}
                onChange={(event) => setMessage(event.target.value)}
              />
            </div>
            {requestFailure(drafted) ? (
              <p className="field__error" role="alert">
                {requestFailure(drafted)}
              </p>
            ) : null}
            <div className="git__row">
              <PendingButton
                pending={drafting}
                stage={copy.drafting}
                disabled={!drafting && (!ready || fileCount === 0 || busy)}
                onClick={() => setConfirm('draft')}
              >
                {copy.draft}
              </PendingButton>
              <PendingButton
                className="button--primary"
                pending={committing}
                stage={copy.committing}
                disabled={!committing && (!ready || fileCount === 0 || !message.trim() || busy)}
                onClick={() => setConfirm('commit')}
              >
                {copy.commit}
              </PendingButton>
            </div>
            {confirm === 'draft' ? confirmBlock(copy.draftConfirmTitle, copy.draftConfirmBody, copy.draftConfirm) : null}
            {confirm === 'commit' ? confirmBlock(copy.commitConfirmTitle, copy.commitConfirmBody(fileCount, branch), copy.commitConfirm) : null}
            {commitRequest?.state === 'done' ? <p className="t-footnote">{copy.committed}</p> : null}

            {failedWrite ? (
              <section className="git__failed" role="group" aria-label={failedWrite.code === 'hook_failed' ? copy.hookTitle : copy.rejectedTitle}>
                <h3 className="t-subheadline">{failedWrite.code === 'hook_failed' ? copy.hookTitle : copy.rejectedTitle}</h3>
                <p className="t-footnote t-secondary">{copy.output}</p>
                <pre className="git__output t-mono" data-hub-content>
                  {failedWrite.detail ?? ''}
                </pre>
                {fix?.request === failedWrite.id ? (
                  <div className="field">
                    <label className="field__label" htmlFor={ids.fix}>
                      {copy.fixTitle}
                    </label>
                    <textarea id={ids.fix} className="field__input t-mono" rows={8} value={fix.text} onChange={(event) => setFix({ ...fix, text: event.target.value })} />
                    <span className="field__help">{copy.fixHelp}</span>
                    <div className="git__row">
                      <button type="button" className="button" onClick={() => setFix(null)}>
                        {copy.cancel}
                      </button>
                      <PendingButton className="button--primary" pending={sendingFix} expecting="seconds" disabled={!sendingFix && !fix.text.trim()} onClick={() => void sendFix()}>
                        {copy.fixSend}
                      </PendingButton>
                    </div>
                  </div>
                ) : (
                  <div className="git__row">
                    <PendingButton pending={askingFix} expecting="seconds" onClick={() => void askFix(failedWrite)}>
                      {copy.askFix}
                    </PendingButton>
                  </div>
                )}
              </section>
            ) : null}

            <h3 className="t-subheadline">{copy.pushTitle}</h3>
            <div className="git__row">
              <PendingButton pending={pushing} stage={copy.pushing} disabled={!pushing && (!canPush || busy)} onClick={() => setConfirm('push')}>
                {copy.push}
              </PendingButton>
            </div>
            {confirm === 'push' ? confirmBlock(copy.pushConfirmTitle, copy.pushConfirmBody(branch), copy.pushConfirm) : null}
            {pushRequest?.state === 'done' ? <p className="t-footnote">{copy.pushed}</p> : null}
            {requestFailure(pushRequest) && pushRequest?.code !== 'push_rejected' ? (
              <p className="field__error" role="alert">
                {requestFailure(pushRequest)}
              </p>
            ) : null}

            <h3 className="t-subheadline git__risky">{copy.forceTitle}</h3>
            <p className="t-footnote t-secondary">{PROTECTED.includes(branch) ? copy.forceProtected : copy.forceWarning}</p>
            <div className="git__row">
              <PendingButton className="button--danger" pending={forcePushing} expecting="seconds" disabled={!forcePushing && (!canForce || busy)} onClick={() => setConfirm('force')}>
                {copy.force}
              </PendingButton>
            </div>
            {confirm === 'force' ? confirmBlock(copy.forceConfirmTitle, copy.forceConfirmBody(branch), copy.forceConfirm, true) : null}

            <h3 className="t-subheadline">{copy.prTitle}</h3>
            {state.repo ? (
              <>
                <p className="t-footnote t-secondary">{copy.prHosts}</p>
                {!pushed ? <p className="t-footnote">{copy.prNeedsPush}</p> : null}
                <div className="git__row">
                  <button type="button" className="button" disabled={!ready || !pushed} aria-expanded={prOpen} onClick={() => setPrOpen(!prOpen)}>
                    {copy.pr}
                  </button>
                </div>
                {prOpen && pushed ? <PullRequestForm sessionId={sessionId} head={state.head} view={view} onRun={run} onDone={() => setPrOpen(false)} /> : null}
              </>
            ) : (
              <p className="t-footnote t-secondary">{copy.errors.host_unreachable}</p>
            )}
          </>
        ) : null}
      </div>
    </Dialog>
  );
}

function PullRequestForm({
  sessionId,
  head,
  view,
  onRun,
  onDone,
}: {
  sessionId: string;
  head: string;
  view: GitView | undefined;
  onRun: (work: () => Promise<unknown>) => Promise<void>;
  onDone: () => void;
}) {
  const copy = gitCopy;
  const toast = useToast();
  const ids = { base: useId(), title: useId(), body: useId(), draft: useId() };
  const [loaded, setLoaded] = useState<PullDraft | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [base, setBase] = useState('');
  const [isDraft, setIsDraft] = useState(false);
  const [confirming, setConfirming] = useState<'model' | 'open' | null>(null);
  const [opening, setOpening] = useState(false);
  const [asking, setAsking] = useState(false);
  const applied = useRef(new Set<string>());
  const written = lastOf(view, 'draft', 'pull_request');

  useEffect(() => {
    let alive = true;
    void getPullDraft(hub, sessionId)
      .then((found) => {
        if (!alive) return;
        setLoaded(found);
        setTitle(found.title);
        setBody(found.body);
        setBase(found.base);
        setIsDraft(found.draft);
      })
      .catch((error) => alive && setProblem(gitErrorText(error)));
    return () => {
      alive = false;
    };
  }, [sessionId]);

  useEffect(() => {
    if (written?.state === 'done' && written.draft && !applied.current.has(written.id)) {
      applied.current.add(written.id);
      if (written.draft.title) setTitle(written.draft.title);
      if (written.draft.body !== null) setBody(written.draft.body);
    }
  }, [written]);

  if (!loaded) {
    return problem ? (
      <p className="field__error" role="alert">
        {problem}
      </p>
    ) : (
      <p className="t-secondary">{copy.prReading}</p>
    );
  }

  const open = async () => {
    setConfirming(null);
    setOpening(true);
    setProblem(null);
    try {
      const made = await trusted(() => openPullRequest(hub, sessionId, { title: title.trim(), body, base: base.trim(), head: loaded.head, draft: isDraft }));
      toast.show({ text: copy.prOpened(made.number) });
      onDone();
    } catch (error) {
      setProblem(gitErrorText(error));
    } finally {
      setOpening(false);
    }
  };

  return (
    <section className="git__pr" aria-label={copy.prTitle}>
      <p className="t-footnote t-secondary" data-hub-content>
        {copy.prSummary(loaded.repo, loaded.head, base.trim() || loaded.base)}
      </p>
      {loaded.template ? <p className="t-footnote t-secondary">{copy.prTemplate}</p> : null}
      <div className="field">
        <label className="field__label" htmlFor={ids.base}>
          {copy.prBase}
        </label>
        <input id={ids.base} className="field__input t-mono" value={base} spellCheck={false} onChange={(event) => setBase(event.target.value)} />
      </div>
      <div className="field">
        <label className="field__label" htmlFor={ids.title}>
          {copy.prTitleLabel}
        </label>
        <input id={ids.title} className="field__input" value={title} maxLength={250} onChange={(event) => setTitle(event.target.value)} />
      </div>
      <div className="field">
        <label className="field__label" htmlFor={ids.body}>
          {copy.prBodyLabel}
        </label>
        <textarea id={ids.body} className="field__input" rows={8} value={body} onChange={(event) => setBody(event.target.value)} />
      </div>
      <label className="git__check" htmlFor={ids.draft}>
        <input id={ids.draft} type="checkbox" checked={isDraft} onChange={(event) => setIsDraft(event.target.checked)} />
        {copy.prDraftSwitch}
      </label>
      {requestFailure(written) ? (
        <p className="field__error" role="alert">
          {requestFailure(written)}
        </p>
      ) : null}
      {problem ? (
        <p className="field__error" role="alert">
          {problem}
        </p>
      ) : null}
      <div className="git__row">
        <PendingButton pending={asking || waiting(written)} stage={copy.drafting} onClick={() => setConfirming('model')}>
          {copy.draft}
        </PendingButton>
        <PendingButton
          className="button--primary"
          pending={opening}
          stage={copy.prOpening}
          disabled={!title.trim() || !base.trim()}
          onClick={() => setConfirming('open')}
        >
          {copy.prConfirm}
        </PendingButton>
      </div>
      {confirming === 'model' ? (
        <section className="git__confirm" role="alertdialog" aria-label={copy.draftConfirmTitle}>
          <h3 className="t-headline">{copy.draftConfirmTitle}</h3>
          <p>{copy.draftConfirmBody}</p>
          <div className="git__row">
            <button type="button" className="button" onClick={() => setConfirming(null)}>
              {copy.cancel}
            </button>
            <button
              type="button"
              className="button button--primary"
              onClick={() => {
                setConfirming(null);
                setAsking(true);
                void onRun(() => trusted(() => draftGitText(hub, sessionId, { scope: 'pull_request', head }))).finally(() => setAsking(false));
              }}
            >
              {copy.draftConfirm}
            </button>
          </div>
        </section>
      ) : null}
      {confirming === 'open' ? (
        <section className="git__confirm" role="alertdialog" aria-label={copy.prConfirm}>
          <h3 className="t-headline">{copy.prConfirm}</h3>
          <p data-hub-content>{copy.prSummary(loaded.repo, loaded.head, base.trim())}</p>
          <p data-hub-content>{title.trim()}</p>
          <div className="git__row">
            <button type="button" className="button" onClick={() => setConfirming(null)}>
              {copy.cancel}
            </button>
            <button type="button" className="button button--primary" onClick={() => void open()}>
              {copy.prConfirm}
            </button>
          </div>
        </section>
      ) : null}
    </section>
  );
}
