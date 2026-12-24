/**
 * The detail pane before anything is open: what this place is for, and how to fill the pane,
 * instead of a blank half window.
 */

import { useLocation } from 'react-router';
import { Icon } from '../design/Icon';
import { commonCopy } from '../shared/copy';
import { shellCopy } from './copy';
import { currentPlace, type PlaceId } from './places';

const CREATES_WITH_N: PlaceId[] = ['proReminders', 'persoReminders', 'handoffs'];

export function PlaceIntro() {
  const { pathname, search, state } = useLocation();
  const place = currentPlace(pathname, new URLSearchParams(search), state);
  return (
    <div className="place-intro">
      {place ? (
        <>
          <span className="place-tile place-tile--large" style={{ color: place.color }}>
            <Icon name={place.icon} size={26} />
          </span>
          <p className="t-title3">{place.about}</p>
        </>
      ) : null}
      <p className="t-secondary">{commonCopy.nothingSelected}</p>
      <p className="t-secondary t-footnote">
        {shellCopy.introKeys}
        {place && CREATES_WITH_N.includes(place.id) ? ` ${shellCopy.introNew}` : null}
      </p>
    </div>
  );
}
