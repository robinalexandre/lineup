import { Link } from 'react-router';
import { paths } from '../../app/links';
import { Icon } from '../../design/Icon';
import { trackersCopy as copy } from './copy';
import { useTrackersOffered } from './model';

/** A row of Réglages' features group, shown while the dev activity is on. */
export function TrackersSettingsLink() {
  if (!useTrackersOffered()) return null;
  return (
    <Link to={paths.trackers()} className="settings__link">
      <span className="t-headline">{copy.title}</span>
      <span className="t-subheadline t-secondary">{copy.linkFooter}</span>
      <Icon name="chevronRight" size={14} />
    </Link>
  );
}
