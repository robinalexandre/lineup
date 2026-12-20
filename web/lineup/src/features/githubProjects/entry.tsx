import { Link } from 'react-router';
import { paths } from '../../app/links';
import { Icon } from '../../design/Icon';
import { githubProjectsCopy as copy } from './copy';
import { useProjectsOffered } from './model';

/** A row of Réglages' features group, shown while the dev activity is on. */
export function GithubProjectsSettingsLink() {
  if (!useProjectsOffered()) return null;
  return (
    <Link to={paths.githubProjects()} className="settings__link">
      <span className="t-headline">{copy.title}</span>
      <span className="t-subheadline t-secondary">{copy.linkFooter}</span>
      <Icon name="chevronRight" size={14} />
    </Link>
  );
}
