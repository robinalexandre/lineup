/**
 * Lieux (docs/hub-api.md §15): every place the phone watches with the tasks the assistant runs
 * on arriving or leaving there. The places added in the app are changed and deleted here;
 * home, the spots and the configuration's places only take tasks. A task can be started at
 * once, to try it. « Mes positions » opens here only after this browser's passkey is checked
 * (`PositionsPanel`), the web's stand-in for the native app's Face ID or Touch ID; how long
 * the hub keeps the positions is set here too.
 */

import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useId, useState, type ReactNode } from 'react';
import { hub } from '../../api/hub';
import {
  MAX_ZONES,
  addTask,
  addZone,
  deleteTask,
  deleteZone,
  isBuiltin,
  isEnabled,
  locationSettingsQuery,
  locationTasksQuery,
  locationZonesQuery,
  placeIds,
  placeNames,
  runTask,
  setHistoryDays,
  setLostPhoneHours,
  setTaskEnabled,
  updateTask,
  updateZone,
  type LocationSettings,
  type LocationZone,
  type ZoneTask,
} from '../../api/location';
import { Banner } from '../../design/components';
import { ConfirmDialog } from '../../design/Dialog';
import { Icon } from '../../design/Icon';
import { commonCopy } from '../../shared/copy';
import { useOptimistic } from '../../shared/optimistic';
import { useToast } from '../../shared/toast';
import { AssistantProblem, FormSection } from '../settings/AssistantParts';
import { placesCopy as copy } from './copy';
import { PlaceEditorDialog } from './PlaceEditorDialog';
import { PositionsPanel } from './PositionsPanel';
import {
  keptChoices,
  lostPhoneChoices,
  lostTasks,
  newPlaceDraft,
  newTaskDraft,
  originText,
  placeDraftOf,
  placesErrorText,
  spotsOutOfSeason,
  taskDraftOf,
  whenText,
  zoneIcon,
  type PlaceDraft,
  type TaskDraft,
} from './placesModel';
import { TaskEditorDialog } from './TaskEditorDialog';
import './places.css';

export function PlacesScreen() {
  const titleId = useId();
  const queryClient = useQueryClient();
  const toast = useToast();
  const optimistic = useOptimistic();
  const zonesQuery = useQuery(locationZonesQuery(hub));
  const tasksQuery = useQuery(locationTasksQuery(hub));
  // An older hub has no history setting: the picker stays hidden.
  const settingsQuery = useQuery({ ...locationSettingsQuery(hub), retry: false });
  const [placeDraft, setPlaceDraft] = useState<PlaceDraft | null>(null);
  const [taskDraft, setTaskDraft] = useState<TaskDraft | null>(null);
  const [started, setStarted] = useState<string | null>(null);
  const [lowering, setLowering] = useState<number | null>(null);

  const zones = zonesQuery.data?.zones ?? [];
  // Listed only by a hub that edits the spots; an older one keeps them read-only.
  const spots = zonesQuery.data?.spots;
  const resting = spotsOutOfSeason(spots, zones);
  const tasks = tasksQuery.data?.tasks ?? [];
  const loaded = zonesQuery.data !== undefined;
  const problem = zonesQuery.error
    ? placesErrorText(zonesQuery.error, copy.off)
    : tasksQuery.error
      ? placesErrorText(tasksQuery.error, copy.tasksOff)
      : null;
  const lost = loaded ? lostTasks(tasks, zones) : [];
  const historyDays = settingsQuery.data?.history_days;
  // Absent from an older hub, which never warns of a silent phone.
  const lostPhoneHours = settingsQuery.data?.lost_phone_hours;

  const reload = () => queryClient.invalidateQueries({ queryKey: ['location'] });
  const failed = (error: unknown) => toast.show({ text: placesErrorText(error, copy.off) });

  /** The failure in words, or null once written and the lists read again. */
  const attempt = async (write: () => Promise<unknown>): Promise<string | null> => {
    try {
      await write();
    } catch (error) {
      return placesErrorText(error, copy.off);
    }
    await reload();
    return null;
  };

  const reason = (error: unknown) => placesErrorText(error, copy.off);
  const swap = (data: { tasks: ZoneTask[] }, id: string, next: ZoneTask) => ({
    ...data,
    tasks: data.tasks.map((task) => (task.id === id ? next : task)),
  });

  /** The switch answers at once; the hub's answer replaces the row, a refusal puts it back. */
  const setEnabled = (task: ZoneTask, on: boolean) =>
    optimistic(
      task.title,
      {
        key: locationTasksQuery(hub).queryKey,
        apply: (data: { tasks: ZoneTask[] }) => swap(data, task.id, { ...task, enabled: on }),
        send: () => setTaskEnabled(hub, task.id, on),
        settle: (data, answer) => swap(data, task.id, answer.task),
        rollback: (data) => swap(data, task.id, task),
      },
      { reason },
    );

  const keep = async (days: number) => {
    setLowering(null);
    try {
      queryClient.setQueryData(locationSettingsQuery(hub).queryKey, await setHistoryDays(hub, days));
    } catch (error) {
      failed(error);
    }
  };

  const watchPhone = (hours: number) =>
    optimistic(
      copy.positions.lostPhone,
      {
        key: locationSettingsQuery(hub).queryKey,
        apply: (data: LocationSettings): LocationSettings => ({ ...data, lost_phone_hours: hours }),
        send: () => setLostPhoneHours(hub, hours),
        settle: (data, answer) => ({ ...data, ...answer }),
        rollback: (data, before) => ({ ...data, lost_phone_hours: before.lost_phone_hours ?? hours }),
      },
      { reason },
    );

  const run = async (id: string, title: string): Promise<string | null> => {
    try {
      await runTask(hub, id);
    } catch (error) {
      return placesErrorText(error, copy.off);
    }
    setStarted(title);
    return null;
  };

  const taskRow = (task: ZoneTask, where: string) => (
    <TaskRow
      key={`${where}-${task.id}`}
      task={task}
      onOpen={() => setTaskDraft(taskDraftOf(task))}
      onToggle={(on) => void setEnabled(task, on)}
    />
  );

  return (
    <section className="settings assistant places" aria-labelledby={titleId}>
      <h1 className="t-large-title screen-title" id={titleId}>
        {copy.title}
      </h1>

      <FormSection footer={lostPhoneHours !== undefined ? copy.positions.lostPhoneFooter : undefined}>
        <PositionsPanel zones={zones} />
        {historyDays !== undefined ? (
          <KeptDaysRow
            value={historyDays}
            onChange={(days) => (days < historyDays ? setLowering(days) : void keep(days))}
          />
        ) : null}
        {lostPhoneHours !== undefined ? <LostPhoneRow value={lostPhoneHours} onChange={(hours) => void watchPhone(hours)} /> : null}
      </FormSection>

      {problem ? (
        <AssistantProblem
          text={problem}
          onRetry={() => {
            void zonesQuery.refetch();
            void tasksQuery.refetch();
          }}
        />
      ) : null}
      {!problem && !loaded ? <p className="t-secondary">{copy.loading}</p> : null}
      {started ? (
        <Banner icon="paperplane">
          <span data-testid="started">{copy.started(started)}</span>
        </Banner>
      ) : null}

      {zones.map((zone) => (
        <ZoneSection
          key={zone.id}
          zone={zone}
          onEdit={() => setPlaceDraft(placeDraftOf(zone))}
          onAddTask={() => setTaskDraft(newTaskDraft(zone.id))}
        >
          {tasks.filter((task) => placeIds(task).includes(zone.id)).map((task) => taskRow(task, zone.id))}
        </ZoneSection>
      ))}

      {resting.length > 0 ? (
        <FormSection title={copy.outOfSeason} footer={copy.outOfSeasonFooter}>
          {resting.map((spot) => (
            <button
              key={spot.id}
              type="button"
              className="places-task__text places-task__open places-spot"
              data-testid={`spot-${spot.id}`}
              aria-label={copy.editPlace(spot.name)}
              onClick={() => setPlaceDraft(placeDraftOf(spot))}
            >
              <span className="places-task__title t-body">{spot.name}</span>
              <span className="t-footnote t-secondary">{originText(spot)}</span>
            </button>
          ))}
        </FormSection>
      ) : null}

      {lost.length > 0 ? <FormSection title={copy.lost}>{lost.map((task) => taskRow(task, 'lost'))}</FormSection> : null}

      {loaded ? (
        <FormSection footer={spots ? copy.footerSpots : copy.footer}>
          <button
            type="button"
            className="places-action"
            disabled={zones.length >= MAX_ZONES}
            onClick={() => setPlaceDraft(newPlaceDraft(zones[0]))}
          >
            <Icon name="places" size={16} />
            {copy.add}
          </button>
          {spots ? (
            <>
              <button type="button" className="places-action" onClick={() => setPlaceDraft(newPlaceDraft(zones[0], 'wind'))}>
                <Icon name="wind" size={16} />
                {copy.addWind}
              </button>
              <button type="button" className="places-action" onClick={() => setPlaceDraft(newPlaceDraft(zones[0], 'surf'))}>
                <Icon name="wind" size={16} />
                {copy.addSurf}
              </button>
            </>
          ) : null}
        </FormSection>
      ) : null}

      {lowering !== null ? (
        <ConfirmDialog
          title={copy.positions.confirm}
          message={copy.positions.confirmDetail}
          confirm={copy.positions.confirmAction}
          cancel={commonCopy.cancel}
          onCancel={() => setLowering(null)}
          onConfirm={() => void keep(lowering)}
        />
      ) : null}

      {placeDraft ? (
        <PlaceEditorDialog
          initial={placeDraft}
          onClose={() => setPlaceDraft(null)}
          onSave={(form) => {
            const id = placeDraft.zoneId;
            return attempt(() => (id === null ? addZone(hub, form) : updateZone(hub, id, form)));
          }}
          onDelete={placeDraft.zoneId === null ? undefined : () => attempt(() => deleteZone(hub, placeDraft.zoneId!))}
        />
      ) : null}

      {taskDraft ? (
        <TaskEditorDialog
          initial={taskDraft}
          zones={zones}
          onClose={() => setTaskDraft(null)}
          onSave={(form) => {
            const id = taskDraft.taskId;
            return attempt(() => (id === null ? addTask(hub, form) : updateTask(hub, id, form, taskDraft.rev)));
          }}
          onRun={taskDraft.taskId === null ? undefined : () => run(taskDraft.taskId!, taskDraft.title)}
          onDelete={taskDraft.taskId === null ? undefined : () => attempt(() => deleteTask(hub, taskDraft.taskId!, taskDraft.rev))}
        />
      ) : null}
    </section>
  );
}

function KeptDaysRow({ value, onChange }: { value: number; onChange: (days: number) => void }) {
  const id = useId();
  return (
    <div className="form-row">
      <label htmlFor={id}>{copy.positions.keep}</label>
      <select id={id} className="assistant__select" value={value} onChange={(event) => onChange(Number(event.target.value))}>
        {keptChoices(value).map((days) => (
          <option key={days} value={days}>
            {copy.positions.keptDays(days)}
          </option>
        ))}
      </select>
    </div>
  );
}

function LostPhoneRow({ value, onChange }: { value: number; onChange: (hours: number) => void }) {
  const id = useId();
  return (
    <div className="form-row">
      <label htmlFor={id}>{copy.positions.lostPhone}</label>
      <select id={id} className="assistant__select" value={value} onChange={(event) => onChange(Number(event.target.value))}>
        {lostPhoneChoices(value).map((hours) => (
          <option key={hours} value={hours}>
            {copy.positions.lostPhoneHours(hours)}
          </option>
        ))}
      </select>
    </div>
  );
}

function ZoneSection({
  zone,
  onEdit,
  onAddTask,
  children,
}: {
  zone: LocationZone;
  onEdit: () => void;
  onAddTask: () => void;
  children: ReactNode;
}) {
  const titleId = useId();
  return (
    <section className="form-section" aria-labelledby={titleId} data-testid={`zone-${zone.id}`}>
      <div className="places-zone__head">
        <h2 className="form-section-title t-section-header places-zone__title" id={titleId}>
          <Icon name={zoneIcon(zone)} size={14} />
          {zone.name}
        </h2>
        {zone.editable ? (
          <button type="button" className="button button--plain" aria-label={copy.editPlace(zone.name)} onClick={onEdit}>
            {copy.edit}
          </button>
        ) : null}
      </div>
      <div className="form-card">
        {children}
        <button type="button" className="places-action" onClick={onAddTask}>
          <Icon name="plus" size={14} />
          {copy.task.add}
        </button>
      </div>
      <p className="form-footnote t-footnote t-secondary">{originText(zone)}</p>
    </section>
  );
}

/** A task with its switch. The hub's departure check opens nothing: it is only turned off. */
function TaskRow({ task, onOpen, onToggle }: { task: ZoneTask; onOpen: () => void; onToggle: (on: boolean) => void }) {
  const on = isEnabled(task);
  const builtin = isBuiltin(task);
  const text = (
    <>
      <span className="places-task__title t-body">{task.title}</span>
      <span className="t-footnote t-secondary">{whenText(task.kind, placeNames(task))}</span>
      {builtin ? (
        <>
          <span className="t-footnote t-secondary">{task.request}</span>
          <span className="t-footnote places-task__note">{copy.builtin}</span>
        </>
      ) : null}
    </>
  );
  return (
    <div className={`places-task${on ? '' : ' places-task--off'}`} data-testid={`task-${task.id}`}>
      {builtin ? (
        <div className="places-task__text">{text}</div>
      ) : (
        <button type="button" className="places-task__text places-task__open" onClick={onOpen}>
          {text}
        </button>
      )}
      <input type="checkbox" role="switch" aria-label={task.title} checked={on} onChange={(event) => onToggle(event.target.checked)} />
    </div>
  );
}
