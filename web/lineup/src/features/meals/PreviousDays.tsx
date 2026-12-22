/**
 * "Jours précédents" (DESIGN §7.10): the protein of the seven days that end on the shown day
 * against the band, then a row per earlier day with its two mini gauges. A bar or a row
 * opens that day.
 */

import { useState } from 'react';
import { Link } from 'react-router';
import type { MealDay } from '../../api/meals';
import type { LocalDay } from '../../api/types';
import { paths } from '../../app/links';
import { BandGauge } from '../../design/BandGauge';
import { Icon } from '../../design/Icon';
import { commonCopy } from '../../shared/copy';
import { number } from '../../shared/format';
import { mealsCopy as copy } from './copy';
import { addDays, bandText, dayTitle, gauge, gaugeWord, grams, HEADROOM, shortDay, type Bands, type DayContent } from './mealsModel';

const COLLAPSED = 7;

export function dayPath(day: LocalDay, today: LocalDay): string {
  return paths.meals(day === today ? null : day);
}

export function PreviousDays({
  content,
  targets,
  today,
}: {
  content: DayContent;
  targets: Bands;
  today: LocalDay;
}) {
  const [showsAll, setShowsAll] = useState(false);
  const shown = showsAll ? content.previous : content.previous.slice(0, COLLAPSED);
  const band = targets.protein_g;
  // Without a target, the bars are read against the biggest day.
  const scale = Math.max(...content.strip.map((day) => day.protein_g), 1) * HEADROOM;
  return (
    <section className="meals-previous" aria-labelledby="meals-previous-title">
      <h2 className="t-section-header meals-previous__title" id="meals-previous-title">
        {copy.previous.title}
      </h2>
      <div className="meals-strip">
        <div className="meals-strip__head">
          <span className="t-headline">{copy.previous.strip}</span>
          {band ? <span className="t-caption t-secondary">{bandText(band, 'g')}</span> : null}
        </div>
        <ol className="meals-strip__bars">
          {content.strip.map((day) => {
            const figures = band ? gauge(day.protein_g, band) : null;
            const fill = figures ? figures.fill : day.protein_g / scale;
            const isShown = day.date === content.date;
            const label = copy.previous.stripLabel(
              dayTitle(day.date, today),
              day.meals === 0
                ? copy.previous.stripEmpty
                : figures
                  ? copy.previous.stripDay(grams(day.protein_g), gaugeWord(figures.state))
                  : `${copy.totals.protein} ${grams(day.protein_g)}`,
            );
            const bar = (
              <>
                <span className="meals-bar__track">
                  {figures ? (
                    <span
                      className="meals-bar__band"
                      style={{ bottom: `${figures.bandFrom * 100}%`, height: `${(figures.bandTo - figures.bandFrom) * 100}%` }}
                    />
                  ) : null}
                  {day.meals > 0 ? (
                    <span
                      className={`meals-bar__fill meals-bar__fill--${figures ? figures.state : 'free'}`}
                      style={{ height: `max(${fill * 100}%, 4px)` }}
                    />
                  ) : null}
                </span>
                <span className="meals-bar__day" aria-hidden="true">
                  {shortDay(day.date).charAt(0).toUpperCase()}
                </span>
              </>
            );
            return (
              <li key={day.date}>
                {day.date > today ? (
                  <span className="meals-bar is-future" aria-label={label}>
                    {bar}
                  </span>
                ) : (
                  <Link
                    className={`meals-bar${isShown ? ' is-shown' : ''}`}
                    to={dayPath(day.date, today)}
                    aria-label={label}
                    aria-current={isShown ? 'date' : undefined}
                  >
                    {bar}
                  </Link>
                )}
              </li>
            );
          })}
        </ol>
      </div>
      {content.previous.length === 0 ? (
        <p className="t-subheadline t-secondary meals-previous__empty">{copy.previous.empty}</p>
      ) : (
        <ul className="meals-days">
          {shown.map((summary) => (
            <DayRow key={summary.date} summary={summary} targets={targets} today={today} />
          ))}
          {content.previous.length > COLLAPSED && !showsAll ? (
            <li>
              <button type="button" className="button button--plain meals-days__more" onClick={() => setShowsAll(true)}>
                {commonCopy.seeAll(content.previous.length)}
              </button>
            </li>
          ) : null}
        </ul>
      )}
    </section>
  );
}

function DayRow({
  summary,
  targets,
  today,
}: {
  summary: MealDay;
  targets: Bands;
  today: LocalDay;
}) {
  const title = summary.date === addDays(today, -1) ? dayTitle(summary.date, today) : shortDay(summary.date);
  const detail = copy.previous.row(summary.meals, number(summary.protein_g), number(summary.kcal));
  const measured = [
    { value: summary.protein_g, band: targets.protein_g },
    { value: summary.kcal, band: targets.kcal },
  ];
  const [protein, energy] = measured.map(({ value, band }) => (band ? gaugeWord(gauge(value, band).state) : null));
  const states =
    protein && energy
      ? copy.previous.rowStates(protein, energy)
      : protein
        ? `${copy.totals.protein} ${protein}`
        : energy
          ? `${copy.totals.energy} ${energy}`
          : '';
  return (
    <li>
      <Link
        className="meals-day"
        to={dayPath(summary.date, today)}
        aria-label={states ? `${title}, ${detail}. ${states}` : `${title}, ${detail}`}
      >
        <span className="meals-day__text">
          <span className="meals-day__title">{title}</span>
          <span className="t-subheadline t-secondary meals-day__detail">{detail}</span>
        </span>
        <span className="meals-day__gauges" aria-hidden="true">
          {measured.map(({ value, band }, index) =>
            band ? <BandGauge key={index} value={value} low={band[0]} high={band[1]} label="" /> : null,
          )}
        </span>
        <Icon name="chevronRight" size={12} className="meals-day__chevron" />
      </Link>
    </li>
  );
}
