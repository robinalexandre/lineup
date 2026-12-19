/**
 * One GitHub project (docs/hub-api.md §38): a board by its Status field, cards moved from a
 * menu and written back to GitHub, or a table of every field. A move carries what the app
 * showed; a card that changed in the meantime is refreshed and nothing is moved.
 */

import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState } from 'react';
import { useParams } from 'react-router';
import { hub } from '../../api/hub';
import { githubProjectKey, githubProjectQuery, moveCard, type ProjectCard, type ProjectView } from '../../api/githubProjects';
import { useToast } from '../../shared/toast';
import { AssistantPage, AssistantProblem } from '../settings/AssistantParts';
import { githubProjectsCopy as copy } from './copy';
import { cardLabel, codeOf, columnsOf, httpsUrl, projectErrorText } from './model';
import './githubProjects.css';

export function ProjectScreen() {
  const { id = '' } = useParams();
  const [field, setField] = useState<string | null>(null);
  const [view, setView] = useState<'board' | 'table'>('board');
  const found = useQuery(githubProjectQuery(hub, id, field));
  const data = found.data;
  const title = data?.project.title ?? copy.title;
  const shown = data?.board ? view : 'table';
  return (
    <AssistantPage title={title}>
      {found.isPending ? <p className="t-secondary">{copy.loading}</p> : null}
      {found.isError ? <AssistantProblem text={projectErrorText(found.error)} onRetry={() => void found.refetch()} /> : null}
      {data ? (
        <>
          <div className="gh-project__bar">
            {data.board ? (
              <div role="group" aria-label={copy.project.views} className="gh-project__views">
                <button type="button" className="button" aria-pressed={shown === 'board'} onClick={() => setView('board')}>
                  {copy.project.board}
                </button>
                <button type="button" className="button" aria-pressed={shown === 'table'} onClick={() => setView('table')}>
                  {copy.project.table}
                </button>
              </div>
            ) : null}
            <GroupBy view={data} chosen={field} onChange={setField} />
            <span className="t-footnote t-secondary">{copy.project.count(data.items.length)}</span>
          </div>
          {data.board === null ? <p className="t-footnote t-secondary">{copy.project.noBoard}</p> : null}
          {data.board !== null && !data.write ? <p className="t-footnote t-secondary">{copy.project.actionsOff}</p> : null}
          {data.truncated ? <p className="t-footnote t-secondary">{copy.project.truncated(data.items.length)}</p> : null}
          {data.items.length === 0 ? <p className="t-secondary">{copy.project.empty}</p> : null}
          {shown === 'board' ? <Board projectId={id} view={data} field={field} /> : <Table view={data} />}
        </>
      ) : null}
    </AssistantPage>
  );
}

function GroupBy({ view, chosen, onChange }: { view: ProjectView; chosen: string | null; onChange: (field: string | null) => void }) {
  const id = useId();
  const selects = view.fields.filter((f) => f.type === 'single_select');
  if (selects.length < 2) return null;
  return (
    <label htmlFor={id} className="gh-project__group">
      <span className="t-footnote">{copy.project.groupBy}</span>
      <select id={id} value={chosen ?? view.board?.id ?? ''} onChange={(event) => onChange(event.target.value || null)}>
        {selects.map((f) => (
          <option key={f.id} value={f.id}>
            {f.name}
          </option>
        ))}
      </select>
    </label>
  );
}

function Board({ projectId, view, field }: { projectId: string; view: ProjectView; field: string | null }) {
  const toast = useToast();
  const queryClient = useQueryClient();
  const board = view.board;
  const [shown, setShown] = useState<Record<string, number>>({});
  const refresh = () => void queryClient.invalidateQueries({ queryKey: githubProjectKey(projectId, field) });
  const move = useMutation({
    mutationFn: ({ card, option }: { card: ProjectCard; option: string | null }) =>
      moveCard(hub, projectId, card, option, board?.id ?? ''),
    onSuccess: (_done, { option }) => {
      const name = board?.options?.find((o) => o.id === option)?.name ?? copy.project.noStatus;
      toast.show({ text: copy.project.moved(name) });
      refresh();
    },
    onError: (error) => {
      toast.show({ text: codeOf(error) === 'card_changed' ? copy.project.changed : projectErrorText(error) });
      refresh();
    },
  });
  return (
    <div className="gh-board" data-testid="github-board">
      {columnsOf(view).map((column) => (
        <section key={column.id ?? 'none'} className="gh-board__column" aria-label={column.name} data-testid={`column-${column.id ?? 'none'}`}>
          <h2 className="t-headline">
            {column.name} <span className="t-footnote t-secondary">{column.cards.length}</span>
          </h2>
          <ul className="gh-board__cards">
            {column.cards.slice(0, shown[column.id ?? 'none'] ?? COLUMN_SHOWN).map((card) => (
              <li key={card.id} className="gh-card" data-testid={`card-${card.id}`}>
                <CardTitle card={card} />
                <span className="t-footnote t-secondary">{cardLabel(card)}</span>
                {view.write ? (
                  <select
                    aria-label={copy.project.moveTo(card.title)}
                    value=""
                    disabled={move.isPending}
                    onChange={(event) => {
                      const option = event.target.value;
                      if (option) move.mutate({ card, option: option === '-' ? null : option });
                    }}
                  >
                    <option value="">{copy.project.moveHint}</option>
                    {(board?.options ?? [])
                      .filter((option) => option.id !== card.status)
                      .map((option) => (
                        <option key={option.id} value={option.id}>
                          {option.name}
                        </option>
                      ))}
                    {card.status !== null ? <option value="-">{copy.project.noStatus}</option> : null}
                  </select>
                ) : null}
              </li>
            ))}
          </ul>
          {column.cards.length > (shown[column.id ?? 'none'] ?? COLUMN_SHOWN) ? (
            <button
              type="button"
              className="button button--plain"
              onClick={() =>
                setShown((was) => ({ ...was, [column.id ?? 'none']: (was[column.id ?? 'none'] ?? COLUMN_SHOWN) + COLUMN_SHOWN }))
              }
            >
              {copy.project.showMore(column.cards.length - (shown[column.id ?? 'none'] ?? COLUMN_SHOWN))}
            </button>
          ) : null}
        </section>
      ))}
    </div>
  );
}

/** A long board stays usable: each column shows this many cards, then offers the rest. */
const COLUMN_SHOWN = 50;
const ROWS_SHOWN = 200;

function CardTitle({ card }: { card: ProjectCard }) {
  const url = httpsUrl(card.url);
  return (
    <span className="t-body">
      {url ? (
        <a href={url} target="_blank" rel="noreferrer noopener" aria-label={copy.project.open(card.title)}>
          {card.title}
        </a>
      ) : (
        card.title
      )}
    </span>
  );
}

function Table({ view }: { view: ProjectView }) {
  const options = new Map((view.board?.options ?? []).map((option) => [option.id, option.name]));
  const others = view.fields.filter((f) => f.id !== view.board?.id);
  const [rows, setRows] = useState(ROWS_SHOWN);
  return (
    <div className="gh-table__wrap">
      <table className="gh-table" data-testid="github-table">
        <thead>
          <tr>
            <th scope="col">{copy.project.columns.title}</th>
            {view.board ? <th scope="col">{copy.project.columns.status}</th> : null}
            {others.map((f) => (
              <th key={f.id} scope="col">
                {f.name}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {view.items.slice(0, rows).map((card) => (
            <tr key={card.id} data-testid={`row-${card.id}`}>
              <td>
                <CardTitle card={card} /> <span className="t-footnote t-secondary">{cardLabel(card)}</span>
              </td>
              {view.board ? <td>{(card.status && options.get(card.status)) || copy.project.noStatus}</td> : null}
              {others.map((f) => (
                <td key={f.id}>{card.values[f.id] ?? ''}</td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
      {view.items.length > rows ? (
        <button type="button" className="button button--plain" onClick={() => setRows((n) => n + ROWS_SHOWN)}>
          {copy.project.showMore(view.items.length - rows)}
        </button>
      ) : null}
    </div>
  );
}
