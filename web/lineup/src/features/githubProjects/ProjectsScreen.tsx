/**
 * Réglages › GitHub Projects (docs/hub-api.md §38): the projects the hub's GitHub token reaches,
 * each opening as a board by its Status field or as a table.
 */

import { useQuery } from '@tanstack/react-query';
import { Link } from 'react-router';
import { paths } from '../../app/links';
import { hub } from '../../api/hub';
import { githubProjectsQuery } from '../../api/githubProjects';
import { Icon } from '../../design/Icon';
import { AssistantPage, AssistantProblem } from '../settings/AssistantParts';
import { githubProjectsCopy as copy } from './copy';
import { projectErrorText } from './model';

export function ProjectsScreen() {
  const found = useQuery(githubProjectsQuery(hub));
  return (
    <AssistantPage title={copy.title}>
      <p className="t-secondary">{copy.subtitle}</p>
      {found.isPending ? <p className="t-secondary">{copy.loading}</p> : null}
      {found.isError ? <AssistantProblem text={projectErrorText(found.error)} onRetry={() => void found.refetch()} /> : null}
      {found.data ? (
        <div className="settings__group">
          {found.data.projects.length === 0 ? <p className="t-secondary">{copy.list.empty}</p> : null}
          <ul className="settings__links" data-testid="github-projects">
            {found.data.projects.map((project) => (
              <li key={project.id}>
                <Link
                  to={paths.githubProject(project.id)}
                  state={{ back: { to: paths.githubProjects(), label: copy.project.back } }}
                  className="settings__link"
                  aria-label={copy.list.open(project.title)}
                  data-testid={`github-project-${project.id}`}
                >
                  <span className="t-headline">{project.title}</span>
                  <span className="t-subheadline t-secondary">
                    {project.owner} · #{project.number}
                    {project.closed ? ` · ${copy.list.closed}` : ''}
                    {project.description ? ` · ${project.description}` : ''}
                  </span>
                  <Icon name="chevronRight" size={14} />
                </Link>
              </li>
            ))}
          </ul>
          {found.data.more ? <p className="t-footnote t-secondary">{copy.list.more}</p> : null}
        </div>
      ) : null}
    </AssistantPage>
  );
}
