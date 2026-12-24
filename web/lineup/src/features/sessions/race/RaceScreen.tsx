/**
 * A race's runs side by side (docs/hub-api.md §8.10): each run's agent and model, its state,
 * the diff its computer reported (in the PR files' rendering), a best-effort tests result read
 * from its transcript, its quota share and API-price equivalent, and "Keep this one". Keeping
 * stops the others; nothing is merged or pushed, and their worktrees go by the clean-up rules.
 */

import { useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { Link, useParams } from 'react-router';
import { isHubError } from '../../../api/errors';
import { hub } from '../../../api/hub';
import { keepRaceRun, type Race, type RaceRun } from '../../../api/sessionsRemote';
import { paths } from '../../../app/links';
import { EmptyState, StatusGlyph } from '../../../design/components';
import { ConfirmDialog } from '../../../design/Dialog';
import { Icon } from '../../../design/Icon';
import { PendingButton } from '../../../design/PendingButton';
import { commonCopy } from '../../../shared/copy';
import { useToast } from '../../../shared/toast';
import { commandWorkStatus } from '../../../shared/workStatus';
import { ReadOnlyFileDiff } from '../../dev/PullRequestFiles';
import '../../dev/dev.css';
import { agentName, remoteErrorText } from '../remote/model';
import { RACES_KEY, trusted, useRace } from '../remote/queries';
import '../remote/remote.css';
import { usageCopy } from '../usage/copy';
import { usageLine } from '../usage/model';
import { useTightestWindow } from '../usage/queries';
import '../usage/usage.css';
import { raceCopy } from './copy';
import './race.css';

export function RaceScreen() {
  const { id = '' } = useParams();
  const race = useRace(id);
  const titleId = useId();
  const queryClient = useQueryClient();
  const toast = useToast();
  const [asking, setAsking] = useState<RaceRun | null>(null);
  const [keeping, setKeeping] = useState<string | null>(null);
  const [problem, setProblem] = useState<string | null>(null);

  const keep = async (run: RaceRun) => {
    setAsking(null);
    setKeeping(run.session_id);
    setProblem(null);
    try {
      const kept = await trusted(() => keepRaceRun(hub, id, run.session_id));
      queryClient.setQueryData<Race>([...RACES_KEY, id], kept);
      void queryClient.invalidateQueries({ queryKey: RACES_KEY });
      toast.show({ text: raceCopy.keptToast });
    } catch (error) {
      setProblem(remoteErrorText(error));
    } finally {
      setKeeping(null);
    }
  };

  let body;
  if (race.isPending) {
    body = (
      <p className="t-secondary" aria-busy="true">
        {raceCopy.loading}
      </p>
    );
  } else if (race.isError) {
    body = (
      <EmptyState action={{ label: commonCopy.retry, onClick: () => void race.refetch() }}>
        {isHubError(race.error, 'not_found') ? raceCopy.missing : remoteErrorText(race.error)}
      </EmptyState>
    );
  } else {
    const data = race.data;
    body = (
      <>
        <p className="t-secondary race__meta">
          {[data.machine, data.repo].filter(Boolean).join(' · ')}
          {data.kept ? ` · ${raceCopy.keptOne}` : ''}
        </p>
        <div className="race__runs">
          {data.runs.map((run) => (
            <RunColumn
              key={run.index}
              run={run}
              canKeep={data.kept === null}
              busy={keeping !== null}
              keeping={keeping === run.session_id}
              onKeep={() => setAsking(run)}
            />
          ))}
        </div>
      </>
    );
  }

  return (
    <section className="settings race" aria-labelledby={titleId}>
      <Link className="button button--plain settings__back" to={paths.sessions()}>
        <Icon name="back" size={14} />
        {raceCopy.back}
      </Link>
      <h1 className="t-large-title" id={titleId}>
        {race.data?.title ?? raceCopy.title}
      </h1>
      {problem ? (
        <p className="assistant__problem" role="alert">
          <Icon name="attention" size={14} />
          <span>{problem}</span>
        </p>
      ) : null}
      {body}
      {asking ? (
        <ConfirmDialog
          title={raceCopy.keepTitle}
          message={raceCopy.keepBody}
          confirm={raceCopy.keepConfirm}
          cancel={commonCopy.cancel}
          destructive={false}
          onConfirm={() => void keep(asking)}
          onCancel={() => setAsking(null)}
        />
      ) : null}
    </section>
  );
}

function RunColumn({
  run,
  canKeep,
  busy,
  keeping,
  onKeep,
}: {
  run: RaceRun;
  canKeep: boolean;
  busy: boolean;
  keeping: boolean;
  onKeep: () => void;
}) {
  const headingId = useId();
  const state = run.state ?? 'unknown';
  const usage = usageLine(run.session?.usage, useTightestWindow());
  const name = [agentName(run.agent), run.model].filter(Boolean).join(' · ');
  return (
    <article className={`race-run${run.outcome ? ` race-run--${run.outcome}` : ''}`} aria-labelledby={headingId}>
      <header className="race-run__head">
        <h2 className="t-headline race-run__title" id={headingId}>
          {raceCopy.run(run.index)} · {name}
        </h2>
        {run.outcome ? (
          <span className={`chip${run.outcome === 'kept' ? '' : ' chip--amber'}`}>
            {run.outcome === 'kept' ? raceCopy.kept : raceCopy.discarded}
          </span>
        ) : null}
      </header>
      <p className="race-run__state">
        <StatusGlyph work={commandWorkStatus(state)} decorative />
        <span>{raceCopy.state[state] ?? raceCopy.state.unknown}</span>
      </p>
      {run.branch ? <p className="t-caption t-mono">{raceCopy.branch(run.branch)}</p> : null}
      {usage ? (
        <p className="session-row__usage race-run__usage">
          {usage.quota.map((share) => (
            <span key={share} className="session-row__quota" title={usageCopy.quotaTitle}>
              {share}
            </span>
          ))}
          {usage.cost ? (
            <span className="session-row__cost" title={usageCopy.costTitle}>
              {usage.cost}
            </span>
          ) : null}
        </p>
      ) : null}
      <div className="race-run__tests">
        <span className="t-caption">
          {raceCopy.tests} · {raceCopy.testsGuess}
        </span>
        <p className="t-footnote">
          {run.tests === null
            ? raceCopy.testsNone
            : run.tests.ok === true
              ? raceCopy.testsPassed(run.tests.label)
              : run.tests.ok === false
                ? raceCopy.testsFailed(run.tests.label)
                : raceCopy.testsUnknown(run.tests.label)}
        </p>
      </div>
      <div className="race-run__actions">
        <Link className="button button--plain" to={paths.session(run.session_id)}>
          {raceCopy.openSession}
        </Link>
        {canKeep ? (
          <PendingButton className="button--primary" pending={keeping} expecting="seconds" disabled={busy && !keeping} onClick={onKeep}>
            {keeping ? raceCopy.keeping : raceCopy.keep}
          </PendingButton>
        ) : null}
      </div>
      <RunDiff run={run} />
    </article>
  );
}

function RunDiff({ run }: { run: RaceRun }) {
  const diff = run.diff;
  if (!diff) return <p className="t-secondary race-run__empty">{raceCopy.noDiff}</p>;
  return (
    <div className="race-run__diff">
      <p className="t-caption dev-files__counts">
        <span className="tone-text--ok">+{diff.additions}</span> <span className="tone-text--attention">−{diff.deletions}</span>
        {` · ${raceCopy.filesCount(diff.changed_files)}`}
      </p>
      {diff.files && diff.files.length === 0 ? <p className="t-secondary">{raceCopy.noFiles}</p> : null}
      {(diff.files ?? []).map((file) => (
        <ReadOnlyFileDiff key={file.path} file={file} />
      ))}
      {diff.truncated ? <p className="field__help">{raceCopy.diffCut}</p> : null}
    </div>
  );
}
