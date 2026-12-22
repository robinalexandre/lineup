/** The day's two gauges with the fat and carb chips and who estimated what (DESIGN §7.10). */

import type { MealTotals } from '../../api/meals';
import { BandGauge } from '../../design/BandGauge';
import { Icon } from '../../design/Icon';
import { number } from '../../shared/format';
import { mealsCopy as copy } from './copy';
import { bandText, estimateStatus, gauge, gaugeWord, grams, kcal, type Bands, type GaugeWord } from './mealsModel';

export function TotalsCard({
  totals,
  targets,
  corrected,
}: {
  totals: MealTotals;
  targets: Bands;
  corrected: number;
}) {
  const status = estimateStatus(totals, corrected);
  return (
    <section className="meals-totals" aria-label={copy.title}>
      <div className="meals-totals__gauges">
        <GaugeBlock title={copy.totals.protein} value={totals.protein_g} unit="g" band={targets.protein_g} />
        <GaugeBlock title={copy.totals.energy} value={totals.kcal} unit="kcal" band={targets.kcal} />
      </div>
      {totals.fat_g > 0 || totals.carbs_g > 0 || status ? (
        <div className="meals-totals__footer">
          <span className="meals-totals__chips">
            {totals.fat_g > 0 ? (
              <span className="chip" aria-label={copy.totals.fatSpoken(number(totals.fat_g))}>
                {copy.totals.fat(number(totals.fat_g))}
              </span>
            ) : null}
            {totals.carbs_g > 0 ? (
              <span className="chip" aria-label={copy.totals.carbsSpoken(number(totals.carbs_g))}>
                {copy.totals.carbs(number(totals.carbs_g))}
              </span>
            ) : null}
          </span>
          {status ? (
            <span className="meals-totals__status t-footnote t-secondary">
              <Icon name="sparkles" size={13} className="meals-assistant" />
              {status}
            </span>
          ) : null}
        </div>
      ) : null}
    </section>
  );
}

function GaugeBlock({ title, value, unit, band }: { title: string; value: number; unit: 'g' | 'kcal'; band: [number, number] | null }) {
  const state = band ? gauge(value, band).state : null;
  const valueText = unit === 'g' ? grams(value) : kcal(value);
  const caption = band ? bandText(band, unit) : null;
  return (
    <div
      className="meals-gauge"
      role="group"
      aria-label={state && caption ? copy.gauge.spoken(title, valueText, gaugeWord(state), caption) : `${title}, ${valueText}`}
    >
      <div className="meals-gauge__head" aria-hidden="true">
        <span className="t-headline">{title}</span>
        {state ? <StateWord state={state} /> : null}
      </div>
      <div className="meals-gauge__value" aria-hidden="true">
        <span className="meals-gauge__number t-rounded">{number(value)}</span>
        <span className="meals-gauge__unit t-rounded">{unit === 'g' ? copy.unit.gShort : copy.unit.kcalShort}</span>
        {caption ? <span className="meals-gauge__band t-caption t-secondary">{caption}</span> : null}
      </div>
      {band ? <BandGauge value={value} low={band[0]} high={band[1]} size="regular" label={`${title}, ${valueText}`} /> : null}
    </div>
  );
}

/** "dans la cible" with its check, "au-dessus" with its arrow, "sous la cible" quiet. */
export function StateWord({ state, compact = false }: { state: GaugeWord; compact?: boolean }) {
  return (
    <span className={`meals-state meals-state--${state}${compact ? ' meals-state--compact' : ''}`}>
      {state === 'within' ? <Icon name="check" size={12} /> : state === 'over' ? <Icon name="arrowUp" size={12} /> : null}
      {compact ? null : gaugeWord(state)}
    </span>
  );
}
