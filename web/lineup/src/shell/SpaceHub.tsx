/**
 * Pro and Perso on a phone (`/space/pro`, `/space/perso`, the native `HubScreen`): every place
 * of the space with what it is for and what needs the user there.
 */

import { Link, Navigate, useParams } from 'react-router';
import { paths } from '../app/links';
import { Icon } from '../design/Icon';
import { PendingPromptsBadge } from '../features/sessions/remote/entry';
import { useOverview } from '../shared/useOverview';
import { shellCopy } from './copy';
import { hubPlaces } from './places';

export function SpaceHub() {
  const { space } = useParams();
  const data = useOverview().data?.data;
  if (space !== 'pro' && space !== 'perso') return <Navigate to={paths.today()} replace />;
  return (
    <section className="space-hub" aria-labelledby="space-hub-title">
      <h1 className={`t-large-title${space === 'perso' ? ' t-rounded' : ''}`} id="space-hub-title">
        {shellCopy.groups[space]}
      </h1>
      <ul className="space-hub__list">
        {hubPlaces(space).map((place) => {
          const count = data && place.count ? place.count(data, space) : 0;
          return (
            <li key={place.id}>
              <Link to={place.to} className="space-hub__row">
                <span className="place-tile" style={{ color: place.color }}>
                  <Icon name={place.icon} size={18} />
                </span>
                <span className="space-hub__text">
                  <span className="space-hub__title">{place.title}</span>
                  <span className="space-hub__about">{place.about}</span>
                </span>
                {count > 0 ? <span className="space-hub__count">{count}</span> : null}
                {place.id === 'sessions' ? <PendingPromptsBadge /> : null}
                <Icon name="chevronRight" size={14} />
              </Link>
            </li>
          );
        })}
      </ul>
    </section>
  );
}
