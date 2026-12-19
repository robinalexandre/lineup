import { Link } from 'react-router';
import { paths } from '../../app/links';
import { Icon } from '../../design/Icon';
import { offers } from '../../shared/assistant';
import { toolsCopy as copy } from './copy';

/** A row of Réglages' features group, shown while the hub lists `mcp_server`. */
export function ToolsSettingsLink() {
  if (!offers('mcp_server')) return null;
  return (
    <Link to={paths.tools()} className="settings__link">
      <span className="t-headline">{copy.title}</span>
      <span className="t-subheadline t-secondary">{copy.linkFooter}</span>
      <Icon name="chevronRight" size={14} />
    </Link>
  );
}
