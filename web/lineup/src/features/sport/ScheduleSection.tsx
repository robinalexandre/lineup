/**
 * Sport's planned sessions (docs/hub-api.md §9.1): the days and times the user plans a
 * session ("every Tuesday at 14:00"). Aujourd'hui offers the next session only around one;
 * with none, the session is started from Sport. Hidden on a server older than the planned
 * sessions (`404 not_found`).
 */

import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { workoutScheduleQuery, workoutScheduleRequest, type WorkoutSchedule, type WorkoutSlot } from '../../api/guides';
import { hub } from '../../api/hub';
import { useSession } from '../../auth/session';
import { Icon } from '../../design/Icon';
import { useOptimistic } from '../../shared/optimistic';
import { sportCopy as copy } from './copy';
import { sortedSlots, timeZone, weekdayName } from './model';

const WEEKDAYS = [1, 2, 3, 4, 5, 6, 7];
const MAX_SLOTS = 14;

export function ScheduleSection() {
  const { session } = useSession();
  const optimistic = useOptimistic();
  const query = useQuery({ ...workoutScheduleQuery(hub), enabled: session !== null });
  const [weekday, setWeekday] = useState(() => ((new Date().getDay() + 6) % 7) + 1);
  const [time, setTime] = useState('18:00');

  if (!query.data) return null;
  const slots = sortedSlots(query.data.slots);

  const label = (slot: WorkoutSlot) => copy.schedule.slot(weekdayName(slot.weekday), slot.time);

  /**
   * The week shows the change at once (DESIGN §4.5); the whole week is sent each time, so a
   * change that cannot reach the hub waits in the outbox and a later one goes after it.
   */
  const save = (next: WorkoutSlot[], changed: WorkoutSlot) => {
    const wanted = sortedSlots(next);
    void optimistic(label(changed), {
      key: workoutScheduleQuery(hub).queryKey,
      apply: (schedule: WorkoutSchedule) => ({ ...schedule, slots: wanted }),
      queue: { request: workoutScheduleRequest(wanted, timeZone()) },
      settle: (_schedule, saved: WorkoutSchedule) => saved,
      invalidate: [['overview']],
    });
  };
  const known = slots.some((slot) => slot.weekday === weekday && slot.time === time);

  return (
    <section className="sport-section sport-schedule" aria-labelledby="sport-schedule-title" id="sport-schedule">
      <h2 className="t-section-header" id="sport-schedule-title">
        {copy.schedule.title}
      </h2>
      <ul className="form-card">
        {slots.length === 0 ? (
          <li className="form-row t-secondary" data-testid="schedule-empty">
            {copy.schedule.empty}
          </li>
        ) : (
          slots.map((slot) => (
            <li className="form-row" key={`${slot.weekday}-${slot.time}`} data-testid="schedule-slot">
              <span>{label(slot)}</span>
              <button
                type="button"
                className="button button--plain form-row__end"
                aria-label={copy.schedule.removeNamed(label(slot))}
                onClick={() => save(slots.filter((other) => other !== slot), slot)}
              >
                {copy.schedule.remove}
              </button>
            </li>
          ))
        )}
        <li className="form-row sport-schedule__add">
          <select
            className="form-input"
            aria-label={copy.schedule.day}
            value={weekday}
            onChange={(event) => setWeekday(Number(event.target.value))}
          >
            {WEEKDAYS.map((day) => (
              <option key={day} value={day}>
                {weekdayName(day)}
              </option>
            ))}
          </select>
          <input
            type="time"
            className="form-input"
            aria-label={copy.schedule.time}
            required
            value={time}
            onChange={(event) => event.target.value && setTime(event.target.value)}
          />
          <button
            type="button"
            className="button form-row__end"
            disabled={known || slots.length >= MAX_SLOTS}
            onClick={() => save([...slots, { weekday, time }], { weekday, time })}
          >
            <Icon name="plus" size={14} />
            {copy.schedule.add}
          </button>
        </li>
      </ul>
      <p className="t-footnote t-secondary sport-schedule__help">{copy.schedule.help}</p>
    </section>
  );
}
