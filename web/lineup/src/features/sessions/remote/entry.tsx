/** Where the remote part shows outside its own screens: the list's bar and the start sheet. */

import { useEffect, useState } from 'react';
import { Link, useLocation } from 'react-router';
import { paths } from '../../../app/links';
import { Icon } from '../../../design/Icon';
import { remoteCopy } from './copy';
import { NewSessionDialog } from './NewSessionDialog';
import type { StartSourceInput } from '../../../api/sessionsRemote';
import { fromIssueOffered, useRemoteStatus } from './queries';
import './remote.css';

/** « Nouvelle session » and the way to the computers' switches, above the list. */
export function SessionsRemoteBar() {
  const status = useRemoteStatus();
  const [starting, setStarting] = useState(false);
  const location = useLocation();
  const asked = (location.state as { newSession?: boolean } | null)?.newSession === true;
  useEffect(() => {
    if (asked) setStarting(true);
  }, [asked, location.key]);
  if (!status.data) return null;
  return (
    <div className="remote-bar">
      <button type="button" className="button button--primary" onClick={() => setStarting(true)}>
        <Icon name="plus" size={14} />
        {remoteCopy.start.button}
      </button>
      <Link
        to={paths.sessionsSettings()}
        className="button button--icon"
        aria-label={remoteCopy.settings.section}
        title={remoteCopy.settings.section}
      >
        <Icon name="settings" size={16} />
      </Link>
      {starting ? <NewSessionDialog status={status.data} onClose={() => setStarting(false)} /> : null}
    </div>
  );
}

/** New session opened from an issue's or a pull request's page, pre-filled with it. */
export function StartFromSourceSheet({ source, onClose }: { source: StartSourceInput; onClose: () => void }) {
  const status = useRemoteStatus();
  if (!status.data) return null;
  return <NewSessionDialog status={status.data} onClose={onClose} prefill={source} />;
}

/** Whether an issue's or a pull request's page offers "Start a session". */
export function startFromSourceOffered(): boolean {
  return fromIssueOffered();
}

