/** The files a turn changed, at its end in the transcript; each opens the session's changes at that file. */

import { Link } from 'react-router';
import { paths } from '../../../app/links';
import { Icon } from '../../../design/Icon';
import { changesCopy } from './copy';
import { fileName } from './turnFiles';
import './changes.css';

/** File names shown before "and N more". */
const SHOWN = 6;

export function TurnFilesCard({ sessionId, files }: { sessionId: string; files: readonly string[] }) {
  const shown = files.slice(0, SHOWN);
  const more = files.length - shown.length;
  return (
    <div className="turn-files" role="group" aria-label={changesCopy.turnFiles(files.length)}>
      <Link className="turn-files__title" to={paths.sessionChanges(sessionId)} title={changesCopy.turnOpenAll}>
        <Icon name="branch" size={13} />
        <span>{changesCopy.turnFiles(files.length)}</span>
        <Icon name="chevronRight" size={12} />
      </Link>
      <ul className="turn-files__list">
        {shown.map((path) => (
          <li key={path}>
            <Link className="t-mono" to={paths.sessionChanges(sessionId, path)} title={path} aria-label={changesCopy.turnOpen(path)}>
              {fileName(path)}
            </Link>
          </li>
        ))}
        {more > 0 ? <li className="t-secondary">{changesCopy.turnMore(more)}</li> : null}
      </ul>
    </div>
  );
}
