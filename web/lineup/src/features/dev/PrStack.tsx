/**
 * The stack a GitHub PR is in (`GET /dev/prs/{id}/stack`, docs/hub-api.md §7.4): the PRs it is
 * stacked on and the ones stacked on it, and "Open a PR on top", which opens a PR whose base is
 * this PR's branch. Also where the PR stands in the repository's merge queue.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useRef, useState } from 'react';
import { Link } from 'react-router';
import { newIdempotencyKey } from '../../api/client';
import { forceMergeQuery, mergeQueueQuery, openOnTop, prStackQuery, type PullRequest, type StackMember } from '../../api/dev';
import { hub } from '../../api/hub';
import { offersForceMerge, offersMergeQueue, offersPrStacks } from '../../api/sessionFeedback';
import { paths } from '../../app/links';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { useToast } from '../../shared/toast';
import { DetailSection, Modal } from './components';
import { prExtrasCopy } from './copy';
import { useConversation } from './PrConversation';
import { Discardable } from './sheets';
import { failureMessage } from './useDev';

const BRANCH = /^[A-Za-z0-9._/-]{1,200}$/;
const TITLE_LIMIT = 256;
const DESCRIPTION_LIMIT = 60_000;

/** The PR's place in its base branch's merge queue; `null` when the server or the repository has none. */
export function useMergeQueue(pr: PullRequest, enabled: boolean) {
  const on = enabled && offersMergeQueue() && pr.host === 'github';
  const query = useQuery({ ...mergeQueueQuery(hub, pr.id), enabled: on });
  return on && query.data?.available ? query.data : null;
}

/** What a merge without waiting would skip; null where GitHub does not let the user do it. */
export function useForceMerge(pr: PullRequest, enabled: boolean) {
  const on = enabled && offersForceMerge() && pr.host === 'github';
  const query = useQuery({ ...forceMergeQuery(hub, pr.id), enabled: on });
  return on && query.data?.available ? query.data : null;
}

export function StackSection({ pr, offline }: { pr: PullRequest; offline: boolean }) {
  const on = offersPrStacks() && pr.host === 'github';
  const query = useQuery({ ...prStackQuery(hub, pr.id, pr.updated ?? ''), enabled: on });
  const talk = useConversation(pr).data;
  const [composing, setComposing] = useState(false);
  if (!on) return null;
  const stack = query.data;
  const canOpen = talk?.can_act === true && talk.state === 'open' && !offline;
  if (!stack || (stack.stack.length < 2 && !canOpen)) return null;
  return (
    <DetailSection
      title={prExtrasCopy.stack.title}
      count={stack.stack.length > 1 ? stack.stack.length : undefined}
      accessory={
        canOpen ? (
          <button type="button" className="button button--plain" onClick={() => setComposing(true)}>
            {prExtrasCopy.stack.onTop}
          </button>
        ) : undefined
      }
    >
      {stack.stack.length > 1 ? (
        <ul className="dev-rows dev-stack">
          {stack.stack.map((member) => (
            <li key={member.number} className="dev-stack__row" style={{ paddingInlineStart: `${member.depth * 16}px` }}>
              <MemberLine member={member} />
            </li>
          ))}
        </ul>
      ) : null}
      {stack.base_gone ? <p className="field__help">{prExtrasCopy.stack.baseGone}</p> : null}
      {stack.forks ? <p className="field__help">{prExtrasCopy.stack.forks}</p> : null}
      {stack.cycle ? <p className="field__help">{prExtrasCopy.stack.cycle}</p> : null}
      {stack.truncated ? <p className="field__help">{prExtrasCopy.stack.truncated}</p> : null}
      {composing && talk ? (
        <StackSheet prId={pr.id} head={talk.head} base={pr.source} onClose={() => setComposing(false)} />
      ) : null}
    </DetailSection>
  );
}

function MemberLine({ member }: { member: StackMember }) {
  const state = prExtrasCopy.stack.state[member.state] ?? member.state;
  const words = `#${member.number} ${member.title}`;
  const tail = `${member.current ? `${prExtrasCopy.stack.here} · ` : ''}${member.draft ? `${prExtrasCopy.stack.draft} · ` : ''}${state}`;
  const line = (
    <>
      <span className="dev-check__name">{words}</span> <span className="t-caption">{tail}</span>
    </>
  );
  if (member.current) return <span aria-current="true">{line}</span>;
  return member.id ? <Link to={paths.pr(member.id)}>{line}</Link> : <span>{line}</span>;
}

function StackSheet({ prId, head, base, onClose }: { prId: string; head: string; base: string; onClose: () => void }) {
  const queryClient = useQueryClient();
  const toast = useToast();
  const [branch, setBranch] = useState('');
  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [draft, setDraft] = useState(false);
  const [sending, setSending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const key = useRef(newIdempotencyKey());
  const ids = { branch: useId(), title: useId(), description: useId() };
  const ready = BRANCH.test(branch) && title.trim() !== '';
  const dirty = branch !== '' || title !== '' || description !== '';
  const reset = () => {
    key.current = newIdempotencyKey();
  };
  const open = async () => {
    if (!ready || sending) return;
    setSending(true);
    setError(null);
    try {
      const answer = await openOnTop(hub, prId, { head, branch, title: title.trim(), description, draft }, key.current);
      void queryClient.invalidateQueries({ queryKey: ['dev'] });
      toast.show({ text: prExtrasCopy.stack.opened(answer.pull.number) });
      onClose();
    } catch (caught) {
      setError(failureMessage(caught));
    } finally {
      setSending(false);
    }
  };
  return (
    <Discardable dirty={dirty} onClose={onClose}>
      {(cancel) => (
        <Modal
          title={prExtrasCopy.stack.sheetTitle}
          onCancel={cancel}
          footer={
            <>
              <button type="button" className="button" onClick={cancel} data-dismiss>
                {commonCopy.cancel}
              </button>
              <PendingButton pending={sending} className="button--primary" onClick={() => void open()} disabled={!ready}>
                {prExtrasCopy.stack.open}
              </PendingButton>
            </>
          }
        >
          <div className="field">
            <label className="field__label" htmlFor={ids.branch}>
              {prExtrasCopy.stack.branch}
            </label>
            <input
              id={ids.branch}
              className="field__input t-mono"
              value={branch}
              autoCapitalize="none"
              autoCorrect="off"
              spellCheck={false}
              onChange={(e) => {
                setBranch(e.target.value.trim());
                reset();
              }}
              data-autofocus
            />
          </div>
          <div className="field">
            <label className="field__label" htmlFor={ids.title}>
              {prExtrasCopy.stack.fieldTitle}
            </label>
            <input
              id={ids.title}
              className="field__input"
              maxLength={TITLE_LIMIT}
              value={title}
              onChange={(e) => {
                setTitle(e.target.value.replace(/[\r\n]+/g, ' '));
                reset();
              }}
            />
          </div>
          <div className="field">
            <label className="field__label" htmlFor={ids.description}>
              {prExtrasCopy.stack.fieldDescription}
            </label>
            <textarea
              id={ids.description}
              className="field__input dev-textarea"
              rows={6}
              maxLength={DESCRIPTION_LIMIT}
              value={description}
              onChange={(e) => {
                setDescription(e.target.value);
                reset();
              }}
            />
            <label>
              <input
                type="checkbox"
                checked={draft}
                onChange={(e) => {
                  setDraft(e.target.checked);
                  reset();
                }}
              />{' '}
              {prExtrasCopy.stack.asDraft}
            </label>
            {error ? (
              <p className="field__error" role="alert">
                {error}
              </p>
            ) : null}
            <p className="field__help">{prExtrasCopy.stack.footnote(base, head.slice(0, 7))}</p>
          </div>
        </Modal>
      )}
    </Discardable>
  );
}
