/** "the assistant's advice": whether the day is balanced and what to add or change (API §9.2, "The day's advice"). */

import { useId, useState } from 'react';
import { Link } from 'react-router';
import type { Advice } from '../../api/meals';
import { paths } from '../../app/links';
import { Icon } from '../../design/Icon';
import { PendingButton } from '../../design/PendingButton';
import { commonCopy } from '../../shared/copy';
import { clock } from '../../shared/format';
import { mealsCopy as copy } from './copy';
import type { AdviceView } from './mealsModel';

export function AdviceCard({ view, readOnly, onAsk }: { view: AdviceView; readOnly: boolean; onAsk: () => Promise<void> }) {
  const titleId = useId();
  const [sending, setSending] = useState(false);

  const ask = async () => {
    setSending(true);
    try {
      await onAsk();
    } finally {
      setSending(false);
    }
  };

  if (view.kind === 'hidden') return null;

  if (view.kind === 'ask') {
    return (
      <div className="meals-advice-ask">
        <PendingButton
          className="button--plain meals-advice-ask__button"
          pending={sending}
          expecting="seconds"
          disabled={readOnly}
          title={readOnly ? commonCopy.state.unavailableOffline : undefined}
          onClick={() => void ask()}
        >
          <Icon name="sparkles" size={14} />
          {copy.advice.ask}
        </PendingButton>
      </div>
    );
  }

  if (view.kind === 'waiting') {
    return (
      <section className="meals-advice meals-advice--waiting" aria-labelledby={titleId} aria-busy="true">
        <h2 id={titleId} className="visually-hidden">
          {copy.advice.title}
        </h2>
        <p className="meals-advice__progress t-footnote" role="status">
          <span className="meal-spinner" aria-hidden="true" />
          {copy.advice.running}
        </p>
      </section>
    );
  }

  const { advice, busy, stale } = view;
  const dimmed = stale && busy;
  const at = madeAt(advice);
  return (
    <section className={`meals-advice${dimmed ? ' is-dimmed' : ''}`} aria-labelledby={titleId} aria-busy={busy || undefined}>
      <div className="meals-advice__head">
        <h2 id={titleId} className="meals-advice__title">
          <Icon name="sparkles" size={13} />
          {copy.advice.title}
        </h2>
        {at ? <span className="t-caption t-secondary">{copy.advice.at(at)}</span> : null}
      </div>
      <div className="meals-advice__body">
        <p className="meals-advice__verdict">
          <span className={`meals-advice__glyph meals-advice__glyph--${advice.balanced ? 'ok' : 'off'}`}>
            <Icon name={advice.balanced ? 'ready' : 'attention'} size={20} label={advice.balanced ? copy.advice.balanced : copy.advice.unbalanced} />
          </span>
          <span className="meals-advice__headline">{advice.headline}</span>
        </p>
        {advice.summary ? <p className="meals-advice__summary">{advice.summary}</p> : null}
        {advice.suggestions.length > 0 ? (
          <ul className="meals-advice__suggestions" aria-label={copy.advice.suggestions}>
            {advice.suggestions.map((suggestion, index) => (
              <li key={index} className="meals-advice__suggestion">
                {suggestion.recipe ? (
                  <Link className="meals-advice__link" to={paths.guide(suggestion.recipe.id)}>
                    <span>{suggestion.text}</span>
                    <span className="meals-advice__recipe t-footnote">
                      <Icon name="recipes" size={13} />
                      {suggestion.recipe.title}
                    </span>
                  </Link>
                ) : (
                  suggestion.text
                )}
              </li>
            ))}
          </ul>
        ) : null}
      </div>
      <div className="meals-advice__footer">
        <p className="meals-advice__progress t-footnote t-secondary" role="status">
          {busy ? (
            <>
              <span className="meal-spinner" aria-hidden="true" />
              {copy.advice.updating}
            </>
          ) : stale ? (
            copy.advice.stale
          ) : null}
        </p>
        <PendingButton
          className="button--plain meals-advice__again"
          pending={sending}
          expecting="seconds"
          disabled={readOnly || busy}
          title={readOnly ? commonCopy.state.unavailableOffline : undefined}
          onClick={() => void ask()}
        >
          <Icon name="refresh" size={13} />
          {copy.advice.again}
        </PendingButton>
      </div>
    </section>
  );
}

function madeAt(advice: Advice): string | null {
  const date = new Date(advice.at);
  return Number.isNaN(date.getTime()) ? null : clock(date);
}
