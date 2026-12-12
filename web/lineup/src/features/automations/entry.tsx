/** The way to Automations from Sessions, on a hub that lists `automations` in `/about`. */

import { Link } from 'react-router';
import { paths } from '../../app/links';
import { Icon } from '../../design/Icon';
import { offers } from '../../shared/assistant';
import { automationsCopy } from './copy';
import './automations.css';

export function AutomationsLink() {
  if (!offers('automations')) return null;
  return (
    <Link to={paths.automations()} className="button button--plain sessions-automations">
      <Icon name="repeat" size={14} />
      {automationsCopy.open}
    </Link>
  );
}
