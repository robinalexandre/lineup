/**
 * Minuteurs (DESIGN §7.8): the timers that ring, then the ones counting (soonest first,
 * paused after), and common durations for a free timer. Several run at once; they live on
 * this device and keep running while a tab of the app is open (`TimerAlarms`).
 */

import { useState } from 'react';
import { Link } from 'react-router';
import { paths } from '../../app/links';
import { EmptyState } from '../../design/components';
import { Icon } from '../../design/Icon';
import { useNarrow, useNow } from '../../shared/hooks';
import { focusedRowId, useScreenKeys } from '../../shared/keys';
import { isRunning, remainingMs, sortedTimers, timers, useTimers, type KitchenTimer } from '../../shared/timers';
import { useToast } from '../../shared/toast';
import { useNewParam } from '../../shared/useNewParam';
import { timersCopy as copy } from './copy';
import { NewTimerDialog } from './NewTimerDialog';
import { useStartTimer } from './startTimer';
import { TimerRing } from './TimerRing';
import { BOARD_PRESETS, clockText, durationText, elapsedFraction, isPaused, timerSubtitle } from './timersModel';
import './timers.css';

export function TimersScreen() {
  const all = useTimers();
  // The tick only re-renders; the clock is read at each render, so a timer just resumed
  // never counts from the time of an older tick.
  useNow(all.some(isRunning) ? 250 : 30_000);
  const now = Date.now();
  const start = useStartTimer();
  const toast = useToast();
  const [creating, setCreating] = useState(false);
  useNewParam(true, () => setCreating(true));
  const narrow = useNarrow();

  const sorted = sortedTimers(all, now);
  const ringing = sorted.filter((timer) => timer.done);
  const running = sorted.filter((timer) => !timer.done);

  const cancel = (timer: KitchenTimer) => {
    timers.cancel(timer.key);
    toast.show({ text: copy.cancelled, action: { label: copy.undo, onClick: () => timers.reinstate(timer) } });
  };

  const startFree = (seconds: number, label = copy.defaultLabel(durationText(seconds))) =>
    start({ label, total: seconds });

  useScreenKeys(({ key, mod, event }) => {
    if (!mod && key === 'n') {
      setCreating(true);
      return true;
    }
    const id = focusedRowId('timers');
    const timer = id ? all.find((candidate) => candidate.key === id) : undefined;
    if (!timer) return false;
    if (!mod && key === ' ') {
      // A focused button already answers Space itself.
      if (event.target instanceof HTMLButtonElement) return false;
      if (timer.done) timers.dismiss(timer.key);
      else if (isPaused(timer)) timers.resume(timer.key);
      else timers.pause(timer.key);
      return true;
    }
    if ((!mod && key === 'Delete') || (mod && key === 'Backspace')) {
      if (timer.done) timers.dismiss(timer.key);
      else cancel(timer);
      return true;
    }
    return false;
  });

  return (
    <div className="timers" data-list>
      <header className="timers__header">
        <h1 className="t-title2 screen-title">{copy.title}</h1>
        {narrow ? (
          <button
            type="button"
            className="button button--icon"
            aria-label={copy.newTimer}
            title={copy.newTimer}
            onClick={() => setCreating(true)}
          >
            <Icon name="plus" size={18} />
          </button>
        ) : null}
      </header>

      {ringing.length > 0 ? (
        <section className="timers-section" aria-labelledby="timers-ringing">
          <h2 className="timers-section__title timers-section__title--ringing t-section-header" id="timers-ringing">
            <Icon name="bell" size={13} />
            {copy.section.ringing}
          </h2>
          <ul className="timers-section__rows">
            {ringing.map((timer) => (
              <TimerRow key={timer.key} timer={timer} now={now} onCancel={cancel} />
            ))}
          </ul>
        </section>
      ) : null}

      {running.length > 0 ? (
        <section className="timers-section" aria-labelledby="timers-running">
          <h2 className="timers-section__title t-section-header" id="timers-running">
            {copy.section.running}
          </h2>
          <ul className="timers-section__rows">
            {running.map((timer) => (
              <TimerRow key={timer.key} timer={timer} now={now} onCancel={cancel} />
            ))}
          </ul>
        </section>
      ) : null}

      {all.length === 0 ? (
        <div className="timers__empty">
          <EmptyState>{copy.empty}</EmptyState>
          <p className="t-subheadline t-secondary timers__empty-detail">{copy.emptyDetail}</p>
        </div>
      ) : null}

      <section className="timers-section" aria-labelledby="timers-quick">
        <h2 className="timers-section__title t-section-header" id="timers-quick">
          {copy.section.quick}
        </h2>
        <div className="timers-quick">
          {BOARD_PRESETS.map((seconds) => (
            <button
              key={seconds}
              type="button"
              className="timer-preset chip chip--button"
              aria-label={copy.buttonSpoken(copy.freeTimer, durationText(seconds))}
              onClick={() => startFree(seconds)}
            >
              {durationText(seconds)}
            </button>
          ))}
          <button type="button" className="button button--plain timers-quick__other" onClick={() => setCreating(true)}>
            <Icon name="plus" size={14} />
            {copy.otherDuration}
          </button>
        </div>
      </section>

      {creating ? (
        <NewTimerDialog
          onClose={() => setCreating(false)}
          onStart={(seconds, label) => {
            setCreating(false);
            startFree(seconds, label);
          }}
        />
      ) : null}
    </div>
  );
}

function TimerRow({ timer, now, onCancel }: { timer: KitchenTimer; now: number; onCancel: (timer: KitchenTimer) => void }) {
  const paused = isPaused(timer);
  const left = remainingMs(timer, now);
  const spoken = timer.done ? copy.ringing : paused ? `${copy.remaining(durationText(left / 1000))}, ${copy.paused}` : copy.remaining(durationText(Math.ceil(left / 1000)));
  return (
    <li className={`timer-row${timer.done ? ' is-ringing' : ''}${paused ? ' is-paused' : ''}`} data-row-id={timer.key} tabIndex={0} data-list-row>
      <span className="timer-row__ring">
        <TimerRing left={1 - elapsedFraction(timer, now)} ringing={timer.done} paused={paused} />
        <span className="timer-row__glyph">
          <Icon name={timer.done ? 'bell' : paused ? 'pause' : 'timer'} size={14} />
        </span>
      </span>
      <span className="timer-row__main">
        <span className="timer-row__label">{timer.label}</span>
        <span className="timer-row__subtitle t-subheadline">
          {timer.guideId && timer.guide && !timer.done ? (
            <>
              <Link to={paths.guide(timer.guideId)} className="timer-row__guide">
                {timer.guide}
              </Link>
              {paused ? ` · ${copy.paused}` : null}
            </>
          ) : (
            timerSubtitle(timer)
          )}
        </span>
      </span>
      <span className="timer-row__clock" aria-label={spoken} role="timer">
        {clockText(left)}
      </span>
      <span className="timer-row__controls">
        {timer.done ? (
          <>
            <button type="button" className="timer-pill" aria-label={copy.addMinuteSpoken} onClick={() => timers.add(timer.key, 60)}>
              {copy.addMinute}
            </button>
            <button
              type="button"
              className="timer-row__button timer-row__button--prominent"
              aria-label={copy.stop}
              title={copy.stop}
              onClick={() => timers.dismiss(timer.key)}
            >
              <Icon name="check" size={16} />
            </button>
          </>
        ) : (
          <>
            <button type="button" className="timer-pill" aria-label={copy.addMinuteSpoken} title={copy.addMinuteSpoken} onClick={() => timers.add(timer.key, 60)}>
              {copy.addMinute}
            </button>
            <button
              type="button"
              className="timer-row__button"
              aria-label={paused ? copy.resume : copy.pause}
              title={paused ? copy.resume : copy.pause}
              onClick={() => (paused ? timers.resume(timer.key) : timers.pause(timer.key))}
            >
              <Icon name={paused ? 'play' : 'pause'} size={15} />
            </button>
            <button
              type="button"
              className="timer-row__button"
              aria-label={copy.cancelTimer}
              title={copy.cancelTimer}
              onClick={() => onCancel(timer)}
            >
              <Icon name="close" size={15} />
            </button>
          </>
        )}
      </span>
    </li>
  );
}
