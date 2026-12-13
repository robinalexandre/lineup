/** The recent races above the Sessions list, each a link to its runs side by side (§8.10). */

import { Link } from 'react-router';
import { paths } from '../../../app/links';
import { StatusGlyph } from '../../../design/components';
import type { Race } from '../../../api/sessionsRemote';
import { useRaces } from '../remote/queries';
import { raceCopy } from './copy';
import './race.css';

function raceWork(race: Race) {
  if (race.runs.some((run) => run.state === 'queued' || run.state === 'running')) return 'working' as const;
  return race.kept ? ('done' as const) : ('idle' as const);
}

export function RacesStrip() {
  const races = useRaces();
  // Nothing while it loads, on a hub without races, or with none yet: the list stays first.
  if (!races.data || races.data.length === 0) return null;
  return (
    <nav className="races-strip" aria-label={raceCopy.racesHint}>
      <span className="t-caption">{raceCopy.races}</span>
      <ul className="races-strip__list">
        {races.data.slice(0, 5).map((race) => (
          <li key={race.id}>
            <Link className="chip" to={paths.sessionRace(race.id)}>
              <StatusGlyph work={raceWork(race)} decorative /> {race.title ?? raceCopy.title} · {raceCopy.runsCount(race.runs.length)}
            </Link>
          </li>
        ))}
      </ul>
    </nav>
  );
}
